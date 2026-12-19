-- Values of source blocks: reading what a program printed, and writing a
-- value as the lines of a result. Follows ob-core.el (org-babel-read,
-- org-babel-import-elisp-from-file, org-babel-script-escape,
-- org-babel-insert-result); compared with Emacs in the tests.
local Align = require('orgmode.org.dblock.align')

local M = {}

---A rule between the rows of a table
M.hline = setmetatable({}, {
  __tostring = function()
    return 'hline'
  end,
})

local Number = {}
Number.__index = Number
Number.__tostring = function(self)
  return self.text
end

---@param value any
---@return boolean
function M.is_number(value)
  return getmetatable(value) == Number
end

---@param value any
---@return boolean
function M.is_list(value)
  return type(value) == 'table' and value ~= M.hline and not M.is_number(value)
end

local function float_text(value)
  if value ~= value then
    return '0.0e+NaN'
  end
  local text
  -- as Emacs: fifteen digits, more only when they are needed
  for precision = 15, 17 do
    text = ('%.' .. precision .. 'g'):format(value)
    if tonumber(text) == value then
      break
    end
  end
  if not text:find('[%.e]') then
    text = text .. '.0'
  end
  return text
end

---A number, keeping how Emacs prints it (`2.0` stays `2.0`).
---@param value number
---@param float? boolean
function M.number(value, float)
  local text
  if float then
    text = float_text(value)
  else
    text = ('%d'):format(value)
  end
  return setmetatable({ value = value, text = text, float = float or false }, Number)
end

---The number a text stands for, as Emacs reads it, or nil.
---@param text string
function M.to_number(text)
  if type(text) ~= 'string' then
    return nil
  end
  local trimmed = vim.trim(text)
  if trimmed:find('%s') or not text:match('^[0-9e%.%+ %-]+$') then
    return nil
  end
  if trimmed:match('^[+-]?%d+%.?$') then
    local digits = trimmed:gsub('%.$', '')
    local value = tonumber(digits)
    if math.abs(value) < 2 ^ 53 then
      return M.number(value)
    end
    -- too large for a float to hold exactly: keep the digits
    local sign, rest = digits:match('^([+-]?)0*(%d+)$')
    return setmetatable({ value = value, text = (sign == '-' and '-' or '') .. rest, float = false }, Number)
  end
  if
    trimmed:match('^[+-]?%d+%.%d+$')
    or trimmed:match('^[+-]?%.%d+$')
    or trimmed:match('^[+-]?%d+%.?%d*e[+-]?%d+$')
    or trimmed:match('^[+-]?%.%d+e[+-]?%d+$')
  then
    local value = tonumber(trimmed)
    if value then
      return M.number(value, true)
    end
  end
  return nil
end

---A cell as a value: a number when it looks like one, a quoted string
---without its quotes, else the text.
---@param cell any
function M.read(cell)
  if type(cell) ~= 'string' or not cell:find('%S') then
    return cell
  end
  local number = M.to_number(cell)
  if number then
    return number
  end
  local quoted = cell:match('^%s*"(.*)"%s*$')
  if quoted and not quoted:gsub('\\.', ''):find('"') then
    return (quoted:gsub('\\(.)', function(c)
      return c == 'n' and '\n' or c == 't' and '\t' or c
    end))
  end
  return cell
end

---Like `read`, for a cell of an imported table: quotes around it go first.
function M.string_read(cell)
  if type(cell) == 'string' then
    local inner = cell:match('^%s*"(.+)"%s*$')
    if inner then
      return M.read(inner)
    end
  end
  return M.read(cell)
end

---The text of a value in a table cell or a list item.
---@param value any
---@return string
function M.text(value)
  if value == nil then
    return ''
  end
  if M.is_list(value) then
    local parts = {}
    for _, item in ipairs(value) do
      table.insert(parts, M.text(item))
    end
    return '(' .. table.concat(parts, ' ') .. ')'
  end
  return tostring(value)
end

---A value as Emacs prints it with %S: strings in quotes.
function M.sexp(value)
  if type(value) == 'string' then
    return '"' .. value:gsub('\\', '\\\\'):gsub('"', '\\"') .. '"'
  end
  return M.text(value)
end

local function split_lines(text)
  local lines = vim.split(text, '\n', { plain = true })
  while #lines > 0 and lines[#lines] == '' do
    table.remove(lines)
  end
  return lines
end

local function csv_row(line)
  local cells = {}
  local pos = 1
  while pos <= #line + 1 do
    local quoted, after = line:match('^%s*"([^"]*)"()', pos)
    local cell
    if quoted then
      cell = quoted
      pos = after
      local rest = line:match('^[^,]*', pos)
      cell = cell .. rest
      pos = pos + #rest
    else
      cell = line:match('^[^,]*', pos)
      pos = pos + #cell
    end
    table.insert(cells, vim.trim(cell))
    if line:sub(pos, pos) == ',' then
      pos = pos + 1
      if pos > #line then
        table.insert(cells, '')
        break
      end
    else
      break
    end
  end
  return cells
end

---What a program printed, as a table when it has columns, else as text
---(org-babel-import-elisp-from-file with the separator `babel-auto`).
---@param text string
---@param separator? 'tab' only tabs separate the cells
---@return any value a scalar, or a list of rows
function M.import(text, separator)
  local lines = split_lines(text)
  if #lines == 0 then
    return nil
  end
  local all_tabs, all_commas = true, true
  for _, line in ipairs(lines) do
    all_tabs = all_tabs and line:find('\t', 1, true) ~= nil
    all_commas = all_commas and line:find(',', 1, true) ~= nil
  end
  if separator == 'tab' then
    all_commas = false
  end
  local rows = {}
  for _, line in ipairs(lines) do
    local cells
    if separator == 'tab' or all_tabs then
      cells = vim.split(line, '\t', { plain = true })
    elseif all_commas then
      cells = csv_row(line)
    elseif #lines == 1 then
      cells = { line }
    else
      cells = vim.split((line:gsub('^ +', '')), ' *\t *', {})
      local out = {}
      for _, part in ipairs(cells) do
        vim.list_extend(out, vim.split(part, ' +', {}))
      end
      cells = out
    end
    local row = {}
    for i, cell in ipairs(cells) do
      row[i] = M.string_read(vim.trim(cell))
    end
    table.insert(rows, row)
  end
  if #rows == 1 and #rows[1] == 1 then
    return rows[1][1]
  end
  return rows
end

---A list written as Python, Ruby or JavaScript write one, as a value.
---`[1, 'a', (2, 3)]`. Returns nil when the text is not such a list.
---@param text string
---@return any[] | nil
local function script_list(text)
  local pos = 1
  local function skip()
    pos = text:find('[^%s,]', pos) or (#text + 1)
  end
  local parse
  local function parse_string(quote)
    local out = {}
    pos = pos + 1
    while pos <= #text do
      local c = text:sub(pos, pos)
      if c == '\\' then
        local n = text:sub(pos + 1, pos + 1)
        table.insert(out, n == 'n' and '\n' or n == 't' and '\t' or n)
        pos = pos + 2
      elseif c == quote then
        pos = pos + 1
        return table.concat(out)
      else
        table.insert(out, c)
        pos = pos + 1
      end
    end
    error('unterminated string')
  end
  parse = function()
    skip()
    local c = text:sub(pos, pos)
    if c == '[' or c == '(' or c == '{' then
      pos = pos + 1
      local list = {}
      while true do
        skip()
        local d = text:sub(pos, pos)
        if d == '' then
          error('unterminated list')
        end
        if d == ']' or d == ')' or d == '}' then
          pos = pos + 1
          return list
        end
        table.insert(list, parse())
      end
    elseif c == '"' or c == "'" then
      return parse_string(c)
    elseif c == '\\' then
      error('backslash outside a string')
    end
    local token = text:match('^[^%s,%[%]%(%){}"\']+', pos)
    if not token then
      error('unexpected character')
    end
    pos = pos + #token
    return M.to_number(token) or { symbol = token }
  end
  local ok, value = pcall(parse)
  if not ok then
    return nil
  end
  skip()
  if pos <= #text then
    return nil
  end
  return value
end

local function without_symbols(value)
  if type(value) == 'table' and value.symbol then
    return value.symbol
  end
  if M.is_list(value) then
    for i, item in ipairs(value) do
      value[i] = without_symbols(item)
    end
  end
  return value
end

---The value a script wrote (org-babel-script-escape): a list when the
---text is one, a number when it is one, else the text.
---@param text string
---@param none_is_hline? boolean a top-level `None` becomes a rule (Python)
function M.script(text, none_is_hline)
  local first, last = text:sub(1, 1), text:sub(-1)
  if #text >= 2 and ((first == '[' and last == ']') or (first == '{' and last == '}') or (first == '(' and last == ')')) then
    local list = script_list(text)
    if list then
      if none_is_hline then
        for i, item in ipairs(list) do
          if type(item) == 'table' and item.symbol == 'None' then
            list[i] = M.hline
          end
        end
      end
      return without_symbols(list)
    end
    return text
  end
  return M.read(text)
end

--------------------------------------------------------------------------
-- Writing a result

M.min_lines_for_block = 10

local function escape_code(line)
  if line:match('^%s*,*%*') or line:match('^%s*,*#%+') then
    return (line:gsub('^(%s*)', '%1,', 1))
  end
  return line
end

local function is_row(value)
  return value == M.hline or M.is_list(value)
end

---The rows of a list value, as Emacs makes a table of it.
---@param value any[]
---@return any[] rows
function M.rows(value)
  local all = true
  for _, item in ipairs(value) do
    all = all and is_row(item)
  end
  if all and #value > 0 then
    return value
  end
  return { value }
end

---@param rows any[]
---@return string[]
function M.table_lines(rows)
  local lines = {}
  for _, row in ipairs(rows) do
    if row == M.hline then
      table.insert(lines, '|-')
    else
      local cells = {}
      for _, cell in ipairs(row) do
        local text = M.text(cell):gsub('\n', ' ')
        table.insert(cells, (text:gsub('|', '\\vert{}')))
      end
      table.insert(lines, '| ' .. table.concat(cells, ' | ') .. ' |')
    end
  end
  return Align.align(lines)
end

local function examplify(lines)
  if #lines == 0 then
    return {}
  end
  if #lines >= M.min_lines_for_block then
    local out = { '#+begin_example' }
    for _, line in ipairs(lines) do
      table.insert(out, escape_code(line))
    end
    table.insert(out, '#+end_example')
    return out
  end
  local out = {}
  for _, line in ipairs(lines) do
    table.insert(out, ': ' .. line)
  end
  return out
end

local function has(params, word)
  return vim.tbl_contains(params, word)
end

---The lines written below `#+RESULTS:` for a value.
---@param value any nil, a string, a number or a list
---@param result_params string[] the words of `:results`
---@param info? { lang?: string, wrap?: string | boolean, file_desc?: string | boolean }
---@return string[]
function M.result_lines(value, result_params, info)
  info = info or {}
  if M.is_number(value) then
    value = tostring(value)
  end
  if type(value) == 'string' and has(result_params, 'file') then
    local path = value
    local desc = info.file_desc
    if desc == true then
      desc = path
    end
    value = desc and ('[[file:%s][%s]]'):format(path, desc) or ('[[file:%s]]'):format(path)
  end
  local lines
  local tabular = false
  if M.is_list(value) and #value == 0 then
    value = nil
  end
  if value == nil then
    lines = {}
  elseif has(result_params, 'list') then
    local items = value
    if type(value) == 'string' then
      items = vim.split(value, '\n', { plain = true, trimempty = true })
    end
    lines = {}
    for _, item in ipairs(items) do
      local text
      if type(item) == 'string' then
        text = item
      elseif M.is_list(item) then
        local parts = {}
        for _, x in ipairs(item) do
          table.insert(parts, type(x) == 'string' and x or M.sexp(x))
        end
        text = table.concat(parts, '\n  ')
      else
        text = M.sexp(item)
      end
      table.insert(lines, '- ' .. text)
    end
  elseif M.is_list(value) then
    tabular = true
    lines = M.table_lines(M.rows(value))
  else
    lines = vim.split(value, '\n', { plain = true })
    if lines[#lines] == '' then
      table.remove(lines)
    end
  end
  if value == nil then
    return lines
  end

  local function wrap(first, last, no_escape)
    local out = { first }
    for _, line in ipairs(lines) do
      table.insert(out, no_escape and line or escape_code(line))
    end
    table.insert(out, last)
    return out
  end

  local wrapper = info.wrap
  if wrapper ~= nil and wrapper ~= false then
    local full = wrapper == true and 'results' or wrapper
    local kind = full:match('^%S+') or 'results'
    if kind:lower() == 'nil' or kind:lower() == 'no' then
      wrapper = nil
    else
      local verbatim = ({ export = true, example = true, src = true })[kind:lower()]
      return wrap('#+begin_' .. full, '#+end_' .. kind, not verbatim)
    end
  end
  if has(result_params, 'html') then
    return wrap('#+begin_export html', '#+end_export')
  elseif has(result_params, 'latex') then
    return wrap('#+begin_export latex', '#+end_export')
  elseif has(result_params, 'org') then
    return wrap('#+begin_src org', '#+end_src')
  elseif has(result_params, 'code') then
    return wrap('#+begin_src ' .. (info.lang or 'none'), '#+end_src')
  elseif has(result_params, 'raw') then
    return lines
  elseif has(result_params, 'drawer') or has(result_params, 'wrap') then
    return wrap(':results:', ':end:', true)
  elseif not tabular and not has(result_params, 'file') and not has(result_params, 'list') then
    return examplify(lines)
  end
  return lines
end

--------------------------------------------------------------------------
-- Reading an org table or list back as a value

---@param lines string[] the lines of an org table
---@return any[] rows
function M.from_table(lines)
  local rows = {}
  for _, line in ipairs(lines) do
    if line:match('^%s*|[-+]') then
      table.insert(rows, M.hline)
    else
      local row = {}
      for _, cell in ipairs(Align.cells(line)) do
        table.insert(row, M.read(vim.trim(cell)))
      end
      table.insert(rows, row)
    end
  end
  return rows
end

return M
