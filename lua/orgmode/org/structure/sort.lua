-- Sorting the children of an entry, the top-level entries of a file, or the
-- items of a plain list (Emacs: org-sort, org-sort-entries, org-sort-list).
local outline = require('orgmode.files.outline')
local list = require('orgmode.org.structure.list')

local M = {}

M.entry_types = 'anptsdcork'
M.list_types = 'antx'

--- Seconds of the first timestamp in TEXT matching PATTERN, or nil.
local function seconds(text, pattern)
  local stamp = text:match(pattern)
  if not stamp then
    return nil
  end
  local y, m, d = stamp:match('(%d%d%d%d)%-(%d%d)%-(%d%d)')
  if not y then
    return nil
  end
  local h, mi = stamp:match('(%d%d?):(%d%d)')
  return os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = tonumber(h) or 0, min = tonumber(mi) or 0, sec = 0 })
end

local active = '<(%d%d%d%d%-%d%d%-%d%d[^>\n]*)>'
local inactive = '%[(%d%d%d%d%-%d%d%-%d%d[^%]\n]*)%]'

--- First active timestamp in TEXT, else the first of any kind.
local function first_time(text)
  local at_active = text:find(active)
  if at_active then
    return seconds(text, active)
  end
  return seconds(text, inactive)
end

--- Text as displayed: a link is replaced by its description.
local function displayed(text)
  text = text:gsub('%[%[[^%]]-%]%[([^%]]-)%]%]', '%1')
  return (text:gsub('%[%[([^%]]-)%]%]', '%1'))
end

--- What Emacs' string-to-number gives: the number TEXT starts with, else 0.
local function number(text)
  local found = text:match('^%s*([+-]?%d+%.?%d*)') or text:match('^%s*([+-]?%.%d+)')
  return tonumber(found) or 0
end

--- Stable sort of RECORDS by their key; DESCENDING keeps equal keys in their
--- original order as well (as Emacs' sort-subr does).
local function sorted(records, descending)
  for n, record in ipairs(records) do
    record.position = n
  end
  table.sort(records, function(a, b)
    if a.key ~= b.key then
      if descending then
        return a.key > b.key
      end
      return a.key < b.key
    end
    return a.position < b.position
  end)
  return records
end

--- Minutes clocked in LINES[first..last]: an entry with all below it
--- (Emacs: org-clock-sum-current-item). A clock still running counts nothing.
local function clocked(lines, first, last)
  local total = 0
  local function at(y, mo, d, h, mi)
    return os.time({ year = tonumber(y), month = tonumber(mo), day = tonumber(d), hour = tonumber(h), min = tonumber(mi), sec = 0 })
  end
  local stamp = '%[(%d%d%d%d)%-(%d%d)%-(%d%d)[^%]]-(%d%d?):(%d%d)%]'
  for j = first, last do
    local line = lines[j]
    if line:match('^%s*CLOCK:') then
      local y1, mo1, d1, h1, mi1, y2, mo2, d2, h2, mi2 = line:match(stamp .. '%-%-' .. stamp)
      if y1 then
        total = total + math.floor((at(y2, mo2, d2, h2, mi2) - at(y1, mo1, d1, h1, mi1)) / 60 + 0.5)
      else
        local hours, minutes = line:match('=>%s*(%d+):(%d%d)')
        if hours then
          total = total + tonumber(hours) * 60 + tonumber(minutes)
        end
      end
    end
  end
  return total
end

--- Value an entry is sorted by.
---@param entry string[] lines of the entry, heading first, up to its first child
---@param kind string lower-case sorting type
---@param ctx { now: number, keywords?: string[], done?: table<string, boolean>, priority_default?: string, property?: string }
local function entry_key(entry, kind, ctx)
  local heading = entry[1]
  local set = {}
  for _, word in ipairs(ctx.keywords or {}) do
    set[word] = true
  end
  local title, todo, priority = outline.parts(heading, set)
  if kind == 'a' then
    return displayed(title):lower()
  elseif kind == 'n' then
    return number(displayed(title))
  elseif kind == 'p' then
    return (priority or ctx.priority_default or 'B'):byte()
  elseif kind == 'o' then
    -- Open states in their order, then entries without a state, then the
    -- done states from last to first.
    local rank = 0
    for n, word in ipairs(ctx.keywords or {}) do
      if word == todo then
        rank = #ctx.keywords - n + 1
      end
    end
    if todo and ctx.done and ctx.done[todo] then
      return 99 + rank
    end
    return 99 - rank
  end
  local text = table.concat(entry, '\n')
  if kind == 't' then
    return first_time(text) or ctx.now
  elseif kind == 'c' then
    for _, line in ipairs(entry) do
      local stamp = line:match('^[ \t]*(%[%d%d%d%d%-%d%d%-%d%d[^%]]*%])')
      if stamp then
        return seconds(stamp, inactive) or ctx.now
      end
    end
    return ctx.now
  elseif kind == 's' or kind == 'd' then
    local planning = entry[2] and outline.planning(entry[2]) or {}
    local date = planning[kind == 's' and 'SCHEDULED' or 'DEADLINE']
    return date and seconds('<' .. date.text .. '>', active) or ctx.now
  elseif kind == 'r' then
    return outline.properties(entry, 1)[(ctx.property or ''):upper()] or ''
  end
  error('Invalid sorting type: ' .. kind, 0)
end

--- Sort the entries below the cursor line I: the children of the entry it
--- is in, or the top-level entries when it is before the first heading.
--- TYPE is one of `anptsdcork`; a capital letter sorts in reverse.
---@param lines string[]
---@param i integer
---@param type string
---@param ctx? table see entry_key
---@return string[] | nil lines the whole buffer, sorted
---@return string | nil error
function M.entries(lines, i, type, ctx)
  ctx = ctx or {}
  ctx.now = ctx.now or os.time()
  local kind = type:lower()
  if not M.entry_types:find(kind, 1, true) or #kind ~= 1 then
    return nil, 'Invalid sorting type: ' .. type
  end

  local head = outline.heading_above(lines, i)
  local first, last
  if head then
    first = head + 1
    -- The blank lines after the subtree stay where they are, except one.
    last = outline.subtree_text_end(lines, head)
    if last < outline.subtree_end(lines, head) then
      last = last + 1
    end
  else
    first, last = 1, #lines
  end
  local start = outline.next_heading(lines, first - 1)
  if not start or start > last then
    return nil, 'Nothing to sort'
  end
  local level = outline.level(lines[start])

  local records = {}
  for j = start, last do
    local other = outline.level(lines[j])
    if other and other < level then
      return nil, 'Region to sort contains a level above the first entry'
    end
    if other == level then
      table.insert(records, { first = j })
    end
  end
  for n, record in ipairs(records) do
    record.last = records[n + 1] and records[n + 1].first - 1 or last
    local entry = {}
    for j = record.first, record.last do
      if j > record.first and outline.level(lines[j]) then
        break
      end
      table.insert(entry, lines[j])
    end
    if kind == 'k' then
      record.key = clocked(lines, record.first, record.last)
    else
      record.key = entry_key(entry, kind, ctx)
    end
  end

  local out = {}
  vim.list_extend(out, lines, 1, start - 1)
  for _, record in ipairs(sorted(records, kind ~= type)) do
    vim.list_extend(out, lines, record.first, record.last)
  end
  vim.list_extend(out, lines, last + 1)
  return out
end

--- Value a list item is sorted by.
local function item_key(line, kind, now)
  local box, text = line:match('^[ \t]*[-+*0-9.)]+([ \t]+%[[- X]%])[ \t]+(.*)$')
  if not box then
    box, text = '', line:match('^[ \t]*[-+*0-9.)]+[ \t]+(.*)$')
  end
  if not text then
    return ({ a = '', n = 0, t = now, x = '' })[kind]
  end
  if kind == 'a' then
    return displayed(text):lower()
  elseif kind == 'n' then
    return number(displayed(text))
  elseif kind == 't' then
    return first_time(line) or now
  elseif kind == 'x' then
    return box
  end
  error('Invalid sorting type: ' .. kind, 0)
end

--- Sort the items of the list the item on line I belongs to. TYPE is one of
--- `antx` (x: by checkbox); a capital letter sorts in reverse. A numbered
--- list is renumbered.
---@return string[] | nil lines, string | nil error
function M.items(lines, i, type, ctx)
  local now = ctx and ctx.now or os.time()
  local kind = type:lower()
  if not M.list_types:find(kind, 1, true) or #kind ~= 1 then
    return nil, 'Invalid sorting type: ' .. type
  end
  local found = list.at(lines, i)
  if not found then
    return nil, 'Not at a list item'
  end

  -- An item is sorted with its text; the blank lines between two items stay
  -- between the same positions.
  local records, gaps = {}, {}
  for n, item in ipairs(found.items) do
    local text = {}
    vim.list_extend(text, lines, item.first, item.text_last)
    records[n] = { lines = text, key = item_key(lines[item.first], kind, now) }
    gaps[n] = {}
    vim.list_extend(gaps[n], lines, item.text_last + 1, item.last)
  end

  local body = {}
  for n, record in ipairs(sorted(records, kind ~= type)) do
    vim.list_extend(body, record.lines)
    vim.list_extend(body, gaps[n])
  end
  local out = {}
  vim.list_extend(out, lines, 1, found.first - 1)
  vim.list_extend(out, body)
  vim.list_extend(out, lines, found.last + 1)
  local again = list.at(out, found.first)
  if again then
    local numbered = list.renumbered(out, again)
    local fixed = {}
    vim.list_extend(fixed, out, 1, again.first - 1)
    vim.list_extend(fixed, numbered)
    vim.list_extend(fixed, out, again.last + 1)
    out = fixed
  end
  return out
end

local function warn(msg)
  vim.notify('[org] ' .. msg, vim.log.levels.WARN)
end

-- Replaced in tests.
M._read_key = function(prompt)
  vim.api.nvim_echo({ { prompt } }, false, {})
  local ok, key = pcall(vim.fn.getcharstr)
  vim.cmd('redraw')
  vim.api.nvim_echo({ { '' } }, false, {})
  return ok and key or nil
end
M._read_text = function(prompt)
  local ok, text = pcall(vim.fn.input, prompt)
  return ok and text or nil
end

--- Replace the buffer lines that differ, so that marks and folds outside the
--- sorted part are left alone.
local function apply(old, new)
  local first = 1
  while first <= #old and old[first] == new[first] do
    first = first + 1
  end
  local tail = 0
  while tail < #old - first + 1 and tail < #new - first + 1 and old[#old - tail] == new[#new - tail] do
    tail = tail + 1
  end
  if first > #old - tail and first > #new - tail then
    return
  end
  local replacement = {}
  vim.list_extend(replacement, new, first, #new - tail)
  vim.api.nvim_buf_set_lines(0, first - 1, #old - tail, false, replacement)
end

--- Sort what the cursor is on: the list when it is on an item, otherwise the
--- children of the entry (or the top-level entries of the file).
---@param type? string asked for when not given
function M.sort(type)
  local lines = outline.buf_lines()
  local lnum = vim.fn.line('.')
  local on_item = list.item(lines[lnum] or '') ~= nil and not outline.stars(lines[lnum])
  local view = vim.fn.winsaveview()
  local result, err
  if on_item then
    type = type or M._read_key('Sort list: [a]lpha  [n]umeric  [t]ime  [x]checked   A/N/T/X means reversed: ')
    if not type or type == '\27' then
      return
    end
    result, err = M.items(lines, lnum, type)
  else
    local what = outline.heading_above(lines, lnum) and 'children' or 'top-level entries'
    type = type or M._read_key(('Sort %s: [a]lpha  [n]umeric  [p]riority  p[r]operty  todo[o]rder  [t]ime  [s]cheduled  [d]eadline  [c]reated  cloc[k]ing   capital means reversed: '):format(what))
    if not type or type == '\27' then
      return
    end
    local ctx = {}
    local config = require('orgmode.config')
    local file = require('orgmode').files:get_current_file()
    local keywords = file and file:get_todo_keywords() or config:get_todo_keywords()
    ctx.keywords, ctx.done = {}, {}
    for _, keyword in ipairs(keywords:all()) do
      table.insert(ctx.keywords, keyword.value)
      ctx.done[keyword.value] = keyword.type == 'DONE'
    end
    ctx.priority_default = config.org_priority_default
    if type:lower() == 'r' then
      ctx.property = M._read_text('Property: ')
      if not ctx.property or ctx.property == '' then
        return
      end
    end
    result, err = M.entries(lines, lnum, type, ctx)
  end
  if not result then
    return warn(err)
  end
  apply(lines, result)
  vim.fn.winrestview(view)
end

return M
