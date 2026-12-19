local Highlights = require('orgmode.colors.highlights')
local hl_map = Highlights.get_agenda_hl_map()
local config = require('orgmode.config')
local FUTURE_DEADLINE_AS_WARNING_DAYS = math.floor(config.org_deadline_warning_days / 2)
local function add_padding(datetime)
  if datetime:len() >= 10 then
    return datetime .. ' '
  end
  return datetime .. ' ' .. config.org_agenda_time_grid.time_separator .. ' '
end

---@class OrgAgendaItem
---@field date OrgDate
---@field headline_date OrgDate
---@field real_date OrgDate
---@field headline OrgHeadline
---@field is_valid boolean
---@field is_today boolean
---@field is_same_day boolean
---@field is_in_date_range boolean
---@field date_range_days number
---@field label string
---@field index number
---@field log? 'closed' | 'clock' | 'state' set on an item of log mode
---@field state_change? { state: string, note?: string } the change of a 'state' item
---@field clock_issue? string
---@field clock? table the clock of a 'clock' item
local AgendaItem = {}

---@param headline_date OrgDate single date in a headline
---@param headline OrgHeadline
---@param date OrgDate date for which item should be rendered
---@param index? number
---@return OrgAgendaItem
function AgendaItem:new(headline_date, headline, date, index)
  local opts = {}
  opts.headline_date = headline_date
  opts.real_date = headline_date
  opts.headline = headline
  opts.date = date
  opts.index = index or 1
  opts.is_valid = false
  opts.is_today = date:is_today()
  opts.repeats_on_date = false
  opts.is_same_day = headline_date:is_same(date, 'day')
  -- A date written in the zone of its entry is shown as the viewer's clock
  -- has it, which can be on another day and differs between repeats.
  local occurrence
  if headline_date.zoned then
    occurrence = headline_date:occurrence_on(date, config:get_repeat_count(), headline_date.agenda_part)
    opts.is_same_day = occurrence ~= nil
    if occurrence then
      opts.headline_date = occurrence
      opts.real_date = occurrence
    end
  elseif not opts.is_same_day then
    local repeat_count = config:get_repeat_count()
    opts.repeats_on_date = headline_date:repeats_on(date, repeat_count)
    opts.is_same_day = opts.repeats_on_date
  end
  local plain = headline_date:is_none()
    or (headline_date.type == 'NONE' and not headline_date.active and config.org_agenda_include_inactive_timestamps)
  opts.is_in_date_range = plain and headline_date:is_in_date_range(date) or false
  opts.date_range_days = headline_date:get_date_range_days()
  opts.label = ''
  if headline_date:is_scheduled() then
    opts.habit = require('orgmode.agenda.habit').of(headline)
  end
  if opts.repeats_on_date then
    opts.real_date = opts.headline_date:apply_repeater_until(opts.date)
  end
  setmetatable(opts, self)
  self.__index = self
  opts:_process()
  return opts
end

---An item of log mode: the entry was closed, or worked on, on this day.
---@param kind 'closed' | 'clock' | 'state'
---@param headline OrgHeadline
---@param date OrgDate when it was closed, when the clock started, or when the state changed
---@param day OrgDate day of the agenda
---@param index number
---@param clock? { start_time: OrgDate, end_time?: OrgDate, duration?: OrgDuration }
---@param change? { state: string, note?: string } the state change of a 'state' item
---@return OrgAgendaItem
function AgendaItem:new_log(kind, headline, date, day, index, clock, change)
  local item = setmetatable({
    headline_date = date,
    real_date = date,
    headline = headline,
    date = day,
    index = index,
    is_valid = true,
    is_today = day:is_today(),
    is_same_day = true,
    is_in_date_range = false,
    date_range_days = 0,
    repeats_on_date = false,
    log = kind,
    clock = clock,
    state_change = change,
    label = '',
  }, self)
  self.__index = self
  item:_generate_data()
  return item
end

---An entry listed because a diary-style timestamp (`<%%(...)>`) holds on
---the day.
---@param kind 'plain' | 'scheduled' | 'deadline'
---@param headline OrgHeadline
---@param day OrgDate
---@param index number
---@return OrgAgendaItem
function AgendaItem:new_diary(kind, headline, day, index)
  local item = setmetatable({
    headline_date = day,
    real_date = day,
    headline = headline,
    date = day,
    index = index,
    is_valid = true,
    is_today = day:is_today(),
    is_same_day = true,
    is_in_date_range = false,
    date_range_days = 0,
    repeats_on_date = false,
    log = 'diary',
    diary_kind = kind,
    label = '',
  }, self)
  self.__index = self
  item:_generate_data()
  return item
end

---@param headline OrgHeadline
function AgendaItem:set_headline(headline)
  self.headline = headline
  if self.is_valid then
    self:_generate_data()
  end
end

function AgendaItem:_process()
  if self.is_today then
    self.is_valid = self:_is_valid_for_today()
  else
    self.is_valid = self:_is_valid_for_date()
  end

  if self.is_valid then
    self:_generate_data()
  end
end

function AgendaItem:_generate_data()
  self.label = self:_generate_label()
end

---A habit is listed on today only (unless configured otherwise), from its
---scheduled date on, and not once it is done.
---@private
---@return boolean | nil nil when the usual rules decide
function AgendaItem:_is_valid_habit()
  if self.headline:is_done() or not config.org_habit_show_habits then
    return false
  end
  if not self.is_today then
    if config.org_habit_show_habits_only_for_today then
      return false
    end
    return nil
  end
  if config.org_habit_show_all_today then
    return true
  end
  return self.is_same_day or self.headline_date:is_before(self.date, 'day')
end

---Inactive timestamps are listed only on request
---@return boolean
function AgendaItem:_date_is_listed()
  return self.headline_date.active or config.org_agenda_include_inactive_timestamps or false
end

function AgendaItem:_is_valid_for_today()
  if not self:_date_is_listed() or self.headline_date:is_closed() or self.headline_date:is_obsolete_range_end() then
    return false
  end
  if self.habit then
    return self:_is_valid_habit()
  end
  if self.headline_date:is_none() then
    return self.is_same_day or self.is_in_date_range
  end

  if self.headline_date:is_deadline() then
    if self.headline:is_done() and config.org_agenda_skip_deadline_if_done then
      return false
    end
    if self.headline_date.is_date_range_end then
      return false
    end
    if self.is_same_day then
      return true
    end
    if self.headline_date:is_before(self.date, 'day') then
      return not self.headline:is_done()
    end
    return not self.headline:is_done()
      and self.date:is_between(self.headline_date:get_adjusted_date(), self.headline_date, 'day')
  end

  if self.headline:is_done() and config.org_agenda_skip_scheduled_if_done then
    return false
  end

  if not self.headline_date:get_negative_adjustment() then
    if self.is_same_day then
      return true
    end
    if self.headline_date:is_before(self.date, 'day') and not self.headline:is_done() then
      return true
    end
    return false
  end

  if self.headline_date:get_adjusted_date():is_same_or_before(self.date, 'day') and not self.headline:is_done() then
    return true
  end

  return false
end

function AgendaItem:_is_valid_for_date()
  if not self:_date_is_listed() or self.headline_date:is_closed() or self.headline_date:is_obsolete_range_end() then
    return false
  end

  if self.headline:is_done() then
    if self.headline_date:is_deadline() and config.org_agenda_skip_deadline_if_done then
      return false
    end
    if self.headline_date:is_scheduled() and config.org_agenda_skip_scheduled_if_done then
      return false
    end
  end

  if
    (self.headline_date:is_deadline() or self.headline_date:is_scheduled()) and self.headline_date.is_date_range_end
  then
    return false
  end

  if self.habit and self:_is_valid_habit() == false then
    return false
  end

  if not self.headline_date:is_scheduled() or not self.headline_date:get_negative_adjustment() then
    return self.is_same_day or self.is_in_date_range
  end

  return false
end

function AgendaItem:_generate_label()
  if self.log == 'diary' then
    return ({ scheduled = 'Scheduled:', deadline = 'Deadline:' })[self.diary_kind] or ''
  end
  if self.log == 'closed' then
    local closed_time = self.headline_date:has_time() and add_padding(self.headline_date:format_time()) or ''
    return closed_time .. 'Closed:'
  end
  if self.log == 'state' then
    local state_time = self.headline_date:has_time() and add_padding(self.headline_date:format_time()) or ''
    return state_time .. 'State:'
  end
  if self.log == 'clock' then
    local clock_time = self.clock.start_time:format_time()
    if self.clock.end_time then
      clock_time = clock_time .. '-' .. self.clock.end_time:format_time()
    end
    return add_padding(clock_time) .. 'Clocked:'
  end
  if self.headline_date.is_arrival then
    -- The end of an entry that started on an earlier day (a flight landing)
    local separator = config.org_agenda_time_grid.time_separator
    return ('%s %s Arrives:'):format(self.headline_date:format('%H:%M'), separator)
  end
  local time = self.headline_date:has_time() and add_padding(self:_format_time(self.headline_date)) or ''
  -- an inactive timestamp, listed on request: Emacs marks the line with `[`
  local mark = (not self.headline_date.active and not self.headline_date:is_closed()) and '[' or ''
  if self.headline_date.zoned and self.is_same_day then
    local days = self.headline_date:get_end_day_offset()
    if days > 0 then
      time = time:gsub('^(%d%d:%d%d%-%d%d:%d%d)', '%1+' .. days, 1)
    end
  end
  if self.headline_date:is_deadline() then
    if self.is_same_day then
      return time .. 'Deadline:'
    end
    return self.headline_date:humanize(self.date) .. ':'
  end

  if self.habit then
    -- as Emacs: only the time of day, also when the date is another day
    return (time:gsub('%s+$', ''))
  end

  if self.headline_date:is_scheduled() then
    if self.is_same_day then
      return time .. 'Scheduled:'
    end

    local diff = math.abs(self.date:diff(self.headline_date))

    return 'Sched. ' .. diff .. 'x:'
  end

  if self.headline_date.is_date_range_start then
    if not self.is_in_date_range then
      return time .. mark
    end
    local range = string.format('(%d/%d):', self.date:diff(self.headline_date) + 1, self.date_range_days)
    if not self.is_same_day then
      return mark .. range
    end
    return time .. mark .. range
  end

  if self.headline_date.is_date_range_end then
    local range = string.format('(%d/%d):', self.date_range_days, self.date_range_days)
    return time .. mark .. range
  end

  return time .. mark
end

---@private
---@param date OrgDate
function AgendaItem:_format_time(date)
  local formatted_time = date:format_time()

  -- e.g. <2024-09-24 Sun 10:00-11:00>
  if date:has_time_range() then
    return formatted_time
  end

  local date_range_end = date:get_date_range_end()

  -- Format same day date ranges as a time range if the date itself
  -- does not have a time range (e.g. <2023-09-24 Sun 10:00-11:00)
  -- example: <2023-09-24 Sun 10:00>--<2023-09-24 Sun 11:00>
  -- result: 10:00-11:00
  if date_range_end and date_range_end:is_same(date, 'day') and date_range_end:has_time() then
    return formatted_time .. '-' .. date_range_end:format_time()
  end

  return formatted_time
end

---@return string | nil
function AgendaItem:get_hlgroup()
  if self.log then
    return nil
  end
  if self.headline_date:is_deadline() then
    if self.headline:is_done() then
      return hl_map.ok
    end
    if self.is_today and self.headline_date:is_after(self.date, 'day') then
      local diff = math.abs(self.date:diff(self.headline_date))
      if diff <= FUTURE_DEADLINE_AS_WARNING_DAYS then
        return hl_map.upcoming_deadline
      end
      return nil
    end

    return hl_map.deadline
  end

  if self.headline_date:is_scheduled() then
    if self.headline_date:is_past('day') and not self.headline:is_done() then
      return hl_map.warning
    end

    return hl_map.ok
  end

  return nil
end

function AgendaItem:get_todo_hlgroup()
  local todo_keyword, _, type = self.headline:get_todo()
  if not todo_keyword then
    return
  end
  return hl_map[todo_keyword] or hl_map[type], todo_keyword
end

function AgendaItem:get_priority_hlgroup()
  local priority, priority_node = self.headline:get_priority()
  if not priority_node then
    return
  end
  return Highlights.priority_group(self.headline.file, priority), priority
end

return AgendaItem
