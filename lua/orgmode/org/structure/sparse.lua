-- Sparse trees: fold the whole buffer, then open just enough to show the
-- lines that match (Emacs: org-sparse-tree).
local outline = require('orgmode.files.outline')
local folds = require('orgmode.org.structure.folds')

local M = {}
local visibility = require('orgmode.org.structure.visibility')

local ns = vim.api.nvim_create_namespace('orgplus_sparse')

---@class OrgplusSparseMatch
---@field lnum integer
---@field col? integer 0-based start of the highlighted text
---@field end_col? integer
---@field heading? boolean the match is the entry, not a place in its text

--- Lines matching a Vim regular expression; every match on a line is listed.
---@param lines string[]
---@param pattern string
---@return OrgplusSparseMatch[]
function M.regexp(lines, pattern)
  local ok, regex = pcall(vim.regex, pattern)
  if not ok then
    error('Invalid regular expression: ' .. pattern, 0)
  end
  local out = {}
  for i, line in ipairs(lines) do
    local offset = 0
    while offset <= #line do
      local from, to = regex:match_str(line:sub(offset + 1))
      if not from or to == from then
        break
      end
      table.insert(out, { lnum = i, col = offset + from, end_col = offset + to, heading = outline.level(line) ~= nil })
      offset = offset + to
    end
  end
  return out
end

--- Headings whose TODO keyword is in WANTED (a set).
---@return OrgplusSparseMatch[]
function M.todo(lines, wanted)
  local out = {}
  for i, line in ipairs(lines) do
    local stars, word = line:match('^(%*+ +)(%S+)')
    if stars and outline.level(line) and wanted[word] then
      table.insert(out, { lnum = i, col = #stars, end_col = #stars + #word, heading = true })
    end
  end
  return out
end

--- Entries with a planning date of KIND that TEST accepts.
---@param kind 'DEADLINE' | 'SCHEDULED' | 'both'
---@param test fun(day: string, line: string): boolean  day is YYYY-MM-DD
---@param skip? table<string, boolean> TODO keywords whose entries are left out
---@return OrgplusSparseMatch[]
function M.planned(lines, kind, test, skip)
  local out = {}
  for i, line in ipairs(lines) do
    local planning = outline.level(line) and lines[i + 1] and outline.planning(lines[i + 1])
    local word = line:match('^%*+ +(%S+)')
    if planning and not (skip and skip[word]) then
      for _, name in ipairs(kind == 'both' and { 'SCHEDULED', 'DEADLINE' } or { kind }) do
        local date = planning[name]
        local day = date and date.text:match('^%d%d%d%d%-%d%d%-%d%d')
        if day and test(day, lines[i + 1]) then
          table.insert(out, { lnum = i + 1, col = date.col, end_col = date.end_col })
        end
      end
    end
  end
  return out
end

-- Date searches can include several timestamps on the same line.
function M.dates(lines, kind, test)
  if kind ~= 'all' and kind ~= 'active' and kind ~= 'inactive' then
    return M.planned(lines, kind == 'both' and kind or kind:upper(), test)
  end
  local literal = require('orgmode.org.structure.pretty').literal_lines(lines)
  local matches = {}
  for row, line in ipairs(lines) do
    if not literal[row] and not line:match('^%s*#') then
      for start, open, day, close, after in line:gmatch('()([<%[])(%d%d%d%d%-%d%d%-%d%d)[^<>%[%]]*([>%]])()') do
        local active = open == '<' and close == '>'
        local inactive = open == '[' and close == ']'
        if ((active and kind ~= 'inactive') or (inactive and kind ~= 'active')) and test(day, line) then
          table.insert(
            matches,
            { lnum = row, col = start - 1, end_col = after - 1, heading = outline.level(line) ~= nil }
          )
        end
      end
    end
  end
  return matches
end

-- Recurring diary dates only have a next occurrence within a search
-- interval. Leave the unbounded before/after queries for literal dates.
local function include_diary(matches, from, to, kind)
  local Date = require('orgmode.objects.date')
  local Diary = require('orgmode.agenda.diary')
  local first, last = Date.from_string(from), Date.from_string(to)
  local file = require('orgmode').files:get_current_file()
  for _, item in ipairs(Diary.collect(file)) do
    local eligible = (kind == 'all' or kind == 'active') and item.kind ~= 'entry'
      or kind == item.kind
      or (kind == 'both' and (item.kind == 'scheduled' or item.kind == 'deadline'))
    if kind == 'due' then
      eligible = item.kind == 'deadline' and not item.headline:is_done()
    end
    if eligible and Diary.first_match(item.list, first, last) then
      table.insert(matches, { lnum = item.line, col = item.col, end_col = item.end_col })
    end
  end
  table.sort(matches, function(a, b)
    if a.lnum == b.lnum then
      return a.col < b.col
    end
    return a.lnum < b.lnum
  end)
end

--- Fold the buffer of the current window down to the matches.
---@param matches OrgplusSparseMatch[]
function M.show(matches)
  local buf = vim.api.nvim_get_current_buf()
  local view = vim.fn.winsaveview()
  M.clear(buf)
  folds.close_all()
  local items, keep = {}, {}
  for _, match in ipairs(matches) do
    folds.reveal(match.lnum, not match.heading)
    keep[match.lnum] = true
    if match.col then
      vim.api.nvim_buf_set_extmark(buf, ns, match.lnum - 1, match.col, {
        end_col = match.end_col,
        hl_group = 'OrgSparseMatch',
        priority = 200,
      })
    end
    table.insert(items, {
      bufnr = buf,
      lnum = match.lnum,
      col = (match.col or 0) + 1,
      text = vim.api.nvim_buf_get_lines(buf, match.lnum - 1, match.lnum, false)[1],
    })
  end
  -- Unmatched siblings stay folded. Only show matching body lines
  -- between the headings that had to be opened to reach a match.
  local first, in_entry
  local lines = outline.buf_lines(buf)
  for row, line in ipairs(lines) do
    local heading = outline.level(line)
    if heading then
      in_entry = true
    end
    if keep[row] or heading then
      if first then
        visibility.hide(first, row - 1)
      end
      first = nil
    elseif in_entry and not first and vim.fn.foldclosed(row) == -1 then
      first = row
    end
  end
  if first then
    visibility.hide(first, #lines)
  end
  -- :lnext and :lprevious step through the matches.
  vim.fn.setloclist(0, {}, ' ', { title = 'Org sparse tree', items = items })
  vim.fn.winrestview(view)
  if matches[1] then
    local line = vim.fn.line('.')
    if not keep[line] and not outline.level(lines[line]) and outline.heading_above(lines, line) then
      vim.api.nvim_win_set_cursor(0, { matches[1].lnum, matches[1].col or 0 })
    elseif vim.fn.foldclosed(line) ~= -1 then
      vim.api.nvim_win_set_cursor(0, { vim.fn.foldclosed(line), 0 })
    end
  end
  -- The highlights go when the buffer is next changed, as in Emacs.
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
    group = vim.api.nvim_create_augroup('orgplus_sparse_' .. buf, { clear = true }),
    buffer = buf,
    once = true,
    callback = function()
      M.clear(buf)
    end,
  })
  vim.api.nvim_echo({ { ('%d match%s'):format(#matches, #matches == 1 and '' or 'es') } }, false, {})
end

function M.clear(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  if vim.api.nvim_buf_is_valid(buf) then
    visibility.clear(buf)
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  end
end

--- Highlighted ranges in BUF as { lnum, col, end_col }; for tests.
function M.shown(buf)
  local out = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf or 0, ns, 0, -1, { details = true })) do
    table.insert(out, { mark[2] + 1, mark[3], mark[4].end_col })
  end
  return out
end

local function keywords()
  local config = require('orgmode.config')
  local file = require('orgmode').files:get_current_file()
  local all = file and file:get_todo_keywords() or config:get_todo_keywords()
  local open, done = {}, {}
  for _, keyword in ipairs(all:all()) do
    if keyword.type == 'DONE' then
      done[keyword.value] = true
    else
      open[keyword.value] = true
    end
  end
  return open, done
end

--- Entries of the current file matching a tags/property/TODO query.
---@return OrgplusSparseMatch[]
local function query(term)
  local Search = require('orgmode.files.elements.search')
  local file = require('orgmode').files:get_current_file()
  local out = {}
  if not file then
    return out
  end
  for _, headline in ipairs(file:apply_search(Search:new(term), false)) do
    table.insert(out, { lnum = headline:get_range().start_line, heading = true })
  end
  table.sort(out, function(a, b)
    return a.lnum < b.lnum
  end)
  return out
end

local function day_string(offset)
  return os.date('%Y-%m-%d', os.time() + (offset or 0) * 86400)
end

-- Replaced in tests.
M._read_key = function(prompt)
  vim.api.nvim_echo({ { prompt } }, false, {})
  local ok, key = pcall(vim.fn.getcharstr)
  vim.cmd('redraw')
  vim.api.nvim_echo({ { '' } }, false, {})
  return ok and key or nil
end
M._read_text = function(prompt, default)
  local ok, text = pcall(vim.fn.input, prompt, default or '')
  return ok and text ~= '' and text or nil
end

--- Build a sparse tree. KIND is asked for when not given:
---   r or /  regular expression     t  open TODO entries     T  one TODO keyword
---   m  tags/property/TODO match    p  property value
---   d  deadlines due soon or past  b / a  planned before / after a date
---@param kind? string
---@param arg? string the expression, keyword, query or date
function M.sparse_tree(kind, arg)
  local types = { 'both', 'all', 'scheduled', 'deadline', 'active', 'inactive', 'closed' }
  local date_type = require('orgmode.config').org_sparse_tree_default_date_type
  local pos = vim.fn.index(types, date_type) + 1
  if pos == 0 then
    pos, date_type = 1, 'auto'
  end
  while not kind or kind == 'c' do
    if kind == 'c' then
      pos = pos % #types + 1
      date_type = types[pos]
    end
    kind = M._read_key(
      'Sparse tree: [r]egexp [t]odo [T]odo keyword [m]atch [p]roperty [d]eadlines [b]efore [D]ates [a]fter [c]ycle dates ('
        .. date_type
        .. '): '
    )
    if not kind then
      return
    end
  end
  if date_type == 'auto' then
    date_type = kind == 'D' and 'all' or 'both'
  end
  if not kind or kind == '\27' then
    return
  end
  local lines = outline.buf_lines()
  local matches
  if kind == 'r' or kind == '/' then
    arg = arg or M._read_text('Regexp: ')
    if not arg then
      return
    end
    local ok, result = pcall(M.regexp, lines, arg)
    if not ok then
      return vim.notify('[org] ' .. result, vim.log.levels.WARN)
    end
    matches = result
  elseif kind == 't' then
    matches = M.todo(lines, (keywords()))
  elseif kind == 'T' then
    arg = arg or M._read_text('TODO keyword: ')
    if not arg then
      return
    end
    local wanted = {}
    for word in arg:gmatch('[^|%s]+') do
      wanted[word] = true
    end
    matches = M.todo(lines, wanted)
  elseif kind == 'm' then
    arg = arg or M._read_text('Match: ')
    if not arg then
      return
    end
    matches = query(arg)
  elseif kind == 'p' then
    local name = arg or M._read_text('Property: ')
    local value = name and not name:find('=') and M._read_text('Value: ')
    if not name or (not value and not name:find('=')) then
      return
    end
    matches = query(value and ('%s="%s"'):format(name, value) or name)
  elseif kind == 'd' then
    local _, done = keywords()
    local limit = day_string(require('orgmode.config').org_deadline_warning_days)
    matches = M.planned(lines, 'DEADLINE', function(day)
      return day <= limit
    end, done)
    include_diary(matches, day_string(), limit, 'due')
  elseif kind == 'b' or kind == 'a' then
    arg = arg or M._read_text('Date (YYYY-MM-DD): ', day_string())
    if not arg or not arg:match('^%d%d%d%d%-%d%d%-%d%d$') then
      return vim.notify('[org] Expected a date as YYYY-MM-DD', vim.log.levels.WARN)
    end
    matches = M.dates(lines, date_type, function(day)
      if kind == 'b' then
        return day < arg
      end
      return day > arg
    end)
  elseif kind == 'D' then
    -- timestamps between two dates, both included (Emacs: org-check-dates-range)
    local from, to = (arg or ''):match('^(%d%d%d%d%-%d%d%-%d%d)%s+(%d%d%d%d%-%d%d%-%d%d)$')
    if not from then
      from = M._read_text('From date (YYYY-MM-DD): ', day_string())
      to = from and M._read_text('To date (YYYY-MM-DD): ', day_string(7))
    end
    if not (from and to and from:match('^%d%d%d%d%-%d%d%-%d%d$') and to:match('^%d%d%d%d%-%d%d%-%d%d$')) then
      return vim.notify('[org] Expected two dates as YYYY-MM-DD', vim.log.levels.WARN)
    end
    matches = M.dates(lines, date_type, function(day)
      return day >= from and day <= to
    end)
    include_diary(matches, from, to, date_type)
  else
    return vim.notify('[org] No such sparse tree command: ' .. kind, vim.log.levels.WARN)
  end
  M.show(matches)
end

return M
