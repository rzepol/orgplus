-- Agenda display of entries with TIMEZONE / TIMEZONE_END.
-- The suite itself runs with the machine zone set to America/Chicago (see
-- Makefile); other machine zones are exercised through a child nvim.
local H = require('helpers')

local function entry(title, planning, props)
  local lines = { '* ' .. title, '  ' .. planning }
  if props then
    table.insert(lines, '  :PROPERTIES:')
    for _, p in ipairs(props) do
      table.insert(lines, '  :' .. p[1] .. ': ' .. p[2])
    end
    table.insert(lines, '  :END:')
  end
  return table.concat(lines, '\n')
end

local doc = table.concat({
  entry('Local breakfast', 'SCHEDULED: <2030-03-05 Tue 09:00-10:00>'),
  entry('Chicago lunch', 'SCHEDULED: <2030-03-05 Tue 12:00-13:00>', { { 'TIMEZONE', 'US/Central' } }),
  entry('Lisbon dinner', 'SCHEDULED: <2030-03-05 Tue 20:00-22:30>', { { 'TIMEZONE', 'Europe/Lisbon' } }),
  entry('Lisbon small hours', 'SCHEDULED: <2030-03-09 Sat 01:00-02:00>', { { 'TIMEZONE', 'Europe/Lisbon' } }),
  entry('Tokyo call', 'SCHEDULED: <2030-03-06 Wed 08:00>', { { 'TIMEZONE', 'Asia/Tokyo' } }),
  entry('JFK=>LIS', 'SCHEDULED: <2030-03-06 Wed 21:50-10:15>',
    { { 'TIMEZONE', 'America/New_York' }, { 'TIMEZONE_END', 'Europe/Lisbon' } }),
  entry('LGA=>MDW', 'SCHEDULED: <2030-03-08 Fri 09:20-11:10>',
    { { 'TIMEZONE', 'US/Eastern' }, { 'TIMEZONE_END', 'US/Central' } }),
  entry('Long haul', 'SCHEDULED: <2030-03-07 Thu 21:50>--<2030-03-09 Sat 06:00>',
    { { 'TIMEZONE', 'America/New_York' }, { 'TIMEZONE_END', 'Asia/Tokyo' } }),
  entry('All day in Lisbon', 'SCHEDULED: <2030-03-07 Thu>', { { 'TIMEZONE', 'Europe/Lisbon' } }),
  entry('TODO Zoned deadline', 'DEADLINE: <2030-03-08 Fri 23:30>', { { 'TIMEZONE', 'Europe/Lisbon' } }),
  entry('Bad zone', 'SCHEDULED: <2030-03-10 Sun 10:00-11:00>', { { 'TIMEZONE', 'Mars/Olympus' } }),
  entry('Empty zone', 'SCHEDULED: <2030-03-10 Sun 12:00-13:00>', { { 'TIMEZONE', '' } }),
  entry('End zone only', 'SCHEDULED: <2030-03-10 Sun 14:00-15:00>', { { 'TIMEZONE_END', 'Europe/Lisbon' } }),
  '',
}, '\n')

local function lines_of(text)
  return vim.split(text, '\n')
end

local function find(text, title)
  local out = {}
  for _, line in ipairs(lines_of(text)) do
    if line:find('| ' .. title, 1, true) or line:find(' ' .. title .. '$') then
      table.insert(out, (line:gsub('%s+', ' ')))
    end
  end
  return out
end

describe('agenda time zones, machine in America/Chicago', function()
  H.eq('America/Chicago', vim.env.TZ, 'run the suite through `make test`')
  local path = H.tmp_org(doc)
  local before = H.read(path)
  local raw = H.nvim_agenda_week('2030-03-04', { path })
  local agenda = H.agenda_list(raw)

  it('leaves entries without a TIMEZONE alone', function()
    H.eq({ '2030-03-05 | 09:00-10:00 | Scheduled | Local breakfast' }, find(agenda, 'Local breakfast'))
  end)

  it('leaves entries already in the machine zone unchanged', function()
    H.eq({ '2030-03-05 | 12:00-13:00 | Scheduled | Chicago lunch' }, find(agenda, 'Chicago lunch'))
  end)

  it('converts start and end to the machine zone', function()
    H.eq({ '2030-03-05 | 14:00-16:30 | Scheduled | Lisbon dinner' }, find(agenda, 'Lisbon dinner'))
  end)

  it('moves an entry to the previous day when the local time falls there', function()
    H.eq({ '2030-03-08 | 19:00-20:00 | Scheduled | Lisbon small hours' }, find(agenda, 'Lisbon small hours'))
  end)

  it('converts a single time and moves it across midnight', function()
    -- 08:00 Wednesday in Tokyo is 17:00 Tuesday in Chicago
    H.eq({ '2030-03-05 | 17:00 | Scheduled | Tokyo call' }, find(agenda, 'Tokyo call'))
  end)

  it('overnight flight: departure line with +1 and a line on the arrival day', function()
    H.eq({
      '2030-03-06 | 20:50-04:15+1 | Scheduled | JFK=>LIS',
      '2030-03-07 | 04:15 | Arrives | JFK=>LIS',
    }, find(agenda, 'JFK=>LIS'))
  end)

  it('same-day flight across zones: one line, no arrival line', function()
    H.eq({ '2030-03-08 | 08:20-11:10 | Scheduled | LGA=>MDW' }, find(agenda, 'LGA=>MDW'))
  end)

  it('explicit multi-day range: departure and arrival lines, no (1/3) block lines', function()
    H.eq({
      '2030-03-07 | 20:50-15:00+1 | Scheduled | Long haul',
      '2030-03-08 | 15:00 | Arrives | Long haul',
    }, find(agenda, 'Long haul'))
  end)

  it('leaves an untimed entry on its written day', function()
    H.eq({ '2030-03-07 | | Scheduled | All day in Lisbon' }, find(agenda, 'All day in Lisbon'))
  end)

  it('converts a timed deadline', function()
    H.eq({ '2030-03-08 | 17:30 | Deadline | TODO Zoned deadline' }, find(agenda, 'TODO Zoned deadline'))
  end)

  it('shows an entry with an unknown zone as written', function()
    H.eq({ '2030-03-10 | 10:00-11:00 | Scheduled | Bad zone' }, find(agenda, 'Bad zone'))
  end)

  it('treats an empty TIMEZONE as no zone', function()
    H.eq({ '2030-03-10 | 12:00-13:00 | Scheduled | Empty zone' }, find(agenda, 'Empty zone'))
  end)

  it('ignores TIMEZONE_END without TIMEZONE', function()
    H.eq({ '2030-03-10 | 14:00-15:00 | Scheduled | End zone only' }, find(agenda, 'End zone only'))
  end)

  it('sorts each day by converted time', function()
    local tuesday = {}
    for _, line in ipairs(lines_of(agenda)) do
      if line:sub(1, 10) == '2030-03-05' then
        table.insert(tuesday, (line:match('| ([^|]+)$')))
      end
    end
    H.eq({ 'Local breakfast', 'Chicago lunch', 'Lisbon dinner', 'Tokyo call' }, tuesday)
  end)

  it('rendering the agenda does not modify the file', function()
    H.eq(before, H.read(path))
  end)

  it('with conversion switched off everything is shown as written', function()
    local plain = H.agenda_list((H.nvim_agenda_week('2030-03-04', { path }, { zones = false })))
    H.eq({ '2030-03-05 | 20:00-22:30 | Scheduled | Lisbon dinner' }, find(plain, 'Lisbon dinner'))
    H.eq({ '2030-03-06 | 21:50-10:15 | Scheduled | JFK=>LIS' }, find(plain, 'JFK=>LIS'))
  end)
end)

describe('agenda time zones and daylight saving', function()
  -- The US changes clocks on 2030-03-10, Europe on 2030-03-31: in between,
  -- Lisbon is 5 hours ahead of Chicago instead of 6.
  local d = table.concat({
    entry('Before both', 'SCHEDULED: <2030-03-07 Thu 20:00>', { { 'TIMEZONE', 'Europe/Lisbon' } }),
    entry('Between', 'SCHEDULED: <2030-03-14 Thu 20:00>', { { 'TIMEZONE', 'Europe/Lisbon' } }),
    entry('After both', 'SCHEDULED: <2030-04-04 Thu 20:00>', { { 'TIMEZONE', 'Europe/Lisbon' } }),
    '',
  }, '\n')
  local path = H.tmp_org(d)

  it('uses the offsets in force on the event date', function()
    H.eq({ '2030-03-07 | 14:00 | Scheduled | Before both' },
      find(H.agenda_list((H.nvim_agenda_week('2030-03-04', { path }))), 'Before both'))
    H.eq({ '2030-03-14 | 15:00 | Scheduled | Between' },
      find(H.agenda_list((H.nvim_agenda_week('2030-03-11', { path }))), 'Between'))
    H.eq({ '2030-04-04 | 14:00 | Scheduled | After both' },
      find(H.agenda_list((H.nvim_agenda_week('2030-04-01', { path }))), 'After both'))
  end)
end)

describe('agenda time zones with the skip function', function()
  -- A full week ago keeps the scheduled row outside this view even on Sundays.
  local past = H.day(-7)
  local d = table.concat({
    entry('Past zoned event', 'SCHEDULED: <' .. past .. ' 20:00-21:00>', { { 'TIMEZONE', 'Europe/Lisbon' } }),
    entry('TODO Past zoned task', 'SCHEDULED: <' .. past .. ' 20:00>', { { 'TIMEZONE', 'Europe/Lisbon' } }),
    '',
  }, '\n')
  local path = H.tmp_org(d)
  local agenda = H.agenda_list((H.nvim_agenda_week(H.this_monday(), { path })))
  local today = os.date('%Y-%m-%d')

  it('past zoned events without a keyword do not pile up on today', function()
    for _, line in ipairs(find(agenda, 'Past zoned event')) do
      H.ok(line:sub(1, 10) ~= today or not line:find('Sched.', 1, true), line)
    end
  end)

  it('past zoned tasks are still carried forward as overdue', function()
    H.eq({ today .. ' | | Sched.7x | TODO Past zoned task' }, find(agenda, 'TODO Past zoned task'))
  end)
end)

describe('agenda time zones on machines in other zones', function()
  local expectations = {
    ['Europe/Lisbon'] = {
      ['Lisbon dinner'] = { '2030-03-05 | 20:00-22:30 | Scheduled | Lisbon dinner' },
      ['Chicago lunch'] = { '2030-03-05 | 18:00-19:00 | Scheduled | Chicago lunch' },
      ['Tokyo call'] = { '2030-03-05 | 23:00 | Scheduled | Tokyo call' },
      -- arrives the same local day it departs: no +1, no arrival line
      ['JFK=>LIS'] = { '2030-03-07 | 02:50-10:15 | Scheduled | JFK=>LIS' },
      ['LGA=>MDW'] = { '2030-03-08 | 14:20-17:10 | Scheduled | LGA=>MDW' },
      ['Long haul'] = { '2030-03-08 | 02:50-21:00 | Scheduled | Long haul' },
      ['Local breakfast'] = { '2030-03-05 | 09:00-10:00 | Scheduled | Local breakfast' },
    },
    ['Asia/Tokyo'] = {
      ['Lisbon dinner'] = { '2030-03-06 | 05:00-07:30 | Scheduled | Lisbon dinner' },
      ['Tokyo call'] = { '2030-03-06 | 08:00 | Scheduled | Tokyo call' },
      ['JFK=>LIS'] = { '2030-03-07 | 11:50-19:15 | Scheduled | JFK=>LIS' },
      ['Long haul'] = {
        '2030-03-08 | 11:50-06:00+1 | Scheduled | Long haul',
        '2030-03-09 | 06:00 | Arrives | Long haul',
      },
    },
    ['America/New_York'] = {
      ['JFK=>LIS'] = {
        '2030-03-06 | 21:50-05:15+1 | Scheduled | JFK=>LIS',
        '2030-03-07 | 05:15 | Arrives | JFK=>LIS',
      },
      ['LGA=>MDW'] = { '2030-03-08 | 09:20-12:10 | Scheduled | LGA=>MDW' },
    },
  }
  for zone, expected in pairs(expectations) do
    local agenda = H.agenda_in_zone(zone, doc, '2030-03-04')
    for title, lines in pairs(expected) do
      it(('%s: %s'):format(zone, title), function()
        H.eq(lines, find(agenda, title))
      end)
    end
  end
end)

describe('agenda time zones with repeating entries', function()
  local d = table.concat({
    entry('Weekly Lisbon call', 'SCHEDULED: <2030-01-08 Tue 20:00-21:00 +1w>', { { 'TIMEZONE', 'Europe/Lisbon' } }),
    '',
  }, '\n')
  local path = H.tmp_org(d)

  it('each occurrence is shown converted', function()
    H.eq({ '2030-01-08 | 14:00-15:00 | Scheduled | Weekly Lisbon call' },
      find(H.agenda_list((H.nvim_agenda_week('2030-01-07', { path }))), 'Weekly Lisbon call'))
    H.eq({ '2030-02-12 | 14:00-15:00 | Scheduled | Weekly Lisbon call' },
      find(H.agenda_list((H.nvim_agenda_week('2030-02-11', { path }))), 'Weekly Lisbon call'))
  end)

  -- Each occurrence is resolved in its own zone. The US changes its clocks on
  -- 2030-03-10 and Portugal on 2030-03-31; in between, 20:00 in Lisbon is
  -- 15:00 in Chicago.
  it('an occurrence between the US and European clock changes is an hour later locally', function()
    H.eq({ '2030-03-12 | 15:00-16:00 | Scheduled | Weekly Lisbon call' },
      find(H.agenda_list((H.nvim_agenda_week('2030-03-11', { path }))), 'Weekly Lisbon call'))
    H.eq({ '2030-03-26 | 15:00-16:00 | Scheduled | Weekly Lisbon call' },
      find(H.agenda_list((H.nvim_agenda_week('2030-03-25', { path }))), 'Weekly Lisbon call'))
  end)

  it('after both changes the local time is back', function()
    H.eq({ '2030-04-02 | 14:00-15:00 | Scheduled | Weekly Lisbon call' },
      find(H.agenda_list((H.nvim_agenda_week('2030-04-01', { path }))), 'Weekly Lisbon call'))
  end)

  it('nothing is shown before the first occurrence', function()
    H.eq({}, find(H.agenda_list((H.nvim_agenda_week('2029-12-31', { path }))), 'Weekly Lisbon call'))
  end)

  -- 05:30 in Lisbon is 23:30 the evening before in Chicago, until the US
  -- clocks change on 2030-03-10; from then (until Portugal follows) it is
  -- 00:30 on the same day. So one local day has no occurrence.
  it('a daily entry moves to another local day when the clocks change', function()
    local daily = H.tmp_org(entry('Lisbon standup', 'SCHEDULED: <2030-03-04 Mon 05:30 +1d>', { { 'TIMEZONE', 'Europe/Lisbon' } }) .. '\n')
    H.eq({
      '2030-03-04 | 23:30 | Scheduled | Lisbon standup',
      '2030-03-05 | 23:30 | Scheduled | Lisbon standup',
      '2030-03-06 | 23:30 | Scheduled | Lisbon standup',
      '2030-03-07 | 23:30 | Scheduled | Lisbon standup',
      '2030-03-08 | 23:30 | Scheduled | Lisbon standup',
      '2030-03-09 | 23:30 | Scheduled | Lisbon standup',
    }, find(H.agenda_list((H.nvim_agenda_week('2030-03-04', { daily }))), 'Lisbon standup'))
    H.eq({
      '2030-03-11 | 00:30 | Scheduled | Lisbon standup',
      '2030-03-12 | 00:30 | Scheduled | Lisbon standup',
    }, vim.list_slice(find(H.agenda_list((H.nvim_agenda_week('2030-03-11', { daily }))), 'Lisbon standup'), 1, 2))
  end)

  it('a weekly flight: each departure and arrival in local time', function()
    local flight = H.tmp_org(entry('Weekly JFK=>LIS', 'SCHEDULED: <2030-01-08 Tue 21:50-10:15 +1w>',
      { { 'TIMEZONE', 'America/New_York' }, { 'TIMEZONE_END', 'Europe/Lisbon' } }) .. '\n')
    H.eq({
      '2030-01-15 | 20:50-04:15+1 | Scheduled | Weekly JFK=>LIS',
      '2030-01-16 | 04:15 | Arrives | Weekly JFK=>LIS',
    }, find(H.agenda_list((H.nvim_agenda_week('2030-01-14', { flight }))), 'Weekly JFK=>LIS'))
    H.eq({
      '2030-03-12 | 20:50-05:15+1 | Scheduled | Weekly JFK=>LIS',
      '2030-03-13 | 05:15 | Arrives | Weekly JFK=>LIS',
    }, find(H.agenda_list((H.nvim_agenda_week('2030-03-11', { flight }))), 'Weekly JFK=>LIS'))
  end)
end)
