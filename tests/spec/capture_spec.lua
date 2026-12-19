-- Capture templates for zoned events.
local H = require('helpers')
local capture = require('orgmode.capture.travel')

local today = { year = 2026, month = 11, day = 30 } -- a Monday

local function when(text)
  local w, err = capture.parse_when(text, today)
  if not w then
    return nil, err
  end
  return ('%04d-%02d-%02d %02d:%02d'):format(w.year, w.month, w.day, w.hour, w.min)
end

--- Run FN with vim.fn.input answering from ANSWERS in order (false = cancel).
local function with_answers(answers, fn)
  local original = vim.fn.input
  local prompts = {}
  local i = 0
  vim.fn.input = function(opts)
    i = i + 1
    table.insert(prompts, opts.prompt)
    local a = answers[i]
    if a == nil or a == false then
      return opts.cancelreturn
    end
    return a
  end
  local ok, result = pcall(fn)
  vim.fn.input = original
  if not ok then
    error(result, 2)
  end
  return result, prompts
end

describe('capture.parse_when', function()
  local cases = {
    { '20:00', '2026-11-30 20:00' },
    { '8:05', '2026-11-30 08:05' },
    { 'today 07:30', '2026-11-30 07:30' },
    { 'tomorrow 09:00', '2026-12-01 09:00' },
    { 'tom 09:00', '2026-12-01 09:00' },
    { '+3 20:00', '2026-12-03 20:00' },
    { '+3d 20:00', '2026-12-03 20:00' },
    { '+0 20:00', '2026-11-30 20:00' },
    { '+40 00:00', '2027-01-09 00:00' },
    { 'mon 10:00', '2026-11-30 10:00' }, -- today counts
    { 'fri 20:00', '2026-12-04 20:00' },
    { 'Friday 20:00', '2026-12-04 20:00' },
    { 'sun 23:59', '2026-12-06 23:59' },
    { '12-05 20:00', '2026-12-05 20:00' },
    { '12/5 20:00', '2026-12-05 20:00' },
    { '11-30 06:00', '2026-11-30 06:00' }, -- today is not "passed"
    { '3-14 15:05', '2027-03-14 15:05' }, -- already passed this year
    { '2028-02-29 12:00', '2028-02-29 12:00' },
    { '  2026-12-05   20:00  ', '2026-12-05 20:00' },
  }
  for _, c in ipairs(cases) do
    it(('%q'):format(c[1]), function()
      H.eq(c[2], (when(c[1])))
    end)
  end

  local bad = { '', 'fri', '2026-12-05', '25:00', '20:60', '2027-02-29 12:00', '13-01 10:00', '0-10 10:00',
    'someday 10:00', 'f 10:00', 'frix 10:00', '+x 10:00', '2026-12-05 8pm' }
  for _, text in ipairs(bad) do
    it(('rejects %q'):format(text), function()
      local w, err = when(text)
      H.eq(nil, w)
      H.ok(type(err) == 'string')
    end)
  end

  it('rolls the year for a date at the end of December seen from January', function()
    local w = capture.parse_when('1-02 10:00', { year = 2026, month = 12, day = 30 })
    H.eq(2027, w.year)
  end)
end)

describe('capture.parse_clock and format_timestamp', function()
  it('parses and rejects clocks', function()
    H.eq({ hour = 5, min = 15 }, capture.parse_clock('5:15'))
    H.eq({ hour = 23, min = 59 }, capture.parse_clock(' 23:59 '))
    H.eq(nil, capture.parse_clock('24:00'))
    H.eq(nil, capture.parse_clock('1200'))
    H.eq(nil, capture.parse_clock(nil))
  end)

  it('formats timestamps exactly as org writes them', function()
    H.eq('<2026-12-05 Sat 20:00>', capture.format_timestamp({ year = 2026, month = 12, day = 5, hour = 20, min = 0 }))
    H.eq('<2026-11-10 Tue 21:50-05:15>',
      capture.format_timestamp({ year = 2026, month = 11, day = 10, hour = 21, min = 50 }, { hour = 5, min = 15 }))
  end)

  it('the weekday agrees with what org parses back', function()
    local Date = require('orgmode.objects.date')
    for offset = 0, 400, 13 do
      local w = capture.parse_when(('+%d 10:00'):format(offset), today)
      local stamp = capture.format_timestamp(w)
      local parsed = Date.from_string(stamp:sub(2, -2))
      H.eq(stamp, parsed:to_wrapped_string(true))
    end
  end)
end)

describe('capture.build', function()
  local w = { year = 2026, month = 12, day = 5, hour = 20, min = 0 }

  it('single time, no calendar configured', function()
    capture.config.calendar_id = nil
    H.eq(table.concat({
      '* Dinner',
      '  SCHEDULED: <2026-12-05 Sat 20:00>',
      '  :PROPERTIES:',
      '  :TIMEZONE: Europe/Lisbon',
      '  :END:',
    }, '\n'), capture.build({ title = 'Dinner', zone = 'Europe/Lisbon', when = w }))
  end)

  it('range with the org-gcal properties the Emacs template wrote', function()
    capture.config.calendar_id = 'someone@example.com'
    H.eq(table.concat({
      '* Dinner',
      '  SCHEDULED: <2026-12-05 Sat 20:00-22:00>',
      '  :PROPERTIES:',
      '  :TIMEZONE: Europe/Lisbon',
      '  :calendar-id: someone@example.com',
      '  :org-gcal-managed: org',
      '  :END:',
    }, '\n'), capture.build({ title = 'Dinner', zone = 'Europe/Lisbon', when = w, end_clock = { hour = 22, min = 0 } }))
    capture.config.calendar_id = nil
  end)

  it('flight adds TIMEZONE_END only when it differs', function()
    local text = capture.build({ title = 'JFK=>LIS', zone = 'America/New_York', zone_end = 'Europe/Lisbon', when = w, end_clock = { hour = 7, min = 0 } })
    H.ok(text:find('\n  :TIMEZONE: America/New_York\n  :TIMEZONE_END: Europe/Lisbon\n', 1, true))
    text = capture.build({ title = 'Hop', zone = 'US/Central', zone_end = 'US/Central', when = w, end_clock = { hour = 21, min = 0 } })
    H.ok(not text:find('TIMEZONE_END', 1, true))
  end)

  it('the built entry parses back with the same schedule and zone', function()
    local text = capture.build({ title = 'JFK=>LIS', zone = 'America/New_York', zone_end = 'Europe/Lisbon', when = w, end_clock = { hour = 7, min = 0 } })
    local file = require('orgmode').files:load_file_sync(H.tmp_org(text .. '\n'))
    local h = file:get_headlines()[1]
    H.eq('JFK=>LIS', h:get_title())
    H.eq('America/New_York', h:get_property('TIMEZONE'))
    H.eq('Europe/Lisbon', h:get_property('TIMEZONE_END'))
    H.eq('<2026-12-05 Sat 20:00-07:00>', h:get_scheduled_date():to_wrapped_string(true))
  end)
end)

describe('capture.entry (prompts)', function()
  -- Specs run as they are declared: the typed prompt is in force up to the
  -- end of this block.
  capture.config.calendar = false

  it('single: asks title, zone, start', function()
    local text, prompts = with_answers({ 'Dinner', 'Europe/Lisbon', '2026-12-05 20:00' }, function()
      return capture.entry('single'):wait()
    end)
    H.ok(text:find('* Dinner\n  SCHEDULED: <2026-12-05 Sat 20:00>\n', 1, true), text)
    H.ok(text:find(':TIMEZONE: Europe/Lisbon', 1, true))
    H.eq(3, #prompts)
    H.eq('Title: ', prompts[1])
  end)

  it('range: also asks the end time', function()
    local text = with_answers({ 'Dinner', 'US/Central', '2026-12-05 20:00', '22:30' }, function()
      return capture.entry('range'):wait()
    end)
    H.ok(text:find('<2026-12-05 Sat 20:00-22:30>', 1, true), text)
  end)

  it('flight: asks both zones', function()
    local text, prompts = with_answers({ 'JFK=>LIS', 'America/New_York', '2026-12-03 21:50', 'Europe/Lisbon', '10:15' }, function()
      return capture.entry('flight'):wait()
    end)
    H.ok(text:find('<2026-12-03 Thu 21:50-10:15>', 1, true), text)
    H.ok(text:find(':TIMEZONE_END: Europe/Lisbon', 1, true))
    H.eq('Departure timezone: ', prompts[2])
    H.eq('End time in Europe/Lisbon (HH:MM): ', prompts[5])
  end)

  it('re-asks after an unknown zone and after a bad time', function()
    local text, prompts = with_answers({ 'X', 'Mars/Olympus', 'UTC', 'whenever', '2026-12-05 20:00' }, function()
      return capture.entry('single'):wait()
    end)
    H.ok(text:find(':TIMEZONE: UTC', 1, true), text)
    H.eq('(unknown zone) Timezone: ', prompts[3])
    H.ok(prompts[5]:find('^%('))
  end)

  it('offers the previously used zone as the default', function()
    local seen
    local original = vim.fn.input
    local answers = { 'Y', 'UTC', '2026-12-05 20:00' }
    local i = 0
    vim.fn.input = function(opts)
      i = i + 1
      if i == 2 then seen = opts.default end
      return answers[i]
    end
    capture.entry('single'):wait()
    vim.fn.input = original
    H.eq('UTC', seen)
  end)

  it('cancelling at any prompt yields a harmless placeholder', function()
    for n = 0, 3 do
      local answers = { 'Dinner', 'UTC', '2026-12-05 20:00', '22:00' }
      for i = n + 1, #answers do answers[i] = false end
      local text = with_answers(answers, function()
        return capture.entry('range'):wait()
      end)
      H.ok(text:find('^%* %(capture cancelled'), text)
    end
  end)

  it('gives up after three bad answers', function()
    local text = with_answers({ 'Dinner', 'A/B', 'C/D', 'E/F', 'UTC' }, function()
      return capture.entry('single'):wait()
    end)
    H.ok(text:find('^%* %(capture cancelled'), text)
  end)

  it('a percent sign in the title survives template substitution', function()
    local text = with_answers({ '50% off', 'UTC', '2026-12-05 20:00' }, function()
      return capture.entry('single'):wait()
    end)
    local template = "%(return require('orgmode.capture.travel').entry('single'))"
    H.eq('* 50% off', (template:gsub(vim.pesc(template), text)):match('^[^\n]+'))
  end)
end)

describe('capture.templates and zone completion', function()
  it('defines t, T and F, accepted by nvim-orgmode', function()
    local Template = require('orgmode.capture.template')
    local templates = capture.templates({ target = '/tmp/x.org' })
    for _, key in ipairs({ 't', 'T', 'F' }) do
      H.ok(Template:new(templates[key]))
      H.eq('/tmp/x.org', templates[key].target)
    end
  end)

  it('the template expression runs the way nvim-orgmode evaluates it', function()
    local expression = capture.templates().T.template
    local snippet = expression:match('^%%%((.*)%)$')
    capture.config.calendar = false
    local text = with_answers({ 'Dinner', 'UTC', '2026-12-05 20:00', '21:00' }, function()
      return load(snippet)():wait()
    end)
    capture.config.calendar = true
    H.ok(text:find('<2026-12-05 Sat 20:00-21:00>', 1, true), tostring(text))
  end)

  it('completes configured zones first, then any system zone', function()
    H.eq(capture.config.zones, capture.complete_zone(''))
    H.eq({ 'Europe/Lisbon' }, capture.complete_zone('lisb'))
    local tokyo = capture.complete_zone('toky')
    H.ok(vim.tbl_contains(tokyo, 'Asia/Tokyo'), vim.inspect(tokyo))
    H.eq('Europe/London', capture.complete_zone('lon')[1])
    H.eq({}, capture.complete_zone('zzzzzz'))
  end)
end)

describe('capture end to end through nvim-orgmode', function()
  it('opens the flight template, refiles it, and the entry lands in the target file', function()
    local target = H.tmp_org('* Existing\n')
    local org = require('orgmode')
    local Template = require('orgmode.capture.template')
    local Date = require('orgmode.objects.date')
    local today = Date.today
    Date.today = function()
      return Date.from_string('2030-03-06')
    end
    local confirm = vim.fn.confirm
    vim.fn.confirm = function() return 1 end

    local ok, err = pcall(function()
      with_answers({ 'JFK=>LIS', 'America/New_York', '21:50', 'Europe/Lisbon', '10:15' }, function()
        -- open() resolves when the capture is closed, so wait for its content instead
        org.capture:open_template(Template:new(capture.templates({ target = target }).F))
        -- The calendar window opens on "today": accept that day.
        local function in_calendar()
          return vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ':t') == 'orgcalendar'
        end
        vim.wait(3000, in_calendar, 20)
        H.ok(in_calendar(), 'the calendar did not open')
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<CR>', true, false, true), 'mx', false)
        vim.wait(3000, function()
          return (vim.api.nvim_buf_get_lines(0, 0, 1, false)[1] or ''):find('JFK', 1, true) ~= nil
        end, 20)
      end)
      local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
      H.eq('* JFK=>LIS', lines[1])
      H.eq('  SCHEDULED: <2030-03-06 Wed 21:50-10:15>', lines[2])
      org.capture:refile()
      vim.wait(3000, function() return H.read(target):find('JFK=>LIS', 1, true) ~= nil end, 20)
    end)
    vim.fn.confirm = confirm
    Date.today = today
    if not ok then
      pcall(vim.cmd, 'bwipeout!')
      error(err, 0)
    end

    H.eq(table.concat({
      '* Existing',
      '* JFK=>LIS',
      '  SCHEDULED: <2030-03-06 Wed 21:50-10:15>',
      '  :PROPERTIES:',
      '  :TIMEZONE: America/New_York',
      '  :TIMEZONE_END: Europe/Lisbon',
      '  :END:',
      '',
    }, '\n'), H.read(target))

    -- and the agenda shows it converted, with its arrival line
    local agenda = H.agenda_list((H.nvim_agenda_week('2030-03-04', { target })))
    H.ok(agenda:find('2030-03-06 | 20:50-04:15+1 | Scheduled  | JFK=>LIS', 1, true), agenda)
    H.ok(agenda:find('2030-03-07 | 04:15         | Arrives    | JFK=>LIS', 1, true), agenda)
  end)

  capture.config.calendar = true
end)

describe('capture.entry (calendar)', function()
  local Calendar = require('orgmode.objects.calendar')
  local Date = require('orgmode.objects.date')
  local Promise = require('orgmode.utils.promise')

  --- Run FN with the calendar answering PICKED (nil = closed without a choice).
  local function with_calendar(picked, answers, fn)
    local original = Calendar.new
    local opened = {}
    Calendar.new = function(data)
      table.insert(opened, data)
      return {
        open = function()
          -- Resolved later, as the real window does on <CR>.
          return Promise.new(function(resolve)
            vim.schedule(function()
              resolve(picked)
            end)
          end)
        end,
      }
    end
    local ok, text, prompts = pcall(with_answers, answers, fn)
    Calendar.new = original
    if not ok then
      error(text, 2)
    end
    return text, prompts, opened
  end

  it('a day picked in the calendar: the time is then asked for', function()
    local picked = Date.from_string('2027-03-14')
    local text, prompts, opened = with_calendar(picked, { 'Dinner', 'Europe/Lisbon', '20:00', '22:30' }, function()
      return capture.entry('range'):wait()
    end)
    H.ok(text:find('SCHEDULED: <2027-03-14 Sun 20:00-22:30>', 1, true), text)
    H.eq('Start in Europe/Lisbon', opened[1].title)
    H.eq('Start time in Europe/Lisbon (HH:MM): ', prompts[3])
  end)

  it('a day and time picked in the calendar: no time prompt', function()
    local picked = Date.from_string('2027-03-14 20:05')
    local text, prompts = with_calendar(picked, { 'Dinner', 'UTC' }, function()
      return capture.entry('single'):wait()
    end)
    H.ok(text:find('SCHEDULED: <2027-03-14 Sun 20:05>', 1, true), text)
    H.eq(2, #prompts)
  end)

  it('closing the calendar cancels', function()
    local text = with_calendar(nil, { 'Dinner', 'UTC' }, function()
      return capture.entry('single'):wait()
    end)
    H.ok(text:find('^%* %(capture cancelled'), text)
  end)

  it('the template compiles to the entry', function()
    local picked = Date.from_string('2027-03-14 20:05')
    local template = require('orgmode.capture.template'):new(capture.templates({ target = H.tmp_org('') }).t)
    local lines = with_calendar(picked, { '100% Dinner', 'UTC' }, function()
      return template:compile():wait()
    end)
    H.eq('* 100% Dinner', lines[1])
    H.eq('  SCHEDULED: <2027-03-14 Sun 20:05>', lines[2])
  end)
end)
