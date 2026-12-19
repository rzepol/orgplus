-- Diary-style entries (Emacs: diary sexp entries). A line
--
--   %%(org-anniversary 1956 5 14) Arthur Dent is %d years old
--
-- is listed in the agenda on every day the expression holds, and a
-- timestamp `<%%(diary-float t 4 2)>` in a heading, its text or its
-- SCHEDULED or DEADLINE line lists the entry on those days.
--
-- Only the date functions of Org and the diary are understood, not Lisp:
-- org-anniversary, org-date, org-block, org-cyclic, org-float, org-class
-- and diary-anniversary, diary-date, diary-block, diary-cyclic, diary-float.
local config = require('orgmode.config')

local M = {}

---Read `(name arg ...)`: numbers, `t`, `nil`, symbols and quoted lists.
---@param text string
---@return table | nil list the name first; nil when it cannot be read
function M.read(text)
  local pos = 1
  local function skip()
    pos = text:find('[^%s\']', pos) or (#text + 1)
  end
  local function value()
    skip()
    local char = text:sub(pos, pos)
    if char == '(' then
      pos = pos + 1
      local list = {}
      while true do
        skip()
        if pos > #text then
          return nil
        end
        if text:sub(pos, pos) == ')' then
          pos = pos + 1
          return list
        end
        local item = value()
        if item == nil then
          return nil
        end
        table.insert(list, item)
      end
    end
    if char == '"' then
      local close = text:find('"', pos + 1, true)
      if not close then
        return nil
      end
      local str = text:sub(pos + 1, close - 1)
      pos = close + 1
      return str
    end
    local word = text:match('^[^%s()\'"]+', pos)
    if not word then
      return nil
    end
    pos = pos + #word
    if word:match('^-?%d+$') then
      return tonumber(word)
    end
    if word == 't' then
      return true
    end
    if word == 'nil' then
      return false
    end
    return word
  end
  local list = value()
  if type(list) ~= 'table' or type(list[1]) ~= 'string' then
    return nil
  end
  skip()
  if pos <= #text then
    return nil
  end
  return list
end

---Days since a fixed day, for the calendar date.
local function day_number(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local doy = math.floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe
end

---0 is Sunday.
local function weekday(y, m, d)
  -- 2000-01-01 was a Saturday
  return (day_number(y, m, d) - day_number(2000, 1, 1) + 6) % 7
end

local function is_leap(y)
  return (y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0
end

local function month_days(y, m)
  local days = { 31, is_leap(y) and 29 or 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
  return days[m]
end

local function iso_week(y, m, d)
  local wd = (weekday(y, m, d) + 6) % 7 -- Monday 0
  local thursday = day_number(y, m, d) - wd + 3
  -- the year the Thursday is in
  local year = y
  if thursday < day_number(y, 1, 1) then
    year = y - 1
  elseif thursday >= day_number(y + 1, 1, 1) then
    year = y + 1
  end
  return math.floor((thursday - day_number(year, 1, 1)) / 7) + 1
end

---`1st`, `2nd`, `3rd`, `11th`: the letters.
---@param n integer
function M.ordinal_suffix(n)
  local last2, last = math.abs(n) % 100, math.abs(n) % 10
  if last2 >= 11 and last2 <= 13 then
    return 'th'
  end
  return ({ 'st', 'nd', 'rd' })[last] or 'th'
end

---Does a part of a date (a number, `t` for any, or a list) allow VALUE?
local function allows(part, value)
  if part == true or part == nil then
    return true
  end
  if type(part) == 'table' then
    for _, item in ipairs(part) do
      if item == value then
        return true
      end
    end
    return false
  end
  return part == value
end

---The arguments of a diary function as year, month, day: the diary's own
---functions write a date in the order of `org_diary_date_style`.
local function ymd(a, b, c)
  local style = config.org_diary_date_style or 'american'
  if style == 'iso' then
    return a, b, c
  elseif style == 'european' then
    return c, b, a
  end
  return c, a, b
end

local function anniversary(y, m, d, date)
  local month, day = m, d
  -- 29 February is kept on 1 March in other years
  if m == 2 and d == 29 and not is_leap(date.y) then
    month, day = 3, 1
  end
  if type(m) ~= 'number' or type(d) ~= 'number' or date.m ~= month or date.d ~= day then
    return nil
  end
  if type(y) ~= 'number' then
    return { 0, '' }
  end
  local diff = date.y - y
  if diff <= 0 then
    return nil
  end
  return { diff, M.ordinal_suffix(diff) }
end

local function block(y1, m1, d1, y2, m2, d2, date)
  if type(y1) ~= 'number' or type(y2) ~= 'number' or type(m1) ~= 'number' or type(m2) ~= 'number' then
    return nil
  end
  local n = day_number(date.y, date.m, date.d)
  if n >= day_number(y1, m1, d1) and n <= day_number(y2, m2, d2) then
    return {}
  end
  return nil
end

local function cyclic(n, y, m, d, date)
  if type(n) ~= 'number' or n < 1 or type(y) ~= 'number' or type(m) ~= 'number' or type(d) ~= 'number' then
    return nil
  end
  local diff = day_number(date.y, date.m, date.d) - day_number(y, m, d)
  if diff < 0 or diff % n ~= 0 then
    return nil
  end
  return { diff / n, M.ordinal_suffix(diff / n) }
end

local function a_date(y, m, d, date)
  if allows(y, date.y) and allows(m, date.m) and allows(d, date.d) then
    return {}
  end
  return nil
end

---The Nth DAYNAME of a month (negative N counts from its end); with DAY,
---counted from that day of the month.
local function float(month, dayname, n, day, date)
  if type(dayname) ~= 'number' or type(n) ~= 'number' or n == 0 then
    return nil
  end
  if not allows(month, date.m) or weekday(date.y, date.m, date.d) ~= dayname % 7 then
    return nil
  end
  local last = month_days(date.y, date.m)
  local nth
  if n > 0 then
    local base = type(day) == 'number' and day or 1
    if date.d < base then
      return nil
    end
    nth = math.floor((date.d - base) / 7) + 1
  else
    local base = type(day) == 'number' and day or last
    if date.d > base then
      return nil
    end
    nth = -(math.floor((base - date.d) / 7) + 1)
  end
  return nth == n and {} or nil
end

local function class(args, date)
  local y1, m1, d1, y2, m2, d2, dayname = args[2], args[3], args[4], args[5], args[6], args[7], args[8]
  if type(dayname) ~= 'number' or not block(y1, m1, d1, y2, m2, d2, date) then
    return nil
  end
  if weekday(date.y, date.m, date.d) ~= dayname % 7 then
    return nil
  end
  local week = iso_week(date.y, date.m, date.d)
  for index = 9, #args do
    if args[index] == week then
      return nil
    end
  end
  return {}
end

---Does the expression hold on the date?
---@param list table from M.read
---@param date { y: integer, m: integer, d: integer }
---@return table | nil values what `%d` and `%s` in the text stand for; nil when it does not hold
function M.match(list, date)
  local name, a = list[1], list
  if name == 'weekday' then
    return weekday(date.y, date.m, date.d) == a[2] and {} or nil
  elseif name == 'and' or name == 'or' or name == 'not' then
    local result
    for i = 2, #a do
      if type(a[i]) ~= 'table' or not M.known(a[i]) then
        return nil
      end
      result = M.match(a[i], date)
      if name == 'not' then
        return not result and {} or nil
      elseif name == 'or' and result then
        return result
      elseif name == 'and' and not result then
        return nil
      end
    end
    return result
  elseif name == 'diary-remind' and type(a[2]) == 'table' then
    local matched = M.match(a[2], date)
    if matched then
      return matched
    end
    for _, delta in ipairs(type(a[3]) == 'table' and a[3] or { a[3] }) do
      if type(delta) == 'number' then
        local future = os.date('*t', os.time({ year = date.y, month = date.m, day = date.d + delta, hour = 12 }))
        local result = M.match(a[2], { y = future.year, m = future.month, d = future.day })
        if result then
          return result
        end
      end
    end
    return nil
  elseif name == 'org-anniversary' then
    return anniversary(a[2], a[3], a[4], date)
  elseif name == 'diary-anniversary' then
    local y, m, d = ymd(a[2], a[3], a[4])
    return anniversary(y, m, d, date)
  elseif name == 'org-block' then
    return block(a[2], a[3], a[4], a[5], a[6], a[7], date)
  elseif name == 'diary-block' then
    local y1, m1, d1 = ymd(a[2], a[3], a[4])
    local y2, m2, d2 = ymd(a[5], a[6], a[7])
    return block(y1, m1, d1, y2, m2, d2, date)
  elseif name == 'org-cyclic' then
    return cyclic(a[2], a[3], a[4], a[5], date)
  elseif name == 'diary-cyclic' then
    local y, m, d = ymd(a[3], a[4], a[5])
    return cyclic(a[2], y, m, d, date)
  elseif name == 'org-date' then
    return a_date(a[2], a[3], a[4], date)
  elseif name == 'diary-date' then
    local y, m, d = ymd(a[2], a[3], a[4])
    return a_date(y, m, d, date)
  elseif name == 'org-float' or name == 'diary-float' then
    return float(a[2], a[3], a[4], a[5], date)
  elseif name == 'org-class' then
    return class(a, date)
  end
  return nil
end

---Is the function one that is understood?
function M.known(list)
  return ({
    weekday = true, ['and'] = true, ['or'] = true, ['not'] = true, ['diary-remind'] = true,
    ['org-anniversary'] = true, ['diary-anniversary'] = true, ['org-block'] = true, ['diary-block'] = true,
    ['org-cyclic'] = true, ['diary-cyclic'] = true, ['org-date'] = true, ['diary-date'] = true,
    ['org-float'] = true, ['diary-float'] = true, ['org-class'] = true,
  })[list[1]] == true
end

---The text of an entry with `%d` and `%s` filled in.
---@param text string
---@param values table
function M.expand(text, values)
  local index = 0
  return (text:gsub('%%([ds%%])', function(kind)
    if kind == '%' then
      return '%'
    end
    index = index + 1
    local value = values[index]
    if value == nil then
      return ''
    end
    return tostring(value)
  end))
end

---The expression at the start of TEXT (after `%%`), with what follows.
---@param text string
---@return string | nil sexp, string | nil rest
local function leading_sexp(text)
  local sexp = text:match('^%%%%(%b())')
  if not sexp then
    return nil, nil
  end
  return sexp, text:sub(#sexp + 3)
end

---What a file holds: entries (lines starting with `%%(`) and timestamps
---(`<%%(...)>`) of its headings.
---@param file OrgFile
---@return { list: table, text?: string, kind: 'entry' | 'plain' | 'scheduled' | 'deadline', headline?: OrgHeadline, category: string, line: integer }[]
function M.collect(file)
  local found = {}
  local lines = file.lines or {}
  local has_any = false
  for _, line in ipairs(lines) do
    if line:find('%%(', 1, true) then
      has_any = true
      break
    end
  end
  if not has_any then
    return found
  end
  local by_line = {}
  for _, headline in ipairs(file:get_opened_headlines()) do
    by_line[headline:get_range().start_line] = headline
  end
  local heading_line, in_block = nil, false
  for index, line in ipairs(lines) do
    local low = line:lower()
    if line:match('^%*+ ') then
      heading_line = index
      in_block = false
    elseif low:match('^%s*#%+begin_') then
      in_block = true
    elseif low:match('^%s*#%+end_') then
      in_block = false
    end
    local headline = heading_line and by_line[heading_line] or nil
    -- lines of an entry that is not listed (archived, closed file part) are skipped
    local listed = heading_line == nil or headline ~= nil
    if listed and not in_block and not (headline and headline:is_archived()) then
      local sexp, rest = leading_sexp(line)
      if sexp then
        local list = M.read(sexp)
        if list then
          table.insert(found, {
            list = list,
            filename = file.filename,
            text = vim.trim(rest),
            kind = 'entry',
            headline = headline,
            category = headline and headline:get_category() or file:get_category(),
            line = index,
          })
        end
      elseif headline then
        for before, col, inner, finish in line:gmatch('([^<]*)()<%%%%(%b())>()') do
          local list = M.read(inner)
          if list then
            local kind = 'plain'
            if index == heading_line + 1 or index == heading_line + 2 then
              if before:match('SCHEDULED:%s*$') then
                kind = 'scheduled'
              elseif before:match('DEADLINE:%s*$') then
                kind = 'deadline'
              end
            end
            table.insert(found, {
              list = list,
              kind = kind,
              headline = headline,
              category = headline:get_category(),
              line = index,
              col = col - 1,
              end_col = finish - 1,
            })
          end
        end
      end
    end
  end
  return found
end

---What is listed on a day.
---@param collected table from M.collect, of every file
---@param day OrgDate
---@return table[] each with `values`, and for an entry its `shown` text
function M.on(collected, day)
  local date = { y = day.year, m = day.month, d = day.day }
  local out = {}
  for _, item in ipairs(collected) do
    local ok, values = pcall(M.match, item.list, date)
    if ok and values then
      local hit = setmetatable({ values = values }, { __index = item })
      if item.kind == 'entry' then
        hit.shown = item.literal and item.text
          or item.text ~= '' and M.expand(item.text, values)
          or 'SEXP entry returned empty string'
        local h, m = hit.shown:match('^(%d%d?):(%d%d)')
        if h and tonumber(h) < 24 and tonumber(m) < 60 then
          hit.time = day:set({ hour = tonumber(h), min = tonumber(m), date_only = false })
        end
      end
      table.insert(out, hit)
    end
  end
  return out
end

-- Search a bounded civil-date interval, including both endpoints.
function M.first_match(list, first, last)
  local day = first
  while day:is_same_or_before(last, 'day') do
    local ok, values = pcall(M.match, list, { y = day.year, m = day.month, d = day.day })
    if not ok then
      return
    end
    if values then
      return day
    end
    day = day:add({ day = 1 })
  end
end

return M
