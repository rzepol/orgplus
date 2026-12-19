-- Dates carry a zone: the instant is absolute, the fields are what a clock
-- in that zone shows, and arithmetic happens where the date is.
-- The suite runs with the machine in America/Chicago.
local H = require('helpers')
local Date = require('orgmode.objects.date')
local tz = require('orgmode.objects.tz')

local function utc(y, mo, d, h, mi)
  return tz.wall_seconds({ year = y, month = mo, day = d, hour = h, min = mi })
end

local function planned(text, zone, zone_end)
  return Date.from_string(text, { active = true, zone = zone, zone_end = zone_end })
end

describe('date zones: building', function()
  it('without a zone a date is in the machine zone', function()
    local date = Date.from_string('2030-01-15 Tue 09:00', { active = true })
    H.eq('America/Chicago', date.zone)
    H.eq(false, date.zoned)
    H.eq(utc(2030, 1, 15, 15, 0), date.timestamp)
  end)

  it('with a zone the instant is that of the clock there; the text is unchanged', function()
    local date = planned('2030-01-15 Tue 09:00', 'Europe/Paris')
    H.eq({ 'Europe/Paris', true }, { date.zone, date.zoned })
    H.eq(utc(2030, 1, 15, 8, 0), date.timestamp)
    H.eq({ 2030, 1, 15, 9, 0 }, { date.year, date.month, date.day, date.hour, date.min })
    H.eq('2030-01-15 Tue 09:00', date:to_string())
  end)

  it('uses the offset in force on that date', function()
    H.eq(utc(2030, 7, 15, 7, 0), planned('2030-07-15 Mon 09:00', 'Europe/Paris').timestamp)
    H.eq(utc(2030, 7, 15, 14, 0), Date.from_string('2030-07-15 Mon 09:00', { active = true }).timestamp)
  end)

  it('a date without a time is a calendar day and takes no zone', function()
    local date = planned('2030-01-15 Tue', 'Asia/Tokyo')
    H.eq({ 'America/Chicago', false, true }, { date.zone, date.zoned, date.date_only })
  end)

  it('inactive timestamps and log notes are the machine time', function()
    H.eq('America/Chicago', Date.from_string('2030-01-15 Tue 09:00', { active = false, zone = 'Asia/Tokyo' }).zone)
    H.eq('America/Chicago', Date.from_string('2030-01-15 Tue 09:00', { active = true, type = 'LOGBOOK', zone = 'Asia/Tokyo' }).zone)
  end)

  it('a name that is not a zone falls back to the machine zone', function()
    H.eq('America/Chicago', Date:new({ year = 2030, month = 1, day = 1, hour = 9, min = 0, zone = 'Mars/Olympus' }).zone)
  end)
end)

describe('date zones: time ranges', function()
  it('the end is the next time the clock reads it', function()
    local same_day = planned('2030-01-15 Tue 09:00-10:30', 'Europe/Paris')
    H.eq(90 * 60, same_day.timestamp_end - same_day.timestamp)
    local overnight = planned('2030-01-15 Tue 23:00-01:00', 'Europe/Paris')
    H.eq(2 * 3600, overnight.timestamp_end - overnight.timestamp)
    H.eq('23:00-01:00', overnight:format_time())
  end)

  it('an end in another zone (a flight)', function()
    local flight = planned('2030-03-05 Tue 21:50-10:15', 'America/New_York', 'Europe/Paris')
    H.eq(utc(2030, 3, 6, 2, 50), flight.timestamp)
    H.eq(utc(2030, 3, 6, 9, 15), flight.timestamp_end)
    H.eq('Europe/Paris', flight.zone_end)
    H.eq('2030-03-05 Tue 21:50-10:15', flight:to_string())
    local landing = flight:get_end()
    H.eq({ 2030, 3, 6, 10, 15, 'Europe/Paris' }, { landing.year, landing.month, landing.day, landing.hour, landing.min, landing.zone })
    H.eq(1, flight:get_end_day_offset())
  end)

  it('moving the day keeps the written end; changing the time keeps the length', function()
    -- Paris changes its clocks on 2030-03-31, New York already has
    local flight = planned('2030-03-28 Thu 21:50-10:15 +1w', 'America/New_York', 'Europe/Paris')
    local before = flight.timestamp_end - flight.timestamp
    local later = flight:adjust('+1w')
    H.eq('2030-04-04 Thu 21:50-10:15 +1w', later:to_string())
    H.eq(3600, before - (later.timestamp_end - later.timestamp))
    local shifted = planned('2030-01-15 Tue 09:00-10:30', 'Europe/Paris'):adjust('+2h')
    H.eq('2030-01-15 Tue 11:00-12:30', shifted:to_string())
  end)

  it('an explicit range becomes one time range, without its repeater', function()
    local dates = Date.from_org_date('<2030-03-05 Tue 21:50 +1w>--<2030-03-07 Thu 06:30>', {
      zone = 'America/New_York', zone_end = 'Asia/Tokyo',
      range = require('orgmode.files.elements.range'):new({ start_line = 1, end_line = 1, start_col = 1, end_col = 50 }),
    })
    H.eq({ 'America/New_York', 'Asia/Tokyo' }, { dates[1].zone, dates[2].zone })
    local trip = dates[1]:as_time_range()
    H.eq(dates[2].timestamp, trip.timestamp_end)
    H.eq('Asia/Tokyo', trip.zone_end)
    H.eq(nil, trip:get_repeater())
    H.eq(false, trip.is_date_range_start)
    H.eq('21:50-06:30', trip:format_time())
  end)
end)

describe('date zones: arithmetic happens where the date is', function()
  it('a day added across the clock change keeps the clock time there', function()
    -- Paris moves to summer time on 2030-03-31; Chicago already did
    local date = planned('2030-03-30 Sat 09:00', 'Europe/Paris'):adjust('+1d')
    H.eq('2030-03-31 Sun 09:00', date:to_string())
    H.eq(utc(2030, 3, 31, 7, 0), date.timestamp)
  end)

  it('start and end of day are those of the zone', function()
    local date = planned('2030-01-15 Tue 09:00', 'Asia/Tokyo')
    H.eq(utc(2030, 1, 14, 15, 0), date:start_of('day').timestamp)
    H.eq('Asia/Tokyo', date:end_of('month').zone)
    H.eq(31, date:end_of('month').day)
  end)

  it('dates in different zones compare by instant', function()
    local paris = planned('2030-01-15 Tue 15:00', 'Europe/Paris')
    local chicago = Date.from_string('2030-01-15 Tue 09:00', { active = true })
    H.eq(true, paris:is_before(chicago))
    H.eq(3600, chicago.timestamp - paris.timestamp)
  end)

  it('repeats are stepped in the zone of the date', function()
    local weekly = planned('2030-03-04 Mon 20:00 +1w', 'Europe/Paris')
    local target = Date:new({ year = 2030, month = 4, day = 1, zone = 'Europe/Paris' })
    H.eq(true, weekly:repeats_on(target))
    local occurrence = weekly:apply_repeater_until(target)
    H.eq('2030-04-01 Mon 20:00 +1w', occurrence:to_string())
    H.eq(utc(2030, 4, 1, 18, 0), occurrence.timestamp)
  end)
end)

describe('date zones: seen from another zone', function()
  it('same instant, the other clock; the written date is kept as source', function()
    local date = planned('2030-01-15 Tue 20:00-22:30', 'Europe/Lisbon')
    local here = date:in_zone()
    H.eq({ 'America/Chicago', 2030, 1, 15, 14, 0 }, { here.zone, here.year, here.month, here.day, here.hour, here.min })
    H.eq(date.timestamp, here.timestamp)
    H.eq('14:00-16:30', here:format_time())
    H.eq(date, here.source)
    H.eq(true, here.zoned)
  end)

  it('can land on another day', function()
    local here = planned('2030-01-15 Tue 01:00', 'Europe/Lisbon'):in_zone()
    H.eq({ 14, 19 }, { here.day, here.hour })
    local there = Date.from_string('2030-01-15 Tue 22:00', { active = true }):in_zone('Asia/Tokyo')
    H.eq({ 16, 13 }, { there.day, there.hour })
  end)

  it('a date already in that zone, and a calendar day, are returned as they are', function()
    local date = Date.from_string('2030-01-15 Tue 09:00', { active = true })
    H.eq(true, rawequal(date, date:in_zone()))
    local day = Date.from_string('2030-01-15 Tue', { active = true })
    H.eq(true, rawequal(day, day:in_zone('Asia/Tokyo')))
  end)

  it('formatting does not depend on the clock changes of the machine zone', function()
    -- 02:30 on 2030-03-10 does not exist in Chicago
    local date = planned('2030-03-10 Sun 02:30', 'Europe/Paris')
    H.eq('2030-03-10 Sun 02:30', date:to_string())
    H.eq('02:30', date:format('%H:%M'))
    H.eq('Sunday 10 March 2030', date:format('%A %d %B %Y'))
  end)
end)

describe('calendar repeats', function()
  it('uses civil days across clock changes and respects the repeat limit', function()
    for _, syntax in ipairs({ '+', '++', '.+' }) do
      local weekly = planned('2030-03-03 Sun 08:30 ' .. syntax .. '1w', 'America/Chicago')
      H.eq(false, weekly:repeats_on(Date.from_string('2030-02-24')))
      H.eq(false, weekly:repeats_on(Date.from_string('2030-03-09')))
      H.eq(false, weekly:repeats_on(Date.from_string('2030-03-10'), 0))
      H.eq(true, weekly:repeats_on(Date.from_string('2030-03-10'), 1))
      H.eq(false, weekly:repeats_on(Date.from_string('2030-03-17'), 1))
      local daily = planned('2030-11-02 Sat 10:00 ' .. syntax .. '2d', 'America/Chicago')
      H.eq(false, daily:repeats_on(Date.from_string('2030-11-03')))
      H.eq(true, daily:repeats_on(Date.from_string('2030-11-04')))
    end
  end)
end)

describe('date zones: occurrence on a day of the viewer', function()
  local function day(y, m, d)
    return Date:new({ year = y, month = m, day = d })
  end

  it('a date shows on the local day it falls on', function()
    local date = planned('2030-01-15 Tue 01:00', 'Europe/Lisbon') -- 19:00 on the 14th in Chicago
    H.eq(nil, date:occurrence_on(day(2030, 1, 15)))
    local seen = date:occurrence_on(day(2030, 1, 14))
    H.eq({ 14, 19, 0 }, { seen.day, seen.hour, seen.min })
  end)

  it('each repeat is converted on its own day', function()
    local weekly = planned('2030-03-04 Mon 20:00-22:00 +1w', 'Europe/Paris')
    H.eq('13:00-15:00', weekly:occurrence_on(day(2030, 3, 4)):format_time())
    H.eq('14:00-16:00', weekly:occurrence_on(day(2030, 3, 11)):format_time()) -- Chicago is on summer time, Paris not yet
    H.eq('13:00-15:00', weekly:occurrence_on(day(2030, 4, 1)):format_time())
    H.eq(nil, weekly:occurrence_on(day(2030, 3, 5)))
    H.eq(nil, weekly:occurrence_on(day(2030, 2, 25)))
  end)

  it('the end of a range on a later local day is an arrival', function()
    local flight = planned('2030-03-05 Tue 21:50-10:15', 'America/New_York', 'Europe/Paris')
    H.eq(nil, flight:occurrence_on(day(2030, 3, 5), nil, 'end'))
    local arrival = flight:occurrence_on(day(2030, 3, 6), nil, 'end')
    H.eq({ true, 6, 3, 15 }, { arrival.is_arrival, arrival.day, arrival.hour, arrival.min })
    H.eq('20:50-03:15', arrival.departure:format_time())
    -- an end on the same local day is not an arrival
    H.eq(nil, planned('2030-03-05 Tue 09:00-10:00', 'Europe/Paris'):occurrence_on(day(2030, 3, 5), nil, 'end'))
  end)
end)

describe('the machine zone', function()
  it('is read from the zone database when that agrees with the C library', function()
    local name, zone = tz.system()
    H.eq('America/Chicago', name)
    H.eq(zone, tz.zone(nil))
    H.eq(zone, tz.zone('America/Chicago'))
    H.eq(utc(2030, 1, 15, 15, 0), zone:to_utc({ year = 2030, month = 1, day = 15, hour = 9, min = 0 }))
  end)

  it('out-of-range fields are carried over, as os.time does', function()
    for _, wall in ipairs({
      { year = 2030, month = 13, day = 1, hour = 0, min = 0 },
      { year = 2030, month = 0, day = 31, hour = 12, min = 0 },
      { year = 2030, month = 3, day = 0, hour = 25, min = 75 },
      { year = 2030, month = 2, day = 31, hour = -1, min = -5 },
    }) do
      H.eq(os.time(wall), select(2, tz.system()):to_utc(wall), vim.inspect(wall))
    end
  end)

  it('agrees with os.time and os.date through a year, clock changes included', function()
    local _, zone = tz.system()
    for hour = 0, 366 * 24, 7 do
      local wall = { year = 2030, month = 1, day = 1, hour = hour, min = 30 }
      local expected = os.time(wall)
      H.eq(expected, zone:to_utc(wall), 'hour ' .. hour)
      local ours, theirs = zone:to_wall(expected), os.date('*t', expected)
      H.eq({ theirs.year, theirs.month, theirs.day, theirs.hour, theirs.min, theirs.isdst },
        { ours.year, ours.month, ours.day, ours.hour, ours.min, ours.isdst })
    end
  end)
end)
