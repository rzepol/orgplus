-- The agenda with inactive timestamps listed too, compared with Emacs.
local H = require('helpers')
local config = require('orgmode.config')

local doc = table.concat({
  '#+CATEGORY: w',
  '* Note taken [2031-05-06 Tue]',
  '* TODO With body',
  'Seen on [2031-05-06 Tue 14:00] by me.',
  '* DONE Closed one',
  'CLOSED: [2031-05-06 Tue 10:00]',
  '* Clocked',
  ':LOGBOOK:',
  'CLOCK: [2031-05-06 Tue 09:00]--[2031-05-06 Tue 10:15] =>  1:15',
  '- State "DONE"       from "TODO"       [2031-05-06 Tue 11:00]',
  ':END:',
  '* Both <2031-05-06 Tue> and [2031-05-06 Tue]',
  '* Range [2031-05-05 Mon]--[2031-05-07 Wed]',
  '* Other day [2031-05-07 Wed]',
  '* Earlier [2031-05-04 Sun 08:00]',
  '',
}, '\n')

--- Each entry line as "time|mark|first word of the title", sorted
local function keys(lines)
  local out = {}
  for _, line in ipairs(lines) do
    local rest = line:match('^  w:%s+(.*)$')
    if rest then
      local time = rest:match('^(%d?%d:%d%d%-%d?%d:%d%d)') or rest:match('^(%d?%d:%d%d)') or ''
      time = time:gsub('^0', '')
      rest = rest:gsub('^[%d:%-]+', ''):gsub('^[%.┄ ]+', '')
      local mark = rest:match('^%[') and '[' or ''
      rest = rest:gsub('^%[%s*', '')
      local range = rest:match('^(%(%d+/%d+%)):') or ''
      rest = rest:gsub('^%(%d+/%d+%):%s*', '')
      rest = rest:gsub('^TODO ', ''):gsub('^DONE ', '')
      table.insert(out, ('%s|%s%s|%s'):format(time, mark, range, rest:match('^(%S+)') or ''))
    end
  end
  table.sort(out)
  return table.concat(out, '\n')
end

local function emacs(path, day, include)
  local out = H.emacs({ '--eval', ([[(progn (require 'org-agenda) (setq org-agenda-files (list "%s") org-agenda-include-inactive-timestamps %s org-agenda-start-day "%s" org-agenda-span 'day) (org-agenda-list) (princ (buffer-string)))]]):format(path, include and 't' or 'nil', day) })
  return keys(vim.split(out, '\n'))
end

local function ours(path, day, include)
  local before = config.org_agenda_include_inactive_timestamps
  config.org_agenda_include_inactive_timestamps = include
  require('orgmode.api.agenda').agenda({ span = 'day', from = day, org_agenda_files = { path } })
  vim.wait(2000, function()
    return vim.bo.filetype == 'orgagenda'
  end)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  config.org_agenda_include_inactive_timestamps = before
  H.close_agenda()
  return keys(lines), lines
end

describe('agenda with inactive timestamps', function()
  for _, day in ipairs({ '2031-05-04', '2031-05-05', '2031-05-06', '2031-05-07', '2031-05-08' }) do
    it('lists what Emacs lists on ' .. day, function()
      local path = H.tmp_org(doc)
      local e = emacs(path, day, true)
      H.eq(e, (ours(path, day, true)))
    end)
  end

  it('the sample day has the inactive items marked', function()
    local path = H.tmp_org(doc)
    local k = ours(path, '2031-05-06', true)
    H.ok(k:find('9:00-10:15|[|Clocked', 1, true), k)
    H.ok(k:find('14:00|[|With', 1, true), k)
    H.ok(k:find('|[(2/3)|Range', 1, true), k)
    H.ok(not k:find('Closed', 1, true), k)
  end)

  it('without the option only active timestamps are listed, as in Emacs', function()
    local path = H.tmp_org(doc)
    local k = ours(path, '2031-05-06', false)
    H.eq(emacs(path, '2031-05-06', false), k)
    H.eq('||Both', k)
  end)

  it('the agenda key switches it on and off', function()
    local path = H.tmp_org(doc)
    local before = config.org_agenda_include_inactive_timestamps
    config.org_agenda_include_inactive_timestamps = false
    require('orgmode.api.agenda').agenda({ span = 'day', from = '2031-05-06', org_agenda_files = { path } })
    vim.wait(2000, function()
      return vim.bo.filetype == 'orgagenda'
    end)
    local mapped = false
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, 'n')) do
      if (map.desc or '') == 'org agenda inactive timestamps' then
        mapped = true
      end
    end
    H.ok(mapped)
    require('orgmode').agenda:toggle_inactive_timestamps()
    vim.wait(1000, function()
      return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n'):find('Note taken', 1, true) ~= nil
    end)
    local on = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
    require('orgmode').agenda:toggle_inactive_timestamps()
    vim.wait(1000, function()
      return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n'):find('Note taken', 1, true) == nil
    end)
    local off = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
    config.org_agenda_include_inactive_timestamps = before
    H.close_agenda()
    H.ok(on:find('Note taken', 1, true))
    H.ok(not off:find('Note taken', 1, true))
  end)
end)
