-- Written times + zones -> instants -> another zone's clock, through OrgDate.
local H = require('helpers')
local tz = require('orgmode.objects.tz')

local function w(y, mo, d, h, mi)
  return { year = y, month = mo, day = d, hour = h, min = mi }
end

local function iso(t)
  local x = tz.wall_from_seconds(t)
  return ('%04d-%02d-%02dT%02d:%02dZ'):format(x.year, x.month, x.day, x.hour, x.min)
end

local Date = require('orgmode.objects.date')
local Range = require('orgmode.files.elements.range')

local function stamp(w, end_clock)
  local text = ('%04d-%02d-%02d %02d:%02d'):format(w.year, w.month, w.day, w.hour, w.min)
  if end_clock then
    text = text .. ('-%02d:%02d'):format(end_clock.hour, end_clock.min)
  end
  return '<' .. text .. '>'
end

--- What the parser makes of an entry: `start` and `end_clock` or `end_wall`
--- as written, `tz` / `tz_end` its TIMEZONE properties. Returns the instants.
local event = {}
function event.resolve(spec)
  local zone_end = spec.tz_end ~= '' and spec.tz_end or nil
  for _, name in ipairs({ spec.tz, zone_end }) do
    if not tz.load(name) then
      return nil, 'unknown time zone: ' .. name
    end
  end
  local text = stamp(spec.start, spec.end_clock)
  if spec.end_wall then
    text = text .. '--' .. stamp(spec.end_wall)
  end
  local dates = Date.from_org_date(text, {
    zone = spec.tz,
    zone_end = zone_end,
    range = Range:new({ start_line = 1, end_line = 1, start_col = 1, end_col = #text }),
  })
  if dates[2] and dates[2].timestamp < dates[1].timestamp then
    return nil, 'end is before start'
  end
  local planned = dates[1]:as_time_range()
  return { start_utc = planned.timestamp, end_utc = planned.timestamp_end, tz = planned.zone, tz_end = planned.zone_end or planned.zone }
end

--- The event as a date in its own zones, seen from ZONE (OrgDate:in_zone).
local function localize(ev, zone)
  if not tz.load(zone) then
    return nil, 'unknown time zone: ' .. zone
  end
  local date = Date.from_timestamp(ev.start_utc, { zone = ev.tz, zone_end = ev.tz_end, timestamp_end = ev.end_utc })
  local seen = date:in_zone(zone)
  return { start = seen, finish = seen:get_end(), day_offset = seen:get_end_day_offset() }
end

--- `HH:MM`, or `HH:MM-HH:MM` with `+N` when the end falls N days later.
local function format_times(v)
  local text = v.start:format('%H:%M')
  if v.finish then
    text = text .. '-' .. v.finish:format('%H:%M')
    if v.day_offset > 0 then
      text = text .. '+' .. v.day_offset
    end
  end
  return text
end

--- Resolve and render in ZONE as 'YYYY-MM-DD HH:MM[-HH:MM[+N]]'.
local function view(spec, zone)
  local ev = assert(event.resolve(spec))
  local v = assert(localize(ev, zone))
  return ('%04d-%02d-%02d %s'):format(v.start.year, v.start.month, v.start.day, format_times(v)), ev
end

describe('instants of a zoned entry', function()
  it('a single time has no end', function()
    local ev = assert(event.resolve({ start = w(2026, 12, 1, 9, 0), tz = 'US/Central' }))
    H.eq('2026-12-01T15:00Z', iso(ev.start_utc))
    H.eq(nil, ev.end_utc)
    H.eq('US/Central', ev.tz_end)
  end)

  it('a same-zone range ends the same day', function()
    local ev = assert(event.resolve({ start = w(2026, 12, 1, 9, 0), end_clock = { hour = 10, min = 30 }, tz = 'US/Central' }))
    H.eq('2026-12-01T16:30Z', iso(ev.end_utc))
  end)

  it('a same-zone range whose end clock is earlier wraps to the next day', function()
    local ev = assert(event.resolve({ start = w(2026, 11, 10, 21, 50), end_clock = { hour = 5, min = 15 }, tz = 'US/Eastern' }))
    H.eq('2026-11-11T02:50Z', iso(ev.start_utc))
    H.eq('2026-11-11T10:15Z', iso(ev.end_utc))
  end)

  it('a zero-length range stays zero-length', function()
    local ev = assert(event.resolve({ start = w(2026, 12, 1, 9, 0), end_clock = { hour = 9, min = 0 }, tz = 'UTC' }))
    H.eq(ev.start_utc, ev.end_utc)
  end)

  it('westbound flight: end clock later than start, different zones', function()
    -- LGA 09:20 Eastern -> MDW 11:10 Central: 2h50m
    local ev = assert(event.resolve({
      start = w(2026, 11, 5, 9, 20), end_clock = { hour = 11, min = 10 }, tz = 'US/Eastern', tz_end = 'US/Central',
    }))
    H.eq(2 * 3600 + 50 * 60, ev.end_utc - ev.start_utc)
  end)

  it('eastbound overnight flight arrives the next morning', function()
    -- JFK 21:50 Eastern -> LIS 10:15 Lisbon: 7h25m in December
    local ev = assert(event.resolve({
      start = w(2026, 12, 3, 21, 50), end_clock = { hour = 10, min = 15 }, tz = 'America/New_York', tz_end = 'Europe/Lisbon',
    }))
    H.eq('2026-12-04T02:50Z', iso(ev.start_utc))
    H.eq('2026-12-04T10:15Z', iso(ev.end_utc))
  end)

  it('westbound flight that lands "before" it leaves on the clock', function()
    -- Tokyo 17:00 -> Los Angeles 09:55 the same calendar day: 9h55m
    local ev = assert(event.resolve({
      start = w(2026, 6, 10, 17, 0), end_clock = { hour = 9, min = 55 }, tz = 'Asia/Tokyo', tz_end = 'US/Pacific',
    }))
    H.eq('2026-06-10T08:00Z', iso(ev.start_utc))
    H.eq('2026-06-10T16:55Z', iso(ev.end_utc))
  end)

  it('crossing the date line eastwards skips a calendar day', function()
    -- Los Angeles 23:30 Jun 10 -> Auckland 07:30 (Jun 12 local): 13h
    local ev = assert(event.resolve({
      start = w(2026, 6, 10, 23, 30), end_clock = { hour = 7, min = 30 }, tz = 'US/Pacific', tz_end = 'Pacific/Auckland',
    }))
    H.eq(13 * 3600, ev.end_utc - ev.start_utc)
    local v = assert(localize(ev, 'Pacific/Auckland'))
    H.eq({ 2026, 6, 12 }, { v.finish.year, v.finish.month, v.finish.day })
  end)

  it('an explicit range end is taken as written in the end zone', function()
    local ev = assert(event.resolve({
      start = w(2026, 12, 1, 21, 50), end_wall = w(2026, 12, 3, 6, 0), tz = 'America/New_York', tz_end = 'Asia/Tokyo',
    }))
    H.eq('2026-12-02T02:50Z', iso(ev.start_utc))
    H.eq('2026-12-02T21:00Z', iso(ev.end_utc))
  end)

  it('an explicit range that ends before it starts is an error', function()
    local ev, err = event.resolve({ start = w(2026, 12, 2, 10, 0), end_wall = w(2026, 12, 1, 10, 0), tz = 'UTC' })
    H.eq(nil, ev)
    H.eq('end is before start', err)
  end)

  it('an empty TIMEZONE_END falls back to TIMEZONE', function()
    local ev = assert(event.resolve({ start = w(2026, 12, 1, 9, 0), end_clock = { hour = 10, min = 0 }, tz = 'US/Central', tz_end = '' }))
    H.eq('US/Central', ev.tz_end)
  end)

  it('unknown zones are reported, not raised', function()
    local ev, err = event.resolve({ start = w(2026, 12, 1, 9, 0), tz = 'Mars/Olympus' })
    H.eq(nil, ev)
    H.ok(err:find('Mars/Olympus', 1, true))
    ev, err = event.resolve({ start = w(2026, 12, 1, 9, 0), tz = 'UTC', tz_end = 'Mars/Olympus' })
    H.eq(nil, ev)
    H.ok(err:find('Mars/Olympus', 1, true))
  end)

  it('uses the offset in force on the event date, not today', function()
    -- Same wall time, summer vs winter: one hour apart in UTC
    local summer = assert(event.resolve({ start = w(2026, 7, 1, 12, 0), tz = 'US/Central' }))
    local winter = assert(event.resolve({ start = w(2026, 1, 1, 12, 0), tz = 'US/Central' }))
    H.eq('2026-07-01T17:00Z', iso(summer.start_utc))
    H.eq('2026-01-01T18:00Z', iso(winter.start_utc))
  end)

  it('a range that spans the fall-back hour is an hour longer', function()
    local ev = assert(event.resolve({ start = w(2026, 10, 31, 23, 0), end_clock = { hour = 3, min = 0 }, tz = 'US/Central' }))
    H.eq(5 * 3600, ev.end_utc - ev.start_utc)
  end)
end)

describe('a date seen from another zone', function()
  it('same zone: unchanged', function()
    H.eq('2026-12-01 09:00-10:30', (view({ start = w(2026, 12, 1, 9, 0), end_clock = { hour = 10, min = 30 }, tz = 'US/Central' }, 'US/Central')))
  end)

  it('Lisbon evening seen from Chicago is the afternoon', function()
    H.eq('2026-12-01 14:00-16:30', (view({ start = w(2026, 12, 1, 20, 0), end_clock = { hour = 22, min = 30 }, tz = 'Europe/Lisbon' }, 'US/Central')))
  end)

  it('moves the event to the previous local day when needed', function()
    -- 01:00 in Lisbon is 19:00 the day before in Chicago
    H.eq('2026-11-30 19:00-20:00', (view({ start = w(2026, 12, 1, 1, 0), end_clock = { hour = 2, min = 0 }, tz = 'Europe/Lisbon' }, 'US/Central')))
  end)

  it('moves the event to the next local day when needed', function()
    H.eq('2026-12-02 04:00', (view({ start = w(2026, 12, 1, 22, 0), tz = 'US/Central' }, 'Europe/Lisbon')))
  end)

  it('marks an end on a later local day with +N', function()
    local spec = { start = w(2026, 12, 3, 21, 50), end_clock = { hour = 10, min = 15 }, tz = 'America/New_York', tz_end = 'Europe/Lisbon' }
    H.eq('2026-12-03 20:50-04:15+1', (view(spec, 'US/Central')))
    H.eq('2026-12-04 02:50-10:15', (view(spec, 'Europe/Lisbon')))
    H.eq('2026-12-03 21:50-05:15+1', (view(spec, 'America/New_York')))
    H.eq('2026-12-04 11:50-19:15', (view(spec, 'Asia/Tokyo')))
  end)

  it('applies DST of the viewing zone on the event date', function()
    -- US and Europe change clocks on different dates: mid-March the gap is 5h, not 6h
    H.eq('2026-03-20 15:00', (view({ start = w(2026, 3, 20, 20, 0), tz = 'Europe/Lisbon' }, 'US/Central')))
    H.eq('2026-03-05 14:00', (view({ start = w(2026, 3, 5, 20, 0), tz = 'Europe/Lisbon' }, 'US/Central')))
    H.eq('2026-04-05 14:00', (view({ start = w(2026, 4, 5, 20, 0), tz = 'Europe/Lisbon' }, 'US/Central')))
  end)

  it('handles zones with 30 and 45 minute offsets', function()
    H.eq('2026-12-01 19:30', (view({ start = w(2026, 12, 1, 9, 0), tz = 'US/Eastern' }, 'Asia/Kolkata')))
    H.eq('2026-12-01 19:45', (view({ start = w(2026, 12, 1, 9, 0), tz = 'US/Eastern' }, 'Asia/Kathmandu')))
  end)

  it('reports an unknown viewing zone', function()
    local ev = assert(event.resolve({ start = w(2026, 12, 1, 9, 0), tz = 'UTC' }))
    local v, err = localize(ev, 'Mars/Olympus')
    H.eq(nil, v)
    H.ok(err)
  end)

  it('agrees with GNU date for a spread of events and zone pairs', function()
    local zones = { 'US/Central', 'US/Eastern', 'US/Pacific', 'Europe/London', 'Europe/Lisbon', 'Europe/Paris', 'UTC', 'Asia/Tokyo', 'Australia/Sydney' }
    local checked = 0
    for i, from in ipairs(zones) do
      local to = zones[(i * 4) % #zones + 1]
      for month = 1, 12 do
        local spec = { start = w(2027, month, 3 + i, (i * 5 + month) % 24, 15), tz = from }
        local ev = assert(event.resolve(spec))
        local v = assert(localize(ev, to))
        local res = vim.system({ 'date', '-d', '@' .. ev.start_utc, '+%Y-%m-%d %H:%M' }, { env = { TZ = to }, text = true }):wait()
        local got = ('%04d-%02d-%02d %02d:%02d'):format(v.start.year, v.start.month, v.start.day, v.start.hour, v.start.min)
        H.eq(vim.trim(res.stdout), got, ('%s -> %s month %d'):format(from, to, month))
        -- and the instant itself: the written wall time, read back in the source zone
        local back = vim.system({ 'date', '-d', '@' .. ev.start_utc, '+%Y-%m-%d %H:%M' }, { env = { TZ = from }, text = true }):wait()
        H.eq(('2027-%02d-%02d %02d:15'):format(month, 3 + i, (i * 5 + month) % 24), vim.trim(back.stdout))
        checked = checked + 1
      end
    end
    H.eq(108, checked)
  end)
end)
