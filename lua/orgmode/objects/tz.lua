-- Time zone arithmetic from the system zone database (TZif files, RFC 8536).
--
-- Pure Lua, no editor dependency. All instants are UTC seconds since the epoch;
-- wall-clock times are plain tables { year, month, day, hour, min }.
local M = {}

local tzdir = os.getenv('TZDIR')
M.zoneinfo_dir = tzdir and tzdir ~= '' and tzdir or '/usr/share/zoneinfo'

---------------------------------------------------------------------------
-- Calendar arithmetic (proleptic Gregorian, independent of the process zone)
---------------------------------------------------------------------------

--- Days since 1970-01-01 for a civil date.
function M.days_from_civil(y, m, d)
  if m <= 2 then
    y = y - 1
  end
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local doy = math.floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

--- Civil date for a count of days since 1970-01-01.
function M.civil_from_days(z)
  z = z + 719468
  local era = math.floor(z / 146097)
  local doe = z - era * 146097
  local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
  local y = yoe + era * 400
  local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
  local mp = math.floor((5 * doy + 2) / 153)
  local d = doy - math.floor((153 * mp + 2) / 5) + 1
  local m = mp + (mp < 10 and 3 or -9)
  if m <= 2 then
    y = y + 1
  end
  return y, m, d
end

--- Day of week for a count of days since the epoch: 0 = Sunday .. 6 = Saturday.
function M.weekday_from_days(z)
  return (z + 4) % 7
end

--- Seconds since the epoch of a wall-clock time read as if it were UTC.
---@param w { year: integer, month: integer, day: integer, hour?: integer, min?: integer, sec?: integer }
--- Fields may be out of range (month 13, day 0, minute 75), as with `os.time`.
function M.wall_seconds(w)
  local year, month = w.year, w.month
  if month < 1 or month > 12 then
    year = year + math.floor((month - 1) / 12)
    month = (month - 1) % 12 + 1
  end
  return M.days_from_civil(year, month, w.day) * 86400 + (w.hour or 0) * 3600 + (w.min or 0) * 60 + (w.sec or 0)
end

--- Inverse of `wall_seconds`.
function M.wall_from_seconds(s)
  local days = math.floor(s / 86400)
  local rem = s - days * 86400
  local y, m, d = M.civil_from_days(days)
  return {
    year = y,
    month = m,
    day = d,
    hour = math.floor(rem / 3600),
    min = math.floor(rem % 3600 / 60),
    sec = rem % 60,
    wday = M.weekday_from_days(days),
  }
end

---------------------------------------------------------------------------
-- POSIX TZ strings (the footer of a TZif file; governs dates after the table)
---------------------------------------------------------------------------

local function parse_posix_name(s, pos)
  local quoted = s:match('^<([%w+-]+)>', pos)
  if quoted then
    return quoted, pos + #quoted + 2
  end
  local name = s:match('^(%a+)', pos)
  if name and #name >= 3 then
    return name, pos + #name
  end
  return nil, pos
end

-- [+-]hh[:mm[:ss]] -> seconds (sign as written)
local function parse_posix_time(s, pos)
  local sign, h, rest = s:match('^([+-]?)(%d+)(.*)', pos)
  if not h then
    return nil, pos
  end
  local consumed = #sign + #h
  local secs = tonumber(h) * 3600
  local mm, after = rest:match('^:(%d+)(.*)')
  if mm then
    secs = secs + tonumber(mm) * 60
    consumed = consumed + 1 + #mm
    local ss = after:match('^:(%d+)')
    if ss then
      secs = secs + tonumber(ss)
      consumed = consumed + 1 + #ss
    end
  end
  if sign == '-' then
    secs = -secs
  end
  return secs, pos + consumed
end

local function parse_posix_rule(s, pos)
  local rule
  local m, w, d = s:match('^M(%d+)%.(%d+)%.(%d+)', pos)
  if m then
    rule = { kind = 'M', month = tonumber(m), week = tonumber(w), wday = tonumber(d) }
    pos = pos + #m + #w + #d + 3
  else
    local j = s:match('^J(%d+)', pos)
    if j then
      rule = { kind = 'J', day = tonumber(j) }
      pos = pos + #j + 1
    else
      local n = s:match('^(%d+)', pos)
      if not n then
        return nil, pos
      end
      rule = { kind = 'N', day = tonumber(n) }
      pos = pos + #n
    end
  end
  rule.time = 7200
  if s:sub(pos, pos) == '/' then
    local t, np = parse_posix_time(s, pos + 1)
    if not t then
      return nil, pos
    end
    rule.time, pos = t, np
  end
  return rule, pos
end

--- Parse a POSIX TZ string such as `CST6CDT,M3.2.0,M11.1.0` or `<+03>-3`.
---@return table | nil
function M.parse_posix(s)
  if not s or s == '' then
    return nil
  end
  local pos = 1
  local std, dst, off
  std, pos = parse_posix_name(s, pos)
  if not std then
    return nil
  end
  off, pos = parse_posix_time(s, pos)
  if not off then
    return nil
  end
  local rule = { std = std, std_offset = -off }
  if pos > #s then
    return rule
  end
  dst, pos = parse_posix_name(s, pos)
  if not dst then
    return nil
  end
  rule.dst = dst
  rule.dst_offset = rule.std_offset + 3600
  if s:sub(pos, pos) ~= ',' and pos <= #s then
    off, pos = parse_posix_time(s, pos)
    if not off then
      return nil
    end
    rule.dst_offset = -off
  end
  if s:sub(pos, pos) ~= ',' then
    -- DST without rules: not usable for computing transitions
    return nil
  end
  rule.start, pos = parse_posix_rule(s, pos + 1)
  if not rule.start or s:sub(pos, pos) ~= ',' then
    return nil
  end
  rule.finish, pos = parse_posix_rule(s, pos + 1)
  if not rule.finish then
    return nil
  end
  return rule
end

local function is_leap(y)
  return (y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0
end

-- Wall-clock seconds (as if UTC) at which a rule fires in a given year.
local function rule_wall_seconds(r, year)
  local days
  if r.kind == 'M' then
    local first = M.days_from_civil(year, r.month, 1)
    local shift = (r.wday - M.weekday_from_days(first)) % 7
    days = first + shift + (r.week - 1) * 7
    if r.week == 5 then
      local ny, nm = year, r.month + 1
      if nm == 13 then
        ny, nm = year + 1, 1
      end
      local next_first = M.days_from_civil(ny, nm, 1)
      while days >= next_first do
        days = days - 7
      end
    end
  elseif r.kind == 'J' then
    -- 1..365, February 29 is never counted
    local n = r.day
    if is_leap(year) and n >= 60 then
      n = n + 1
    end
    days = M.days_from_civil(year, 1, 1) + n - 1
  else
    days = M.days_from_civil(year, 1, 1) + r.day
  end
  return days * 86400 + r.time
end

-- Offset information from a POSIX rule at UTC instant t.
local function posix_lookup(rule, t)
  if not rule.dst then
    return rule.std_offset, rule.std, false
  end
  local year = M.wall_from_seconds(t + rule.std_offset).year
  for y = year - 1, year + 1 do
    local start = rule_wall_seconds(rule.start, y) - rule.std_offset
    local finish = rule_wall_seconds(rule.finish, y) - rule.dst_offset
    if start < finish then
      if t >= start and t < finish then
        return rule.dst_offset, rule.dst, true
      end
    else
      -- Southern hemisphere: DST spans the new year
      local next_finish = rule_wall_seconds(rule.finish, y + 1) - rule.dst_offset
      if t >= start and t < next_finish then
        return rule.dst_offset, rule.dst, true
      end
    end
  end
  return rule.std_offset, rule.std, false
end

---------------------------------------------------------------------------
-- TZif parsing
---------------------------------------------------------------------------

local function be_uint(s, pos, n)
  local v = 0
  for i = 0, n - 1 do
    v = v * 256 + s:byte(pos + i)
  end
  return v
end

local function be_int32(s, pos)
  local v = be_uint(s, pos, 4)
  if v >= 2 ^ 31 then
    v = v - 2 ^ 32
  end
  return v
end

local function be_int64(s, pos)
  local hi = be_int32(s, pos)
  local lo = be_uint(s, pos + 4, 4)
  return hi * 2 ^ 32 + lo
end

local function read_header(data, pos)
  if #data < pos + 43 or data:sub(pos, pos + 3) ~= 'TZif' then
    return nil
  end
  local version = data:sub(pos + 4, pos + 4)
  local c = pos + 20
  return {
    version = version == '\0' and 1 or tonumber(version) or 2,
    isutcnt = be_uint(data, c, 4),
    isstdcnt = be_uint(data, c + 4, 4),
    leapcnt = be_uint(data, c + 8, 4),
    timecnt = be_uint(data, c + 12, 4),
    typecnt = be_uint(data, c + 16, 4),
    charcnt = be_uint(data, c + 20, 4),
  }
end

---@class OrgplusZone
---@field name string
---@field transitions number[] UTC instants, ascending
---@field indices integer[] type index (1-based) in effect from each transition
---@field types { offset: integer, isdst: boolean, abbr: string }[]
---@field rule? table POSIX rule for instants after the last transition
local Zone = {}
Zone.__index = Zone

--- Parse the contents of a TZif file.
---@param data string
---@param name? string
---@return OrgplusZone | nil, string | nil
function M.parse(data, name)
  local header = read_header(data, 1)
  if not header then
    return nil, 'not a TZif file'
  end
  local pos = 45
  local time_size = 4
  if header.version >= 2 then
    -- Skip the 32-bit block; the 64-bit block follows with its own header
    pos = pos
      + header.timecnt * 5
      + header.typecnt * 6
      + header.charcnt
      + header.leapcnt * 8
      + header.isstdcnt
      + header.isutcnt
    header = read_header(data, pos)
    if not header then
      return nil, 'truncated TZif file'
    end
    pos = pos + 44
    time_size = 8
  end

  local needed = header.timecnt * (time_size + 1) + header.typecnt * 6 + header.charcnt
  if #data < pos + needed - 1 or header.typecnt == 0 then
    return nil, 'truncated TZif file'
  end

  local zone = setmetatable({ name = name or '', transitions = {}, indices = {}, types = {} }, Zone)
  for i = 0, header.timecnt - 1 do
    zone.transitions[i + 1] = time_size == 8 and be_int64(data, pos + i * 8) or be_int32(data, pos + i * 4)
  end
  pos = pos + header.timecnt * time_size
  for i = 0, header.timecnt - 1 do
    zone.indices[i + 1] = data:byte(pos + i) + 1
  end
  pos = pos + header.timecnt
  local abbr_start = pos + header.typecnt * 6
  for i = 0, header.typecnt - 1 do
    local p = pos + i * 6
    local abbr_index = data:byte(p + 5)
    local abbr = data:match('^([^%z]*)', abbr_start + abbr_index)
    zone.types[i + 1] = { offset = be_int32(data, p), isdst = data:byte(p + 4) ~= 0, abbr = abbr }
  end
  for _, index in ipairs(zone.indices) do
    if not zone.types[index] then
      return nil, 'corrupt TZif file'
    end
  end
  pos = abbr_start + header.charcnt + header.leapcnt * (time_size + 4) + header.isstdcnt + header.isutcnt

  if time_size == 8 then
    local footer = data:match('^\n([^\n]*)\n', pos)
    zone.rule = M.parse_posix(footer)
  end
  return zone
end

local cache = {}
local links, system

--- Load a zone by IANA name (e.g. `Europe/Lisbon`, `US/Central`, `UTC`).
---@param name string
---@return OrgplusZone | nil, string | nil
function M.load(name)
  if type(name) ~= 'string' or name == '' then
    return nil, 'empty time zone name'
  end
  if cache[name] then
    return cache[name]
  end
  -- Names are relative paths below the zoneinfo directory, nothing else
  if name:find('%.%.') or name:sub(1, 1) == '/' or not name:match('^[%w_+%-/]+$') then
    return nil, 'invalid time zone name: ' .. name
  end
  local f = io.open(M.zoneinfo_dir .. '/' .. name, 'rb')
  if not f then
    return nil, 'unknown time zone: ' .. name
  end
  local data = f:read('*a')
  f:close()
  local zone, err = M.parse(data, name)
  if not zone then
    return nil, ('%s: %s'):format(name, err)
  end
  cache[name] = zone
  return zone
end

--- Forget loaded zones (used by tests that switch `zoneinfo_dir`).
function M.clear_cache()
  cache = {}
  links = nil
  system = {}
end

--- Offset from UTC in effect at a UTC instant.
---@param t number UTC seconds since the epoch
---@return integer offset seconds east of UTC
---@return string abbr
---@return boolean isdst
function Zone:offset_at(t)
  local tr = self.transitions
  local n = #tr
  if n == 0 or t < tr[1] then
    if n == 0 and self.rule then
      return posix_lookup(self.rule, t)
    end
    local ty = self.types[1]
    return ty.offset, ty.abbr, ty.isdst
  end
  if t >= tr[n] and self.rule then
    return posix_lookup(self.rule, t)
  end
  local lo, hi = 1, n
  while lo < hi do
    local mid = math.floor((lo + hi + 1) / 2)
    if tr[mid] <= t then
      lo = mid
    else
      hi = mid - 1
    end
  end
  local ty = self.types[self.indices[lo]]
  return ty.offset, ty.abbr, ty.isdst
end

--- UTC instant of a wall-clock time in this zone.
--- A time that occurs twice (clocks set back) resolves to the first occurrence.
--- A time that does not exist (clocks set forward) is moved forward by the gap.
---@param wall { year: integer, month: integer, day: integer, hour?: integer, min?: integer }
---@return number utc
function Zone:to_utc(wall)
  local w = M.wall_seconds(wall)
  -- The same few times are asked for again and again (every agenda line of
  -- an entry, every step of a repeater), so the answers are kept.
  local known = self.utc_cache
  if not known or self.utc_cache_size > 20000 then
    known, self.utc_cache_size = {}, 0
    self.utc_cache = known
  end
  local cached = known[w]
  if cached then
    return cached
  end
  local result = self:_to_utc(w)
  known[w] = result
  self.utc_cache_size = self.utc_cache_size + 1
  return result
end

---@private
function Zone:_to_utc(w)
  local before = self:offset_at(w - 86400)
  local after = self:offset_at(w + 86400)
  local best
  for _, offset in ipairs({ before, after }) do
    local t = w - offset
    if self:offset_at(t) == offset and (not best or t < best) then
      best = t
    end
  end
  return best or (w - before)
end

--- Wall-clock time in this zone at a UTC instant.
---@param t number
---@return { year: integer, month: integer, day: integer, hour: integer, min: integer, sec: integer, wday: integer, offset: integer, abbr: string, isdst: boolean }
function Zone:to_wall(t)
  local known = self.wall_cache
  if not known or self.wall_cache_size > 20000 then
    known, self.wall_cache_size = {}, 0
    self.wall_cache = known
  end
  local wall = known[t]
  if not wall then
    local offset, abbr, isdst = self:offset_at(t)
    wall = M.wall_from_seconds(t + offset)
    wall.offset, wall.abbr, wall.isdst = offset, abbr, isdst
    known[t] = wall
    self.wall_cache_size = self.wall_cache_size + 1
  end
  -- A copy: callers change the fields
  return {
    year = wall.year, month = wall.month, day = wall.day, hour = wall.hour, min = wall.min, sec = wall.sec,
    wday = wall.wday, offset = wall.offset, abbr = wall.abbr, isdst = wall.isdst,
  }
end

--- End of a time range written as `HH:MM-HH:MM`: the first instant, at or
--- after START, at which a clock in this zone (the zone of the end) shows
--- CLOCK. So 09:00-10:00 ends the same day and 21:50-10:15 the next morning;
--- with another zone for the end (a flight), whenever that clock next reads it.
---@param start number UTC instant of the start
---@param clock { hour: integer, min: integer }
---@return number
function Zone:first_time_from(start, clock)
  local base = self:to_wall(start)
  local candidate
  for offset = 0, 3 do
    candidate = self:to_utc({ year = base.year, month = base.month, day = base.day + offset, hour = clock.hour, min = clock.min })
    if candidate >= start then
      return candidate
    end
  end
  return candidate
end

--- Name of the machine's zone: `$TZ`, else the target of /etc/localtime.
---@param env? { TZ?: string, localtime?: string } overrides for tests
---@return string
function M.local_name(env)
  env = env or {}
  local tz = env.TZ
  if tz == nil then
    tz = os.getenv('TZ')
  end
  if tz and tz ~= '' then
    tz = tz:gsub('^:', '')
    if M.load(tz) then
      return tz
    end
  end
  local link = env.localtime
  if link == nil then
    local uv = vim and (vim.uv or vim.loop)
    link = uv and uv.fs_realpath('/etc/localtime') or nil
  end
  local name = link and link:match('zoneinfo/(.+)$')
  if name and M.load(name) then
    return name
  end
  return 'UTC'
end

---------------------------------------------------------------------------
-- The machine's zone
---------------------------------------------------------------------------

-- Answers from the C library, for a process zone this module cannot read
-- from the zone database (a POSIX TZ string, or no database at all).
local OsZone = {}
OsZone.__index = OsZone

function OsZone:offset_at(t)
  local utc = os.date('!*t', t)
  local wall = os.date('*t', t)
  return M.wall_seconds(wall) - M.wall_seconds(utc), os.date('%Z', t), wall.isdst
end

function OsZone:to_utc(wall)
  return os.time({ year = wall.year, month = wall.month, day = wall.day, hour = wall.hour or 0, min = wall.min or 0, sec = wall.sec or 0 })
end

OsZone.first_time_from = Zone.first_time_from

function OsZone:to_wall(t)
  local offset, abbr, isdst = self:offset_at(t)
  local wall = M.wall_from_seconds(t + offset)
  wall.offset, wall.abbr, wall.isdst = offset, abbr, isdst
  return wall
end

--- Whether ZONE gives the same wall-clock times as the C library does for
--- this process, now and across a year.
local function agrees_with_process(zone)
  local now = os.time()
  for _, t in ipairs({ now, now + 91 * 86400, now + 182 * 86400, now + 273 * 86400 }) do
    local ours, theirs = zone:to_wall(t), os.date('*t', t)
    if ours.hour ~= theirs.hour or ours.min ~= theirs.min or ours.day ~= theirs.day then
      return false
    end
  end
  return true
end

system = {}

--- The zone this process runs in. Looked up again when `$TZ` changes.
---@return string name, OrgplusZone zone
function M.system()
  local env = os.getenv('TZ') or ''
  if system.env ~= env then
    local name = M.local_name()
    local zone = M.load(name)
    if not zone or not agrees_with_process(zone) then
      name, zone = 'localtime', setmetatable({ name = 'localtime' }, OsZone)
    end
    system = { env = env, name = name, zone = zone }
  end
  return system.name, system.zone
end

--- The zone called NAME; the machine's zone for nil.
---@param name? string
---@return OrgplusZone | nil, string | nil
function M.zone(name)
  local system_name, system_zone = M.system()
  if name == nil or name == system_name then
    return system_zone
  end
  return M.load(name)
end

--- Canonical name of a zone: `US/Central` -> `America/Chicago`.
--- Names that are not aliases (or when the link table is unavailable) are
--- returned unchanged.
---@param name string
---@return string
function M.canonical(name)
  if not links then
    links = {}
    local f = io.open(M.zoneinfo_dir .. '/tzdata.zi', 'r')
    if f then
      for line in f:lines() do
        local target, alias = line:match('^L (%S+) (%S+)')
        if target then
          links[alias] = target
        end
      end
      f:close()
    end
  end
  return links[name] or name
end

--- `+HH:MM` / `-HH:MM` for an offset in seconds.
function M.format_offset(offset)
  local sign = offset < 0 and '-' or '+'
  offset = math.abs(offset)
  return ('%s%02d:%02d'):format(sign, math.floor(offset / 3600), math.floor(offset % 3600 / 60))
end

return M
