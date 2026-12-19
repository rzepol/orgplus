-- Astronomical holidays (equinoxes and solstices, Chinese New Year, Bahá'í),
-- checked against Emacs (solar.el, cal-china.el, cal-bahai.el) and against
-- values written down from it, so the spot checks hold without Emacs too.
local H = require('helpers')
local A = require('orgmode.agenda.holidays_astro')
local tz = require('orgmode.objects.tz')

local FROM, TO = 1950, 2150

local function sorted(list)
  table.sort(list)
  return list
end

local function date_lines(year, items)
  local out = {}
  for _, h in ipairs(items) do
    table.insert(out, ('%04d-%02d-%02d %s'):format(year, h.month, h.day, h.title))
  end
  return out
end

--- 'YYYY-MM-DD title H:MMam (ABBR)' as Emacs prints a season change in ZONE.
local function season_line(zone, e)
  local w = zone:to_wall(math.floor(e.utc / 60 + 0.5) * 60)
  return ('%04d-%02d-%02d %s %d:%02d%s (%s)'):format(
    w.year, w.month, w.day, e.title, (w.hour + 11) % 12 + 1, w.min, w.hour >= 12 and 'pm' or 'am', w.abbr
  )
end

--- 'YYYY-MM-DD HH:MM title' in UTC, rounded to the minute.
local function utc_line(e)
  local t = math.floor(e.utc / 60 + 0.5) * 60
  local y, m, d = tz.civil_from_days(math.floor(t / 86400))
  local s = t % 86400
  return ('%04d-%02d-%02d %02d:%02d %s'):format(y, m, d, math.floor(s / 3600), math.floor(s % 3600 / 60), e.title)
end

-- Every default Emacs holiday of FROM..TO, once per run (about 7 seconds).
local oracle_lines
local function oracle(pattern)
  if not oracle_lines then
    oracle_lines = {}
    local seen = {}
    local text = H.emacs({ '--eval', ('(oracle-holidays %d %d)'):format(FROM, TO) })
    for line in text:gmatch('[^\n]+') do
      if not seen[line] then
        seen[line] = true
        table.insert(oracle_lines, line)
      end
    end
  end
  local out = {}
  for _, line in ipairs(oracle_lines) do
    if line:find(pattern) then
      table.insert(out, line)
    end
  end
  return sorted(out)
end

local function lines(text)
  local out = {}
  for line in text:gmatch('[^\n]+') do
    table.insert(out, line)
  end
  return out
end

--- Compare two sorted lists of lines; on a mismatch show the first few.
local function same_lines(expected, actual, what)
  H.ok(#expected > 0, what .. ': the oracle returned nothing')
  H.eq(table.concat(expected, '\n'), table.concat(actual, '\n'), what .. ' differ from Emacs')
end

local function abs_day(y, m, d)
  return tz.days_from_civil(y, m, d) + 719163
end

---------------------------------------------------------------------------

describe('holidays_astro equinoxes and solstices', function()
  it('returns the four season changes in date order', function()
    for _, year in ipairs({ 1950, 1999, 2026, 2150 }) do
      local list = A.equinoxes_solstices(year)
      H.eq(4, #list)
      H.eq({ 'Vernal Equinox', 'Summer Solstice', 'Autumnal Equinox', 'Winter Solstice' },
        vim.tbl_map(function(e) return e.title end, list))
      for i = 2, 4 do
        H.ok(list[i].utc > list[i - 1].utc, 'not in date order')
      end
      H.eq({ 3, 6, 9, 12 }, vim.tbl_map(function(e)
        return ({ tz.civil_from_days(math.floor(e.utc / 86400)) })[2]
      end, list))
    end
  end)

  it('gives the known UTC minutes', function()
    local expected = {
      [1950] = { '1950-03-21 04:35', '1950-06-21 23:36', '1950-09-23 14:44', '1950-12-22 10:13' },
      [2000] = { '2000-03-20 07:35', '2000-06-21 01:47', '2000-09-22 17:27', '2000-12-21 13:37' },
      [2026] = { '2026-03-20 14:44', '2026-06-21 08:24', '2026-09-23 00:04', '2026-12-21 20:49' },
      [2150] = { '2150-03-20 16:00', '2150-06-21 07:28', '2150-09-23 00:27', '2150-12-21 23:20' },
    }
    for year, want in pairs(expected) do
      local got = {}
      for _, e in ipairs(A.equinoxes_solstices(year)) do
        table.insert(got, (utc_line(e):sub(1, 16)))
      end
      H.eq(want, got)
    end
  end)

  it('returns unrounded instants', function()
    local want = { 1774017868.181518, 1782030227.586798, 1790121862.083350, 1797886144.429386 }
    for i, e in ipairs(A.equinoxes_solstices(2026)) do
      H.ok(math.abs(e.utc - want[i]) < 1e-3, ('season %d of 2026: %.6f'):format(i, e.utc))
      H.ok(e.utc ~= math.floor(e.utc), 'instant was rounded')
    end
    -- Before 1970 the instants are negative.
    H.ok(math.abs(A.equinoxes_solstices(1950)[1].utc - -624309910.987486) < 1e-3)
  end)

  it('formats in a zone the way Emacs prints them', function()
    local chicago = tz.load('America/Chicago')
    local function fmt(year)
      return vim.tbl_map(function(e) return season_line(chicago, e) end, A.equinoxes_solstices(year))
    end
    H.eq({
      '2026-03-20 Vernal Equinox 9:44am (CDT)',
      '2026-06-21 Summer Solstice 3:24am (CDT)',
      '2026-09-22 Autumnal Equinox 7:04pm (CDT)', -- the day before the UTC date
      '2026-12-21 Winter Solstice 2:49pm (CST)',
    }, fmt(2026))
    H.eq({
      '2027-03-20 Vernal Equinox 3:24pm (CDT)',
      '2027-06-21 Summer Solstice 9:10am (CDT)',
      '2027-09-23 Autumnal Equinox 1:00am (CDT)',
      '2027-12-21 Winter Solstice 8:41pm (CST)',
    }, fmt(2027))
    -- 1966: daylight saving had not started by the equinox.
    H.eq('1966-03-20 Vernal Equinox 7:52pm (CST)', fmt(1966)[1])
  end)

  it('the same instant lands on different local dates in different zones', function()
    local e = A.equinoxes_solstices(2026)[3] -- 2026-09-23 00:04 UTC
    H.eq('2026-09-23 Autumnal Equinox 9:04am (JST)', season_line(tz.load('Asia/Tokyo'), e))
    H.eq('2026-09-22 Autumnal Equinox 5:04pm (PDT)', season_line(tz.load('America/Los_Angeles'), e))
  end)

  it('has plausible season and year lengths', function()
    local prev
    for year = 1900, 2200 do
      local list = A.equinoxes_solstices(year)
      for i = 2, 4 do
        local days = (list[i].utc - list[i - 1].utc) / 86400
        H.ok(days > 88.9 and days < 93.8, ('season of %.2f days in %d'):format(days, year))
      end
      if prev then
        for i = 1, 4 do
          local days = (list[i].utc - prev[i].utc) / 86400
          H.ok(math.abs(days - 365.2422) < 0.02, ('tropical year of %.4f days ending %d'):format(days, year))
        end
      end
      prev = list
    end
  end)

  it('hands out fresh tables', function()
    local a = A.equinoxes_solstices(2031)
    local utc = a[1].utc
    a[1].utc, a[1].title = 0, 'changed'
    table.remove(a)
    local b = A.equinoxes_solstices(2031)
    H.eq(4, #b)
    H.eq(utc, b[1].utc)
    H.eq('Vernal Equinox', b[1].title)
    A.clear_cache()
    H.eq(utc, A.equinoxes_solstices(2031)[1].utc)
  end)

  it('does not depend on the zone of the process', function()
    local script = vim.fn.tempname() .. '.lua'
    H.write(script, ([[
      package.path = %q .. package.path
      local A = require('orgmode.agenda.holidays_astro')
      for _, year in ipairs({ 1950, 1987, 2026, 2100 }) do
        for _, e in ipairs(A.equinoxes_solstices(year)) do
          io.stdout:write(('%%.17g %%s\n'):format(e.utc, e.title))
        end
        for _, h in ipairs(A.chinese(year)) do io.stdout:write(h.month, '/', h.day, ' ', h.title, '\n') end
        for _, h in ipairs(A.bahai(year)) do io.stdout:write(h.month, '/', h.day, ' ', h.title, '\n') end
      end
    ]]):format(H.root .. '/lua/?.lua;'))
    local function run(zone)
      local res = vim.system({ 'nvim', '-l', script }, { env = { TZ = zone }, text = true }):wait(30000)
      H.ok(res.code == 0, res.stderr)
      return res.stdout
    end
    local want = {}
    for _, year in ipairs({ 1950, 1987, 2026, 2100 }) do
      for _, e in ipairs(A.equinoxes_solstices(year)) do
        table.insert(want, ('%.17g %s'):format(e.utc, e.title))
      end
      for _, h in ipairs(A.chinese(year)) do table.insert(want, h.month .. '/' .. h.day .. ' ' .. h.title) end
      for _, h in ipairs(A.bahai(year)) do table.insert(want, h.month .. '/' .. h.day .. ' ' .. h.title) end
    end
    want = table.concat(want, '\n') .. '\n'
    for _, zone in ipairs({ 'UTC', 'Asia/Tokyo', 'Pacific/Kiritimati', 'America/St_Johns', 'Asia/Tehran' }) do
      H.eq(want, run(zone), 'results differ under TZ=' .. zone)
    end
  end)

  it('matches Emacs in UTC to the minute, 1600-2400', function()
    local text = H.emacs({ '--eval', [[
      (progn
        (require 'solar)
        (let ((calendar-time-zone nil) (calendar-time-display-form '(24-hours ":" minutes)) (y 1600))
          (while (<= y 2400)
            (dolist (m '(3 6 9 12))
              (let* ((h (car (solar-equinoxes-solstices-1 m y))) (d (car h)))
                (string-match "\\`\\(.*\\) \\([0-9:]+\\)\\'" (cadr h))
                (princ (format "%04d-%02d-%02d %s %s\n" (nth 2 d) (nth 0 d) (nth 1 d)
                               (match-string 2 (cadr h)) (match-string 1 (cadr h))))))
            (setq y (1+ y)))))]] })
    local got = {}
    for year = 1600, 2400 do
      for _, e in ipairs(A.equinoxes_solstices(year)) do
        table.insert(got, utc_line(e))
      end
    end
    H.eq(4 * 801, #got)
    same_lines(sorted(lines(text)), sorted(got), 'UTC season changes')
  end)

  it(('matches the Emacs holiday list in local time, %d-%d'):format(FROM, TO), function()
    -- Emacs takes the daylight saving rules of each year from the zone
    -- database (`calendar-dst-check-each-year-flag`), as tz.lua does, so the
    -- local times agree for the years before the current US rule as well.
    local zone = tz.load(vim.env.TZ or 'America/Chicago')
    local got = {}
    for year = FROM, TO do
      for _, e in ipairs(A.equinoxes_solstices(year)) do
        table.insert(got, season_line(zone, e))
      end
    end
    local want = vim.list_extend(oracle('Equinox'), oracle('Solstice'))
    H.eq(4 * (TO - FROM + 1), #want)
    same_lines(sorted(want), sorted(got), 'local season changes')
  end)
end)

---------------------------------------------------------------------------

describe('holidays_astro chinese new year', function()
  it('gives the known dates and names', function()
    local expected = {
      [1950] = { 2, 17, 'Chinese New Year (Geng-Yin)' },
      [1966] = { 1, 21, 'Chinese New Year (Bing-Wu)' }, -- earliest possible date
      [1985] = { 2, 20, 'Chinese New Year (Yi-Chou)' }, -- latest possible date
      [2000] = { 2, 5, 'Chinese New Year (Geng-Chen)' },
      [2024] = { 2, 10, 'Chinese New Year (Jia-Chen)' },
      [2025] = { 1, 29, 'Chinese New Year (Yi-Si)' },
      [2026] = { 2, 17, 'Chinese New Year (Bing-Wu)' },
      [2027] = { 2, 6, 'Chinese New Year (Ding-Wei)' },
      [2100] = { 2, 9, 'Chinese New Year (Geng-Shen)' },
      [2148] = { 2, 20, 'Chinese New Year (Wu-Shen)' },
      [2150] = { 1, 29, 'Chinese New Year (Geng-Xu)' },
    }
    for year, want in pairs(expected) do
      H.eq({ { month = want[1], day = want[2], title = want[3] } }, A.chinese(year), 'year ' .. year)
    end
  end)

  it('handles a leap month next to the new year (2033/2034)', function()
    -- The leap eleventh month of 2033 starts the list of 2034; the new year
    -- must still be the month numbered 1, not the first or second on the list.
    H.eq({ { month = 1, day = 31, title = 'Chinese New Year (Gui-Chou)' } }, A.chinese(2033))
    H.eq({ { month = 2, day = 19, title = 'Chinese New Year (Jia-Yin)' } }, A.chinese(2034))
    local y2033, y2034 = A.chinese_year(2033), A.chinese_year(2034)
    H.eq(12, #y2033)
    H.eq(13, #y2034)
    H.eq({ 12, 742174 }, y2033[1])
    H.eq({ 11, 742499 }, y2033[12])
    H.eq({ 11.5, 742529 }, y2034[1])
    H.eq({ 12, 742558 }, y2034[2])
    H.eq({ 1, 742588 }, y2034[3])
    H.eq(742588, abs_day(2034, 2, 19))
  end)

  it('numbers an ordinary leap month with a half (2020 has a leap fourth month)', function()
    local numbers = vim.tbl_map(function(e) return e[1] end, A.chinese_year(2020))
    H.eq({ 12, 1, 2, 3, 4, 4.5, 5, 6, 7, 8, 9, 10, 11 }, numbers)
    H.eq({ 4.5, 737568 }, A.chinese_year(2020)[6])
  end)

  it('builds contiguous years of 29- and 30-day months', function()
    local prev_last
    for year = 1900, 2200 do
      local months = A.chinese_year(year)
      H.ok(#months == 12 or #months == 13, ('%d months in %d'):format(#months, year))
      local leaps, ones = 0, 0
      for i, entry in ipairs(months) do
        if entry[1] % 1 ~= 0 then leaps = leaps + 1 end
        if entry[1] == 1 then ones = ones + 1 end
        local before = i > 1 and months[i - 1][2] or prev_last
        if before then
          local len = entry[2] - before
          H.ok(len == 29 or len == 30, ('month of %d days in %d'):format(len, year))
        end
      end
      H.eq(#months - 12, leaps, 'leap months in ' .. year)
      H.eq(1, ones, 'first months in ' .. year)
      H.eq(11, months[#months][1], 'last month of ' .. year)
      prev_last = months[#months][2]
    end
  end)

  it('always falls between January 21 and February 20, once a year', function()
    for year = 1900, 2200 do
      local list = A.chinese(year)
      H.eq(1, #list, 'year ' .. year)
      local key = list[1].month * 100 + list[1].day
      H.ok(key >= 121 and key <= 220, ('%d: %d/%d'):format(year, list[1].month, list[1].day))
    end
  end)

  it('repeats the names every sixty years', function()
    for year = 1950, 2050 do
      H.eq(A.chinese(year)[1].title, A.chinese(year + 60)[1].title)
      H.ok(A.chinese(year)[1].title ~= A.chinese(year + 12)[1].title)
    end
    H.eq('Chinese New Year (Jia-Zi)', A.chinese(1984)[1].title) -- first of the cycle
    H.eq('Chinese New Year (Gui-Hai)', A.chinese(1983)[1].title) -- last of the cycle
  end)

  it('hands out fresh tables', function()
    local a = A.chinese(2026)
    a[1].day = 99
    H.eq(17, A.chinese(2026)[1].day)
  end)

  it(('matches the Emacs holiday list, %d-%d'):format(FROM, TO), function()
    local got = {}
    for year = FROM, TO do
      vim.list_extend(got, date_lines(year, A.chinese(year)))
    end
    local want = oracle('Chinese New Year')
    H.eq(TO - FROM + 1, #want)
    same_lines(want, sorted(got), 'Chinese New Year dates')
  end)

  it('matches the year structure Emacs computes, 1900-2200', function()
    -- `calendar-chinese-compute-year` bypasses the table of precomputed years
    -- in cal-china.el; 1900-1927 also exercise the older Beijing zone.
    local text = H.emacs({ '--eval', [[
      (progn
        (require 'cal-china)
        (let ((y 1900))
          (while (<= y 2200)
            (princ (format "%d:" y))
            (dolist (e (calendar-chinese-compute-year y))
              (princ (format " %s=%d" (car e) (cadr e))))
            (princ "\n")
            (setq y (1+ y)))))]] })
    local got = {}
    for year = 1900, 2200 do
      local parts = {}
      for _, e in ipairs(A.chinese_year(year)) do
        table.insert(parts, (' %s=%d'):format(e[1], e[2]))
      end
      table.insert(got, year .. ':' .. table.concat(parts))
    end
    same_lines(lines(text), got, 'Chinese year structures')
  end)

  it('agrees with the years precomputed in cal-china.el', function()
    local text = H.emacs({ '--eval', [[
      (progn
        (require 'cal-china)
        (dolist (y calendar-chinese-year-cache)
          (princ (format "%d:" (car y)))
          (dolist (e (cdr y))
            (princ (format " %s=%d" (car e) (cadr e))))
          (princ "\n")))]] })
    local n = 0
    for _, line in ipairs(lines(text)) do
      local year = tonumber(line:match('^(%d+):'))
      local parts = {}
      for _, e in ipairs(A.chinese_year(year)) do
        table.insert(parts, (' %s=%d'):format(e[1], e[2]))
      end
      H.eq(line, year .. ':' .. table.concat(parts))
      n = n + 1
    end
    H.ok(n >= 10, 'expected a table of precomputed years, got ' .. n)
  end)
end)

---------------------------------------------------------------------------

describe('holidays_astro bahai', function()
  local function list(year)
    return date_lines(year, A.bahai(year))
  end

  it('uses the fixed rules before the reform (2014 = 171 BE)', function()
    H.eq({
      '2014-03-21 Bahá’í New Year (Naw-Ruz) 171',
      '2014-04-21 First Day of Ridvan',
      '2014-04-29 Ninth Day of Ridvan',
      '2014-05-02 Twelfth Day of Ridvan',
      '2014-05-24 Declaration of the Báb',
      '2014-05-29 Ascension of Bahá’u’lláh',
      '2014-07-10 Martyrdom of the Báb',
      '2014-10-20 Birth of the Báb',
      '2014-11-12 Birth of Bahá’u’lláh',
    }, list(2014))
  end)

  it('uses the equinox and the eighth new moon from the reform on (2015 = 172 BE)', function()
    H.eq({
      '2015-03-21 Bahá’í New Year (Naw-Ruz) 172',
      '2015-04-21 First Day of Ridvan',
      '2015-04-29 Ninth Day of Ridvan',
      '2015-05-02 Twelfth Day of Ridvan',
      '2015-05-24 Declaration of the Báb',
      '2015-05-29 Ascension of Bahá’u’lláh',
      '2015-07-10 Martyrdom of the Báb',
      '2015-11-13 Birth of the Báb',
      '2015-11-14 Birth of Bahá’u’lláh',
    }, list(2015))
  end)

  it('moves every holiday with Naw-Ruz (2033 starts on March 20)', function()
    H.eq({
      '2033-03-20 Bahá’í New Year (Naw-Ruz) 190',
      '2033-04-20 First Day of Ridvan',
      '2033-04-28 Ninth Day of Ridvan',
      '2033-05-01 Twelfth Day of Ridvan',
      '2033-05-23 Declaration of the Báb',
      '2033-05-28 Ascension of Bahá’u’lláh',
      '2033-07-09 Martyrdom of the Báb',
      '2033-10-24 Birth of the Báb',
      '2033-10-25 Birth of Bahá’u’lláh',
    }, list(2033))
  end)

  it('gives the known Naw-Ruz dates and twin birthdays after the reform', function()
    -- { Naw-Ruz day of March, Birth of the Báb month, day }
    local expected = {
      [2015] = { 21, 11, 13 }, [2016] = { 20, 11, 1 }, [2017] = { 20, 10, 21 }, [2018] = { 21, 11, 9 },
      [2019] = { 21, 10, 29 }, [2020] = { 20, 10, 18 }, [2026] = { 21, 11, 10 }, [2027] = { 21, 10, 30 },
      [2034] = { 20, 11, 12 }, [2092] = { 19, nil, nil }, [2096] = { 19, nil, nil },
      [2148] = { 20, 11, 12 }, [2149] = { 20, 11, 1 },
    }
    for year, want in pairs(expected) do
      local items = A.bahai(year)
      H.eq({ month = 3, day = want[1], title = ('Bahá’í New Year (Naw-Ruz) %d'):format(year - 1843) }, items[1])
      if want[2] then
        H.eq({ month = want[2], day = want[3], title = 'Birth of the Báb' }, items[8], 'year ' .. year)
      end
    end
  end)

  it('keeps the titles byte for byte', function()
    local titles = vim.tbl_map(function(h) return h.title end, A.bahai(2026))
    H.eq({
      'Bah\195\161\226\128\153\195\173 New Year (Naw-Ruz) 183',
      'First Day of Ridvan',
      'Ninth Day of Ridvan',
      'Twelfth Day of Ridvan',
      'Declaration of the B\195\161b',
      'Ascension of Bah\195\161\226\128\153u\226\128\153ll\195\161h',
      'Martyrdom of the B\195\161b',
      'Birth of the B\195\161b',
      'Birth of Bah\195\161\226\128\153u\226\128\153ll\195\161h',
    }, titles)
  end)

  it('lists nine holidays in date order with fixed offsets from Naw-Ruz', function()
    -- Days after Naw-Ruz of 13 Jalál, 2 and 5 Jamál, 8 and 13 ‘Aẓamat, 17 Raḥmat.
    local offsets = { 31, 39, 42, 64, 69, 111 }
    for year = 1900, 2200 do
      local items = A.bahai(year)
      H.eq(9, #items, 'year ' .. year)
      local days = vim.tbl_map(function(h) return tz.days_from_civil(year, h.month, h.day) end, items)
      for i = 2, 9 do
        H.ok(days[i] > days[i - 1], 'not in date order in ' .. year)
      end
      for i, offset in ipairs(offsets) do
        H.eq(offset, days[i + 1] - days[1], ('holiday %d of %d'):format(i + 1, year))
      end
      -- October 20 and November 12 before the reform, consecutive days after.
      H.eq(year < 2015 and 23 or 1, days[9] - days[8], 'birthdays apart in ' .. year)
      H.ok(items[1].month == 3 and items[1].day >= 19 and items[1].day <= 21, 'Naw-Ruz of ' .. year)
      if year < 2015 then
        H.eq({ 3, 21, 10, 20, 11, 12 },
          { items[1].month, items[1].day, items[8].month, items[8].day, items[9].month, items[9].day })
      else
        local key = items[8].month * 100 + items[8].day
        H.ok(key >= 1014 and key <= 1113, ('Birth of the Báb on %d in %d'):format(key, year))
      end
    end
  end)

  it('follows Emacs before the Bahá’í era', function()
    H.eq({
      '1844-03-21 Bahá’í New Year (Naw-Ruz) 1',
      '1844-04-21 First Day of Ridvan',
      '1844-04-29 Ninth Day of Ridvan',
      '1844-05-02 Twelfth Day of Ridvan',
      '1844-05-24 Declaration of the Báb',
      '1844-05-29 Ascension of Bahá’u’lláh',
      '1844-07-10 Martyrdom of the Báb',
      '1844-10-20 Birth of the Báb',
      '1844-11-12 Birth of Bahá’u’lláh',
    }, list(1844))
    -- Emacs lists these three for earlier years too, with the year number as computed.
    H.eq({
      '1840-03-21 Bahá’í New Year (Naw-Ruz) -3',
      '1840-10-20 Birth of the Báb',
      '1840-11-12 Birth of Bahá’u’lláh',
    }, list(1840))
  end)

  it('hands out fresh tables', function()
    local a = A.bahai(2026)
    a[1].title = 'changed'
    table.remove(a)
    local b = A.bahai(2026)
    H.eq(9, #b)
    H.eq('Bahá’í New Year (Naw-Ruz) 183', b[1].title)
    A.clear_cache()
    H.eq(b, A.bahai(2026))
  end)

  it(('matches the Emacs holiday list, %d-%d'):format(FROM, TO), function()
    local got = {}
    for year = FROM, TO do
      vim.list_extend(got, list(year))
    end
    local want = {}
    for _, pattern in ipairs({ 'Naw%-Ruz', 'Ridvan', 'of the Báb', 'of Bahá’u’lláh' }) do
      vim.list_extend(want, oracle(pattern))
    end
    H.eq(9 * (TO - FROM + 1), #want)
    same_lines(sorted(want), sorted(got), 'Bahá’í holidays')
  end)

  it('matches the Emacs holiday list around the era and the reform, 1835-1860 and 2005-2025', function()
    local function check(from, to)
      local seen, want = {}, {}
      for line in H.emacs({ '--eval', ('(oracle-holidays %d %d)'):format(from, to) }):gmatch('[^\n]+') do
        if not seen[line] and (line:find('Naw%-Ruz') or line:find('Ridvan') or line:find('of the Báb')
            or line:find('of Bahá’u’lláh')) then
          seen[line] = true
          table.insert(want, line)
        end
      end
      local got = {}
      for year = from, to do
        vim.list_extend(got, list(year))
      end
      same_lines(sorted(want), sorted(got), ('Bahá’í holidays %d-%d'):format(from, to))
    end
    check(1835, 1860)
    check(2005, 2025)
  end)

  it('matches the Naw-Ruz and birthday functions of Emacs, 2015-2600', function()
    local text = H.emacs({ '--eval', [[
      (progn
        (require 'cal-bahai)
        (let ((y 2015))
          (while (<= y 2600)
            (let ((n (calendar-bahai-nawruz-for-gregorian-year y))
                  (b (calendar-bahai-twin-holy-birthdays-for-year (- y 1843))))
              (princ (format "%d %d/%d %d/%d %d/%d\n" y (car n) (cadr n)
                             (car (car b)) (cadr (car b)) (car (cadr b)) (cadr (cadr b)))))
            (setq y (1+ y)))))]] })
    local got = {}
    for year = 2015, 2600 do
      local items = A.bahai(year)
      table.insert(got, ('%d %d/%d %d/%d %d/%d'):format(
        year, items[1].month, items[1].day, items[8].month, items[8].day, items[9].month, items[9].day))
    end
    same_lines(lines(text), got, 'Naw-Ruz and twin birthdays')
  end)
end)
