-- Fetching events: how an event becomes an entry, how an entry is brought up
-- to date, and what is written to the files.
-- Google is a scripted fake; nothing leaves the machine.
local H = require('helpers')
local gcal = require('orgmode.gcal')
local fetch = require('orgmode.gcal.fetch')
local oauth = require('orgmode.gcal.oauth')

local CAL = 'someone@example.com'

local function timed(id, summary, start, stop, extra)
  return vim.tbl_extend('force', {
    id = id,
    etag = '"1"',
    status = 'confirmed',
    summary = summary,
    start = { dateTime = start, timeZone = 'America/Chicago' },
    ['end'] = { dateTime = stop, timeZone = 'America/Chicago' },
  }, extra or {})
end

local function text(lines)
  return table.concat(lines, '\n') .. '\n'
end

local function lines_of(s)
  local out = vim.split(s, '\n')
  if out[#out] == '' then
    table.remove(out)
  end
  return out
end

describe('gcal fetch: times', function()
  it('reads RFC 3339 times', function()
    H.eq(1898953200, fetch.parse_time('2030-03-05T15:00:00Z'))
    H.eq(1898953200, fetch.parse_time('2030-03-05T09:00:00-06:00'))
    H.eq(1898953200, fetch.parse_time('2030-03-05T20:30:00.000+05:30'))
    H.eq(nil, fetch.parse_time('2030-03-05'))
    H.eq(nil, fetch.parse_time('2030-03-05T09:00:00'))
    H.eq('2030-03-05T15:00:00Z', fetch.format_time(1898953200))
  end)

  local function stamp(event, zone, zone_end)
    return { fetch.timestamp(fetch.times(event, 'America/Chicago'), zone, zone_end) }
  end

  it('writes a time range in the zone of the event', function()
    H.eq({ '<2030-03-05 Tue 09:00-09:30>', 'America/Chicago' }, stamp(timed('a', 'A', '2030-03-05T09:00:00-06:00', '2030-03-05T09:30:00-06:00')))
  end)

  it('uses the event zone, not the offset the time was sent with', function()
    local event = timed('a', 'A', '2030-03-05T15:00:00Z', '2030-03-05T16:00:00Z')
    event.start.timeZone, event['end'].timeZone = 'Europe/Paris', 'Europe/Paris'
    H.eq({ '<2030-03-05 Tue 16:00-17:00>', 'Europe/Paris' }, stamp(event))
  end)

  it('an event without length is a single time', function()
    H.eq({ '<2030-03-05 Tue 09:00>', 'America/Chicago' }, stamp(timed('a', 'A', '2030-03-05T09:00:00-06:00', '2030-03-05T09:00:00-06:00')))
  end)

  it('an end after midnight stays in the compact form', function()
    H.eq({ '<2030-03-05 Tue 23:00-01:00>', 'America/Chicago' }, stamp(timed('a', 'A', '2030-03-05T23:00:00-06:00', '2030-03-06T01:00:00-06:00')))
  end)

  it('a day or more is written as two timestamps', function()
    H.eq({ '<2030-03-05 Tue 09:00>--<2030-03-06 Wed 09:00>', 'America/Chicago' }, stamp(timed('a', 'A', '2030-03-05T09:00:00-06:00', '2030-03-06T09:00:00-06:00')))
    H.eq({ '<2030-03-05 Tue 09:00>--<2030-03-07 Thu 17:30>', 'America/Chicago' }, stamp(timed('a', 'A', '2030-03-05T09:00:00-06:00', '2030-03-07T17:30:00-06:00')))
  end)

  it('a flight keeps both zones', function()
    local event = timed('a', 'A', '2030-03-05T21:50:00-05:00', '2030-03-06T10:15:00+01:00')
    event.start.timeZone, event['end'].timeZone = 'America/New_York', 'Europe/Paris'
    H.eq({ '<2030-03-05 Tue 21:50-10:15>', 'America/New_York', 'Europe/Paris' }, stamp(event))
  end)

  it('two names of one zone are one zone', function()
    local event = timed('a', 'A', '2030-03-05T09:00:00-06:00', '2030-03-05T10:00:00-06:00')
    event['end'].timeZone = 'US/Central'
    H.eq({ '<2030-03-05 Tue 09:00-10:00>', 'America/Chicago' }, stamp(event))
  end)

  it('falls back to the zone of the calendar, then the machine', function()
    local event = timed('a', 'A', '2030-03-05T15:00:00Z', '2030-03-05T16:00:00Z')
    event.start.timeZone, event['end'].timeZone = nil, nil
    H.eq({ '<2030-03-05 Tue 09:00-10:00>', 'America/Chicago' }, stamp(event))
    event.start.timeZone = 'Not/AZone'
    H.eq({ '<2030-03-05 Tue 09:00-10:00>', 'America/Chicago' }, { fetch.timestamp(fetch.times(event, nil)) })
  end)

  it('an entry that names its zone keeps it', function()
    local event = timed('a', 'A', '2030-03-05T09:00:00-06:00', '2030-03-05T10:00:00-06:00')
    H.eq({ '<2030-03-05 Tue 16:00-17:00>', 'Europe/Paris' }, stamp(event, 'Europe/Paris'))
    H.eq({ '<2030-03-05 Tue 10:00-16:00>', 'America/New_York', 'Europe/London' }, stamp(event, 'America/New_York', 'Europe/London'))
  end)

  it('whole days: Google names the day after the last', function()
    H.eq({ '<2030-03-05 Tue>' }, stamp({ start = { date = '2030-03-05' }, ['end'] = { date = '2030-03-06' } }))
    H.eq({ '<2030-03-05 Tue>--<2030-03-07 Thu>' }, stamp({ start = { date = '2030-03-05' }, ['end'] = { date = '2030-03-08' } }))
    H.eq({ '<2030-02-28 Thu>--<2030-03-01 Fri>' }, stamp({ start = { date = '2030-02-28' }, ['end'] = { date = '2030-03-02' } }))
  end)

  it('drops seconds', function()
    H.eq({ '<2030-03-05 Tue 09:00-09:30>', 'America/Chicago' }, stamp(timed('a', 'A', '2030-03-05T09:00:20-06:00', '2030-03-05T09:30:40-06:00')))
  end)

  it('an event without a start has no times', function()
    H.eq(nil, fetch.times({ id = 'x' }))
    H.eq(nil, fetch.times({ start = { dateTime = 'soon' } }))
    H.eq(nil, fetch.times({ start = vim.NIL }))
  end)
end)

describe('gcal fetch: a new entry', function()
  it('is written as org-gcal writes it, with the zone', function()
    local event = timed('ev1', 'Team sync', '2030-03-04T09:00:00-06:00', '2030-03-04T09:30:00-06:00', {
      etag = '"3400000000000000"',
      location = 'Room 4',
      description = 'Agenda link.\n\nSecond paragraph.\n',
    })
    H.eq(text({
      '* Team sync',
      ':PROPERTIES:',
      ':ETag:     "3400000000000000"',
      ':LOCATION: Room 4',
      ':TIMEZONE: America/Chicago',
      ':calendar-id: someone@example.com',
      ':entry-id: ev1/someone@example.com',
      ':org-gcal-managed: gcal',
      ':END:',
      ':org-gcal:',
      '<2030-03-04 Mon 09:00-09:30>',
      '',
      'Agenda link.',
      '',
      'Second paragraph.',
      ':END:',
    }), text(fetch.new_entry(event, { calendar_id = CAL })))
  end)

  it('a whole-day event has no zone', function()
    local lines = fetch.new_entry({ id = 'd', etag = '"1"', summary = 'Holiday', start = { date = '2030-03-05' }, ['end'] = { date = '2030-03-06' } }, { calendar_id = CAL, level = 2 })
    H.eq('** Holiday', lines[1])
    H.eq(nil, fetch.get_property(lines, 'TIMEZONE'))
    H.ok(vim.tbl_contains(lines, '<2030-03-05 Tue>'))
  end)

  it('an event without a title is "busy"; a title is one line', function()
    H.eq('busy', fetch.title({}))
    H.eq('busy', fetch.title({ summary = vim.NIL }))
    H.eq('Two lines', fetch.title({ summary = 'Two\nlines' }))
  end)

  it('a description cannot end the drawer or start a heading', function()
    local lines = fetch.new_entry(timed('e', 'E', '2030-03-04T09:00:00-06:00', '2030-03-04T09:30:00-06:00', { description = '* item\r\n:END:\r\n** more' }), { calendar_id = CAL })
    H.eq({ '', ' * item', ': END:', ' ** more', ':END:' }, vim.list_slice(lines, #lines - 4))
  end)

  it('JSON null fields are left out', function()
    local lines = fetch.new_entry(timed('e', 'E', '2030-03-04T09:00:00-06:00', '2030-03-04T09:30:00-06:00', { location = vim.NIL, description = vim.NIL }), { calendar_id = CAL })
    H.eq(nil, fetch.get_property(lines, 'LOCATION'))
    H.eq(':END:', lines[#lines])
    H.eq('<2030-03-04 Mon 09:00-09:30>', lines[#lines - 1])
  end)
end)

local org_entry = {
  '* TODO [#A] Dinner @ Casa Example                                    :food:',
  '  SCHEDULED: <2030-03-07 Thu 19:00-21:00>',
  '  :PROPERTIES:',
  '  :TIMEZONE: Europe/Paris',
  '  :calendar-id: someone@example.com',
  '  :org-gcal-managed: org',
  '  :ETag:         "1"',
  '  :entry-id: din/someone@example.com',
  '  :END:',
  '  Notes of my own.',
}

local gcal_entry = {
  '* Team sync',
  ':PROPERTIES:',
  ':ETag:         "1"',
  ':calendar-id: someone@example.com',
  ':entry-id:       sync/someone@example.com',
  ':org-gcal-managed: gcal',
  ':END:',
  ':org-gcal:',
  '<2030-03-04 Mon 09:00-09:30>',
  '',
  'Agenda link in the description.',
  ':END:',
}

describe('gcal fetch: updating an entry', function()
  local opts = { calendar_zone = 'America/Chicago', keywords = { TODO = true, DONE = true } }

  it('does nothing when the ETag is the same', function()
    H.eq(nil, (fetch.update_entry(org_entry, timed('din', 'Other title', '2031-01-01T09:00:00-06:00', '2031-01-01T10:00:00-06:00'), opts)))
  end)

  it('a new ETag alone changes only that line', function()
    local event = timed('din', 'Dinner @ Casa Example', '2030-03-07T12:00:00-06:00', '2030-03-07T14:00:00-06:00', { etag = '"2"' })
    local lines, changes = fetch.update_entry(org_entry, event, opts)
    H.eq({}, changes)
    local expected = vim.deepcopy(org_entry)
    expected[7] = '  :ETag:     "2"'
    H.eq(text(expected), text(lines))
  end)

  it('a moved event keeps the zone the entry is written in', function()
    -- 13:30 in Chicago is 20:30 in Paris
    local event = timed('din', 'Dinner @ Casa Example', '2030-03-07T13:30:00-06:00', '2030-03-07T15:00:00-06:00', { etag = '"2"' })
    local lines, changes = fetch.update_entry(org_entry, event, opts)
    H.eq('  SCHEDULED: <2030-03-07 Thu 20:30-22:00>', lines[2])
    H.eq('Europe/Paris', (fetch.get_property(lines, 'TIMEZONE')))
    H.eq({ 'time (was <2030-03-07 Thu 19:00-21:00>)' }, changes)
    H.eq('  Notes of my own.', lines[#lines])
  end)

  it('a keyword the settings do not know is not taken for a changed title', function()
    local event = timed('din', 'Dinner @ Casa Example', '2030-03-07T12:00:00-06:00', '2030-03-07T14:00:00-06:00', { etag = '"2"' })
    local lines, changes = fetch.update_entry(org_entry, event, {})
    H.eq(org_entry[1], lines[1])
    H.eq({}, changes)
  end)

  it('a new title keeps the keyword, priority and tags', function()
    local event = timed('din', 'Supper', '2030-03-07T12:00:00-06:00', '2030-03-07T14:00:00-06:00', { etag = '"2"' })
    local lines, changes = fetch.update_entry(org_entry, event, opts)
    H.ok(lines[1]:match('^%* TODO %[#A%] Supper +:food:$'), lines[1])
    H.eq({ 'title (was "Dinner @ Casa Example")' }, changes)
  end)

  it('sets and removes the location', function()
    local event = timed('din', 'Dinner @ Casa Example', '2030-03-07T12:00:00-06:00', '2030-03-07T14:00:00-06:00', { etag = '"2"', location = 'Rue Example 4' })
    local lines, changes = fetch.update_entry(org_entry, event, opts)
    H.eq('Rue Example 4', (fetch.get_property(lines, 'LOCATION')))
    H.eq('  :LOCATION: Rue Example 4', lines[9])
    H.eq({ 'location' }, changes)
    event.location, event.etag = nil, '"3"'
    lines, changes = fetch.update_entry(lines, event, opts)
    H.eq(nil, (fetch.get_property(lines, 'LOCATION')))
    H.eq({ 'location' }, changes)
  end)

  it('an entry in org-gcal form: time and description in the drawer, zone added', function()
    local event = timed('sync', 'Team sync', '2030-03-04T10:00:00-06:00', '2030-03-04T10:30:00-06:00', { etag = '"2"', description = 'New text.\nTwo lines.' })
    local lines, changes = fetch.update_entry(gcal_entry, event, opts)
    H.eq(text({
      '* Team sync',
      ':PROPERTIES:',
      ':ETag:     "2"',
      ':calendar-id: someone@example.com',
      ':entry-id:       sync/someone@example.com',
      ':org-gcal-managed: gcal',
      ':TIMEZONE: America/Chicago',
      ':END:',
      ':org-gcal:',
      '<2030-03-04 Mon 10:00-10:30>',
      '',
      'New text.',
      'Two lines.',
      ':END:',
    }), text(lines))
    H.eq({ 'time (was <2030-03-04 Mon 09:00-09:30>)', 'description' }, changes)
  end)

  it('an emptied description empties the drawer below the time', function()
    local event = timed('sync', 'Team sync', '2030-03-04T09:00:00-06:00', '2030-03-04T09:30:00-06:00', { etag = '"2"' })
    local lines, changes = fetch.update_entry(gcal_entry, event, opts)
    H.eq({ ':org-gcal:', '<2030-03-04 Mon 09:00-09:30>', ':END:' }, vim.list_slice(lines, #lines - 2))
    H.eq({ 'description' }, changes)
  end)

  it('the description of an entry written in org is left alone', function()
    local event = timed('din', 'Dinner @ Casa Example', '2030-03-07T12:00:00-06:00', '2030-03-07T14:00:00-06:00', { etag = '"2"', description = 'From Google' })
    local lines = fetch.update_entry(org_entry, event, opts)
    H.eq(nil, text(lines):find('From Google', 1, true))
  end)

  it('a repeating entry keeps its date', function()
    local entry = vim.deepcopy(org_entry)
    entry[2] = '  SCHEDULED: <2030-03-07 Thu 19:00-21:00 +1w>'
    H.eq(true, fetch.repeats(entry))
    H.eq(false, fetch.repeats(org_entry))
    local event = timed('din', 'Dinner @ Casa Example', '2030-03-14T13:30:00-06:00', '2030-03-14T15:00:00-06:00', { etag = '"2"' })
    local lines, changes = fetch.update_entry(entry, event, opts)
    H.eq(entry[2], lines[2])
    H.eq({}, changes)
  end)

  it('a range of two timestamps is replaced whole', function()
    local entry = { '* Trip', 'SCHEDULED: <2030-03-07 Thu 09:00>--<2030-03-09 Sat 17:00>', ':PROPERTIES:', ':ETag:     "1"', ':END:' }
    local event = timed('t', 'Trip', '2030-03-07T10:00:00-06:00', '2030-03-07T11:00:00-06:00', { etag = '"2"' })
    local lines = fetch.update_entry(entry, event, opts)
    H.eq('SCHEDULED: <2030-03-07 Thu 10:00-11:00>', lines[2])
  end)

  it('an entry without a time gets the drawer', function()
    local entry = { '* Loose', ':PROPERTIES:', ':entry-id: l/someone@example.com', ':END:', 'Text.' }
    local lines = fetch.update_entry(entry, timed('l', 'Loose', '2030-03-04T09:00:00-06:00', '2030-03-04T09:30:00-06:00'), opts)
    H.eq(text({
      '* Loose', ':PROPERTIES:', ':entry-id: l/someone@example.com', ':TIMEZONE: America/Chicago', ':ETag:     "1"', ':END:',
      ':org-gcal:', '<2030-03-04 Mon 09:00-09:30>', ':END:', 'Text.',
    }), text(lines))
  end)

  it('makes a property drawer below the planning line', function()
    local lines = { '* A', '  SCHEDULED: <2030-03-04 Mon>', '  Text.' }
    fetch.set_property(lines, 'ETag', '"1"')
    H.eq({ '* A', '  SCHEDULED: <2030-03-04 Mon>', '  :PROPERTIES:', '  :ETag:     "1"', '  :END:', '  Text.' }, lines)
  end)
end)

describe('gcal fetch: planning the edits', function()
  local function run(doc, events, opts)
    local files = { ['/org/gcal.org'] = lines_of(doc) }
    for path, other in pairs((opts or {}).files or {}) do
      files[path] = lines_of(other)
    end
    local ops, report = fetch.plan(files, { { id = CAL, file = '/org/gcal.org', zone = 'America/Chicago', events = events } }, opts)
    local out = {}
    for path, lines in pairs(files) do
      out[path] = text(fetch.edit(lines, ops[path] or {}))
    end
    return out, report
  end

  it('adds new events at the end, in order of time', function()
    local out, report = run('#+TITLE: Calendar\n\n* Old\n\n', {
      timed('b', 'Second', '2030-03-05T09:00:00-06:00', '2030-03-05T10:00:00-06:00'),
      timed('a', 'First', '2030-03-04T09:00:00-06:00', '2030-03-04T10:00:00-06:00'),
    })
    local doc = out['/org/gcal.org']
    H.ok(doc:find('^#%+TITLE: Calendar\n\n%* Old\n%* First\n'), doc)
    H.ok(doc:find('\n:END:\n%* Second\n'), doc)
    H.eq(2, #report.new)
    H.eq('First <2030-03-04 Mon 09:00-10:00>', report.new[1])
    H.eq(2, report.fetched)
  end)

  it('fills an empty file', function()
    local out = run('', { timed('a', 'First', '2030-03-04T09:00:00-06:00', '2030-03-04T10:00:00-06:00') })
    H.ok(out['/org/gcal.org']:find('^%* First\n:PROPERTIES:\n'), out['/org/gcal.org'])
  end)

  it('leaves an entry with the same ETag untouched', function()
    local doc = text(gcal_entry)
    local out, report = run(doc, { timed('sync', 'Changed', '2030-03-04T10:00:00-06:00', '2030-03-04T10:30:00-06:00') })
    H.eq(doc, out['/org/gcal.org'])
    H.eq(1, report.unchanged)
  end)

  it('updates an entry in whichever file it is', function()
    local personal = '* Before\n' .. text(org_entry) .. '** Child\n* After\n'
    local event = timed('din', 'Dinner @ Casa Example', '2030-03-07T13:30:00-06:00', '2030-03-07T15:00:00-06:00', { etag = '"2"' })
    local out, report = run('', { event }, { files = { ['/org/personal.org'] = personal } })
    H.eq('\n', out['/org/gcal.org'])
    H.eq((personal:gsub('19:00%-21:00', '20:30-22:00'):gsub(':ETag:         "1"', ':ETag:     "2"')), out['/org/personal.org'])
    H.eq({ 'Dinner @ Casa Example <2030-03-07 Thu 13:30-15:00>: time (was <2030-03-07 Thu 19:00-21:00>)' }, report.updated)
  end)

  it('removes the entry of an event deleted on Google', function()
    local doc = '* Keep\n' .. text(gcal_entry) .. '\n* Also keep\n'
    local out, report = run(doc, { { id = 'sync', status = 'cancelled' } })
    H.eq('* Keep\n* Also keep\n', out['/org/gcal.org'])
    H.eq({ 'Team sync' }, report.removed)
  end)

  it('keeps a deleted event that was written in org, has children, or when told to', function()
    local doc = text(org_entry)
    local out, report = run(doc, { { id = 'din', status = 'cancelled' } }, { keywords = { TODO = true } })
    H.eq(doc, out['/org/gcal.org'])
    H.eq({ 'Dinner @ Casa Example' }, report.kept)

    doc = text(gcal_entry) .. '** My notes\n'
    out, report = run(doc, { { id = 'sync', status = 'cancelled' } })
    H.eq(doc, out['/org/gcal.org'])
    H.eq({ 'Team sync' }, report.kept)

    doc = text(gcal_entry)
    out, report = run(doc, { { id = 'sync', status = 'cancelled' } }, { remove_cancelled = false })
    H.eq(doc, out['/org/gcal.org'])
    H.eq({ 'Team sync' }, report.kept)
  end)

  it('ignores a deleted event that has no entry', function()
    local out, report = run('* A\n', { { id = 'gone', status = 'cancelled' } })
    H.eq('* A\n', out['/org/gcal.org'])
    H.eq({}, report.removed)
  end)

  local function occurrence(day, extra)
    return timed('ser_203003' .. day .. 'T150000Z', 'Standup', '2030-03-' .. day .. 'T09:00:00-06:00', '2030-03-' .. day .. 'T09:15:00-06:00',
      vim.tbl_extend('force', { recurringEventId = 'ser' }, extra or {}))
  end

  it('nests the occurrences of a repeating event under one heading', function()
    local out, report = run('', { occurrence('06'), occurrence('04') })
    local doc = out['/org/gcal.org']
    H.ok(doc:find('^%* Standup\n:PROPERTIES:\n:calendar%-id: someone@example.com\n:entry%-id: ser/someone@example.com\n:org%-gcal%-managed: gcal\n:END:\n%*%* Standup\n'), doc)
    local first = doc:find('<2030-03-04 Mon 09:00-09:15>', 1, true)
    local second = doc:find('<2030-03-06 Wed 09:00-09:15>', 1, true)
    H.ok(first and second and first < second, doc)
    H.eq(2, select(2, doc:gsub('\n%*%* Standup\n', '')))
    H.eq(2, #report.new)
  end)

  it('adds later occurrences below the ones already there', function()
    local first = run('', { occurrence('04') })['/org/gcal.org']
    local doc = first .. '\n* Something else\n'
    local out, report = run(doc, { occurrence('04'), occurrence('06') })
    local result = out['/org/gcal.org']
    H.eq(1, #report.new)
    H.eq(1, report.unchanged)
    H.ok(result:find('<2030-03-06 Wed 09:00-09:15>\n:END:\n\n* Something else\n', 1, true), result)
    H.eq(1, select(2, result:gsub('entry%-id: ser/someone', '')))
  end)

  it('leaves the occurrences of a series to the repeating org entry that was pushed', function()
    local doc = '* Standup\n  SCHEDULED: <2030-03-04 Mon 09:00-09:15 +1w>\n  :PROPERTIES:\n  :ETag:     "1"\n  :entry-id: ser/someone@example.com\n  :END:\n'
    local out, report = run(doc, { occurrence('04'), occurrence('06'), occurrence('07', { status = 'cancelled' }) })
    H.eq(doc, out['/org/gcal.org'])
    H.eq(2, report.in_series)
    H.eq({}, report.new)
  end)

  it('reports an event without a start', function()
    local _, report = run('', { { id = 'odd', summary = 'Odd' } })
    H.eq({ 'Odd (no start time)' }, report.skipped)
  end)

  it('several edits in one file do not disturb each other', function()
    local doc = text(gcal_entry) .. text(org_entry) .. '* Tail\n'
    local out, report = run(doc, {
      { id = 'sync', status = 'cancelled' },
      timed('din', 'Supper', '2030-03-07T13:30:00-06:00', '2030-03-07T15:00:00-06:00', { etag = '"2"' }),
      timed('new', 'Added', '2030-03-08T09:00:00-06:00', '2030-03-08T10:00:00-06:00'),
    }, { keywords = { TODO = true } })
    local result = out['/org/gcal.org']
    H.ok(result:find('^%* TODO %[#A%] Supper'), result)
    H.ok(result:find('\n%* Tail\n%* Added\n'), result)
    H.eq(nil, result:find('Team sync', 1, true))
    H.eq({ 1, 1, 1 }, { #report.new, #report.updated, #report.removed })
  end)
end)

describe('gcal fetch: against the files', function()
  local creds = vim.fn.tempname() .. '.json'
  H.write(creds, '{"client_id":"cid","client_secret":"sec"}')
  local NOW = fetch.parse_time('2030-03-01T12:00:00Z')

  local function session(doc, replies)
    local path = H.tmp_org(doc)
    local token = vim.fn.tempname() .. '.json'
    oauth.write_token(token, { refresh_token = 'r', access_token = 'tok', expires_at = os.time() + 3600 })
    local calls = {}
    local saved = gcal.config
    gcal.config = vim.tbl_extend('force', saved, {
      credentials_file = creds,
      token_file = token,
      files = { [CAL] = path },
      transport = function(req)
        table.insert(calls, req)
        local reply = replies[#calls]
        if not reply then return nil, 'no reply configured' end
        return { status = reply.status or 200, body = type(reply.body) == 'table' and vim.json.encode(reply.body) or reply.body or '' }
      end,
    })
    return { path = path, calls = calls, close = function()
      gcal.config = saved
      pcall(vim.cmd, 'silent! bwipeout! ' .. vim.fn.fnameescape(path))
    end }
  end

  local event = timed('ev1', 'Team sync', '2030-03-04T09:00:00-06:00', '2030-03-04T09:30:00-06:00', { etag = '"7"' })

  it('asks for the window around now and writes the file', function()
    local s = session('* Old\n', { { body = { timeZone = 'America/Chicago', items = { event } } } })
    local report, err = gcal.fetch({ now = NOW })
    H.ok(report, tostring(err))
    H.eq({}, report.errors)
    H.eq(1, #s.calls)
    H.eq('GET', s.calls[1].method)
    H.eq('https://www.googleapis.com/calendar/v3/calendars/someone%40example.com/events?singleEvents=true&showDeleted=true&maxResults=2500'
      .. '&timeMin=2030-01-30T12%3A00%3A00Z&timeMax=2030-05-30T12%3A00%3A00Z', s.calls[1].url)
    H.eq('Bearer tok', s.calls[1].headers.Authorization)
    local on_disk = H.read(s.path)
    H.ok(on_disk:find('^%* Old\n%* Team sync\n'), on_disk)
    H.ok(on_disk:find(':entry-id: ev1/someone@example.com', 1, true), on_disk)
    H.eq(false, vim.bo[vim.fn.bufnr(s.path)].modified)
    s.close()
  end)

  it('a second fetch of the same events changes nothing', function()
    local reply = { body = { items = { event } } }
    local s = session('', { reply, reply })
    assert(gcal.fetch({ now = NOW }))
    local first = H.read(s.path)
    local report = assert(gcal.fetch({ now = NOW }))
    H.eq(first, H.read(s.path))
    H.eq({ 0, 1 }, { #report.new, report.unchanged })
    s.close()
  end)

  it('a dry run reports and writes nothing', function()
    local s = session('* Old\n', { { body = { items = { event } } } })
    local report = assert(gcal.fetch({ now = NOW, dry_run = true }))
    H.eq('* Old\n', H.read(s.path))
    H.eq(1, #report.new)
    H.eq('1 event fetched: 1 would be new, 0 would be updated, 0 would be removed, 0 unchanged', gcal.describe_fetch(report)[1])
    H.eq('  new: Team sync <2030-03-04 Mon 09:00-09:30>', gcal.describe_fetch(report)[2])
    s.close()
  end)

  it('follows pages', function()
    local second = timed('ev2', 'Second', '2030-03-05T09:00:00-06:00', '2030-03-05T09:30:00-06:00')
    local s = session('', { { body = { items = { event }, nextPageToken = 'p/2' } }, { body = { items = { second } } } })
    local report = assert(gcal.fetch({ now = NOW }))
    H.eq(2, #s.calls)
    H.ok(s.calls[2].url:find('&pageToken=p%2F2', 1, true), s.calls[2].url)
    H.eq(2, #report.new)
    s.close()
  end)

  it('leaves a buffer with unsaved changes unsaved', function()
    local s = session('* Old\n', { { body = { items = { event } } } })
    vim.cmd('edit ' .. vim.fn.fnameescape(s.path))
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { '* Old, edited' })
    local report = assert(gcal.fetch({ now = NOW }))
    H.eq({}, report.errors)
    H.eq('* Old\n', H.read(s.path))
    H.eq('* Old, edited', vim.api.nvim_buf_get_lines(0, 0, 1, false)[1])
    H.eq('* Team sync', vim.api.nvim_buf_get_lines(0, 1, 2, false)[1])
    H.eq(true, vim.bo.modified)
    vim.cmd('bwipeout!')
    s.close()
  end)

  it('writes nothing when the file changed on disk under unsaved changes', function()
    local s = session('* Old\n', { { body = { items = { event } } } })
    local disk = require('orgmode.files.disk')
    disk.enable({ interval = 0, notify = false, warn_conflicts = false })
    vim.cmd('edit ' .. vim.fn.fnameescape(s.path))
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { '* Old, edited' })
    vim.uv.sleep(1100)
    H.write(s.path, '* Changed elsewhere\n')
    local report = assert(gcal.fetch({ now = NOW }))
    H.eq(1, #report.errors)
    H.eq('* Changed elsewhere\n', H.read(s.path))
    H.eq({ '* Old, edited' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    vim.cmd('bwipeout!')
    disk.disable()
    s.close()
  end)

  it('reports an error from Google and a missing calendar setting', function()
    local s = session('* Old\n', { { status = 403, body = { error = { message = 'Forbidden' } } } })
    local report, err = gcal.fetch({ now = NOW })
    H.eq(nil, report)
    H.ok(err:find('someone@example.com: Google Calendar returned HTTP 403: Forbidden', 1, true), err)
    H.eq('* Old\n', H.read(s.path))
    gcal.config.files = {}
    report, err = gcal.fetch({ now = NOW })
    H.eq(nil, report)
    H.ok(err:find('no calendar to fetch', 1, true), err)
    s.close()
  end)

  it('a fetched entry pushes back as the same event', function()
    local flight = timed('fl', 'Flight', '2030-03-05T21:50:00-05:00', '2030-03-06T10:15:00+01:00', { location = 'JFK' })
    flight.start.timeZone, flight['end'].timeZone = 'America/New_York', 'Europe/Paris'
    local s = session('', { { body = { items = { flight } } } })
    assert(gcal.fetch({ now = NOW }))
    vim.cmd('edit ' .. vim.fn.fnameescape(s.path))
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local plan, err = gcal.plan(require('orgmode').files:get_closest_headline(), { force = true })
    H.ok(plan, tostring(err))
    H.eq('Flight', plan.body.summary)
    H.eq('JFK', plan.body.location)
    H.eq({ dateTime = '2030-03-05T21:50:00-05:00', timeZone = 'America/New_York' }, plan.body.start)
    H.eq({ dateTime = '2030-03-06T10:15:00+01:00', timeZone = 'Europe/Paris' }, plan.body['end'])
    H.eq('fl', plan.event_id)
    vim.cmd('bwipeout!')
    s.close()
  end)
end)

describe('gcal fetch: fetched entries in the agenda (machine in America/Chicago)', function()
  local function event(id, summary, start, stop, zone, zone_end, extra)
    local e = timed(id, summary, start, stop, extra)
    e.start.timeZone, e['end'].timeZone = zone, zone_end or zone
    return e
  end
  local files = { ['/org/gcal.org'] = {} }
  local ops = fetch.plan(files, { { id = CAL, file = '/org/gcal.org', zone = 'America/Chicago', events = {
    event('a', 'Paris dinner', '2030-03-05T20:00:00+01:00', '2030-03-05T22:30:00+01:00', 'Europe/Paris'),
    event('b', 'Night flight', '2030-03-06T21:50:00-05:00', '2030-03-07T10:15:00+01:00', 'America/New_York', 'Europe/Paris'),
    event('c', 'Long haul', '2030-03-07T21:50:00-05:00', '2030-03-09T06:00:00+09:00', 'America/New_York', 'Asia/Tokyo'),
    { id = 'd', etag = '"1"', summary = 'Day off', start = { date = '2030-03-08' }, ['end'] = { date = '2030-03-09' } },
    event('s_20300304T150000Z', 'Standup', '2030-03-04T09:00:00-06:00', '2030-03-04T09:15:00-06:00', 'America/Chicago', nil, { recurringEventId = 's' }),
    event('s_20300306T150000Z', 'Standup', '2030-03-06T09:00:00-06:00', '2030-03-06T09:15:00-06:00', 'America/Chicago', nil, { recurringEventId = 's' }),
  } } })
  local path = H.tmp_org(text(fetch.edit({}, ops['/org/gcal.org'])))
  local agenda = H.agenda_list(H.nvim_agenda_week('2030-03-04', { path }))

  local function find(title)
    local out = {}
    for _, line in ipairs(vim.split(agenda, '\n')) do
      if line:find(title, 1, true) then
        table.insert(out, (line:gsub('%s+', ' ')))
      end
    end
    return out
  end

  it('shows a zoned event at the local time', function()
    H.eq(1, #find('Paris dinner'))
    H.ok(find('Paris dinner')[1]:find('2030-03-05 | 13:00-15:30 |', 1, true), agenda)
  end)

  it('shows a flight with its arrival', function()
    H.ok(find('Night flight')[1]:find('2030-03-06 | 20:50-03:15', 1, true), agenda)
  end)

  it('shows a journey over a day, a whole day, and each occurrence once', function()
    H.ok(#find('Long haul') >= 1 and find('Long haul')[1]:find('2030-03-07 | 20:50', 1, true), agenda)
    H.ok(find('Day off')[1]:find('2030-03-08 |', 1, true), agenda)
    H.eq(2, #find('Standup'))
    H.ok(find('Standup')[1]:find('2030-03-04 | 09:00-09:15', 1, true), agenda)
    H.ok(find('Standup')[2]:find('2030-03-06 | 09:00-09:15', 1, true), agenda)
  end)
end)
