-- Import events and tasks. The Org ID distinguishes detached instances,
-- while ICAL_UID keeps all components of a series together on export.
local Repeat = require('orgmode.calendar.recurrence')
local tz = require('orgmode.objects.tz')
local Edit = require('orgmode.files.edit')
local M = {}

local weekdays = { 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat' }

--- The content lines of TEXT, with folded lines joined.
function M.unfold(text)
  local out = {}
  for line in (text:gsub('\r\n', '\n'):gsub('\r', '\n') .. '\n'):gmatch('(.-)\n') do
    if (line:sub(1, 1) == ' ' or line:sub(1, 1) == '\t') and #out > 0 then
      out[#out] = out[#out] .. line:sub(2)
    elseif line ~= '' then
      table.insert(out, line)
    end
  end
  return out
end

local function unescape(value)
  return (
    value:gsub('\\(.)', function(c)
      if c == 'n' or c == 'N' then
        return '\n'
      end
      return c
    end)
  )
end

--- NAME;PARAM=x:VALUE -> name, params, value
local function split(line)
  local head, value = line:match('^([^:]*):(.*)$')
  if not head then
    return nil
  end
  -- a colon inside a quoted parameter
  if select(2, head:gsub('"', '')) % 2 == 1 then
    local rest_head, rest_value = value:match('^([^"]*"[^:]*):(.*)$')
    if rest_head then
      head, value = head .. ':' .. rest_head, rest_value
    end
  end
  local parts = vim.split(head, ';', { plain = true })
  local params = {}
  for index = 2, #parts do
    local key, param = parts[index]:match('^([^=]+)=(.*)$')
    if key then
      params[key:upper()] = param:gsub('^"(.*)"$', '%1')
    end
  end
  return parts[1]:upper(), params, value
end

local date_fields =
  { DTSTART = 'start', DTEND = 'stop', DUE = 'due', COMPLETED = 'completed', ['RECURRENCE-ID'] = 'original' }

function M.parse(text)
  local events = {}
  local event, depth
  for _, line in ipairs(M.unfold(text)) do
    local name, params, value = split(line)
    if not event then
      if name == 'BEGIN' and (value:upper() == 'VEVENT' or value:upper() == 'VTODO') then
        event, depth = { kind = value:upper() }, 0
      end
    elseif name == 'BEGIN' then
      depth = depth + 1
    elseif name == 'END' then
      if depth > 0 then
        depth = depth - 1
      elseif value:upper() == event.kind then
        if event.start or event.kind == 'VTODO' or (event.original and event.status == 'CANCELLED') then
          table.insert(events, event)
        end
        event = nil
      end
    elseif depth == 0 and name then
      if name == 'SUMMARY' or name == 'DESCRIPTION' or name == 'LOCATION' then
        event[name:lower()] = unescape(value)
      elseif name == 'UID' and value ~= '' then
        event.uid = value
      elseif name == 'RRULE' or name == 'STATUS' then
        event[name:lower()] = value:upper()
      elseif name == 'PRIORITY' or name == 'PERCENT-COMPLETE' then
        event[name == 'PRIORITY' and 'priority' or 'percent'] = tonumber(value)
      elseif date_fields[name] then
        event[date_fields[name]] = Repeat.parse(value, params.TZID)
      elseif name == 'EXDATE' or name == 'RDATE' then
        local key = name:lower()
        local dates = Repeat.values(event[key])
        for item in pairs(Repeat.values(Repeat.dates(value, params.TZID))) do
          dates[item] = true
        end
        event[key] = Repeat.join(dates)
      end
    end
  end
  return events
end

local function localize(date)
  if not date.utc then
    return date
  end
  return os.date('*t', tz.wall_seconds(date))
end

local function day_text(date)
  local wday = os.date('*t', os.time({ year = date.year, month = date.month, day = date.day, hour = 12 })).wday
  return ('%04d-%02d-%02d %s'):format(date.year, date.month, date.day, weekdays[wday])
end

--- The timestamp of an event.
function M.timestamp(event)
  local start, stop = localize(event.start), event.stop and localize(event.stop) or nil
  local again = Repeat.repeater(event.rrule, start)
  if not start.hour then
    -- whole days; the end is the day after the last one
    local last = stop
    if last then
      local t = os.date('*t', os.time({ year = last.year, month = last.month, day = last.day, hour = 12 }) - 86400)
      last = { year = t.year, month = t.month, day = t.day }
    end
    if last and day_text(last) > day_text(start) then
      return ('<%s>--<%s>'):format(day_text(start), day_text(last))
    end
    return ('<%s%s>'):format(day_text(start), again)
  end
  local from = ('%02d:%02d'):format(start.hour, start.min)
  if stop and stop.hour then
    local to = ('%02d:%02d'):format(stop.hour, stop.min)
    if day_text(stop) == day_text(start) then
      if to == from then
        return ('<%s %s%s>'):format(day_text(start), from, again)
      end
      return ('<%s %s-%s%s>'):format(day_text(start), from, to, again)
    end
    return ('<%s %s>--<%s %s>'):format(day_text(start), from, day_text(stop), to)
  end
  return ('<%s %s%s>'):format(day_text(start), from, again)
end

local function identity(event)
  if not event.uid then
    return
  end
  if event.original then
    return event.uid .. '#' .. Repeat.key(event.original)
  end
  return event.uid
end

local function task(event, lines)
  local done = event.status == 'COMPLETED' or event.status == 'CANCELLED' or event.completed or event.percent == 100
  local priority = ''
  if event.priority and event.priority > 0 and event.priority <= 9 then
    priority = ('[#%s] '):format(event.priority < 5 and 'A' or event.priority == 5 and 'B' or 'C')
  end
  lines[1] = lines[1]:gsub('^(%*+ )', '%1' .. (done and 'DONE ' or 'TODO ') .. priority)
  local planning = {}
  if event.completed then
    local stamp = M.timestamp({ start = event.completed })
    table.insert(planning, 'CLOSED: [' .. stamp:sub(2, -2) .. ']')
  end
  if event.due then
    table.insert(planning, 'DEADLINE: ' .. M.timestamp({ start = event.due, rrule = event.rrule }))
  end
  if event.start then
    table.insert(planning, 'SCHEDULED: ' .. M.timestamp(event))
  end
  if #planning > 0 then
    table.insert(lines, table.concat(planning, ' '))
  end
end

function M.entry(event, level)
  -- A UTC series stays at a fixed UTC time across local DST changes.
  local anchor = event.start or event.due
  if event.rrule and anchor and anchor.utc then
    event = vim.deepcopy(event)
    for _, field in ipairs({ 'start', 'stop', 'due' }) do
      local date = event[field]
      if date and date.utc then
        date.utc, date.zone = false, 'Etc/UTC'
      end
    end
  end
  local title = vim.trim((event.summary or '(no title)'):gsub('%s+', ' '))
  local lines = { ('*'):rep(level or 1) .. ' ' .. title }
  local properties = {}
  local function prop(name, value)
    if value ~= nil then
      table.insert(properties, ('%-10s %s'):format(':' .. name .. ':', tostring(value):gsub('%s+', ' ')))
    end
  end
  if event.kind == 'VTODO' then
    task(event, lines)
    prop('ICAL_PRIORITY', event.priority)
    prop('ICAL_PERCENT', event.percent)
    prop('ICAL_COMPLETED', event.completed and Repeat.key(event.completed))
  end
  if event.location and event.location ~= '' then
    prop('LOCATION', event.location)
  end
  if event.preserve_uid or event.original or event.kind == 'VTODO' then
    prop('ICAL_UID', event.uid)
  end
  prop('ID', identity(event))
  local start = event.start or event.due
  if start and not start.utc then
    prop('TIMEZONE', start.zone)
  end
  prop('ICAL_STATUS', event.status)
  if event.rrule and (event.preserve_uid or event.kind == 'VTODO') then
    prop('ICAL_RRULE', event.rrule)
  end
  prop('ICAL_EXDATE', event.exdate)
  prop('ICAL_RDATE', event.rdate)
  prop('ICAL_OVERRIDES', event.overrides)
  prop('ICAL_RECURRENCE_ID', event.original and Repeat.key(event.original))
  if #properties > 0 then
    table.insert(lines, ':PROPERTIES:')
    vim.list_extend(lines, properties)
    table.insert(lines, ':END:')
  end
  if event.kind ~= 'VTODO' and event.start then
    table.insert(lines, M.timestamp(event))
  end
  if event.description and vim.trim(event.description) ~= '' then
    table.insert(lines, '')
    for _, line in ipairs(vim.split(vim.trim(event.description), '\n', { plain = true })) do
      table.insert(lines, (line:gsub('^%*', ' *')))
    end
  end
  return lines
end

--- Match overrides before writing, independent of component order.
function M.merge(lines, text, level)
  local outline = require('orgmode.files.outline')
  local known = {}
  for row, line in ipairs(lines) do
    if outline.level(line) then
      local props = outline.properties(lines, row)
      if props.ID then
        known[props.ID] = row
      end
    end
  end
  local events, exceptions, mixed = M.parse(text), {}, false
  for _, event in ipairs(events) do
    if event.kind == 'VTODO' or event.original then
      mixed = true
    end
    if event.uid and event.original then
      local group = exceptions[event.uid] or { exdate = {}, overrides = {} }
      exceptions[event.uid] = group
      group[event.status == 'CANCELLED' and 'exdate' or 'overrides'][Repeat.key(event.original)] = true
    end
  end
  local out = vim.deepcopy(lines)
  -- A separate update may contain only exceptions. Touch only the
  -- matching imported master's drawer, never a quoted property in prose.
  for row = #lines, 1, -1 do
    if outline.level(lines[row]) then
      local props, first, last = outline.properties(lines, row)
      local group = exceptions[props.ICAL_UID]
      local function set(name, value)
        local line = ':' .. name .. ': ' .. value
        if props[name] then
          for j = first + 1, last - 1 do
            if lines[j]:upper():match('^%s*:' .. name .. ':') then
              out[j] = line
              break
            end
          end
        else
          table.insert(out, last, line)
        end
      end
      if group and group.exdate[props.ICAL_RECURRENCE_ID] then
        set('ICAL_STATUS', 'CANCELLED')
      elseif group and props.ICAL_UID == props.ID then
        for _, field in ipairs({ 'exdate', 'overrides' }) do
          local name = 'ICAL_' .. field:upper()
          local values = Repeat.values(props[name])
          for item in pairs(group[field]) do
            values[item] = true
          end
          if next(group[field]) then
            set(name, Repeat.join(values))
          end
        end
      end
    end
  end
  local added, skipped = 0, 0
  for _, event in ipairs(events) do
    local id = identity(event)
    local group = exceptions[event.uid]
    if
      (id and known[id])
      or (event.original and (event.status == 'CANCELLED' or (group and group.exdate[Repeat.key(event.original)])))
    then
      skipped = skipped + 1
    else
      if id then
        known[id] = true
      end
      if group and not event.original then
        local excluded = Repeat.values(event.exdate)
        for item in pairs(group.exdate) do
          excluded[item] = true
        end
        event.exdate, event.overrides = Repeat.join(excluded), Repeat.join(group.overrides)
      end
      event.preserve_uid = true
      while #out > 0 and out[#out]:match('^%s*$') do
        table.remove(out)
      end
      vim.list_extend(out, M.entry(event, level))
      added = added + 1
    end
  end
  return out, added, skipped, mixed
end

---Import the events of the file ICS into the org file TARGET (default: the
---current buffer's file).
function M.import(ics, target)
  ics = vim.fn.expand(ics)
  if vim.fn.filereadable(ics) == 0 then
    return nil, ('cannot read %s'):format(ics)
  end
  local text = table.concat(vim.fn.readfile(ics, 'b'), '\n')
  target = target and target ~= '' and vim.fn.fnamemodify(vim.fn.expand(target), ':p') or vim.api.nvim_buf_get_name(0)
  if target == '' then
    return nil, 'no file to import into'
  end
  local ok, added, skipped, mixed = pcall(function()
    local snapshot = Edit.snapshot(target)
    local new, count, duplicates, other = M.merge(snapshot.planned, text, 1)
    if count > 0 or not vim.deep_equal(snapshot.planned, new) then
      -- The user can review an import in an open file before saving.
      Edit.replace(snapshot, new, true)
    end
    return count, duplicates, other
  end)
  if not ok then
    return nil, tostring(added)
  end
  return added, skipped, mixed
end

return M
