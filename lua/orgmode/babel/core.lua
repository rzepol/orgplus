-- Source blocks as lines of text: finding them, their header arguments,
-- the values of their variables, and where their results go. Nothing here
-- runs a program or touches a buffer (see babel/lang.lua and babel/init.lua).
-- Follows ob-core.el and ob-ref.el.
local Value = require('orgmode.babel.value')

local M = {}

M.defaults = {
  { ':session', 'none' },
  { ':results', 'replace' },
  { ':exports', 'code' },
  { ':cache', 'no' },
  { ':noweb', 'no' },
  { ':hlines', 'no' },
  { ':tangle', 'no' },
}

local result_groups = {
  { 'file', 'list', 'vector', 'table', 'scalar', 'verbatim' },
  { 'raw', 'html', 'latex', 'org', 'code', 'pp', 'drawer', 'link', 'graphics' },
  { 'replace', 'silent', 'none', 'discard', 'append', 'prepend' },
  { 'output', 'value' },
}

local function lower_match(line, pattern)
  return line:lower():match(pattern)
end

local function is_blank(line)
  return line == nil or line:match('^%s*$') ~= nil
end

--------------------------------------------------------------------------
-- Header arguments

---`:key value` pairs of a header, in order.
---@param text string
---@return { [1]: string, [2]: string }[]
function M.parse_args(text)
  local pairs_found = {}
  local starts = {}
  local depth, quote = 0, nil
  local i = 1
  while i <= #text do
    local c = text:sub(i, i)
    if quote then
      if c == '\\' then
        i = i + 1
      elseif c == quote then
        quote = nil
      end
    elseif c == '"' then
      quote = c
    elseif c == '(' or c == '[' then
      depth = depth + 1
    elseif c == ')' or c == ']' then
      depth = math.max(depth - 1, 0)
    elseif c == ':' and depth == 0 and (i == 1 or text:sub(i - 1, i - 1):match('%s')) and text:match('^:%a[%w_%-]*', i) then
      table.insert(starts, i)
    end
    i = i + 1
  end
  for index, start in ipairs(starts) do
    local stop = (starts[index + 1] or (#text + 1)) - 1
    local key, value = text:sub(start, stop):match('^(:%a[%w_%-]*)%s*(.-)%s*$')
    table.insert(pairs_found, { key:lower(), value })
  end
  return pairs_found
end

---`a=1 b="x y" c=tbl[0,1]` as separate assignments.
---@param text string
---@return string[]
function M.split_vars(text)
  local out = {}
  local depth, quote = 0, nil
  local start = 1
  local i = 1
  while i <= #text do
    local c = text:sub(i, i)
    if quote then
      if c == '\\' then
        i = i + 1
      elseif c == quote then
        quote = nil
      end
    elseif c == '"' then
      quote = c
    elseif c == '(' or c == '[' then
      depth = depth + 1
    elseif c == ')' or c == ']' then
      depth = math.max(depth - 1, 0)
    elseif c:match('%s') and depth == 0 and text:match('^%s+[%a_][%w_%-]*=', i) then
      table.insert(out, vim.trim(text:sub(start, i - 1)))
      start = i + 1
    end
    i = i + 1
  end
  local last = vim.trim(text:sub(start))
  if last ~= '' then
    table.insert(out, last)
  end
  return out
end

local function unquote(value)
  local inner = value:match('^"(.*)"$')
  if inner then
    return (inner:gsub('\\(.)', '%1'))
  end
  return value
end

---@class OrgBabelParams
---@field values table<string, string> header arguments by key (`:dir`)
---@field vars { name: string, raw: string }[] in order, later ones replace earlier ones of the same name
---@field results string[] the words of `:results`

---@return OrgBabelParams
function M.new_params()
  return { values = {}, vars = {}, results = {} }
end

---@param params OrgBabelParams
---@param pairs_list { [1]: string, [2]: string }[]
function M.merge(params, pairs_list)
  for _, pair in ipairs(pairs_list) do
    local key, value = pair[1], pair[2]
    if key == ':var' then
      for _, assignment in ipairs(M.split_vars(value)) do
        local name, raw = assignment:match('^([^=%s]+)%s*=%s*(.*)$')
        if name then
          local replaced = false
          for _, var in ipairs(params.vars) do
            if var.name == name then
              var.raw = raw
              replaced = true
            end
          end
          if not replaced then
            table.insert(params.vars, { name = name, raw = raw })
          end
        end
      end
    elseif key == ':results' then
      for word in unquote(value):gmatch('%S+') do
        local group
        for _, candidates in ipairs(result_groups) do
          if vim.tbl_contains(candidates, word) then
            group = candidates
          end
        end
        if group then
          params.results = vim.tbl_filter(function(existing)
            return not vim.tbl_contains(group, existing)
          end, params.results)
        end
        if not vim.tbl_contains(params.results, word) then
          table.insert(params.results, word)
        end
      end
    else
      params.values[key] = unquote(value)
    end
  end
  return params
end

---@param params OrgBabelParams
---@param word string
function M.has_result(params, word)
  return vim.tbl_contains(params.results, word)
end

--------------------------------------------------------------------------
-- Blocks

local affiliated = { 'name', 'tblname', 'header', 'headers', 'caption', 'results', 'plot' }

local function affiliated_keyword(line)
  local key, value = line:match('^%s*#%+([%a_]+)%[?.-%]?:%s*(.-)%s*$')
  if not key then
    return nil
  end
  key = key:lower()
  if vim.tbl_contains(affiliated, key) or key:match('^attr_') then
    return key, value
  end
  return nil
end

local function strip_body(body)
  local indent
  for _, line in ipairs(body) do
    if line:find('%S') then
      local width = #line:match('^[ \t]*')
      indent = indent and math.min(indent, width) or width
    end
  end
  local out = {}
  for _, line in ipairs(body) do
    local text = line:sub((indent or 0) + 1)
    text = text:gsub('^(%s*),(,*[%*#])', '%1%2', 1)
    table.insert(out, text)
  end
  return out
end

---@class OrgBabelBlock
---@field kind 'src' | 'call'
---@field first integer first line, with the keywords above it
---@field begin integer the `#+begin_src` (or `#+call:`) line
---@field finish integer the `#+end_src` line (the same line for a call)
---@field lang? string
---@field header string the rest of the begin line
---@field headers string[] `#+HEADER:` lines above
---@field name? string
---@field indent string
---@field body string[]
---@field call? string the text of a call

---Every source block and call line.
---@param lines string[]
---@return OrgBabelBlock[]
function M.blocks(lines)
  local blocks = {}
  local row = 1
  local function with_affiliated(block)
    local first = block.begin
    while first > 1 do
      local key, value = affiliated_keyword(lines[first - 1])
      if not key then
        break
      end
      first = first - 1
      if key == 'name' or key == 'tblname' then
        block.name = value
      elseif key == 'header' or key == 'headers' then
        table.insert(block.headers, 1, value)
      elseif key == 'results' then
        -- a block that is the result of another one
        block.is_result = true
      end
    end
    block.first = first
    return block
  end
  while row <= #lines do
    local line = lines[row]
    local indent, lang, header = line:match('^(%s*)#%+[Bb][Ee][Gg][Ii][Nn]_[Ss][Rr][Cc]%s+(%S+)%s*(.-)%s*$')
    if not indent then
      indent = line:match('^(%s*)#%+[Bb][Ee][Gg][Ii][Nn]_[Ss][Rr][Cc]%s*$')
      lang, header = nil, ''
    end
    local call = line:match('^%s*#%+[Cc][Aa][Ll][Ll]:%s*(.-)%s*$')
    if indent then
      local finish = row + 1
      while finish <= #lines and not lower_match(lines[finish], '^%s*#%+end_src%s*$') do
        finish = finish + 1
      end
      if finish > #lines then
        break
      end
      local body = {}
      for i = row + 1, finish - 1 do
        table.insert(body, lines[i])
      end
      -- switches like -n or -r come before the header arguments
      local switches = header:match('^([^:]-)%s*:') or (header:find(':') and '' or header)
      table.insert(blocks, with_affiliated({
        kind = 'src', begin = row, finish = finish, lang = lang,
        header = vim.trim(header:sub(#switches + 1)), headers = {}, indent = indent, body = strip_body(body),
      }))
      row = finish + 1
    elseif call then
      table.insert(blocks, with_affiliated({
        kind = 'call', begin = row, finish = row, call = call, header = '', headers = {},
        indent = line:match('^%s*'), body = {},
      }))
      row = row + 1
    elseif lower_match(line, '^%s*#%+begin_example')
      or lower_match(line, '^%s*#%+begin_export')
      or lower_match(line, '^%s*#%+begin_comment') then
      -- what looks like a block inside another block is text
      local closing = '^%s*#%+end_' .. lower_match(line, '^%s*#%+begin_(%a+)')
      row = row + 1
      while row <= #lines and not lower_match(lines[row], closing) do
        row = row + 1
      end
      row = row + 1
    else
      row = row + 1
    end
  end
  return blocks
end

--------------------------------------------------------------------------
-- Results

local function results_keyword(line)
  local low = line:lower()
  local hash, name = low:match('^%s*#%+results%[(.-)%]:%s*(.-)%s*$')
  if not hash then
    name = low:match('^%s*#%+results:%s*(.-)%s*$')
  end
  if not name then
    return nil
  end
  local original = line:match(':%s*(.-)%s*$')
  return original, hash and hash:match('(%x+)$') or nil
end
M.results_keyword = results_keyword

---The last line of the result below a `#+RESULTS:` line (the line itself
---when there is none).
---@param lines string[]
---@param keyword integer
---@return integer
function M.result_end(lines, keyword)
  local row = keyword + 1
  local line = lines[row]
  if is_blank(line) then
    return keyword
  end
  if line:match('^%s*%[%[.-%]%]%s*$') then
    return row
  end
  local low = line:lower()
  local block = low:match('^%s*#%+begin_(%S+)')
  if block then
    local closing = '^%s*#%+end_' .. vim.pesc(block)
    for i = row + 1, #lines do
      if lines[i]:lower():match(closing) then
        return i
      end
    end
    return keyword
  end
  if low:match('^%s*:%S+:%s*$') then
    for i = row + 1, #lines do
      if lines[i]:lower():match('^%s*:end:%s*$') then
        return i
      end
    end
    return keyword
  end
  if low:match('^%s*\\begin{') then
    for i = row, #lines do
      if lines[i]:match('\\end{') then
        return i
      end
    end
    return keyword
  end
  local function run(pattern)
    local last = row
    while lines[last + 1] and lines[last + 1]:match(pattern) do
      last = last + 1
    end
    return last
  end
  if line:match('^%s*|') then
    return run('^%s*|')
  end
  if line:match('^%s*:%s') or line:match('^%s*:$') then
    local last = row
    while lines[last + 1] and (lines[last + 1]:match('^%s*:%s') or lines[last + 1]:match('^%s*:$')) do
      last = last + 1
    end
    return last
  end
  if line:match('^%s*[-+]%s') or line:match('^%s*%d+[.)]%s') then
    local indent = #line:match('^%s*')
    local last = row
    while lines[last + 1] and not is_blank(lines[last + 1]) do
      local next_line = lines[last + 1]
      local next_indent = #next_line:match('^%s*')
      if next_indent < indent or (next_indent == indent and not (next_line:match('^%s*[-+]%s') or next_line:match('^%s*%d+[.)]%s'))) then
        break
      end
      last = last + 1
    end
    return last
  end
  return keyword
end

---The `#+RESULTS:` line of a block, or nil.
---@param lines string[]
---@param block OrgBabelBlock
---@return integer | nil row, string? hash
function M.find_result(lines, block)
  if block.name then
    for row, line in ipairs(lines) do
      local name, hash = results_keyword(line)
      if name and name == block.name then
        return row, hash
      end
    end
    return nil
  end
  local row = block.finish + 1
  while lines[row] and is_blank(lines[row]) do
    row = row + 1
  end
  if lines[row] then
    local name, hash = results_keyword(lines[row])
    if name == '' then
      return row, hash
    end
  end
  return nil
end

---The lines with the result of a block written into them.
---@param lines string[]
---@param block OrgBabelBlock
---@param result string[] lines of the result
---@param params OrgBabelParams
---@param hash? string
---@return string[] lines, integer keyword row of the `#+RESULTS:` line
function M.put_result(lines, block, result, params, hash)
  local out = vim.list_slice(lines)
  local keyword = M.find_result(out, block)
  local indent = block.indent
  local keyword_line = indent .. '#+RESULTS' .. (hash and ('[' .. hash .. ']') or '') .. ':' .. (block.name and (' ' .. block.name) or '')
  if not keyword then
    local at = block.finish
    local new = { '', keyword_line }
    if not is_blank(out[at + 1]) then
      table.insert(new, '')
    end
    for i, line in ipairs(new) do
      table.insert(out, at + i, line)
    end
    keyword = at + 2
  else
    indent = out[keyword]:match('^%s*')
    out[keyword] = indent .. keyword_line:gsub('^%s*', '')
  end
  local last = M.result_end(out, keyword)
  local indented = {}
  for _, line in ipairs(result) do
    table.insert(indented, line == '' and '' or (indent .. line))
  end
  local at = keyword
  if M.has_result(params, 'append') then
    at = last
  elseif M.has_result(params, 'prepend') then
    at = keyword
  else
    for _ = keyword + 1, last do
      table.remove(out, keyword + 1)
    end
  end
  for i, line in ipairs(indented) do
    table.insert(out, at + i, line)
  end
  return out, keyword
end

---The lines without the result of a block.
---@param lines string[]
---@param block OrgBabelBlock
---@return string[] lines, boolean removed
function M.remove_result(lines, block)
  local keyword = M.find_result(lines, block)
  if not keyword then
    return lines, false
  end
  local out = vim.list_slice(lines)
  local last = M.result_end(out, keyword)
  for _ = keyword, last do
    table.remove(out, keyword)
  end
  -- the empty line that separated the result from the block
  if is_blank(out[keyword - 1]) and (is_blank(out[keyword]) or out[keyword] == nil) and keyword - 1 > block.finish then
    table.remove(out, keyword - 1)
  end
  return out, true
end

--------------------------------------------------------------------------
-- Reading named things

---The value of the element starting at a line: a table, a list, or text.
---@param lines string[]
---@param row integer
---@return any value, integer last
function M.read_element(lines, row)
  local line = lines[row]
  if is_blank(line) then
    return nil, row
  end
  local last = M.result_end(lines, row - 1)
  if last < row then
    -- a paragraph
    last = row
    while lines[last + 1] and not is_blank(lines[last + 1]) and not lines[last + 1]:match('^%s*#%+') and not lines[last + 1]:match('^%*+ ') do
      last = last + 1
    end
    local text = {}
    for i = row, last do
      table.insert(text, vim.trim(lines[i]))
    end
    return table.concat(text, '\n'), last
  end
  local slice = vim.list_slice(lines, row, last)
  if line:match('^%s*|') then
    return Value.from_table(slice), last
  end
  if line:match('^%s*%[%[') then
    local path = line:match('^%s*%[%[file:([^%]]+)%]') or line:match('^%s*%[%[([^%]]+)%]')
    return path, last
  end
  if line:match('^%s*:%s') or line:match('^%s*:$') then
    local text = {}
    for _, fixed in ipairs(slice) do
      table.insert(text, (fixed:gsub('^%s*: ?', '', 1)))
    end
    return table.concat(text, '\n'), last
  end
  if line:match('^%s*[-+]%s') or line:match('^%s*%d+[.)]%s') then
    local items = {}
    local indent = #line:match('^%s*')
    for _, item in ipairs(slice) do
      if #item:match('^%s*') == indent then
        local text = item:gsub('^%s*[-+]%s+', '', 1):gsub('^%s*%d+[.)]%s+', '', 1)
        table.insert(items, text)
      elseif #items > 0 then
        items[#items] = items[#items] .. '\n' .. vim.trim(item)
      end
    end
    return items, last
  end
  -- a block or a drawer: what is inside
  local inner = strip_body(vim.list_slice(slice, 2, #slice - 1))
  return table.concat(inner, '\n'), last
end

---@param lines string[]
---@param name string
---@return { block?: OrgBabelBlock, row?: integer } | nil
function M.find_named(lines, name)
  for _, block in ipairs(M.blocks(lines)) do
    if block.kind == 'src' and block.name == name then
      return { block = block }
    end
  end
  for row, line in ipairs(lines) do
    local value = line:match('^%s*#%+[Nn][Aa][Mm][Ee]:%s*(.-)%s*$') or line:match('^%s*#%+[Tt][Bb][Ll][Nn][Aa][Mm][Ee]:%s*(.-)%s*$')
    if value == name then
      local at = row + 1
      while lines[at] and affiliated_keyword(lines[at]) do
        at = at + 1
      end
      return { row = at }
    end
  end
  for row, line in ipairs(lines) do
    local result_name = results_keyword(line)
    if result_name and result_name == name then
      return { row = row + 1 }
    end
  end
  return nil
end

---One part of an index: `2`, `-1`, `1:3`, `*` or nothing.
local function index_part(list, part)
  part = vim.trim(part)
  local count = #list
  local function at(n)
    n = tonumber(n)
    return n < 0 and (count + n + 1) or (n + 1)
  end
  if part == '' or part == '*' then
    return 1, count, true
  end
  local from, to = part:match('^(-?%d*):(-?%d*)$')
  if from then
    return from == '' and 1 or at(from), to == '' and count or at(to), true
  end
  if part:match('^-?%d+$') then
    return at(part), at(part), false
  end
  error(('Invalid index `%s`'):format(part))
end

---`value[1,0]`, `value[0:2]`, `value[,1]`, counted from 0, negative from the end.
---@param value any
---@param index string
function M.index(value, index)
  local parts = vim.split(index, ',', { plain = true })
  local function apply(list, depth)
    if depth > #parts or not Value.is_list(list) then
      return list
    end
    local from, to, range = index_part(list, parts[depth])
    if not range then
      if list[from] == nil then
        error(('Index `%s` is outside the value'):format(index))
      end
      return apply(list[from], depth + 1)
    end
    local out = {}
    for i = from, to do
      table.insert(out, apply(list[i], depth + 1))
    end
    return out
  end
  return apply(value, 1)
end

---A literal in a `:var` or an argument: number, "string" or '(list).
---@param text string
---@return boolean is_literal, any value
function M.literal(text)
  text = vim.trim(text)
  local number = Value.to_number(text)
  if number then
    return true, number
  end
  if text:match('^".*"$') then
    return true, unquote(text)
  end
  local first = text:sub(1, 1)
  if first == "'" or first == '`' then
    local value = Value.script(text:sub(2))
    if Value.is_list(value) then
      return true, value
    end
    return true, text:sub(2)
  end
  if first == '(' or first == '[' then
    local value = Value.script(text)
    if Value.is_list(value) then
      return true, value
    end
  end
  return false, nil
end

--------------------------------------------------------------------------
-- Properties and file-wide header arguments

---Header arguments of the file and of the entries around a line, from
---the outermost in.
---@param lines string[]
---@param row integer
---@param lang? string
---@param outer? { lines: string[], row: integer }
---@return { [1]: string, [2]: string }[][] list of pair lists, weakest first
function M.inherited_args(lines, row, lang, outer)
  local out = outer and M.inherited_args(outer.lines, outer.row, lang) or {}
  local function add(key, value)
    key = key:lower()
    if key == 'header-args' or (lang and key == 'header-args:' .. lang:lower()) then
      table.insert(out, M.parse_args(value))
    end
  end
  -- A subtree export has already inherited file and parent settings
  -- from its original document, before the root heading was removed.
  if not outer then
    for _, line in ipairs(lines) do
      local key, value = line:match('^#%+[Pp][Rr][Oo][Pp][Ee][Rr][Tt][Yy]:%s*(%S+)%s+(.-)%s*$')
      if key then
        add(key, value)
      end
    end
  end
  -- the entries the line is in, innermost first
  local chain = {}
  local level = math.huge
  for i = row, 1, -1 do
    local stars = lines[i]:match('^(%*+)%s')
    if stars and #stars < level then
      level = #stars
      table.insert(chain, 1, i)
      if level == 1 then
        break
      end
    end
  end
  for _, heading in ipairs(chain) do
    local at = heading + 1
    while lines[at] and lines[at]:match('^%s*[A-Z]+:%s*[<%[]') do
      at = at + 1
    end
    if lines[at] and lines[at]:match('^%s*:PROPERTIES:%s*$') then
      at = at + 1
      while lines[at] and not lines[at]:match('^%s*:END:%s*$') do
        local key, value = lines[at]:match('^%s*:(%S+):%s*(.-)%s*$')
        if key then
          add(key, value)
        end
        at = at + 1
      end
    end
  end
  return out
end

---The header arguments of a block, everything merged.
---@param lines string[]
---@param block OrgBabelBlock
---@param extra? { [1]: string, [2]: string }[][] defaults of the language, between the general defaults and the file
---@param outer? { lines: string[], row: integer }
---@return OrgBabelParams
function M.params(lines, block, extra, outer)
  local params = M.new_params()
  M.merge(params, M.defaults)
  for _, pairs_list in ipairs(extra or {}) do
    M.merge(params, pairs_list)
  end
  for _, pairs_list in ipairs(M.inherited_args(lines, block.begin, block.lang, outer)) do
    M.merge(params, pairs_list)
  end
  for _, header in ipairs(block.headers) do
    M.merge(params, M.parse_args(header))
  end
  M.merge(params, M.parse_args(block.header))
  return params
end

---`name[header](arguments)[header]` of a call.
---@param text string
---@return { name: string, inside: string, args: string, outside: string } | nil
function M.parse_call(text)
  local name, rest = text:match('^([^%(%)%[%]%s]+)(.*)$')
  if not name then
    return nil
  end
  local inside = ''
  local bracket = rest:match('^%[(.-)%]')
  if bracket then
    inside = bracket
    rest = rest:sub(#bracket + 3)
  end
  local args = ''
  if rest:sub(1, 1) == '(' then
    local depth = 0
    for i = 1, #rest do
      local c = rest:sub(i, i)
      if c == '(' then
        depth = depth + 1
      elseif c == ')' then
        depth = depth - 1
        if depth == 0 then
          args = rest:sub(2, i - 1)
          rest = rest:sub(i + 1)
          break
        end
      end
    end
  else
    return nil
  end
  local outside = vim.trim(rest)
  local end_bracket = outside:match('^%[(.-)%]$')
  if end_bracket then
    outside = end_bracket
  end
  return { name = name, inside = inside, args = args, outside = outside }
end

---`a=1, b="x"` (or values alone, in the order of the block's variables).
---@param text string
---@return { name?: string, raw: string }[]
function M.split_arguments(text)
  local out = {}
  local depth, quote = 0, nil
  local start = 1
  local function push(stop)
    local part = vim.trim(text:sub(start, stop))
    if part ~= '' then
      local name, raw = part:match('^([%a_][%w_%-]*)%s*=%s*(.*)$')
      table.insert(out, name and { name = name, raw = raw } or { raw = part })
    end
  end
  for i = 1, #text do
    local c = text:sub(i, i)
    if quote then
      if c == quote and text:sub(i - 1, i - 1) ~= '\\' then
        quote = nil
      end
    elseif c == '"' then
      quote = c
    elseif c == '(' or c == '[' then
      depth = depth + 1
    elseif c == ')' or c == ']' then
      depth = depth - 1
    elseif c == ',' and depth == 0 then
      push(i - 1)
      start = i + 1
    end
  end
  push(#text)
  return out
end

return M
