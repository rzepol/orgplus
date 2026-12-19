-- Differential tests: logging of schedule/deadline changes
-- (org-log-reschedule / org-log-redeadline).
local H = require('helpers')

local doc = table.concat({
  '* Tasks',                                   -- 1
  '** TODO Timed',                             -- 2
  '  SCHEDULED: <2026-11-30 Mon 10:00>',
  '** TODO Dated with body',                   -- 4
  '  SCHEDULED: <2026-11-30 Mon>',
  '  Body text',
  '** TODO Deadline',                          -- 7
  '  DEADLINE: <2026-12-10 Thu>',
  '** TODO Both',                              -- 9
  '  DEADLINE: <2026-12-10 Thu> SCHEDULED: <2026-12-01 Tue>',
  '  :LOGBOOK:',
  '  - State "TODO"       from "NEXT"       [2026-01-05 Mon 09:00]',
  '  :END:',
  '** TODO Unplanned',                         -- 14
  '**** Event with range',                     -- 15
  '  SCHEDULED: <2026-12-01 Tue 08:05-10:15>',
  '  :PROPERTIES:',
  '  :TIMEZONE: US/Central',
  '  :END:',
  '** TODO Repeating',                         -- 20
  '  SCHEDULED: <2026-11-30 Mon ++1w>',
  '',
}, '\n')

local function both(line, opts)
  local a, b = H.tmp_org(doc), H.tmp_org(doc)
  return H.emacs_plan(a, line, opts), H.nvim_plan(b, line, opts)
end

describe('reschedule / redeadline logging (vs Emacs)', function()
  local cases = {
    { 'reschedule a timed entry, time only', 2, { type = 'schedule', date = '2026-12-05 11:00', log = 'time' } },
    { 'reschedule with a note', 2, { type = 'schedule', date = '2026-12-05 11:00', log = 'note', note = 'Moved by request' } },
    { 'reschedule in note mode with an empty note', 2, { type = 'schedule', date = '2026-12-05', log = 'note' } },
    { 'reschedule a dated entry that has body text', 4, { type = 'schedule', date = '2026-12-07', log = 'time' } },
    { 'change a deadline', 7, { type = 'deadline', date = '2026-12-12', log = 'time' } },
    { 'change a deadline with a note', 7, { type = 'deadline', date = '2026-12-12', log = 'note', note = 'Slipped' } },
    { 'change the deadline when scheduled too', 9, { type = 'deadline', date = '2026-12-20', log = 'time' } },
    { 'first scheduling is not logged', 14, { type = 'schedule', date = '2026-12-03', log = 'time' } },
    { 'first deadline is not logged', 14, { type = 'deadline', date = '2026-12-03', log = 'note', note = 'unused' } },
    { 'reschedule a level 4 event with properties', 15, { type = 'schedule', date = '2026-12-02 09:00', log = 'time' } },
    { 'removing the schedule is logged', 4, { type = 'schedule', date = nil, log = 'time' } },
    { 'removing the deadline is logged', 7, { type = 'deadline', date = nil, log = 'time' } },
  }
  for _, c in ipairs(cases) do
    it(c[1], function()
      local emacs, nvim = both(c[2], c[3])
      H.ok(emacs ~= doc, 'oracle did not change the file')
      H.eq(emacs, nvim)
    end)
  end

  -- Emacs moves the keyword that is set or changed to the front of the
  -- planning line; so does the plugin (since 2026-12-10).
  it('reschedule when a deadline and a LOGBOOK exist: the changed keyword comes first', function()
    local emacs, nvim = both(9, { type = 'schedule', date = '2026-12-03', log = 'time' })
    H.ok(nvim:find('  SCHEDULED: <2026-12-03 Thu> DEADLINE: <2026-12-10 Thu>', 1, true), nvim)
    H.eq(emacs, nvim)
  end)

  it('nothing is logged when logging is off', function()
    local b = H.tmp_org(doc)
    local out = H.nvim_plan(b, 2, { type = 'schedule', date = '2026-12-05 11:00', log = false })
    H.ok(not out:find('Rescheduled', 1, true))
    H.ok(out:find('<2026-12-05 Sat 11:00>', 1, true))
  end)
end)

describe('order of the planning line (vs Emacs)', function()
  local planning = table.concat({
    '* TODO Scheduled only',                                              -- 1
    '  SCHEDULED: <2030-03-08 Fri>',
    '* TODO Deadline only',                                               -- 3
    '  DEADLINE: <2030-03-08 Fri>',
    '* TODO Deadline first',                                              -- 5
    '  DEADLINE: <2030-03-08 Fri> SCHEDULED: <2030-03-07 Thu>',
    '* TODO Scheduled first',                                             -- 7
    '  SCHEDULED: <2030-03-07 Thu> DEADLINE: <2030-03-08 Fri>',
    '* DONE Closed, with a deadline',                                     -- 9
    '  CLOSED: [2030-03-01 Fri 10:00] DEADLINE: <2030-03-08 Fri>',
    '* DONE Closed only',                                                 -- 11
    '  CLOSED: [2030-03-01 Fri 10:00]',
    '* TODO Odd   spacing',                                               -- 13
    '    DEADLINE: <2030-03-08 Fri>   SCHEDULED: <2030-03-07 Thu>',
    '',
  }, '\n')

  local cases = {
    { 'a deadline added to a scheduled entry comes first', 1, 'deadline', '  DEADLINE: <2030-05-02 Thu> SCHEDULED: <2030-03-08 Fri>' },
    { 'a scheduled date added to an entry with a deadline comes first', 3, 'schedule', '  SCHEDULED: <2030-05-02 Thu> DEADLINE: <2030-03-08 Fri>' },
    { 'a deadline that is first stays first', 5, 'deadline', '  DEADLINE: <2030-05-02 Thu> SCHEDULED: <2030-03-07 Thu>' },
    { 'a scheduled date that is second moves to the front', 5, 'schedule', '  SCHEDULED: <2030-05-02 Thu> DEADLINE: <2030-03-08 Fri>' },
    { 'a deadline that is second moves to the front', 7, 'deadline', '  DEADLINE: <2030-05-02 Thu> SCHEDULED: <2030-03-07 Thu>' },
    { 'a scheduled date that is first stays first', 7, 'schedule', '  SCHEDULED: <2030-05-02 Thu> DEADLINE: <2030-03-08 Fri>' },
    { 'scheduling a closed entry removes CLOSED', 9, 'schedule', '  SCHEDULED: <2030-05-02 Thu> DEADLINE: <2030-03-08 Fri>' },
    { 'a deadline for an entry that is only closed', 11, 'deadline', '  DEADLINE: <2030-05-02 Thu>' },
  }
  for _, c in ipairs(cases) do
    it(c[1], function()
      local a, b = H.tmp_org(planning), H.tmp_org(planning)
      local opts = { type = c[3], date = '2030-05-02', log = false }
      local emacs = H.emacs_plan(a, c[2], { type = c[3], date = '2030-05-02', log = 'nil' })
      local nvim = H.nvim_plan(b, c[2], opts)
      H.eq(emacs, nvim)
      H.ok(nvim:find('\n' .. c[4] .. '\n', 1, true), nvim)
    end)
  end

  it('the indentation of the planning line is kept, and the other date with it', function()
    local b = H.tmp_org(planning)
    local nvim = H.nvim_plan(b, 13, { type = 'schedule', date = '2030-05-02', log = false })
    H.ok(nvim:find('\n    SCHEDULED: <2030-05-02 Thu> DEADLINE: <2030-03-08 Fri>\n', 1, true), nvim)
  end)

  it('setting the same date again does not change the file', function()
    local b = H.tmp_org(planning)
    local nvim = H.nvim_plan(b, 1, { type = 'schedule', date = '2030-03-08', log = false })
    H.eq(planning, nvim)
  end)
end)
