-- Event bodies sent to Google Calendar.
local H = require('helpers')
local payload = require('orgmode.gcal.payload')
local tz = require('orgmode.objects.tz')

local Date = require('orgmode.objects.date')
local Range = require('orgmode.files.elements.range')

local function d(y, mo, day, h, mi)
  return { year = y, month = mo, day = day, hour = h, min = mi }
end

local function stamp(w, end_clock)
  local text = ('%04d-%02d-%02d'):format(w.year, w.month, w.day)
  if w.hour then
    text = text .. (' %02d:%02d'):format(w.hour, w.min)
  end
  if end_clock then
    text = text .. ('-%02d:%02d'):format(end_clock.hour, end_clock.min)
  end
  return '<' .. text .. '>'
end

--- The date of an entry as the parser builds it from the file: `date`,
--- `end_clock` or `end_wall` as written, `tz` / `tz_end` the entry's zones.
local function to_date(spec)
  local text = stamp(spec.date, spec.end_clock)
  if spec.end_wall then
    text = text .. '--' .. stamp(spec.end_wall)
  end
  return Date.from_org_date(text, {
    zone = spec.tz,
    zone_end = spec.tz_end,
    range = Range:new({ start_line = 1, end_line = 1, start_col = 1, end_col = #text }),
  })[1]
end

local function build(spec)
  return payload.build({
    title = spec.title or 'Event',
    date = spec.date and to_date(spec),
    location = spec.location,
    transparency = spec.transparency,
    description = spec.description,
  })
end

describe('gcal payload: timed entries', function()
  it('entry without TIMEZONE uses the machine zone', function()
    local body = assert(build({ date = d(2026, 12, 1, 9, 0), end_clock = { hour = 10, min = 30 } }))
    H.eq({ dateTime = '2026-12-01T09:00:00-06:00', timeZone = 'America/Chicago' }, body.start)
    H.eq({ dateTime = '2026-12-01T10:30:00-06:00', timeZone = 'America/Chicago' }, body['end'])
  end)

  it('entry with TIMEZONE is sent in that zone, not the machine zone', function()
    local body = assert(build({ date = d(2026, 12, 1, 20, 0), end_clock = { hour = 22, min = 30 }, tz = 'Europe/Lisbon' }))
    H.eq({ dateTime = '2026-12-01T20:00:00+00:00', timeZone = 'Europe/Lisbon' }, body.start)
    H.eq({ dateTime = '2026-12-01T22:30:00+00:00', timeZone = 'Europe/Lisbon' }, body['end'])
  end)

  it('uses the summer offset for a summer date', function()
    local body = assert(build({ date = d(2026, 7, 1, 20, 0), end_clock = { hour = 21, min = 0 }, tz = 'Europe/Lisbon' }))
    H.eq('2026-07-01T20:00:00+01:00', body.start.dateTime)
  end)

  it('zone aliases are sent under their canonical name', function()
    local body = assert(build({ date = d(2026, 12, 1, 9, 0), end_clock = { hour = 10, min = 0 }, tz = 'US/Central' }))
    H.eq('America/Chicago', body.start.timeZone)
    body = assert(build({ date = d(2026, 12, 1, 9, 0), end_clock = { hour = 10, min = 0 }, tz = 'US/Eastern' }))
    H.eq('America/New_York', body.start.timeZone)
    H.eq('2026-12-01T09:00:00-05:00', body.start.dateTime)
  end)

  it('flight: start in the departure zone, end in the arrival zone on the arrival date', function()
    local body = assert(build({
      date = d(2026, 12, 3, 21, 50), end_clock = { hour = 10, min = 15 }, tz = 'America/New_York', tz_end = 'Europe/Lisbon',
    }))
    H.eq({ dateTime = '2026-12-03T21:50:00-05:00', timeZone = 'America/New_York' }, body.start)
    H.eq({ dateTime = '2026-12-04T10:15:00+00:00', timeZone = 'Europe/Lisbon' }, body['end'])
  end)

  it('overnight range in one zone ends the next day', function()
    local body = assert(build({ date = d(2026, 11, 10, 21, 50), end_clock = { hour = 5, min = 15 }, tz = 'US/Eastern' }))
    H.eq('2026-11-11T05:15:00-05:00', body['end'].dateTime)
  end)

  it('explicit range end is written in the end zone', function()
    local body = assert(build({
      date = d(2026, 12, 1, 21, 50), end_wall = d(2026, 12, 3, 6, 0), tz = 'America/New_York', tz_end = 'Asia/Tokyo',
    }))
    H.eq({ dateTime = '2026-12-03T06:00:00+09:00', timeZone = 'Asia/Tokyo' }, body['end'])
  end)

  it('a single time becomes a zero-length event', function()
    local body = assert(build({ date = d(2026, 12, 1, 9, 0), tz = 'Europe/Paris' }))
    H.eq(body.start, body['end'])
    H.eq('2026-12-01T09:00:00+01:00', body.start.dateTime)
  end)

  it('the instants sent equal the instants the agenda uses', function()
    local spec = { date = d(2026, 12, 3, 21, 50), end_clock = { hour = 10, min = 15 }, tz = 'America/New_York', tz_end = 'Europe/Lisbon' }
    local date = to_date(spec)
    local ev = { start_utc = date.timestamp, end_utc = date.timestamp_end }
    local body = assert(build(spec))
    local function instant(s)
      local y, mo, day, h, mi, sign, oh, om = s:match('^(%d+)-(%d+)-(%d+)T(%d+):(%d+):00([+-])(%d+):(%d+)$')
      local off = (tonumber(oh) * 3600 + tonumber(om) * 60) * (sign == '-' and -1 or 1)
      return tz.wall_seconds({ year = tonumber(y), month = tonumber(mo), day = tonumber(day), hour = tonumber(h), min = tonumber(mi) }) - off
    end
    H.eq(ev.start_utc, instant(body.start.dateTime))
    H.eq(ev.end_utc, instant(body['end'].dateTime))
  end)

  it('agrees with GNU date on the offset for many zones and months', function()
    for _, zone in ipairs({ 'US/Pacific', 'Europe/London', 'Asia/Kolkata', 'Australia/Sydney', 'America/St_Johns' }) do
      for month = 1, 12 do
        local body = assert(build({ date = d(2027, month, 15, 12, 0), tz = zone }))
        local res = vim.system({ 'date', '-d', ('2027-%02d-15 12:00'):format(month), '+%:z' }, { env = { TZ = zone }, text = true }):wait()
        H.eq(vim.trim(res.stdout), body.start.dateTime:sub(-6), zone .. ' month ' .. month)
      end
    end
  end)
end)

describe('gcal payload: all-day entries', function()
  it('single day: end is the next day (exclusive)', function()
    local body = assert(build({ date = { year = 2026, month = 12, day = 31 } }))
    H.eq({ date = '2026-12-31' }, body.start)
    H.eq({ date = '2027-01-01' }, body['end'])
  end)

  it('multi-day range: end is the day after the last day', function()
    local body = assert(build({ date = { year = 2026, month = 2, day = 26 }, end_wall = { year = 2026, month = 2, day = 28 } }))
    H.eq({ date = '2026-02-26' }, body.start)
    H.eq({ date = '2026-03-01' }, body['end'])
  end)

  it('ignores TIMEZONE for all-day entries', function()
    local body = assert(build({ date = { year = 2026, month = 12, day = 5 }, tz = 'Asia/Tokyo' }))
    H.eq({ date = '2026-12-05' }, body.start)
  end)

  it('rejects a range that ends before it starts', function()
    local body, err = build({ date = { year = 2026, month = 12, day = 5 }, end_wall = { year = 2026, month = 12, day = 4 } })
    H.eq(nil, body)
    H.eq('end is before start', err)
  end)
end)

describe('gcal payload: other fields and errors', function()
  it('includes location, transparency and description only when present', function()
    local body = assert(build({ date = d(2026, 12, 1, 9, 0), location = 'Rua 1', transparency = 'transparent', description = 'Notes' }))
    H.eq('Rua 1', body.location)
    H.eq('transparent', body.transparency)
    H.eq('Notes', body.description)
    body = assert(build({ date = d(2026, 12, 1, 9, 0), location = '', description = '' }))
    H.eq(nil, body.location)
    H.eq(nil, body.description)
    H.eq(nil, body.transparency)
  end)

  it('keeps unicode titles intact through JSON encoding', function()
    local body = assert(build({ title = 'Jantar @ Café — São João', date = d(2026, 12, 1, 9, 0) }))
    H.eq('Jantar @ Café — São João', vim.json.decode(vim.json.encode(body)).summary)
  end)

  it('reports a missing title and a missing date', function()
    H.eq('entry has no title', select(2, build({ title = '  ', date = d(2026, 12, 1, 9, 0) })))
    H.eq('entry has no scheduled date', select(2, build({ title = 'X' })))
  end)

  it('rejects a timed range that ends before it starts', function()
    local body, err = build({ date = d(2026, 12, 2, 10, 0), end_wall = d(2026, 12, 1, 9, 0), tz = 'UTC' })
    H.eq(nil, body)
    H.eq('end is before start', err)
  end)

  it('rejects a timed start with an untimed explicit end', function()
    local body, err = build({ date = d(2026, 12, 1, 9, 0), end_wall = { year = 2026, month = 12, day = 2 } })
    H.eq(nil, body)
    H.eq('a timed start needs a timed end', err)
  end)
end)

describe('tz.canonical', function()
  it('maps aliases and leaves canonical and unknown names alone', function()
    H.eq('America/Chicago', tz.canonical('US/Central'))
    H.eq('America/Chicago', tz.canonical('America/Chicago'))
    H.eq('Europe/Lisbon', tz.canonical('Europe/Lisbon'))
    H.eq('Not/AZone', tz.canonical('Not/AZone'))
  end)
end)

describe('gcal payload: attendees, reminders, colour', function()
  local function with(extra)
    return payload.build(vim.tbl_extend('force', {
      title = 'Event',
      date = to_date({ date = d(2026, 12, 1, 9, 0), end_clock = { hour = 10, min = 30 } }),
    }, extra))
  end

  it('nothing is sent when the properties are missing or empty', function()
    local body = assert(with({ attendees = ' ', reminders = '', color = '' }))
    H.eq(nil, body.attendees)
    H.eq(nil, body.reminders)
    H.eq(nil, body.colorId)
  end)

  it('attendees are sent as addresses; blanks, commas and semicolons separate them', function()
    local body = assert(with({ attendees = 'a@example.com, b@example.org;c@example.net' }))
    H.eq({ { email = 'a@example.com' }, { email = 'b@example.org' }, { email = 'c@example.net' } }, body.attendees)
    local none, err = with({ attendees = 'a@example.com notanaddress' })
    H.eq(nil, none)
    H.ok(err:find('"notanaddress" is not an e-mail address', 1, true), err)
  end)

  it('reminders are minutes before the start; `none` switches them off', function()
    local body = assert(with({ reminders = '10 60' }))
    H.eq({ useDefault = false, overrides = { { method = 'popup', minutes = 10 }, { method = 'popup', minutes = 60 } } }, body.reminders)
    H.eq({ useDefault = false }, assert(with({ reminders = 'None' })).reminders)
    local none, err = with({ reminders = '10 soon' })
    H.eq(nil, none)
    H.ok(err:find('"soon" is not a number of minutes', 1, true), err)
    none, err = with({ reminders = '1 2 3 4 5 6' })
    H.eq(nil, none)
    H.ok(err:find('at most five', 1, true), err)
    none = with({ reminders = '99999' })
    H.eq(nil, none)
  end)

  it('the colour is one of 1 to 11', function()
    H.eq('5', assert(with({ color = ' 5 ' })).colorId)
    for _, bad in ipairs({ '0', '12', 'red', '2.5' }) do
      local none, err = with({ color = bad })
      H.eq(nil, none)
      H.ok(err:find('COLOR_ID', 1, true), err)
    end
  end)

  it('the body is still valid JSON for Google', function()
    local body = assert(with({ attendees = 'a@example.com', reminders = '15', color = '3' }))
    local decoded = vim.json.decode(vim.json.encode(body))
    H.eq('a@example.com', decoded.attendees[1].email)
    H.eq(15, decoded.reminders.overrides[1].minutes)
    H.eq(false, decoded.reminders.useDefault)
  end)
end)
