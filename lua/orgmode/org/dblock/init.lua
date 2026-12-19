-- Dynamic blocks (Emacs: org-update-dblock).
--
--   #+BEGIN: clocktable :scope file :maxlevel 2
--   ...written by the block's writer...
--   #+END:
--
-- A writer takes the parameters of the `#+BEGIN:` line and returns the lines
-- that go between the two lines. Writers are looked up by the block's name.
local M = {}

---@class OrgDblockContext
---@field lines string[] the buffer the block is in
---@field row integer line of the `#+BEGIN:` line
---@field filename? string
---@field content string[] what the block holds now
---@field indent string indentation of the `#+BEGIN:` line

---@type table<string, fun(params: table, context: OrgDblockContext): string[]?, string?>
M.writers = {}

local function lazy(name, module)
  M.writers[name] = function(params, context)
    return require(module).write(params, context)
  end
end
lazy('clocktable', 'orgmode.org.dblock.clocktable')
lazy('columnview', 'orgmode.org.dblock.columnview')

---The parameters of a `#+BEGIN:` line, written as an Emacs property list:
---`:maxlevel 3 :scope file :block "2030-03" :properties ("Effort" "ID")`.
---A word that is not quoted (`file`, `thisweek`, `40!`) comes back as a
---string, `t` as true, `nil` as false, a number as a number and a list as an
---array. `quoted[key]` tells a quoted string from a word.
---@param text string
---@return table params, table<string, boolean> quoted
function M.parse_params(text)
  local params, quoted = {}, {}
  local pos = 1
  local length = #text

  local function skip_space()
    pos = text:find('%S', pos) or (length + 1)
  end

  local read_value

  local function read_string()
    local out = {}
    pos = pos + 1
    while pos <= length do
      local char = text:sub(pos, pos)
      if char == '\\' and pos < length then
        local escaped = text:sub(pos + 1, pos + 1)
        table.insert(out, escaped == 'n' and '\n' or escaped == 't' and '\t' or escaped)
        pos = pos + 2
      elseif char == '"' then
        pos = pos + 1
        break
      else
        table.insert(out, char)
        pos = pos + 1
      end
    end
    return table.concat(out)
  end

  local function read_list()
    local list = {}
    pos = pos + 1
    while true do
      skip_space()
      if pos > length then
        break
      end
      if text:sub(pos, pos) == ')' then
        pos = pos + 1
        break
      end
      local value = read_value()
      table.insert(list, value)
    end
    return list
  end

  function read_value()
    local char = text:sub(pos, pos)
    if char == '"' then
      return read_string(), true
    end
    if char == '(' then
      return read_list(), false
    end
    if char == "'" then
      pos = pos + 1
      return read_value()
    end
    local word = text:match('^[^%s()"]+', pos)
    pos = pos + #word
    if word == 't' then
      return true, false
    end
    if word == 'nil' then
      return false, false
    end
    if word:match('^[-+]?%d+%.?%d*$') then
      return tonumber(word), false
    end
    return word, false
  end

  while true do
    skip_space()
    if pos > length then
      break
    end
    local key = text:match('^:([^%s()"]+)', pos)
    if not key then
      -- not a keyword: leave it out
      read_value()
    else
      pos = pos + #key + 1
      skip_space()
      if pos > length or text:sub(pos, pos) == ':' and text:match('^:[%a]', pos) then
        params[key] = false
      else
        local value, was_quoted = read_value()
        params[key] = value
        quoted[key] = was_quoted or nil
      end
    end
  end
  return params, quoted
end

---@param line string
---@return string? name, string? params, string? indent
function M.begin_of(line)
  local indent, name, rest = line:match('^(%s*)#%+[Bb][Ee][Gg][Ii][Nn]:%s+(%S+)%s*(.-)%s*$')
  return name, rest, indent
end

---@param line string
---@return boolean
function M.is_end(line)
  return line:match('^%s*#%+[Ee][Nn][Dd]:?%s*$') ~= nil
end

---The block that holds line `row`: its `#+BEGIN:` and `#+END:` lines.
---@param lines string[]
---@param row integer
---@return integer? first, integer? last
function M.find(lines, row)
  local first
  for i = row, 1, -1 do
    if M.begin_of(lines[i]) then
      first = i
      break
    end
    if i < row and M.is_end(lines[i]) then
      return nil
    end
  end
  if not first then
    return nil
  end
  for i = first + 1, #lines do
    if M.is_end(lines[i]) then
      return first, i
    end
    if M.begin_of(lines[i]) then
      return nil
    end
  end
  return nil
end

---Every block of the text, first to last.
---@param lines string[]
---@return { first: integer, last: integer }[]
function M.all(lines)
  local result = {}
  local i = 1
  while i <= #lines do
    if M.begin_of(lines[i]) then
      local first, last = M.find(lines, i)
      if first and last then
        table.insert(result, { first = first, last = last })
        i = last
      end
    end
    i = i + 1
  end
  return result
end

---The text with the block at `row` written again.
---@param lines string[]
---@param row integer any line of the block
---@param filename? string
---@return string[]? lines, string? problem, integer? first line of the block, integer? its last line, table<integer, string>? changed lines outside the block
function M.updated(lines, row, filename)
  local first, last = M.find(lines, row)
  if not first then
    return nil, 'Not at a dynamic block'
  end
  local name, param_text, indent = M.begin_of(lines[first])
  local writer = M.writers[name]
  if not writer then
    return nil, ('No writer for dynamic blocks named "%s"'):format(name)
  end
  local params, quoted = M.parse_params(param_text)
  local context = {
    lines = lines,
    row = first,
    filename = filename,
    content = vim.list_slice(lines, first + 1, last - 1),
    indent = indent,
    quoted = quoted,
    -- lines outside the block a writer changes (column view stores summaries): { row, text }
    edits = {},
  }
  local ok, content, problem = pcall(writer, params, context)
  if not ok then
    return nil, tostring(content):gsub('^.-:%d+: ', '')
  end
  if not content then
    return nil, problem or 'The block could not be written'
  end
  local changed = {}
  for _, edit in ipairs(context.edits) do
    if edit.row < first or edit.row > last then
      changed[edit.row] = edit.text
    end
  end
  local result = {}
  for i = 1, first do
    result[i] = changed[i] or lines[i]
  end
  for _, line in ipairs(content) do
    table.insert(result, line == '' and '' or (indent .. line))
  end
  local new_last = #result + 1
  for i = last, #lines do
    table.insert(result, changed[i] or lines[i])
  end
  return result, nil, first, new_last, changed
end

---Write the lines a writer changed outside its block into the buffer.
local function apply_edits(changed)
  for row, text in pairs(changed or {}) do
    if vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] ~= text then
      vim.api.nvim_buf_set_lines(0, row - 1, row, false, { text })
    end
  end
end

local function warn(message)
  vim.notify('[orgplus] ' .. message, vim.log.levels.WARN)
end

---Write the block at the cursor again (Emacs: C-c C-x C-u, or C-c C-c on its first line).
---@return boolean done false when the cursor is in no block
function M.update_at_cursor()
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local first, last = M.find(lines, cursor[1])
  if not first then
    return false
  end
  local result, problem, _, new_last, changed = M.updated(lines, cursor[1], vim.api.nvim_buf_get_name(0))
  if not result then
    warn(problem)
    return true
  end
  apply_edits(changed)
  local content = vim.list_slice(result, first + 1, new_last - 1)
  if not vim.deep_equal(content, vim.list_slice(lines, first + 1, last - 1)) then
    vim.api.nvim_buf_set_lines(0, first, last - 1, false, content)
  end
  vim.api.nvim_win_set_cursor(0, { first, cursor[1] == first and cursor[2] or 0 })
  return true
end

---Write every block of the buffer again (Emacs: org-update-all-dblocks).
---@return integer count of blocks written
function M.update_all()
  local count = 0
  local filename = vim.api.nvim_buf_get_name(0)
  local view = vim.fn.winsaveview()
  -- last to first, so that the lines of the blocks above stay where they are
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local blocks = M.all(lines)
  for i = #blocks, 1, -1 do
    lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    local block = blocks[i]
    local result, problem, first, new_last, changed = M.updated(lines, block.first, filename)
    if result then
      apply_edits(changed)
      local content = vim.list_slice(result, first + 1, new_last - 1)
      if not vim.deep_equal(content, vim.list_slice(lines, block.first + 1, block.last - 1)) then
        vim.api.nvim_buf_set_lines(0, block.first, block.last - 1, false, content)
      end
      count = count + 1
    else
      warn(('line %d: %s'):format(block.first, problem))
    end
  end
  vim.fn.winrestview(view)
  return count
end

---Put a new, empty block after the cursor line and write it.
---@param name string
---@param params? string
function M.insert(name, params)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local begin = '#+BEGIN: ' .. name .. ((params and params ~= '') and (' ' .. params) or '')
  vim.api.nvim_buf_set_lines(0, row, row, false, { begin, '#+END:' })
  vim.api.nvim_win_set_cursor(0, { row + 1, 0 })
  M.update_at_cursor()
end

return M
