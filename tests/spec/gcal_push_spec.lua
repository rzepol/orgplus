-- Pushing entries: requests sent and what is written back to the file.
-- Google is a scripted fake; nothing leaves the machine.
local H = require('helpers')
local gcal = require('orgmode.gcal')
local oauth = require('orgmode.gcal.oauth')

local creds = vim.fn.tempname() .. '.json'
H.write(creds, '{"client_id":"cid","client_secret":"sec"}')

--- Open DOC in a buffer with a logged-in fake Google that answers REPLIES in
--- order. Returns helpers to act on it.
local function session(doc, replies, config)
  local path = H.tmp_org(doc)
  local token = vim.fn.tempname() .. '.json'
  oauth.write_token(token, { refresh_token = 'r', access_token = 'tok', expires_at = os.time() + 3600 })
  local calls = {}
  gcal.config = vim.tbl_extend('force', {
    credentials_file = creds,
    token_file = token,
    calendar_id = nil,
   
    transport = function(req)
      table.insert(calls, req)
      local reply = (replies or {})[#calls]
      if not reply then return nil, 'no reply configured' end
      if reply.error then return nil, reply.error end
      return { status = reply.status or 200, body = type(reply.body) == 'table' and vim.json.encode(reply.body) or reply.body or '' }
    end,
  }, config or {})
  vim.cmd('edit ' .. vim.fn.fnameescape(path))
  local s = { path = path, calls = calls, token = token }
  function s.headline(line)
    vim.api.nvim_win_set_cursor(0, { line or 1, 0 })
    return require('orgmode').files:get_closest_headline()
  end
  function s.text()
    return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n') .. '\n'
  end
  function s.close()
    vim.cmd('bwipeout!')
  end
  return s
end

local function body_of(call)
  return vim.json.decode(call.body)
end

local new_entry = table.concat({
  '* Dinner @ Casa Example',
  '  SCHEDULED: <2030-03-07 Thu 17:00-19:00>',
  '  :PROPERTIES:',
  '  :TIMEZONE: US/Eastern',
  '  :calendar-id: someone@example.com',
  '  :org-gcal-managed: org',
  '  :END:',
  '  Some notes about the dinner.',
  '',
}, '\n')

local pushed_entry = table.concat({
  '* XX1234: MDW=>LGA',
  '  SCHEDULED: <2030-03-05 Tue 08:05-10:15>',
  '  :PROPERTIES:',
  '  :TIMEZONE: US/Central',
  '  :calendar-id: someone@example.com',
  '  :org-gcal-managed: org',
  '  :ETag:     "3543785121548382"',
  '  :entry-id: abcdefghijklmnop0123456789/someone@example.com',
  '  :END:',
  '* Next entry',
  '',
}, '\n')

describe('gcal.parse_entry_id', function()
  it('splits event and calendar ids', function()
    H.eq({ 'abc123', 'someone@example.com' }, { gcal.parse_entry_id('abc123/someone@example.com') })
    H.eq({ 'abc123', 'x@group.calendar.google.com' }, { gcal.parse_entry_id('  abc123/x@group.calendar.google.com ') })
    H.eq({}, { gcal.parse_entry_id(nil) })
    H.eq({}, { gcal.parse_entry_id('no-slash') })
  end)
end)

describe('gcal push: creating an event', function()
  it('POSTs the event and records ETag and entry-id like org-gcal', function()
    local s = session(new_entry, { { body = { id = 'newid42', etag = '"3600000000000000"', summary = 'Dinner @ Casa Example' } } })
    local result, err = gcal.push(s.headline())
    H.ok(result, tostring(err))
    H.eq('create', result.action)
    H.eq(1, #s.calls)
    local call = s.calls[1]
    H.eq('POST', call.method)
    H.eq('https://www.googleapis.com/calendar/v3/calendars/someone%40example.com/events', call.url)
    H.eq('Bearer tok', call.headers.Authorization)
    H.eq('application/json', call.headers['Content-Type'])
    H.eq(nil, call.headers['If-Match'])
    H.eq({
      summary = 'Dinner @ Casa Example',
      start = { dateTime = '2030-03-07T17:00:00-05:00', timeZone = 'America/New_York' },
      ['end'] = { dateTime = '2030-03-07T19:00:00-05:00', timeZone = 'America/New_York' },
    }, body_of(call))
    H.eq(table.concat({
      '* Dinner @ Casa Example',
      '  SCHEDULED: <2030-03-07 Thu 17:00-19:00>',
      '  :PROPERTIES:',
      '  :TIMEZONE: US/Eastern',
      '  :calendar-id: someone@example.com',
      '  :org-gcal-managed: org',
      '  :ETag:     "3600000000000000"',
      '  :entry-id: newid42/someone@example.com',
      '  :END:',
      '  Some notes about the dinner.',
      '',
    }, '\n'), s.text())
    s.close()
  end)

  it('uses the default calendar and adds the org-gcal properties to a bare entry', function()
    local s = session('* Lunch\n  SCHEDULED: <2030-03-07 Thu 12:00-13:00>\n', { { body = { id = 'e1', etag = '"1"' } } },
      { calendar_id = 'default@example.com' })
    H.ok(gcal.push(s.headline()))
    H.ok(s.calls[1].url:find('/calendars/default%40example.com/events', 1, true))
    -- no TIMEZONE: the machine zone
    H.eq('America/Chicago', body_of(s.calls[1]).start.timeZone)
    H.eq(table.concat({
      '* Lunch',
      '  SCHEDULED: <2030-03-07 Thu 12:00-13:00>',
      '  :PROPERTIES:',
      '  :calendar-id: default@example.com',
      '  :org-gcal-managed: org',
      '  :ETag:     "1"',
      '  :entry-id: e1/default@example.com',
      '  :END:',
      '',
    }, '\n'), s.text())
    s.close()
  end)

  it('sends a flight with separate departure and arrival zones', function()
    local doc = table.concat({
      '* JFK=>LIS',
      '  SCHEDULED: <2030-03-06 Wed 21:50-10:15>',
      '  :PROPERTIES:',
      '  :TIMEZONE: America/New_York',
      '  :TIMEZONE_END: Europe/Lisbon',
      '  :calendar-id: someone@example.com',
      '  :END:',
      '',
    }, '\n')
    local s = session(doc, { { body = { id = 'f1', etag = '"1"' } } })
    H.ok(gcal.push(s.headline()))
    local body = body_of(s.calls[1])
    H.eq({ dateTime = '2030-03-06T21:50:00-05:00', timeZone = 'America/New_York' }, body.start)
    H.eq({ dateTime = '2030-03-07T10:15:00+00:00', timeZone = 'Europe/Lisbon' }, body['end'])
    s.close()
  end)

  it('sends an all-day entry with an exclusive end date, plus location and transparency', function()
    local doc = table.concat({
      '* In NYC',
      '  SCHEDULED: <2030-03-05 Tue>',
      '  :PROPERTIES:',
      '  :LOCATION: New York',
      '  :TRANSPARENCY: transparent',
      '  :calendar-id: someone@example.com',
      '  :END:',
      '',
    }, '\n')
    local s = session(doc, { { body = { id = 'a1', etag = '"1"' } } })
    H.ok(gcal.push(s.headline()))
    H.eq({
      summary = 'In NYC',
      location = 'New York',
      transparency = 'transparent',
      start = { date = '2030-03-05' },
      ['end'] = { date = '2030-03-06' },
    }, body_of(s.calls[1]))
    s.close()
  end)

  it('strips the TODO keyword and tags from the title', function()
    local s = session('* TODO Call the bank                                  :PHONE:\n  SCHEDULED: <2030-03-05 Tue 09:00>\n',
      { { body = { id = 'x', etag = '"1"' } } }, { calendar_id = 'c@example.com' })
    H.ok(gcal.push(s.headline()))
    H.eq('Call the bank', body_of(s.calls[1]).summary)
    s.close()
  end)

  it('pushes the entry under the cursor, not the first one', function()
    local doc = '* First\n  SCHEDULED: <2030-03-05 Tue 09:00>\n* Second\n  SCHEDULED: <2030-03-06 Wed 10:00>\n'
    local s = session(doc, { { body = { id = 'x', etag = '"1"' } } }, { calendar_id = 'c@example.com' })
    H.ok(gcal.push(s.headline(4)))
    H.eq('Second', body_of(s.calls[1]).summary)
    H.ok(s.text():find('* First\n  SCHEDULED: <2030-03-05 Tue 09:00>\n* Second', 1, true), 'first entry must be untouched')
    s.close()
  end)
end)

describe('gcal push: repeating entries', function()
  local function pushed_body(doc, replies)
    local s = session(doc, replies or { { body = { id = 'x', etag = '"1"' } } }, { calendar_id = 'c@example.com' })
    local result, err = gcal.push(s.headline())
    H.ok(result, tostring(err))
    local body = body_of(s.calls[1])
    s.close()
    return body, s.calls[1]
  end

  it('sends a weekly rule with the zone of the entry', function()
    local body = pushed_body('* Standup\n  SCHEDULED: <2030-03-04 Mon 09:30-10:00 +1w>\n  :PROPERTIES:\n  :TIMEZONE: Europe/Paris\n  :END:\n')
    H.eq({ 'RRULE:FREQ=WEEKLY' }, body.recurrence)
    H.eq({ dateTime = '2030-03-04T09:30:00+01:00', timeZone = 'Europe/Paris' }, body.start)
    H.eq({ dateTime = '2030-03-04T10:00:00+01:00', timeZone = 'Europe/Paris' }, body['end'])
  end)

  it('maps each unit and interval', function()
    H.eq({ 'RRULE:FREQ=DAILY' }, pushed_body('* A\n  SCHEDULED: <2030-03-04 Mon 09:30 +1d>\n').recurrence)
    H.eq({ 'RRULE:FREQ=DAILY;INTERVAL=3' }, pushed_body('* A\n  SCHEDULED: <2030-03-04 Mon 09:30 +3d>\n').recurrence)
    H.eq({ 'RRULE:FREQ=WEEKLY;INTERVAL=2' }, pushed_body('* A\n  SCHEDULED: <2030-03-04 Mon +2w>\n').recurrence)
    H.eq({ 'RRULE:FREQ=MONTHLY' }, pushed_body('* A\n  SCHEDULED: <2030-03-28 Thu +1m>\n').recurrence)
    H.eq({ 'RRULE:FREQ=YEARLY' }, pushed_body('* A\n  SCHEDULED: <2030-03-04 Mon +1y>\n').recurrence)
  end)

  it('treats ++ as + and keeps a warning period out of the rule', function()
    H.eq({ 'RRULE:FREQ=WEEKLY' }, pushed_body('* A\n  SCHEDULED: <2030-03-04 Mon 09:30 ++1w -2d>\n').recurrence)
  end)

  it('a whole-day repeating entry is a whole-day series', function()
    local body = pushed_body('* Birthday\n  SCHEDULED: <2030-03-04 Mon +1y>\n')
    H.eq({ date = '2030-03-04' }, body.start)
    H.eq({ date = '2030-03-05' }, body['end'])
  end)

  it('does not mention recurrence when creating a single event', function()
    H.eq(nil, pushed_body('* A\n  SCHEDULED: <2030-03-04 Mon 09:30>\n').recurrence)
  end)

  it('an update without a repeater ends the series on Google', function()
    local s = session(pushed_entry, { { body = { id = 'abcdefghijklmnop0123456789', etag = '"2"' } } })
    assert(gcal.push(s.headline()))
    -- an empty JSON list, not an empty object
    H.ok(s.calls[1].body:find('"recurrence":[]', 1, true), s.calls[1].body)
    s.close()
  end)

  it('an update of one occurrence of a series leaves recurrence alone', function()
    local doc = pushed_entry:gsub('abcdefghijklmnop0123456789', 'abcdefghijklmnop0123456789_20300305T140500Z')
    local s = session(doc, { { body = { id = 'abcdefghijklmnop0123456789_20300305T140500Z', etag = '"2"' } } })
    assert(gcal.push(s.headline()))
    H.eq(nil, s.calls[1].body:find('recurrence', 1, true))
    s.close()
  end)

  it('recognises occurrence ids', function()
    H.eq(true, gcal.is_instance_id('abc_20300305T140500Z'))
    H.eq(true, gcal.is_instance_id('abc_20300305'))
    H.eq(false, gcal.is_instance_id('abc'))
    H.eq(false, gcal.is_instance_id('abc_def'))
  end)
end)

describe('gcal push: updating an event', function()
  it('PATCHes with If-Match and replaces the ETag in place', function()
    local s = session(pushed_entry, { { body = { id = 'abcdefghijklmnop0123456789', etag = '"3600000000000001"' } } })
    local result = assert(gcal.push(s.headline()))
    H.eq('update', result.action)
    local call = s.calls[1]
    H.eq('PATCH', call.method)
    H.eq('https://www.googleapis.com/calendar/v3/calendars/someone%40example.com/events/abcdefghijklmnop0123456789', call.url)
    H.eq('"3543785121548382"', call.headers['If-Match'])
    H.eq({ dateTime = '2030-03-05T08:05:00-06:00', timeZone = 'America/Chicago' }, body_of(call).start)
    H.eq((pushed_entry:gsub(':ETag:     "3543785121548382"', ':ETag:     "3600000000000001"')), s.text())
    s.close()
  end)

  it('a stale ETag (HTTP 412) changes nothing and explains why', function()
    local s = session(pushed_entry, { { status = 412, body = { error = { code = 412, message = 'Precondition Failed' } } } })
    local result, err = gcal.push(s.headline())
    H.eq(nil, result)
    H.ok(err:find('changed on Google Calendar', 1, true), err)
    H.eq(pushed_entry, s.text())
    H.eq(false, vim.bo.modified)
    s.close()
  end)

  it('force omits If-Match and overwrites', function()
    local s = session(pushed_entry, { { body = { id = 'abcdefghijklmnop0123456789', etag = '"9"' } } })
    H.ok(gcal.push(s.headline(), { force = true }))
    H.eq(nil, s.calls[1].headers['If-Match'])
    H.ok(s.text():find(':ETag:     "9"', 1, true))
    s.close()
  end)

  it('creating in a calendar Google does not know (404) names the calendar, file untouched', function()
    local s = session(new_entry, { { status = 404, body = { error = { message = 'Not Found' } } } })
    local result, err = gcal.push(s.headline())
    H.eq(nil, result)
    H.ok(err:find('no calendar "someone@example.com"', 1, true), err)
    H.ok(not err:find('no longer exists', 1, true), err)
    H.eq(new_entry, s.text())
    s.close()
  end)

  it('an event deleted on Google (404 or 410) is reported, file untouched', function()
    for _, status in ipairs({ 404, 410 }) do
      local s = session(pushed_entry, { { status = status, body = { error = { message = 'Not Found' } } } })
      local result, err = gcal.push(s.headline())
      H.eq(nil, result)
      H.ok(err:find('no longer exists', 1, true), err)
      H.eq(pushed_entry, s.text())
      s.close()
    end
  end)

  it('other API errors carry Google\'s message', function()
    local s = session(pushed_entry, { { status = 403, body = { error = { code = 403, message = 'Rate Limit Exceeded' } } } })
    local _, err = gcal.push(s.headline())
    H.eq('Google Calendar returned HTTP 403: Rate Limit Exceeded', err)
    H.eq(pushed_entry, s.text())
    s.close()
  end)

  it('a success reply without an id is treated as a failure', function()
    local s = session(pushed_entry, { { status = 200, body = '<html>captive portal</html>' } })
    local result, err = gcal.push(s.headline())
    H.eq(nil, result)
    H.eq('unexpected response from Google Calendar', err)
    H.eq(pushed_entry, s.text())
    s.close()
  end)

  it('a network failure is reported, file untouched', function()
    local s = session(pushed_entry, { { error = 'network error (curl exit 6): Could not resolve host' } })
    local result, err = gcal.push(s.headline())
    H.eq(nil, result)
    H.ok(err:find('network error', 1, true))
    H.eq(pushed_entry, s.text())
    s.close()
  end)
end)

describe('gcal push: authentication', function()
  it('an expired access token is refreshed silently before the request', function()
    local s = session(pushed_entry, {
      { body = { access_token = 'fresh', expires_in = 3600 } },
      { body = { id = 'abcdefghijklmnop0123456789', etag = '"2"' } },
    })
    oauth.write_token(s.token, { refresh_token = 'r', access_token = 'stale', expires_at = os.time() - 10 })
    H.ok(gcal.push(s.headline()))
    H.eq(oauth.token_endpoint, s.calls[1].url)
    H.eq('Bearer fresh', s.calls[2].headers.Authorization)
    s.close()
  end)

  it('a 401 triggers one refresh and one retry', function()
    local s = session(pushed_entry, {
      { status = 401, body = { error = { message = 'Invalid Credentials' } } },
      { body = { access_token = 'fresh', expires_in = 3600 } },
      { body = { id = 'abcdefghijklmnop0123456789', etag = '"2"' } },
    })
    H.ok(gcal.push(s.headline()))
    H.eq(3, #s.calls)
    H.eq('Bearer tok', s.calls[1].headers.Authorization)
    H.eq('Bearer fresh', s.calls[3].headers.Authorization)
    H.ok(s.text():find(':ETag:     "2"', 1, true))
    s.close()
  end)

  it('a second 401 is reported instead of looping', function()
    local s = session(pushed_entry, {
      { status = 401, body = { error = { message = 'Invalid Credentials' } } },
      { body = { access_token = 'fresh', expires_in = 3600 } },
      { status = 401, body = { error = { message = 'Invalid Credentials' } } },
    })
    local result, err = gcal.push(s.headline())
    H.eq(nil, result)
    H.eq('Google Calendar returned HTTP 401: Invalid Credentials', err)
    H.eq(3, #s.calls)
    s.close()
  end)

  it('without a stored login nothing is sent', function()
    local s = session(pushed_entry, {})
    os.remove(s.token)
    local result, err = gcal.push(s.headline())
    H.eq(nil, result)
    H.ok(err:find(':OrgplusGcalLogin', 1, true))
    H.eq(0, #s.calls)
    s.close()
  end)

  it('the access token is never written into the org file', function()
    local s = session(new_entry, { { body = { id = 'n', etag = '"1"' } } })
    gcal.push(s.headline())
    H.ok(not s.text():find('tok', 1, true))
    s.close()
  end)
end)

describe('gcal push: entries that are not pushed', function()
  local function refused(doc, pattern, config, opts)
    local s = session(doc, {}, config)
    local result, err = gcal.push(s.headline(), opts)
    H.eq(nil, result)
    H.ok(err and err:find(pattern, 1, true), tostring(err))
    H.eq(0, #s.calls)
    H.eq(doc, s.text())
    s.close()
  end

  it('no scheduled date', function()
    refused('* Just a note\n  :PROPERTIES:\n  :calendar-id: c@example.com\n  :END:\n', 'no scheduled date')
  end)

  it('no calendar anywhere', function()
    refused('* Lunch\n  SCHEDULED: <2030-03-07 Thu 12:00>\n', 'no calendar')
  end)

  it('a repeater that counts from the day of completion', function()
    refused('* Water plants\n  SCHEDULED: <2030-03-04 Mon 09:30 .+3d>\n', 'has no such rule', { calendar_id = 'c@example.com' })
  end)

  it('an hourly repeater', function()
    refused('* Check\n  SCHEDULED: <2030-03-04 Mon 09:30 +2h>\n', 'cannot repeat every 2h', { calendar_id = 'c@example.com' })
  end)

  it('a monthly repeater on a day some months lack', function()
    refused('* Rent\n  SCHEDULED: <2030-01-31 Thu +1m>\n', 'repeat differently', { calendar_id = 'c@example.com' })
    refused('* Leap\n  SCHEDULED: <2028-02-29 Tue +1y>\n', 'repeat differently', { calendar_id = 'c@example.com' })
  end)

  it('a warning period alone is not a repeater', function()
    local s = session('* Renew\n  SCHEDULED: <2030-03-04 Mon 09:30 -2d>\n', { { body = { id = 'x', etag = '"1"' } } }, { calendar_id = 'c@example.com' })
    H.ok(gcal.push(s.headline()))
    s.close()
  end)

  it('entries managed by Google', function()
    local doc = table.concat({
      '* Team sync',
      ':PROPERTIES:',
      ':ETag:     "3400000000000000"',
      ':calendar-id: someone@example.com',
      ':entry-id:       zyxwvutsrqponmlk9876543210/someone@example.com',
      ':org-gcal-managed: gcal',
      ':END:',
      ':org-gcal:',
      '<2030-03-04 Mon 09:00-09:30>',
      '',
      'Agenda link in the description.',
      ':END:',
      '',
    }, '\n')
    refused(doc, 'managed by Google Calendar')
  end)

  it('an unknown TIMEZONE', function()
    refused('* X\n  SCHEDULED: <2030-03-04 Mon 09:30>\n  :PROPERTIES:\n  :TIMEZONE: Mars/Olympus\n  :END:\n', 'Mars/Olympus', { calendar_id = 'c@example.com' })
  end)

  it('an unknown TIMEZONE_END', function()
    refused('* X\n  SCHEDULED: <2030-03-04 Mon 09:30-10:30>\n  :PROPERTIES:\n  :TIMEZONE: UTC\n  :TIMEZONE_END: Mars/Phobos\n  :END:\n',
      'Mars/Phobos', { calendar_id = 'c@example.com' })
  end)
end)

describe('gcal push: entries fetched by org-gcal', function()
  local doc = table.concat({
    '* Team sync',
    ':PROPERTIES:',
    ':ETag:     "3400000000000000"',
    ':calendar-id: someone@example.com',
    ':entry-id:       zyxwvutsrqponmlk9876543210/someone@example.com',
    ':org-gcal-managed: gcal',
    ':END:',
    ':org-gcal:',
    '<2030-03-04 Mon 09:00-09:30>',
    '',
    'Agenda link in the description.',
    'Second line.',
    ':END:',
    '',
  }, '\n')

  it('with force: time from the drawer, description from the drawer text', function()
    local s = session(doc, { { body = { id = 'zyxwvutsrqponmlk9876543210', etag = '"7"' } } })
    H.ok(gcal.push(s.headline(), { force = true }))
    local body = body_of(s.calls[1])
    H.eq('PATCH', s.calls[1].method)
    H.ok(s.calls[1].url:find('/events/zyxwvutsrqponmlk9876543210', 1, true))
    H.eq('2030-03-04T09:00:00-06:00', body.start.dateTime)
    H.eq('2030-03-04T09:30:00-06:00', body['end'].dateTime)
    H.eq('Agenda link in the description.\nSecond line.', body.description)
    s.close()
  end)
end)

describe('gcal push: dry run', function()
  it('reports what would be sent without sending or changing anything', function()
    local s = session(new_entry, {})
    local result = assert(gcal.push(s.headline(), { dry_run = true }))
    H.eq('create', result.action)
    H.eq('POST', result.plan.method)
    H.eq('2030-03-07T17:00:00-05:00', result.plan.body.start.dateTime)
    H.eq(0, #s.calls)
    H.eq(new_entry, s.text())
    s.close()
  end)

  it('reports an update for an entry that was pushed before', function()
    local s = session(pushed_entry, {})
    local result = assert(gcal.push(s.headline(), { dry_run = true }))
    H.eq('update', result.action)
    H.eq('"3543785121548382"', result.plan.etag)
    H.eq(0, #s.calls)
    s.close()
  end)
end)

describe('gcal delete', function()
  it('DELETEs with If-Match and forgets the id and ETag', function()
    local s = session(pushed_entry, { { status = 204, body = '' } })
    H.eq(true, (gcal.delete(s.headline())))
    H.eq('DELETE', s.calls[1].method)
    H.eq('https://www.googleapis.com/calendar/v3/calendars/someone%40example.com/events/abcdefghijklmnop0123456789', s.calls[1].url)
    H.eq('"3543785121548382"', s.calls[1].headers['If-Match'])
    H.eq(nil, s.calls[1].body)
    H.eq(table.concat({
      '* XX1234: MDW=>LGA',
      '  SCHEDULED: <2030-03-05 Tue 08:05-10:15>',
      '  :PROPERTIES:',
      '  :TIMEZONE: US/Central',
      '  :calendar-id: someone@example.com',
      '  :org-gcal-managed: org',
      '  :END:',
      '* Next entry',
      '',
    }, '\n'), s.text())
    s.close()
  end)

  it('an event already gone on Google counts as deleted', function()
    local s = session(pushed_entry, { { status = 410, body = { error = { message = 'Resource has been deleted' } } } })
    H.eq(true, (gcal.delete(s.headline())))
    H.ok(not s.text():find('entry-id', 1, true))
    s.close()
  end)

  it('a stale ETag deletes nothing', function()
    local s = session(pushed_entry, { { status = 412, body = '' } })
    local ok, err = gcal.delete(s.headline())
    H.eq(nil, ok)
    H.ok(err:find('nothing was deleted', 1, true))
    H.eq(pushed_entry, s.text())
    s.close()
  end)

  it('an entry that was never pushed is refused without a request', function()
    local s = session(new_entry, {})
    local ok, err = gcal.delete(s.headline())
    H.eq(nil, ok)
    H.ok(err:find('has not been pushed', 1, true))
    H.eq(0, #s.calls)
    s.close()
  end)

  it('a pushed-then-deleted entry can be pushed again as a new event', function()
    local s = session(pushed_entry, { { status = 204, body = '' }, { body = { id = 'second', etag = '"1"' } } })
    H.ok(gcal.delete(s.headline()))
    local result = assert(gcal.push(s.headline()))
    H.eq('create', result.action)
    H.eq('POST', s.calls[2].method)
    H.ok(s.text():find(':entry-id: second/someone@example.com', 1, true))
    s.close()
  end)
end)

describe('gcal commands', function()
  it('registers the three user commands', function()
    gcal.create_commands()
    local commands = vim.api.nvim_get_commands({})
    H.ok(commands.OrgplusGcalLogin and commands.OrgplusGcalPush and commands.OrgplusGcalDelete)
  end)

  it(':OrgplusGcalPush dry on the entry at the cursor sends nothing', function()
    local s = session(new_entry, {})
    gcal.create_commands()
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    vim.cmd('silent OrgplusGcalPush dry')
    H.eq(0, #s.calls)
    H.eq(new_entry, s.text())
    s.close()
  end)

  it(':OrgplusGcalPush pushes the entry at the cursor', function()
    local s = session(new_entry, { { body = { id = 'viacmd', etag = '"1"' } } })
    gcal.create_commands()
    vim.api.nvim_win_set_cursor(0, { 8, 0 })
    vim.cmd('silent OrgplusGcalPush')
    H.eq(1, #s.calls)
    H.ok(s.text():find(':entry-id: viacmd/someone@example.com', 1, true))
    s.close()
  end)
end)

describe('gcal commands from the agenda', function()
  local doc = table.concat({
    '* Breakfast',
    '  SCHEDULED: <2030-03-07 Thu 08:00-09:00>',
    '  :PROPERTIES:',
    '  :TIMEZONE: US/Central',
    '  :calendar-id: someone@example.com',
    '  :END:',
    '* Dinner @ Casa Example',
    '  SCHEDULED: <2030-03-07 Thu 17:00-19:00>',
    '  :PROPERTIES:',
    '  :TIMEZONE: US/Eastern',
    '  :calendar-id: someone@example.com',
    '  :org-gcal-managed: org',
    '  :END:',
    '',
  }, '\n')

  --- Fake Google, the document on disk (not open), and the week agenda with
  --- the cursor on the line containing TITLE.
  local function agenda_session(text, replies, title)
    local path = H.tmp_org(text)
    local token = vim.fn.tempname() .. '.json'
    oauth.write_token(token, { refresh_token = 'r', access_token = 'tok', expires_at = os.time() + 3600 })
    local calls = {}
    gcal.config = {
      credentials_file = creds, token_file = token,
      transport = function(req)
        table.insert(calls, req)
        local reply = (replies or {})[#calls]
        if not reply then return nil, 'no reply configured' end
        return { status = reply.status or 200, body = type(reply.body) == 'table' and vim.json.encode(reply.body) or reply.body or '' }
      end,
    }
    require('orgmode').files:load(true):wait(20000)
    require('orgmode.api.agenda').agenda({ span = 'week', from = '2030-03-04', org_agenda_files = { path } })
    vim.wait(5000, function() return vim.bo.filetype == 'orgagenda' end, 20)
    H.ok(vim.bo.filetype == 'orgagenda', 'agenda did not open')
    if title then
      H.ok(vim.fn.search(title, 'w') > 0, 'agenda line not found: ' .. title)
    end
    return path, calls
  end

  local function close()
    vim.cmd('silent! %bwipeout!')
  end

  it('push on an agenda line creates the event and saves the file', function()
    local path, calls = agenda_session(doc, { { body = { id = 'ev9', etag = '"9"' } } }, 'Dinner')
    local result, err = gcal.with_entry_at_cursor(function(headline)
      return gcal.push(headline)
    end)
    vim.wait(300)
    local still_agenda = vim.bo.filetype == 'orgagenda'
    close()
    H.ok(result, tostring(err))
    H.eq('create', result.action)
    H.eq(1, #calls)
    H.eq('Dinner @ Casa Example', body_of(calls[1]).summary)
    H.eq('2030-03-07T17:00:00-05:00', body_of(calls[1]).start.dateTime)
    H.ok(still_agenda, 'the agenda window was replaced')
    local text = H.read(path)
    H.ok(text:find('  :org%-gcal%-managed: org\n  :ETag:%s+"9"\n  :entry%-id: ev9/someone@example.com\n  :END:\n$'), text)
    -- The other entry is untouched.
    H.ok(text:find('^%* Breakfast\n  SCHEDULED: <2030%-03%-07 Thu 08:00%-09:00>\n  :PROPERTIES:\n  :TIMEZONE: US/Central\n  :calendar%-id: someone@example.com\n  :END:\n%* Dinner'), text)
  end)

  it('the :OrgplusGcalPush command works on an agenda line', function()
    gcal.create_commands()
    local path, calls = agenda_session(doc, { { body = { id = 'ev1', etag = '"1"' } } }, 'Breakfast')
    vim.cmd('silent OrgplusGcalPush')
    vim.wait(300)
    close()
    H.eq(1, #calls)
    H.eq('Breakfast', body_of(calls[1]).summary)
    H.ok(H.read(path):find(':entry%-id: ev1/someone@example.com'), H.read(path))
  end)

  it('a dry run from the agenda sends nothing and leaves the file alone', function()
    local path, calls = agenda_session(doc, {}, 'Dinner')
    local result, err = gcal.with_entry_at_cursor(function(headline)
      return gcal.push(headline, { dry_run = true })
    end)
    close()
    H.ok(result, tostring(err))
    H.eq(0, #calls)
    H.eq(doc, H.read(path))
  end)

  it('a file with unsaved changes is updated but not saved', function()
    local path, calls = agenda_session(doc, { { body = { id = 'ev9', etag = '"9"' } } }, 'Dinner')
    local bufnr = vim.fn.bufadd(path)
    vim.fn.bufload(bufnr)
    vim.api.nvim_buf_set_lines(bufnr, -1, -1, false, { '* Unsaved note' })
    local result, err = gcal.with_entry_at_cursor(function(headline)
      return gcal.push(headline)
    end)
    local buffer = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), '\n')
    local modified = vim.bo[bufnr].modified
    vim.wait(300)
    close()
    H.ok(result, tostring(err))
    H.eq(1, #calls)
    H.ok(buffer:find(':entry%-id: ev9/someone@example.com'), buffer)
    H.ok(buffer:find('%* Unsaved note$'), buffer)
    H.eq(true, modified)
    H.eq(doc, H.read(path))
  end)

  it('delete from the agenda removes the ids and saves', function()
    local pushed = doc:gsub('  :org%-gcal%-managed: org\n', '  :org-gcal-managed: org\n  :ETag:     "9"\n  :entry-id: ev9/someone@example.com\n')
    local path, calls = agenda_session(pushed, { { status = 204 } }, 'Dinner')
    local ok, err = gcal.with_entry_at_cursor(function(headline)
      return gcal.delete(headline)
    end)
    vim.wait(300)
    close()
    H.ok(ok, tostring(err))
    H.eq('DELETE', calls[1].method)
    H.eq(doc, H.read(path))
  end)

  it('a line without an entry (day header) is refused', function()
    local path, calls = agenda_session(doc, {}, nil)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    local result, err = gcal.with_entry_at_cursor(function(headline)
      return gcal.push(headline)
    end)
    close()
    H.eq(nil, result)
    H.eq('no entry on this agenda line', err)
    H.eq(0, #calls)
    H.eq(doc, H.read(path))
  end)

  it('an agenda older than the file is refused instead of pushing another entry', function()
    local path, calls = agenda_session(doc, { { body = { id = 'ev9', etag = '"9"' } } }, 'Dinner')
    -- Another device inserts an entry above, shifting the lines.
    H.write(path, '* New on top\n  SCHEDULED: <2030-03-08 Fri 10:00>\n  :PROPERTIES:\n  :TIMEZONE: US/Central\n  :END:\n  filler\n  filler\n' .. doc)
    local result, err = gcal.with_entry_at_cursor(function(headline)
      return gcal.push(headline)
    end)
    close()
    H.eq(nil, result)
    H.ok(err and err:find('refresh the agenda', 1, true), tostring(err))
    H.eq(0, #calls)
  end)

  it('a server error from the agenda leaves the file as it was', function()
    local path, calls = agenda_session(doc, { { status = 500, body = { error = { message = 'backend' } } } }, 'Dinner')
    local result, err = gcal.with_entry_at_cursor(function(headline)
      return gcal.push(headline)
    end)
    close()
    H.eq(nil, result)
    H.ok(err:find('HTTP 500', 1, true), err)
    H.eq(1, #calls)
    H.eq(doc, H.read(path))
  end)
end)
