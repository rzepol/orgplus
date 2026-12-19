-- SPDX-License-Identifier: GPL-3.0-or-later
-- Translated from GNU Emacs by orgplus on 2026-11-30 and modified on 2026-12-09.
-- solar.el, lunar.el: Copyright (C) 1992-1993, 1995, 1997, 2001-2026 Free Software Foundation, Inc.
-- cal-china.el: Copyright (C) 1995, 1997, 2001-2026 Free Software Foundation, Inc.
-- cal-bahai.el: Copyright (C) 2001-2026 Free Software Foundation, Inc.
-- See LICENSE and THIRD_PARTY_NOTICES.md in the project root.

-- The astronomical holidays of the Emacs default list, computed in Lua:
-- equinoxes and solstices (solar.el), Chinese New Year (cal-china.el) and the
-- Bahá'í holidays (cal-bahai.el).
--
-- This is a transliteration of the Emacs Lisp, not an independent
-- implementation: every formula keeps the operand order of the original so
-- the floating-point results are the ones Emacs gets, and the functions carry
-- the names of the Lisp functions they come from. Do not "improve" the
-- astronomy here; the point is to show what Emacs shows.
--
-- Conventions taken over from Emacs:
--   absolute day  days since 0000-12-31 (so 0001-01-01 is 1), possibly fractional
--   astro day     Julian day number = absolute day + 1721424.5
--   time zone     minutes east of UTC (`calendar-time-zone`)
-- None of the three groups uses daylight saving time: the Chinese and Bahá'í
-- code bind the DST rules to nil, and the equinox instants are returned in UTC.
local tz = require('orgmode.objects.tz')

local M = {}

local floor, abs = math.floor, math.abs
local sin, cos, tan, atan, sqrt = math.sin, math.cos, math.tan, math.atan, math.sqrt
local fmod = math.fmod
local pi = math.pi

-- Absolute day number of the Unix epoch day, and the astro day of absolute 0.
local ABS_EPOCH = 719163
local ASTRO_OFFSET = 1721424.5
-- Julian day number of 1970-01-01T00:00Z.
local JD_UNIX = 2440587.5

local DEG = pi / 180 -- what `degrees-to-radians` multiplies by
local RAD = 180 / pi -- what `radians-to-degrees` multiplies by

local function to_abs(y, m, d)
  return tz.days_from_civil(y, m, d) + ABS_EPOCH
end

--- year, month, day of an (integral) absolute day.
local function from_abs(a)
  return tz.civil_from_days(a - ABS_EPOCH)
end

local function year_of_abs(a)
  return (from_abs(a))
end

--- Lisp `mod` on floats: fmod, with the sign of the divisor.
local function fmodf(x, y)
  local r = fmod(x, y)
  if (y < 0 and r > 0) or (y >= 0 and r < 0) then
    r = r + y
  end
  return r
end

--- Lisp `round` of one float: ties go to the even integer.
local function round(x)
  local f = floor(x)
  local d = x - f
  if d > 0.5 then
    return f + 1
  elseif d < 0.5 then
    return f
  end
  return f % 2 == 0 and f or f + 1
end

---------------------------------------------------------------------------
-- solar.el: trigonometry in degrees
---------------------------------------------------------------------------

local function sin_degrees(x)
  return sin(DEG * fmodf(x, 360.0))
end

local function cosine_degrees(x)
  return cos(DEG * fmodf(x, 360.0))
end

local function tangent_degrees(x)
  return tan(DEG * fmodf(x, 360.0))
end

local function xy_to_quadrant(x, y)
  if x > 0 then
    return y > 0 and 1 or 4
  end
  return y > 0 and 2 or 3
end

local function degrees_to_quadrant(angle)
  return 1 + floor(fmodf(angle, 360) / 90)
end

local function arctan(x, quad)
  local deg = RAD * atan(x)
  if quad == 2 or quad == 3 then
    return deg + 180
  elseif quad == 4 then
    return deg + 360
  end
  return deg
end

local function atn2(x, y)
  if x == 0 then
    return y > 0 and 90 or 270
  end
  return arctan(y / x, xy_to_quadrant(x, y))
end

local function arcsin(y)
  local x = sqrt(1 - y * y)
  return atn2(x, y)
end

---------------------------------------------------------------------------
-- solar.el: ephemeris time
---------------------------------------------------------------------------

--- `solar-ephemeris-correction`: Ephemeris Time minus Universal Time, in days.
local function ephemeris_correction(year)
  if 1988 <= year and year < 2020 then
    return (year + -2000 + 67.0) / 60.0 / 60.0 / 24.0
  elseif 1900 <= year and year < 1988 then
    local theta = ((to_abs(year, 7, 1) + ASTRO_OFFSET) - (to_abs(1900, 1, 1) + ASTRO_OFFSET)) / 36525.0
    local theta2 = theta * theta
    local theta3 = theta2 * theta
    local theta4 = theta2 * theta2
    local theta5 = theta3 * theta2
    return -0.00002
      + 0.000297 * theta
      + 0.025184 * theta2
      + -0.181133 * theta3
      + 0.553040 * theta4
      + -0.861938 * theta5
      + 0.677066 * theta3 * theta3
      + -0.212591 * theta4 * theta3
  elseif 1800 <= year and year < 1900 then
    local theta = ((to_abs(year, 7, 1) + ASTRO_OFFSET) - (to_abs(1900, 1, 1) + ASTRO_OFFSET)) / 36525.0
    local theta2 = theta * theta
    local theta3 = theta2 * theta
    local theta4 = theta2 * theta2
    local theta5 = theta3 * theta2
    return -0.000009
      + 0.003844 * theta
      + 0.083563 * theta2
      + 0.865736 * theta3
      + 4.867575 * theta4
      + 15.845535 * theta5
      + 31.332267 * theta3 * theta3
      + 38.291999 * theta4 * theta3
      + 28.316289 * theta4 * theta4
      + 11.636204 * theta4 * theta5
      + 2.043794 * theta5 * theta5
  elseif 1620 <= year and year < 1800 then
    local x = (year - 1600) / 10.0
    return (2.19167 * x * x + -40.675 * x + 196.58333) / 60.0 / 60.0 / 24.0
  end
  local tmp = (to_abs(year, 1, 1) + ASTRO_OFFSET) - 2382148
  local second = tmp * tmp / 41048480.0 - 15
  return second / 60.0 / 60.0 / 24.0
end

--- `solar-ephemeris-time`: T0 is Julian centuries at 0 UT, UT is in hours.
local function ephemeris_time(t0, ut)
  local t1 = t0 + (ut / 24.0) / 36525
  local y = 2000 + 100 * t1
  local dt = 86400 * ephemeris_correction(floor(y))
  return t1 + (dt / 86400) / 36525
end

---------------------------------------------------------------------------
-- solar.el: equinoxes and solstices
---------------------------------------------------------------------------

-- `solar-seasons-data`, from Meeus, 1991, page 167.
local seasons_data = {
  { 485, 324.96, 1934.136 },
  { 203, 337.23, 32964.467 },
  { 199, 342.08, 20.186 },
  { 182, 27.85, 445267.112 },
  { 156, 73.14, 45036.886 },
  { 136, 171.52, 22518.443 },
  { 77, 222.54, 65928.934 },
  { 74, 296.72, 3034.906 },
  { 70, 243.58, 9037.513 },
  { 58, 119.81, 33718.147 },
  { 52, 297.17, 150.678 },
  { 50, 21.02, 2281.226 },
  { 45, 247.54, 29929.562 },
  { 44, 325.15, 31555.956 },
  { 29, 60.93, 4443.417 },
  { 18, 155.12, 67555.328 },
  { 17, 288.79, 4562.452 },
  { 16, 198.04, 62894.029 },
  { 14, 199.76, 31436.921 },
  { 12, 95.39, 14577.848 },
  { 12, 287.11, 31931.756 },
  { 12, 320.81, 34777.259 },
  { 9, 227.73, 1222.114 },
  { 8, 15.45, 16859.074 },
}

--- `solar-mean-equinoxes/solstices`: Julian day of mean equinox/solstice K
--- (0 spring, 1 summer, 2 fall, 3 winter) of YEAR.
local function mean_equinoxes_solstices(k, year)
  local y = year / 1000.0
  local z = (year - 2000) / 1000.0
  if year < 1000 then
    if k == 0 then
      return 1721139.29189 + 365242.13740 * y + 0.06134 * y * y + 0.00111 * y * y * y + -0.00071 * y * y * y * y
    elseif k == 1 then
      return 1721233.25401 + 365241.72562 * y + -0.05323 * y * y + 0.00907 * y * y * y + 0.00025 * y * y * y * y
    elseif k == 2 then
      return 1721325.70455 + 365242.49558 * y + -0.11677 * y * y + -0.00297 * y * y * y + 0.00074 * y * y * y * y
    end
    return 1721414.39987 + 365242.88257 * y + -0.00769 * y * y + -0.00933 * y * y * y + -0.00006 * y * y * y * y
  end
  if k == 0 then
    return 2451623.80984 + 365242.37404 * z + 0.05169 * z * z + -0.00411 * z * z * z + -0.00057 * z * z * z * z
  elseif k == 1 then
    return 2451716.56767 + 365241.62603 * z + 0.00325 * z * z + 0.00888 * z * z * z + -0.00030 * z * z * z * z
  elseif k == 2 then
    return 2451810.21715 + 365242.01767 * z + -0.11575 * z * z + 0.00337 * z * z * z + 0.00078 * z * z * z * z
  end
  return 2451900.05952 + 365242.74049 * z + -0.06223 * z * z + -0.00823 * z * z * z + 0.00032 * z * z * z * z
end

--- The Julian day (Universal Time) that `solar-equinoxes/solstices` computes
--- before it splits it into a date and adds the time zone.
local function equinox_jd(k, year)
  local JDE0 = mean_equinoxes_solstices(k, year)
  local T = (JDE0 - 2451545.0) / 36525
  local W = 35999.373 * T - 2.47
  local delta_lambda = 1 + 0.0334 * cosine_degrees(W) + 0.0007 * cosine_degrees(2 * W)
  local S
  for i, x in ipairs(seasons_data) do
    local term = x[1] * cosine_degrees(x[3] * T + x[2])
    S = i == 1 and term or S + term
  end
  local JDE = JDE0 + (0.00001 * S) / delta_lambda
  local correction = 102.3 + 123.5 * T + 32.5 * T * T
  return JDE - correction / 86400
end

--- `solar-equinoxes/solstices` with `calendar-time-zone` ZONE (minutes):
--- year, month, fractional day in that zone's standard time.
local function equinoxes_solstices(k, year, zone)
  local JD = equinox_jd(k, year)
  local y, m, d = from_abs(floor(JD - ASTRO_OFFSET))
  local time = (JD - 0.5) - floor(JD - 0.5)
  return y, m, d + time + (zone / 60.0) / 24.0
end

local season_names = { 'Vernal Equinox', 'Summer Solstice', 'Autumnal Equinox', 'Winter Solstice' }

local equinox_cache = {}

--- The four season changes of YEAR, in date order.
--- `utc` is the instant in seconds since the Unix epoch, not rounded; Emacs
--- shows it in local time rounded to the nearest minute. The names are the
--- northern hemisphere ones (`solar-n-hemi-seasons`).
---@return { utc: number, title: string }[]
function M.equinoxes_solstices(year)
  local hit = equinox_cache[year]
  if not hit then
    hit = {}
    for k = 0, 3 do
      hit[k + 1] = { utc = (equinox_jd(k, year) - JD_UNIX) * 86400, title = season_names[k + 1] }
    end
    equinox_cache[year] = hit
  end
  local out = {}
  for i, item in ipairs(hit) do
    out[i] = { utc = item.utc, title = item.title }
  end
  return out
end

---------------------------------------------------------------------------
-- solar.el: solar longitude (used by the Chinese calendar)
---------------------------------------------------------------------------

-- `solar-data-list`
local solar_data = {
  { 403406, 4.721964, 1.621043 },
  { 195207, 5.937458, 62830.348067 },
  { 119433, 1.115589, 62830.821524 },
  { 112392, 5.781616, 62829.634302 },
  { 3891, 5.5474, 125660.5691 },
  { 2819, 1.5120, 125660.984 },
  { 1721, 4.1897, 62832.4766 },
  { 0, 1.163, 0.813 },
  { 660, 5.415, 125659.31 },
  { 350, 4.315, 57533.85 },
  { 334, 4.553, -33.931 },
  { 314, 5.198, 777137.715 },
  { 268, 5.989, 78604.191 },
  { 242, 2.911, 5.412 },
  { 234, 1.423, 39302.098 },
  { 158, 0.061, -34.861 },
  { 132, 2.317, 115067.698 },
  { 129, 3.193, 15774.337 },
  { 114, 2.828, 5296.670 },
  { 99, 0.52, 58849.27 },
  { 93, 4.65, 5296.11 },
  { 86, 4.35, -3980.70 },
  { 78, 2.75, 52237.69 },
  { 72, 4.50, 55076.47 },
  { 68, 3.23, 261.08 },
  { 64, 1.22, 15773.85 },
  { 46, 0.14, 188491.03 },
  { 38, 3.44, -7756.55 },
  { 37, 4.37, 264.89 },
  { 32, 1.14, 117906.27 },
  { 29, 2.84, 55075.75 },
  { 28, 5.96, -7961.39 },
  { 27, 5.09, 188489.81 },
  { 27, 1.72, 2132.19 },
  { 25, 2.56, 109771.03 },
  { 24, 1.92, 54868.56 },
  { 21, 0.09, 25443.93 },
  { 21, 5.98, -55731.43 },
  { 20, 4.03, 60697.74 },
  { 18, 4.47, 2132.79 },
  { 17, 0.79, 109771.63 },
  { 14, 4.24, -7752.82 },
  { 13, 2.01, 188491.91 },
  { 13, 2.65, 207.81 },
  { 13, 4.98, 29424.63 },
  { 12, 0.93, -7.99 },
  { 10, 2.21, 46941.14 },
  { 10, 3.59, -68.29 },
  { 10, 1.50, 21463.25 },
  { 10, 2.55, 157208.40 },
}

--- `solar-longitude`: longitude of the sun, in degrees, at astro day D given
--- in the standard time of ZONE (minutes east of UTC; no daylight saving).
local function solar_longitude(d, zone)
  local a_d = d - ASTRO_OFFSET
  -- Universal Time.
  local date = (a_d - 0 - zone / 60.0 / 24.0) + ASTRO_OFFSET
  -- Ephemeris Time.
  date = date + ephemeris_correction(year_of_abs(floor(date - ASTRO_OFFSET)))
  local U = (date - 2451545) / 3652500
  local sum
  for i, x in ipairs(solar_data) do
    local term = x[1] * sin(fmodf(x[2] + x[3] * U, 2 * pi))
    sum = i == 1 and term or sum + term
  end
  local longitude = 4.9353929 + 62833.1961680 * U + 0.0000001 * sum
  local aberration = 0.0000001 * (17 * cos(3.10 + 62830.14 * U) - 973)
  local A1 = fmodf(2.18 + U * (-3375.70 + 0.36 * U), 2 * pi)
  local A2 = fmodf(3.51 + U * (125666.39 + 0.10 * U), 2 * pi)
  local nutation = -0.0000001 * (834 * sin(A1) + 64 * sin(A2))
  return fmodf(RAD * (longitude + aberration + nutation), 360.0)
end

--- `solar-date-next-longitude`: first astro day after D (local standard time
--- of ZONE) when the solar longitude is a multiple of L degrees.
local function date_next_longitude(d, l, zone)
  local start = d
  local next_long = (l * (1 + floor(solar_longitude(d, zone) / l))) % 360
  local finish = d + (l / 360.0) * 400
  -- Bisection search for nearest minute.
  while 0.00001 < finish - start do
    d = (start + finish) / 2.0
    local long = solar_longitude(d, zone)
    if (next_long ~= 0 and long < next_long) or (next_long == 0 and l < long) then
      start = d
    else
      finish = d
    end
  end
  return (start + finish) / 2.0
end

---------------------------------------------------------------------------
-- lunar.el: new moons
---------------------------------------------------------------------------

local LUNAR_CYCLES_PER_YEAR = 12.3685

--- `dst-adjust-time` without daylight saving: the fractional absolute day of
--- DATE (an integral absolute day) at decimal hour TIME, rounded to the minute.
local function adjust_time(date, time)
  return date + round(60 * time) / 60.0 / 24.0
end

--- `lunar-new-moon-time`: astro day of the Kth new moon, in the standard time
--- of ZONE.
local function new_moon_time(k, zone)
  local T = k / 1236.85
  local T2 = T * T
  local T3 = T * T * T
  local T4 = T2 * T2
  local JDE = 2451550.09765 + 29.530588853 * k + 0.0001337 * T2 + -0.000000150 * T3 + 0.00000000073 * T4
  local E = 1 - 0.002516 * T - 0.0000074 * T2
  local sun_anomaly = 2.5534 + 29.10535669 * k + -0.0000218 * T2 + -0.00000011 * T3
  local moon_anomaly = 201.5643 + 385.81693528 * k + 0.0107438 * T2 + 0.00001239 * T3 + -0.000000058 * T4
  local moon_argument = 160.7108 + 390.67050274 * k + -0.0016341 * T2 + -0.00000227 * T3 + 0.000000011 * T4
  local omega = 124.7746 + -1.56375580 * k + 0.0020691 * T2 + 0.00000215 * T3
  local A1 = 299.77 + 0.107408 * k + -0.009173 * T2
  local A2 = 251.88 + 0.016321 * k
  local A3 = 251.83 + 26.641886 * k
  local A4 = 349.42 + 36.412478 * k
  local A5 = 84.66 + 18.206239 * k
  local A6 = 141.74 + 53.303771 * k
  local A7 = 207.14 + 2.453732 * k
  local A8 = 154.84 + 7.306860 * k
  local A9 = 34.52 + 27.261239 * k
  local A10 = 207.19 + 0.121824 * k
  local A11 = 291.34 + 1.844379 * k
  local A12 = 161.72 + 24.198154 * k
  local A13 = 239.56 + 25.513099 * k
  local A14 = 331.55 + 3.592518 * k
  local correction = -0.40720 * sin_degrees(moon_anomaly)
    + 0.17241 * E * sin_degrees(sun_anomaly)
    + 0.01608 * sin_degrees(2 * moon_anomaly)
    + 0.01039 * sin_degrees(2 * moon_argument)
    + 0.00739 * E * sin_degrees(moon_anomaly - sun_anomaly)
    + -0.00514 * E * sin_degrees(moon_anomaly + sun_anomaly)
    + 0.00208 * E * E * sin_degrees(2 * sun_anomaly)
    + -0.00111 * sin_degrees(moon_anomaly - 2 * moon_argument)
    + -0.00057 * sin_degrees(moon_anomaly + 2 * moon_argument)
    + 0.00056 * E * sin_degrees(2 * moon_anomaly + sun_anomaly)
    + -0.00042 * sin_degrees(3 * moon_anomaly)
    + 0.00042 * E * sin_degrees(sun_anomaly + 2 * moon_argument)
    + 0.00038 * E * sin_degrees(sun_anomaly - 2 * moon_argument)
    + -0.00024 * E * sin_degrees(2 * moon_anomaly - sun_anomaly)
    + -0.00017 * sin_degrees(omega)
    + -0.00007 * sin_degrees(moon_anomaly + 2 * sun_anomaly)
    + 0.00004 * sin_degrees(2 * moon_anomaly - 2 * moon_argument)
    + 0.00004 * sin_degrees(3 * sun_anomaly)
    + 0.00003 * sin_degrees(moon_anomaly + sun_anomaly + -2 * moon_argument)
    + 0.00003 * sin_degrees(2 * moon_anomaly + 2 * moon_argument)
    + -0.00003 * sin_degrees(moon_anomaly + sun_anomaly + 2 * moon_argument)
    + 0.00003 * sin_degrees(moon_anomaly - sun_anomaly - -2 * moon_argument)
    + -0.00002 * sin_degrees(moon_anomaly - sun_anomaly - 2 * moon_argument)
    + -0.00002 * sin_degrees(3 * moon_anomaly + sun_anomaly)
    + 0.00002 * sin_degrees(4 * moon_anomaly)
  local additional = 0.000325 * sin_degrees(A1)
    + 0.000165 * sin_degrees(A2)
    + 0.000164 * sin_degrees(A3)
    + 0.000126 * sin_degrees(A4)
    + 0.000110 * sin_degrees(A5)
    + 0.000062 * sin_degrees(A6)
    + 0.000060 * sin_degrees(A7)
    + 0.000056 * sin_degrees(A8)
    + 0.000047 * sin_degrees(A9)
    + 0.000042 * sin_degrees(A10)
    + 0.000040 * sin_degrees(A11)
    + 0.000037 * sin_degrees(A12)
    + 0.000035 * sin_degrees(A13)
    + 0.000023 * sin_degrees(A14)
  local newJDE = JDE + correction + additional
  return newJDE + -ephemeris_correction(year_of_abs(floor(newJDE - ASTRO_OFFSET))) + zone / 60.0 / 24.0
end

--- `lunar-new-moon-on-or-after`: astro day of the first new moon on or after
--- astro day D; both in the standard time of ZONE, the result rounded to the
--- minute.
local function new_moon_on_or_after(d, zone)
  local a = floor(d - ASTRO_OFFSET)
  local y = year_of_abs(a)
  local day_number = a - to_abs(y, 1, 1) + 1
  local year = y + day_number / 365.25
  local k = floor((year - 2000.0) * LUNAR_CYCLES_PER_YEAR)
  local date = new_moon_time(k, zone)
  while date < d do
    k = k + 1
    date = new_moon_time(k, zone)
  end
  local a_date = date - ASTRO_OFFSET
  local whole = floor(a_date) -- `truncate`; absolute days are positive here
  local time = 24 * (a_date - whole)
  local adj = adjust_time(whole, time)
  -- Emacs splits ADJ into a date and an hour and puts them together again.
  local adj_whole = floor(adj)
  local adj_time = 24.0 * (adj - adj_whole)
  return (adj_whole + adj_time / 24.0) + ASTRO_OFFSET
end

---------------------------------------------------------------------------
-- cal-china.el
---------------------------------------------------------------------------

local celestial_stem = { 'Jia', 'Yi', 'Bing', 'Ding', 'Wu', 'Ji', 'Geng', 'Xin', 'Ren', 'Gui' }
local terrestrial_branch = { 'Zi', 'Chou', 'Yin', 'Mao', 'Chen', 'Si', 'Wu', 'Wei', 'Shen', 'You', 'Xu', 'Hai' }

--- `calendar-chinese-sexagesimal-name`
local function sexagesimal_name(n)
  return ('%s-%s'):format(celestial_stem[(n - 1) % 10 + 1], terrestrial_branch[(n - 1) % 12 + 1])
end

--- `calendar-chinese-time-zone`: Beijing, minutes east of UTC, for the year
--- of absolute day D.
local function chinese_zone(d)
  if year_of_abs(d) < 1928 then
    return 465 + 40.0 / 60.0
  end
  return 480
end

--- `calendar-chinese-zodiac-sign-on-or-after`: absolute day of the first time
--- on or after absolute day D that the solar longitude is a multiple of 30.
local function zodiac_sign_on_or_after(d)
  return floor(date_next_longitude(d + ASTRO_OFFSET, 30, chinese_zone(d)) - ASTRO_OFFSET)
end

--- `calendar-chinese-new-moon-on-or-after`
local function chinese_new_moon_on_or_after(d)
  return floor(new_moon_on_or_after(d + ASTRO_OFFSET, chinese_zone(d)) - ASTRO_OFFSET)
end

--- `calendar-chinese-month-list`: starting days of the months from START to END.
local function month_list(start, finish)
  local out = {}
  while start <= finish do
    local new_moon = chinese_new_moon_on_or_after(start)
    if new_moon > finish then
      break
    end
    out[#out + 1] = new_moon
    start = new_moon + 1
  end
  return out
end

--- `calendar-chinese-number-months`: number the months LIST[I..] from START,
--- appending { number, day } pairs to OUT; leap months get half numbers.
local function number_months(list, i, start, out)
  local n = #list
  while i <= n do
    out[#out + 1] = { start, list[i] }
    local remaining = n - i + 1
    if 12 - start - remaining == 0 then
      -- List is too short for a leap month.
      i = i + 1
    elseif remaining >= 3 and list[i + 2] <= zodiac_sign_on_or_after(list[i + 1]) then
      -- Next month is a leap month.
      out[#out + 1] = { start + 0.5, list[i + 1] }
      i = i + 2
    else
      i = i + 1
    end
    start = start + 1
  end
  return out
end

--- `calendar-chinese-compute-year`: { month number, absolute day } pairs from
--- the month after the winter solstice of Y-1 to the month of the solstice of Y.
local function compute_year(y)
  local next_solstice = zodiac_sign_on_or_after(to_abs(y, 12, 15))
  local list = month_list(1 + zodiac_sign_on_or_after(to_abs(y - 1, 12, 15)), next_solstice)
  local next_sign = zodiac_sign_on_or_after(list[1])
  local out = {}
  if #list == 12 then
    -- No room for a leap month, just number them 12, 1, 2, ..., 11.
    out[1] = { 12, list[1] }
    return number_months(list, 2, 1, out)
  end
  if list[1] > next_sign or next_sign >= list[2] then
    -- First month on list is a leap month, second is not.
    out[1] = { 11.5, list[1] }
    out[2] = { 12, list[2] }
    return number_months(list, 3, 1, out)
  end
  out[1] = { 12, list[1] }
  if zodiac_sign_on_or_after(list[2]) >= list[3] then
    -- Second month on list is a leap month.
    out[2] = { 12.5, list[2] }
    return number_months(list, 3, 1, out)
  end
  return number_months(list, 2, 1, out)
end

local chinese_cache = {}

--- Structure of the Chinese year for Gregorian YEAR (`calendar-chinese-year`):
--- a list of { month number, absolute day }, leap months with half numbers.
function M.chinese_year(year)
  local hit = chinese_cache[year]
  if not hit then
    hit = compute_year(year)
    chinese_cache[year] = hit
  end
  return hit
end

--- Chinese New Year in Gregorian YEAR (`holiday-chinese-new-year`).
---@return { month: integer, day: integer, title: string }[]
function M.chinese(year)
  local out = {}
  for _, entry in ipairs(M.chinese_year(year)) do
    if entry[1] == 1 then
      local y, m, d = from_abs(entry[2])
      if y == year then
        out[#out + 1] = { month = m, day = d, title = ('Chinese New Year (%s)'):format(sexagesimal_name(year + 57)) }
      end
      break
    end
  end
  return out
end

---------------------------------------------------------------------------
-- solar.el: sunset (used by the Bahá'í calendar)
---------------------------------------------------------------------------

local SOLAR_ERROR = 0.5 -- `solar-error`, minutes

--- `solar-ecliptic-coordinates`: apparent longitude and inclination (both
--- always computed), then equation of time (hours) and nutation (seconds of
--- longitude), which Emacs skips when its SUNRISE-FLAG is set.
local function ecliptic_coordinates(time, sunrise_flag)
  local l = 280.46645 + 36000.76983 * time + 0.0003032 * time * time
  local ml = 218.3165 + 481267.8813 * time
  local m = 357.52910 + 35999.05030 * time + -0.0001559 * time * time + -0.00000048 * time * time * time
  local i = 23.43929111 + -0.013004167 * time + -0.00000016389 * time * time + 0.0000005036 * time * time * time
  local c = (1.914600 + -0.004817 * time + -0.000014 * time * time) * sin_degrees(m)
    + (0.019993 + -0.000101 * time) * sin_degrees(2 * m)
    + 0.000290 * sin_degrees(3 * m)
  local L = l + c
  local omega = 125.04 + -1934.136 * time
  local app = L + -0.00569 + -0.00478 * sin_degrees(omega)
  if sunrise_flag then
    return app, i
  end
  local nut = -17.20 * sin_degrees(omega)
    + -1.32 * sin_degrees(2 * l)
    + -0.23 * sin_degrees(2 * ml)
    + 0.21 * sin_degrees(2 * omega)
  local ecc = 0.016708617 + -0.000042037 * time + -0.0000001236 * time * time
  local y = tangent_degrees(i / 2) * tangent_degrees(i / 2)
  local time_eq = (
    12
    * (
      y * sin_degrees(2 * l)
      + -2 * ecc * sin_degrees(m)
      + 4 * ecc * y * sin_degrees(m) * cosine_degrees(2 * l)
      + -0.5 * y * y * sin_degrees(4 * l)
      + -1.25 * ecc * ecc * sin_degrees(2 * m)
    )
  ) / pi
  return app, i, time_eq, nut
end

--- `solar-julian-ut-centuries` of an absolute day.
local function julian_ut_centuries(a)
  return (a - 730120.5) / 36525.0
end

--- `solar-sidereal-time`: sidereal time (hours) in Greenwich at T0 centuries.
local function sidereal_time(t0)
  local mean_sid_time = 6.6973746 + 2400.051337 * t0 + 0.0000258622 * t0 * t0 + -0.0000000017222 * t0 * t0 * t0
  local et = ephemeris_time(t0, 0.0)
  local _, i, _, nut = ecliptic_coordinates(et, false)
  return fmodf(fmodf(mean_sid_time + ((nut * cosine_degrees(i)) / 15) / 3600, 24.0) + 24.0, 24.0)
end

--- Height of the sun in degrees (second value of `solar-horizontal-coordinates`,
--- with SUNRISE-FLAG set) at T0 centuries plus UT hours.
local function sun_height(t0, ut, latitude, longitude, sidereal_midnight)
  -- `solar-equatorial-coordinates`
  local app, obliquity = ecliptic_coordinates(ephemeris_time(t0, ut), true)
  local ra = arctan(cosine_degrees(obliquity) * tangent_degrees(app), degrees_to_quadrant(app)) / 15.0
  local de = arcsin(sin_degrees(obliquity) * sin_degrees(app))
  local st = sidereal_midnight + ut * 1.00273790935
  -- Hour angle (in degrees).
  local ah = st * 15 - 15 * ra - -1 * longitude
  local height = arcsin(
    sin_degrees(latitude) * sin_degrees(de) + cosine_degrees(latitude) * cosine_degrees(de) * cosine_degrees(ah)
  )
  if height > 180 then
    height = height - 360
  end
  return height
end

--- `solar-moment`: UT hour of sunrise (DIRECTION -1) or sunset (1), by
--- bisection from the local noon UT; nil when the sun does not cross HEIGHT.
local function solar_moment(direction, latitude, longitude, t0, ut, height, sidereal_midnight)
  local utmin = ut + direction * 12.0
  local utmax = ut
  local utmoment_old = utmin
  local utmoment = utmax
  local hmin = sun_height(t0, utmin, latitude, longitude, sidereal_midnight)
  local hmax = sun_height(t0, utmax, latitude, longitude, sidereal_midnight)
  if not (hmin < height and hmax > height) then
    return nil
  end
  while abs(utmoment - utmoment_old) >= SOLAR_ERROR / 60 do
    utmoment_old = utmoment
    utmoment = (utmin + utmax) / 2
    local hut = sun_height(t0, utmoment, latitude, longitude, sidereal_midnight)
    if hut < height then
      utmin = utmoment
    end
    if hut > height then
      utmax = utmoment
    end
  end
  return utmoment
end

--- The sunset of `solar-sunrise-sunset`: decimal hour, in the standard time of
--- ZONE (minutes), of sunset on absolute day DATE at LATITUDE and LONGITUDE
--- (degrees north and east); nil when there is none on that date.
---
--- Emacs also computes the sunrise, and both for a point near the equator to
--- tell polar day from polar night; neither enters the sunset time, so they
--- are left out.
local function sunset(date, latitude, longitude, zone)
  -- `solar-exact-local-noon`
  local nd = date
  local ut = 12.0 - longitude / 15
  local _, _, te = ecliptic_coordinates(ephemeris_time(julian_ut_centuries(date), ut), false)
  ut = ut - te
  if ut >= 24 then
    nd = nd + 1
    ut = ut - 24
  end
  if ut < 0 then
    nd = nd - 1
    ut = ut + 24
  end
  local t0 = julian_ut_centuries(nd)
  local sidereal_midnight = sidereal_time(t0)
  local set_time = solar_moment(1, latitude, longitude, t0, ut, -0.61, sidereal_midnight)
  if not set_time then
    return nil
  end
  set_time = set_time + zone / 60.0
  local adj = adjust_time(date, set_time)
  local adj_whole = floor(adj)
  if adj_whole ~= date then
    return nil
  end
  return 24.0 * (adj - adj_whole)
end

---------------------------------------------------------------------------
-- cal-bahai.el
---------------------------------------------------------------------------

local TEHRAN_LATITUDE = 35.6892
local TEHRAN_LONGITUDE = 51.3890
local TEHRAN_TIMEZONE = 210
-- From this Bahá'í year on, Naw-Rúz follows the equinox at Tehran.
local BAHAI_REFORM_YEAR = 172

local nawruz_cache = {}

--- `calendar-bahai-nawruz-for-gregorian-year`: absolute day of Naw-Rúz in
--- Gregorian YEAR, from the vernal equinox and the sunset at Tehran.
local function nawruz_for_gregorian_year(year)
  local hit = nawruz_cache[year]
  if hit then
    return hit
  end
  local eq_year, eq_month, eq_day_frac = equinoxes_solstices(0, year, TEHRAN_TIMEZONE)
  local eq_day = floor(eq_day_frac)
  local eq_date = to_abs(eq_year, eq_month, eq_day)
  local eq_time = 24 * (eq_day_frac - eq_day)
  local sunset_time = sunset(eq_date, TEHRAN_LATITUDE, TEHRAN_LONGITUDE, TEHRAN_TIMEZONE)
  local tolerance = 2.0 / 60
  -- Equinox clearly before sunset: that day; otherwise the next one.
  if sunset_time and eq_time < sunset_time - tolerance then
    hit = eq_date
  else
    hit = 1 + eq_date
  end
  nawruz_cache[year] = hit
  return hit
end

--- `calendar-bahai-nawruz`: absolute day of Naw-Rúz of Bahá'í YEAR.
local function bahai_nawruz(year)
  if year < BAHAI_REFORM_YEAR then
    return to_abs(year + 1843, 3, 21)
  end
  return nawruz_for_gregorian_year(year + 1843)
end

--- `calendar-bahai-to-absolute` for the months before the intercalary days
--- (MONTH < 19), which is all the holidays need.
local function bahai_to_absolute(month, day, year)
  return bahai_nawruz(year) - 1 + 19 * (month - 1) + day
end

--- `calendar-bahai-twin-holy-birthdays-for-year`: absolute days of the Birth
--- of the Báb and of Bahá'u'lláh in Bahá'í YEAR (post-reform rule).
local function twin_holy_birthdays(bahai_year)
  local nawruz_absolute = bahai_nawruz(bahai_year)
  local nawruz_sunset = sunset(nawruz_absolute, TEHRAN_LATITUDE, TEHRAN_LONGITUDE, TEHRAN_TIMEZONE) or 18.0
  local nawruz_julian = (nawruz_absolute + ASTRO_OFFSET) + nawruz_sunset / 24.0
  -- The eighth new moon after sunset on Naw-Rúz.
  local current_julian = nawruz_julian
  local eighth_new_moon
  for _ = 1, 8 do
    current_julian = new_moon_on_or_after(current_julian, TEHRAN_TIMEZONE)
    eighth_new_moon = current_julian
    current_julian = current_julian + 1
  end
  local new_moon_abs_with_frac = eighth_new_moon - ASTRO_OFFSET
  local new_moon_absolute = floor(new_moon_abs_with_frac)
  local new_moon_time_hours = 24 * (new_moon_abs_with_frac - new_moon_absolute)
  local sunset_time = sunset(new_moon_absolute, TEHRAN_LATITUDE, TEHRAN_LONGITUDE, TEHRAN_TIMEZONE)
  -- Days run from sunset to sunset: a new moon before sunset makes the next
  -- civil day the first day after it, one after sunset the day after that.
  local bab_absolute
  if sunset_time and new_moon_time_hours < sunset_time then
    bab_absolute = 1 + new_moon_absolute
  else
    bab_absolute = new_moon_absolute + 2
  end
  return bab_absolute, 1 + bab_absolute
end

-- Holidays on fixed Bahá'í dates: { month, day, title }, in the order of
-- `holiday-bahai-holidays` (the Ridván days come from `holiday-bahai-ridvan`).
local bahai_fixed = {
  { 2, 13, 'First Day of Ridvan' },
  { 3, 2, 'Ninth Day of Ridvan' },
  { 3, 5, 'Twelfth Day of Ridvan' },
  { 4, 8, 'Declaration of the Báb' },
  { 4, 13, 'Ascension of Bahá’u’lláh' },
  { 6, 17, 'Martyrdom of the Báb' },
}

local bahai_cache = {}

--- Bahá'í holidays in Gregorian YEAR (`holiday-bahai-holidays` with
--- `calendar-bahai-all-holidays-flag` nil), in date order.
---
--- For years before the Bahá'í era (1844) Emacs still lists the New Year
--- (with a year number below 1) and the two birthdays, but not the holidays
--- on fixed Bahá'í dates; so does this.
---@return { month: integer, day: integer, title: string }[]
function M.bahai(year)
  local hit = bahai_cache[year]
  if not hit then
    hit = {}
    local bahai_year = year - 1843
    local seq = 0
    local function add(a, title)
      local y, m, d = from_abs(a)
      if y == year then
        seq = seq + 1
        hit[#hit + 1] = { month = m, day = d, title = title, seq = seq }
      end
    end
    add(bahai_nawruz(bahai_year), ('Bahá’í New Year (Naw-Ruz) %d'):format(bahai_year))
    if bahai_year >= 1 then
      -- These all fall between April and July of the Gregorian year in
      -- which the Bahá'í year starts.
      for _, h in ipairs(bahai_fixed) do
        add(bahai_to_absolute(h[1], h[2], bahai_year), h[3])
      end
    end
    if bahai_year >= BAHAI_REFORM_YEAR then
      local bab, baha = twin_holy_birthdays(bahai_year)
      add(bab, 'Birth of the Báb')
      add(baha, 'Birth of Bahá’u’lláh')
    else
      add(to_abs(year, 10, 20), 'Birth of the Báb')
      add(to_abs(year, 11, 12), 'Birth of Bahá’u’lláh')
    end
    table.sort(hit, function(a, b)
      if a.month ~= b.month then
        return a.month < b.month
      end
      if a.day ~= b.day then
        return a.day < b.day
      end
      return a.seq < b.seq
    end)
    for _, item in ipairs(hit) do
      item.seq = nil
    end
    bahai_cache[year] = hit
  end
  local out = {}
  for i, item in ipairs(hit) do
    out[i] = { month = item.month, day = item.day, title = item.title }
  end
  return out
end

--- Forget everything computed so far.
function M.clear_cache()
  equinox_cache, chinese_cache, nawruz_cache, bahai_cache = {}, {}, {}, {}
end

return M
