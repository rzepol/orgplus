-- Builds the Google Calendar event body for an entry.
--
-- Times are sent as the wall clock written in the file together with the
-- zone of the date (OrgDate.zone: the entry's TIMEZONE, or the machine's),
-- so the result does not depend on where the machine is.
local tz = require('orgmode.objects.tz')
local Repeat = require('orgmode.calendar.recurrence')

local M = {}

---@class OrgGcalEntry
---@field title string
---@field date? OrgDate the date the event is on: a single date, a time range, or the start of `<a>--<b>`
---@field location? string
---@field transparency? string
---@field description? string
---@field attendees? string e-mail addresses separated by blanks or commas (property ATTENDEES)
---@field attendees_hash? string
---@field rrule? string
---@field exdate? string
---@field rdate? string
---@field series_id? string
---@field original? string
---@field reminders? string minutes before the start, separated by blanks, or `none` (property REMINDERS)
---@field color? string one of Google's event colours, 1 to 11 (property COLOR_ID)

local function iso_date(w)
  return ('%04d-%02d-%02d'):format(w.year, w.month, w.day)
end

local function iso_datetime(w)
  return ('%04d-%02d-%02dT%02d:%02d:00%s'):format(w.year, w.month, w.day, w.hour, w.min, tz.format_offset(w.offset))
end

local function next_day(w)
  local y, m, d = tz.civil_from_days(tz.days_from_civil(w.year, w.month, w.day) + 1)
  return { year = y, month = m, day = d }
end

--- A date's time and zone as Google wants them.
---@param date OrgDate
---@return table | nil, string | nil
local function date_time(date)
  local zone = tz.load(date.zone)
  if not zone then
    return nil, 'the machine\'s time zone has no name Google Calendar knows; give the entry a TIMEZONE'
  end
  return { dateTime = iso_datetime(zone:to_wall(date.timestamp)), timeZone = tz.canonical(date.zone) }
end

--- Google's recurrence rule for the repeater of an org date.
--- `+` and `++` differ only in what completing a TODO does, so both repeat
--- from the written date. Returns nil, nil for a date that does not repeat.
---@param date OrgDate
---@return string[] | nil, string | nil
function M.recurrence(date)
  for _, adjustment in ipairs(date.adjustments or {}) do
    local kind, count, unit = adjustment:match('^([%.%+]?%+)(%d+)(%a)$')
    if kind then
      count = tonumber(count)
      if kind == '.+' then
        return nil, 'a `.+` repeater counts from the day the entry is completed; Google Calendar has no such rule'
      end
      local freq = ({ d = 'DAILY', w = 'WEEKLY', m = 'MONTHLY', y = 'YEARLY' })[unit]
      if not freq or count < 1 then
        return nil, ('Google Calendar cannot repeat every %d%s'):format(count, unit)
      end
      -- Org moves a day the month lacks into the next month; Google skips
      -- that month. The two would show different days.
      if (unit == 'm' and date.day > 28) or (unit == 'y' and date.month == 2 and date.day == 29) then
        return nil, 'this date does not exist in every month or year, where org and Google Calendar repeat differently'
      end
      return { 'RRULE:FREQ=' .. freq .. (count > 1 and (';INTERVAL=' .. count) or '') }
    end
  end
  return nil, nil
end

--- Event body as a Lua table (ready for JSON encoding).
---@param entry OrgGcalEntry
---@return table | nil, string | nil
function M.build(entry)
  if not entry.title or vim.trim(entry.title) == '' then
    return nil, 'entry has no title'
  end
  local date = entry.date
  if not date then
    return nil, 'entry has no scheduled date'
  end

  local body = { summary = entry.title }
  if entry.location and entry.location ~= '' then
    body.location = entry.location
  end
  if entry.description and entry.description ~= '' then
    body.description = entry.description
  end
  local ok, metadata_err = require('orgmode.gcal.metadata').write(entry, body)
  if not ok then
    return nil, metadata_err
  end

  local recurrence, recurrence_err
  if entry.rrule and entry.rrule ~= '' then
    if not Repeat.fields(entry.rrule).FREQ or entry.rrule:find('[%c:]') then
      return nil, 'Invalid ICAL_RRULE'
    end
    recurrence = { 'RRULE:' .. entry.rrule }
  else
    recurrence, recurrence_err = M.recurrence(date)
  end
  if recurrence_err then
    return nil, recurrence_err
  end
  if entry.exdate or entry.rdate then
    if not recurrence and not entry.rdate then
      return nil, 'ICAL_EXDATE needs a recurrence rule'
    end
    recurrence = recurrence or {}
    for _, name in ipairs({ 'EXDATE', 'RDATE' }) do
      local values = entry[name:lower()]
      for value in (values or ''):gmatch('[^,%s]+') do
        local parsed = Repeat.parse(value)
        if not parsed or (parsed.hour == nil) ~= date.date_only then
          return nil, 'Invalid ICAL_' .. name .. ' for this start date'
        end
      end
      vim.list_extend(recurrence, Repeat.lines(name, values, date.zone))
    end
  end
  body.recurrence = recurrence

  local range_end = date.is_date_range_start and date.related_date or nil

  if date.date_only then
    -- All-day event; Google's end date is exclusive
    local last = range_end or date
    if tz.days_from_civil(last.year, last.month, last.day) < tz.days_from_civil(date.year, date.month, date.day) then
      return nil, 'end is before start'
    end
    body.start = { date = iso_date(date) }
    body['end'] = { date = iso_date(next_day(last)) }
    return body
  end

  if range_end then
    if range_end.date_only then
      return nil, 'a timed start needs a timed end'
    end
    if range_end.timestamp < date.timestamp then
      return nil, 'end is before start'
    end
  end
  local planned = date:as_time_range()
  local err
  body.start, err = date_time(planned)
  if not body.start then
    return nil, err
  end
  -- An entry with a single time becomes a zero-length event
  body['end'], err = date_time(planned:get_end() or planned)
  if not body['end'] then
    return nil, err
  end
  return body
end

return M
