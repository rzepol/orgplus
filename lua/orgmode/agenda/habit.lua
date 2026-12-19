-- Habits (Emacs: org-habit). A habit is a TODO entry with `:STYLE: habit`
-- and a repeating SCHEDULED date. The agenda shows it with a graph of the
-- days it was done, coloured by how consistently.
--
-- The arithmetic follows org-habit.el and is compared with it in the tests.
local config = require('orgmode.config')

local M = {}

local units = { d = 1, w = 7, m = 30.4, y = 365.25 }

---Days of a date since 1970-01-01, whatever the time zone.
---@param year integer
---@param month integer
---@param day integer
---@return integer
function M.days(year, month, day)
  if month <= 2 then
    year = year - 1
  end
  local era = math.floor(year / 400)
  local yoe = year - era * 400
  local doy = math.floor((153 * (month + (month > 2 and -3 or 9)) + 2) / 5) + day - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

---@param date { year: integer, month: integer, day: integer }
---@return integer
function M.days_of(date)
  return M.days(date.year, date.month, date.day)
end

---@param text string `2d`, `1w`
---@return integer | nil
function M.duration_to_days(text)
  local count, unit = text:match('(%d+)([dwmy])')
  if not count then
    return nil
  end
  return math.floor(tonumber(count) * units[unit])
end

---@class OrgHabit
---@field scheduled integer day number of the scheduled date
---@field s_repeat integer days between repeats
---@field deadline? integer day number, when the repeater has a second period
---@field d_repeat? integer the second period of `.+2d/4d`, in days
---@field done integer[] day numbers it was done on, oldest first
---@field type string `+`, `++` or `.+`

---@param scheduled integer day number
---@param repeater string `.+2d/4d`
---@param done integer[] day numbers
---@return OrgHabit | nil, string? reason
function M.new(scheduled, repeater, done)
  local kind = repeater and repeater:match('^([%.%+]?%+)')
  if not kind then
    return nil, 'no repeater'
  end
  local s_repeat = M.duration_to_days(repeater)
  if not s_repeat or s_repeat < 1 then
    return nil, 'the repeat period is less than a day'
  end
  local habit = { scheduled = scheduled, s_repeat = s_repeat, type = kind }
  local second = repeater:match('/(%d+[dwmy])')
  if second then
    habit.d_repeat = M.duration_to_days(second)
    if habit.d_repeat <= s_repeat then
      return nil, 'the second period is not longer than the first'
    end
    habit.deadline = scheduled + (habit.d_repeat - s_repeat)
  end
  habit.done = vim.deepcopy(done or {})
  table.sort(habit.done)
  return habit
end

local cache = setmetatable({}, { __mode = 'k' })

---The habit of an entry, or nil when it is not one (or not a usable one).
---@param headline OrgHeadline
---@return OrgHabit | nil
function M.of(headline)
  local known = cache[headline]
  if known ~= nil then
    return known or nil
  end
  local habit = nil
  local style = headline:get_property('STYLE', false)
  local scheduled = style == 'habit' and headline:get_scheduled_date()
  if scheduled then
    local repeater = scheduled:get_repeater()
    local keywords = config:get_todo_keywords()
    local limit = config.org_habit_preceding_days + config.org_habit_following_days
    local done = {}
    local changes = headline:get_state_changes()
    table.sort(changes, function(a, b)
      return a.date.timestamp > b.date.timestamp
    end)
    for _, change in ipairs(changes) do
      local keyword = keywords:find(change.state)
      if keyword and keyword.type == 'DONE' and #done < limit then
        table.insert(done, M.days_of(change.date))
      end
    end
    habit = repeater and M.new(M.days_of(scheduled), repeater, done) or nil
  end
  cache[headline] = habit or false
  return habit
end

local function deadline_of(habit)
  return habit.deadline or habit.scheduled
end

---How pressing the habit is on a day, for sorting (org-habit-get-urgency).
---@param habit OrgHabit
---@param now integer day number
---@return integer
function M.urgency(habit, now)
  local value = 1000 + (now - habit.scheduled) * 10
  local deadline = deadline_of(habit)
  if habit.scheduled ~= deadline and now == deadline then
    value = value + 50
  end
  local slip = now - (deadline - 1)
  if slip > 0 then
    value = value + slip * 100
  else
    value = value + slip * 10
  end
  return value
end

---The colour of a day: `clear` (too early), `ready`, `alert` (the last
---day) or `overdue`.
---@param habit OrgHabit
---@param day integer day number
---@param scheduled_then? integer what the scheduled date was on that day
---@param done? boolean it was done on that day
---@return string
function M.state(habit, day, scheduled_then, done)
  local scheduled = scheduled_then or habit.scheduled
  local d_repeat = habit.d_repeat or habit.s_repeat
  local deadline = scheduled_then and (scheduled_then + (d_repeat - habit.s_repeat)) or deadline_of(habit)
  if day < scheduled then
    return 'clear'
  elseif day < deadline then
    return 'ready'
  elseif day == deadline then
    return done and 'ready' or 'alert'
  elseif done and config.org_habit_show_done_always_green then
    return 'ready'
  end
  return 'overdue'
end

---The graph from day `start` up to, not including, day `finish`.
---@param habit OrgHabit
---@param start integer
---@param now integer
---@param finish integer
---@return { char: string, face: string }[] cells `face` is a state, with `_future` for the paler colour
function M.graph(habit, start, now, finish)
  local all = habit.done
  local at = 1 -- index of the next done date not passed yet
  local last_done = nil
  local scheduled = habit.scheduled
  local s_repeat = habit.s_repeat
  local cells = {}
  while all[at] and all[at] < start do
    last_done = all[at]
    at = at + 1
  end
  local day = start
  while day < finish do
    local past = day < now
    local today = day == now
    local done = all[at] ~= nil and all[at] == day
    local state
    if past and not last_done and not (scheduled < now) then
      state = (all[1] ~= nil and all[1] == day) and 'ready' or 'clear'
    else
      local scheduled_then = nil
      if past and last_done then
        if all[at] == nil then
          scheduled_then = scheduled
        elseif habit.type == '.+' then
          scheduled_then = last_done + s_repeat
        elseif habit.type == '+' then
          scheduled_then = scheduled - (#all - at + 1) * s_repeat
        else
          local first = all[1]
          local shift = (scheduled - first) % s_repeat
          local s = (shift == 0 and s_repeat or shift) + first
          if first ~= last_done then
            for i = 2, #all do
              s = s + (math.floor(math.max(all[i] - s, 0) / s_repeat) + 1) * s_repeat
              if all[i] == last_done then
                break
              end
            end
          end
          scheduled_then = s
        end
      end
      state = M.state(habit, day, scheduled_then, done)
    end
    local char = ' '
    local marked = false
    if done then
      char = config.org_habit_completed_glyph
      marked = true
      while all[at] ~= nil and all[at] == day do
        last_done = all[at]
        at = at + 1
      end
    elseif today then
      char = config.org_habit_today_glyph
    end
    local future = not (past or today)
    if past and state ~= 'overdue' and not marked then
      future = true
    end
    table.insert(cells, { char = char, face = future and (state .. '_future') or state })
    day = day + 1
  end
  return cells
end

---The graph the agenda shows for a habit on a day.
---@param habit OrgHabit
---@param today integer day number
---@return { char: string, face: string }[]
function M.graph_for(habit, today)
  return M.graph(habit, today - config.org_habit_preceding_days, today, today + config.org_habit_following_days)
end

---Cells as text chunks with their highlight groups.
---@param cells { char: string, face: string }[]
---@return { [1]: string, [2]: string }[]
function M.chunks(cells)
  local chunks = {}
  for _, cell in ipairs(cells) do
    local group = '@org.habit.' .. cell.face
    local last = chunks[#chunks]
    if last and last[2] == group then
      last[1] = last[1] .. cell.char
    else
      table.insert(chunks, { cell.char, group })
    end
  end
  return chunks
end

-- Emacs's colours for a dark and a light background
local colours = {
  dark = {
    clear = '#0000ff', clear_future = '#191970',
    ready = '#228b22', ready_future = '#006400',
    alert = '#ffd700', alert_future = '#b8860b',
    overdue = '#b22222', overdue_future = '#8b0000',
  },
  light = {
    clear = '#8270f9', clear_future = '#d6e4fc',
    ready = '#4df946', ready_future = '#acfca9',
    alert = '#f5f946', alert_future = '#fafca9',
    overdue = '#f9372d', overdue_future = '#fc9590',
  },
}

function M.define_highlights()
  local dark = vim.o.background ~= 'light'
  for name, colour in pairs(dark and colours.dark or colours.light) do
    local light_text = dark and not name:match('^alert')
    vim.api.nvim_set_hl(0, '@org.habit.' .. name, {
      bg = colour,
      fg = light_text and '#ffffff' or '#000000',
      bold = true,
      default = true,
    })
  end
end

function M.setup()
  M.define_highlights()
  vim.api.nvim_create_autocmd({ 'ColorScheme', 'OptionSet' }, {
    group = vim.api.nvim_create_augroup('orgplus_habit_colours', { clear = true }),
    callback = function(ev)
      if ev.event == 'ColorScheme' or ev.match == 'background' then
        M.define_highlights()
      end
    end,
  })
end

return M
