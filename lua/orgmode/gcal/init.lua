-- Push entries to Google Calendar, keeping the on-disk format of Emacs
-- org-gcal: :calendar-id:, :entry-id: (event/calendar), :ETag:, :org-gcal-managed:.
local oauth = require('orgmode.gcal.oauth')
local payload = require('orgmode.gcal.payload')

local M = {}

M.api = 'https://www.googleapis.com/calendar/v3'

M.config = {
  credentials_file = vim.fn.stdpath('config') .. '/orgplus-gcal.json',
  token_file = vim.fn.stdpath('data') .. '/orgplus/gcal-token.json',
  -- Calendar used for entries without a :calendar-id: property.
  calendar_id = nil,
  transport = nil, -- defaults to curl; replaced in tests
  -- Calendars to fetch and the org file new events of each go to:
  -- { ['someone@example.com'] = '/path/gcal.org' }
  files = {},
  -- Events from this many days back to this many days ahead are fetched.
  fetch_days_back = 30,
  fetch_days_ahead = 90,
  recurring = 'nested', -- or 'series' for masters and exceptions
  incremental = false,
  sync_directory = vim.fn.stdpath('state') .. '/orgplus/gcal',
  -- Remove the entry of an event that was deleted on Google. Entries
  -- written in org (org-gcal-managed: org) are always kept.
  remove_cancelled = true,
}

local function transport()
  return M.config.transport or require('orgmode.gcal.http').request
end

local function ctx()
  return {
    credentials_file = M.config.credentials_file,
    token_file = M.config.token_file,
    transport = transport(),
  }
end

--- Split an :entry-id: value (`<event id>/<calendar id>`).
---@return string | nil event_id, string | nil calendar_id
function M.parse_entry_id(value)
  if not value then
    return nil, nil
  end
  local event_id, calendar_id = vim.trim(value):match('^([^/]+)/(.+)$')
  return event_id, calendar_id
end

--- Whether an event id names one occurrence of a repeating event
--- (`<series id>_20300304T150000Z`, or `_20300304` for a whole day).
---@param event_id string
---@return boolean
function M.is_instance_id(event_id)
  return event_id:match('_%d%d%d%d%d%d%d%dT%d%d%d%d%d%dZ$') ~= nil or event_id:match('_%d%d%d%d%d%d%d%d$') ~= nil
end

--- Text of the :org-gcal: drawer without its leading timestamp, as org-gcal
--- uses for the event description.
local function drawer_description(headline)
  local lines = headline:get_lines()
  local inside, out = false, {}
  for i = 2, #lines do
    local line = lines[i]
    if line:match('^%*+%s') then
      break
    end
    if not inside and line:match('^%s*:org%-gcal:%s*$') then
      inside = true
    elseif inside and line:match('^%s*:END:%s*$') then
      break
    elseif inside then
      table.insert(out, line)
    end
  end
  while out[1] and (out[1]:match('^%s*$') or out[1]:match('^%s*<%d%d%d%d%-%d%d%-%d%d.->%s*$')) do
    table.remove(out, 1)
  end
  while out[#out] and out[#out]:match('^%s*$') do
    table.remove(out)
  end
  return #out > 0 and table.concat(out, '\n') or nil
end

--- Describe a headline for the payload builder.
---@param headline table OrgHeadline
---@return OrgGcalEntry | nil, string | nil
function M.entry(headline)
  local date = headline:get_scheduled_date()
  if not date then
    -- org-gcal falls back to the timestamp in the :org-gcal: drawer
    for _, d in ipairs(headline:get_all_dates()) do
      if d.active and d:is_none() and not d.is_date_range_end then
        date = d
        break
      end
    end
  end
  if not date then
    return nil, 'entry has no scheduled date'
  end
  local zone, zone_end = headline:get_zones()
  -- A zone that cannot be read must not be sent as the machine's time
  local named = vim.trim(headline:get_property('TIMEZONE', false) or '')
  if named ~= '' and not zone then
    return nil, 'unknown time zone: ' .. named
  end
  local named_end = vim.trim(headline:get_property('TIMEZONE_END', false) or '')
  if named_end ~= '' and not zone_end then
    return nil, 'unknown time zone: ' .. named_end
  end
  return {
    title = headline:get_title(),
    date = date,
    location = headline:get_property('LOCATION', false),
    attendees = headline:get_property('ATTENDEES', false),
    attendees_hash = headline:get_property('entry-id', false) and headline:get_property('GCAL_ATTENDEES_HASH', false),
    rrule = headline:get_property('ICAL_RRULE', false),
    exdate = headline:get_property('ICAL_EXDATE', false),
    rdate = headline:get_property('ICAL_RDATE', false),
    series_id = headline:get_property('GCAL_SERIES_ID', false),
    original = headline:get_property('ICAL_RECURRENCE_ID', false),
    reminders = headline:get_property('REMINDERS', false),
    color = headline:get_property('COLOR_ID', false),
    transparency = headline:get_property('TRANSPARENCY', false),
    description = drawer_description(headline),
  }
end

--- Work out the request for a headline without sending anything.
---@param headline table OrgHeadline
---@param opts? { force?: boolean }
---@return { method: string, url: string, body: table, etag?: string, calendar_id: string, event_id?: string } | nil, string | nil
function M.plan(headline, opts)
  opts = opts or {}
  local managed = headline:get_property('org-gcal-managed', false)
  if managed and vim.trim(managed) == 'gcal' and not opts.force then
    return nil, 'this entry is managed by Google Calendar (org-gcal-managed: gcal); not pushing it'
  end

  local entry, err = M.entry(headline)
  if not entry then
    return nil, err
  end
  local body
  body, err = payload.build(entry)
  if not body then
    return nil, err
  end

  local event_id, id_calendar = M.parse_entry_id(headline:get_property('entry-id', false))
  local calendar_id = headline:get_property('calendar-id', false)
  calendar_id = calendar_id and vim.trim(calendar_id) ~= '' and vim.trim(calendar_id) or id_calendar or M.config.calendar_id
  if not calendar_id then
    return nil, 'no calendar: set a :calendar-id: property or configure a default calendar'
  end

  local instance = entry.series_id or entry.original or (event_id and M.is_instance_id(event_id))
  if instance and (not event_id or event_id == entry.series_id or body.recurrence) then
    return nil, 'A detached occurrence needs its own Google entry-id and cannot repeat'
  end
  local base = ('%s/calendars/%s/events'):format(M.api, oauth.urlencode(calendar_id))
  local plan = { body = body, calendar_id = calendar_id, event_id = event_id }
  if event_id then
    plan.method = 'PATCH'
    -- An entry that no longer repeats ends the series on Google. One
    -- occurrence of a series (id ending in its date) has no rule to clear.
    if not body.recurrence and not instance then
      body.recurrence = {}
    end
    plan.url = base .. '/' .. oauth.urlencode(event_id)
    local etag = headline:get_property('ETag', false)
    if etag and vim.trim(etag) ~= '' and not opts.force then
      plan.etag = vim.trim(etag)
    end
  else
    plan.method = 'POST'
    plan.url = base
  end
  return plan
end

local function send(method, url, headers, body)
  local context = ctx()
  local function attempt(force_refresh)
    local token, err = oauth.access_token(context, force_refresh)
    if not token then
      return nil, err
    end
    local all = vim.tbl_extend('force', { Authorization = 'Bearer ' .. token, Accept = 'application/json' }, headers or {})
    return context.transport({ method = method, url = url, headers = all, body = body })
  end
  local res, err = attempt(false)
  if res and res.status == 401 then
    res, err = attempt(true)
  end
  return res, err
end

local function api_error(res)
  local ok, data = pcall(vim.json.decode, res.body or '')
  local message = ok and type(data) == 'table' and type(data.error) == 'table' and data.error.message
  return ('Google Calendar returned HTTP %d%s'):format(res.status, message and (': ' .. message) or '')
end

--- The result is written back into the entry, so the buffer must still match
--- the file on disk (another device or editor may have changed it).
local function file_guard(headline)
  local bufnr = headline.file and headline.file:bufnr() or -1
  if bufnr < 0 then
    return true
  end
  return require('orgmode.files.disk').guard(bufnr)
end

--- Push a headline. Creates the event, or updates it when the entry already
--- has an :entry-id:. On success the entry's properties are updated.
---@param headline table OrgHeadline
---@param opts? { force?: boolean, dry_run?: boolean }
---@return { action: string, plan: table, event?: table } | nil, string | nil
function M.push(headline, opts)
  opts = opts or {}
  local plan, err = M.plan(headline, opts)
  if not plan then
    return nil, err
  end
  local action = plan.method == 'POST' and 'create' or 'update'
  if opts.dry_run then
    return { action = action, plan = plan }
  end
  local safe, stale_err = file_guard(headline)
  if not safe then
    return nil, stale_err
  end

  local headers = { ['Content-Type'] = 'application/json' }
  if plan.etag then
    headers['If-Match'] = plan.etag
  end
  local res
  res, err = send(plan.method, plan.url, headers, vim.json.encode(plan.body))
  if not res then
    return nil, err
  end
  if res.status == 412 then
    return nil, 'the event was changed on Google Calendar since the last push; nothing was sent (push with force to overwrite it)'
  end
  if res.status == 404 and action == 'create' then
    -- Nothing but the calendar is named when creating an event.
    return nil, ('Google Calendar has no calendar "%s" for this account; check :calendar-id: and the calendar_id setting'):format(plan.calendar_id)
  end
  if res.status == 404 or res.status == 410 then
    return nil, 'the event no longer exists on Google Calendar; remove :entry-id: and :ETag: to create it again'
  end
  if res.status < 200 or res.status > 299 then
    return nil, api_error(res)
  end
  local ok, data = pcall(vim.json.decode, res.body)
  if not ok or type(data) ~= 'table' or not data.id then
    return nil, 'unexpected response from Google Calendar'
  end

  -- Same properties, names and order of writing as org-gcal
  if not headline:get_property('calendar-id', false) then
    headline = headline:set_property('calendar-id', plan.calendar_id)
  end
  if not headline:get_property('org-gcal-managed', false) then
    headline = headline:set_property('org-gcal-managed', 'org')
  end
  if data.etag then
    headline = headline:set_property('ETag', data.etag)
  end
  if plan.body.attendees then
    local addresses = headline:get_property('ATTENDEES', false)
    headline = headline:set_property('GCAL_ATTENDEES_HASH', vim.fn.sha256(vim.trim(addresses)))
  end
  headline:set_property('entry-id', ('%s/%s'):format(data.id, plan.calendar_id))
  return { action = action, plan = plan, event = data }
end

--- Delete the event of a headline and forget its id.
---@param headline table OrgHeadline
---@param opts? { force?: boolean }
---@return boolean | nil, string | nil
function M.delete(headline, opts)
  opts = opts or {}
  local event_id, id_calendar = M.parse_entry_id(headline:get_property('entry-id', false))
  if not event_id then
    return nil, 'entry has not been pushed (no :entry-id:)'
  end
  local safe, stale_err = file_guard(headline)
  if not safe then
    return nil, stale_err
  end
  local calendar_id = headline:get_property('calendar-id', false) or id_calendar
  local headers = {}
  local etag = headline:get_property('ETag', false)
  if etag and not opts.force then
    headers['If-Match'] = vim.trim(etag)
  end
  local url = ('%s/calendars/%s/events/%s'):format(M.api, oauth.urlencode(vim.trim(calendar_id)), oauth.urlencode(event_id))
  local res, err = send('DELETE', url, headers, nil)
  if not res then
    return nil, err
  end
  if res.status == 412 then
    return nil, 'the event was changed on Google Calendar since the last push; nothing was deleted'
  end
  -- Already gone counts as deleted
  if not (res.status == 204 or res.status == 200 or res.status == 404 or res.status == 410) then
    return nil, api_error(res)
  end
  headline = headline:set_property('ETag', nil)
  headline:set_property('entry-id', nil)
  return true
end

--- Fetch the events of the configured calendars into the org files: new
--- events become entries, changed ones are updated, deleted ones removed.
---@param opts? { dry_run?: boolean, now?: number }
---@return OrgGcalFetchReport | nil, string | nil
function M.fetch(opts)
  opts = opts or {}
  local org = require('orgmode')
  local keywords = {}
  for _, keyword in ipairs(require('orgmode.config'):get_todo_keywords():all()) do
    keywords[keyword.value] = true
  end
  local report, err = require('orgmode.gcal.fetch').run({
    request = function(url)
      local res, send_err = send('GET', url, {}, nil)
      if not res then
        return nil, send_err
      end
      if res.status == 404 then
        return nil, 'Google Calendar has no such calendar for this account'
      end
      if res.status < 200 or res.status > 299 then
        return nil, api_error(res), res.status
      end
      local ok, data = pcall(vim.json.decode, res.body)
      if not ok or type(data) ~= 'table' then
        return nil, 'unexpected response from Google Calendar'
      end
      return data
    end,
    api = M.api,
    urlencode = oauth.urlencode,
    calendars = M.config.files,
    files = org.files and org.files:filenames() or {},
    now = opts.now,
    account = M.config.token_file,
    incremental = M.config.incremental,
    sync_directory = M.config.sync_directory,
    recurring = M.config.recurring,
    full = opts.full,
    days_back = M.config.fetch_days_back,
    days_ahead = M.config.fetch_days_ahead,
    remove_cancelled = M.config.remove_cancelled,
    keywords = keywords,
    dry_run = opts.dry_run,
  })
  if report and not opts.dry_run and vim.bo.filetype == 'orgagenda' then
    pcall(function()
      org.agenda:current():redo('orgplus', true)
    end)
  end
  return report, err
end

--- A fetch in words: one summary line, then what was added and changed.
---@param report OrgGcalFetchReport
---@return string[]
function M.describe_fetch(report)
  local would = report.dry_run and 'would be ' or ''
  local lines = {
    ('%d event%s fetched: %d %snew, %d %supdated, %d %sremoved, %d unchanged'):format(
      report.fetched, report.fetched == 1 and '' or 's', #report.new, would, #report.updated, would, #report.removed, would,
      report.unchanged + report.refreshed + report.in_series
    ),
  }
  local function list(title, items)
    for _, item in ipairs(items or {}) do
      table.insert(lines, ('  %s: %s'):format(title, item))
    end
  end
  list('incremental', report.incremental)
  list('expired sync token, refreshed', report.reset)
  if report.deferred then table.insert(lines, '  Sync token held until changes are saved') end
  list('new', report.new)
  list('updated', report.updated)
  list('removed', report.removed)
  list('deleted on Google, kept here', report.kept)
  list('skipped', report.skipped)
  list('error', report.errors)
  return lines
end

--- One-time browser login.
function M.login()
  return oauth.login(ctx())
end

--- Run FN(headline) for the entry at the cursor.
--- In an org buffer that is the entry around the cursor. In the agenda it is
--- the entry of the current line: FN then runs in that entry's file, the file
--- is saved when it had no unsaved changes before, and the agenda is redrawn.
---@param fn fun(headline: table): any, string | nil
---@return any, string | nil
function M.with_entry_at_cursor(fn)
  if vim.bo.filetype ~= 'orgagenda' then
    local ok, headline = pcall(function()
      return require('orgmode').files:get_closest_headline()
    end)
    if not ok or not headline then
      return nil, 'no entry at the cursor'
    end
    return fn(headline)
  end

  local org = require('orgmode')
  local agenda_headline = org.agenda:current():get_headline_at_cursor()
  if not agenda_headline then
    return nil, 'no entry on this agenda line'
  end
  local filename = agenda_headline.file.filename
  local line = agenda_headline:get_range().start_line
  local bufnr = vim.fn.bufadd(filename)
  vim.fn.bufload(bufnr)
  local was_modified = vim.bo[bufnr].modified
  local result, err
  local changed = false
  vim.api.nvim_buf_call(bufnr, function()
    local ok, headline = pcall(function()
      return org.files:get(filename):get_closest_headline({ line, 0 })
    end)
    if not ok or not headline then
      result, err = nil, 'the entry of this agenda line was not found in its file; refresh the agenda'
      return
    end
    -- The agenda may be older than the file
    if headline:get_title() ~= agenda_headline:get_title() then
      result, err = nil, 'the file changed since the agenda was drawn; refresh the agenda and repeat'
      return
    end
    local stamp = require('orgmode.files.disk').current(filename)
    local before = vim.api.nvim_buf_get_changedtick(bufnr)
    result, err = fn(headline)
    changed = vim.api.nvim_buf_get_changedtick(bufnr) ~= before
    if changed and not was_modified then
      -- A successful remote request cannot be undone. Keep the returned
      -- event id in the modified buffer if the local save fails.
      local saved, reason = pcall(require('orgmode.files.edit').write, bufnr, stamp)
      if not saved then
        result, err = nil, ('Calendar changed but %s was not saved. Check the buffer before retrying. %s'):format(filename, reason)
      end
    end
  end)
  if changed then
    pcall(function()
      org.agenda:current():redo('orgplus', true)
    end)
  end
  return result, err
end

local function describe(plan)
  local s, e = plan.body.start, plan.body['end']
  local function show(x)
    return x.date or ('%s %s'):format(x.dateTime, x.timeZone)
  end
  return ('"%s"  %s -> %s  [%s]'):format(plan.body.summary, show(s), show(e), plan.calendar_id)
end

--- Register :OrgplusGcalLogin, :OrgplusGcalPush [dry|force], :OrgplusGcalFetch [dry|full],
--- :OrgplusGcalDelete [force].
function M.create_commands()
  local function report(ok, message)
    vim.notify('[orgplus] ' .. message, ok and vim.log.levels.INFO or vim.log.levels.ERROR)
  end

  vim.api.nvim_create_user_command('OrgplusGcalLogin', function()
    local ok, err = M.login()
    report(ok, ok and 'Google Calendar login works' or ('login failed: ' .. tostring(err)))
  end, { desc = 'Log in to Google Calendar (one time)' })

  vim.api.nvim_create_user_command('OrgplusGcalPush', function(cmd)
    local result, err = M.with_entry_at_cursor(function(headline)
      return M.push(headline, { dry_run = cmd.args == 'dry', force = cmd.args == 'force' })
    end)
    if not result then
      return report(false, err)
    end
    local verb = cmd.args == 'dry' and ('would ' .. result.action) or (result.action .. 'd')
    report(true, ('%s %s'):format(verb, describe(result.plan)))
  end, {
    nargs = '?',
    complete = function()
      return { 'dry', 'force' }
    end,
    desc = 'Push the entry at the cursor to Google Calendar',
  })

  vim.api.nvim_create_user_command('OrgplusGcalFetch', function(cmd)
    if cmd.args ~= '' and cmd.args ~= 'dry' and cmd.args ~= 'full' then
      return report(false, 'Expected dry or full')
    end
    local result, err = M.fetch({ dry_run = cmd.args == 'dry', full = cmd.args == 'full' })
    if not result then
      return report(false, 'fetch failed: ' .. tostring(err))
    end
    report(#result.errors == 0, table.concat(M.describe_fetch(result), '\n'))
  end, {
    nargs = '?',
    complete = function()
      return { 'dry', 'full' }
    end,
    desc = 'Fetch events from Google Calendar into the org files',
  })

  vim.api.nvim_create_user_command('OrgplusGcalDelete', function(cmd)
    local ok, err = M.with_entry_at_cursor(function(headline)
      return M.delete(headline, { force = cmd.args == 'force' })
    end)
    report(ok, ok and 'deleted the event from Google Calendar' or err)
  end, {
    nargs = '?',
    complete = function()
      return { 'force' }
    end,
    desc = 'Delete the Google Calendar event of the entry at the cursor',
  })
end

function M.setup(opts)
  M.config = vim.tbl_extend('force', M.config, opts or {})
  M.create_commands()
end

return M
