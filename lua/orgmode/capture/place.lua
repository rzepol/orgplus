-- Where a capture that is not an entry goes (Emacs: the template types
-- `item`, `checkitem`, `table-line` and `plain`).
--
--   item, checkitem   into the first list of the target, at its end
--                     (`prepend`: at its start); without a list, after the
--                     text of the target
--   table-line        into the first table of the target, at its end
--                     (`prepend`: below its first rule, or at its top)
--   plain             after the text of the target (`prepend`: before it)
local M = {}

M.types = { entry = true, item = true, checkitem = true, ['table-line'] = true, plain = true }

---The template used when a type is given none.
M.default_template = { item = '- %?', checkitem = '- [ ] %?', ['table-line'] = '| %? |', plain = '%?' }

local function is_item(line)
  return line:match('^%s*[-+] ') ~= nil
    or line:match('^%s*[-+]$') ~= nil
    or line:match('^%s+%* ') ~= nil
    or line:match('^%s*%d+[.)] ') ~= nil
end

local function is_blank(line)
  return line:find('%S') == nil
end

local function indent_of(line)
  return #line:match('^%s*')
end

---The lines of the target's own text: after its heading up to the first
---entry below it. For a file, up to its first heading.
---@param lines string[]
---@param heading integer | nil line of the heading; nil for the top of the file
---@return integer first, integer last last is first - 1 when there is no text
function M.body(lines, heading)
  local first = (heading or 0) + 1
  local last = #lines
  for index = first, #lines do
    if lines[index]:match('^%*+ ') then
      last = index - 1
      break
    end
  end
  return first, last
end

---The first line after the planning line and the drawers of an entry.
local function after_meta(lines, first, last)
  local index = first
  if index <= last and lines[index]:match('^%s*%u+:%s*[<%[]') then
    local word = lines[index]:match('^%s*(%u+):')
    if word == 'SCHEDULED' or word == 'DEADLINE' or word == 'CLOSED' then
      index = index + 1
    end
  end
  while index <= last and lines[index]:match('^%s*:[%w_-]+:%s*$') and not lines[index]:match('^%s*:[Ee][Nn][Dd]:%s*$') do
    local close
    for j = index + 1, last do
      if lines[j]:match('^%s*:[Ee][Nn][Dd]:%s*$') then
        close = j
        break
      end
    end
    if not close then
      break
    end
    index = close + 1
  end
  return index
end

---The last line with text in FIRST..LAST; FIRST - 1 when there is none.
local function last_text(lines, first, last)
  for index = last, first, -1 do
    if not is_blank(lines[index]) then
      return index
    end
  end
  return first - 1
end

---Lines that are not text of the entry: inside a drawer or a block.
local function hidden_lines(lines, first, last)
  local hidden, closing = {}, nil
  for index = first, last do
    local low = lines[index]:lower()
    if closing then
      hidden[index] = true
      if low:match(closing) then
        closing = nil
      end
    else
      local block = low:match('^%s*#%+begin_(%S+)')
      if block then
        hidden[index] = true
        closing = '^%s*#%+end_' .. vim.pesc(block)
      elseif lines[index]:match('^%s*:[%w_-]+:%s*$') and not low:match('^%s*:end:%s*$') then
        hidden[index] = true
        closing = '^%s*:end:%s*$'
      end
    end
  end
  return hidden
end

---The first list of the text: the line of its first item, of its last
---line, and the indentation of its items.
local function first_list(lines, first, last)
  local hidden = hidden_lines(lines, first, last)
  local start
  for index = first, last do
    if not hidden[index] and is_item(lines[index]) then
      start = index
      break
    end
  end
  if not start then
    return nil
  end
  local indent = indent_of(lines[start])
  local finish = start
  local index = start + 1
  while index <= last do
    local line = lines[index]
    if is_blank(line) then
      -- two empty lines end a list
      if index + 1 > last or is_blank(lines[index + 1]) then
        break
      end
    elseif indent_of(line) > indent or (is_item(line) and indent_of(line) == indent) then
      finish = index
    else
      break
    end
    index = index + 1
  end
  return start, finish, indent
end

local function first_table(lines, first, last)
  local hidden = hidden_lines(lines, first, last)
  for index = first, last do
    if not hidden[index] and lines[index]:match('^%s*|') then
      local finish = index
      while finish < last and lines[finish + 1]:match('^%s*|') do
        finish = finish + 1
      end
      return index, finish
    end
  end
  return nil
end

---The text with its own common indentation replaced by INDENT blanks.
local function reindent(text, indent)
  local own
  for _, line in ipairs(text) do
    if not is_blank(line) then
      own = own and math.min(own, indent_of(line)) or indent_of(line)
    end
  end
  local out = {}
  for _, line in ipairs(text) do
    table.insert(out, is_blank(line) and '' or (string.rep(' ', indent) .. line:sub((own or 0) + 1)))
  end
  return out
end

---The captured text without empty lines around it.
local function trimmed(text)
  local first, last = 1, #text
  while first <= last and is_blank(text[first]) do
    first = first + 1
  end
  while last >= first and is_blank(text[last]) do
    last = last - 1
  end
  return vim.list_slice(text, first, last)
end

---Where the text goes.
---@param lines string[] the file
---@param heading integer | nil line of the target heading; nil for the file itself
---@param kind 'item' | 'checkitem' | 'table-line' | 'plain'
---@param text string[] what was captured
---@param prepend? boolean
---@return integer after the text is inserted after this line (0: at the top)
---@return string[] text as it is to be inserted
function M.place(lines, heading, kind, text, prepend)
  text = trimmed(text)
  local first, last = M.body(lines, heading)
  local top = after_meta(lines, first, last)
  local bottom = math.max(last_text(lines, first, last), top - 1)
  if kind == 'item' or kind == 'checkitem' then
    local start, finish, indent = first_list(lines, top, last)
    if start then
      return prepend and start - 1 or finish, reindent(text, indent)
    end
    return prepend and top - 1 or bottom, text
  end
  if kind == 'table-line' then
    local start, finish = first_table(lines, top, last)
    if start then
      local indent = indent_of(lines[start])
      if not prepend then
        return finish, reindent(text, indent)
      end
      for index = start, finish do
        if lines[index]:match('^%s*|%-') then
          return index, reindent(text, indent)
        end
      end
      return start - 1, reindent(text, indent)
    end
    return prepend and top - 1 or bottom, text
  end
  return prepend and top - 1 or bottom, text
end

return M
