-- iCalendar export, compared with Emacs (ox-icalendar).
local H = require('helpers')
local Ics = require('orgmode.export.icalendar')

local docs = {
  basic = [==[
#+TITLE: My calendar
#+AUTHOR: Someone
#+DESCRIPTION: Things to do
#+CATEGORY: work
#+TIMEZONE: America/Chicago
* Meeting with Sam                                                   :team:urgent:
:PROPERTIES:
:LOCATION: Room 4, second floor
:ID: abc-123
:END:
<2030-03-05 Tue 10:00-11:30>
Bring the notes; and the "budget", of course.
Second line of text.
* TODO Write report
DEADLINE: <2030-03-08 Fri> SCHEDULED: <2030-03-04 Mon 09:00>
Some body.
* All day thing
<2030-03-10 Sun>
* Range of days
<2030-03-11 Mon>--<2030-03-13 Wed>
* Weekly standup
<2030-03-04 Mon 09:30 +1w>
* DONE Finished task
CLOSED: [2030-03-01 Fri 12:00] DEADLINE: <2030-03-02 Sat>
* TODO [#A] Priority task without date
* Two stamps <2030-04-01 Mon 08:00> and <2030-04-02 Tue>
* Inactive only [2030-05-01 Wed]
* Timed range
<2030-03-20 Wed 22:00>--<2030-03-21 Thu 02:00>
* Yearly birthday
<2030-06-15 Sat +1y>
* TODO Repeating deadline
DEADLINE: <2030-03-15 Fri +2d>
]==],
  entries = [==[
#+CATEGORY: home
#+FILETAGS: :ftag:
* Parent event                                                        :ptag:
:PROPERTIES:
:LOCATION: Room 4, second floor
:ID: abc-123
:END:
<2030-03-05 Tue 10:00-11:30>
Body of parent.

- a list item
- another

** Child heading with stamp <2030-03-06 Wed 12:00>
Child body with *bold* and [[https://example.com][a link]].
*** Grandchild
deep text
* Not a todo with deadline
DEADLINE: <2030-03-08 Fri 17:00>
* Not a todo, scheduled
SCHEDULED: <2030-03-09 Sat>
* With description property
:PROPERTIES:
:DESCRIPTION: From the property; really
:SUMMARY: Summary from property
:END:
<2030-03-10 Sun 08:00>
Body ignored?
* Hidden                                                          :noexport:
<2030-03-11 Mon>
* COMMENT Commented
<2030-03-12 Tue>
* Monthly <2030-03-13 Wed +1m> and hourly <2030-03-14 Thu 10:00 +2h> and <2030-03-15 Fri ++3d> and <2030-03-16 Sat .+1w>
* Archived                                                          :ARCHIVE:
<2030-03-17 Sun>
* Warning cookie
DEADLINE: <2030-03-20 Wed -3d>
* A very long heading title that goes on and on and on, well past the seventy-five octets that a line may have — with ünïcödé
<2030-03-21 Thu>
]==],
  tasks = [==[
* Ünïcödé ünïcödé ünïcödé ünïcödé ünïcödé ünïcödé ünïcödé ünïcödé ünïcödé ünïcödé ünïcödé end
<2030-03-21 Thu>
This is a long paragraph of body text that should be wrapped by the plain text exporter at seventy-two columns, or perhaps not at all.
It continues here.

  Indented second paragraph.

#+begin_src sh
echo hi
#+end_src
| a | b |
| 1 | 2 |
* TODO Scheduled todo                                                  :x:
SCHEDULED: <2030-03-04 Mon 09:00 +1w>
* DONE Done todo
CLOSED: [2030-03-01 Fri 12:00] SCHEDULED: <2030-02-28 Thu>
* Plain scheduled
SCHEDULED: <2030-03-09 Sat 10:00-11:00>
* TODO [#C] Low
DEADLINE: <2030-03-30 Sat 18:00>
* Waiting is not a keyword <2030-04-01 Mon>
** Sub with inherited location
:PROPERTIES:
:END:
<2030-04-02 Tue 09:00>
]==],
  zones = [==[
#+TITLE: Calendar with /emphasis/, commas; and more
#+AUTHOR: Some One
#+FILETAGS: :ftag:
#+TODO: TODO NEXT WAIT | DONE CANCELLED
* TODO Repeats until deadline                                         :top:
DEADLINE: <2030-04-30 Tue> SCHEDULED: <2030-03-04 Mon 09:00 +1w>
:PROPERTIES:
:CATEGORY: errands
:CLASS: PRIVATE
:APPT_WARNTIME: 30
:END:
** NEXT Child of errands                                             :deep:
DEADLINE: <2030-03-20 Wed 17:00 -2d>
*** WAIT Third level <2030-03-22 Fri 08:15-09:45>
**** Fourth level is a low level heading
<2030-03-23 Sat 10:00>
A paragraph under a low level heading which is long enough that it has to be broken somewhere by the exporter.
* Zoned flight
:PROPERTIES:
:TIMEZONE: Europe/Berlin
:END:
<2030-05-01 Wed 14:00-16:30>
* UTC call
:PROPERTIES:
:TIMEZONE: UTC
:END:
<2030-05-02 Thu 14:00>
* CANCELLED Dropped
DEADLINE: <2030-03-11 Mon>
* TODO Both repeat the same
DEADLINE: <2030-03-12 Tue +1m> SCHEDULED: <2030-03-10 Sun +1m>
* TODO Deadline repeats, scheduled not
DEADLINE: <2030-03-12 Tue +1m> SCHEDULED: <2030-03-10 Sun>
* TODO Catch-up repeater
SCHEDULED: <2030-03-10 Sun ++1w>
* Inactive [2030-06-01 Sat 12:00] and active <2030-06-02 Sun>
- in a list <2030-06-03 Mon 07:00>
| in a table | <2030-06-04 Tue> |
]==],
}

---Text that can be compared: lines unfolded, what differs by design left
---out (the time of the export, who made it, the zone of the machine), and
---the names made up for entries without an ID numbered in order.
local function normal(text)
  text = text:gsub('\r', ''):gsub('\n ', '')
  local seen, count = {}, 0
  local out = {}
  for _, line in ipairs(vim.split(text, '\n')) do
    if not (line:match('^DTSTAMP:') or line:match('^PRODID:') or line:match('^X%-WR%-TIMEZONE:')) then
      line = line:gsub('^(UID:%u*%d*%-?)(%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x)$', function(prefix, id)
        if not seen[id] then
          count = count + 1
          seen[id] = 'ID' .. count
        end
        return prefix .. seen[id]
      end)
      -- Emacs doubles the blanks after a timestamp in a heading
      if line:match('^SUMMARY:') or line:match('^DESCRIPTION:') then
        line = line:gsub('([>%]])  +', '%1 ')
      end
      table.insert(out, line)
    end
  end
  return table.concat(out, '\n')
end

local function emacs(path, forms)
  return H.emacs({ path, '--eval', ("(progn (require 'ox-icalendar) %s (princ (org-export-as 'icalendar nil nil nil '(:ascii-links-to-notes nil))))"):format(forms) })
end

local cases = {
  { 'basic', 'defaults', '', {} },
  { 'basic', 'with open tasks', '(setq org-icalendar-include-todo t)', { include_todo = true } },
  { 'entries', 'defaults', '', {} },
  { 'tasks', 'all tasks, events for scheduled and deadline, alarms',
    "(setq org-icalendar-include-todo 'all org-icalendar-use-scheduled '(event-if-not-todo event-if-todo todo-start) org-icalendar-use-deadline '(event-if-todo todo-due) org-icalendar-alarm-time 15)",
    { include_todo = 'all', use_scheduled = { 'event-if-not-todo', 'event-if-todo', 'todo-start' }, use_deadline = { 'event-if-todo', 'todo-due' }, alarm_time = 15 } },
  { 'zones', 'defaults', '', {} },
  { 'zones', 'all tags, every timestamp, start from the warning, short body',
    "(setq org-icalendar-include-todo 'all org-icalendar-use-scheduled '(event-if-todo todo-start) org-icalendar-use-deadline '(event-if-not-todo event-if-todo-not-done todo-due) org-icalendar-alarm-time 10 org-icalendar-categories '(all-tags todo-state category) org-icalendar-with-timestamps t org-icalendar-todo-unscheduled-start 'deadline-warning org-icalendar-include-body 20)",
    { include_todo = 'all', use_scheduled = { 'event-if-todo', 'todo-start' }, use_deadline = { 'event-if-not-todo', 'event-if-todo-not-done', 'todo-due' }, alarm_time = 10, categories = { 'all-tags', 'todo-state', 'category' }, with_timestamps = true, todo_unscheduled_start = 'deadline-warning', include_body = 20 } },
  { 'zones', 'tasks by keyword, inactive timestamps only, no body',
    [[(setq org-icalendar-include-todo '("NEXT" "CANCELLED") org-icalendar-with-timestamps 'inactive org-icalendar-include-body nil org-icalendar-todo-unscheduled-start nil)]],
    { include_todo = { 'NEXT', 'CANCELLED' }, with_timestamps = 'inactive', include_body = false, todo_unscheduled_start = false } },
}

describe('iCalendar export (compared with Emacs)', function()
  for _, case in ipairs(cases) do
    it(case[1] .. ': ' .. case[2], function()
      local path = H.tmp_org(docs[case[1]])
      local ours = Ics.export(vim.fn.readfile(path), { filename = path, settings = case[4] })
      H.eq(normal(emacs(path, case[3])), normal(ours))
    end)
  end
end)

describe('iCalendar export: text', function()
  it('escapes backslash, comma and semicolon, and writes line ends as \\n', function()
    H.eq('a\\, b\\; c\\\\d\\nnext', Ics.cleanup('a, b; c\\d  \nnext'))
    H.eq(nil, Ics.cleanup(nil))
  end)

  it('folds at 75 characters, counting characters and not bytes', function()
    local line = 'SUMMARY:' .. ('ünïcödé '):rep(12) .. 'end'
    local folded = vim.split(Ics.fold(line), '\n')
    H.eq(75, vim.fn.strchars(folded[1]))
    H.eq(' ', folded[2]:sub(1, 1))
    H.eq(line, (table.concat(folded, '\n'):gsub('\n ', '')))
    for index = 2, #folded do
      H.ok(vim.fn.strchars(folded[index]) <= 75)
    end
    H.eq('short', Ics.fold('short'))
    H.eq(('x'):rep(75), Ics.fold(('x'):rep(75)))
    H.eq(('x'):rep(75) .. '\n x', Ics.fold(('x'):rep(76)))
  end)

  it('a file has lines that end in CR LF', function()
    H.eq('a\r\nb\r\n', Ics.for_file('a\nb\n'))
    H.eq('a\r\nb\r\n', Ics.for_file('a\r\nb\n'))
  end)
end)

describe('iCalendar export: dates', function()
  it('reads the parts of a timestamp', function()
    local stamp = Ics.timestamp('<2030-03-05 Tue 10:00-11:30 +1w -3d>')
    H.eq({ year = 2030, month = 3, day = 5, hour = 10, min = 0 }, stamp.first)
    H.eq({ year = 2030, month = 3, day = 5, hour = 11, min = 30 }, stamp.last)
    H.eq({ type = '+', value = 1, unit = 'w' }, stamp.repeater)
    H.eq({ value = 3, unit = 'd' }, stamp.warning)
    H.eq(true, stamp.active)
    H.eq(false, Ics.timestamp('[2030-03-05 Tue]').active)
    H.eq('.+', Ics.timestamp('<2030-03-05 Tue .+2d>').repeater.type)
    H.eq('++', Ics.timestamp('<2030-03-05 Tue ++1m>').repeater.type)
    H.eq(13, Ics.timestamp('<2030-03-11 Mon>--<2030-03-13 Wed>').last.day)
    H.eq(nil, Ics.timestamp('<%%(diary-float t 4 2)>'))
    H.eq(nil, Ics.timestamp('not a date'))
  end)

  it('writes starts and ends: two hours for a lone time, the day after for days', function()
    local timed = Ics.timestamp('<2030-03-05 Tue 23:00>')
    H.eq('DTSTART:20300305T230000', Ics.convert(timed, 'DTSTART'))
    H.eq('DTEND:20300306T010000', Ics.convert(timed, 'DTEND', true))
    local day = Ics.timestamp('<2030-12-31 Tue>')
    H.eq('DTSTART;VALUE=DATE:20301231', Ics.convert(day, 'DTSTART'))
    H.eq('DTEND;VALUE=DATE:20310101', Ics.convert(day, 'DTEND', true))
    local range = Ics.timestamp('<2030-03-05 Tue 10:00-11:30>')
    H.eq('DTEND:20300305T113000', Ics.convert(range, 'DTEND', true))
    H.eq('DTSTART;TZID=Asia/Tokyo:20300305T100000', Ics.convert(range, 'DTSTART', false, 'Asia/Tokyo'))
    H.eq('DTSTART;VALUE=DATE:20301231', Ics.convert(day, 'DTSTART', false, 'Asia/Tokyo'))
  end)

  it('a day stays the day across the change to summer time', function()
    for _, date in ipairs({ '2030-03-10', '2030-03-31', '2030-11-03', '2030-10-27' }) do
      local stamp = Ics.timestamp(('<%s>'):format(date))
      H.eq('DTSTART;VALUE=DATE:' .. date:gsub('-', ''), Ics.convert(stamp, 'DTSTART'))
    end
  end)
end)

describe('iCalendar export: entries', function()
  local function export(text, settings, opts)
    return Ics.export(vim.split(text, '\n'), vim.tbl_extend('force', { filename = '/tmp/cal.org', settings = settings, now = 1900000000 }, opts or {}))
  end

  it('an entry keeps its name from one export to the next, and from its ID', function()
    local text = '* A\n<2030-03-05 Tue>\n* B\n:PROPERTIES:\n:ID: my-id\n:END:\n<2030-03-06 Wed>\n'
    local first, second = export(text), export(text)
    H.eq(first, second)
    H.ok(first:find('UID:TS1-my-id', 1, true))
    local made = first:match('UID:TS1%-(%x+%-%x+%-%x+%-%x+%-%x+)')
    H.ok(made, first)
    -- another heading, another name; the same heading under another parent too
    local other = export('* A2\n<2030-03-05 Tue>\n'):match('UID:TS1%-(%S+)')
    H.ok(other ~= made)
    local nested = export('* P\n** A\n<2030-03-05 Tue>\n'):match('UID:TS1%-(%S+)')
    H.ok(nested ~= made)
  end)

  it('the time of the export is written in UTC', function()
    H.ok(export('* A <2030-03-05 Tue>\n'):find('DTSTAMP:20300317T174640Z', 1, true))
  end)

  it('the calendar is named after the file, described by the title, and names a zone', function()
    local text = export('#+TITLE: My, calendar\n#+AUTHOR: Some One\n* A <2030-03-05 Tue>\n', { timezone = 'Europe/Paris' })
    H.ok(text:find('X-WR-CALNAME:cal\n', 1, true))
    H.ok(text:find('X-WR-CALDESC:My\\, calendar\n', 1, true))
    H.ok(text:find('X-WR-TIMEZONE:Europe/Paris\n', 1, true))
    H.ok(text:find('PRODID:-//Some One//orgplus for Neovim//EN\n', 1, true))
    H.ok(text:match('^BEGIN:VCALENDAR\nVERSION:2.0\n'))
    H.ok(text:match('END:VCALENDAR\n$'))
    H.ok(export('* A <2030-03-05 Tue>\n'):match('X%-WR%-TIMEZONE:%S+'))
  end)

  it('a file without dates gives an empty calendar', function()
    local text = export('* Nothing here\ntext\n')
    H.ok(not text:find('VEVENT'))
    H.ok(text:match('CALSCALE:GREGORIAN\nEND:VCALENDAR\n$'))
  end)

  it('tags can leave entries out', function()
    local text = '* Keep <2030-03-05 Tue>\n* Drop <2030-03-06 Wed>  :private:\n** Below <2030-03-07 Thu>\n'
    H.ok(export(text):find('SUMMARY:Drop', 1, true))
    local without = export(text, { exclude_tags = { 'private' } })
    H.ok(without:find('SUMMARY:Keep', 1, true))
    H.ok(not without:find('SUMMARY:Drop', 1, true))
    H.ok(not without:find('SUMMARY:Below', 1, true))
  end)

  it('an alarm of the entry itself wins over the setting; days get none', function()
    local text = '* A\n:PROPERTIES:\n:APPT_WARNTIME: 45\n:END:\n<2030-03-05 Tue 10:00>\n* B <2030-03-05 Tue 11:00>\n* C <2030-03-05 Tue>\n'
    local out = export(text, { alarm_time = 5 })
    H.ok(out:find('TRIGGER:-P0DT0H45M0S', 1, true))
    H.ok(out:find('TRIGGER:-P0DT0H5M0S', 1, true))
    H.eq(2, select(2, out:gsub('BEGIN:VALARM', '')))
    H.eq(1, select(2, export(text):gsub('BEGIN:VALARM', '')))
  end)

  it('priorities run from 1 to 9', function()
    local out = export('* TODO [#A] a\n* TODO [#B] b\n* TODO [#C] c\n* TODO d\n', { include_todo = true })
    local found = {}
    for value in out:gmatch('PRIORITY:(%d)') do
      table.insert(found, value)
    end
    H.eq({ '1', '5', '9', '5' }, found)
  end)

  it('a repeat that iCalendar cannot say is left out of the task and reported', function()
    local _, _, notes = export('* TODO t\nDEADLINE: <2030-03-12 Tue +1m> SCHEDULED: <2030-03-10 Sun +1w>\n', { include_todo = true })
    H.eq(1, #notes)
    H.ok(notes[1]:find('repeat differently', 1, true))
  end)

  it('only the events, without the calendar around them', function()
    local body = export('* A <2030-03-05 Tue>\n', nil, { body_only = true })
    H.ok(body:match('^BEGIN:VEVENT\n'))
    H.ok(body:match('END:VEVENT\n$'))
    H.eq('', (export('* A\n', nil, { body_only = true })))
  end)

  it('the settings come from the configuration', function()
    local config = require('orgmode.config')
    local saved = config.opts.org_icalendar_include_todo
    config.opts.org_icalendar_include_todo = true
    local settings = Ics.settings()
    config.opts.org_icalendar_include_todo = saved
    H.eq(true, settings.include_todo)
    H.eq('S: ', settings.scheduled_summary_prefix)
    H.eq('all', Ics.settings({ include_todo = 'all' }).include_todo)
  end)
end)

describe('iCalendar export: files', function()
  local Export = require('orgmode.export')
  local saved = Export._agenda_files

  it('one calendar for several files, under the name set for it', function()
    local a = H.tmp_org('#+CATEGORY: one\n* A <2030-03-05 Tue>\n')
    local b = H.tmp_org('* TODO B\nDEADLINE: <2030-03-06 Wed>\n* C <2030-03-07 Thu 09:00>\n')
    local text, notes = Ics.combine({ a, b, '/nonexistent/file.org' }, { settings = { include_todo = true, combined_name = 'All of it', combined_description = 'Everything' } })
    H.ok(text:find('X-WR-CALNAME:All of it\n', 1, true))
    H.ok(text:find('X-WR-CALDESC:Everything\n', 1, true))
    H.eq(2, select(2, text:gsub('BEGIN:VEVENT', '')))
    H.eq(1, select(2, text:gsub('BEGIN:VTODO', '')))
    H.eq(1, select(2, text:gsub('BEGIN:VCALENDAR', '')))
    H.ok(text:find('CATEGORIES:one', 1, true))
    H.eq(1, #notes)
  end)

  it('writes name.ics next to the file, with CR LF', function()
    local path = H.tmp_org('* A <2030-03-05 Tue 10:00>\n')
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    local target, summary = Export.icalendar({ quiet = true })
    vim.cmd('bwipeout!')
    H.eq(vim.fn.fnamemodify(path, ':r') .. '.ics', target)
    H.eq('1 event, 0 tasks', summary)
    local handle = assert(io.open(target, 'rb'))
    local raw = handle:read('*a')
    handle:close()
    H.ok(raw:match('^BEGIN:VCALENDAR\r\n'))
    H.ok(not raw:gsub('\r\n', ''):find('[\r\n]'))
    os.remove(target)
  end)

  it('every agenda file to its own calendar, and all into one', function()
    local a = H.tmp_org('* A <2030-03-05 Tue>\n')
    local b = H.tmp_org('* B <2030-03-06 Wed>\n* C <2030-03-07 Thu>\n')
    Export._agenda_files = function()
      return { a, b }
    end
    local config = require('orgmode.config')
    local saved_target = config.opts.org_icalendar_combined_agenda_file
    local combined = vim.fn.tempname() .. '.ics'
    config.opts.org_icalendar_combined_agenda_file = combined
    local ok, err = pcall(function()
      local targets = Export.icalendar_agenda_files()
      H.eq({ vim.fn.fnamemodify(a, ':r') .. '.ics', vim.fn.fnamemodify(b, ':r') .. '.ics' }, targets)
      H.eq(2, select(2, table.concat(vim.fn.readfile(targets[2]), '\n'):gsub('BEGIN:VEVENT', '')))
      local target, summary = Export.icalendar_combine({ quiet = true })
      H.eq(combined, target)
      H.eq('3 events, 0 tasks', summary)
      H.ok(table.concat(vim.fn.readfile(combined), '\n'):find('X-WR-CALNAME:OrgMode', 1, true))
      for _, path in ipairs(targets) do
        os.remove(path)
      end
      os.remove(combined)
    end)
    Export._agenda_files = saved
    config.opts.org_icalendar_combined_agenda_file = saved_target
    if not ok then
      error(err, 0)
    end
  end)
end)
