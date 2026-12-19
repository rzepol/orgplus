-- A non-expanded Google feed contains masters and exceptions in arbitrary
-- order. Incremental responses may contain only a moved or cancelled child.
local Repeat = require('orgmode.calendar.recurrence')
local tz = require('orgmode.objects.tz')
local M = {}

local function uid(event, calendar)
  return type(event.iCalUID) == 'string' and event.iCalUID or (event.id .. '@' .. calendar.id)
end

local function original(event, parse_time)
  local start = event.originalStartTime
  if type(start) ~= 'table' then
    return
  end
  if type(start.date) == 'string' then
    return (start.date:gsub('-', ''))
  end
  local instant = type(start.dateTime) == 'string' and parse_time(start.dateTime)
  if instant then
    return os.date('!%Y%m%dT%H%M%SZ', instant)
  end
end

-- RFC 5545 properties used by both calendar import and agenda expansion.
local function properties(event, calendar)
  local fields = { ICAL_UID = uid(event, calendar) }
  for _, line in ipairs(event.recurrence) do
    if type(line) ~= 'string' or line:find('%c') then
      return nil, 'invalid recurrence'
    end
    local kind, params, value = line:match('^(%a+)([^:]*):(.*)$')
    if kind == 'RRULE' and not fields.ICAL_RRULE and Repeat.fields(value).FREQ then
      fields.ICAL_RRULE = value
    elseif kind == 'EXDATE' or kind == 'RDATE' then
      local key = 'ICAL_' .. kind
      local dates = Repeat.values(fields[key])
      local zone = params:match(';TZID=([^;]+)')
      for _, raw in ipairs(vim.split(value, ',', { plain = true })) do
        local date = Repeat.parse(raw, zone)
        if not date then
          return nil, 'unsupported ' .. kind .. ' value'
        end
        dates[Repeat.key(date)] = true
      end
      fields[key] = Repeat.join(dates)
    else
      return nil, 'unsupported recurrence ' .. line
    end
  end
  if not fields.ICAL_RRULE and not fields.ICAL_RDATE then
    return nil, 'missing recurrence rule or additional dates'
  end
  return fields
end

-- Only changed resources are returned for a sync token. Restrict new
-- entries to the local window, but always reconcile known ids and deletions.
function M.in_window(calendar, times, event)
  if not calendar.incremental or not times then
    return true
  end
  local start, stop = times.start, times.stop
  if times.all_day then
    local zone = tz.zone(calendar.zone) or tz.zone()
    start = zone:to_utc(times.first)
    stop = zone:to_utc({ year = times.last.year, month = times.last.month, day = times.last.day + 1 })
  end
  if calendar.series and type(event.recurrence) == 'table' and #event.recurrence > 0 then
    -- A master can start years before the first instance in the window.
    if start >= calendar.upper then
      return false
    end
    for _, line in ipairs(event.recurrence) do
      if type(line) == 'string' and line:match('^RRULE:') then
        local until_value = Repeat.fields(line).UNTIL
        local last = until_value and Repeat.parse(until_value)
        if last and tz.wall_seconds(last) + 86400 + (stop - start) < calendar.lower then
          return false
        end
      end
    end
    return true
  end
  return start < calendar.upper and math.max(stop, start + 1) > calendar.lower
end

function M.prepare(calendar, events, existing, parse_time, skipped, removed)
  local masters, updates, blocked = {}, {}, {}
  for _, event in ipairs(events) do
    if not removed[event.id] and type(event.recurrence) == 'table' and #event.recurrence > 0 then
      local fields, err = properties(event, calendar)
      local old = existing(event.id)
      if not event.start or type(event.start) ~= 'table' then
        err = 'missing series start'
      end
      if old and old.nested then
        err = 'existing expanded series, use nested mode or a separate file'
      end
      if err then
        blocked[event.id] = true
        table.insert(skipped, event.id .. ' (' .. err .. ')')
      else
        if
          old
          and old['ORG-GCAL-MANAGED'] == 'org'
          and not old.ICAL_RRULE
          and Repeat.repeater(fields.ICAL_RRULE) ~= ''
        then
          -- The native Org repeater remains editable and removable.
          fields.ICAL_RRULE = nil
        end
        masters[event.id] = event
        event.fields = fields
      end
    end
  end
  for _, event in ipairs(events) do
    local id = type(event.recurringEventId) == 'string' and event.recurringEventId
    if id and removed[id] then
      event.status = 'cancelled'
    elseif id and not blocked[id] then
      local master = masters[id]
      local old = existing(id)
      local key = original(event, parse_time)
      if old and old.nested then
        table.insert(skipped, event.id .. ' (existing expanded series)')
        blocked[event.id] = true
      elseif not key or not Repeat.parse(key) then
        table.insert(skipped, event.id .. ' (missing original start)')
        blocked[event.id] = true
      elseif not master and not old then
        if event.status ~= 'cancelled' then
          table.insert(skipped, event.id .. ' (series master missing)')
          blocked[event.id] = true
        end
      else
        if not updates[id] then
          updates[id] = {
            ICAL_CANCELLED = Repeat.values(old and old.ICAL_CANCELLED),
            ICAL_OVERRIDES = Repeat.values(old and old.ICAL_OVERRIDES),
          }
        end
        local cancelled = event.status == 'cancelled'
        updates[id].ICAL_CANCELLED[key] = cancelled or nil
        updates[id].ICAL_OVERRIDES[key] = not cancelled or nil
        event.fields = {
          ICAL_UID = master and master.fields.ICAL_UID
            or old.ICAL_UID
            or uid({ id = id, iCalUID = event.iCalUID }, calendar),
          ICAL_RECURRENCE_ID = key,
          GCAL_SERIES_ID = id,
        }
      end
    end
  end
  for id, update in pairs(updates) do
    local master = masters[id]
    if not master then
      master = { id = id, exception_only = true, fields = {} }
      table.insert(events, master)
    end
    master.fields.ICAL_CANCELLED = Repeat.join(update.ICAL_CANCELLED) or false
    master.fields.ICAL_OVERRIDES = Repeat.join(update.ICAL_OVERRIDES) or false
  end
  return vim.tbl_filter(function(event)
    return not blocked[event.id] and not blocked[event.recurringEventId]
  end, events)
end

function M.timestamp(text, event)
  local rule = event.fields and event.fields.ICAL_RRULE
  if not rule then
    return text
  end
  local y, m, d = text:match('^<(%d+)%-(%d+)%-(%d+)')
  local again = Repeat.repeater(rule, { year = tonumber(y), month = tonumber(m), day = tonumber(d) })
  return (text:gsub('>', again .. '>', 1))
end

return M
