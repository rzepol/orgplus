local utils = require('orgmode.utils')
---@alias OrgAgendaSortingStrategy
---| 'time-up'
---| 'time-down'
---| 'priority-down'
---| 'priority-up'
---| 'urgency-down'
---| 'urgency-up'
---| 'tag-up'
---| 'tag-down'
---| 'todo-state-up'
---| 'todo-state-down'
---| 'clocked-up'
---| 'clocked-down'
---| 'category-up'
---| 'category-down'
---| 'category-keep'
---| 'habit-up'
---| 'habit-down'
local SortingStrategy = {}

---@class SortableEntry
---@field date OrgDate Available only in agenda view
---@field headline? OrgHeadline
---@field index number Index of the entry in the fetched list
---@field is_day_match? boolean Is this entry a match for the given day. Available only in agenda view
---@field day? OrgDate Day of the agenda the entry is listed on. Available only in agenda view
---@field _cache? table<string, any> Values computed once per entry by `cached()`

---Values that strategies read from the headline are computed once per entry,
---instead of on every comparison
---@param entry SortableEntry
---@param key string
---@param compute fun(headline: OrgHeadline): any
---@return any
local function cached(entry, key, compute)
  local cache = entry._cache
  if not cache then
    cache = {}
    entry._cache = cache
  end
  local value = cache[key]
  if value == nil then
    value = compute(entry.headline)
    cache[key] = value
  end
  return value
end

local function priority_sort_value(headline)
  return headline:get_priority_sort_value()
end

local function sorted_tags(headline)
  return headline:tags_to_string(true)
end

local function todo_index(headline)
  local _, _, _, index = headline:get_todo()
  -- `false` instead of `nil`, so a headline without a todo keyword is cached too
  return index or false
end

local function file_category(headline)
  return headline.file:get_category()
end

local function is_clocked_in(headline)
  return headline:is_clocked_in()
end

---@param a SortableEntry
---@param b SortableEntry
function SortingStrategy.time_up(a, b)
  if a.is_day_match and b.is_day_match then
    if a.date:has_time() and b.date:has_time() then
      if a.date.timestamp ~= b.date.timestamp then
        return a.date.timestamp < b.date.timestamp
      end
      return
    end
  end
  if a.is_day_match and a.date:has_time() then
    return true
  end

  if b.is_day_match and b.date:has_time() then
    return false
  end
end

---@param a SortableEntry
---@param b SortableEntry
function SortingStrategy.time_down(a, b)
  local time_up = SortingStrategy.time_up(a, b)
  if type(time_up) == 'boolean' then
    return not time_up
  end
end

---Two habits are ordered by how pressing they are (org-habit-get-urgency)
---@param a SortableEntry
---@param b SortableEntry
---@return boolean | nil
local function habits_by_urgency(a, b)
  if not (a.habit and b.habit and a.day) then
    return nil
  end
  local Habit = require('orgmode.agenda.habit')
  local today = Habit.days_of(a.day)
  local a_urgency, b_urgency = Habit.urgency(a.habit, today), Habit.urgency(b.habit, today)
  if a_urgency ~= b_urgency then
    return a_urgency > b_urgency
  end
  return nil
end

---Habits before other entries
---@param a SortableEntry
---@param b SortableEntry
function SortingStrategy.habit_up(a, b)
  local a_habit, b_habit = a.habit ~= nil, b.habit ~= nil
  if a_habit ~= b_habit then
    return a_habit
  end
end

---Habits after other entries
---@param a SortableEntry
---@param b SortableEntry
function SortingStrategy.habit_down(a, b)
  local habit_up = SortingStrategy.habit_up(a, b)
  if type(habit_up) == 'boolean' then
    return not habit_up
  end
end

---@param a SortableEntry
---@param b SortableEntry
function SortingStrategy.priority_down(a, b)
  if not a.headline or not b.headline then
    return
  end
  local by_urgency = habits_by_urgency(a, b)
  if by_urgency ~= nil then
    return by_urgency
  end
  local a_priority = cached(a, 'priority', priority_sort_value)
  local b_priority = cached(b, 'priority', priority_sort_value)
  if a_priority ~= b_priority then
    return a_priority > b_priority
  end
  if a.date and b.date then
    local is_same = a.date:is_same(b.date)
    if not is_same then
      return a.date:is_before(b.date)
    end
    if a.date.type ~= b.date.type then
      return a.date:get_type_sort_value() < b.date:get_type_sort_value()
    end
  end
end

---Urgency as computed by Emacs: priority, raised for scheduled items (more the longer
---they are overdue) and, on today, adjusted by the distance to the deadline.
---@param entry SortableEntry
---@return number
local function urgency(entry)
  -- Priority always outweighs the date based adjustments
  local value = (entry.headline and cached(entry, 'priority', priority_sort_value) or 0) * 1000
  local date = entry.date
  if not date then
    return value
  end
  local day = entry.day
  if date:is_scheduled() then
    local overdue = 0
    if day and not entry.is_day_match then
      overdue = math.max(0, day:diff(date, 'day'))
    end
    return value + 99 + overdue
  end
  if date:is_deadline() then
    if day and day:is_today() and not entry.is_day_match then
      return value - date:diff(day, 'day')
    end
    return value
  end
  return value
end

---@param a SortableEntry
---@param b SortableEntry
function SortingStrategy.urgency_down(a, b)
  if not a.headline or not b.headline then
    return
  end
  local by_urgency = habits_by_urgency(a, b)
  if by_urgency ~= nil then
    return by_urgency
  end
  local a_urgency = cached(a, 'urgency', function()
    return urgency(a)
  end)
  local b_urgency = cached(b, 'urgency', function()
    return urgency(b)
  end)
  if a_urgency ~= b_urgency then
    return a_urgency > b_urgency
  end
end

function SortingStrategy.urgency_up(a, b)
  local urgency_down = SortingStrategy.urgency_down(a, b)
  if type(urgency_down) == 'boolean' then
    return not urgency_down
  end
end

function SortingStrategy.priority_up(a, b)
  local priority_down = SortingStrategy.priority_down(a, b)
  if type(priority_down) == 'boolean' then
    return not priority_down
  end
end

---@param a SortableEntry
---@param b SortableEntry
function SortingStrategy.tag_up(a, b)
  if not a.headline or not b.headline then
    return
  end
  local a_tags = cached(a, 'tags', sorted_tags)
  local b_tags = cached(b, 'tags', sorted_tags)
  if a_tags == '' and b_tags == '' then
    return
  end
  if a_tags == b_tags then
    return
  end
  if a_tags == '' then
    return false
  end
  if b_tags == '' then
    return true
  end
  return a_tags < b_tags
end

---@param a SortableEntry
---@param b SortableEntry
function SortingStrategy.tag_down(a, b)
  local tag_up = SortingStrategy.tag_up(a, b)
  if type(tag_up) == 'boolean' then
    return not tag_up
  end
end

---@param a SortableEntry
---@param b SortableEntry
function SortingStrategy.todo_state_up(a, b)
  if not a.headline or not b.headline then
    return
  end
  local a_index = cached(a, 'todo_index', todo_index)
  local b_index = cached(b, 'todo_index', todo_index)
  if a_index and b_index then
    if a_index ~= b_index then
      return a_index < b_index
    end
    return nil
  end
  if a_index then
    return true
  end
  if b_index then
    return false
  end
end

---@param a SortableEntry
---@param b SortableEntry
function SortingStrategy.todo_state_down(a, b)
  local todo_state_up = SortingStrategy.todo_state_up(a, b)
  if type(todo_state_up) == 'boolean' then
    return not todo_state_up
  end
end

---@param a SortableEntry
---@param b SortableEntry
function SortingStrategy.category_up(a, b)
  if not a.headline or not b.headline then
    return
  end
  local a_category = cached(a, 'category', file_category)
  local b_category = cached(b, 'category', file_category)
  if a_category ~= b_category then
    return a_category < b_category
  end
end

---@param a SortableEntry
---@param b SortableEntry
function SortingStrategy.category_down(a, b)
  local category_up = SortingStrategy.category_up(a, b)
  if type(category_up) == 'boolean' then
    return not category_up
  end
end

---@param a SortableEntry
---@param b SortableEntry
function SortingStrategy.category_keep(a, b)
  if not a.headline or not b.headline then
    return
  end
  if a.headline.file.index ~= b.headline.file.index then
    return a.headline.file.index < b.headline.file.index
  end
end

---@param a SortableEntry
---@param b SortableEntry
function SortingStrategy.clocked_up(a, b)
  local a_clocked_in = cached(a, 'clocked_in', is_clocked_in)
  local b_clocked_in = cached(b, 'clocked_in', is_clocked_in)
  if a_clocked_in and not b_clocked_in then
    return true
  end
  if not a_clocked_in and b_clocked_in then
    return false
  end
end

---@param a SortableEntry
---@param b SortableEntry
function SortingStrategy.clocked_down(a, b)
  local clocked_up = SortingStrategy.clocked_up(a, b)
  if type(clocked_up) == 'boolean' then
    return not clocked_up
  end
end

---@param a SortableEntry
---@param b SortableEntry
---Order in which Emacs collects agenda entries of a file:
---deadlines, scheduled, plain timestamps and then date ranges
---@param entry SortableEntry
---@return number
local function date_kind_rank(entry)
  local date = entry.date
  if not date then
    return 0
  end
  if date:is_deadline() then
    return 1
  end
  if date:is_scheduled() then
    return 2
  end
  if date.is_date_range_start or date.is_date_range_end then
    return 4
  end
  return 3
end

---@param a SortableEntry
---@param b SortableEntry
local fallback_sort = function(a, b)
  if not a.headline or not b.headline then
    return
  end
  if a.headline.file.index ~= b.headline.file.index then
    return a.headline.file.index < b.headline.file.index
  end

  local a_rank, b_rank = date_kind_rank(a), date_kind_rank(b)
  if a_rank ~= b_rank then
    return a_rank < b_rank
  end

  return a.index < b.index
end

---@generic T
---@param items T[]
---@param strategies OrgAgendaSortingStrategy[]
---@param make_entry fun(item: T): SortableEntry
local function sort(items, strategies, make_entry)
  -- Strategies after an unknown one are not applied
  local sorting_fns = {}
  for _, fn in ipairs(strategies) do
    local sorting_fn = SortingStrategy[fn:gsub('-', '_')]
    if not sorting_fn then
      utils.echo_error('Unknown sorting strategy: ' .. fn)
      break
    end
    table.insert(sorting_fns, sorting_fn)
  end

  local entries = {}
  for _, item in ipairs(items) do
    entries[item] = make_entry(item)
  end

  table.sort(items, function(a, b)
    local entry_a = entries[a]
    local entry_b = entries[b]

    for _, sorting_fn in ipairs(sorting_fns) do
      local result = sorting_fn(entry_a, entry_b)
      if result ~= nil then
        return result
      end
    end

    return fallback_sort(entry_a, entry_b)
  end)

  return items
end

return {
  sort = sort,
}
