-- Capture templates for zoned events: prompt for a title, a zone and a time
-- written in that zone, and produce an entry with a TIMEZONE property.
local tz = require('orgmode.objects.tz')

local M = {}

M.config = {
  -- Offered first when completing a zone name; any valid zone can be typed.
  zones = { 'US/Central', 'US/Eastern', 'US/Pacific', 'Europe/London', 'Europe/Lisbon', 'Europe/Paris', 'UTC' },
  -- Written as :calendar-id: when set (the Google calendar the entry belongs to).
  calendar_id = nil,
  -- Pick the start date in the calendar window (as the date commands do).
  -- When false, the date is typed instead ("fri 20:00", "12-05 20:00", ...).
  calendar = true,
}

local day_names = { [0] = 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat' }
local day_index = { sun = 0, mon = 1, tue = 2, wed = 3, thu = 4, fri = 5, sat = 6 }

local function days_in_month(y, m)
  return tz.days_from_civil(m == 12 and y + 1 or y, m == 12 and 1 or m + 1, 1) - tz.days_from_civil(y, m, 1)
end

local function valid_date(y, m, d)
  return m >= 1 and m <= 12 and d >= 1 and d <= days_in_month(y, m)
end

--- Parse `HH:MM` (or `H:MM`).
---@return { hour: integer, min: integer } | nil
function M.parse_clock(text)
  local h, mi = vim.trim(text or ''):match('^(%d%d?):(%d%d)$')
  h, mi = tonumber(h), tonumber(mi)
  if not h or h > 23 or mi > 59 then
    return nil
  end
  return { hour = h, min = mi }
end

--- Parse what the user typed for "when". Accepted, always followed by HH:MM:
---   20:00                today
---   +3 20:00  +3d 20:00  in three days
---   tomorrow 20:00       (or `tom`)
---   fri 20:00            the next Friday, today included
---   12-05 20:00  12/5 20:00   that day this year, or next year if it has passed
---   2026-12-05 20:00
---@param text string
---@param today { year: integer, month: integer, day: integer }
---@return { year: integer, month: integer, day: integer, hour: integer, min: integer } | nil, string | nil
function M.parse_when(text, today)
  text = vim.trim(text or '')
  local date_part, clock_part = text:match('^(.-)%s*(%d%d?:%d%d)$')
  local clock = clock_part and M.parse_clock(clock_part)
  if not clock then
    return nil, 'expected a time as HH:MM'
  end
  date_part = vim.trim(date_part):lower()

  local base = tz.days_from_civil(today.year, today.month, today.day)
  local days
  if date_part == '' or date_part == 'today' then
    days = base
  elseif date_part == 'tomorrow' or date_part == 'tom' then
    days = base + 1
  elseif date_part:match('^%+%d+d?$') then
    days = base + tonumber(date_part:match('%d+'))
  elseif day_index[date_part:sub(1, 3)] and #date_part >= 3 and ('sunday monday tuesday wednesday thursday friday saturday'):find(date_part, 1, true) then
    days = base + (day_index[date_part:sub(1, 3)] - tz.weekday_from_days(base)) % 7
  else
    local y, m, d = date_part:match('^(%d%d%d%d)%-(%d%d?)%-(%d%d?)$')
    if not y then
      m, d = date_part:match('^(%d%d?)[-/](%d%d?)$')
    end
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    if not m then
      return nil, 'date not understood: ' .. date_part
    end
    if not y then
      y = today.year
      if valid_date(y, m, d) and tz.days_from_civil(y, m, d) < base then
        y = y + 1
      end
    end
    if not valid_date(y, m, d) then
      return nil, 'no such date: ' .. date_part
    end
    days = tz.days_from_civil(y, m, d)
  end

  local y, m, d = tz.civil_from_days(days)
  return { year = y, month = m, day = d, hour = clock.hour, min = clock.min }
end

--- `<2026-12-05 Sat 20:00>` or `<2026-12-05 Sat 20:00-22:00>`.
function M.format_timestamp(when, end_clock)
  local wday = tz.weekday_from_days(tz.days_from_civil(when.year, when.month, when.day))
  local text = ('<%04d-%02d-%02d %s %02d:%02d'):format(when.year, when.month, when.day, day_names[wday], when.hour, when.min)
  if end_clock then
    text = text .. ('-%02d:%02d'):format(end_clock.hour, end_clock.min)
  end
  return text .. '>'
end

--- Entry text for the given answers.
---@param answers { title: string, zone: string, zone_end?: string, when: table, end_clock?: table }
---@return string
function M.build(answers)
  local lines = {
    '* ' .. answers.title,
    '  SCHEDULED: ' .. M.format_timestamp(answers.when, answers.end_clock),
    '  :PROPERTIES:',
    '  :TIMEZONE: ' .. answers.zone,
  }
  if answers.zone_end and answers.zone_end ~= answers.zone then
    table.insert(lines, '  :TIMEZONE_END: ' .. answers.zone_end)
  end
  if M.config.calendar_id then
    table.insert(lines, '  :calendar-id: ' .. M.config.calendar_id)
    table.insert(lines, '  :org-gcal-managed: org')
  end
  table.insert(lines, '  :END:')
  return table.concat(lines, '\n')
end

--- Zone names for completion: the configured ones first, then everything
--- on the system matching what was typed.
function M.complete_zone(arg_lead)
  local out, seen = {}, {}
  local lead = (arg_lead or ''):lower()
  for _, name in ipairs(M.config.zones) do
    if name:lower():find(lead, 1, true) then
      table.insert(out, name)
      seen[name] = true
    end
  end
  if lead ~= '' then
    for _, path in ipairs(vim.fn.globpath(tz.zoneinfo_dir, '**', false, true)) do
      local name = path:sub(#tz.zoneinfo_dir + 2)
      if not seen[name] and name:match('^%u') and name:lower():find(lead, 1, true) and vim.fn.isdirectory(path) == 0 and tz.load(name) then
        table.insert(out, name)
      end
    end
  end
  return out
end

local last_zone

local function ask(prompt, default, completion)
  local opts = { prompt = prompt, default = default or '', cancelreturn = false }
  if completion then
    opts.completion = completion
  end
  local answer = vim.fn.input(opts)
  if answer == false or answer == vim.NIL then
    error('cancelled', 0)
  end
  return vim.trim(answer)
end

local function ask_until(prompt, default, completion, parse)
  local hint = ''
  for _ = 1, 3 do
    local answer = ask(hint .. prompt, default, completion)
    local value, err = parse(answer)
    if value then
      return value
    end
    hint = ('(%s) '):format(err or 'not understood')
  end
  error('cancelled', 0)
end

local function ask_zone(prompt, default)
  return ask_until(prompt, default, "customlist,v:lua.require'orgmode.capture.travel'.complete_zone", function(name)
    if tz.load(name) then
      return name
    end
    return nil, 'unknown zone'
  end)
end

local function ask_clock(prompt)
  return ask_until(prompt, '', nil, function(text)
    local clock = M.parse_clock(text)
    return clock, 'expected HH:MM'
  end)
end

--- Ask for the start, written in ZONE. Must run inside Promise.async.
local function ask_start(zone)
  if not M.config.calendar then
    local today = os.date('*t')
    return ask_until(('Start in %s (e.g. "fri 20:00", "12-05 20:00", "2027-12-05 20:00"): '):format(zone), '', nil, function(text)
      return M.parse_when(text, today)
    end)
  end
  local Calendar = require('orgmode.objects.calendar')
  local Date = require('orgmode.objects.date')
  local date = Calendar.new({ date = Date.today(), title = 'Start in ' .. zone }):open():await()
  if not date then
    error('cancelled', 0)
  end
  -- A time set in the calendar (`t`) is used as is; otherwise it is asked for.
  local clock = date.date_only and ask_clock(('Start time in %s (HH:MM): '):format(zone)) or date
  return { year = date.year, month = date.month, day = date.day, hour = clock.hour, min = clock.min }
end

--- Prompt for the pieces of an entry; the promise resolves to its text.
--- Called from a capture template as `%(return require('orgmode.capture.travel').entry('range'))`.
---@param kind 'single' | 'range' | 'flight'
---@return OrgPromise<string>
function M.entry(kind)
  return require('orgmode.utils.promise').async(function()
    return M._entry(kind)
  end)
end

function M._entry(kind)
  local ok, result = pcall(function()
    local title = ask('Title: ')
    if title == '' then
      error('cancelled', 0)
    end
    local zone = ask_zone(kind == 'flight' and 'Departure timezone: ' or 'Timezone: ', last_zone or tz.local_name())
    last_zone = zone
    local when = ask_start(zone)
    local answers = { title = title, zone = zone, when = when }
    if kind == 'flight' then
      answers.zone_end = ask_zone('Arrival timezone: ', zone)
    end
    if kind ~= 'single' then
      answers.end_clock = ask_clock(('End time in %s (HH:MM): '):format(answers.zone_end or zone))
    end
    return M.build(answers)
  end)
  if not ok then
    return '* (capture cancelled: ' .. tostring(result) .. ')'
  end
  -- The result is used as a substitution string by the template compiler
  return (result:gsub('%%', '%%%%'))
end

--- Templates for `org_capture_templates`.
---@param opts? { target?: string }
function M.templates(opts)
  opts = opts or {}
  local function template(description, kind)
    return {
      description = description,
      template = ("%%(return require('orgmode.capture.travel').entry('%s'))"):format(kind),
      target = opts.target,
    }
  end
  return {
    t = template('Travel event - single time', 'single'),
    T = template('Travel event - time range', 'range'),
    F = template('Flight - departure and arrival zones', 'flight'),
  }
end

return M
