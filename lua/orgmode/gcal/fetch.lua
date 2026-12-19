-- Pull events from Google Calendar into org files, in the on-disk format of
-- Emacs org-gcal: an entry per event with :ETag:, :calendar-id:, :entry-id:
-- and :org-gcal-managed:, and the time in an :org-gcal: drawer.
--
-- Everything up to `plan` works on lists of lines and decoded events, with
-- no buffers and no network; `run` fetches and `apply` writes.
local tz = require('orgmode.objects.tz')
local outline = require('orgmode.files.outline')

local Edit = require('orgmode.files.edit')
local Sync = require('orgmode.gcal.sync')
local Series = require('orgmode.gcal.series')
local Metadata = require('orgmode.gcal.metadata')
local M = {}

local stamp = '<%d%d%d%d%-%d%d%-%d%d[^>]*>'

--- A JSON value as a string, or nil (JSON null arrives as vim.NIL).
local function str(value)
  return type(value) == 'string' and value or nil
end

local function one_line(text)
  return vim.trim((text:gsub('%s*[\r\n]+%s*', ' ')))
end

--- UTC instant of an RFC 3339 time such as `2030-03-04T09:00:00-06:00`.
---@param s string
---@return number | nil
function M.parse_time(s)
  local y, mo, d, h, mi, sec, rest = s:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)[Tt](%d%d):(%d%d):(%d%d)(.*)$')
  if not y then
    return nil
  end
  rest = rest:gsub('^%.%d+', '')
  local offset
  if rest:upper() == 'Z' then
    offset = 0
  else
    local sign, oh, om = rest:match('^([%+%-])(%d%d):?(%d%d)$')
    if not sign then
      return nil
    end
    offset = (tonumber(oh) * 3600 + tonumber(om) * 60) * (sign == '-' and -1 or 1)
  end
  local wall = { year = tonumber(y), month = tonumber(mo), day = tonumber(d), hour = tonumber(h), min = tonumber(mi), sec = tonumber(sec) }
  return tz.wall_seconds(wall) - offset
end

--- `2030-03-04T09:00:00Z` for an instant.
function M.format_time(t)
  local w = tz.wall_from_seconds(t)
  return ('%04d-%02d-%02dT%02d:%02d:%02dZ'):format(w.year, w.month, w.day, w.hour, w.min, w.sec)
end

--- When an event is: whole days, or two instants with the zones Google names.
---@param event table
---@param calendar_zone? string zone of the calendar, for events that name none
---@return { all_day?: boolean, first?: table, last?: table, start?: number, stop?: number, zone?: string, zone_end?: string } | nil
function M.times(event, calendar_zone)
  local s, e = event.start, event['end']
  if type(s) ~= 'table' then
    return nil
  end
  e = type(e) == 'table' and e or {}
  if str(s.date) then
    local y, m, d = s.date:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)$')
    if not y then
      return nil
    end
    local first = { year = tonumber(y), month = tonumber(m), day = tonumber(d) }
    local last = first
    local ey, em, ed = (str(e.date) or ''):match('^(%d%d%d%d)%-(%d%d)%-(%d%d)$')
    if ey then
      -- Google's end day is the day after the last one
      local days = tz.days_from_civil(tonumber(ey), tonumber(em), tonumber(ed)) - 1
      if days > tz.days_from_civil(first.year, first.month, first.day) then
        local ly, lm, ld = tz.civil_from_days(days)
        last = { year = ly, month = lm, day = ld }
      end
    end
    return { all_day = true, first = first, last = last }
  end
  local start = str(s.dateTime) and M.parse_time(s.dateTime)
  if not start then
    return nil
  end
  local stop = str(e.dateTime) and M.parse_time(e.dateTime) or start
  -- Org timestamps have no seconds
  start, stop = start - start % 60, stop - stop % 60
  if stop < start then
    stop = start
  end
  local zone = str(s.timeZone) or calendar_zone
  return { start = start, stop = stop, zone = zone, zone_end = str(e.timeZone) or zone }
end

local function day_text(w)
  local name = os.date('!%a', tz.days_from_civil(w.year, w.month, w.day) * 86400 + 43200)
  return ('%04d-%02d-%02d %s'):format(w.year, w.month, w.day, name)
end

local function clock(w)
  return ('%02d:%02d'):format(w.hour, w.min)
end

local function named_zone(name)
  if name and name ~= '' then
    local zone = tz.load(name)
    if zone then
      return name, zone
    end
  end
  return nil, nil
end

--- The org timestamp for an event, and the zones it is written in.
--- An entry that already names its zone keeps it (WANT_ZONE, WANT_ZONE_END);
--- otherwise the event's zones are used, and the machine's as a last resort.
---@return string text, string | nil zone, string | nil zone_end only when it differs from zone
function M.timestamp(times, want_zone, want_zone_end)
  if times.all_day then
    if times.first == times.last then
      return ('<%s>'):format(day_text(times.first))
    end
    return ('<%s>--<%s>'):format(day_text(times.first), day_text(times.last))
  end

  local kept = named_zone(want_zone) ~= nil
  local zone_name, zone = named_zone(want_zone)
  if not zone then
    zone_name, zone = named_zone(times.zone)
  end
  if not zone then
    local system_name, system_zone = tz.system()
    zone_name, zone = system_name ~= 'localtime' and system_name or nil, system_zone
  end
  local end_name, end_zone = named_zone(want_zone_end)
  if not end_zone and not kept then
    end_name, end_zone = named_zone(times.zone_end)
  end
  if not end_zone or (zone_name and tz.canonical(end_name) == tz.canonical(zone_name)) then
    end_name, end_zone = nil, zone
  end

  local sw, ew = zone:to_wall(times.start), end_zone:to_wall(times.stop)
  local text
  if times.stop == times.start then
    text = ('<%s %s>'):format(day_text(sw), clock(sw))
  elseif end_zone:first_time_from(times.start, { hour = ew.hour, min = ew.min }) == times.stop then
    -- The end is the next time its clock reads this: the compact form
    text = ('<%s %s-%s>'):format(day_text(sw), clock(sw), clock(ew))
  else
    text = ('<%s %s>--<%s %s>'):format(day_text(sw), clock(sw), day_text(ew), clock(ew))
  end
  return text, zone_name, end_name
end

---@return string
function M.title(event)
  local summary = str(event.summary)
  summary = summary and one_line(summary) or ''
  -- org-gcal's name for an event without a title
  return summary ~= '' and summary or 'busy'
end

--- Lines of an event's description that are safe inside a drawer.
local function description_lines(event)
  local text = str(event.description)
  if not text or not text:find('%S') then
    return {}
  end
  local out = {}
  for _, line in ipairs(vim.split(text:gsub('\r', ''), '\n')) do
    if line:match('^%*') then
      line = ' ' .. line -- not a heading
    elseif line:upper():match('^%s*:END:%s*$') then
      line = line:gsub(':', ': ', 1) -- not the end of the drawer
    end
    table.insert(out, line)
  end
  while out[#out] and not out[#out]:find('%S') do
    table.remove(out)
  end
  while out[1] and not out[1]:find('%S') do
    table.remove(out, 1)
  end
  return out
end

-- Entries are handled as the list of their own lines: the heading first, up
-- to the line before the next heading.

--- First and last line of the property drawer; else nil, nil and the line a
--- new drawer goes on.
local function property_drawer(lines)
  local j = 2
  if lines[j] and outline.planning(lines[j]) then
    j = 3
  end
  if lines[j] and lines[j]:upper():match('^%s*:PROPERTIES:%s*$') then
    for k = j + 1, #lines do
      if lines[k]:upper():match('^%s*:END:%s*$') then
        return j, k, j
      end
    end
  end
  return nil, nil, j
end

--- A property line as Emacs writes it: the value of a short name starts in a
--- fixed column.
local function property_line(indent, name, value)
  return indent .. vim.trim(('%-10s %s'):format((':%s:'):format(name), one_line(tostring(value))))
end

---@return string | nil value, integer | nil line
function M.get_property(lines, name)
  local first, last = property_drawer(lines)
  if not first then
    return nil, nil
  end
  for k = first + 1, last - 1 do
    local key, value = lines[k]:match('^%s*:([^:%s]+):%s*(.-)%s*$')
    if key and key:lower() == name:lower() then
      return value, k
    end
  end
  return nil, nil
end

--- Set a property in place; nil removes it. The drawer is made if needed.
function M.set_property(lines, name, value)
  local _, at = M.get_property(lines, name)
  if at then
    if value == nil then
      table.remove(lines, at)
    else
      local indent, key = lines[at]:match('^(%s*):([^:%s]+):')
      lines[at] = property_line(indent, key, value)
    end
    return
  end
  if value == nil then
    return
  end
  local first, last, new_at = property_drawer(lines)
  if not first then
    local indent = new_at > 2 and lines[new_at - 1]:match('^%s*') or ''
    table.insert(lines, new_at, indent .. ':PROPERTIES:')
    table.insert(lines, new_at + 1, indent .. ':END:')
    first, last = new_at, new_at + 1
  end
  table.insert(lines, last, property_line(lines[first]:match('^%s*'), name, value))
end

--- First and last line of the :org-gcal: drawer.
local function gcal_drawer(lines)
  for k = 2, #lines do
    if lines[k]:lower():match('^%s*:org%-gcal:%s*$') then
      for j = k + 1, #lines do
        if lines[j]:upper():match('^%s*:END:%s*$') then
          return k, j
        end
      end
      return nil, nil
    end
  end
  return nil, nil
end

--- Where the entry keeps the time of its event: `SCHEDULED`, else the
--- timestamp in the :org-gcal: drawer.
---@return { line: integer, from: integer, to: integer } | nil
local function find_time(lines)
  local function span(k, init)
    local from, to = lines[k]:find(stamp, init)
    if not from then
      return nil
    end
    local _, range_to = lines[k]:find('^%-%-' .. stamp, to + 1)
    return { line = k, from = from, to = range_to or to }
  end
  if lines[2] and outline.planning(lines[2]) then
    local from = lines[2]:find('SCHEDULED: *<')
    if from then
      return span(2, from)
    end
  end
  local first, last = gcal_drawer(lines)
  if first then
    for k = first + 1, last - 1 do
      if lines[k]:match('^%s*<') then
        return span(k, 1)
      end
    end
  end
  return nil
end

--- Whether the entry's own timestamp repeats (`+1w`, `++2d`, `.+1m`).
function M.repeats(lines)
  local where = find_time(lines)
  return where ~= nil and lines[where.line]:sub(where.from, where.to):match('%+%d+%a') ~= nil
end

--- A new entry for an event, as org-gcal writes it.
---@param event table
---@param opts { level?: integer, calendar_id: string, calendar_zone?: string }
---@return string[] | nil
function M.new_entry(event, opts)
  local times = M.times(event, opts.calendar_zone)
  if not times then
    return nil
  end
  local text, zone, zone_end = M.timestamp(times)
  text = Series.timestamp(text, event)
  local lines = { ('*'):rep(opts.level or 1) .. ' ' .. M.title(event), ':PROPERTIES:' }
  local function property(name, value)
    if value and value ~= '' then
      table.insert(lines, property_line('', name, value))
    end
  end
  for _, key in ipairs(vim.fn.sort(vim.tbl_keys(event.fields or {}))) do
    property(key, event.fields[key])
  end
  property('ETag', str(event.etag))
  property('LOCATION', str(event.location) and one_line(event.location))
  Metadata.read(event, property)
  property('TIMEZONE', zone)
  property('TIMEZONE_END', zone_end)
  property('calendar-id', opts.calendar_id)
  property('entry-id', ('%s/%s'):format(event.id, opts.calendar_id))
  property('org-gcal-managed', 'gcal')
  vim.list_extend(lines, { ':END:', ':org-gcal:', text })
  local description = description_lines(event)
  if #description > 0 then
    table.insert(lines, '')
    vim.list_extend(lines, description)
  end
  table.insert(lines, ':END:')
  return lines
end

--- The heading that holds the occurrences of a repeating event.
function M.series_entry(event, opts)
  return {
    ('*'):rep(opts.level or 1) .. ' ' .. M.title(event),
    ':PROPERTIES:',
    (':calendar-id: %s'):format(opts.calendar_id),
    (':entry-id: %s/%s'):format(event.recurringEventId, opts.calendar_id),
    ':org-gcal-managed: gcal',
    ':END:',
  }
end

--- Bring an entry up to date with its event.
--- Returns nil when the entry already has the event's ETag. Otherwise the
--- new lines and what changed besides the ETag, in words.
---@param lines string[] the entry's own lines
---@param event table
---@param opts { calendar_zone?: string, keywords?: table<string, boolean> }
---@return string[] | nil, string[] | nil
function M.update_entry(lines, event, opts)
  local etag = M.get_property(lines, 'ETag')
  if etag and str(event.etag) and etag == event.etag then
    return nil, nil
  end
  lines = vim.deepcopy(lines)
  local changes = {}

  -- Only the title text is replaced, where it stands. A title that ends with
  -- the event's is taken as unchanged: what precedes it is then a TODO
  -- keyword this file defines for itself.
  local title = M.title(event)
  local old_title = outline.parts(lines[1], opts.keywords)
  local from, to = lines[1]:find(old_title, 1, true)
  local same = old_title == title or old_title:sub(-#title - 1) == ' ' .. title
  if not same and old_title ~= '' and from then
    lines[1] = outline.align_tags(lines[1]:sub(1, from - 1) .. title .. lines[1]:sub(to + 1))
    table.insert(changes, ('title (was "%s")'):format(old_title))
  end

  local times = M.times(event, opts.calendar_zone)
  -- A repeating entry stands for the whole series; its date is org's
  local native = opts.series and M.get_property(lines, 'org-gcal-managed') == 'gcal'
  if times and (native or not M.repeats(lines)) then
    local had_zone, had_zone_end = M.get_property(lines, 'TIMEZONE'), M.get_property(lines, 'TIMEZONE_END')
    if native and event.fields and event.fields.ICAL_RRULE then
      had_zone, had_zone_end = nil, nil
    end
    local text, zone, zone_end = M.timestamp(times, had_zone, had_zone_end)
    text = Series.timestamp(text, event)
    local where = find_time(lines)
    local old = where and lines[where.line]:sub(where.from, where.to)
    if old ~= text then
      if where then
        local line = lines[where.line]
        lines[where.line] = line:sub(1, where.from - 1) .. text .. line:sub(where.to + 1)
      else
        local _, last, at = property_drawer(lines)
        at = last and last + 1 or at
        for i, new in ipairs({ ':org-gcal:', text, ':END:' }) do
          table.insert(lines, at + i - 1, new)
        end
      end
      table.insert(changes, ('time (was %s)'):format(old or 'not set'))
    end
    if not times.all_day then
      if zone and zone ~= had_zone then
        M.set_property(lines, 'TIMEZONE', zone)
      end
      if zone_end ~= had_zone_end then
        M.set_property(lines, 'TIMEZONE_END', zone_end)
      end
    end
  end

  local location = str(event.location) and one_line(event.location) or nil
  location = location ~= '' and location or nil
  if M.get_property(lines, 'LOCATION') ~= location then
    M.set_property(lines, 'LOCATION', location)
    table.insert(changes, 'location')
  end

  Metadata.read(event, function(name, value)
    if M.get_property(lines, name) ~= value then
      M.set_property(lines, name, value)
      if name ~= 'GCAL_ATTENDEES_HASH' then table.insert(changes, name:lower()) end
    end
  end)

  -- The description lives in the :org-gcal: drawer, below the timestamp.
  -- Entries written in org (with SCHEDULED) keep their own text.
  local first, last = gcal_drawer(lines)
  if first then
    local body_from = first + 1
    for k = first + 1, last - 1 do
      if lines[k]:match('^%s*<') then
        body_from = k + 1
        break
      end
    end
    local old, new = {}, description_lines(event)
    for k = body_from, last - 1 do
      table.insert(old, lines[k])
    end
    while old[1] and not old[1]:find('%S') do
      table.remove(old, 1)
    end
    if not vim.deep_equal(old, new) then
      for _ = body_from, last - 1 do
        table.remove(lines, body_from)
      end
      if #new > 0 then
        table.insert(lines, body_from, '')
        for i, line in ipairs(new) do
          table.insert(lines, body_from + i, line)
        end
      end
      table.insert(changes, 'description')
    end
  end

  if str(event.etag) then
    M.set_property(lines, 'ETag', event.etag)
  end
  return lines, changes
end

--- Heading line of every entry with an :entry-id:, by the id.
---@param lines string[]
---@return table<string, integer>
function M.index(lines)
  local out = {}
  for i, line in ipairs(lines) do
    -- A description or source block may quote an ID. Only a property
    -- belonging to this heading can authorize an update or cancellation.
    if outline.level(line) then
      local value = outline.properties(lines, i)['ENTRY-ID']
      if value and value ~= '' and not out[value] then
        out[value] = i
      end
    end
  end
  return out
end

local function own_lines(lines, heading)
  local next_heading = outline.next_heading(lines, heading)
  local last = (next_heading or (#lines + 1)) - 1
  return vim.list_slice(lines, heading, last), last
end

local function start_of(event)
  local times = M.times(event)
  if not times then
    return 0
  end
  if times.all_day then
    return tz.days_from_civil(times.first.year, times.first.month, times.first.day) * 86400
  end
  return times.start
end

---@class OrgGcalFetchReport
---@field fetched integer
---@field unchanged integer
---@field refreshed integer entries where only the ETag was renewed
---@field in_series integer occurrences left to a repeating org entry
---@field new string[]
---@field updated string[]
---@field removed string[]
---@field kept string[] cancelled on Google but kept here
---@field skipped string[]

--- Work out the edits for a set of fetched events. Nothing is written.
---@param files table<string, string[]> lines of every org file that may hold entries, by path
---@param calendars { id: string, file: string, zone?: string, events: table[] }[]
---@param opts? { remove_cancelled?: boolean, keywords?: table<string, boolean> }
---@return table<string, { from: integer, count: integer, lines: string[] }[]> ops by path, OrgGcalFetchReport
function M.plan(files, calendars, opts)
  opts = opts or {}
  local report = {
    fetched = 0,
    unchanged = 0,
    refreshed = 0,
    in_series = 0,
    new = {},
    updated = {},
    removed = {},
    kept = {},
    skipped = {},
  }
  local ops = {}
  local function op(path, from, count, lines)
    ops[path] = ops[path] or {}
    -- Leave separator blanks outside replacements. New children and
    -- top-level additions may both be inserted just before those blanks.
    while
      count > 0
      and #lines > 0
      and not files[path][from + count - 1]:find('%S')
      and lines[#lines] == files[path][from + count - 1]
    do
      table.remove(lines)
      count = count - 1
    end
    if count == 0 then
      for _, previous in ipairs(ops[path]) do
        -- A deletion includes the trailing blanks. Place an insertion
        -- in those blanks immediately after the deleted span instead.
        if previous.from < from and from < previous.from + previous.count and #previous.lines == 0 then
          from = previous.from + previous.count
        end
        if previous.count == 0 and previous.from == from then
          vim.list_extend(previous.lines, lines)
          return
        end
      end
    end
    table.insert(ops[path], { from = from, count = count, lines = lines })
  end

  local ids = {}
  local paths = vim.tbl_keys(files)
  table.sort(paths)
  for _, path in ipairs(paths) do
    for id, heading in pairs(M.index(files[path])) do
      ids[id] = ids[id] or { path = path, heading = heading }
    end
  end

  for _, calendar in ipairs(calendars) do
    files[calendar.file] = files[calendar.file] or {}
    local entry_opts =
      { calendar_id = calendar.id, calendar_zone = calendar.zone, keywords = opts.keywords, series = calendar.series }
    local events = {}
    local function existing(id)
      local found = ids[id .. '/' .. calendar.id]
      if not found then
        return
      end
      local lines = files[found.path]
      local props = outline.properties(lines, found.heading)
      props.nested = not props.ICAL_RRULE
        and not props.ICAL_RDATE
        and not find_time((own_lines(lines, found.heading)))
        and #outline.children(lines, found.heading) > 0
      return props
    end
    local cancelled, received = {}, {}
    for _, event in ipairs(calendar.events) do
      received[event.id] = true
      if event.status == 'cancelled' then
        cancelled[event.id] = true
      elseif calendar.series and (type(event.recurrence) ~= 'table' or #event.recurrence == 0) then
        local old = existing(event.id)
        if old and (old.ICAL_RRULE or old.ICAL_RDATE or old.ICAL_OVERRIDES) then
          cancelled[event.id] = true
        end
      end
      if
        event.status == 'cancelled'
        or ids[event.id .. '/' .. calendar.id]
        or (event.recurringEventId and ids[event.recurringEventId .. '/' .. calendar.id] and calendar.series)
        or Series.in_window(calendar, M.times(event, calendar.zone), event)
      then
        local copy = vim.tbl_extend('force', {}, event)
        copy.fields, copy.exception_only = nil, nil
        table.insert(events, copy)
      end
    end
    if calendar.series then
      -- A cancelled master can arrive with just its id. Remove only
      -- linked Google-managed children under the usual deletion rules.
      if next(cancelled) then
        for key, item in pairs(ids) do
          local child, cal = key:match('^([^/]+)/(.+)$')
          if cal == calendar.id and not received[child] then
            local props = outline.properties(files[item.path], item.heading)
            if cancelled[props.GCAL_SERIES_ID] then
              table.insert(events, { id = child, status = 'cancelled', recurringEventId = props.GCAL_SERIES_ID })
            end
          end
        end
      end
      events = Series.prepare(calendar, events, existing, M.parse_time, report.skipped, cancelled)
    end
    table.sort(events, function(a, b)
      local sa, sb = start_of(a), start_of(b)
      if sa ~= sb then
        return sa < sb
      end
      return tostring(a.id) < tostring(b.id)
    end)

    local top = {} -- new entries for the end of the calendar's file
    local series = {} -- new occurrences by series id
    local series_order = {}
    local new_masters = {}

    for _, event in ipairs(events) do
      if not event.exception_only then
        report.fetched = report.fetched + 1
      end
      local found = ids[('%s/%s'):format(event.id, calendar.id)]
      local series_id = str(event.recurringEventId)
      local parent = series_id and ids[('%s/%s'):format(series_id, calendar.id)]
      local label = M.title(event)
      local times = M.times(event, calendar.zone)
      if times then
        label = ('%s %s'):format(label, (M.timestamp(times)))
      end

      if event.status == 'cancelled' then
        if found then
          local lines = files[found.path]
          local own = own_lines(lines, found.heading)
          local name = (outline.parts(lines[found.heading], opts.keywords))
          local managed = M.get_property(own, 'org-gcal-managed')
          local retained = calendar.series and M.get_property(own, 'ICAL_STATUS') == 'CANCELLED'
          if
            opts.remove_cancelled ~= false
            and managed == 'gcal'
            and not retained
            and #outline.children(lines, found.heading) == 0
          then
            op(found.path, found.heading, outline.subtree_end(lines, found.heading) - found.heading + 1, {})
            table.insert(report.removed, name)
          else
            if calendar.series and managed == 'gcal' and opts.remove_cancelled ~= false and not retained then
              local count = #own
              M.set_property(own, 'ICAL_STATUS', 'CANCELLED')
              op(found.path, found.heading, count, own)
            end
            table.insert(report.kept, name)
          end
        end
      elseif
        not calendar.series
        and parent
        and (
          M.repeats((own_lines(files[parent.path], parent.heading)))
          or outline.properties(files[parent.path], parent.heading).ICAL_RRULE
        )
      then
        report.in_series = report.in_series + 1
      elseif found then
        local own, last = own_lines(files[found.path], found.heading)
        local new, changes
        if not event.exception_only then
          new, changes = M.update_entry(own, event, entry_opts)
        end
        if calendar.series then
          local props = outline.properties(own, 1)
          local fields = event.fields or {}
          if not event.exception_only and props.ICAL_STATUS == 'CANCELLED' then
            fields.ICAL_STATUS = false
          end
          if
            not event.exception_only
            and not series_id
            and (props.ICAL_RRULE or props.ICAL_RDATE or event.recurrence)
          then
            if cancelled[event.id] then
              fields.ICAL_CANCELLED, fields.ICAL_OVERRIDES = false, false
            end
            for _, key in ipairs({ 'ICAL_RRULE', 'ICAL_EXDATE', 'ICAL_RDATE' }) do
              if fields[key] == nil then
                fields[key] = false
              end
            end
          end
          for _, key in ipairs(vim.fn.sort(vim.tbl_keys(fields))) do
            local value = fields[key] or nil
            if props[key] ~= value then
              new, changes = new or vim.list_slice(own), changes or {}
              M.set_property(new, key, value)
              table.insert(changes, key:lower())
            end
          end
        end
        if not new then
          report.unchanged = report.unchanged + 1
        else
          op(found.path, found.heading, last - found.heading + 1, new)
          if #changes > 0 then
            table.insert(report.updated, ('%s: %s'):format(label, table.concat(changes, ', ')))
          else
            report.refreshed = report.refreshed + 1
          end
        end
      elseif not times then
        table.insert(report.skipped, label .. ' (no start time)')
      elseif calendar.series and event.fields and not series_id then
        new_masters[event.id] = event
        if not series[event.id] then
          series[event.id] = { events = {} }
          table.insert(series_order, event.id)
        end
        table.insert(report.new, label)
      elseif series_id then
        if not series[series_id] then
          series[series_id] = { parent = parent, events = {} }
          table.insert(series_order, series_id)
        end
        table.insert(series[series_id].events, event)
        table.insert(report.new, label)
      else
        vim.list_extend(top, M.new_entry(event, entry_opts))
        table.insert(report.new, label)
      end
    end

    for _, series_id in ipairs(series_order) do
      local group = series[series_id]
      if group.parent then
        -- Below the occurrences already there
        local lines = files[group.parent.path]
        local level = outline.level(lines[group.parent.heading])
        local block = {}
        for _, event in ipairs(group.events) do
          vim.list_extend(block, M.new_entry(event, vim.tbl_extend('force', entry_opts, { level = level + 1 })))
        end
        op(group.parent.path, outline.subtree_text_end(lines, group.parent.heading) + 1, 0, block)
      else
        local master = new_masters[series_id]
        vim.list_extend(top, master and M.new_entry(master, entry_opts) or M.series_entry(group.events[1], entry_opts))
        for _, event in ipairs(group.events) do
          vim.list_extend(top, M.new_entry(event, vim.tbl_extend('force', entry_opts, { level = 2 })))
        end
      end
    end

    if #top > 0 then
      local lines = files[calendar.file]
      local at = #lines
      while at > 0 and not lines[at]:find('%S') do
        at = at - 1
      end
      op(calendar.file, at + 1, 0, top)
    end
  end
  return ops, report
end

--- Apply the edits of one file to a list of lines (last edit first, so the
--- line numbers of the others stay true).
---@return string[]
function M.edit(lines, file_ops)
  local out = vim.list_slice(lines)
  local sorted = vim.list_slice(file_ops)
  table.sort(sorted, function(a, b)
    if a.from ~= b.from then
      return a.from > b.from
    end
    return a.count > b.count
  end)
  for _, o in ipairs(sorted) do
    for _ = 1, o.count do
      table.remove(out, o.from)
    end
    for i, line in ipairs(o.lines) do
      table.insert(out, o.from + i - 1, line)
    end
  end
  return out
end

--- Write the edits of one file through its buffer. The file is saved unless
--- the buffer had unsaved changes before.
---@param path string
---@param file_ops table[]
---@param planned string[] the lines the edits were worked out on
---@param stamp? string disk identity at planning time
---@return boolean | nil, string | nil
function M.apply(path, file_ops, planned, stamp)
  local ok, err = pcall(function()
    -- Keep the buffer loaded so agenda links and existing marks survive.
    vim.fn.bufload(vim.fn.bufadd(path))
    Edit.run(path, function(buf)
      local sorted = vim.list_slice(file_ops)
      table.sort(sorted, function(a, b)
        if a.from ~= b.from then
          return a.from > b.from
        end
        return a.count > b.count
      end)
      local empty = #planned == 0
      for _, o in ipairs(sorted) do
        if empty then
          vim.api.nvim_buf_set_lines(buf, 0, -1, true, o.lines)
          empty = false
        else
          vim.api.nvim_buf_set_lines(buf, o.from - 1, o.from - 1 + o.count, true, o.lines)
        end
      end
    end, { planned = planned, stamp = stamp }):wait()
  end)
  if not ok then
    return nil, tostring(err)
  end
  return true
end

--- Fetch the events of every configured calendar and bring the org files
--- up to date.
---@param opts { request: (fun(url: string): table | nil, string | nil), api: string, calendars: table<string, string>, files: string[], now?: number, days_back?: integer, days_ahead?: integer, dry_run?: boolean, remove_cancelled?: boolean, keywords?: table<string, boolean>, urlencode: fun(s: string): string }
---@return OrgGcalFetchReport | nil, string | nil
function M.run(opts)
  local ids = vim.tbl_keys(opts.calendars or {})
  table.sort(ids)
  if #ids == 0 then
    return nil, 'no calendar to fetch: set gcal = { files = { ["calendar id"] = "file.org" } } in the setup call'
  end
  local now = opts.now or os.time()
  local calendars = {}
  for _, id in ipairs(ids) do
    local calendar, err = Sync.list(opts, id, now, M.format_time)
    if not calendar then return nil, ('%s: %s'):format(id, err) end
    table.insert(calendars, calendar)
  end

  local files, stamps = {}, {}
  local function include(path)
    if not files[path] then
      local snapshot = Edit.snapshot(path)
      files[path], stamps[path] = snapshot.planned, snapshot.stamp
    end
  end
  for _, path in ipairs(opts.files or {}) do
    include(vim.fs.normalize(path))
  end
  for _, calendar in ipairs(calendars) do
    include(calendar.file)
  end

  local ops, report = M.plan(files, calendars, { remove_cancelled = opts.remove_cancelled, keywords = opts.keywords })
  report.errors = {}
  report.incremental, report.reset = {}, {}
  for _, calendar in ipairs(calendars) do
    if calendar.incremental then table.insert(report.incremental, calendar.id) end
    if calendar.reset then table.insert(report.reset, calendar.id) end
  end
  report.dry_run = opts.dry_run or false
  if not opts.dry_run then
    local paths = vim.tbl_keys(ops)
    table.sort(paths)
    for _, path in ipairs(paths) do
      local ok, err = M.apply(path, ops[path], files[path], stamps[path])
      if not ok then
        table.insert(report.errors, err)
      end
    end
    -- A dirty buffer may be abandoned even if planning found no edits
    -- (e.g. replaying a previous fetch). Never acknowledge unsaved events.
    if opts.incremental and #report.errors == 0 and #report.skipped == 0 then
      for path in pairs(files) do
        local buf = vim.fn.bufnr(path)
        if buf > 0 and vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified and
          (ops[path] or vim.tbl_contains(vim.tbl_values(opts.calendars), path) or next(M.index(files[path]))) then
          report.deferred = true
          break
        end
      end
      if not report.deferred then
        for _, calendar in ipairs(calendars) do
          local ok, err = Sync.commit(calendar)
          if not ok then table.insert(report.errors, calendar.id .. ': ' .. err) end
        end
      end
    end
  end
  return report
end

return M
