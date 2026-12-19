local H = {}

H.root = vim.g.orgplus_root
H.fixtures = vim.g.orgplus_fixtures -- temp copy of tests/fixtures, see tests/init.lua
local oracle_config = H.root .. '/tests/oracle/config.el'

function H.read(path)
  local f = assert(io.open(path, 'r'))
  local s = f:read('*a')
  f:close()
  return s
end

function H.write(path, text)
  local f = assert(io.open(path, 'w'))
  f:write(text)
  f:close()
end

--- Write TEXT to a fresh temp .org file and return its path.
function H.tmp_org(text)
  local path = vim.fn.tempname() .. '.org'
  H.write(path, text)
  return path
end

--- Show only the lines that differ between two multi-line strings.
local function line_diff(expected, actual)
  local e, a = vim.split(expected, '\n'), vim.split(actual, '\n')
  local out = {}
  for i = 1, math.max(#e, #a) do
    if e[i] ~= a[i] then
      table.insert(out, ('line %d\n  expected: %s\n  actual:   %s'):format(i, vim.inspect(e[i]), vim.inspect(a[i])))
      if #out >= 6 then
        table.insert(out, '...')
        break
      end
    end
  end
  return table.concat(out, '\n')
end

function H.eq(expected, actual, msg)
  if vim.deep_equal(expected, actual) then
    return
  end
  if type(expected) == 'string' and type(actual) == 'string' and expected:find('\n') then
    error(('%s\n%s'):format(msg or 'text differs', line_diff(expected, actual)), 2)
  end
  error(('%s\n  expected: %s\n  actual:   %s'):format(msg or 'values differ', vim.inspect(expected), vim.inspect(actual)), 2)
end

function H.ok(value, msg)
  if not value then
    error(msg or 'expected a truthy value', 2)
  end
end

--- Run the Emacs oracle. ARGS are appended after `-l config.el`.
--- Returns stdout; raises on a non-zero exit.
function H.emacs(args)
  local cmd = { 'emacs', '--batch', '-Q', '-l', oracle_config }
  vim.list_extend(cmd, args)
  local res = vim.system(cmd, { text = true }):wait(60000)
  if res.code ~= 0 then
    error(('emacs oracle failed (%s):\n%s'):format(res.code, res.stderr), 2)
  end
  return res.stdout
end

--- Replace inactive timestamps stamped today with [NOW], so files written by
--- Emacs and nvim a few seconds apart compare equal.
function H.mask_now(text)
  local today = os.date('%Y-%m-%d')
  return (text:gsub('%[' .. today:gsub('%-', '%%-') .. ' %a+ %d%d:%d%d%]', '[NOW]'))
end

--- Emacs: set the headline on LINE of PATH to STATE; returns the file text.
function H.emacs_set_todo(path, line, state)
  H.emacs({ path, '--eval', ('(oracle-set-todo %d "%s")'):format(line, state) })
  return H.mask_now(H.read(path))
end

--- nvim-orgmode: set the headline on LINE of PATH using fast-access KEY.
function H.nvim_set_todo(path, line, key)
  vim.cmd('edit ' .. vim.fn.fnameescape(path))
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_cursor(0, { line, 0 })
  local before = vim.api.nvim_buf_get_changedtick(buf)
  vim.api.nvim_feedkeys(key, 't', false)
  require('orgmode').action('org_mappings.todo_next_state')
  vim.wait(2000, function()
    return vim.api.nvim_buf_get_changedtick(buf) ~= before
  end, 20)
  vim.wait(200) -- let follow-up edits (logbook, repeater) settle
  vim.cmd('silent write')
  vim.cmd('bwipeout!')
  return H.mask_now(H.read(path))
end

--- Mask the archive time stamped today (written a few seconds apart by the two editors).
function H.mask_archive_time(text)
  local today = os.date('%Y-%m-%d')
  return (text:gsub('(:ARCHIVE_TIME: )' .. today:gsub('%-', '%%-') .. ' %a+ %d%d:%d%d', '%1NOW'))
end

--- Emacs: archive the subtree on LINE of PATH. Returns the source text and the
--- text of PATH_archive.
function H.emacs_archive(path, line)
  H.emacs({ path, '--eval', ('(oracle-archive %d)'):format(line) })
  return H.read(path), H.mask_archive_time(H.read(path .. '_archive'))
end

--- nvim-orgmode: same operation.
function H.nvim_archive(path, line)
  require('orgmode').files:load(true):wait(20000)
  vim.cmd('edit ' .. vim.fn.fnameescape(path))
  vim.api.nvim_win_set_cursor(0, { line, 0 })
  local result = require('orgmode').action('org_mappings.archive')
  if type(result) == 'table' and result.wait then
    result:wait(10000)
  end
  vim.wait(200)
  vim.cmd('silent! wall')
  vim.cmd('silent! %bwipeout!')
  local archive = vim.uv.fs_stat(path .. '_archive') and H.read(path .. '_archive') or ''
  return H.read(path), H.mask_archive_time(archive)
end

--- Emacs: (re)schedule or change the deadline of the headline on LINE.
--- opts: { type = 'schedule'|'deadline', date = 'YYYY-MM-DD[ HH:MM]'|nil, log = 'time'|'note', note = string|nil }
function H.emacs_plan(path, line, opts)
  local function q(v) return v and ('"%s"'):format(v) or 'nil' end
  H.emacs({ path, '--eval', ("(oracle-plan %d '%s %s '%s %s)"):format(line, opts.type, q(opts.date), opts.log, q(opts.note)) })
  return H.mask_now(H.read(path))
end

--- nvim-orgmode: same operation. The calendar and note prompts are stubbed.
function H.nvim_plan(path, line, opts)
  local config = require('orgmode.config').opts
  local Calendar = require('orgmode.objects.calendar')
  local Date = require('orgmode.objects.date')
  local Promise = require('orgmode.utils.promise')
  local mappings = require('orgmode').org_mappings
  local saved = { new = Calendar.new, note = mappings._get_note, rs = config.org_log_reschedule, rd = config.org_log_redeadline }
  config.org_log_reschedule, config.org_log_redeadline = opts.log, opts.log
  Calendar.new = function()
    return { open = function()
      if not opts.date then return Promise.resolve(nil, true) end
      return Promise.resolve(Date.from_string(opts.date))
    end }
  end
  mappings._get_note = function(_, template, indent)
    local lines = { template }
    if opts.note then table.insert(lines, indent .. '  ' .. opts.note) else lines = nil end
    return Promise.resolve(lines)
  end

  vim.cmd('edit ' .. vim.fn.fnameescape(path))
  vim.api.nvim_win_set_cursor(0, { line, 0 })
  local ok, err = pcall(function()
    local p = opts.type == 'schedule' and mappings:org_schedule() or mappings:org_deadline()
    if p and p.wait then p:wait(2000) end
  end)
  Calendar.new, mappings._get_note = saved.new, saved.note
  config.org_log_reschedule, config.org_log_redeadline = saved.rs, saved.rd
  vim.cmd('silent write')
  vim.cmd('bwipeout!')
  if not ok then error(err, 2) end
  return H.mask_now(H.read(path))
end

--- Week agenda text from Emacs for the week starting START (YYYY-MM-DD).
--- opts.skip: apply the extended preset's filter for old scheduled events.
function H.emacs_agenda_week(start, files, opts)
  local quoted = vim.tbl_map(function(f) return ('"%s"'):format(f) end, files)
  local fn = opts and opts.skip and 'oracle-agenda-week-skip' or 'oracle-agenda-week'
  if opts and opts.holidays then
    fn = 'oracle-agenda-week-holidays'
  end
  if opts and opts.log then
    fn = opts.log == 'state' and 'oracle-agenda-week-log-state' or 'oracle-agenda-week-log'
  end
  return H.emacs({ '--eval', ('(%s "%s" (list %s))'):format(fn, start, table.concat(quoted, ' ')) })
end

--- Delete every agenda buffer.
function H.close_agenda()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype == 'orgagenda' then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end
end

--- Week agenda text from nvim-orgmode for the week starting START.
--- opts.skip = false disables the configured skip function for this call;
--- opts.zones = false disables time zone conversion (for comparisons with Emacs).
--- Returns the buffer text and the list of right-aligned virtual texts (tags).
function H.nvim_agenda_week(start, files, opts)
  local org = require('orgmode')
  local config = require('orgmode.config').opts
  local saved = {
    skip = config.org_agenda_skip_function,
    zones = config.org_use_timezone_property,
    holidays = config.org_agenda_include_holidays,
  }
  -- Holidays are off unless asked for, so existing comparisons stay about entries.
  if not (opts and opts.holidays) then
    config.org_agenda_include_holidays = false
  end
  if opts and opts.skip == false then
    config.org_agenda_skip_function = nil
  end
  if opts and opts.zones == false then
    config.org_use_timezone_property = false
  end
  org.files:load(true):wait(20000)
  -- Dates are cached per file; they depend on the setting just changed.
  local function forget_dates()
    local sets = { org.files }
    for _, cached in pairs(require('orgmode.files').cached_instances) do
      table.insert(sets, cached)
    end
    for _, set in ipairs(sets) do
      for _, file in pairs(set.all_files or {}) do
        file.memoize_cache = nil
      end
    end
  end
  forget_dates()
  -- The agenda is drawn once its files are loaded; an agenda left open by an
  -- earlier test must not be mistaken for this one.
  H.close_agenda()
  require('orgmode.api.agenda').agenda({
    span = 'week', from = start, org_agenda_files = files,
    org_agenda_start_with_log_mode = opts and opts.log and true or nil,
  })
  vim.wait(5000, function() return vim.bo.filetype == 'orgagenda' end, 20)
  config.org_agenda_skip_function = saved.skip
  config.org_use_timezone_property = saved.zones
  forget_dates()
  config.org_agenda_include_holidays = saved.holidays
  H.ok(vim.bo.filetype == 'orgagenda', 'agenda buffer did not open')
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  local virt = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true })) do
    for _, chunk in ipairs(mark[4].virt_text or {}) do
      table.insert(virt, chunk[1])
    end
  end
  vim.cmd('bwipeout!')
  return text, virt
end

local months = { January = 1, February = 2, March = 3, April = 4, May = 5, June = 6, July = 7,
  August = 8, September = 9, October = 10, November = 11, December = 12 }

--- Parse agenda text (either editor) into comparable records:
---   { date = 'YYYY-MM-DD', time = 'HH:MM[-HH:MM]' | '', label = 'Scheduled' | ..., title = '...' }
--- Presentation differences (padding, leader dots, zero-padding, tags) are dropped.
function H.parse_agenda(text)
  local records, date = {}, nil
  for line in (text .. '\n'):gmatch('(.-)\n') do
    local day, month, year = line:match('^%a+%s+(%d+) (%a+) (%d%d%d%d)')
    if day and months[month] then
      date = ('%04d-%02d-%02d'):format(year, months[month], day)
    elseif date and line:match('^%s+[^%s:]+:%s') then
      -- (lines without a "category:" prefix are the time grid, not entries)
      local rest = line:gsub('^%s+[^%s:]+:%s+', '', 1)
      local time = rest:match('^(%d?%d:%d%d%-%d?%d:%d%d%+%d+)') or rest:match('^(%d?%d:%d%d%-%d?%d:%d%d)')
        or rest:match('^(%d?%d:%d%d)') or ''
      if time ~= '' then
        rest = rest:sub(#time + 1)
        time = time:gsub('^(%d):', '0%1:'):gsub('%-(%d):', '-0%1:')
      end
      rest = rest:gsub('^[%s%.]+', ''):gsub('^[%s┄]+', '')
      local label, title = rest:match('^([^:]-):%s+(.*)$')
      if not label or not (label:match('^Sched') or label:match('^Dead') or label:match('^%(%d+/%d+%)')
          or label:match('^In ') or label:match('ago$') or label == 'Arrives'
          or label == 'Closed' or label == 'Clocked' or label == 'State') then
        label, title = '', rest
      end
      label = label:gsub('%s+', '')
      title = title:gsub('%s+:[%w_@:]+:%s*$', ''):gsub('%s+', ' '):gsub('^%s+', ''):gsub('%s+$', '')
      label = label:gsub('%.$', '')
      table.insert(records, { date = date, time = time, label = label, title = title })
    end
  end
  return records
end

--- Records as sorted strings, for order-insensitive comparison.
function H.agenda_set(text)
  local out = {}
  for _, r in ipairs(H.parse_agenda(text)) do
    table.insert(out, ('%s | %-13s | %-10s | %s'):format(r.date, r.time, r.label, r.title))
  end
  table.sort(out)
  return table.concat(out, '\n')
end

--- Records in display order.
function H.agenda_list(text)
  local out = {}
  for _, r in ipairs(H.parse_agenda(text)) do
    table.insert(out, ('%s | %-13s | %-10s | %s'):format(r.date, r.time, r.label, r.title))
  end
  return table.concat(out, '\n')
end

--- 'YYYY-MM-DD Day' for today plus OFFSET days.
function H.day(offset)
  local t = os.date('*t')
  return os.date('%Y-%m-%d %a', os.time({ year = t.year, month = t.month, day = t.day + offset, hour = 12 }))
end

--- Monday of the current week, 'YYYY-MM-DD'.
function H.this_monday()
  local t = os.date('*t')
  local back = (t.wday + 5) % 7
  return os.date('%Y-%m-%d', os.time({ year = t.year, month = t.month, day = t.day - back, hour = 12 }))
end

--- Week agenda of DOC rendered by a separate nvim whose machine zone is ZONE.
--- Returns the records in display order (see agenda_list).
function H.agenda_in_zone(zone, doc, start)
  local path = H.tmp_org(doc)
  local res = vim.system({
    'nvim', '--headless', '-u', H.root .. '/tests/init.lua',
    '-c', 'lua require("helpers").print_agenda_and_quit()',
  }, { env = { TZ = zone, ORGPLUS_CHILD_FILE = path, ORGPLUS_CHILD_START = start }, text = true }):wait(60000)
  if res.code ~= 0 then
    error(('child nvim failed (%s): %s'):format(res.code, res.stderr), 2)
  end
  return (res.stdout:gsub('%s+$', ''))
end

function H.print_agenda_and_quit()
  local ok, result = pcall(function()
    return H.agenda_list((H.nvim_agenda_week(vim.env.ORGPLUS_CHILD_START, { vim.env.ORGPLUS_CHILD_FILE })))
  end)
  io.stdout:write(tostring(result), '\n')
  vim.cmd(ok and 'qall!' or 'cquit 1')
end

function H.agenda_files()
  return {
    H.fixtures .. '/personal.org',
    H.fixtures .. '/gcal.org',
    H.fixtures .. '/work.org',
    H.fixtures .. '/cantatas.org',
  }
end

return H
