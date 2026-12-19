-- Differential tests: nvim-orgmode's agenda vs. Emacs on the same fixtures.
-- A week far from "today" is used so nothing depends on the current date.
local H = require('helpers')
local files = H.agenda_files()

describe('agenda (vs Emacs)', function()
  local week = '2030-03-04'
  local emacs = H.emacs_agenda_week(week, files)
  local nvim, nvim_virt = H.nvim_agenda_week(week, files, { skip = false, zones = false })

  it('parser sanity: finds every entry of the fixture week', function()
    local records = H.parse_agenda(emacs)
    H.eq(19, #records)
    H.eq({ date = '2030-03-04', time = '09:00-09:30', label = '', title = 'Team sync' }, records[1])
  end)

  it('parser normalises single-digit hours and strips tags', function()
    local r = H.parse_agenda('Thursday    7 March 2030\n  personal:    9:00...... Scheduled:  Dentist    :A:B:\n')
    H.eq({ { date = '2030-03-07', time = '09:00', label = 'Scheduled', title = 'Dentist' } }, r)
  end)

  it('shows the same set of entries on each day', function()
    H.eq(H.agenda_set(emacs), H.agenda_set(nvim))
  end)

  it('shows time-of-day entries in the same order', function()
    local function timed(text)
      local out = {}
      for line in H.agenda_list(text):gmatch('[^\n]+') do
        if line:match('^%S+ | %d%d:') then table.insert(out, line) end
      end
      return table.concat(out, '\n')
    end
    H.eq(timed(emacs), timed(nvim))
  end)

  it('orders all entries within a day like Emacs', function()
    H.eq(H.agenda_list(emacs), H.agenda_list(nvim))
  end)

  it('shows tags on agenda lines (as right-aligned virtual text)', function()
    H.ok(vim.tbl_contains(nvim_virt, ':PHONE:'), vim.inspect(nvim_virt))
    H.ok(vim.tbl_contains(nvim_virt, ':REPORT:'))
    H.ok(emacs:find(':PHONE:', 1, true) and emacs:find(':REPORT:', 1, true))
  end)

  it('repeating entries appear on their next occurrence', function()
    local set = H.agenda_set(nvim)
    H.ok(set:find('2030-03-09 |               | Scheduled  | NEXT Call parents', 1, true))
    H.ok(set:find('2030-03-04 | 09:30-09:45   | Scheduled  | Weekly standup', 1, true))
  end)

  it('an entry with a deadline warning period is listed on the deadline day only', function()
    local n = 0
    for _ in H.agenda_set(nvim):gmatch('Renew passport') do n = n + 1 end
    H.eq(1, n)
  end)
end)

describe('agenda (vs Emacs), timestamp in headline', function()
  local week = '2030-03-11'
  local emacs = H.emacs_agenda_week(week, files)
  local nvim = H.nvim_agenda_week(week, files, { skip = false, zones = false })

  it('lists the entry on the right day in both editors', function()
    H.ok(H.agenda_set(emacs):find('2030-03-17 |', 1, true))
    H.ok(H.agenda_set(nvim):find('2030-03-17 |', 1, true))
  end)

  it('renders the headline the same way (timestamp removed from the title)', function()
    H.eq(H.agenda_set(emacs), H.agenda_set(nvim))
  end)
end)

-- The week containing today: overdue entries, deadline warnings and the
-- extended preset's filter for old scheduled entries without a TODO keyword.
describe('agenda for the current week with the skip function (vs Emacs)', function()
  local d = H.day
  local doc = table.concat({
    '* Events',
    '** Old event',
    '  SCHEDULED: <' .. d(-10) .. '>',
    '** Yesterday timed event',
    '  SCHEDULED: <' .. d(-1) .. ' 18:00-19:30>',
    '** Today timed event',
    '  SCHEDULED: <' .. d(0) .. ' 23:10-23:40>',
    '** Today untimed event',
    '  SCHEDULED: <' .. d(0) .. '>',
    '** Future event',
    '  SCHEDULED: <' .. d(40) .. ' 09:00>',
    '* Tasks',
    '** TODO Overdue five days',
    '  SCHEDULED: <' .. d(-5) .. '>',
    '** NEXT Overdue thirty days',
    '  SCHEDULED: <' .. d(-30) .. '>',
    '** TODO Overdue yesterday with time',
    '  SCHEDULED: <' .. d(-1) .. ' 08:00>',
    '** DONE Finished but scheduled in the past',
    '  SCHEDULED: <' .. d(-3) .. '>',
    '** TODO [#A] Important today',
    '  SCHEDULED: <' .. d(0) .. '>',
    '** TODO Deadline passed',
    '  DEADLINE: <' .. d(-2) .. '>',
    '** TODO Deadline soon',
    '  DEADLINE: <' .. d(3) .. '>',
    '** TODO Deadline far away',
    '  DEADLINE: <' .. d(40) .. '>',
    '** TODO Deadline with short warning',
    '  DEADLINE: <' .. d(10) .. ' -2d>',
    '** WAITING Deadline today',
    '  DEADLINE: <' .. d(0) .. '>',
    '',
  }, '\n')
  local path = H.tmp_org(doc)
  local week = H.this_monday()
  local emacs = H.emacs_agenda_week(week, { path }, { skip = true })
  local nvim = H.nvim_agenda_week(week, { path }, { zones = false })
  local today = os.date('%Y-%m-%d')

  local function todays(text)
    local out = {}
    for line in H.agenda_list(text):gmatch('[^\n]+') do
      -- the time grid and "now" marker lines are not entries
      if line:sub(1, 10) == today then
        table.insert(out, line)
      end
    end
    return table.concat(out, '\n')
  end

  it('oracle sanity: the skip function hides old events but keeps overdue tasks', function()
    H.ok(not emacs:find('Old event', 1, true))
    H.ok(emacs:find('Overdue five days', 1, true))
    H.ok(emacs:find('Today untimed event', 1, true))
  end)

  it('hides past events without a TODO keyword', function()
    H.ok(not nvim:find('Old event', 1, true))
    H.ok(not todays(nvim):find('Yesterday timed event', 1, true))
  end)

  it('without the skip function the old events come back', function()
    local unfiltered = H.nvim_agenda_week(week, { path }, { skip = false, zones = false })
    H.ok(unfiltered:find('Old event', 1, true))
  end)

  it('shows the same entries today, in the same order', function()
    H.eq(todays(emacs), todays(nvim))
  end)

  it('shows the same entries on every day of the week', function()
    local function entries(text)
      local out = {}
      for line in H.agenda_set(text):gmatch('[^\n]+') do
        table.insert(out, line)
      end
      return table.concat(out, '\n')
    end
    H.eq(entries(emacs), entries(nvim))
  end)
end)

describe('skip function with repeating events', function()
  -- Intentional difference from the Emacs function, which compares against the
  -- first scheduled date and therefore hides every later occurrence of a
  -- repeating event. Here each occurrence is shown on its own day.
  local doc = '* Weekly call\n  SCHEDULED: <' .. H.day(-21) .. ' 10:00-10:30 +1w>\n'
  local path = H.tmp_org(doc)
  local nvim = H.nvim_agenda_week(H.this_monday(), { path })

  it('shows a repeating event on its occurrence day', function()
    H.ok(H.agenda_set(nvim):find(os.date('%Y-%m-%d') .. ' | 10:00-10:30   | Scheduled  | Weekly call', 1, true), nvim)
  end)

  it('shows it once', function()
    local n = 0
    for _ in nvim:gmatch('Weekly call') do n = n + 1 end
    H.eq(1, n)
  end)
end)

describe('active timestamp inside a LOGBOOK note (vs Emacs)', function()
  local doc = table.concat({
    '* TODO Scan',
    'SCHEDULED: <2030-07-03 Wed>',
    ':LOGBOOK:',
    '- Rescheduled from "[2030-06-25 Tue]" on [2030-06-29 Sat 09:33] \\\\',
    '  Drive arrives <2030-07-02 Tue>',
    ':END:',
    '* Other',
    'See you <2030-07-04 Thu 10:00>',
    '',
  }, '\n')
  local path = H.tmp_org(doc)

  it('is listed on its own day like any plain timestamp', function()
    local emacs = H.emacs_agenda_week('2030-07-01', { path })
    local nvim = H.nvim_agenda_week('2030-07-01', { path }, { skip = false, zones = false })
    H.ok(H.agenda_set(emacs):find('2030-07-02', 1, true), 'oracle does not list it')
    H.eq(H.agenda_list(emacs), H.agenda_list(nvim))
  end)

  it('does not show up as an overdue item in later weeks', function()
    local nvim = H.nvim_agenda_week('2030-07-08', { path }, { skip = false, zones = false })
    H.eq('', H.agenda_set(nvim))
  end)

  it('is not treated as overdue today either', function()
    local past = doc:gsub('2030', '2020')
    local p = H.tmp_org(past)
    local nvim = H.agenda_set(H.nvim_agenda_week(H.this_monday(), { p }, { skip = false, zones = false }))
    local n = 0
    for _ in nvim:gmatch('TODO Scan') do n = n + 1 end
    H.eq(1, n, nvim)
  end)
end)

describe('agenda order across files (vs Emacs)', function()
  -- File order decides between entries of equal urgency, whatever their kind.
  local first = H.tmp_org(table.concat({
    '* Trip <2030-08-05 Mon>--<2030-08-09 Fri>',
    '* TODO [#C] Low priority task',
    '  SCHEDULED: <2030-08-07 Wed>',
    '* TODO Due',
    '  DEADLINE: <2030-08-07 Wed>',
    '',
  }, '\n'))
  local second = H.tmp_org(table.concat({
    '* <2030-08-07 Wed> Plain timestamp',
    '* TODO [#A] High priority deadline',
    '  DEADLINE: <2030-08-07 Wed>',
    '* TODO Normal task',
    '  SCHEDULED: <2030-08-07 Wed>',
    '* Meeting',
    '  SCHEDULED: <2030-08-07 Wed 09:00-10:00>',
    '',
  }, '\n'))

  it('matches Emacs with the files in one order', function()
    local emacs = H.emacs_agenda_week('2030-08-05', { first, second })
    local nvim = H.nvim_agenda_week('2030-08-05', { first, second }, { skip = false, zones = false })
    H.eq(H.agenda_list(emacs), H.agenda_list(nvim))
  end)

  it('matches Emacs with the files in the other order', function()
    local emacs = H.emacs_agenda_week('2030-08-05', { second, first })
    local nvim = H.nvim_agenda_week('2030-08-05', { second, first }, { skip = false, zones = false })
    H.eq(H.agenda_list(emacs), H.agenda_list(nvim))
  end)
end)

describe('agenda: scheduled delay and deadline warning cookies (vs Emacs)', function()
  local path = H.tmp_org(table.concat({
    '* TODO Delayed', 'SCHEDULED: <2030-03-05 Tue -2d>',
    '* TODO Plain', 'SCHEDULED: <2030-03-05 Tue>',
    '* TODO Warned', 'DEADLINE: <2030-03-08 Fri -1d>',
    '* TODO Repeating, first delayed', 'SCHEDULED: <2030-03-04 Mon +1w --1d>',
    '* TODO Repeating, all delayed', 'SCHEDULED: <2030-03-06 Wed +1w -1d>',
    '* TODO First warning only', 'DEADLINE: <2030-03-07 Thu +1w --2d>',
    '',
  }, '\n'))
  local emacs = H.emacs_agenda_week('2030-03-04', { path })
  local nvim = H.nvim_agenda_week('2030-03-04', { path }, { skip = false, zones = false })

  it('the same entries on the same days', function()
    H.eq(H.agenda_list(emacs), H.agenda_list(nvim))
  end)

  it('a delayed entry is not listed on its date in a week to come', function()
    H.ok(not H.agenda_list(nvim):find('Delayed', 1, true))
    H.ok(H.agenda_list(nvim):find('Plain', 1, true))
  end)
end)
