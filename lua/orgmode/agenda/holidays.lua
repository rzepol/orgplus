-- Holidays for the agenda, computed in Lua (no diary file, no Emacs).
--
-- The rules and names follow the Emacs defaults so the agenda shows what
-- `org-agenda-include-diary` showed there: general (US), Christian, Hebrew,
-- Islamic, Bahá'í, Chinese New Year, equinoxes and solstices, and the clock
-- changes of the machine's zone. The astronomical groups live in
-- orgmode.agenda.holidays_astro and are loaded only when asked for.
local tz = require('orgmode.objects.tz')

local M = {}

M.config = {
  -- Which groups to show, in the order they are listed within a day.
  categories = { 'general', 'christian', 'hebrew', 'islamic', 'bahai', 'chinese', 'solar', 'dst' },
  -- Extra fixed holidays: { { month = 3, day = 14, title = 'Pi Day' }, ... }
  -- An entry with `year` applies to that year only.
  extra = {},
  -- Zone whose clock changes are listed (nil: the machine's zone).
  zone = nil,
  -- Category shown on agenda lines.
  agenda_category = 'Diary',
}

local floor = math.floor

-- Emacs "absolute" day number (1 = 0001-01-01) of the Unix epoch day.
local ABS_EPOCH = 719163

local function to_abs(y, m, d)
  return tz.days_from_civil(y, m, d) + ABS_EPOCH
end

local function from_abs(abs)
  return tz.civil_from_days(abs - ABS_EPOCH)
end

local function days_in_month(y, m)
  return tz.days_from_civil(m == 12 and y + 1 or y, m == 12 and 1 or m + 1, 1) - tz.days_from_civil(y, m, 1)
end

---------------------------------------------------------------------------
-- Rule helpers
---------------------------------------------------------------------------

--- Day of month of the Nth WEEKDAY (0 = Sunday) of MONTH; N < 0 counts from the end.
function M.nth_weekday(year, month, weekday, n)
  if n > 0 then
    local first = tz.weekday_from_days(tz.days_from_civil(year, month, 1))
    return 1 + (weekday - first) % 7 + 7 * (n - 1)
  end
  local last_day = days_in_month(year, month)
  local last = tz.weekday_from_days(tz.days_from_civil(year, month, last_day))
  return last_day - (last - weekday) % 7 + 7 * (n + 1)
end

--- Gregorian Easter Sunday: month, day.
function M.easter(year)
  local a = year % 19
  local b, c = floor(year / 100), year % 100
  local d, e = floor(b / 4), b % 4
  local f = floor((b + 8) / 25)
  local g = floor((b - f + 1) / 3)
  local h = (19 * a + b - d - g + 15) % 30
  local i, k = floor(c / 4), c % 4
  local l = (32 + 2 * e + 2 * i - h - k) % 7
  local m = floor((a + 11 * h + 22 * l) / 451)
  local n = h + l - 7 * m + 114
  return floor(n / 31), n % 31 + 1
end

---------------------------------------------------------------------------
-- Hebrew calendar (months numbered from Nisan = 1; the year starts at Tishri = 7)
---------------------------------------------------------------------------

local function hebrew_leap(year)
  return (1 + 7 * year) % 19 < 7
end

local function hebrew_elapsed_days(year)
  local y = year - 1
  local months = 235 * floor(y / 19) + 12 * (y % 19) + floor((1 + 7 * (y % 19)) / 19)
  local parts_elapsed = 204 + 793 * (months % 1080)
  local hours_elapsed = 5 + 12 * months + 793 * floor(months / 1080) + floor(parts_elapsed / 1080)
  local parts = 1080 * (hours_elapsed % 24) + parts_elapsed % 1080
  local day = 1 + 29 * months + floor(hours_elapsed / 24)
  local alt = day
  if parts >= 19440
    or (day % 7 == 2 and parts >= 9924 and not hebrew_leap(year))
    or (day % 7 == 1 and parts >= 16789 and hebrew_leap(year - 1)) then
    alt = day + 1
  end
  local r = alt % 7
  if r == 0 or r == 3 or r == 5 then
    alt = alt + 1
  end
  return alt
end

local function hebrew_days_in_year(year)
  return hebrew_elapsed_days(year + 1) - hebrew_elapsed_days(year)
end

local function hebrew_last_day_of_month(month, year)
  if month == 2 or month == 4 or month == 6 or month == 10 or month == 13
    or (month == 12 and not hebrew_leap(year))
    or (month == 8 and hebrew_days_in_year(year) % 10 ~= 5)
    or (month == 9 and hebrew_days_in_year(year) % 10 == 3) then
    return 29
  end
  return 30
end

--- Absolute day number of a Hebrew date.
function M.hebrew_to_abs(year, month, day)
  local days = day
  if month < 7 then
    for m = 7, hebrew_leap(year) and 13 or 12 do
      days = days + hebrew_last_day_of_month(m, year)
    end
    for m = 1, month - 1 do
      days = days + hebrew_last_day_of_month(m, year)
    end
  else
    for m = 7, month - 1 do
      days = days + hebrew_last_day_of_month(m, year)
    end
  end
  return days + hebrew_elapsed_days(year) - 1373429
end

---------------------------------------------------------------------------
-- Islamic calendar (arithmetic / tabular)
---------------------------------------------------------------------------

local ISLAMIC_EPOCH = 227015 -- 16 July 622 (Julian)
local ISLAMIC_LEAPS_BEFORE = { 3, 6, 8, 11, 14, 17, 19, 22, 25, 27 }

--- Absolute day number of an Islamic date.
function M.islamic_to_abs(year, month, day)
  local y = year % 30
  local leaps = 10
  for i, limit in ipairs(ISLAMIC_LEAPS_BEFORE) do
    if y < limit then
      leaps = i - 1
      break
    end
  end
  local day_number = 30 * floor(month / 2) + 29 * floor((month - 1) / 2) + day
  return day_number + (year - 1) * 354 + 11 * floor(year / 30) + leaps + ISLAMIC_EPOCH - 1
end

---------------------------------------------------------------------------
-- Categories. Each returns a list of { month, day, title, [time, abbr] } for a
-- Gregorian year.
---------------------------------------------------------------------------

local generators = {}

function generators.general(year)
  local function float(month, weekday, n, title)
    return { month = month, day = M.nth_weekday(year, month, weekday, n), title = title }
  end
  return {
    { month = 1, day = 1, title = "New Year's Day" },
    float(1, 1, 3, 'Martin Luther King Day'),
    { month = 2, day = 2, title = 'Groundhog Day' },
    { month = 2, day = 14, title = "Valentine's Day" },
    float(2, 1, 3, "President's Day"),
    { month = 3, day = 17, title = "St. Patrick's Day" },
    { month = 4, day = 1, title = "April Fools' Day" },
    float(5, 0, 2, "Mother's Day"),
    float(5, 1, -1, 'Memorial Day'),
    { month = 6, day = 14, title = 'Flag Day' },
    float(6, 0, 3, "Father's Day"),
    { month = 7, day = 4, title = 'Independence Day' },
    float(9, 1, 1, 'Labor Day'),
    float(10, 1, 2, 'Columbus Day'),
    { month = 10, day = 31, title = 'Halloween' },
    { month = 11, day = 11, title = "Veteran's Day" },
    float(11, 4, 4, 'Thanksgiving'),
  }
end

--- Entries for absolute days that fall in YEAR.
local function in_year(year, list)
  local out = {}
  for _, item in ipairs(list) do
    local y, m, d = from_abs(item[1])
    if y == year then
      table.insert(out, { month = m, day = d, title = item[2] })
    end
  end
  return out
end

function generators.christian(year)
  local em, ed = M.easter(year)
  local easter = to_abs(year, em, ed)
  local out = in_year(year, {
    { easter - 46, 'Ash Wednesday' },
    { easter - 2, 'Good Friday' },
    { easter, 'Easter Sunday' },
  })
  table.insert(out, { month = 12, day = 25, title = 'Christmas' })
  return out
end

function generators.hebrew(year)
  local list = {}
  for y = year - 1, year + 1 do
    local passover = M.hebrew_to_abs(y + 3760, 1, 15)
    table.insert(list, { passover, 'Passover' })
    table.insert(list, { passover + 50, 'Shavuot' })
    local rosh = M.hebrew_to_abs(y + 3761, 7, 1)
    table.insert(list, { rosh, ('Rosh HaShanah %d'):format(y + 3761) })
    table.insert(list, { rosh + 9, 'Yom Kippur' })
    table.insert(list, { rosh + 14, 'Sukkot' })
    table.insert(list, { rosh + 21, 'Shemini Atzeret' })
    table.insert(list, { rosh + 22, 'Simchat Torah' })
    table.insert(list, { M.hebrew_to_abs(y + 3761, 9, 25), 'Hanukkah' })
  end
  return in_year(year, list)
end

function generators.islamic(year)
  local list = {}
  local approx = floor((year - 622) * 33 / 32)
  for y = approx - 2, approx + 3 do
    if y >= 1 then
      table.insert(list, { M.islamic_to_abs(y, 1, 1), ('Islamic New Year %d'):format(y) })
      table.insert(list, { M.islamic_to_abs(y, 9, 1), 'Ramadan Begins' })
    end
  end
  return in_year(year, list)
end

--- Clock changes of ZONE_NAME during YEAR: the wall-clock time just before
--- the change, and the abbreviation in force until then.
function generators.dst(year, zone_name)
  local zone = tz.load(zone_name or M.config.zone or tz.local_name())
  if not zone then
    return {}
  end
  local out = {}
  local first = tz.days_from_civil(year, 1, 1) * 86400
  local last = tz.days_from_civil(year + 1, 1, 1) * 86400
  local t = first
  local _, _, dst = zone:offset_at(t)
  while t < last do
    local next_t = t + 86400
    local _, _, next_dst = zone:offset_at(next_t)
    if next_dst ~= dst then
      -- Narrow to the first second with the new state.
      local lo, hi = t, next_t
      while hi - lo > 1 do
        local mid = floor((lo + hi) / 2)
        local _, _, mid_dst = zone:offset_at(mid)
        if mid_dst == dst then
          lo = mid
        else
          hi = mid
        end
      end
      local offset, abbr = zone:offset_at(lo)
      local wall = tz.wall_from_seconds(hi + offset)
      if wall.year == year then
        table.insert(out, {
          month = wall.month,
          day = wall.day,
          title = next_dst and 'Daylight Saving Time Begins' or 'Daylight Saving Time Ends',
          time = { hour = wall.hour, min = wall.min },
          abbr = abbr,
        })
      end
      dst = next_dst
    end
    t = next_t
  end
  return out
end

function generators.bahai(year)
  if year < 1844 then
    return {}
  end
  return require('orgmode.agenda.holidays_astro').bahai(year)
end

function generators.chinese(year)
  return require('orgmode.agenda.holidays_astro').chinese(year)
end

--- Equinoxes and solstices, at the minute they occur on ZONE_NAME's clock.
function generators.solar(year, zone_name)
  local zone = tz.load(zone_name or M.config.zone or tz.local_name())
  if not zone then
    return {}
  end
  local out = {}
  local astro = require('orgmode.agenda.holidays_astro')
  -- The neighbouring years cover a zone where the local date falls in another year.
  for y = year - 1, year + 1 do
    for _, event in ipairs(astro.equinoxes_solstices(y)) do
      local wall = zone:to_wall(floor(event.utc / 60 + 0.5) * 60)
      if wall.year == year then
        table.insert(out, {
          month = wall.month, day = wall.day, title = event.title,
          time = { hour = wall.hour, min = wall.min }, abbr = wall.abbr,
        })
      end
    end
  end
  return out
end

M.generators = generators

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------

local cache = {}

function M.clear_cache()
  cache = {}
end

--- All holidays of YEAR, in date order (ties keep category order).
---@param year integer
---@param opts? { categories?: string[], extra?: table[], zone?: string }
---@return { year: integer, month: integer, day: integer, title: string, category: string, time?: { hour: integer, min: integer }, abbr?: string }[]
function M.for_year(year, opts)
  opts = opts or {}
  local categories = opts.categories or M.config.categories
  local extra = opts.extra or M.config.extra
  local zone = opts.zone or M.config.zone or tz.local_name()
  local key = table.concat({ year, zone or '', table.concat(categories, ','), tostring(extra) }, '|')
  if cache[key] then
    return cache[key]
  end
  local out, seq = {}, 0
  local function add(item, category)
    seq = seq + 1
    table.insert(out, {
      year = year, month = item.month, day = item.day, title = item.title,
      category = category, time = item.time, abbr = item.abbr, seq = seq,
    })
  end
  for _, category in ipairs(categories) do
    local gen = generators[category]
    if not gen then
      error(('orgmode.agenda.holidays: unknown category %q'):format(category))
    end
    for _, item in ipairs(gen(year, zone)) do
      add(item, category)
    end
  end
  for _, item in ipairs(extra or {}) do
    if not item.year or item.year == year then
      add(item, 'extra')
    end
  end
  table.sort(out, function(a, b)
    if a.month ~= b.month then
      return a.month < b.month
    end
    if a.day ~= b.day then
      return a.day < b.day
    end
    return a.seq < b.seq
  end)
  for _, item in ipairs(out) do
    item.seq = nil
  end
  cache[key] = out
  return out
end

--- Holidays on one day.
function M.on(year, month, day, opts)
  local out = {}
  for _, item in ipairs(M.for_year(year, opts)) do
    if item.month == month and item.day == day then
      table.insert(out, item)
    end
  end
  return out
end

--- Text shown on an agenda line for a holiday.
function M.format(item)
  if item.time then
    local abbr = item.abbr and (' (%s)'):format(item.abbr) or ''
    return ('%2d:%02d...... %s%s'):format(item.time.hour, item.time.min, item.title, abbr)
  end
  return item.title
end

--- The lines of an agenda day (org_agenda_include_holidays).
---@param day { year: integer, month: integer, day: integer }
---@return { category: string, text: string }[]
function M.agenda_lines(day)
  local out = {}
  for _, item in ipairs(M.on(day.year, day.month, day.day)) do
    table.insert(out, { category = M.config.agenda_category, text = M.format(item) })
  end
  return out
end

return M
