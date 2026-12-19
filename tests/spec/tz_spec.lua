-- Time zone arithmetic, checked against GNU `date` (which uses the same zone
-- database through libc) and against hand-verified instants.
local H = require('helpers')
local tz = require('orgmode.objects.tz')

local zones = {
  'UTC', 'US/Central', 'US/Eastern', 'US/Pacific', 'America/Chicago', 'America/New_York',
  'Europe/London', 'Europe/Lisbon', 'Europe/Paris', 'Europe/Dublin',
  'Asia/Kolkata', 'Asia/Kathmandu', 'Asia/Tokyo', 'Asia/Tehran',
  'Australia/Sydney', 'Australia/Lord_Howe', 'Pacific/Auckland', 'Pacific/Kiritimati',
  'America/St_Johns', 'America/Sao_Paulo', 'America/Lima', 'America/Nuuk', 'America/Phoenix',
  'Africa/Casablanca', 'Atlantic/Azores',
}

--- Ask GNU date for the wall clock of each instant in ZONE.
local function date_oracle(zone, instants)
  local input = {}
  for _, t in ipairs(instants) do
    table.insert(input, ('@%d'):format(t))
  end
  local res = vim.system(
    { 'date', '-f', '-', '+%Y-%m-%d %H:%M:%S %z %Z' },
    { env = { TZ = zone }, stdin = table.concat(input, '\n') .. '\n', text = true }
  ):wait(20000)
  assert(res.code == 0, res.stderr)
  return vim.split(vim.trim(res.stdout), '\n')
end

local function format(zone, t)
  local w = zone:to_wall(t)
  local sign = w.offset < 0 and '-' or '+'
  local abs = math.abs(w.offset)
  return ('%04d-%02d-%02d %02d:%02d:%02d %s%02d%02d %s'):format(
    w.year, w.month, w.day, w.hour, w.min, w.sec, sign, math.floor(abs / 3600), math.floor(abs % 3600 / 60), w.abbr
  )
end

-- Deterministic spread of instants: every ~37 days from 1970 to 2060, plus
-- hourly steps around the equinox months of several years (DST changes).
local function sample_instants()
  local out = {}
  for t = 0, 2840140800, 37 * 86400 + 4321 do
    table.insert(out, t)
  end
  for _, year in ipairs({ 1987, 2006, 2007, 2019, 2026, 2027, 2030, 2038, 2045 }) do
    for _, month in ipairs({ 3, 4, 9, 10, 11 }) do
      local base = tz.days_from_civil(year, month, 1) * 86400
      for h = 0, 31 * 24, 7 do
        table.insert(out, base + h * 3600 + 1800)
      end
    end
  end
  return out
end

describe('tz calendar arithmetic', function()
  it('days_from_civil and civil_from_days agree with known dates', function()
    H.eq(0, tz.days_from_civil(1970, 1, 1))
    H.eq(-1, tz.days_from_civil(1969, 12, 31))
    H.eq(11016, tz.days_from_civil(2000, 2, 29))
    H.eq(20787, tz.days_from_civil(2026, 11, 30))
    H.eq({ 2026, 11, 30 }, { tz.civil_from_days(20787) })
    H.eq({ 1969, 12, 31 }, { tz.civil_from_days(-1) })
  end)

  it('round-trips every day from 1900 to 2100', function()
    local first, last = tz.days_from_civil(1900, 1, 1), tz.days_from_civil(2100, 12, 31)
    local prev
    for z = first, last do
      local y, m, d = tz.civil_from_days(z)
      if tz.days_from_civil(y, m, d) ~= z then
        error(('round trip failed for day %d'):format(z))
      end
      local key = y * 10000 + m * 100 + d
      if prev and key <= prev then
        error(('dates not increasing at day %d'):format(z))
      end
      prev = key
    end
  end)

  it('weekday_from_days', function()
    H.eq(4, tz.weekday_from_days(0)) -- 1970-01-01 was a Thursday
    H.eq(1, tz.weekday_from_days(tz.days_from_civil(2026, 11, 30))) -- Monday
    H.eq(0, tz.weekday_from_days(tz.days_from_civil(1969, 12, 28))) -- Sunday
  end)

  it('wall_seconds and wall_from_seconds are inverse, including before 1970', function()
    for _, s in ipairs({ 0, 1, 86399, 86400, 1796083200, -1, -86400 * 365 - 61 }) do
      H.eq(s, tz.wall_seconds(tz.wall_from_seconds(s)))
    end
    H.eq({ year = 2026, month = 11, day = 30, hour = 21, min = 50, sec = 0, wday = 1 },
      tz.wall_from_seconds(tz.wall_seconds({ year = 2026, month = 11, day = 30, hour = 21, min = 50 })))
  end)
end)

describe('tz POSIX rule parsing', function()
  it('parses a standard northern rule', function()
    local r = tz.parse_posix('CST6CDT,M3.2.0,M11.1.0')
    H.eq(-21600, r.std_offset)
    H.eq(-18000, r.dst_offset)
    H.eq({ kind = 'M', month = 3, week = 2, wday = 0, time = 7200 }, r.start)
    H.eq({ kind = 'M', month = 11, week = 1, wday = 0, time = 7200 }, r.finish)
  end)

  it('parses explicit transition times and quoted names', function()
    local r = tz.parse_posix('<-02>2<-01>,M3.5.0/-1,M10.5.0/0')
    H.eq('-02', r.std)
    H.eq('-01', r.dst)
    H.eq(-7200, r.std_offset)
    H.eq(-3600, r.dst_offset)
    H.eq(-3600, r.start.time)
    H.eq(0, r.finish.time)
  end)

  it('parses a zone without DST', function()
    local r = tz.parse_posix('IST-5:30')
    H.eq(19800, r.std_offset)
    H.eq(nil, r.dst)
  end)

  it('parses negative DST (Ireland)', function()
    local r = tz.parse_posix('IST-1GMT0,M10.5.0,M3.5.0/1')
    H.eq(3600, r.std_offset)
    H.eq(0, r.dst_offset)
  end)

  it('parses Julian day rules', function()
    local r = tz.parse_posix('XXX3YYY,J60/0,300/3:30')
    H.eq({ kind = 'J', day = 60, time = 0 }, r.start)
    H.eq({ kind = 'N', day = 300, time = 12600 }, r.finish)
  end)

  it('rejects garbage', function()
    H.eq(nil, tz.parse_posix(''))
    H.eq(nil, tz.parse_posix(nil))
    H.eq(nil, tz.parse_posix('X'))
    H.eq(nil, tz.parse_posix('CST6CDT'))
    H.eq(nil, tz.parse_posix('CST6CDT,M3.2.0'))
  end)
end)

describe('tz zone loading', function()
  it('loads aliases and canonical names to the same data', function()
    local a, b = tz.load('US/Central'), tz.load('America/Chicago')
    H.ok(a and b)
    H.eq(a.transitions, b.transitions)
  end)

  it('caches loaded zones', function()
    H.ok(rawequal(tz.load('Europe/Lisbon'), tz.load('Europe/Lisbon')))
  end)

  it('reports unknown and unsafe names without raising', function()
    for _, name in ipairs({ 'Nowhere/Nothing', '', '../../etc/passwd', '/etc/passwd', 'US/Central; rm', 'a b' }) do
      local zone, err = tz.load(name)
      H.eq(nil, zone)
      H.ok(type(err) == 'string' and err ~= '', 'no error message for ' .. name)
    end
    H.eq(nil, (tz.load(nil)))
    H.eq(nil, (tz.load(42)))
  end)

  it('rejects files that are not zone data', function()
    H.eq(nil, (tz.parse('hello world')))
    H.eq(nil, (tz.parse('TZif2' .. ('\0'):rep(10))))
    H.eq(nil, (tz.load('zone.tab')))
  end)

  it('local_name honours TZ, then /etc/localtime, then falls back to UTC', function()
    H.eq('Europe/Paris', tz.local_name({ TZ = 'Europe/Paris' }))
    H.eq('Europe/Paris', tz.local_name({ TZ = ':Europe/Paris' }))
    H.eq('US/Central', tz.local_name({ TZ = '', localtime = '/usr/share/zoneinfo/US/Central' }))
    H.eq('Asia/Tokyo', tz.local_name({ TZ = 'Not/AZone', localtime = '/usr/share/zoneinfo/Asia/Tokyo' }))
    H.eq('UTC', tz.local_name({ TZ = '', localtime = '/somewhere/else' }))
    H.eq('UTC', tz.local_name({ TZ = '', localtime = false }))
  end)
end)

describe('tz offsets vs GNU date', function()
  local instants = sample_instants()
  for _, name in ipairs(zones) do
    it(('%s: %d instants from 1970 to 2060'):format(name, #instants), function()
      local zone = assert(tz.load(name))
      local expected = date_oracle(name, instants)
      H.eq(#instants, #expected)
      for i, t in ipairs(instants) do
        local actual = format(zone, t)
        if actual ~= expected[i] then
          error(('%s at %d: expected %s, got %s'):format(name, t, expected[i], actual))
        end
      end
    end)
  end
end)

describe('tz wall clock to UTC', function()
  local function utc(name, y, mo, d, h, mi)
    return assert(tz.load(name)):to_utc({ year = y, month = mo, day = d, hour = h, min = mi })
  end
  local function iso(t)
    local w = tz.wall_from_seconds(t)
    return ('%04d-%02d-%02dT%02d:%02dZ'):format(w.year, w.month, w.day, w.hour, w.min)
  end

  it('converts ordinary times', function()
    H.eq('2026-03-14T20:05Z', iso(utc('US/Central', 2026, 3, 14, 15, 5))) -- CDT
    H.eq('2026-02-25T14:30Z', iso(utc('US/Central', 2026, 2, 25, 8, 30))) -- CST
    H.eq('2026-07-01T19:00Z', iso(utc('Europe/Lisbon', 2026, 7, 1, 20, 0)))
    H.eq('2026-12-01T20:00Z', iso(utc('Europe/Lisbon', 2026, 12, 1, 20, 0)))
    H.eq('2026-12-01T14:30Z', iso(utc('Asia/Kolkata', 2026, 12, 1, 20, 0)))
    H.eq('2026-12-31T10:00Z', iso(utc('Pacific/Kiritimati', 2027, 1, 1, 0, 0)))
  end)

  it('a time skipped by spring-forward moves forward by the gap', function()
    -- 2026-03-08 02:30 does not exist in US/Central; it becomes 03:30 CDT
    H.eq('2026-03-08T08:30Z', iso(utc('US/Central', 2026, 3, 8, 2, 30)))
    -- last instant before and first after the gap
    H.eq('2026-03-08T07:59Z', iso(utc('US/Central', 2026, 3, 8, 1, 59)))
    H.eq('2026-03-08T08:00Z', iso(utc('US/Central', 2026, 3, 8, 3, 0)))
  end)

  it('a time repeated by fall-back resolves to the first occurrence', function()
    -- 2026-11-01 01:30 happens twice in US/Central; first is CDT (UTC-5)
    H.eq('2026-11-01T06:30Z', iso(utc('US/Central', 2026, 11, 1, 1, 30)))
    H.eq('2026-11-01T08:00Z', iso(utc('US/Central', 2026, 11, 1, 2, 0)))
    H.eq('2026-10-25T00:30Z', iso(utc('Europe/London', 2026, 10, 25, 1, 30)))
  end)

  it('handles half-hour DST and negative DST', function()
    H.eq('2026-01-15T13:00Z', iso(utc('Australia/Lord_Howe', 2026, 1, 16, 0, 0))) -- +11:00
    H.eq('2026-07-15T13:30Z', iso(utc('Australia/Lord_Howe', 2026, 7, 16, 0, 0))) -- +10:30
    H.eq('2026-07-01T11:00Z', iso(utc('Europe/Dublin', 2026, 7, 1, 12, 0)))
    H.eq('2026-01-01T12:00Z', iso(utc('Europe/Dublin', 2026, 1, 1, 12, 0)))
  end)

  for _, name in ipairs(zones) do
    it(name .. ': to_utc inverts to_wall for every sampled instant', function()
      local zone = assert(tz.load(name))
      for _, t in ipairs(sample_instants()) do
        local back = zone:to_utc(zone:to_wall(t))
        if back ~= t then
          -- Only allowed for a repeated wall time: earlier instant, same clock reading
          local a, b = zone:to_wall(back), zone:to_wall(t)
          local same = a.year == b.year and a.month == b.month and a.day == b.day and a.hour == b.hour and a.min == b.min
          if not (back < t and same) then
            error(('%s: %d round-tripped to %d'):format(name, t, back))
          end
        end
      end
    end)
  end

  -- Times inside the spring-forward gap are pushed past it (02:30 -> 03:30), so
  -- the one step back in a year is from 02:30 to the real 03:00.
  it('to_utc never goes backwards over a year of half-hours, except inside the spring gap', function()
    local zone = assert(tz.load('America/New_York'))
    local prev
    local drops = 0
    local base = tz.days_from_civil(2026, 1, 1) * 86400
    for i = 0, 365 * 48 - 1 do
      local t = zone:to_utc(tz.wall_from_seconds(base + i * 1800))
      if prev and t < prev then
        drops = drops + 1
        H.eq('2026-03-08T07:00Z', iso(t))
      end
      prev = t
    end
    H.eq(1, drops)
  end)
end)

describe('tz format_offset', function()
  it('formats positive, negative and fractional offsets', function()
    H.eq('+00:00', tz.format_offset(0))
    H.eq('-06:00', tz.format_offset(-21600))
    H.eq('+05:45', tz.format_offset(20700))
    H.eq('-03:30', tz.format_offset(-12600))
  end)
end)
