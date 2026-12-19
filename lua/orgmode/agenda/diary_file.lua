-- Read calendar entries as data. Only explicitly configured files and their
-- local includes are read. The expression reader never executes Lisp.
local Diary = require('orgmode.agenda.diary')
local config = require('orgmode.config')
local M = {}

local function names(words)
  local map = {}
  for i, word in ipairs(vim.split(words, ' ')) do
    map[word], map[word:sub(1, 3)] = i, i
  end
  return map
end

local months = names('january february march april may june july august september october november december')
local weekdays = names('sunday monday tuesday wednesday thursday friday saturday')

local function number(text)
  return (not text or text == '*') and true or tonumber(text)
end

local function calendar_date(year, month, day, text)
  if year and #year == 2 and tonumber(year) then
    year = (tonumber(year) < 50 and '20' or '19') .. year
  end
  return { 'org-date', number(year), number(month), number(day) }, text
end

local function parse(line)
  line = line:gsub('^&%s*', '')
  local expr, rest = line:match('^%%%%(%b())%s*(.*)$')
  if expr then
    return Diary.read(expr), rest
  end
  local a, b, c, text = line:match('^([%d*]+)[/%.%-]([%d*]+)[/%.%-]([%d*]+)%s+(.+)$')
  if not a then
    a, b, text = line:match('^([%d*]+)[/%.%-]([%d*]+)%s+(.+)$')
  end
  if a then
    if #a == 4 or (c and config.org_diary_date_style == 'iso') then
      return calendar_date(a, b, c, text)
    elseif config.org_diary_date_style == 'european' then
      return calendar_date(c, b, a, text)
    end
    return calendar_date(c, a, b, text)
  end
  local word, tail = line:match('^(%a+)%.?%s+(.+)$')
  local dow = word and weekdays[word:lower()]
  if dow then
    return { 'weekday', dow - 1 }, tail
  end
  local month = word and months[word:lower()]
  local day
  if month then
    day, text = tail:match('^([%d*]+),?%s+(.+)$')
  else
    day, word, text = line:match('^([%d*]+)%s+(%a+)%.?,?%s+(.+)$')
    month = word and months[word:lower()]
  end
  if day and month then
    local year, body = text:match('^(%d%d%d%d)%s+(.+)$')
    return calendar_date(year, tostring(month), day, body or text)
  end
end

function M.collect(paths)
  local out, seen = {}, {}
  local function visit(name)
    local path = vim.fn.resolve(vim.fn.fnamemodify(vim.fs.normalize(name), ':p'))
    if seen[path] then
      return
    end
    seen[path] = true
    local buf = vim.fn.bufnr(path)
    local lines
    if buf > 0 and vim.api.nvim_buf_is_loaded(buf) and vim.fn.resolve(vim.api.nvim_buf_get_name(buf)) == path then
      lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    elseif vim.fn.filereadable(path) == 1 then
      lines = vim.fn.readfile(path)
    else
      vim.notify('Cannot read diary ' .. path, vim.log.levels.WARN)
      return
    end
    local previous
    for row, line in ipairs(lines) do
      local include = line:match('^#[Ii][Nn][Cc][Ll][Uu][Dd][Ee]%s+"([^"]+)"')
      if include then
        previous = nil
        if not include:find('://', 1, true) then
          visit(include:match('^[/~]') and include or vim.fs.joinpath(vim.fs.dirname(path), include))
        end
      elseif previous and line:match('^%s+%S') then
        previous.text = previous.text .. ' ' .. vim.trim(line)
      else
        previous = nil
        local list, text = parse(line)
        if list and Diary.known(list) then
          previous = {
            list = list,
            text = text,
            kind = 'entry',
            category = 'Diary',
            filename = path,
            line = row,
            literal = not line:match('^&?%%%%'),
          }
          table.insert(out, previous)
        end
      end
    end
  end
  for _, path in ipairs(type(paths) == 'table' and paths or { paths }) do
    visit(path)
  end
  return out
end

return M
