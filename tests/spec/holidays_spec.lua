-- Holidays: rule arithmetic, comparison with Emacs, and agenda lines.
local H = require('helpers')
local holidays = require('orgmode.agenda.holidays')
local tz = require('orgmode.objects.tz')

local CHICAGO = { zone = 'America/Chicago' }

--- 'YYYY-MM-DD title' lines for a year, in the form the Emacs oracle prints.
local function lines(year, opts)
  local out = {}
  for _, item in ipairs(holidays.for_year(year, opts or CHICAGO)) do
    local title = item.title
    if item.time then
      local hour = item.time.hour
      title = ('%s %d:%02d%s (%s)'):format(title, hour % 12 == 0 and 12 or hour % 12, item.time.min,
        hour < 12 and 'am' or 'pm', item.abbr)
    end
    table.insert(out, ('%04d-%02d-%02d %s'):format(year, item.month, item.day, title))
  end
  return out
end

local function titles_on(y, m, d, opts)
  local out = {}
  for _, item in ipairs(holidays.on(y, m, d, opts or CHICAGO)) do
    table.insert(out, item.title)
  end
  return table.concat(out, '; ')
end

local function has(year, line, opts)
  return vim.tbl_contains(lines(year, opts), line)
end

describe('holidays rules', function()
  it('nth weekday counts from the start of the month', function()
    H.eq(18, holidays.nth_weekday(2027, 1, 1, 3)) -- third Monday of January
    H.eq(25, holidays.nth_weekday(2027, 11, 4, 4)) -- fourth Thursday of November
    H.eq(1, holidays.nth_weekday(2027, 2, 1, 1)) -- the 1st is itself a Monday
    H.eq(7, holidays.nth_weekday(2027, 3, 0, 1)) -- first Sunday when the 1st is a Monday
  end)

  it('nth weekday counts from the end of the month', function()
    H.eq(31, holidays.nth_weekday(2027, 5, 1, -1)) -- the last day is the last Monday
    H.eq(25, holidays.nth_weekday(2026, 5, 1, -1))
    H.eq(24, holidays.nth_weekday(2027, 5, 1, -2))
    H.eq(29, holidays.nth_weekday(2028, 2, 2, -1)) -- leap day is a Tuesday
  end)

  it('Thanksgiving is the fourth Thursday, not the last', function()
    -- November 2029 has five Thursdays.
    H.eq('Thanksgiving', titles_on(2029, 11, 22))
    H.eq('', titles_on(2029, 11, 29))
  end)

  it('Easter for known years, including the earliest and latest dates', function()
    local function easter(y)
      local m, d = holidays.easter(y)
      return ('%d-%02d'):format(m, d)
    end
    H.eq('3-28', easter(2027))
    H.eq('4-05', easter(2026))
    H.eq('3-22', easter(1818)) -- earliest possible
    H.eq('4-25', easter(1943)) -- latest possible
    H.eq('4-25', easter(2038))
    H.eq('4-23', easter(2000))
    H.eq('4-19', easter(1981)) -- an exception case of the tables
    H.eq('4-18', easter(1954))
  end)

  it('Ash Wednesday can fall in February of a leap year', function()
    H.ok(has(2028, '2028-03-01 Ash Wednesday'))
    H.ok(has(2024, '2024-02-14 Ash Wednesday'))
    H.eq("Valentine's Day; Ash Wednesday", titles_on(2024, 2, 14))
  end)

  it('Hebrew dates for known years', function()
    H.ok(has(2027, '2027-04-22 Passover'))
    H.ok(has(2027, '2027-06-11 Shavuot'))
    H.ok(has(2027, '2027-10-02 Rosh HaShanah 5788'))
    H.ok(has(2027, '2027-10-11 Yom Kippur'))
    H.ok(has(2027, '2027-12-25 Hanukkah'))
    H.ok(has(2024, '2024-12-26 Hanukkah'))
    H.ok(has(2013, '2013-11-28 Hanukkah')) -- coincided with Thanksgiving
    H.eq('Thanksgiving; Hanukkah', titles_on(2013, 11, 28))
  end)

  it('each Hebrew holiday appears exactly once per Gregorian year', function()
    for year = 1990, 2060 do
      local count = {}
      for _, item in ipairs(holidays.for_year(year, { categories = { 'hebrew' } })) do
        local name = item.title:gsub(' %d+$', '')
        count[name] = (count[name] or 0) + 1
      end
      for _, name in ipairs({ 'Passover', 'Shavuot', 'Rosh HaShanah', 'Yom Kippur', 'Sukkot',
        'Shemini Atzeret', 'Simchat Torah', 'Hanukkah' }) do
        H.eq(1, count[name], ('%s in %d'):format(name, year))
      end
    end
  end)

  it('Islamic dates for known years', function()
    H.ok(has(2027, '2027-02-08 Ramadan Begins'))
    H.ok(has(2027, '2027-06-06 Islamic New Year 1449'))
  end)

  it('an Islamic holiday can fall twice in one Gregorian year', function()
    -- The Islamic year is about 11 days shorter, so Ramadan begins in both
    -- January and December of 2030.
    local n = 0
    for _, line in ipairs(lines(2030)) do
      if line:find('Ramadan Begins') then
        n = n + 1
      end
    end
    H.eq(2, n)
    H.ok(has(2030, '2030-01-06 Ramadan Begins'))
    H.ok(has(2030, '2030-12-26 Ramadan Begins'))
  end)

  it('an Islamic new year can be missing from a Gregorian year', function()
    -- 1 Muharram falls on 2008-01-10 and 2008-12-29, so 2009 starts after one
    -- and its own comes in December.
    local seen = {}
    for year = 2007, 2010 do
      for _, line in ipairs(lines(year)) do
        if line:find('Islamic New Year') then
          table.insert(seen, line)
        end
      end
    end
    H.eq(table.concat({
      '2007-01-20 Islamic New Year 1428',
      '2008-01-10 Islamic New Year 1429',
      '2008-12-29 Islamic New Year 1430',
      '2009-12-18 Islamic New Year 1431',
      '2010-12-08 Islamic New Year 1432',
    }, '\n'), table.concat(seen, '\n'))
  end)
end)

describe('holidays clock changes', function()
  local function dst(year, zone)
    local out = {}
    for _, item in ipairs(holidays.for_year(year, { categories = { 'dst' }, zone = zone })) do
      table.insert(out, ('%02d-%02d %s %d:%02d %s'):format(item.month, item.day, item.title,
        item.time.hour, item.time.min, item.abbr))
    end
    return table.concat(out, '\n')
  end

  it('US Central', function()
    H.eq('03-14 Daylight Saving Time Begins 2:00 CST\n11-07 Daylight Saving Time Ends 2:00 CDT',
      dst(2027, 'America/Chicago'))
  end)

  it('follows the rule in force that year, not the current one', function()
    -- Before 2007 the US changed in April and October.
    H.eq('04-02 Daylight Saving Time Begins 2:00 CST\n10-29 Daylight Saving Time Ends 2:00 CDT',
      dst(2006, 'America/Chicago'))
  end)

  it('Europe changes at 01:00 UTC, shown on the local clock', function()
    H.eq('03-28 Daylight Saving Time Begins 2:00 CET\n10-31 Daylight Saving Time Ends 3:00 CEST',
      dst(2027, 'Europe/Paris'))
    H.eq('03-28 Daylight Saving Time Begins 1:00 GMT\n10-31 Daylight Saving Time Ends 2:00 BST',
      dst(2027, 'Europe/London'))
  end)

  it('southern hemisphere: ends in autumn (April), begins in spring (October)', function()
    H.eq('04-04 Daylight Saving Time Ends 3:00 AEDT\n10-03 Daylight Saving Time Begins 2:00 AEST',
      dst(2027, 'Australia/Sydney'))
  end)

  it('a half-hour change', function()
    H.eq('04-04 Daylight Saving Time Ends 2:00 +11\n10-03 Daylight Saving Time Begins 2:00 +1030',
      dst(2027, 'Australia/Lord_Howe'))
  end)

  it('zones without clock changes list nothing', function()
    H.eq('', dst(2027, 'America/Phoenix'))
    H.eq('', dst(2027, 'Asia/Tokyo'))
    H.eq('', dst(2027, 'UTC'))
  end)

  it('a change of standard offset alone is not a clock change', function()
    -- Samoa skipped a day at the end of 2011 while already on summer time.
    for _, item in ipairs(holidays.for_year(2011, { categories = { 'dst' }, zone = 'Pacific/Apia' })) do
      H.ok(not (item.month == 12 and item.day >= 29), 'date-line move listed as a clock change')
    end
  end)

  it('an unknown zone lists nothing instead of failing', function()
    H.eq('', dst(2027, 'Nowhere/Nothing'))
  end)

  it('uses the configured zone, then the machine zone', function()
    local saved = holidays.config.zone
    holidays.config.zone = 'Europe/Paris'
    local paris = holidays.for_year(2027, { categories = { 'dst' } })
    holidays.config.zone = saved
    H.eq(28, paris[1].day)
    local here = holidays.for_year(2027, { categories = { 'dst' } })
    H.eq(14, here[1].day) -- the suite runs in America/Chicago
  end)
end)

describe('holidays options', function()
  it('categories select and order the groups', function()
    H.eq('Christmas; Hanukkah', titles_on(2027, 12, 25))
    H.eq('Hanukkah; Christmas', titles_on(2027, 12, 25, { categories = { 'hebrew', 'christian' } }))
    H.eq('Christmas', titles_on(2027, 12, 25, { categories = { 'christian' } }))
    H.eq('', titles_on(2027, 12, 25, { categories = {} }))
  end)

  it('an unknown category is an error', function()
    local ok, err = pcall(holidays.for_year, 2027, { categories = { 'martian' } })
    H.ok(not ok)
    H.ok(tostring(err):find('unknown category "martian"', 1, true), tostring(err))
  end)

  it('extra holidays: yearly and single-year', function()
    local opts = { categories = { 'general' }, extra = {
      { month = 3, day = 14, title = 'Pi Day' },
      { year = 2027, month = 7, day = 4, title = 'Family reunion' },
    } }
    H.eq('Pi Day', titles_on(2027, 3, 14, opts))
    H.eq('Pi Day', titles_on(2028, 3, 14, opts))
    H.eq('Independence Day; Family reunion', titles_on(2027, 7, 4, opts))
    H.eq('Independence Day', titles_on(2028, 7, 4, opts))
  end)

  it('the year list is in date order', function()
    for _, year in ipairs({ 2024, 2027, 2030 }) do
      local prev = 0
      for _, item in ipairs(holidays.for_year(year, CHICAGO)) do
        local n = item.month * 100 + item.day
        H.ok(n >= prev, ('%d: %s out of order'):format(year, item.title))
        prev = n
        H.eq(year, item.year)
        H.ok(item.day >= 1 and item.day <= 31 and item.month >= 1 and item.month <= 12)
      end
    end
  end)

  it('every listed date exists in the calendar', function()
    for year = 2020, 2040 do
      for _, item in ipairs(holidays.for_year(year, CHICAGO)) do
        local y, m, d = tz.civil_from_days(tz.days_from_civil(year, item.month, item.day))
        H.eq(('%d-%d-%d'):format(year, item.month, item.day), ('%d-%d-%d'):format(y, m, d))
      end
    end
  end)

  it('repeated calls return the cached list', function()
    local a = holidays.for_year(2031, CHICAGO)
    H.ok(a == holidays.for_year(2031, CHICAGO))
    holidays.clear_cache()
    H.ok(a ~= holidays.for_year(2031, CHICAGO))
  end)

  it('format: plain and timed', function()
    H.eq('Thanksgiving', holidays.format({ title = 'Thanksgiving' }))
    H.eq(' 2:00...... Daylight Saving Time Begins (CST)',
      holidays.format({ title = 'Daylight Saving Time Begins', time = { hour = 2, min = 0 }, abbr = 'CST' }))
    H.eq('13:05...... X', holidays.format({ title = 'X', time = { hour = 13, min = 5 } }))
  end)
end)

describe('holidays compared with Emacs', function()
  local function arithmetic() return true end

  local function emacs_lines(from, to, keep)
    local seen, out = {}, {}
    for line in H.emacs({ '--eval', ('(oracle-holidays %d %d)'):format(from, to) }):gmatch('[^\n]+') do
      if line:match('^%d%d%d%d%-') and not seen[line] and arithmetic(line) and (not keep or keep(line)) then
        seen[line] = true
        table.insert(out, line)
      end
    end
    table.sort(out)
    return out
  end

  local function lua_lines(from, to, keep)
    local out = {}
    for year = from, to do
      for _, line in ipairs(lines(year)) do
        if not keep or keep(line) then
          table.insert(out, line)
        end
      end
    end
    table.sort(out)
    return out
  end

  it('every holiday from 2007 to 2100 (current US clock-change rule)', function()
    local e, l = emacs_lines(2007, 2100), lua_lines(2007, 2100)
    H.ok(#e > 3000, 'oracle returned too little: ' .. #e)
    H.eq(table.concat(e, '\n'), table.concat(l, '\n'))
  end)

  it('everything not tied to the clock from 1900 to 2006 and 2101 to 2200', function()
    -- Emacs applies today's US rule to every year; the zone database has the
    -- rule each year really used, so clock changes are left out here.
    -- The same goes for the clock time of equinoxes and solstices.
    local function keep(line)
      return not (line:find('Daylight Saving') or line:find('Equinox') or line:find('Solstice'))
    end
    H.eq(table.concat(emacs_lines(1900, 2006, keep), '\n'), table.concat(lua_lines(1900, 2006, keep), '\n'))
    H.eq(table.concat(emacs_lines(2101, 2200, keep), '\n'), table.concat(lua_lines(2101, 2200, keep), '\n'))
  end)
end)

describe('holidays in the agenda', function()
  local doc = table.concat({
    '* TODO Buy turkey',
    '  SCHEDULED: <2027-11-25 Thu>',
    '* Dinner',
    '  SCHEDULED: <2027-11-25 Thu 17:00-19:00>',
    '* Parade <2027-11-25 Thu>',
    '',
  }, '\n')

  local function agenda(start, text, opts)
    local path = H.tmp_org(text)
    return H.nvim_agenda_week(start, { path }, vim.tbl_extend('force', { skip = false, holidays = true }, opts or {}))
  end

  it('a holiday is listed under its day, after the entries', function()
    local text = agenda('2027-11-22', doc)
    local day, after = {}, false
    for line in (text .. '\n'):gmatch('(.-)\n') do
      if line:match('^Thursday') then
        after = true
      elseif line:match('^%a') then
        after = false
      elseif after then
        table.insert(day, line)
      end
    end
    H.eq('  Diary:      Thanksgiving', day[#day])
    H.ok(#day >= 4, 'entries missing: ' .. text)
    local n = select(2, text:gsub('Thanksgiving', ''))
    H.eq(1, n)
  end)

  it('same entries and holidays as Emacs for a week with a holiday', function()
    local path = H.tmp_org(doc)
    local emacs = H.emacs_agenda_week('2027-11-22', { path }, { holidays = true })
    local nvim = H.nvim_agenda_week('2027-11-22', { path }, { skip = false, zones = false, holidays = true })
    H.ok(emacs:find('Thanksgiving'), emacs)
    H.eq(H.agenda_set(emacs), H.agenda_set(nvim))
  end)

  it('same as Emacs for a week with a clock change and several holidays', function()
    local path = H.tmp_org('* Call <2027-03-17 Wed 10:00>\n')
    local emacs = H.emacs_agenda_week('2027-03-14', { path }, { holidays = true })
    local nvim = H.nvim_agenda_week('2027-03-14', { path }, { skip = false, zones = false, holidays = true })
    H.ok(emacs:find('Daylight Saving Time Begins'), emacs)
    H.eq(H.agenda_set(emacs), H.agenda_set(nvim))
  end)

  it('same as Emacs for a week with an equinox, a Bahá’í and a Christian holiday', function()
    local path = H.tmp_org('* Call <2027-03-17 Wed 10:00>\n* TODO Taxes\n  DEADLINE: <2027-03-20 Sat>\n')
    local emacs = H.emacs_agenda_week('2027-03-15', { path }, { holidays = true })
    local nvim = H.nvim_agenda_week('2027-03-15', { path }, { skip = false, zones = false, holidays = true })
    H.ok(emacs:find('Vernal Equinox') and emacs:find('Naw%-Ruz'), emacs)
    H.eq(H.agenda_set(emacs), H.agenda_set(nvim))
  end)

  it('same as Emacs for the week of Chinese New Year and Ramadan', function()
    local path = H.tmp_org('* Nothing dated\n')
    local emacs = H.emacs_agenda_week('2027-02-01', { path }, { holidays = true })
    local nvim = H.nvim_agenda_week('2027-02-01', { path }, { skip = false, zones = false, holidays = true })
    H.ok(emacs:find('Chinese New Year %(Ding%-Wei%)'), emacs)
    H.eq(H.agenda_set(emacs), H.agenda_set(nvim))
  end)

  it('a day without entries still shows its holiday', function()
    local text = agenda('2027-08-02', '* Nothing here\n')
    H.ok(not text:find('Diary:'), text)
    text = agenda('2027-06-28', '* Nothing here\n')
    H.ok(text:find('Sunday%s+0?4 July 2027\n  Diary:      Independence Day'), text)
  end)

  it('holidays are off when the option is off', function()
    local config = require('orgmode.config').opts
    local saved = config.org_agenda_include_holidays
    config.org_agenda_include_holidays = false
    local ok, text = pcall(agenda, '2027-11-22', doc)
    config.org_agenda_include_holidays = saved
    H.ok(ok, tostring(text))
    H.ok(not text:find('Thanksgiving'), text)
  end)

  it('agenda keys on a holiday line do nothing harmful', function()
    local path = H.tmp_org(doc)
    local config = require('orgmode.config').opts
    require('orgmode').files:load(true):wait(20000)
    require('orgmode.api.agenda').agenda({ span = 'week', from = '2027-11-22', org_agenda_files = { path } })
    vim.wait(5000, function() return vim.bo.filetype == 'orgagenda' end, 20)
    H.eq(true, config.org_agenda_include_holidays)
    local row = vim.fn.search('Thanksgiving', 'w')
    H.ok(row > 0, 'holiday line not found')
    local before = H.read(path)
    for _, action in ipairs({ 'switch_to_item', 'change_todo_state', 'set_priority', 'toggle_archive_tag' }) do
      pcall(function()
        require('orgmode').agenda[action](require('orgmode').agenda)
      end)
      vim.wait(50)
      if vim.bo.filetype ~= 'orgagenda' then
        break
      end
    end
    vim.cmd('silent! %bwipeout!')
    H.eq(before, H.read(path))
  end)
end)
