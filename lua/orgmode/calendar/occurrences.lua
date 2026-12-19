-- Expand only calendar series, only for the visible agenda range. Use
-- civil days in DTSTART's zone, then let OrgDate convert for the viewer.
local Repeat = require('orgmode.calendar.recurrence')
local tz = require('orgmode.objects.tz')
local M = {}
local weekdays = { SU = 0, MO = 1, TU = 2, WE = 3, TH = 4, FR = 5, SA = 6 }

local function day(date)
  return tz.days_from_civil(date.year, date.month, date.day)
end

local function includes(list, number, negative)
  for value in list:gmatch('[^,]+') do
    if tonumber(value) == number or (negative and tonumber(value) == negative) then
      return true
    end
  end
  return false
end

-- Unknown selectors must not turn a constrained event into a daily repeat.
local known = {
  FREQ = true,
  INTERVAL = true,
  COUNT = true,
  UNTIL = true,
  WKST = true,
  BYDAY = true,
  BYMONTH = true,
  BYMONTHDAY = true,
}
local function matcher(start, fields)
  local base, step = day(start), tonumber(fields.INTERVAL or '1')
  if not step or step < 1 or step % 1 ~= 0 then
    return
  end
  for key in pairs(fields) do
    if not known[key] then
      return
    end
  end
  local weekday = tz.weekday_from_days(base)
  local offset = (weekday - (weekdays[fields.WKST] or 1)) % 7
  return function(n)
    if n == base then
      return true
    end
    local y, m, d = tz.civil_from_days(n)
    local wd = tz.weekday_from_days(n)
    local freq = fields.FREQ
    if freq == 'DAILY' then
      if (n - base) % step ~= 0 then
        return false
      end
    elseif freq == 'WEEKLY' then
      if math.floor((n - base + offset) / 7) % step ~= 0 or (not fields.BYDAY and wd ~= weekday) then
        return false
      end
    elseif freq == 'MONTHLY' or freq == 'YEARLY' then
      if freq == 'MONTHLY' then
        if ((y - start.year) * 12 + m - start.month) % step ~= 0 then
          return false
        end
      elseif (y - start.year) % step ~= 0 or (not fields.BYMONTH and m ~= start.month) then
        return false
      end
      if not fields.BYDAY and not fields.BYMONTHDAY and d ~= start.day then
        return false
      end
    else
      return false
    end
    if fields.BYMONTH and not includes(fields.BYMONTH, m) then
      return false
    end
    local next_month = tz.days_from_civil(m == 12 and y + 1 or y, m % 12 + 1, 1)
    if fields.BYMONTHDAY and not includes(fields.BYMONTHDAY, d, n - next_month) then
      return false
    end
    if fields.BYDAY then
      for word in fields.BYDAY:gmatch('[^,]+') do
        local ordinal, name = word:match('^([%+%-]?%d*)(%u%u)$')
        local k = tonumber(ordinal)
        if weekdays[name] == wd and (not k or k == math.ceil(d / 7) or k == -math.ceil((next_month - n) / 7)) then
          return true
        end
      end
      return false
    end
    return true
  end
end

local function rule_of(date, props)
  if props.ical_rrule then
    return Repeat.fields(props.ical_rrule)
  end
  local count, unit = (date:get_repeater() or ''):match('%+(%d+)([dwmy])')
  return { FREQ = ({ d = 'DAILY', w = 'WEEKLY', m = 'MONTHLY', y = 'YEARLY' })[unit], INTERVAL = count }
end

local function local_key(date)
  return Repeat.key({
    year = date.year,
    month = date.month,
    day = date.day,
    hour = date.hour,
    min = date.min,
    date_only = date.date_only,
  })
end

local function expand(date, start, props, from, to)
  local fields = rule_of(start, props)
  local matches = matcher(start, fields)
  local limit = tonumber(fields.COUNT)
  local until_date = fields.UNTIL and Repeat.parse(fields.UNTIL)
  local excluded = Repeat.values(
    table.concat({ props.ical_exdate or '', props.ical_overrides or '', props.ical_cancelled or '' }, ',')
  )
  local out, seen = {}, {}
  local delta = day(date) - day(start)
  local first, last = day(from) - 3 - delta, day(to) + 1 - delta
  local function add(occurrence)
    local key = Repeat.key(occurrence)
    if seen[key] or excluded[key] or excluded[local_key(occurrence)] then
      return
    end
    seen[key] = true
    local item = occurrence
    if date ~= start then
      local y, m, d = tz.civil_from_days(day(occurrence) + delta)
      item = date:set({ year = y, month = m, day = d, adjustments = {} })
    end
    item.agenda_part = date.agenda_part
    table.insert(out, item)
  end
  local base = day(start)
  local count = 0
  -- COUNT applies before exclusions. Without a count we can jump straight
  -- to the first visible week, even for very old series.
  local begin = limit and base or math.max(base, first)
  if limit and fields.FREQ == 'DAILY' and not (fields.BYDAY or fields.BYMONTHDAY or fields.BYMONTH) and matches then
    begin = math.max(base, first)
    count = math.ceil((begin - base) / tonumber(fields.INTERVAL or 1))
  end
  for n = begin, last do
    if limit and count >= limit then
      break
    end
    if n == base or (matches and matches(n)) then
      count = count + 1
      if n >= first then
        local y, m, d = tz.civil_from_days(n)
        local item = start:set({ year = y, month = m, day = d, adjustments = {} })
        if until_date then
          if until_date.utc and item.timestamp > tz.wall_seconds(until_date) then
            break
          end
          if
            not until_date.utc
            and (n > day(until_date) or (until_date.hour and tz.wall_seconds(item) > tz.wall_seconds(until_date)))
          then
            break
          end
        end
        add(item)
      end
    end
  end
  for key in pairs(Repeat.values(props.ical_rdate)) do
    local value = Repeat.parse(key)
    if value.utc then
      value = (tz.zone(start.zone) or tz.zone()):to_wall(tz.wall_seconds(value))
    end
    if day(value) >= first and day(value) <= last then
      add(start:set({
        year = value.year,
        month = value.month,
        day = value.day,
        hour = value.hour,
        min = value.min,
        adjustments = {},
      }))
    end
  end
  return out
end

function M.for_agenda(headline, dates, from, to)
  if #dates == 0 then
    return dates
  end
  local props = headline:get_own_properties()
  if props.ical_status == 'CANCELLED' then
    return {}
  end
  if
    not (props.ical_rrule or props.ical_exdate or props.ical_rdate or props.ical_overrides or props.ical_cancelled)
  then
    return dates
  end
  local out, first = {}, nil
  local scheduled = headline:get_scheduled_date()
  for _, date in ipairs(dates) do
    if
      date.active
      and not date.is_date_range_end
      and (not first or date.agenda_part or date:is_scheduled() or date:is_deadline())
    then
      first = first or date
      local start = date:is_deadline() and scheduled or date
      vim.list_extend(out, expand(date, start, props, from, to))
    else
      table.insert(out, date)
    end
  end
  return out
end

return M
