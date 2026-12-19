---@type OrgDateSpan
local spans = { d = 'day', m = 'month', y = 'year', h = 'hour', w = 'week', M = 'min' }
-- Approximate length in seconds of the spans that can be skipped over in `apply_repeater_until`
local fixed_span_seconds = { day = 86400, week = 604800 }
local config = require('orgmode.config')
local utils = require('orgmode.utils')
local tz = require('orgmode.objects.tz')
local ts_utils = require('orgmode.utils.treesitter')
local Range = require('orgmode.files.elements.range')
local pattern = '([<%[])(%d%d%d%d%-%d?%d%-%d%d[^>%]]*)([>%]])'
local date_format = '%Y-%m-%d'
local time_format = '%H:%M'

---@alias OrgDateSpan 'hour' | 'day' | 'week' | 'month' | 'year' | string

---@class OrgDateSetOpts
---@field day? number
---@field month? number
---@field year? number
---@field hour? number
---@field min? number
---@field date_only? boolean
---@field type? string
---@field range? OrgRange
---@field active? boolean
---@field adjustments? string[]
---
---@class OrgDateOpts:OrgDateSetOpts
---@field timestamp_end? number
---@field is_date_range_start? boolean
---@field is_date_range_end? boolean
---@field related_date? OrgDate

---@class OrgDate
---@field day number
---@field month number
---@field year number
---@field hour number
---@field min number
---@field date_only boolean
---@field wday number
---@field isdst boolean
---@field type string
---@field dayname string
---@field range? OrgRange
---@field active boolean
---@field adjustments string[]
---@field timestamp number
---@field timestamp_end? number
---@field is_date_range_start boolean
---@field is_date_range_end boolean
---@field related_date? OrgDate
local OrgDate = {
  pattern = pattern,
  ---@type fun(this: OrgDate, other: OrgDate): boolean
  __eq = function(this, other)
    return this:is_same(other)
  end,
  ---@type fun(this: OrgDate, other: OrgDate): boolean
  __lt = function(this, other)
    return this:is_before(other)
  end,
  ---@type fun(this: OrgDate, other: OrgDate): boolean
  __le = function(this, other)
    return this:is_same_or_before(other)
  end,
  ---@type fun(this: OrgDate, other: OrgDate): boolean
  __gt = function(this, other)
    return this:is_after(other)
  end,
  ---@type fun(this: OrgDate, other: OrgDate): boolean
  __ge = function(this, other)
    return this:is_same_or_after(other)
  end,
}
OrgDate.__index = OrgDate

local is_windows = vim.fn.has('win32') == 1

---@param timestamp number
---@param format? string
---@return osdate
local function os_date(timestamp, format)
  if format and is_windows then
    local locale = os.setlocale(nil, 'time')
    local utf8_locale
    if locale then
      if vim.endswith(locale, 'UTF-8') then
        utf8_locale = locale
      else
        utf8_locale = locale:gsub('%.[^.]+$', '') .. '.UTF-8'
      end
    end
    local changed_locale = utf8_locale and os.setlocale(utf8_locale, 'time')
    if changed_locale then
      local date = os.date(format, timestamp)
      os.setlocale(locale, 'time')
      return date --[[@as osdate]]
    end
  end

  return os.date(format or '*t', timestamp) --[[@as osdate]]
end

-- Every date is in a zone: the one given when it is built, else the
-- machine's. `timestamp` is the absolute instant; year..min, wday and isdst
-- are what a clock in that zone shows at that instant.

---@param zone? string
---@return string name, OrgplusZone zone
local function resolve_zone(zone)
  local found = zone and tz.zone(zone)
  if found then
    return zone, found
  end
  return tz.system()
end

---Instant of a wall-clock time in a zone. Fields may be out of range.
---@param wall { year: number, month: number, day: number, hour?: number, min?: number }
---@param zone? string
---@return number
local function to_instant(wall, zone)
  local _, z = resolve_zone(zone)
  return z:to_utc({ year = wall.year, month = wall.month, day = wall.day, hour = wall.hour or 0, min = wall.min or 0 })
end

---What a clock in the zone shows at an instant, with the fields of `os.date('*t')`.
---@param timestamp number
---@param zone? string
---@return osdate
local function to_wall(timestamp, zone)
  local _, z = resolve_zone(zone)
  local wall = z:to_wall(timestamp)
  wall.wday = wall.wday + 1
  return wall
end

local numeric_formats = {
  Y = function(w) return ('%04d'):format(w.year) end,
  y = function(w) return ('%02d'):format(w.year % 100) end,
  m = function(w) return ('%02d'):format(w.month) end,
  d = function(w) return ('%02d'):format(w.day) end,
  e = function(w) return ('%2d'):format(w.day) end,
  H = function(w) return ('%02d'):format(w.hour or 0) end,
  I = function(w) return ('%02d'):format(((w.hour or 0) + 11) % 12 + 1) end,
  M = function(w) return ('%02d'):format(w.min or 0) end,
  S = function() return '00' end,
  p = function(w) return (w.hour or 0) < 12 and 'AM' or 'PM' end,
}
local compound_formats = { R = '%H:%M', T = '%H:%M:%S', F = '%Y-%m-%d', D = '%m/%d/%y' }

---Format wall-clock fields with strftime. The text depends on the fields
---only (and the locale), not on the zone they are in: numbers are written
---here, and only names (weekday, month) are asked of the C library, for noon
---of that day so that no clock change of the machine's zone can move it.
---@param wall { year: number, month: number, day: number, hour?: number, min?: number }
---@param format string
---@return string
local function format_wall(wall, format)
  format = format:gsub('%%([RTFD])', compound_formats)
  local rest = false
  format = format:gsub('%%(.)', function(spec)
    if spec == '%' then
      rest = true
      return nil
    end
    local numeric = numeric_formats[spec]
    if numeric then
      return numeric(wall)
    end
    rest = true
    return nil
  end)
  if not rest then
    return format
  end
  local noon = os.time({ year = wall.year, month = wall.month, day = wall.day, hour = 12 })
  return tostring(os_date(noon, format))
end

-- Weekday abbreviations depend on the time locale. Avoid a round trip
-- through the machine's calendar for every timestamp in an agenda.
local weekday_names, weekday_locale = {}, nil
local function weekday_name(date)
  local locale = os.setlocale(nil, 'time')
  if locale ~= weekday_locale then
    weekday_names, weekday_locale = {}, locale
  end
  local day = date.wday
  weekday_names[day] = weekday_names[day] or format_wall(date, '%a')
  return weekday_names[day]
end

---End of a time range written as `HH:MM-HH:MM` (see Zone:first_time_from).
---@param start number instant of the start
---@param clock { hour: number, min: number }
---@param zone_end? string
---@return number
local function end_instant(start, clock, zone_end)
  local _, zone = resolve_zone(zone_end)
  return zone:first_time_from(start, clock)
end

---@param span? OrgDateSpan
---@return boolean
local function is_day_span(span)
  return span == 'day' or span == 'd'
end

---Compare the calendar days of two dates. Same result as comparing the
---timestamps of `start_of('day')`, without creating new dates.
---@param a OrgDate
---@param b OrgDate
---@return number -1, 0 or 1
local function compare_days(a, b)
  if a.year ~= b.year then
    return a.year < b.year and -1 or 1
  end
  if a.month ~= b.month then
    return a.month < b.month and -1 or 1
  end
  if a.day ~= b.day then
    return a.day < b.day and -1 or 1
  end
  return 0
end

---@type table<string, { [1]: number, [2]: boolean }>
local day_start_cache = {}

---Timestamp and DST flag of the start of the date's day.
---Same values as `start_of('day')`, without creating a new date.
---@param date OrgDate
---@return number, boolean
local function day_start(date)
  local key = ('%s %d'):format(date.zone, (date.year * 100 + date.month) * 100 + date.day)
  local cached = day_start_cache[key]
  if not cached then
    local timestamp = to_instant({ year = date.year, month = date.month, day = date.day }, date.zone)
    cached = { timestamp, to_wall(timestamp, date.zone).isdst }
    day_start_cache[key] = cached
  end
  return cached[1], cached[2]
end

---@param date string
---@param time string
---@param adjustments string[]
---@param data OrgDateOpts
---@return OrgDate
local function parse_datetime(date, time, time_end, adjustments, data)
  local date_parts = vim.split(date, '-')
  local time_parts = vim.split(time, ':')

  ---@type OrgDateOpts
  local opts = {
    year = tonumber(date_parts[1]) or 0,
    month = tonumber(date_parts[2]) or 0,
    day = tonumber(date_parts[3]) or 0,
    hour = tonumber(time_parts[1]) or 0,
    min = tonumber(time_parts[2]) or 0,
  }
  opts.adjustments = adjustments
  if time_end then
    local time_end_parts = vim.split(time_end, ':')
    local zone = data and data.zone
    opts.timestamp_end = end_instant(
      to_instant(opts, zone),
      { hour = tonumber(time_end_parts[1]) or 0, min = tonumber(time_end_parts[2]) or 0 },
      data and data.zone_end or zone
    )
  end
  opts = vim.tbl_extend('force', opts, data or {})
  return OrgDate:new(opts)
end

---@param date string
---@param adjustments string[]
---@param data OrgDateOpts
---@return OrgDate
local function parse_date(date, adjustments, data)
  local date_parts = vim.split(date, '-')
  ---@type OrgDateOpts
  local opts = {
    year = tonumber(date_parts[1]) or 0,
    month = tonumber(date_parts[2]) or 0,
    day = tonumber(date_parts[3]) or 0,
  }
  opts.adjustments = adjustments
  opts = vim.tbl_extend('force', opts, data or {})
  return OrgDate:new(opts)
end

---@param opts OrgDateOpts
---@return OrgDate
function OrgDate:new(opts)
  local data = {}
  data.date_only = opts.date_only or (not opts.hour and not opts.min)
  data.zone = (resolve_zone(opts.zone))
  data.timestamp = to_instant(opts, data.zone)
  local date_info = to_wall(data.timestamp, data.zone)
  data.day = date_info.day
  data.month = date_info.month
  data.year = date_info.year
  data.hour = date_info.hour
  data.min = date_info.min
  data.isdst = date_info.isdst
  data.wday = date_info.wday

  data.active = opts.active or false
  data.type = opts.type or 'NONE'
  data.range = opts.range
  data.dayname = weekday_name(data)
  data.adjustments = opts.adjustments or {}
  data.timestamp_end = opts.timestamp_end
  if data.timestamp_end then
    data.zone_end = (resolve_zone(opts.zone_end or data.zone))
  end
  -- Built for an entry that names its zone (a TIMEZONE property)
  data.zoned = opts.zoned or false
  data.is_date_range_start = opts.is_date_range_start or false
  data.is_date_range_end = opts.is_date_range_end or false
  data.related_date = opts.related_date or nil

  return setmetatable(data, self)
end

---@param opts OrgDateSetOpts
---@return OrgDate
function OrgDate:set(opts)
  local data = {
    day = self.day,
    month = self.month,
    year = self.year,
    hour = self.hour,
    min = self.min,
    date_only = self.date_only,
    zone = self.zone,
    zone_end = self.zone_end,
    zoned = self.zoned,
    type = self.type,
    range = self.range,
    active = self.active,
    adjustments = self.adjustments,
    is_date_range_start = self.is_date_range_start,
    is_date_range_end = self.is_date_range_end,
    related_date = self.related_date,
  }

  if type(opts.date_only) == 'boolean' then
    data.date_only = opts.date_only
  end

  for key, value in pairs(opts) do
    data[key] = value
  end

  if self.timestamp_end then
    local timestamp = to_instant(data, data.zone)
    local start = to_wall(timestamp, data.zone)
    if start.hour == self.hour and start.min == self.min then
      -- Moved to another day: the end is still the clock time that was written
      local finish = to_wall(self.timestamp_end, self.zone_end)
      data.timestamp_end = end_instant(timestamp, finish, self.zone_end)
    else
      -- The time itself changed: the range keeps its length
      data.timestamp_end = timestamp + (self.timestamp_end - self.timestamp)
    end
  end

  return OrgDate:new(data)
end

---@param value string date in string format, example: 2025-03-07 Fri
---@return OrgDate | nil
function OrgDate:set_from_string(value)
  return OrgDate.from_string(value, {
    zone = self.zone,
    zone_end = self.zone_end,
    zoned = self.zoned,
    type = self.type,
    range = self.range,
    active = self.active,
    is_date_range_start = self.is_date_range_start,
    is_date_range_end = self.is_date_range_end,
    related_date = self.related_date,
  })
end

---@param opts? OrgDateOpts
function OrgDate:clone(opts)
  return self:set(opts or {})
end

---Return todays date without the time
---@param opts? OrgDateOpts
---@return OrgDate
function OrgDate.today(opts)
  opts = opts or {}
  opts.date_only = true
  return OrgDate.from_timestamp(os.time(), opts)
end

---Return current date and time
---@param opts? OrgDateOpts
---@return OrgDate
function OrgDate.now(opts)
  return OrgDate.from_timestamp(os.time(), opts)
end

---Return tomorrows date without the time
---@param opts? OrgDateOpts
---@return OrgDate
function OrgDate.tomorrow(opts)
  local today = OrgDate.today(opts)
  return today:adjust('+1d')
end

---@param timestamp number
---@param opts? OrgDateOpts
---@return OrgDate
function OrgDate.from_timestamp(timestamp, opts)
  local date = to_wall(timestamp, opts and opts.zone)
  local data = {
    day = date.day,
    month = date.month,
    year = date.year,
  }
  if not opts or not opts.date_only then
    data.hour = date.hour
    data.min = date.min
  end
  if opts then
    data = vim.tbl_extend('force', opts, data)
  end
  return OrgDate:new(data)
end

---@param node TSNode | nil
---@param source? integer | string
---@param opts? OrgDateOpts
---@return OrgDate[]
function OrgDate.from_node(node, source, opts)
  if not node then
    return {}
  end
  opts = opts or {}
  opts.range = opts.range or Range.from_node(node)
  source = source or 0
  if not opts.type then
    opts.type = ts_utils.is_date_in_drawer(node, 'logbook', source) and 'LOGBOOK' or 'NONE'
  end
  return OrgDate.from_org_date(vim.treesitter.get_node_text(node, source), opts)
end

---Accept org format date, for example <2025-22-01 Wed> or range <2025-22-01 Wed>--<2025-24-01 Fri>
---@param datestr string
---@param opts? OrgDateOpts
---@return OrgDate[]
function OrgDate.from_org_date(datestr, opts)
  opts = opts or {}
  local from_open, from, from_close, delimiter, to_open, to, to_close = datestr:match(pattern .. '(%-%-)' .. pattern)
  if not delimiter then
    if not OrgDate.is_valid_date_string(datestr:sub(2, -2)) then
      return {}
    end
    local is_active = datestr:sub(1, 1) == '<' and datestr:sub(-1) == '>'
    local dateval = datestr:gsub('^[%[<]', ''):gsub('[%]>]', '')
    opts = opts or {}
    opts.active = is_active
    return { OrgDate.from_string(dateval, opts) }
  end

  local line = opts.range.start_line
  local start_date = OrgDate.from_string(
    from,
    vim.tbl_extend('force', opts or {}, {
      active = from_open == '<' and from_close == '>',
      is_date_range_start = true,
      range = Range:new({
        start_line = line,
        end_line = line,
        start_col = opts.range.start_col,
        end_col = opts.range.start_col + (from_open .. from .. from_close):len() - 1,
      }),
    })
  )

  local end_date = OrgDate.from_string(
    to,
    vim.tbl_extend('force', opts or {}, {
      active = to_open == '<' and to_close == '>',
      zone = opts.zone_end or opts.zone,
      is_date_range_end = true,
      range = Range:new({
        start_line = line,
        end_line = line,
        start_col = start_date and start_date.range.end_col + 3,
        end_col = opts.range.end_col,
      }),
      related_date = start_date,
    })
  )
  if end_date then
    start_date.related_date = end_date
  end

  return { start_date, end_date }
end

---@param datestr string
---@return boolean
function OrgDate.is_valid_date_string(datestr)
  return datestr:match('^%d%d%d%d%-%d%d%-%d%d%s+') or datestr:match('^%d%d%d%d%-%d%d%-%d%d$')
end

---@param value any
---@return boolean
function OrgDate.is_date_instance(value)
  return getmetatable(value) == OrgDate
end

---@param datestr string
---@param opts? OrgDateOpts
---@return OrgDate | nil
function OrgDate.from_string(datestr, opts)
  if not OrgDate.is_valid_date_string(datestr) then
    return nil
  end
  local parts = vim.split(datestr, '%s+')
  local date = table.remove(parts, 1)
  local time = nil
  local time_end = nil
  local adjustments = {}
  for _, part in ipairs(parts) do
    if part:match('%d?%d:%d%d%-%d?%d:%d%d') then
      local times = vim.split(part, '-')
      time = times[1]
      time_end = times[2]
    elseif part:match('%d?%d:%d%d') then
      time = part
    elseif part:match('[%.%+%-]+%d+[hdwmy]?') then
      table.insert(adjustments, part)
    end
  end

  opts = opts or {}
  if opts.zone or opts.zone_end then
    -- The zone of an entry applies to the times planned in it. A date
    -- without a time is a calendar day, and inactive timestamps and log
    -- notes are written by the editor in the machine's time.
    local applies = time and opts.active and opts.type ~= 'LOGBOOK' and opts.zoned ~= false
    opts = vim.tbl_extend('force', {}, opts)
    if applies then
      opts.zoned = true
    else
      opts.zone, opts.zone_end, opts.zoned = nil, nil, nil
    end
  end

  if time then
    return parse_datetime(date, time, time_end, adjustments, opts)
  end

  return parse_date(date, adjustments, opts)
end

--- @return { type: 'date' | 'dayname' | 'time' | 'time_range' | 'adjustment', value: string, from: number, to: number }[]
function OrgDate:parse_parts()
  local result = {}
  local counter = 1
  local patterns = {
    { type = 'date', rgx = '^%d%d%d%d%-%d%d%-%d%d$' },
    { type = 'dayname', rgx = '^%a%a%a$' },
    { type = 'time', rgx = '^%d?%d:%d%d$' },
    { type = 'time_range', rgx = '^%d?%d:%d%d%-%d?%d:%d%d$' },
    { type = 'adjustment', rgx = '^[%.%+%-]+%d+[hdwmy]?$' },
  }
  for space, item in string.gmatch(self:to_string(), '(%s*)(%S+)') do
    local from = counter + space:len()
    for _, dt_pattern in ipairs(patterns) do
      if item:match(dt_pattern.rgx) then
        table.insert(result, {
          type = dt_pattern.type,
          value = item,
          from = from,
          to = from + item:len() - 1,
        })
        counter = counter + item:len() + space:len()
      end
    end
  end
  return result
end

---@return string
function OrgDate:to_string()
  local format = date_format
  if self.dayname then
    format = format .. ' %a'
  end

  local date = format_wall(self, format)

  if self:has_time() then
    date = date .. ' ' .. self:format_time()
  end

  if #self.adjustments > 0 then
    date = date .. ' ' .. table.concat(self.adjustments, ' ')
  end

  return date
end

---@return string
function OrgDate:to_date_string()
  local old_date_only = self.date_only
  self.date_only = true
  local result = self:to_string()
  self.date_only = old_date_only
  return result
end

---@param active boolean | nil
---@return string
function OrgDate:to_wrapped_string(active)
  if type(active) ~= 'boolean' then
    active = self.active
  end
  local date = self:to_string()
  local open = active and '<' or '['
  local close = active and '>' or ']'
  return string.format('%s%s%s', open, date, close)
end

---@param format string
---@return string
function OrgDate:format(format)
  return format_wall(self, format)
end

---@return string
function OrgDate:format_time()
  if not self:has_time() then
    return ''
  end
  local t = self:format(time_format)
  if self.timestamp_end then
    t = t .. '-' .. format_wall(to_wall(self.timestamp_end, self.zone_end), time_format)
  end
  return t
end

---@return boolean
function OrgDate:has_time()
  return not self.date_only
end

---@param value string
---@return OrgDate
function OrgDate:adjust(value)
  local adjustment = self:_parse_adjustment(value)
  local modifier = { [adjustment.span] = adjustment.amount }
  if adjustment.is_negative then
    return self:subtract(modifier)
  end
  return self:add(modifier)
end

---@param value string
---@return OrgDate
function OrgDate:adjust_end_time(value)
  if not self.timestamp_end then
    return self
  end
  local time_end = OrgDate.from_timestamp(self.timestamp_end)
  time_end = time_end:adjust(value)
  self.timestamp_end = time_end.timestamp
  return self
end

---@param value string
---@return table
function OrgDate:_parse_adjustment(value)
  local operation, amount, span = value:match('^([%+%-])(%d+)([hdwmyM]?)')
  if not operation or not amount then
    return { span = 'day', amount = 0 }
  end
  if not span or span == '' then
    span = 'd'
  end
  return {
    span = spans[span],
    amount = tonumber(amount),
    is_negative = operation == '-',
  }
end

---@return OrgDate
function OrgDate:without_adjustments()
  return self:clone({ adjustments = {} })
end

local start_of_opts = {
  day = { hour = 0, min = 0 },
  month = { day = 1, hour = 0, min = 0 },
  year = { month = 1, day = 1, hour = 0, min = 0 },
  hour = { min = 0 },
}

local end_of_opts = {
  day = { hour = 23, min = 59 },
  year = { month = 12, day = 31, hour = 23, min = 59 },
  hour = { min = 59 },
}

---@param span OrgDateSpan
---@return OrgDate
function OrgDate:start_of(span)
  if #span == 1 then
    span = spans[span]
  end
  local opts = start_of_opts
  if opts[span] then
    return self:set(opts[span])
  end

  if span == 'week' then
    local this = self
    while this.wday ~= config:get_week_start_day_number() do
      this = this:adjust('-1d')
    end
    return this:set(opts.day)
  end

  return self
end

---@param span OrgDateSpan
---@return OrgDate
function OrgDate:end_of(span)
  if #span == 1 then
    span = spans[span]
  end
  local opts = end_of_opts

  if opts[span] then
    return self:set(opts[span])
  end

  if span == 'week' then
    local this = self
    while this.wday ~= config:get_week_end_day_number() do
      this = this:adjust('+1d')
    end
    return this:set(opts.day)
  end

  if span == 'month' then
    return self:set({ day = OrgDate._days_of_month(self) }):end_of('day')
  end

  return self
end

---@return OrgDate
function OrgDate:last_day_of_month()
  return self:set({ day = OrgDate._days_of_month(self) })
end

---@return number
function OrgDate:get_isoweekday()
  return utils.convert_to_isoweekday(self.wday)
end

---@return number
function OrgDate:get_weekday()
  return tonumber(self.wday) or 0
end

---@param isoweekday number
---@param future? boolean
---@return OrgDate
function OrgDate:set_isoweekday(isoweekday, future)
  local current_isoweekday = self:get_isoweekday()
  if isoweekday <= current_isoweekday then
    return self:subtract({ day = current_isoweekday - isoweekday })
  end
  if future then
    return self:add({ day = isoweekday - current_isoweekday })
  end
  return self:subtract({ week = 1 }):add({ day = isoweekday - current_isoweekday })
end

---@param opts OrgDateSetOpts
---@return OrgDate
function OrgDate:add(opts)
  opts = opts or {}
  ---@type table
  ---@diagnostic disable-next-line: assign-type-mismatch
  local date = { year = self.year, month = self.month, day = self.day, hour = self.hour, min = self.min }
  for opt, val in pairs(opts) do
    if opt == 'week' then
      opt = 'day'
      val = val * 7
    end
    date[opt] = date[opt] + val
  end
  if opts['month'] then
    date['day'] = math.min(date['day'], OrgDate._days_of_month(date))
  end
  return self:set(date)
end

---@param date osdate
---@return number
function OrgDate._days_of_month(date)
  local days_of = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
  local month = date.month

  if month == 2 then
    return OrgDate._days_of_february(date.year)
  end

  if month >= 1 and month <= 12 then
    return days_of[month]
  end

  -- In case the month goes below or above the threshold (via adding or subtracting)
  -- We need to adjust it to be within the range of 1-12
  -- by either adding or subtracting
  if month < 1 then
    month = 12 - month
  end

  if month > 12 then
    month = month - 12
  end

  return days_of[month]
end

---@return number
function OrgDate._days_of_february(year)
  return OrgDate._is_leap_year(year) and 29 or 28
end

---@return boolean
function OrgDate._is_leap_year(year)
  return year % 400 == 0 or (year % 100 ~= 0 and year % 4 == 0)
end

---@param opts OrgDateSetOpts
---@return OrgDate
function OrgDate:subtract(opts)
  opts = opts or {}
  for opt, val in pairs(opts) do
    opts[opt] = -val
  end
  return self:add(opts)
end

---@return number
function OrgDate:get_comparable_timestamp()
  if self.date_only then
    return (day_start(self))
  end
  return self.timestamp
end

---@param date OrgDate
---@param span? OrgDateSpan
---@return boolean
function OrgDate:is_same(date, span)
  if is_day_span(span) then
    return compare_days(self, date) == 0
  end
  if span then
    return self:start_of(span).timestamp == date:start_of(span).timestamp
  end
  return self:get_comparable_timestamp() == date:get_comparable_timestamp()
end

---@param from OrgDate
---@param to OrgDate
---@param span OrgDateSpan
---@return boolean
function OrgDate:is_between(from, to, span)
  if is_day_span(span) then
    if compare_days(self, from) < 0 then
      return false
    end
    -- `end_of` keeps a date only date as date only, so it still compares as the start of its day
    if to.date_only and not self.date_only then
      return self.timestamp <= (day_start(to))
    end
    return compare_days(self, to) <= 0
  end
  local f = from
  local t = to
  if span then
    f = from:start_of(span)
    t = to:end_of(span)
  end
  local self_ts = self:get_comparable_timestamp()
  local from_ts = f:get_comparable_timestamp()
  local to_ts = t:get_comparable_timestamp()
  return self_ts >= from_ts and self_ts <= to_ts
end

---@param date OrgDate
---@param span? OrgDateSpan
---@return boolean
function OrgDate:is_before(date, span)
  return not self:is_same_or_after(date, span)
end

---@param date OrgDate
---@param span? OrgDateSpan
---@return boolean
function OrgDate:is_same_or_before(date, span)
  if is_day_span(span) then
    return compare_days(self, date) <= 0
  end
  local d = date
  local s = self
  if span then
    d = date:start_of(span)
    s = self:start_of(span)
  end
  return s:get_comparable_timestamp() <= d:get_comparable_timestamp()
end

---@param date OrgDate
---@param span? OrgDateSpan
---@return boolean
function OrgDate:is_after(date, span)
  return not self:is_same_or_before(date, span)
end

---@param date OrgDate
---@param span OrgDateSpan?
---@return boolean
function OrgDate:is_same_or_after(date, span)
  if is_day_span(span) then
    return compare_days(self, date) >= 0
  end
  local d = date
  local s = self
  if span then
    d = date:start_of(span)
    s = self:start_of(span)
  end
  return s:get_comparable_timestamp() >= d:get_comparable_timestamp()
end

---@return boolean
function OrgDate:is_today()
  if self.is_today_date == nil then
    local date = OrgDate.now()
    self.is_today_date = self:is_same_day(date)
  end
  return self.is_today_date
end

---@return boolean
function OrgDate:is_same_day(date)
  return date and date.year == self.year and date.month == self.month and date.day == self.day
end

---@return boolean
function OrgDate:is_obsolete_range_end()
  return self.is_date_range_end and self.related_date:is_same(self, 'day')
end

---@return boolean
function OrgDate:has_date_range_end()
  return self.related_date ~= nil and self.is_date_range_start
end

---@return boolean
function OrgDate:has_time_range()
  return self.timestamp_end ~= nil
end

---@return OrgDate | nil
function OrgDate:get_date_range_end()
  return self:has_date_range_end() and self.related_date or nil
end

---@return number
function OrgDate:get_type_sort_value()
  local types = {
    DEADLINE = 1,
    SCHEDULED = 2,
    NONE = 3,
  }
  return types[self.type]
end

---@return number number of days for a date range
function OrgDate:get_date_range_days()
  -- an inactive range counts too: it is only asked for when it is listed
  if self.type ~= 'NONE' or not self.related_date then
    return 0
  end
  return math.abs(self.related_date:diff(self)) + 1
end

---@param date OrgDate
---@return boolean
function OrgDate:is_in_date_range(date)
  if self.is_date_range_start then
    local ranges_same_day = self.related_date:is_obsolete_range_end()
    if ranges_same_day then
      return false
    end
    return date:is_between(self, self.related_date:subtract({ day = 1 }), 'day')
  end
  return false
end

---Range of dates, excluding date
---@param date OrgDate
---@return OrgDate[]
function OrgDate:get_range_until(date)
  local this = self
  local dates = {}
  while this.timestamp < date.timestamp do
    table.insert(dates, this)
    this = this:add({ day = 1 })
  end
  return dates
end

local diff_durations = {
  day = 86400,
  minute = 60,
}

---@param from OrgDate
---@param span? 'day' | 'minute'
---@return number
function OrgDate:diff(from, span)
  span = span or 'day'
  local to_timestamp, to_isdst, from_timestamp, from_isdst
  if span == 'day' then
    to_timestamp, to_isdst = day_start(self)
    from_timestamp, from_isdst = day_start(from)
  else
    local to_date = self:start_of(span)
    local from_date = from:start_of(span)
    to_timestamp, to_isdst = to_date.timestamp, to_date.isdst
    from_timestamp, from_isdst = from_date.timestamp, from_date.isdst
  end
  local diff = to_timestamp - from_timestamp
  if to_isdst ~= from_isdst then
    diff = diff + (to_isdst and 3600 or -3600)
  end
  return math.floor(diff / diff_durations[span])
end

---@param span OrgDateSpan
---@return boolean
function OrgDate:is_past(span)
  return self:is_before(OrgDate.now(), span)
end

---@param span OrgDateSpan
---@return boolean
function OrgDate:is_today_or_past(span)
  return self:is_same_or_before(OrgDate.now(), span)
end

---@param span OrgDateSpan
---@return boolean
function OrgDate:is_future(span)
  return self:is_after(OrgDate.now(), span)
end

---@param span OrgDateSpan
---@return boolean
function OrgDate:is_today_or_future(span)
  return self:is_same_or_after(OrgDate.now(), span)
end

---@param from OrgDate
---@return string
function OrgDate:humanize(from)
  from = from or OrgDate.now()
  local diff = self:diff(from)
  if diff == 0 then
    return 'Today'
  end
  if diff < 0 then
    return math.abs(diff) .. ' d. ago'
  end
  return 'In ' .. diff .. ' d.'
end

---@return boolean
function OrgDate:is_deadline()
  return self.active and self.type == 'DEADLINE'
end

---@return boolean
function OrgDate:is_none()
  return self.active and self.type == 'NONE'
end

---@return boolean
function OrgDate:is_logbook()
  return self.type == 'LOGBOOK'
end

---@return boolean
function OrgDate:is_scheduled()
  return self.active and self.type == 'SCHEDULED'
end

---@return boolean
function OrgDate:is_closed()
  return self.type == 'CLOSED'
end

---@return boolean
function OrgDate:is_planning_date()
  return self:is_deadline() or self:is_scheduled() or self:is_closed()
end

---@return boolean
function OrgDate:is_weekend()
  local isoweekday = self:get_isoweekday()
  return isoweekday >= 6
end

---@return table | nil
function OrgDate:get_negative_adjustment()
  if #self.adjustments == 0 then
    return nil
  end
  for _, adj in ipairs(self.adjustments) do
    -- `--2d` is the same delay or warning for the first occurrence only
    if adj:match('^%-%-?%d+') then
      return self:_parse_adjustment((adj:gsub('^%-%-', '-')))
    end
  end
  return nil
end

---@return OrgDate
function OrgDate:with_negative_adjustment()
  local adj = self:get_negative_adjustment()
  if not adj then
    return self
  end

  if self:is_deadline() then
    return self:subtract({ [adj.span] = adj.amount })
  end

  if self:is_scheduled() then
    return self:add({ [adj.span] = adj.amount })
  end

  return self
end

---Get repeater value (ex. +1w, .+1w, ++1w)
---@return string | nil
function OrgDate:get_repeater()
  if #self.adjustments == 0 then
    return nil
  end

  for _, adj in ipairs(self.adjustments) do
    if adj:match('^[%+%.]?%+%d+') then
      return adj
    end
  end
  return nil
end

---@return OrgDate
function OrgDate:set_todays_date()
  local time = to_wall(os.time(), self.zone)
  return self:set({
    year = tonumber(time.year) or 0,
    month = tonumber(time.month) or 0,
    day = tonumber(time.day) or 0,
  })
end

function OrgDate:set_current_time()
  local time = to_wall(os.time(), self.zone)
  return self:set({
    hour = tonumber(time.hour) or 0,
    min = tonumber(time.min) or 0,
  })
end

---@return OrgDate
function OrgDate:apply_repeater()
  local repeater = self:get_repeater()
  local date = self
  -- "Today" is today where the entry is
  local current_time = OrgDate.now({ zone = self.zone })
  if not repeater then
    return self
  end

  -- Repeater relative to completion time
  if repeater:match('^%.%+%d+') then
    -- Strip the '.' from the repeater
    local offset = repeater:sub(2)
    return date:set_todays_date():adjust(offset)
  end

  -- Repeater relative to deadline/scheduled date
  if repeater:match('^%+%+%d') then
    -- Strip the '+' from the repeater
    local offset = repeater:sub(2)
    -- As in Emacs: an hourly repeater moves past now, any other one past
    -- today (a daily 23:59 entry completed in the morning moves to tomorrow).
    local hourly = offset:match('h$') ~= nil
    local today = current_time:format('%Y-%m-%d')
    repeat
      date = date:adjust(offset)
    until (hourly and date.timestamp > current_time.timestamp) or (not hourly and date:format('%Y-%m-%d') > today)
    return date
  end

  -- Simple repeat; apply repeater once to deadline/scheduled date
  return date:adjust(repeater)
end

---Stepping one repeat at a time is slow for old dates with short repeaters,
---so skip ahead to just before the target. Only spans with a fixed length can
---be skipped, months and years are clamped to the end of the month. Hours and
---minutes are left as they are, stepping them over DST is not deterministic.
---One step is kept as a margin for DST shifts, the caller steps the rest.
---@private
---@param repeater string normalized repeater, ex. +1w
---@param target OrgDate
---@param max_skip? number
---@return OrgDate, number date after skipping and number of skipped repeats
function OrgDate:_skip_repeats(repeater, target, max_skip)
  local adjustment = self:_parse_adjustment(repeater)
  local span_seconds = fixed_span_seconds[adjustment.span]
  if not span_seconds or adjustment.amount <= 0 then
    return self, 0
  end
  local skip = math.floor((target.timestamp - self.timestamp) / (span_seconds * adjustment.amount)) - 1
  if max_skip then
    skip = math.min(skip, max_skip)
  end
  if skip <= 0 then
    return self, 0
  end
  return self:add({ [adjustment.span] = adjustment.amount * skip }), skip
end

---@param date OrgDate
---@param repeat_count number | nil
---@return boolean
function OrgDate:repeats_on(date, repeat_count)
  local repeater = self:get_repeater()
  if not repeater then
    return false
  end
  if repeat_count == 0 then
    return false
  end
  repeater = repeater:gsub('^%.', ''):gsub('^%+%+', '+')
  -- Count calendar days, not 24-hour periods: a week can cross a DST
  -- change. Month/year clamping and sub-day adjustments still need stepping.
  local adjustment = self:_parse_adjustment(repeater)
  local seconds = fixed_span_seconds[adjustment.span]
  if seconds and adjustment.amount > 0 and self.zone == date.zone then
    local interval = adjustment.amount * seconds / 86400
    local days = tz.days_from_civil(date.year, date.month, date.day) - tz.days_from_civil(self.year, self.month, self.day)
    return days >= 0 and days % interval == 0 and (not repeat_count or days <= repeat_count * interval)
  end
  local date_start = date:start_of('day')
  local repeat_date, counter = self:start_of('day'):_skip_repeats(repeater, date_start, repeat_count)
  while repeat_date.timestamp < date_start.timestamp do
    if repeat_count and counter >= repeat_count then
      break
    end
    counter = counter + 1
    repeat_date = repeat_date:adjust(repeater)
  end
  return repeat_date:is_same(date, 'day')
end

---@param date OrgDate
function OrgDate:apply_repeater_until(date)
  local repeater = self:get_repeater()
  if not repeater then
    return self
  end

  repeater = repeater:gsub('^%.', ''):gsub('^%+%+', '+')
  local repeat_date = self:_skip_repeats(repeater, date)

  while repeat_date.timestamp < date.timestamp do
    repeat_date = repeat_date:adjust(repeater)
  end

  return repeat_date
end

---The same moment as a clock in another zone shows it (the machine's zone
---when none is given). A date without a time is a calendar day and stays
---as it is. `source` on the result is the date it was made from.
---@param zone? string
---@return OrgDate
function OrgDate:in_zone(zone)
  if self.date_only then
    return self
  end
  local name = resolve_zone(zone)
  if name == self.zone and (not self.timestamp_end or self.zone_end == name) then
    return self
  end
  local view = OrgDate.from_timestamp(self.timestamp, {
    zone = name,
    zone_end = name,
    zoned = self.zoned,
    type = self.type,
    active = self.active,
    range = self.range,
    adjustments = self.adjustments,
    timestamp_end = self.timestamp_end,
    is_date_range_start = self.is_date_range_start,
    is_date_range_end = self.is_date_range_end,
    related_date = self.related_date,
  })
  view.source = self.source or self
  return view
end

---The end of the time range as a date of its own, in the zone of the end.
---@return OrgDate | nil
function OrgDate:get_end()
  if not self.timestamp_end then
    return nil
  end
  local finish = OrgDate.from_timestamp(self.timestamp_end, {
    zone = self.zone_end,
    zoned = self.zoned,
    type = 'NONE',
    active = self.active,
    range = self.range,
  })
  finish.source = self.source or self
  return finish
end

---Days between the day the time range starts and the day it ends, both as
---this date's zones show them.
---@return number
function OrgDate:get_end_day_offset()
  local finish = self:get_end()
  if not finish then
    return 0
  end
  return tz.days_from_civil(finish.year, finish.month, finish.day) - tz.days_from_civil(self.year, self.month, self.day)
end

---A range written as `<start>--<end>` with a time on both sides, as one
---date with a time range. Its repeater, if any, is dropped: an explicit
---range is one event.
---@return OrgDate
function OrgDate:as_time_range()
  local finish = self.related_date
  if not self.is_date_range_start or not finish or self.date_only or finish.date_only then
    return self
  end
  return OrgDate:new({
    year = self.year,
    month = self.month,
    day = self.day,
    hour = self.hour,
    min = self.min,
    zone = self.zone,
    zone_end = finish.zone,
    zoned = self.zoned,
    type = self.type,
    active = self.active,
    range = self.range,
    adjustments = vim.tbl_filter(function(adjustment)
      return not adjustment:match('^[%.%+]+%d')
    end, self.adjustments),
    timestamp_end = finish.timestamp,
  })
end

local function occurrence_in_view(occurrence, day, part)
  local view = occurrence:in_zone(day.zone)
  if part ~= 'end' then
    if view:is_same_day(day) then
      return view
    end
  else
    local finish = view:get_end()
    if finish and finish:is_same_day(day) and not finish:is_same_day(view) then
      finish.is_arrival = true
      finish.departure = view
      return finish
    end
  end
end

---What someone in the zone of DAY sees of this date on DAY: the date itself
---or one of its repeats, converted to that zone. Each repeat is worked out
---where the entry is, so its time (and even its day) for the viewer follows
---the clock changes of both places.
---With `part == 'end'`: the end of the time range, when it falls on DAY and
---on a later day than the start does. The result has `is_arrival` set.
---@param day OrgDate
---@param repeat_count? number
---@param part? 'end'
---@return OrgDate | nil
function OrgDate:occurrence_on(day, repeat_count, part)
  if not self:get_repeater() then
    return occurrence_in_view(self, day, part)
  end
  -- The day written in the file can be the viewer's day before or after;
  -- an end can come up to two days after its start.
  for delta = (part == 'end' and -3 or -1), 1 do
    local written = OrgDate:new({ year = day.year, month = day.month, day = day.day + delta, zone = self.zone })
    local occurrence
    if compare_days(self, written) == 0 then
      occurrence = self
    elseif self:repeats_on(written, repeat_count) then
      occurrence = self:apply_repeater_until(written)
    end
    if occurrence then
      local view = occurrence_in_view(occurrence, day, part)
      if view then
        return view
      end
    end
  end
  return nil
end

---@return OrgDate
function OrgDate:get_adjusted_date()
  if not self:is_deadline() and not self:is_scheduled() then
    return self
  end

  local adj = self:get_negative_adjustment()

  if self:is_deadline() then
    local warning_amount = config.org_deadline_warning_days
    local span = 'day'
    if adj then
      warning_amount = adj.amount
      span = adj.span
    end
    return self:subtract({ [span] = warning_amount })
  end

  if not adj then
    return self
  end
  return self:add({ [adj.span] = adj.amount })
end

---@return string
function OrgDate:get_week_number()
  return self:format('%V')
end

return OrgDate
