-- Importing events from an iCalendar file.
local H = require('helpers')
local Import = require('orgmode.export.ical_import')

local ics = table.concat({
  'BEGIN:VCALENDAR',
  'VERSION:2.0',
  'BEGIN:VEVENT',
  'UID:one@example.com',
  'SUMMARY:Team meeting\\, weekly',
  'DTSTART;TZID=America/Chicago:20310506T100000',
  'DTEND;TZID=America/Chicago:20310506T113000',
  'LOCATION:Room 4\\; second floor',
  'DESCRIPTION:Agenda:\\n* first point\\nsecond line that is long enough to be',
  '  folded onto the next line',
  'RRULE:FREQ=WEEKLY;INTERVAL=2',
  'BEGIN:VALARM',
  'TRIGGER:-PT10M',
  'DESCRIPTION:not the event text',
  'END:VALARM',
  'END:VEVENT',
  'BEGIN:VEVENT',
  'UID:two@example.com',
  'SUMMARY:Holiday',
  'DTSTART;VALUE=DATE:20310704',
  'DTEND;VALUE=DATE:20310705',
  'END:VEVENT',
  'BEGIN:VEVENT',
  'UID:three@example.com',
  'SUMMARY:Trip',
  'DTSTART;VALUE=DATE:20310801',
  'DTEND;VALUE=DATE:20310804',
  'END:VEVENT',
  'BEGIN:VEVENT',
  'UID:four@example.com',
  'SUMMARY:Call',
  'DTSTART:20310506T150000Z',
  'DTEND:20310506T153000Z',
  'END:VEVENT',
  'BEGIN:VEVENT',
  'SUMMARY:Overnight',
  'DTSTART:20310506T220000',
  'DTEND:20310507T060000',
  'RRULE:FREQ=DAILY;COUNT=3',
  'END:VEVENT',
  'BEGIN:VEVENT',
  'SUMMARY:No start',
  'END:VEVENT',
  'END:VCALENDAR',
  '',
}, '\r\n')

describe('iCalendar import', function()
  it('reads the events, joined lines and escapes; an alarm is not the event', function()
    local events = Import.parse(ics)
    H.eq(5, #events)
    H.eq('Team meeting, weekly', events[1].summary)
    H.eq('Room 4; second floor', events[1].location)
    H.eq('Agenda:\n* first point\nsecond line that is long enough to be folded onto the next line', events[1].description)
    H.eq('America/Chicago', events[1].start.zone)
  end)

  it('writes timestamps: a time range, a day, several days, UTC as local time, over midnight', function()
    local events = Import.parse(ics)
    H.eq('<2031-05-06 Tue 10:00-11:30 +2w>', Import.timestamp(events[1]))
    H.eq('<2031-07-04 Fri>', Import.timestamp(events[2]))
    H.eq('<2031-08-01 Fri>--<2031-08-03 Sun>', Import.timestamp(events[3]))
    -- the tests run in America/Chicago: 15:00 UTC is 10:00 in May
    H.eq('<2031-05-06 Tue 10:00-10:30>', Import.timestamp(events[4]))
    -- a rule with a count cannot be said by a repeater
    H.eq('<2031-05-06 Tue 22:00>--<2031-05-07 Wed 06:00>', Import.timestamp(events[5]))
  end)

  it('an entry: properties, timestamp, text; a line like a heading is set off', function()
    H.eq({
      '* Team meeting, weekly',
      ':PROPERTIES:',
      ':LOCATION: Room 4; second floor',
      ':ID:       one@example.com',
      ':TIMEZONE: America/Chicago',
      ':END:',
      '<2031-05-06 Tue 10:00-11:30 +2w>',
      '',
      'Agenda:',
      ' * first point',
      'second line that is long enough to be folded onto the next line',
    }, Import.entry(Import.parse(ics)[1], 1))
    H.eq({ '** Overnight', '<2031-05-06 Tue 22:00>--<2031-05-07 Wed 06:00>' }, Import.entry(Import.parse(ics)[5], 2))
  end)

  it('adds to a file; a second import adds only what has no ID there', function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    local source = dir .. '/cal.ics'
    H.write(source, ics)
    local target = H.tmp_org('* Existing\n\n')
    local added, skipped = Import.import(source, target)
    H.eq({ 5, 0 }, { added, skipped })
    local text = H.read(target)
    H.ok(text:find('* Existing\n* Team meeting, weekly\n', 1, true), text)
    H.ok(text:find('* Call\n:PROPERTIES:\n:ICAL_UID: four@example.com\n:ID:       four@example.com\n:END:\n<2031-05-06 Tue 10:00-10:30>\n', 1, true), text)
    added, skipped = Import.import(source, target)
    -- the event without a UID cannot be recognised and comes again
    H.eq({ 1, 4 }, { added, skipped })
    vim.fn.delete(dir, 'rf')
  end)

  it('the command imports into the current buffer; a missing file is reported', function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    H.write(dir .. '/cal.ics', ics)
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org('* Existing\n')))
    local notify, said = vim.notify, nil
    vim.notify = function(message)
      said = message
    end
    vim.cmd('OrgplusIcalImport ' .. vim.fn.fnameescape(dir .. '/cal.ics'))
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    local first = said
    vim.cmd('OrgplusIcalImport ' .. vim.fn.fnameescape(dir .. '/missing.ics'))
    vim.notify = notify
    vim.cmd('silent! %bwipeout!')
    vim.fn.delete(dir, 'rf')
    H.eq('* Team meeting, weekly', lines[2])
    H.ok(first:find('5 events added, 0 already there', 1, true), first)
    H.ok(said:find('cannot read', 1, true), said)
  end)

  it('what the built-in export writes can be read back', function()
    local Export = require('orgmode.export')
    local out = Export.to_string('icalendar', { '* Meeting', '<2031-05-06 Tue 10:00-11:00>', '* Day off', '<2031-07-04 Fri>' }, {})
    local events = Import.parse(out)
    H.eq(2, #events)
    H.eq('<2031-05-06 Tue 10:00-11:00>', Import.timestamp(events[1]))
    H.eq('<2031-07-04 Fri>', Import.timestamp(events[2]))
  end)
end)
