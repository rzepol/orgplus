-- Dates as they are typed at the date prompt (Emacs: org-read-date):
-- `+3d`, `fri`, `sep 15`, `17`, `2/5`, `3pm`, `fri 9:00-10:30`, `w4`, ...
--
-- `parse` knows nothing of buffers or of OrgDate. It takes the text, the
-- present moment and the date the prompt offers, and returns plain numbers.
local M = {}

local weekdays = { sun = 0, mon = 1, tue = 2, wed = 3, thu = 4, fri = 5, sat = 6 }
local months = {
  jan = 1, feb = 2, mar = 3, apr = 4, may = 5, jun = 6, jul = 7, aug = 8, sep = 9, oct = 10, nov = 11, dec = 12,
}

--- The number of a weekday or month name: its first three letters, or the
--- name in full (`sept` too).
local function name_of(table_, word)
  local value = table_[word:sub(1, 3)]
  if not value or #word < 3 then
    return nil
  end
  local full = {
    sunday = true, monday = true, tuesday = true, wednesday = true, thursday = true, friday = true, saturday = true,
    january = true, february = true, march = true, april = true, june = true, july = true, august = true,
    september = true, october = true, november = true, december = true, sept = true,
  }
  if #word == 3 or full[word] then
    return value
  end
  return nil
end

--- Year, month, day and weekday (0 is Sunday) of a date that may overflow
--- (day 40, month 14), brought into range.
local function normalize(year, month, day)
  local t = os.date('*t', os.time({ year = year, month = month, day = day, hour = 12 }))
  return t.year, t.month, t.day, t.wday - 1
end

--- Monday of ISO week WEEK of YEAR.
local function iso_week_monday(year, week)
  local _, _, _, wday = normalize(year, 1, 4) -- 4 January is always in week 1
  local monday_of_week_1 = 4 - ((wday + 6) % 7)
  return normalize(year, 1, monday_of_week_1 + (week - 1) * 7)
end

--- The hour of `3`, `pm`.
local function clock(hour, minute, meridian)
  hour, minute = tonumber(hour), tonumber(minute) or 0
  if meridian == 'pm' and hour < 12 then
    hour = hour + 12
  elseif meridian == 'am' and hour == 12 then
    hour = 0
  end
  if hour > 24 or minute > 59 then
    return nil
  end
  return hour, minute
end

--- Take a time, a time range or a time with a duration out of TEXT.
---@return string rest, table | nil time { hour, min, end_hour?, end_min? }
local function take_time(text)
  local patterns = {
    -- 11:00-13:00, 11am-1pm, 9:30am-1pm
    { '(%d%d?):(%d%d)([ap]?m?)%-(%d%d?):(%d%d)([ap]?m?)', function(h, m, mer, h2, m2, mer2)
      return { h, m, mer }, { h2, m2, mer2 }
    end },
    { '(%d%d?):(%d%d)([ap]m)%-(%d%d?)([ap]m)', function(h, m, mer, h2, mer2)
      return { h, m, mer }, { h2, nil, mer2 }
    end },
    { '(%d%d?)([ap]m)%-(%d%d?):(%d%d)([ap]?m?)', function(h, mer, h2, m2, mer2)
      return { h, nil, mer }, { h2, m2, mer2 }
    end },
    { '(%d%d?)([ap]m)%-(%d%d?)([ap]m)', function(h, mer, h2, mer2)
      return { h, nil, mer }, { h2, nil, mer2 }
    end },
    -- 11am+2:30, 11:00+1
    { '(%d%d?):(%d%d)([ap]?m?)%+(%d%d?):?(%d?%d?)', function(h, m, mer, dh, dm)
      return { h, m, mer }, nil, { dh, dm }
    end },
    { '(%d%d?)([ap]m)%+(%d%d?):?(%d?%d?)', function(h, mer, dh, dm)
      return { h, nil, mer }, nil, { dh, dm }
    end },
    -- 12:45, 3:30pm, 3pm
    { '(%d%d?):(%d%d)([ap]?m?)', function(h, m, mer)
      return { h, m, mer }
    end },
    { '(%d%d?)([ap]m)', function(h, mer)
      return { h, nil, mer }
    end },
  }
  for _, entry in ipairs(patterns) do
    local from, to = text:find('%f[%w]' .. entry[1] .. '%f[^%w:]')
    if from then
      local start, finish, duration = entry[2](text:sub(from, to):match('^' .. entry[1] .. '$'))
      if start[3] == '' or start[3] == 'am' or start[3] == 'pm' or start[3] == nil then
        local hour, min = clock(start[1], start[2], start[3])
        if hour then
          local time = { hour = hour, min = min }
          if finish then
            time.end_hour, time.end_min = clock(finish[1], finish[2], finish[3])
          elseif duration then
            local total = hour * 60 + min + tonumber(duration[1]) * 60 + (tonumber(duration[2]) or 0)
            time.end_hour, time.end_min = math.floor(total / 60) % 24, total % 60
          end
          return vim.trim(text:sub(1, from - 1) .. ' ' .. text:sub(to + 1)), time
        end
      end
    end
  end
  return text, nil
end

---@class OrgDateInputResult
---@field year integer
---@field month integer
---@field day integer
---@field hour? integer
---@field min? integer
---@field end_hour? integer
---@field end_min? integer

--- What TEXT means as a date.
---@param text string
---@param now { year: integer, month: integer, day: integer, hour: integer, min: integer }
---@param default? { year: integer, month: integer, day: integer } the date the prompt offers; today when nil
---@return OrgDateInputResult | nil result nil when nothing in TEXT is a date
function M.parse(text, now, default)
  default = default or now
  text = vim.trim(text:lower():gsub('[<>%[%]]', ' '))
  if text == '' or text == '.' or text == 'today' or text == 'now' then
    local base = text == '' and default or now
    return { year = base.year, month = base.month, day = base.day }
  end
  if text == 'tomorrow' then
    local y, m, d = normalize(now.year, now.month, now.day + 1)
    return { year = y, month = m, day = d }
  end
  local _, _, _, today_wday = normalize(now.year, now.month, now.day)

  -- A weekday that starts the text is the next such day; one that follows
  -- something else (a time) may be today (as in Emacs, where only the
  -- first is read as a relative date).
  local leading_word = text:match('^(%a+)')
  local wday_leads = leading_word ~= nil and name_of(weekdays, leading_word) ~= nil
  local sign_leads = text:match('^[+-]') ~= nil

  local time
  -- A relative amount in hours is not a time of day
  if not text:match('^[+-]+%d+h%f[^%w]') then
    text, time = take_time(text)
  end
  local year, month, day, found

  local function finish()
    if not found then
      if not time then
        return nil
      end
      year, month, day = now.year, now.month, now.day
    end
    local result = { year = year, month = month, day = day }
    if time then
      result.hour, result.min, result.end_hour, result.end_min = time.hour, time.min, time.end_hour, time.end_min
      if result.hour == 24 then
        result.year, result.month, result.day = normalize(year, month, day + 1)
        result.hour = 0
      end
    end
    return result
  end

  -- +3d, -2w, ++1m, +2fri, -wed, +1h
  local sign, amount, unit, rest = text:match('^([+-][+-]?)(%d*)(%a*)%f[^%w](.*)$')
  if sign and (amount ~= '' or unit ~= '') then
    local base = #sign == 2 and default or now
    local direction = sign:sub(1, 1) == '-' and -1 or 1
    local n = tonumber(amount)
    local wday = unit ~= '' and name_of(weekdays, unit) or nil
    if wday then
      n = n or 1
      local _, _, _, base_wday = normalize(base.year, base.month, base.day)
      local first = direction == 1 and (wday - base_wday) % 7 or (base_wday - wday) % 7
      -- `+tue` after a time is the plain weekday, which may be today
      if first == 0 and (sign_leads or amount ~= '' or direction == -1) then
        first = 7
      end
      year, month, day = normalize(base.year, base.month, base.day + direction * (first + 7 * (n - 1)))
      found = true
    elseif n and (unit == '' or unit == 'd') then
      year, month, day = normalize(base.year, base.month, base.day + direction * n)
      found = true
    elseif n and unit == 'w' then
      year, month, day = normalize(base.year, base.month, base.day + direction * n * 7)
      found = true
    elseif n and unit == 'm' then
      year, month, day = normalize(base.year, base.month + direction * n, base.day)
      found = true
    elseif n and unit == 'y' then
      year, month, day = normalize(base.year + direction * n, base.month, base.day)
      found = true
    elseif n and unit == 'h' then
      local t = os.date('*t', os.time({
        year = now.year, month = now.month, day = now.day, hour = now.hour + direction * n, min = now.min,
      }))
      year, month, day, found = t.year, t.month, t.day, true
      time = { hour = t.hour, min = t.min }
    end
    if found then
      -- a time may follow: `+3d 10:00` (taken out above)
      return finish()
    end
  end
  local _ = rest

  -- 2031-w04-5, 2031 w4 fri, w4
  do
    local y, week, tail = text:match('^(%d%d%d%d)[%s-]*w(%d%d?)%f[%D](.*)$')
    if not week then
      week, tail = text:match('^w(%d%d?)%f[%D](.*)$')
    end
    if week then
      local wy, wm, wd = iso_week_monday(tonumber(y) or now.year, tonumber(week))
      tail = vim.trim(tail:gsub('^%-', ''))
      local offset = 0
      if tail:match('^%d$') then
        offset = (tonumber(tail) + 6) % 7
      elseif tail ~= '' then
        local wday = name_of(weekdays, tail)
        if wday then
          offset = (wday + 6) % 7
        end
      end
      year, month, day = normalize(wy, wm, wd + offset)
      found = true
      return finish()
    end
  end

  local given_year, given_month, given_day, given_wday
  local function short_year(value)
    return value < 100 and value + 2000 or value
  end

  -- 2030-3-5, 30-3-5, 3-5; 2/5, 2/5/2031 (month first)
  for token in text:gmatch('%S+') do
    local a, b, c = token:match('^(%d+)%-(%d+)%-(%d+)$')
    if a then
      given_year, given_month, given_day = short_year(tonumber(a)), tonumber(b), tonumber(c)
    else
      a, b = token:match('^(%d+)%-(%d+)$')
      if a then
        given_month, given_day = tonumber(a), tonumber(b)
      else
        a, b, c = token:match('^(%d+)/(%d+)/(%d+)$')
        if a then
          given_month, given_day, given_year = tonumber(a), tonumber(b), short_year(tonumber(c))
        else
          a, b = token:match('^(%d+)/(%d+)$')
          if a then
            given_month, given_day = tonumber(a), tonumber(b)
          elseif token:match('^%d+$') then
            local value = tonumber(token)
            if not given_day and value >= 1 and value <= 31 and not given_wday then
              given_day = value
            elseif given_month and not given_year then
              given_year = short_year(value)
            elseif not given_year and value > 31 then
              given_year = value
            end
          elseif token:match('^%a+%.?$') then
            local word = token:gsub('%.$', '')
            local wday, mon = name_of(weekdays, word), name_of(months, word)
            if mon then
              given_month = mon
            elseif wday then
              given_wday = wday
            else
              return nil -- a word that is no day and no month
            end
          else
            return nil
          end
        end
      end
    end
  end

  if given_month and (given_month < 1 or given_month > 12) or given_day and (given_day < 1 or given_day > 31) then
    return nil
  end

  if given_wday and not given_month and not given_year then
    -- the next such day; today's own weekday means a week from now when
    -- the text starts with it, else today
    local ahead = (given_wday - today_wday) % 7
    if ahead == 0 and wday_leads then
      ahead = 7
    end
    year, month, day = normalize(now.year, now.month, now.day + ahead)
    found = true
  elseif given_year then
    year, month, day = given_year, given_month or now.month, given_day or now.day
    found = true
  elseif given_month then
    -- a month and day that have passed this year mean next year
    year, month, day = now.year, given_month, given_day or now.day
    if month < now.month or (month == now.month and day < now.day) then
      year = year + 1
    end
    found = true
  elseif given_day then
    -- a day that has passed this month means next month
    year, month, day = now.year, now.month, given_day
    if day < now.day then
      year, month = normalize(year, month + 1, 1)
    end
    found = true
  end
  return finish()
end

--- `2030-03-05`, or `2030-03-05 14:00`, with the end time after a tab: the
--- form the tests compare with Emacs.
---@param result OrgDateInputResult
function M.to_string(result)
  local out = ('%04d-%02d-%02d'):format(result.year, result.month, result.day)
  if result.hour then
    out = out .. (' %02d:%02d'):format(result.hour, result.min)
  end
  return out, result.end_hour and ('%02d:%02d'):format(result.end_hour, result.end_min) or ''
end

return M
