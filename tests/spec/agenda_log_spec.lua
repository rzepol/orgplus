-- Agenda log mode: what was closed and what was clocked on each day.
local H = require('helpers')

local doc = [[
#+CATEGORY: work
* DONE Write report
  CLOSED: [2030-03-05 Tue 14:30] SCHEDULED: <2030-03-05 Tue 09:00>
  :LOGBOOK:
  - State "DONE"       from "TODO"       [2030-03-05 Tue 14:30]
  CLOCK: [2030-03-05 Tue 10:00]--[2030-03-05 Tue 11:15] =>  1:15
  CLOCK: [2030-03-06 Wed 23:30]--[2030-03-07 Thu 00:45] =>  1:15
  :END:
* TODO Review budget :fin:
  DEADLINE: <2030-03-08 Fri>
  :LOGBOOK:
  CLOCK: [2030-03-04 Mon 08:05]--[2030-03-04 Mon 08:35] =>  0:30
  CLOCK: [2030-03-04 Mon 16:00]
  :END:
* DONE [#A] Closed only, no time
  CLOSED: [2030-03-06 Wed]
* CANCELLED Dropped idea
  CLOSED: [2030-03-07 Thu 08:00]
* Plain entry with clock outside a drawer
  CLOCK: [2030-03-08 Fri 13:00]--[2030-03-08 Fri 13:20] =>  0:20
* DONE Closed in another week
  CLOSED: [2030-03-12 Tue 10:00]
  :LOGBOOK:
  CLOCK: [2030-03-01 Fri 10:00]--[2030-03-01 Fri 10:30] =>  0:30
  :END:
* DONE Two clocks on one day
  CLOSED: [2030-03-09 Sat 18:00]
  :LOGBOOK:
  CLOCK: [2030-03-09 Sat 15:00]--[2030-03-09 Sat 17:59] =>  2:59
  CLOCK: [2030-03-09 Sat 07:00]--[2030-03-09 Sat 07:01] =>  0:01
  :END:
** DONE Child closed the same minute :deep:
   CLOSED: [2030-03-09 Sat 18:00]
* DONE Archived, not listed :ARCHIVE:
  CLOSED: [2030-03-05 Tue 12:00]
]]

local week = '2030-03-04'

local function agenda_lines()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

local function find_line(pattern)
  for i, line in ipairs(agenda_lines()) do
    if line:find(pattern) then
      return i, line
    end
  end
end

describe('agenda log mode (vs Emacs)', function()
  local path = H.tmp_org(doc)
  local emacs = H.emacs_agenda_week(week, { path }, { log = true })
  local nvim = H.nvim_agenda_week(week, { path }, { skip = false, zones = false, log = true })
  local emacs_plain = H.emacs_agenda_week(week, { path })
  local nvim_plain = H.nvim_agenda_week(week, { path }, { skip = false, zones = false })

  it('the parser reads closed and clocked lines', function()
    local r = H.parse_agenda('Tuesday     5 March 2030\n  work:       10:00-11:15 Clocked:   (1:15) DONE Write report\n'
      .. '  work:       Closed:     DONE [#A] Closed only, no time\n  work:       16:00...... Clocked:   (-) TODO Review budget   :fin:\n')
    H.eq({
      { date = '2030-03-05', time = '10:00-11:15', label = 'Clocked', title = '(1:15) DONE Write report' },
      { date = '2030-03-05', time = '', label = 'Closed', title = 'DONE [#A] Closed only, no time' },
      { date = '2030-03-05', time = '16:00', label = 'Clocked', title = '(-) TODO Review budget' },
    }, r)
  end)

  it('Emacs lists closed and clocked entries (the test has something to compare)', function()
    local set = H.agenda_set(emacs)
    H.ok(set:find('2030-03-05 | 14:30         | Closed     | DONE Write report', 1, true), set)
    H.ok(set:find('2030-03-05 | 10:00-11:15   | Clocked    | (1:15) DONE Write report', 1, true), set)
  end)

  it('lists the same lines on each day', function()
    H.eq(H.agenda_set(emacs), H.agenda_set(nvim))
  end)

  it('lists them in the same order', function()
    H.eq(H.agenda_list(emacs), H.agenda_list(nvim))
  end)

  it('without log mode nothing closed or clocked is listed, as in Emacs', function()
    H.eq(H.agenda_set(emacs_plain), H.agenda_set(nvim_plain))
    H.ok(not nvim_plain:find('Closed:'))
    H.ok(not nvim_plain:find('Clocked:'))
  end)

  it('a clock that runs past midnight is listed on the day it started only', function()
    local set = H.agenda_set(nvim)
    H.ok(set:find('2030-03-06 | 23:30-00:45   | Clocked    | (1:15) DONE Write report', 1, true), set)
    H.ok(not set:find('2030-03-07 | [^|]*| Clocked'), set)
  end)

  it('a running clock shows (-) and its start', function()
    H.ok(H.agenda_set(nvim):find('2030-03-04 | 16:00         | Clocked    | (-) TODO Review budget', 1, true))
  end)

  it('an entry closed without a time has no time', function()
    H.ok(H.agenda_set(nvim):find('2030-03-06 |               | Closed     | DONE [#A] Closed only, no time', 1, true))
  end)

  it('a clock outside a drawer counts', function()
    H.ok(H.agenda_set(nvim):find('2030-03-08 | 13:00-13:20   | Clocked    | (0:20) Plain entry', 1, true))
  end)

  it('what happened in another week is not listed', function()
    H.ok(not nvim:find('Closed in another week'))
  end)

  it('an archived entry is not listed', function()
    H.ok(not nvim:find('Archived, not listed'))
  end)
end)

describe('agenda log mode: the view', function()
  local config = require('orgmode.config').opts
  local path = H.tmp_org(doc)

  -- The agenda is drawn after its files are loaded, which is not immediate:
  -- start without an agenda buffer, so that waiting for one means something.
  local function wait_for_agenda()
    vim.wait(5000, function() return vim.bo.filetype == 'orgagenda' end, 20)
    H.eq('orgagenda', vim.bo.filetype)
  end

  local close_agenda = H.close_agenda

  local function toggle()
    require('orgmode').agenda:toggle_log_mode():wait(20000)
  end

  local function open(opts)
    close_agenda()
    local saved = config.org_agenda_skip_function
    config.org_agenda_skip_function = nil
    require('orgmode').files:load(true):wait(20000)
    require('orgmode.api.agenda').agenda(vim.tbl_extend('force', {
      span = 'week', from = week, org_agenda_files = { path },
    }, opts or {}))
    wait_for_agenda()
    config.org_agenda_skip_function = saved
  end

  it('the key turns it on and off again, and the cursor stays in the view', function()
    open()
    H.ok(not find_line('Closed:'))
    toggle()
    H.ok(find_line('Closed:'), table.concat(agenda_lines(), '\n'))
    H.ok(find_line('Clocked:'))
    H.eq('orgagenda', vim.bo.filetype)
    toggle()
    H.ok(not find_line('Closed:'))
    H.ok(not find_line('Clocked:'))
    H.ok(find_line('Deadline:'))
  end)

  it('vl is the key', function()
    open()
    H.ok(vim.fn.maparg('vl', 'n') ~= '', 'vl is not mapped in the agenda')
    vim.cmd('normal vl')
    H.ok(vim.wait(5000, function() return find_line('Closed:') ~= nil end, 20), 'vl did not turn log mode on')
    vim.cmd('normal vl')
    H.ok(vim.wait(5000, function() return find_line('Closed:') == nil end, 20), 'vl did not turn log mode off')
  end)

  it('stays on while moving to another week', function()
    open({ org_agenda_start_with_log_mode = true })
    local agenda = require('orgmode').agenda
    H.ok(find_line('Dropped idea'))
    agenda:advance_span(1)
    H.ok(vim.wait(5000, function() return find_line('Closed:.*Closed in another week') ~= nil end, 20),
      table.concat(agenda_lines(), '\n'))
    agenda:advance_span(-1)
    H.ok(vim.wait(5000, function() return find_line('Closed:.*Dropped idea') ~= nil end, 20))
  end)

  it('the option org_agenda_start_with_log_mode opens the agenda in log mode', function()
    config.org_agenda_start_with_log_mode = true
    open()
    local found = find_line('Closed:')
    config.org_agenda_start_with_log_mode = false
    H.ok(found)
  end)

  it('org_agenda_log_mode_items chooses what is listed', function()
    config.org_agenda_log_mode_items = { 'clock' }
    open({ org_agenda_start_with_log_mode = true })
    local closed, clocked = find_line('Closed:'), find_line('Clocked:')
    config.org_agenda_log_mode_items = { 'closed' }
    open({ org_agenda_start_with_log_mode = true })
    local closed2, clocked2 = find_line('Closed:'), find_line('Clocked:')
    config.org_agenda_log_mode_items = { 'closed', 'clock' }
    H.ok(not closed and clocked)
    H.ok(closed2 and not clocked2)
  end)

  it('a filter applies to log lines too', function()
    open({ org_agenda_start_with_log_mode = true, filters = '+fin' })
    H.ok(find_line('Clocked:.*Review budget'), table.concat(agenda_lines(), '\n'))
    H.ok(not find_line('Write report'))
    H.ok(not find_line('Dropped idea'))
  end)

  it('the skip function is asked about log lines', function()
    local seen = {}
    local configured = config.org_agenda_skip_function
    config.org_agenda_skip_function = function(ctx)
      if ctx.agenda_item.log then
        table.insert(seen, ctx.agenda_item.log)
      end
      return ctx.agenda_item.log == 'clock'
    end
    close_agenda()
    require('orgmode').files:load(true):wait(20000)
    require('orgmode.api.agenda').agenda({
      span = 'week', from = week, org_agenda_files = { path }, org_agenda_start_with_log_mode = true,
    })
    wait_for_agenda()
    config.org_agenda_skip_function = configured
    H.ok(vim.tbl_contains(seen, 'closed') and vim.tbl_contains(seen, 'clock'))
    H.ok(find_line('Closed:'))
    H.ok(not find_line('Clocked:'))
  end)

  it('Enter on a log line goes to its entry', function()
    open({ org_agenda_start_with_log_mode = true })
    local row = find_line('Clocked:.*Plain entry')
    H.ok(row)
    vim.api.nvim_win_set_cursor(0, { row, 0 })
    require('orgmode').agenda:switch_to_item()
    H.eq('* Plain entry with clock outside a drawer', vim.api.nvim_get_current_line())
    vim.cmd('silent! bwipeout!')
  end)

  it('changing the state of an entry from its log line redraws the line with its label', function()
    open({ org_agenda_start_with_log_mode = true })
    local row = find_line('Clocked:.*%(0:30%).*TODO Review budget')
    H.ok(row, table.concat(agenda_lines(), '\n'))
    local agenda = require('orgmode').agenda
    local line = agenda.views[1]:get_line(row)
    H.ok(line and line.headline)
    vim.bo.modifiable = true
    agenda.views[1]:rerender_agenda_line(line, line.headline)
    H.ok(agenda_lines()[row]:find('08:05%-08:35 Clocked: +%(0:30%) TODO Review budget'), agenda_lines()[row])
  end)

  it('the todo list has no log mode and says so', function()
    close_agenda()
    require('orgmode.api.agenda').todos({ org_agenda_files = { path } })
    wait_for_agenda()
    local before = agenda_lines()
    H.ok(find_line('Review budget'))
    require('orgmode').agenda:toggle_log_mode()
    H.eq(before, agenda_lines())
  end)

  it('the help lists the key', function()
    local content = table.concat(require('orgmode.objects.help').prepare_content('agenda'), '\n')
    H.ok(content:find('`vl%s*` %- Toggle log mode'), content)
  end)

  it('leaves no agenda open for the next tests', function()
    close_agenda()
    H.ok(vim.bo.filetype ~= 'orgagenda')
  end)
end)

describe('agenda log mode: state changes (vs Emacs)', function()
  local config = require('orgmode.config').opts
  local states = table.concat({
    '#+CATEGORY: work',
    '* DONE Write report',
    '  CLOSED: [2030-03-05 Tue 14:30]',
    '  :LOGBOOK:',
    '  - State "DONE"       from "WAITING"    [2030-03-05 Tue 14:30]',
    '  - State "WAITING"    from "TODO"       [2030-03-04 Mon 09:15] \\\\',
    '    Asked Sam for numbers.',
    '  - Note taken on [2030-03-04 Mon 11:00] \\\\',
    '    A note.',
    '  - Rescheduled from "[2030-03-01 Fri]" on [2030-03-04 Mon 12:00]',
    '  CLOCK: [2030-03-05 Tue 10:00]--[2030-03-05 Tue 11:15] =>  1:15',
    '  :END:',
    '* TODO No drawer',
    '  - State "TODO"       from "NEXT"       [2030-03-06 Wed 08:00]',
    '  - State "NEXT"       from              [2030-03-06 Wed 07:00]',
    '* Plain :tag:',
    '  - State "CANCELLED"  from "TODO"       [2030-03-07 Thu]',
    '* TODO Parent',
    '  - State "TODO"       from "NEXT"       [2030-03-08 Fri 10:00]',
    '** DONE Child',
    '   - State "DONE"       from "TODO"       [2030-03-08 Fri 11:00]',
    '* Changed in another week',
    '  - State "DONE"       from "TODO"       [2030-03-12 Tue 10:00]',
    '',
  }, '\n')
  local path = H.tmp_org(states)
  local emacs = H.emacs_agenda_week(week, { path }, { log = 'state' })
  config.org_agenda_log_mode_items = { 'closed', 'clock', 'state' }
  local nvim = H.nvim_agenda_week(week, { path }, { skip = false, zones = false, log = 'state' })
  config.org_agenda_log_mode_items = { 'closed', 'clock' }
  local nvim_default = H.nvim_agenda_week(week, { path }, { skip = false, zones = false, log = true })
  H.close_agenda()

  it('Emacs lists state changes (the test has something to compare)', function()
    local set = H.agenda_set(emacs)
    H.ok(set:find('2030-03-04 | 09:15         | State      | (WAITING) DONE Write report - Asked Sam for numbers.', 1, true), set)
  end)

  it('lists the same lines on each day', function()
    H.eq(H.agenda_set(emacs), H.agenda_set(nvim))
  end)

  it('lists them in the same order', function()
    H.eq(H.agenda_list(emacs), H.agenda_list(nvim))
  end)

  it('the first line of a note follows the title', function()
    H.ok(nvim:find('State: +%(WAITING%) DONE Write report %- Asked Sam for numbers%.'), nvim)
  end)

  it('notes and reschedule lines are not state changes', function()
    H.ok(not nvim:find('A note', 1, true))
    local _, count = nvim:gsub('State:', '')
    H.eq(7, count)
  end)

  it('a change without a previous state, and one without a time', function()
    local set = H.agenda_set(nvim)
    H.ok(set:find('2030-03-06 | 07:00         | State      | (NEXT) TODO No drawer', 1, true), set)
    H.ok(set:find('2030-03-07 |               | State      | (CANCELLED) Plain', 1, true), set)
  end)

  it('the changes of a child are not listed for its parent', function()
    local _, count = nvim:gsub('State:[^\n]*Parent', '')
    H.eq(1, count)
  end)

  it('state changes are not listed unless asked for', function()
    H.ok(not nvim_default:find('State:', 1, true))
    H.ok(nvim_default:find('Closed:', 1, true))
  end)
end)
