-- Shared iCalendar / Google recurrence values. A DATE stays a civil day,
-- a floating time stays floating, and a named time is keyed by UTC instant.
local tz = require('orgmode.objects.tz')
local M = {}

function M.parse(value, zone)
  local y, m, d, rest = value:match('^(%d%d%d%d)(%d%d)(%d%d)(.*)$')
  if not y then
    return
  end
  local date = { year = tonumber(y), month = tonumber(m), day = tonumber(d) }
  local year, month, day = tz.civil_from_days(tz.days_from_civil(date.year, date.month, date.day))
  if date.year ~= year or date.month ~= month or date.day ~= day then
    return
  end
  if rest ~= '' then
    local hour, min, sec, utc = rest:match('^T(%d%d)(%d%d)(%d%d)(Z?)$')
    if not hour or tonumber(hour) > 23 or tonumber(min) > 59 or tonumber(sec) > 60 then
      return
    end
    date.hour, date.min, date.sec = tonumber(hour), tonumber(min), tonumber(sec)
    date.utc, date.zone = utc == 'Z', zone
  end
  return date
end

function M.key(date)
  if not date.hour or date.date_only then
    return ('%04d%02d%02d'):format(date.year, date.month, date.day)
  end
  local zone = date.zone and tz.load(date.zone)
  local instant = not date.utc and zone and zone:to_utc(date) or tz.wall_seconds(date)
  return os.date('!%Y%m%dT%H%M%S', instant) .. ((date.utc or zone) and 'Z' or '')
end

function M.values(text)
  local out = {}
  for value in (text or ''):gmatch('[^,%s]+') do
    if M.parse(value) then
      out[value] = true
    end
  end
  return out
end

function M.join(set)
  local list = vim.tbl_keys(set)
  table.sort(list)
  if #list > 0 then
    return table.concat(list, ',')
  end
end

function M.dates(values, zone)
  local out = {}
  for raw in values:gmatch('[^,]+') do
    local date = M.parse(raw, zone)
    if date then
      out[M.key(date)] = true
    end
  end
  return M.join(out)
end

function M.lines(kind, values, zone)
  local groups = {}
  for value in pairs(M.values(values)) do
    local prefix = kind
    if #value == 8 then
      prefix = kind .. ';VALUE=DATE'
    elseif zone and zone ~= '' and not value:match('Z$') then
      prefix = kind .. ';TZID=' .. zone
    end
    groups[prefix] = groups[prefix] or {}
    groups[prefix][value] = true
  end
  local out = {}
  for _, prefix in ipairs(vim.fn.sort(vim.tbl_keys(groups))) do
    table.insert(out, prefix .. ':' .. M.join(groups[prefix]))
  end
  return out
end

function M.fields(rule)
  local fields = {}
  for name, value in (rule or ''):upper():gmatch('([%a]+)=([^;]+)') do
    fields[name] = value
  end
  return fields
end

-- Avoid turning a finite or filtered series into an unbounded Org repeater.
function M.repeater(rule, start)
  local fields = M.fields(rule)
  local unit = ({ DAILY = 'd', WEEKLY = 'w', MONTHLY = 'm', YEARLY = 'y' })[fields.FREQ]
  local interval = tonumber(fields.INTERVAL or 1)
  if not unit or not interval or interval < 1 or interval % 1 ~= 0 then
    return ''
  end
  for name in pairs(fields) do
    if name ~= 'FREQ' and name ~= 'INTERVAL' and name ~= 'WKST' then
      return ''
    end
  end
  if start and ((unit == 'm' and start.day > 28) or (unit == 'y' and start.month == 2 and start.day == 29)) then
    return ''
  end
  return (' +%d%s'):format(interval, unit)
end

return M
