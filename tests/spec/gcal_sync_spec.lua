local H = require('helpers')
local Fetch = require('orgmode.gcal.fetch')
local Payload = require('orgmode.gcal.payload')
local OAuth = require('orgmode.gcal.oauth')
local Gcal = require('orgmode.gcal')

local function has(text, part)
  H.ok(text:find(part, 1, true), 'Missing ' .. part .. ' in ' .. text)
end

local function lacks(text, part)
  H.ok(not text:find(part, 1, true), 'Unexpected ' .. part .. ' in ' .. text)
end

local function event(name, extra)
  return vim.tbl_extend('force', {
    id = name,
    summary = name,
    etag = '"1"',
    start = { date = '2030-03-04' },
    ['end'] = { date = '2030-03-05' },
  }, extra or {})
end
local function page(token, ...)
  return { items = { ... }, nextSyncToken = token }
end

local function test(name, fn)
  it(name, function()
    local path = H.tmp_org('* Notes\n')
    local dir = vim.fn.tempname()
    local opts = {
      sync_directory = dir,
      incremental = true,
      api = 'https://calendar.invalid',
      urlencode = OAuth.urlencode,
      calendars = { ['test@calendar'] = path },
      now = Fetch.parse_time('2030-03-01T10:00:00Z'),
    }
    local calls = {}
    local function run(...)
      local replies = { ... }
      opts.request = function(url)
        table.insert(calls, url)
        local next_page = assert(table.remove(replies, 1), 'unexpected request ' .. url)
        if type(next_page) == 'number' then
          return nil, 'HTTP ' .. next_page, next_page
        end
        return next_page
      end
      return Fetch.run(opts)
    end
    local ok, err = pcall(fn, opts, run, calls, path)
    pcall(vim.cmd, 'silent! %bwipeout!')
    vim.fn.delete(dir, 'rf')
    if not ok then
      error(err, 0)
    end
  end)
end

describe('incremental Google Calendar fetch', function()
  test('reuses the final sync token on every page and writes owner-only state', function(opts, run, calls, path)
    assert(run({ items = { event('A') }, nextPageToken = 'p/2', nextSyncToken = 'wrong' }, page('tok+1/=', event('B'))))
    has(calls[1], '&timeMin=')
    has(calls[2], 'pageToken=p%2F2')
    local files = vim.fn.glob(opts.sync_directory .. '/*', false, true)
    H.eq(1, #files)
    H.eq('rw-------', vim.fn.getfperm(files[1]))
    local r =
      assert(run({ items = { { id = 'A', status = 'cancelled' } }, nextPageToken = 'two' }, page('t2', event('C'))))
    H.eq({ 'test@calendar' }, r.incremental)
    for i = 3, 4 do
      has(calls[i], '&syncToken=tok%2B1%2F%3D')
      lacks(calls[i], 'timeMin')
      lacks(calls[i], 'timeMax')
    end
    has(calls[4], '&pageToken=two')
    lacks(H.read(path), '* A')
    has(H.read(path), '* B')
    has(H.read(path), '* C')
    assert(run(page('t3')))
    has(calls[5], 'syncToken=t2')
  end)

  test('a dry run creates no state and does not consume an existing token', function(opts, run, calls, path)
    opts.dry_run = true
    assert(run(page('noop', event('A'))))
    H.eq(0, vim.fn.isdirectory(opts.sync_directory))
    opts.dry_run = false
    assert(run(page('initial')))
    opts.dry_run = true
    assert(run(page('noop', event('B'))))
    opts.dry_run = false
    assert(run(page('ok')))
    has(calls[4], 'syncToken=initial')
    H.eq('* Notes\n', H.read(path))
  end)

  test('410 mid-pagination discards partial results and retries once with the window', function(_, run, calls, path)
    assert(run(page('old')))
    local r = assert(run({ items = { event('Ignore') }, nextPageToken = 'p2' }, 410, page('new', event('Keep'))))
    H.eq({ 'test@calendar' }, r.reset)
    has(calls[3], 'syncToken=old')
    lacks(calls[4], 'syncToken')
    has(calls[4], '&timeMin=')
    lacks(H.read(path), 'Ignore')
    has(H.read(path), 'Keep')
    assert(run(page('final')))
    has(calls[5], 'syncToken=new')
    local result = run(410, 410)
    H.eq(nil, result)
  end)

  test(
    'missing tokens, bad pages, failed requests and token loops leave the checkpoint intact',
    function(_, run, calls, path)
      assert(run(page('before')))
      H.eq(nil, (run({ items = { event('New') } })))
      H.eq(nil, (run({ items = { { summary = 'no id' } }, nextSyncToken = 'bad' })))
      H.eq(nil, (run({ items = { event('Bad') }, nextPageToken = 'p' }, 503)))
      H.eq(nil, (run({ items = {}, nextPageToken = 'loop' }, { items = {}, nextPageToken = 'loop' })))
      H.eq('* Notes\n', H.read(path))
      assert(run(page('after')))
      has(calls[#calls], 'syncToken=before')
    end
  )

  test('daily window changes, explicit full fetch and query changes invalidate the token', function(opts, run, calls)
    assert(run(page('one')))
    opts.now = opts.now + 86400
    assert(run(page('two')))
    opts.full = true
    assert(run(page('three')))
    opts.full = nil
    opts.days_ahead = 365
    assert(run(page('four')))
    opts.recurring = 'series'
    assert(run(page('five')))
    for _, url in ipairs(calls) do
      has(url, 'timeMin=')
    end
    has(calls[5], 'singleEvents=false')
  end)

  test('ignores new events outside the window but reconciles moved existing entries', function(_, run, _, path)
    assert(run(page('a', event('old'))))
    local future = { start = { date = '2040-03-04' }, ['end'] = { date = '2040-03-05' }, etag = '"2"' }
    assert(
      run(
        page(
          'b',
          event('old', future),
          event('future', future),
          event('past', { start = { date = '2000-03-02' }, ['end'] = { date = '2000-03-03' } })
        )
      )
    )
    local text = H.read(path)
    has(text, '2040-03-04')
    lacks(text, 'future')
    lacks(text, 'past')
  end)

  test('unsaved buffers hold back the token, including a no-op replay', function(_, run, calls, path)
    assert(run(page('before')))
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { '* Dirty' })
    local r = assert(run(page('new', event('Changed'))))
    H.ok(r.deferred)
    H.ok(assert(run(page('new', event('Changed')))).deferred)
    vim.cmd('silent! bwipeout!')
    assert(run(page('final', event('Changed'))))
    has(calls[4], 'syncToken=before')
    has(H.read(path), 'Changed')
  end)

  test('write failures prevent checkpoint advancement', function(_, run, calls, path)
    assert(run(page('before')))
    local apply = Fetch.apply
    Fetch.apply = function()
      return nil, 'write failed'
    end
    local ok, report = pcall(run, page('new', event('Changed')))
    Fetch.apply = apply
    H.ok(ok)
    H.eq({ 'write failed' }, report.errors)
    H.eq('* Notes\n', H.read(path))
    assert(run(page('final')))
    has(calls[3], 'syncToken=before')
  end)

  test(
    'two calendars keep independent tokens and a failed second request writes neither',
    function(opts, run, calls, path)
      opts.calendars.other = H.tmp_org('')
      assert(run(page('one'), page('two')))
      H.eq(nil, (run(page('wrong', event('Ignored')), 403)))
      H.eq('', H.read(opts.calendars.other))
      assert(run(page('three'), page('four')))
      has(calls[5], 'syncToken=one')
      has(calls[6], 'syncToken=two')
      H.eq('* Notes\n', H.read(path))
    end
  )
end)

local metadata = {
  attendees = { { email = 'guest@example.com', responseStatus = 'accepted' }, { email = 'second@example.org' } },
  colorId = '4',
  transparency = 'transparent',
  reminders = {
    useDefault = false,
    overrides = { { method = 'email', minutes = 90 }, { method = 'popup', minutes = 5 } },
  },
}
local function entry()
  return Fetch.new_entry(event('Example', metadata), { calendar_id = 'cal' })
end

describe('Google metadata round trips', function()
  it('writes guest addresses, colors, transparency and both reminder methods', function()
    local lines = entry()
    H.eq('guest@example.com second@example.org', Fetch.get_property(lines, 'ATTENDEES'))
    H.eq('4', Fetch.get_property(lines, 'COLOR_ID'))
    H.eq('transparent', Fetch.get_property(lines, 'TRANSPARENCY'))
    H.eq('email=90 5', Fetch.get_property(lines, 'REMINDERS'))
  end)
  it('an unrelated edit leaves RSVP details with Google, an edited guest list is explicit', function()
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(table.concat(entry(), '\n') .. '\n')))
    local function plan()
      return assert(Gcal.plan(require('orgmode').files:get_closest_headline(), { force = true })).body
    end
    local body = plan()
    H.eq(nil, body.attendees)
    H.eq(metadata.reminders, body.reminders)
    H.eq('4', body.colorId)
    H.eq('transparent', body.transparency)
    require('orgmode').files:get_closest_headline():set_property('ATTENDEES', 'third@example.org')
    H.eq({ { email = 'third@example.org' } }, plan().attendees)
    vim.cmd('bwipeout!')
  end)
  it('does not truncate partially returned attendee lists and handles removed fields', function()
    local updated = Fetch.update_entry(
      entry(),
      event('Example', {
        etag = '"2"',
        attendeesOmitted = true,
        attendees = { { email = 'first@example.com' } },
        reminders = {
          useDefault = true,
        },
      }),
      {}
    )
    H.eq('guest@example.com second@example.org', Fetch.get_property(updated, 'ATTENDEES'))
    H.eq('default', Fetch.get_property(updated, 'REMINDERS'))
    H.eq(nil, Fetch.get_property(updated, 'COLOR_ID'))
    H.eq(nil, Fetch.get_property(updated, 'TRANSPARENCY'))
    local cleared =
      Fetch.update_entry(updated, event('Example', { etag = '"3"', reminders = { useDefault = false } }), {})
    H.eq('none', Fetch.get_property(cleared, 'REMINDERS'))
    H.eq(nil, Fetch.get_property(cleared, 'ATTENDEES'))
    H.eq(nil, Fetch.get_property(cleared, 'GCAL_ATTENDEES_HASH'))
  end)
  it('supports explicit clearing and rejects unknown reminder methods', function()
    local date = { year = 2030, month = 3, day = 4, date_only = true }
    local body =
      assert(Payload.build({ date = date, title = 'T', attendees = 'none', color = 'default', reminders = 'default' }))
    local text = vim.json.encode(body)
    has(text, '"attendees":[]')
    has(text, '"colorId":null')
    has(text, '"useDefault":true')
    H.eq(nil, (Payload.build({ date = date, title = 'T', reminders = 'other=20' })))
  end)
end)
