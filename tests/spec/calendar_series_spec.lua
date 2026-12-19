local H = require('helpers')
local Import = require('orgmode.export.ical_import')
local Ical = require('orgmode.export.icalendar')
local Fetch = require('orgmode.gcal.fetch')
local Gcal = require('orgmode.gcal')
local Repeat = require('orgmode.calendar.recurrence')

local function has(text, part)
  H.ok(text:find(part, 1, true), 'Missing ' .. part .. ' in ' .. text)
end

local function lacks(text, part)
  H.ok(not text:find(part, 1, true), 'Unexpected ' .. part .. ' in ' .. text)
end

local function agenda(lines, start)
  return H.agenda_list(H.nvim_agenda_week(start or '2030-03-04', { H.tmp_org(table.concat(lines, '\n') .. '\n') }))
end

local function days(text, title)
  local out = {}
  for line in text:gmatch('[^\n]+') do
    if line:find(title, 1, true) then
      table.insert(out, line:match('2030%-%d%d%-(%d%d)'))
    end
  end
  return table.concat(out, ',')
end

local function export(lines)
  local text = Ical.export(lines, { settings = { include_todo = 'all' } })
  return table.concat(Import.unfold(text), '\n')
end

local task = [[BEGIN:VTODO
UID:todo1
SUMMARY:Send report
DTSTART;TZID=Europe/Paris:20300304T090000
DUE;TZID=Europe/Paris:20300305T103000
STATUS:IN-PROCESS
PERCENT-COMPLETE:35
PRIORITY:2
LOCATION:Office
DESCRIPTION:First line\nSecond line
BEGIN:VALARM
DESCRIPTION:Wrong text
END:VALARM
END:VTODO]]

local series = [[BEGIN:VEVENT
UID:series
SUMMARY:Standup
DTSTART;TZID=America/Chicago:20300304T090000
DTEND;TZID=America/Chicago:20300304T093000
RRULE:FREQ=DAILY;COUNT=5
EXDATE;TZID=America/Chicago:20300305T090000
RDATE;TZID=America/Chicago:20300309T090000
END:VEVENT]]
local moved = [[BEGIN:VEVENT
UID:series
RECURRENCE-ID;TZID=America/Chicago:20300306T090000
SUMMARY:Moved
DTSTART;TZID=America/Chicago:20300307T120000
DTEND;TZID=America/Chicago:20300307T123000
END:VEVENT]]
local cancelled = [[BEGIN:VEVENT
UID:series
RECURRENCE-ID:20300308T150000Z
STATUS:CANCELLED
END:VEVENT]]

describe('iCalendar tasks and exceptions', function()
  it('round trips planned tasks with status, due time, progress, priority and zone', function()
    local lines = Import.merge({}, task)
    local org = table.concat(lines, '\n')
    has(org, '* TODO [#A] Send report')
    has(org, 'DEADLINE: <2030-03-05 Tue 10:30> SCHEDULED: <2030-03-04 Mon 09:00>')
    has(org, 'First line\nSecond line')
    lacks(org, 'Wrong text')
    local out = export(lines)
    for _, field in ipairs({
      'UID:todo1',
      'DUE;TZID=Europe/Paris:20300305T103000',
      'STATUS:IN-PROCESS',
      'PRIORITY:2',
      'PERCENT-COMPLETE:35',
      'LOCATION:Office',
    }) do
      has(out, field)
    end
    lacks(out, 'BEGIN:VEVENT')
  end)

  it('respects an edited task priority and keeps task metadata off dates in the notes', function()
    local lines = Import.merge({}, task)
    lines[1] = lines[1]:gsub('#A', '#C')
    table.insert(lines, 'Follow up <2030-04-01 Mon>')
    local out = export(lines)
    has(out, 'PRIORITY:9')
    has(out, 'BEGIN:VEVENT')
    H.eq(1, select(2, out:gsub('\nUID:todo1\n', '')))
    H.eq(1, select(2, out:gsub('STATUS:IN%-PROCESS', '')))
  end)

  it('uses the imported UID and rule only for the series timestamp', function()
    local lines = Import.merge({}, series)
    table.insert(lines, 'Follow up <2030-04-01 Mon>')
    local out = export(lines)
    H.eq(2, select(2, out:gsub('BEGIN:VEVENT', '')))
    H.eq(1, select(2, out:gsub('\nUID:series\n', '')))
    H.eq(1, select(2, out:gsub('RRULE:', '')))
  end)

  it('imports completed, unscheduled, cancelled and due-only tasks', function()
    local lines = Import.merge(
      {},
      [[BEGIN:VTODO
UID:x
SUMMARY:Finished
COMPLETED:20300305T010203Z
STATUS:COMPLETED
END:VTODO
BEGIN:VTODO
UID:y
SUMMARY:Later
END:VTODO
BEGIN:VTODO
UID:z
SUMMARY:Stop
STATUS:CANCELLED
END:VTODO
BEGIN:VTODO
UID:d
SUMMARY:Due
DUE;VALUE=DATE:20300305
END:VTODO]]
    )
    local org = table.concat(lines, '\n')
    has(org, '* DONE Finished\nCLOSED: [2030-03-04 Mon 19:02]')
    has(org, '* TODO Later')
    has(org, '* DONE Stop')
    has(org, '* TODO Due\nDEADLINE: <2030-03-05 Tue>')
    local out = export(lines)
    has(out, 'COMPLETED:20300305T010203Z')
    has(out, 'STATUS:CANCELLED')
    has(out, 'DUE;VALUE=DATE:20300305')
    H.eq(4, #Import.parse(out))
  end)

  it('pairs detached instances before the master, with distinct Org ids and one calendar uid', function()
    local text = table.concat({ moved, cancelled, series }, '\n')
    local lines = Import.merge({}, text)
    local org = table.concat(lines, '\n')
    has(org, ':ID:       series#20300306T150000Z')
    has(org, ':ICAL_OVERRIDES: 20300306T150000Z')
    has(org, ':ICAL_EXDATE: 20300305T150000Z,20300308T150000Z')
    local out = export(lines)
    has(out, 'RRULE:FREQ=DAILY;COUNT=5')
    has(out, 'RECURRENCE-ID:20300306T150000Z')
    has(out, 'EXDATE:20300305T150000Z,20300308T150000Z')
    has(out, 'RDATE:20300309T150000Z')
    H.eq(2, select(2, out:gsub('\nUID:series\n', '')))
    local again, n = Import.merge(lines, text)
    H.eq(0, n)
    H.eq(lines, again)
  end)

  it('suppresses original slots and cancellations, counts before exclusions, adds RDATE', function()
    local lines = Import.merge({}, table.concat({ series, moved, cancelled }, '\n'))
    local view = agenda(lines)
    H.eq('04,07,09', days(view, 'Standup'), view)
    H.eq('07', days(view, 'Moved'), view)
  end)

  it('a later exception file updates the master without disturbing notes or other entries', function()
    local lines = Import.merge({ '* Notes', '', 'text' }, series)
    vim.list_extend(lines, { '* Another', '', 'end' })
    local updated = Import.merge(lines, cancelled .. '\n' .. moved)
    local org = table.concat(updated, '\n')
    has(org, '* Notes\n\ntext')
    has(org, '* Another\n\nend')
    has(org, ':ICAL_OVERRIDES: 20300306T150000Z')
    H.eq('04,07,09', days(agenda(updated), 'Standup'))
  end)

  it('keeps notes but hides a previously moved occurrence after cancellation', function()
    local lines = Import.merge({}, series .. '\n' .. moved)
    table.insert(lines, 'Keep this')
    local updated = Import.merge(lines, (cancelled:gsub('0308T', '0306T')))
    has(table.concat(updated, '\n'), 'Keep this')
    lacks(agenda(updated), 'Moved')
    H.eq('04,07,08,09', days(agenda(updated), 'Standup'))
    H.eq(updated, (Import.merge(updated, (cancelled:gsub('0308T', '0306T')))))
  end)

  it('keeps UTC recurrences fixed when the local clock changes', function()
    local lines = Import.merge(
      {},
      [[BEGIN:VEVENT
UID:utc
SUMMARY:UTC call
DTSTART:20300309T150000Z
RRULE:FREQ=DAILY;COUNT=2
END:VEVENT]]
    )
    local view = agenda(lines)
    H.eq('09,10', days(view, 'UTC call'), view)
    has(view, '09:00')
    has(view, '10:00')
  end)

  it('honors all-day rule bounds, BYDAY, multiple EXDATE lines and extra days', function()
    local lines = Import.merge(
      {},
      [[BEGIN:VEVENT
UID:all
SUMMARY:Every other
DTSTART;VALUE=DATE:20300304
RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR,SU;UNTIL=20300308
EXDATE;VALUE=DATE:20300304
EXDATE;VALUE=DATE:20300306
RDATE;VALUE=DATE:20300307
END:VEVENT]]
    )
    local view = agenda(lines)
    H.eq('07,08', days(view, 'Every other'), view)
    has(export(lines), 'EXDATE;VALUE=DATE:20300304,20300306')
  end)

  it('normalizes daylight-saving exceptions without shifting the wall clock', function()
    local lines = Import.merge(
      {},
      [[BEGIN:VEVENT
UID:dst
SUMMARY:Shift
DTSTART;TZID=America/Chicago:20300309T090000
DTEND;TZID=America/Chicago:20300309T100000
RRULE:FREQ=DAILY;COUNT=4
EXDATE;TZID=America/Chicago:20300310T090000,20300311T090000
END:VEVENT]]
    )
    has(table.concat(lines, '\n'), '20300310T140000Z,20300311T140000Z')
    local view = agenda(lines, '2030-03-04') .. '\n' .. agenda(lines, '2030-03-11')
    H.eq('09,12', days(view, 'Shift'), view)
    has(view, '09:00-10:00')
  end)

  it('rejects malformed dates and avoids unbounded repeaters for complex rules', function()
    H.eq(nil, Repeat.parse('20300229'))
    H.eq(nil, Repeat.parse('20300301T257000Z'))
    H.eq('', Repeat.repeater('FREQ=MONTHLY;BYDAY=-1MO'))
    H.eq('', Repeat.repeater('FREQ=WEEKLY;INTERVAL=0'))
  end)
end)

local function event(id, day, extra)
  return vim.tbl_extend(
    'force',
    { id = id, etag = '"1"', summary = id, start = { date = '2030-03-' .. day } },
    extra or {}
  )
end
local master = event('weekly', '04', {
  summary = 'Training',
  iCalUID = 'train@example.org',
  recurrence = {
    'RRULE:FREQ=DAILY;COUNT=5',
    'EXDATE;VALUE=DATE:20300305',
  },
})
local override = event(
  'opaque-id',
  '09',
  { summary = 'Rescheduled', recurringEventId = 'weekly', originalStartTime = { date = '2030-03-06' } }
)
local deleted =
  { id = 'deleted', status = 'cancelled', recurringEventId = 'weekly', originalStartTime = { date = '2030-03-07' } }
local function fetch(lines, events)
  local ops, report = Fetch.plan(
    { target = lines },
    { { id = 'cal', file = 'target', series = true, events = events } }
  )
  return Fetch.edit(lines, ops.target or {}), report
end

describe('Google series', function()
  it('leaves expanded series and unrepresentable recurrence sets intact', function()
    local lines = Fetch.series_entry(override, { calendar_id = 'cal' })
    vim.list_extend(lines, { '** Existing child', 'Local note' })
    local updated, report = fetch(lines, { master, override })
    H.eq(lines, updated)
    H.eq(1, #report.skipped)
    local complex = event('complex', '04', {
      recurrence = { 'RRULE:FREQ=WEEKLY', 'RDATE;VALUE=PERIOD:20300310T150000Z/PT2H' },
    })
    updated, report = fetch(lines, { complex })
    H.eq(lines, updated)
    H.eq(1, #report.skipped)
  end)

  it('represents masters once and nests only exceptions', function()
    local lines = fetch({}, { override, deleted, master })
    local org = table.concat(lines, '\n')
    has(org, '* Training')
    has(org, '** Rescheduled')
    has(org, ':ICAL_CANCELLED: 20300307')
    has(org, ':ICAL_OVERRIDES: 20300306')
    has(org, ':GCAL_SERIES_ID: weekly')
    has(org, ':ICAL_RECURRENCE_ID: 20300306')
    local view = agenda(lines)
    H.eq('04,08', days(view, 'Training'), view)
    H.eq('09', days(view, 'Rescheduled'), view)
    local out = export(lines)
    has(out, 'RRULE:FREQ=DAILY;COUNT=5')
    has(out, 'EXDATE;VALUE=DATE:20300305,20300307')
    has(out, 'RECURRENCE-ID;VALUE=DATE:20300306')
    H.eq(2, select(2, out:gsub('UID:train@example.org', '')))
    H.eq(lines, (fetch(lines, { master, deleted, override })))
  end)

  it('updates an unchanged parent from exception-only deltas and restores cancellations', function()
    local lines = fetch({}, { master })
    lines = fetch(lines, { override })
    has(table.concat(lines, '\n'), ':ICAL_OVERRIDES: 20300306')
    lines = fetch(lines, {
      {
        id = override.id,
        recurringEventId = 'weekly',
        status = 'cancelled',
        originalStartTime = override.originalStartTime,
      },
    })
    local text = table.concat(lines, '\n')
    has(text, ':ICAL_CANCELLED: 20300306')
    lacks(text, ':ICAL_OVERRIDES:')
    lacks(text, '** Rescheduled')
    lines = fetch(lines, { override })
    lacks(table.concat(lines, '\n'), ':ICAL_CANCELLED:')
    H.eq('04,07,08', days(agenda(lines), 'Training'))
  end)

  it('cancels the series with its managed exceptions and keeps private children', function()
    local lines = fetch({}, { master, override })
    vim.list_extend(lines, { '** Private', 'My notes' })
    local removal = { { id = 'weekly', status = 'cancelled' } }
    local updated = fetch(lines, removal)
    local org = table.concat(updated, '\n')
    has(org, ':ICAL_STATUS: CANCELLED')
    has(org, '** Private\nMy notes')
    lacks(org, '** Rescheduled')
    lacks(agenda(updated), 'Training')
    H.eq(updated, (fetch(updated, removal)))
  end)

  it('keeps a new child under its parent when updating and appending together', function()
    for _, tail in ipairs({ { '' }, { '', '* Next', 'text' } }) do
      local lines = fetch({}, { master })
      vim.list_extend(lines, tail)
      local updated = fetch(lines, { override, event('Other', '08') })
      local text = table.concat(updated, '\n')
      local following = #tail == 1 and '* Other' or '* Next'
      H.ok(text:find('** Rescheduled', 1, true) < text:find(following, 1, true), text)
      has(text, '* Other')
      H.eq(updated, (fetch(updated, { override, event('Other', '08') })))
    end
  end)

  it('turns a series into a single event without leaving a second parent or child', function()
    local lines = fetch({}, { master, override })
    local single = event('weekly', '04', { etag = '"2"', summary = 'Once' })
    local updated = fetch(lines, { single, deleted })
    local org = table.concat(updated, '\n')
    has(org, '* Once')
    lacks(org, 'ICAL_RRULE')
    lacks(org, 'ICAL_OVERRIDES')
    lacks(org, '** Rescheduled')
    H.eq('04', days(agenda(updated), 'Once'))
  end)

  it('targets an opaque exception id without clearing the parent recurrence on PATCH', function()
    local lines = fetch({}, { master, override })
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(table.concat(lines, '\n'))))
    local function plan(row)
      vim.api.nvim_win_set_cursor(0, { row, 0 })
      return assert(Gcal.plan(require('orgmode').files:get_closest_headline(), { force = true }))
    end
    local parent = plan(1)
    local child = plan(#lines)
    vim.cmd('silent! bwipeout!')
    H.eq('weekly', parent.event_id)
    H.eq(master.recurrence, parent.body.recurrence)
    H.eq('opaque-id', child.event_id)
    H.eq(nil, child.body.recurrence)
  end)

  it('recovers a changed master even if the old timestamp has an Org repeater', function()
    local lines = fetch({}, { event('repeat', '04', { recurrence = { 'RRULE:FREQ=WEEKLY' } }) })
    has(table.concat(lines, '\n'), '<2030-03-04 Mon +1w>')
    lines = fetch(lines, { event('repeat', '05', { etag = '"2"', recurrence = { 'RRULE:FREQ=MONTHLY' } }) })
    has(table.concat(lines, '\n'), '<2030-03-05 Tue +1m>')
  end)
end)

describe('calendar interoperability', function()
  it('folds UTF-8 by octet without splitting characters or emitting empty optional fields', function()
    local title = 'SUMMARY:' .. ('🌱'):rep(50)
    local file = Ical.for_file(title .. '\nCATEGORIES:\nX-WR-CALNAME:\nX-WR-CALDESC:\n')
    for line in file:gmatch('[^\r\n]+') do
      H.ok(#line <= 75)
      H.eq(0, (#line - (line:sub(1, 1) == ' ' and 1 or 8)) % 4)
    end
    H.eq(title .. '\r\n', (file:gsub('\r\n ', '')))
  end)

  it('libical parses the exported task, exceptions and recurrence set without errors', function()
    local ffi = require('ffi')
    local ok, lib = pcall(ffi.load, 'ical')
    if not ok then
      return pending('needs libical')
    end
    ffi.cdef([[
      typedef struct icalcomponent_impl icalcomponent;
      icalcomponent *icalparser_parse_string(const char *);
      int icalcomponent_count_errors(icalcomponent *);
      void icalcomponent_free(icalcomponent *);
      const char *icalcomponent_as_ical_string(icalcomponent *);
    ]])
    local lines = Import.merge({}, table.concat({ task, series, moved, cancelled }, '\n'))
    local text = Ical.for_file(Ical.export(lines, { settings = { include_todo = 'all' } }))
    local parsed = lib.icalparser_parse_string(text)
    H.ok(parsed ~= nil)
    local errors = lib.icalcomponent_count_errors(parsed)
    local roundtrip = ffi.string(lib.icalcomponent_as_ical_string(parsed))
    lib.icalcomponent_free(parsed)
    H.eq(0, errors, roundtrip)
    has(roundtrip, 'RECURRENCE-ID:')
    has(roundtrip, 'BEGIN:VTODO')
    has(roundtrip, 'EXDATE:')
    has(roundtrip, 'RRULE:')
  end)
end)
