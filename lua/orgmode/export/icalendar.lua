-- iCalendar export (Emacs: ox-icalendar).
--
-- Every entry gives the calendar its dates: an event per active timestamp
-- in its heading or text, an event for a deadline or a scheduled date when
-- the settings ask for one, and a task (VTODO) for a TODO entry when tasks
-- are included. The text of the entry is the description, written as the
-- plain text exporter writes it.
--
-- Times are written as they stand in the file ("floating"); the calendar
-- names the time zone they are meant in (X-WR-TIMEZONE). An entry with a
-- TIMEZONE property has its times marked with that zone (TZID).
local Ox = require('orgmode.export.ox')
local Parse = require('orgmode.export.parse')
local Ascii = require('orgmode.export.ascii')

local Repeat = require('orgmode.calendar.recurrence')
local M = {}

---The settings and their defaults, those of Emacs. Each can be set in the
---configuration as `org_icalendar_<name>`.
M.defaults = {
  include_todo = false, -- false, true (open tasks), 'all', or a list of keywords
  use_deadline = { 'event-if-not-todo', 'todo-due' },
  use_scheduled = { 'todo-start' },
  with_timestamps = 'active', -- 'active', 'inactive', true (both), false
  include_body = true, -- true, false, or the most characters to take
  categories = { 'local-tags', 'category' },
  alarm_time = 0, -- minutes before a timed event; 0: no alarm
  exclude_tags = {},
  timezone = nil, -- the zone of the calendar; nil: that of the machine
  scheduled_summary_prefix = 'S: ',
  deadline_summary_prefix = 'DL: ',
  todo_unscheduled_start = 'recurring-deadline-warning',
  combined_name = 'OrgMode',
  combined_description = '',
  combined_agenda_file = '~/org.ics',
}

---The settings in force: the defaults, the configuration, then OVERRIDES.
---@param overrides? table
---@return table
function M.settings(overrides)
  local out = vim.deepcopy(M.defaults)
  local ok, config = pcall(require, 'orgmode.config')
  if ok then
    for name in pairs(M.defaults) do
      local value = config['org_icalendar_' .. name]
      if value ~= nil then
        out[name] = value
      end
    end
    out.timezone = out.timezone or config.org_icalendar_timezone
  end
  for name, value in pairs(overrides or {}) do
    out[name] = value
  end
  return out
end

-- Text -----------------------------------------------------------------------

---A value as iCalendar wants it: `\`, `,` and `;` escaped, line ends as `\n`.
---@param text string|nil
---@return string|nil
function M.cleanup(text)
  if not text then
    return nil
  end
  text = text:gsub('[\\,;]', '\\%0')
  text = text:gsub('[ \t]*\n', '\\n')
  return text
end

---Lines of at most 75 characters; what is cut off goes on with a blank in
---front.
---@param text string
---@return string
function M.fold(text)
  local out = {}
  for _, line in ipairs(vim.split(text, '\n', { plain = true })) do
    local chars = {}
    for char in line:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
      table.insert(chars, char)
    end
    if #chars <= 75 then
      table.insert(out, line)
    else
      table.insert(out, table.concat(chars, '', 1, 75))
      local at = 76
      while at <= #chars do
        table.insert(out, ' ' .. table.concat(chars, '', at, math.min(at + 73, #chars)))
        at = at + 74
      end
    end
  end
  return table.concat(out, '\n')
end

-- Timestamps -----------------------------------------------------------------

local function read_stamp(text)
  local year, month, day, rest = text:match('^[<%[](%d%d%d%d)%-(%d%d)%-(%d%d)([^>%]]*)[>%]]$')
  if not year then
    return nil
  end
  local stamp = { year = tonumber(year), month = tonumber(month), day = tonumber(day) }
  local h1, m1, h2, m2 = rest:match('(%d%d?):(%d%d)%-(%d%d?):(%d%d)')
  if h1 then
    stamp.hour, stamp.min, stamp.end_hour, stamp.end_min = tonumber(h1), tonumber(m1), tonumber(h2), tonumber(m2)
  else
    local hour, min = rest:match('(%d%d?):(%d%d)')
    if hour then
      stamp.hour, stamp.min = tonumber(hour), tonumber(min)
    end
  end
  local mark, value, unit = rest:match('%s([.+]?%+)(%d+)([hdwmy])')
  if mark then
    stamp.repeater = { type = mark, value = tonumber(value), unit = unit }
  end
  local warning, warning_unit = rest:match('%s%-%-?(%d+)([hdwmy])')
  if warning then
    stamp.warning = { value = tonumber(warning), unit = warning_unit }
  end
  return stamp
end

---A timestamp as its parts. Nil for what is not a date (a diary entry).
---@param raw string `<2030-03-05 Tue 10:00-11:30 +1w>`, `<a>--<b>`, also in brackets
---@return { active: boolean, first: table, last: table, timed: boolean, repeater?: table, warning?: table, raw: string }|nil
function M.timestamp(raw)
  raw = vim.trim(raw)
  local left, right = raw:match('^([<%[][^>%]]*[>%]])%-%-([<%[][^>%]]*[>%]])$')
  local start = read_stamp(left or raw)
  if not start then
    return nil
  end
  local first = { year = start.year, month = start.month, day = start.day, hour = start.hour, min = start.min }
  local last
  if right then
    local stop = read_stamp(right)
    if not stop then
      return nil
    end
    last = { year = stop.year, month = stop.month, day = stop.day, hour = stop.hour, min = stop.min }
  elseif start.end_hour then
    last = { year = start.year, month = start.month, day = start.day, hour = start.end_hour, min = start.end_min }
  else
    last = vim.deepcopy(first)
  end
  return {
    active = raw:sub(1, 1) == '<',
    first = first,
    last = last,
    timed = first.hour ~= nil,
    repeater = start.repeater,
    warning = start.warning,
    raw = raw,
  }
end

local function same(a, b)
  return a.year == b.year and a.month == b.month and a.day == b.day and a.hour == b.hour and a.min == b.min
end

---A line for a date: `DTSTART:20300305T100000`. For the end of a date
---without one, two hours are added to a time and a day to a day, as in
---Emacs; the end of days is the day after the last, as iCalendar counts.
---@param stamp table from M.timestamp
---@param keyword string
---@param is_end? boolean
---@param zone? string `UTC` or a zone name, for an entry with a zone of its own
---@return string
function M.convert(stamp, keyword, is_end, zone)
  local from = is_end and stamp.last or stamp.first
  local fields = { year = from.year, month = from.month, day = from.day, hour = 0, min = 0, sec = 0 }
  if stamp.timed then
    fields.hour, fields.min = from.hour or 0, from.min or 0
    if is_end and same(stamp.first, stamp.last) then
      fields.hour = fields.hour + 2
    end
  elseif is_end then
    fields.day = fields.day + 1
  end
  if not stamp.timed then
    -- noon keeps the day whatever the daylight saving of the machine does
    fields.hour = 12
    return keyword .. os.date(';VALUE=DATE:%Y%m%d', os.time(fields))
  end
  local time = os.time(fields)
  if zone == 'UTC' then
    return keyword .. os.date('!:%Y%m%dT%H%M%SZ', time)
  elseif zone and zone ~= '' then
    return keyword .. ';TZID=' .. zone .. os.date(':%Y%m%dT%H%M%S', time)
  end
  return keyword .. os.date(':%Y%m%dT%H%M%S', time)
end

local frequencies = { h = 'HOURLY', d = 'DAILY', w = 'WEEKLY', m = 'MONTHLY', y = 'YEARLY' }

local function rrule(repeater)
  return ('RRULE:FREQ=%s;INTERVAL=%d'):format(frequencies[repeater.unit], repeater.value)
end

---A timestamp moved back by a number of days.
local function days_before(stamp, days)
  local moved = vim.deepcopy(stamp)
  for _, part in ipairs({ moved.first, moved.last }) do
    local shifted = os.date('*t', os.time({ year = part.year, month = part.month, day = part.day - days, hour = 12 }))
    part.year, part.month, part.day = shifted.year, shifted.month, shifted.day
  end
  return moved
end

-- Entries --------------------------------------------------------------------

local function has(list, value)
  return type(list) == 'table' and vim.tbl_contains(list, value)
end

---The planning dates of an entry.
---@return table|nil scheduled, table|nil deadline
local function planning(headline)
  for _, element in ipairs(headline.section or {}) do
    if element.type == 'planning' then
      local scheduled = element.value:match('SCHEDULED:%s*(<[^>]+>)')
      local deadline = element.value:match('DEADLINE:%s*(<[^>]+>)')
      return scheduled and M.timestamp(scheduled) or nil, deadline and M.timestamp(deadline) or nil
    end
  end
  return nil, nil
end

---A property of the entry, or of an entry above it.
local function inherited(headline, name)
  local node = headline
  while node and node.type == 'headline' do
    local value = node.properties and node.properties[name]
    if value and value ~= '' then
      return value
    end
    node = node.parent
  end
  return nil
end

---A name for the entry that stays the same from one export to the next:
---its ID, else one made from the file and the headings down to it.
function M.uid(headline, info)
  local id = headline.properties and headline.properties.ID
  if id and id ~= '' then
    return id
  end
  local path = {}
  local node = headline
  while node and node.type == 'headline' do
    table.insert(path, 1, node.raw_title or '')
    node = node.parent
  end
  local file = info.filename and vim.fn.fnamemodify(info.filename, ':t') or ''
  local hash = vim.fn.sha256(file .. '\n' .. table.concat(path, '\n'))
  return ('%s-%s-%s-%s-%s'):format(hash:sub(1, 8), hash:sub(9, 12), hash:sub(13, 16), hash:sub(17, 20), hash:sub(21, 32))
end

local function categories(headline, info, settings)
  local out, seen = {}, {}
  local function add(value)
    if value and value ~= '' and not seen[value] then
      seen[value] = true
      table.insert(out, value)
    end
  end
  for _, kind in ipairs(settings.categories) do
    if kind == 'category' then
      add(inherited(headline, 'CATEGORY') or info.keywords.CATEGORY or (info.filename and vim.fn.fnamemodify(info.filename, ':t:r')) or '')
    elseif kind == 'todo-state' then
      add(headline.todo)
    elseif kind == 'local-tags' then
      for _, tag in ipairs(headline.tags or {}) do
        add(tag)
      end
    elseif kind == 'all-tags' then
      local chain = {}
      local node = headline
      while node and node.type == 'headline' do
        table.insert(chain, 1, node)
        node = node.parent
      end
      for tag in (info.keywords.FILETAGS or ''):gmatch('[^:%s]+') do
        add(tag)
      end
      for _, above in ipairs(chain) do
        for _, tag in ipairs(above.tags or {}) do
          add(tag)
        end
      end
    end
  end
  return table.concat(out, ',')
end

local function char_code(value, default)
  if type(value) == 'number' then
    return value
  end
  if type(value) == 'string' and value ~= '' then
    return tonumber(value) or value:byte()
  end
  return default
end

---The priority of a task, 1 (highest) to 9.
local function priority(headline)
  local ok, config = pcall(require, 'orgmode.config')
  local highest = char_code(ok and config.org_priority_highest, 65)
  local lowest = char_code(ok and config.org_priority_lowest, 67)
  local default = char_code(ok and config.org_priority_default, 66)
  local own = char_code(headline.priority, default)
  if lowest == highest then
    return 5
  end
  return math.floor(9 - 8 * (lowest - own) / (lowest - highest))
end

local function alarm(headline, stamp, summary, settings)
  local own = tonumber(headline.properties and headline.properties.APPT_WARNTIME or '')
  local minutes = (own and own > 0) and own or settings.alarm_time
  if not stamp.timed or not minutes or minutes <= 0 then
    return nil
  end
  return ('BEGIN:VALARM\nACTION:DISPLAY\nDESCRIPTION:%s\nTRIGGER:-P0DT0H%dM0S\nEND:VALARM'):format(summary, minutes)
end

local function nonblank(text)
  return text ~= nil and text:match('%S') ~= nil
end

local function calendar_fields(lines, entry, rule)
  local props = entry.properties
  if props.ICAL_RECURRENCE_ID then
    vim.list_extend(lines, Repeat.lines('RECURRENCE-ID', props.ICAL_RECURRENCE_ID, entry.zone))
    return
  end
  if props.ICAL_RRULE then
    table.insert(lines, 'RRULE:' .. props.ICAL_RRULE)
  elseif rule then
    table.insert(lines, rule)
  end
  local excluded = Repeat.values(props.ICAL_EXDATE)
  for value in pairs(Repeat.values(props.ICAL_CANCELLED)) do excluded[value] = true end
  vim.list_extend(lines, Repeat.lines('EXDATE', Repeat.join(excluded), entry.zone))
  vim.list_extend(lines, Repeat.lines('RDATE', props.ICAL_RDATE, entry.zone))
end

local function vevent(headline, stamp, uid, summary, entry, settings)
  local lines = {
    'BEGIN:VEVENT',
    entry.dtstamp,
    'UID:' .. (entry.properties.ICAL_UID or uid),
    M.convert(stamp, 'DTSTART', false, entry.zone),
    M.convert(stamp, 'DTEND', true, entry.zone),
  }
  calendar_fields(lines, entry, stamp.repeater and stamp.repeater.value > 0 and rrule(stamp.repeater))
  if entry.properties.ICAL_STATUS then table.insert(lines, 'STATUS:' .. entry.properties.ICAL_STATUS) end
  table.insert(lines, 'SUMMARY:' .. summary)
  if nonblank(entry.location) then
    table.insert(lines, 'LOCATION:' .. entry.location)
  end
  if nonblank(entry.class) then
    table.insert(lines, 'CLASS:' .. entry.class)
  end
  if nonblank(entry.description) then
    table.insert(lines, 'DESCRIPTION:' .. entry.description)
  end
  table.insert(lines, 'CATEGORIES:' .. entry.categories)
  table.insert(lines, alarm(headline, stamp, summary, settings))
  table.insert(lines, 'END:VEVENT')
  return table.concat(lines, '\n')
end

local function vtodo(headline, uid, entry, settings, scheduled, deadline)
  local start = has(settings.use_scheduled, 'todo-start') and scheduled or nil
  local due = has(settings.use_deadline, 'todo-due') and deadline or nil
  -- only `+` repeaters can be said in iCalendar
  local function repeats(stamp)
    return stamp ~= nil and stamp.repeater ~= nil and stamp.repeater.value > 0 and stamp.repeater.type == '+'
  end
  local start_repeats, due_repeats = repeats(start), repeats(due)
  local repeater = (start and start.repeater) or (due and due.repeater)
  local until_due = start_repeats and not due_repeats and due or nil
  local begins = start
  if not begins then
    local setting = settings.todo_unscheduled_start
    if setting == 'current-datetime' then
      local now = os.date('*t', entry.now)
      local part = { year = now.year, month = now.month, day = now.day, hour = now.hour, min = now.min }
      begins = { first = part, last = vim.deepcopy(part), timed = true }
    elseif due and (setting == 'deadline-warning' or (setting == 'recurring-deadline-warning' and due_repeats)) then
      local days = 14
      local ok, config = pcall(require, 'orgmode.config')
      if ok and tonumber(config.org_deadline_warning_days) then
        days = tonumber(config.org_deadline_warning_days)
      end
      if due.warning then
        local per = { h = 0, d = 1, w = 7, m = 30, y = 365 }
        days = due.warning.value * per[due.warning.unit]
      end
      begins = days_before(due, days)
    end
  end
  local props = entry.properties
  local lines = { 'BEGIN:VTODO', 'UID:' .. (props.ICAL_UID or ('TODO-' .. uid)), entry.dtstamp }
  if begins then
    table.insert(lines, M.convert(begins, 'DTSTART', false, entry.zone))
  end
  if due and not until_due then
    table.insert(lines, M.convert(due, 'DUE', false, entry.zone))
  end
  local different = due_repeats and repeater and (due.repeater.value ~= repeater.value or due.repeater.unit ~= repeater.unit)
  local generated_rule
  if props.ICAL_RRULE then
    -- Preserve imported COUNT, UNTIL and BY* constraints.
  elseif different then
    table.insert(entry.notes, ('%s: SCHEDULED and DEADLINE repeat differently; the task is written without a repeat'):format(headline.raw_title))
  elseif due_repeats and start and not start_repeats then
    table.insert(entry.notes, ('%s: DEADLINE repeats but SCHEDULED does not; the task is written without a repeat'):format(headline.raw_title))
  elseif start_repeats or due_repeats then
    local rule = rrule(repeater)
    if until_due then
      local last = until_due.first
      local time = os.time({ year = last.year, month = last.month, day = last.day, hour = last.hour or 0, min = last.min or 0, sec = 0 })
      if not begins.timed then
        rule = rule .. ';UNTIL=' .. os.date('%Y%m%d', os.time({ year = last.year, month = last.month, day = last.day, hour = 12 }))
      elseif not entry.zone then
        rule = rule .. ';UNTIL=' .. os.date('%Y%m%dT%H%M%S', time)
      else
        rule = rule .. ';UNTIL=' .. os.date('!%Y%m%dT%H%M%SZ', time)
      end
    end
    generated_rule = rule
  end
  calendar_fields(lines, entry, generated_rule)
  table.insert(lines, 'SUMMARY:' .. entry.summary)
  if nonblank(entry.location) then
    table.insert(lines, 'LOCATION:' .. entry.location)
  end
  if nonblank(entry.class) then
    table.insert(lines, 'CLASS:' .. entry.class)
  end
  if nonblank(entry.description) then
    table.insert(lines, 'DESCRIPTION:' .. entry.description)
  end
  table.insert(lines, 'CATEGORIES:' .. entry.categories)
  table.insert(lines, 'SEQUENCE:1')
  local original = tonumber(props.ICAL_PRIORITY)
  local mapped = original and original > 0 and (original < 5 and 'A' or original == 5 and 'B' or 'C') or nil
  local current = char_code(headline.priority)
  local level = original and current == char_code(mapped) and original or priority(headline)
  table.insert(lines, ('PRIORITY:%d'):format(level))
  local status = headline.done and (props.ICAL_STATUS == 'CANCELLED' and 'CANCELLED' or 'COMPLETED')
    or (props.ICAL_STATUS == 'IN-PROCESS' and 'IN-PROCESS' or 'NEEDS-ACTION')
  table.insert(lines, 'STATUS:' .. status)
  if props.ICAL_COMPLETED and status == 'COMPLETED' then table.insert(lines, 'COMPLETED:' .. props.ICAL_COMPLETED) end
  if props.ICAL_PERCENT then table.insert(lines, 'PERCENT-COMPLETE:' .. props.ICAL_PERCENT) end
  table.insert(lines, 'END:VTODO')
  return table.concat(lines, '\n')
end

local function wants_timestamp(setting, active)
  if setting == true then
    return true
  elseif setting == 'active' then
    return active
  elseif setting == 'inactive' then
    return not active
  end
  return false
end

---The components of one entry.
---@return string[]
local function entry_components(headline, info, settings, shared)
  local out = {}
  local properties = headline.properties or {}
  local uid = M.uid(headline, info)
  local ctx = { notes = false }
  local summary = M.cleanup(properties.SUMMARY or (Ascii.objects(headline.title, info, ctx):gsub('\n', ' ')))
  local description = properties.DESCRIPTION
  if not description and settings.include_body then
    local body = Ascii.section_plain(headline, info)
    if body and body:match('%S') then
      body = vim.trim(body)
      if type(settings.include_body) == 'number' then
        body = vim.fn.strcharpart(body, 0, settings.include_body)
      end
      description = body
    end
  end
  local zone = properties.TIMEZONE
  if zone and vim.trim(zone) == '' then
    zone = nil
  end
  local entry = {
    properties = properties,
    summary = summary,
    location = M.cleanup(properties.LOCATION),
    class = M.cleanup(properties.CLASS),
    description = M.cleanup(description),
    categories = categories(headline, info, settings),
    zone = zone and vim.trim(zone) or nil,
    dtstamp = shared.dtstamp,
    now = shared.now,
    notes = shared.notes,
  }
  local scheduled, deadline = planning(headline)
  local kind = headline.todo and (headline.done and 'done' or 'todo') or 'none'
  -- A calendar UID and its exceptions belong to one component. Extra
  -- timestamps in notes and optional planning events get their own UIDs.
  local ordinary = vim.tbl_extend('force', entry, { properties = {} })
  local function as_event(use)
    if kind == 'todo' then
      return has(use, 'event-if-todo-not-done') or has(use, 'event-if-todo')
    elseif kind == 'done' then
      return has(use, 'event-if-todo')
    end
    return has(use, 'event-if-not-todo')
  end
  if deadline and as_event(settings.use_deadline) then
    table.insert(out, vevent(headline, deadline, 'DL-' .. uid, M.cleanup(settings.deadline_summary_prefix) .. summary, ordinary, settings))
  end
  if scheduled and as_event(settings.use_scheduled) then
    table.insert(out, vevent(headline, scheduled, 'SC-' .. uid, M.cleanup(settings.scheduled_summary_prefix) .. summary, ordinary, settings))
  end
  local counter = 0
  local primary = not headline.todo
  Ox.walk(headline, function(node)
    if node.type == 'timestamp' and wants_timestamp(settings.with_timestamps, node.active) then
      local stamp = M.timestamp(node.value)
      if stamp then
        counter = counter + 1
        local component = primary and node.active and entry or ordinary
        if node.active then primary = false end
        table.insert(out, vevent(headline, stamp, ('TS%d-%s'):format(counter, uid), summary, component, settings))
      end
    end
  end)
  local include = settings.include_todo
  local task = false
  if headline.todo then
    if include == 'all' then
      task = true
    elseif include == true or include == 'unblocked' then
      task = not headline.done
    elseif type(include) == 'table' then
      task = vim.tbl_contains(include, headline.todo)
    end
  end
  if task then
    table.insert(out, vtodo(headline, uid, entry, settings, scheduled, deadline))
  end
  return out
end

---The events and tasks of a file, without the calendar around them.
---@param lines string[]
---@param opts? { filename?: string, settings?: table, now?: integer, todo_keywords?: table }
---@return string text, table info, string[] notes
function M.body(lines, opts)
  opts = opts or {}
  local settings = M.settings(opts.settings)
  local doc, info = Ox.prepare(lines, {
    filename = opts.filename,
    todo_keywords = opts.todo_keywords,
    backend = 'ascii',
    exclude_tags = settings.exclude_tags,
  })
  info.filename = info.filename or opts.filename
  local now = opts.now or os.time()
  local shared = { now = now, dtstamp = os.date('!DTSTAMP:%Y%m%dT%H%M%SZ', now), notes = {} }
  local out = {}
  local function visit(node)
    for _, child in ipairs(node.children or {}) do
      if child.type == 'headline' then
        vim.list_extend(out, entry_components(child, info, settings, shared))
        visit(child)
      end
    end
  end
  visit(doc)
  return table.concat(out, '\n'), info, shared.notes
end

---A calendar around components.
---@param name string
---@param owner string
---@param zone string
---@param description string
---@param contents string
---@return string
function M.calendar(name, owner, zone, description, contents)
  local head = ('BEGIN:VCALENDAR\nVERSION:2.0\nX-WR-CALNAME:%s\nPRODID:-//%s//orgplus for Neovim//EN\nX-WR-TIMEZONE:%s\nX-WR-CALDESC:%s\nCALSCALE:GREGORIAN\n'):format(
    M.cleanup(name),
    M.cleanup(owner),
    M.cleanup(zone),
    M.cleanup(description)
  )
  return M.fold(head .. (contents ~= '' and (contents .. '\n') or '') .. 'END:VCALENDAR') .. '\n'
end

---The zone the calendar's times are meant in.
function M.zone(settings)
  if settings.timezone and settings.timezone ~= '' then
    return settings.timezone
  end
  local ok, tz = pcall(require, 'orgmode.objects.tz')
  if ok and type(tz.system) == 'function' then
    local found, name = pcall(tz.system)
    if found and type(name) == 'string' and name ~= '' then
      return name
    end
  end
  return os.date('%Z')
end

---A whole calendar for one file.
---@param lines string[]
---@param opts? { filename?: string, settings?: table, now?: integer, body_only?: boolean }
---@return string text, table info, string[] notes
function M.export(lines, opts)
  opts = opts or {}
  local body, info, notes = M.body(lines, opts)
  if opts.body_only then
    return body ~= '' and (M.fold(body) .. '\n') or '', info, notes
  end
  local settings = M.settings(opts.settings)
  local name = opts.filename and vim.fn.fnamemodify(opts.filename, ':t:r') or ''
  local owner = info.options.author and info.keywords.AUTHOR or ''
  local title = info.keywords.TITLE and Ascii.objects(Parse.inline(info.keywords.TITLE), info, { notes = false }) or ''
  return M.calendar(name, owner, M.zone(settings), title, body), info, notes
end

---One calendar for several files.
---@param files string[] paths
---@param opts? { settings?: table, now?: integer }
---@return string text, string[] notes
function M.combine(files, opts)
  opts = opts or {}
  local settings = M.settings(opts.settings)
  local parts, notes = {}, {}
  for _, path in ipairs(files) do
    local ok, lines = pcall(vim.fn.readfile, path)
    if ok then
      local body, _, found = M.body(lines, { filename = path, settings = opts.settings, now = opts.now, todo_keywords = opts.todo_keywords })
      if body ~= '' then
        table.insert(parts, body)
      end
      vim.list_extend(notes, found)
    else
      table.insert(notes, ('%s could not be read'):format(path))
    end
  end
  return M.calendar(settings.combined_name, '', M.zone(settings), settings.combined_description, table.concat(parts, '\n')), notes
end

---Keep the Emacs-style text view, but use RFC 5545 octet limits and
---CRLF on disk. Some calendar readers reject empty optional fields.
function M.for_file(text)
  local out = {}
  for _, line in ipairs(vim.split(text:gsub('\r\n', '\n'), '\n', { plain = true })) do
    if line ~= 'CATEGORIES:' and line ~= 'X-WR-CALNAME:' and line ~= 'X-WR-CALDESC:' then
      while #line > 75 do
        local at = 76
        while at > 1 and line:byte(at) >= 128 and line:byte(at) < 192 do
          at = at - 1
        end
        if at < 3 then
          at = 76
        end
        table.insert(out, line:sub(1, at - 1))
        line = ' ' .. line:sub(at)
      end
      table.insert(out, line)
    end
  end
  return table.concat(out, '\r\n')
end

return M
