local Date = require('orgmode.objects.date')
local Occurrences = require('orgmode.calendar.occurrences')
local Files = require('orgmode.files')
local config = require('orgmode.config')
local AgendaFilter = require('orgmode.agenda.filter')
local AgendaItem = require('orgmode.agenda.agenda_item')
local AgendaView = require('orgmode.agenda.view.init')
local AgendaLine = require('orgmode.agenda.view.line')
local AgendaLineToken = require('orgmode.agenda.view.token')
local ClockReport = require('orgmode.clock.report')
local utils = require('orgmode.utils')
local SortingStrategy = require('orgmode.agenda.sorting_strategy')
local Promise = require('orgmode.utils.promise')

---@alias OrgAgendaDay { day: OrgDate, agenda_items: OrgAgendaItem[], category_length: number, label_length: 0 }

---@class OrgAgendaSkipContext
---@field headline OrgHeadline
---@field date OrgDate Day of the agenda the item is being added to
---@field agenda_item OrgAgendaItem

---@class OrgAgendaTypeOpts
---@field max_entries? integer
---@field files OrgFiles
---@field agenda_filter OrgAgendaFilter
---@field filter? string
---@field tag_filter? string
---@field category_filter? string
---@field agenda_files string | string[] | nil
---@field span? OrgAgendaSpan
---@field from? OrgDate
---@field start_on_weekday? number | false
---@field start_day? string
---@field header? string
---@field show_clock_report? boolean
---@field show_log? boolean Log mode: also list what was closed and clocked on each day
---@field log_mode_items? ('closed' | 'clock' | 'state')[]
---@field sorting_strategy? OrgAgendaSortingStrategy[]
---@field remove_tags? boolean
---@field skip_function? fun(ctx: OrgAgendaSkipContext): boolean | nil
---@field id? string

---@class OrgAgendaType:OrgAgendaViewType
---@field max_entries? integer
---@field files OrgFiles
---@field agenda_filter OrgAgendaFilter
---@field filter? OrgAgendaFilter
---@field tag_filter? OrgAgendaFilter
---@field category_filter? OrgAgendaFilter
---@field agenda_files string | string[] | nil
---@field span? OrgAgendaSpan
---@field from? OrgDate
---@field to? OrgDate
---@field bufnr? number
---@field start_on_weekday? number | false
---@field start_day? string
---@field header? string
---@field show_clock_report? boolean
---@field clock_report? OrgClockReport
---@field clock_report_view? OrgAgendaView
---@field sorting_strategy? OrgAgendaSortingStrategy[]
---@field remove_tags? boolean
---@field valid_filters? OrgAgendaFilter[]
---@field id? string
---@field private _grid_times { hour: number, min: number }[]
local OrgAgendaType = {}
OrgAgendaType.__index = OrgAgendaType

---@param opts OrgAgendaTypeOpts
function OrgAgendaType:new(opts)
  local data = {
    files = opts.files,
    max_entries = opts.max_entries or config.org_agenda_max_entries,
    agenda_filter = opts.agenda_filter,
    filter = opts.filter and AgendaFilter:new():parse(opts.filter, true) or nil,
    tag_filter = opts.tag_filter and AgendaFilter:new({ types = { 'tags' } }):parse(opts.tag_filter, true) or nil,
    category_filter = opts.category_filter and AgendaFilter:new({ types = { 'categories' } })
      :parse(opts.category_filter, true) or nil,
    span = opts.span or config:get_agenda_span(),
    from = opts.from or Date.today(),
    to = nil,
    clock_report = nil,
    show_clock_report = opts.show_clock_report or false,
    show_log = utils.if_nil(opts.show_log, config.org_agenda_start_with_log_mode) and true or false,
    show_entry_text = utils.if_nil(opts.show_entry_text, config.org_agenda_start_with_entry_text_mode) and true or false,
    log_mode_items = opts.log_mode_items or config.org_agenda_log_mode_items,
    start_on_weekday = utils.if_nil(opts.start_on_weekday, config.org_agenda_start_on_weekday),
    start_day = utils.if_nil(opts.start_day, config.org_agenda_start_day),
    agenda_files = opts.agenda_files,
    header = opts.header,
    sorting_strategy = opts.sorting_strategy or vim.tbl_get(config.org_agenda_sorting_strategy, 'agenda') or {},
    id = opts.id,
    remove_tags = utils.if_nil(opts.remove_tags, config.org_agenda_remove_tags),
    skip_function = utils.if_nil(opts.skip_function, config.org_agenda_skip_function),
  }
  data.valid_filters = vim.tbl_filter(function(filter)
    return filter and true or false
  end, {
    data.filter,
    data.tag_filter,
    data.category_filter,
    data.agenda_filter,
  })
  local this = setmetatable(data, OrgAgendaType)
  this:_set_date_range()
  this:_setup_agenda_files()
  return this
end

function OrgAgendaType:prepare()
  return Promise.resolve(self)
end

function OrgAgendaType:redo()
  if self.agenda_files then
    self.files:load_sync(true)
  end
end

function OrgAgendaType:_setup_agenda_files()
  if not self.agenda_files then
    return
  end
  self.files = Files:new({
    paths = self.agenda_files,
    cache = true,
  }):load_sync(true)
end

function OrgAgendaType:advance_span(count, direction)
  count = count or 1
  direction = direction * count
  local action = { [self.span] = direction }
  if type(self.span) == 'number' then
    action = { day = self.span * direction }
  end
  self.from = self.from:add(action)
  self.to = self.to:add(action)
  return self
end

function OrgAgendaType:change_span(span)
  if span == self.span then
    return
  end
  if span == 'year' then
    local c = vim.fn.confirm('Are you sure you want to print agenda for the whole year?', '&Yes\n&No')
    if c ~= 1 then
      return
    end
  end
  local from = nil
  if self.view and self.view:is_in_range() then
    local agenda_line = self:get_line(vim.fn.line('.'))
    local metadata = agenda_line and agenda_line.metadata or {}
    ---@type OrgDate
    local cursor_date = metadata.agenda_day or (metadata.agenda_item and metadata.agenda_item.date)
    if cursor_date and span == 'week' then
      from = cursor_date
    elseif cursor_date and type(span) == 'string' then
      from = cursor_date:start_of(span)
    end
  end
  self.span = span
  self:_set_date_range(from)
  return self
end

function OrgAgendaType:_jump_to_date(date)
  for _, line in ipairs(self.view.lines) do
    if line.metadata.agenda_day and line.metadata.agenda_day:is_same(date, 'day') then
      return vim.fn.cursor({ line.line_nr, 0 })
    end
  end
end

function OrgAgendaType:goto_date(date)
  self.to = nil
  self:_set_date_range(date)
  local was_line_in_view = self.view:is_in_range(vim.fn.line('.'))
  self.after_render = function()
    if was_line_in_view then
      self:_jump_to_date(date)
    end
  end
end

function OrgAgendaType:reset()
  return self:goto_date(Date.today())
end

---@return OrgAgendaLine[]
function OrgAgendaType:get_lines()
  return self.view.lines
end

---@param row number
---@return OrgAgendaLine | nil
function OrgAgendaType:get_line(row)
  return utils.find(self.view.lines, function(line)
    return line.line_nr == row
  end)
end

---@private
---@param line? number
---@return OrgDate
function OrgAgendaType:_get_jump_to_date(line)
  line = line or vim.fn.line('.')
  if not self.view then
    return Date.now():start_of('day')
  end
  if self.span == 'day' then
    return self.from
  end

  local agenda_line = self:get_line(line)
  if not agenda_line then
    return self.from
  end

  ---@type OrgDate
  local agenda_line_date = agenda_line.metadata.agenda_day
    or (agenda_line.metadata.agenda_item and agenda_line.metadata.agenda_item.date)

  if not agenda_line_date then
    return self.from
  end

  if self.span == 'week' then
    local range = self.from:get_range_until(self.to)
    for _, date in ipairs(range) do
      if date:get_isoweekday() == agenda_line_date:get_isoweekday() then
        return date
      end
    end
  end

  if self.span == 'month' then
    return self.from:set({ day = agenda_line_date.day })
  end

  if self.span == 'year' then
    return self.from:set({ day = agenda_line_date.day, month = agenda_line_date.month })
  end

  return self.from
end

---@param bufnr? number
---@param current_line? number
function OrgAgendaType:render(bufnr, current_line)
  self.bufnr = bufnr or 0
  local jump_to_date = self.from
  local was_line_in_view = true
  if self.view then
    was_line_in_view = self.view:is_in_range(current_line)
  end
  if was_line_in_view then
    jump_to_date = self:_get_jump_to_date(current_line)
  end
  local agenda_days = self:_get_agenda_days()

  local agendaView = AgendaView:new({ bufnr = self.bufnr })
  agendaView:add_line(AgendaLine:single_token({
    content = self:_get_title(),
    hl_group = '@org.agenda.header',
  }))

  for _, agenda_day in ipairs(agenda_days) do
    local is_today = agenda_day.day:is_today()
    local is_weekend = agenda_day.day:is_weekend()
    local add_highlight = is_today or is_weekend

    agendaView:add_line(AgendaLine:single_token({
      content = self:_format_day(agenda_day.day),
      hl_group = add_highlight
          and ((is_today and is_weekend) and '@org.agenda.weekend.today' or (is_today and '@org.agenda.today') or '@org.agenda.weekend')
        or nil,
    }, {
      metadata = {
        agenda_day = agenda_day.day,
      },
    }))

    for _, agenda_item in ipairs(agenda_day.agenda_items) do
      -- If there is an index value, this is an AgendaItem instance
      if agenda_item.diary then
        agendaView:add_line(self:_diary_line(agenda_item.diary, agenda_day))
      elseif agenda_item.index then
        agendaView:add_line(self:_build_line(agenda_item, agenda_day))
        if self.show_entry_text and not agenda_item.log then
          local leader = config.org_agenda_entry_text_leaders or '    > '
          for _, text in ipairs(require('orgmode.agenda.entry_text').of(agenda_item.headline, config.org_agenda_entry_text_maxlines)) do
            agendaView:add_line(AgendaLine:single_token({
              content = leader .. text,
              hl_group = 'Comment',
            }, { metadata = { entry_text = true } }))
          end
        end
      else
        agendaView:add_line(self:_build_time_grid_line(agenda_item, agenda_day))
      end
    end

    for _, extra in ipairs(self:_get_extra_day_lines(agenda_day)) do
      agendaView:add_line(extra)
    end
  end

  if self.show_clock_report then
    agendaView:add_line(AgendaLine:single_token({
      content = '',
    }))
    local clock_report = ClockReport:new({
      from = self.from,
      to = self.to,
      files = self.files,
    }):get_table_report(agendaView.lines[#agendaView.lines].line_nr)

    for _, row in ipairs(clock_report.rows) do
      local line = AgendaLine:new({
        separator = '|',
      })
      for i, cell in ipairs(row.cells) do
        if i == 1 then
          line:add_token(AgendaLineToken:new({
            content = '',
            hl_group = '@org.bold',
          }))
        end
        local hl_group = '@org.bold'
        if cell.reference then
          line:set_headline(cell.reference)
          hl_group = '@org.hyperlink'
        end
        line:add_token(AgendaLineToken:new({
          content = cell.content,
          hl_group = hl_group,
          trim_for_hl = true,
        }))
      end
      line:add_token(AgendaLineToken:new({
        content = '',
        hl_group = '@org.bold',
      }))
      agendaView:add_line(line)
    end
  end

  self.view = agendaView:render()
  if self.after_render then
    self.after_render()
    self.after_render = nil
  elseif was_line_in_view then
    self:_jump_to_date(jump_to_date)
  end
  return self.view
end

function OrgAgendaType:_diary_line(hit, agenda_day)
  local line = AgendaLine:new({
    metadata = { agenda_day_extra = agenda_day.day, diary = hit },
  })
  line:add_token(AgendaLineToken:new({
    content = '  ' .. utils.pad_right(hit.category .. ':', agenda_day.category_length),
  }))
  line:add_token(AgendaLineToken:new({
    content = hit.shown,
  }))
  return line
end

--- Lines that are not entries, shown after the day's entries: its holidays.
---@private
---@param agenda_day OrgAgendaDay
---@return OrgAgendaLine[]
function OrgAgendaType:_get_extra_day_lines(agenda_day)
  local lines = {}
  -- diary-style entries of the org files
  for _, hit in ipairs(agenda_day.diary or {}) do
    table.insert(lines, self:_diary_line(hit, agenda_day))
  end
  if not config.org_agenda_include_holidays then
    return lines
  end
  for _, extra in ipairs(require('orgmode.agenda.holidays').agenda_lines(agenda_day.day) or {}) do
    local line = AgendaLine:new({
      hl_group = extra.hl_group,
      metadata = { agenda_day_extra = agenda_day.day },
    })
    local category = extra.category and (extra.category .. ':') or ' '
    line:add_token(AgendaLineToken:new({
      content = '  ' .. utils.pad_right(category, agenda_day.category_length),
    }))
    line:add_token(AgendaLineToken:new({
      content = extra.text,
    }))
    table.insert(lines, line)
  end
  return lines
end

---@param grid_line { real_date: OrgDate, is_same_day: boolean, is_now: boolean, is_placeholder?: boolean, hl_group?: string }
---@param agenda_day OrgAgendaDay
---@return OrgAgendaLine
function OrgAgendaType:_build_time_grid_line(grid_line, agenda_day)
  local line = AgendaLine:new({
    hl_group = grid_line.hl_group or '@org.agenda.time_grid',
    metadata = {
      date = grid_line.real_date,
    },
  })

  line:add_token(AgendaLineToken:new({
    content = '  ' .. utils.pad_right(' ', agenda_day.category_length),
  }))
  if grid_line.is_placeholder then
    line:add_token(AgendaLineToken:new({
      -- Replace hh:mm ....... with spaces to keep alignment
      content = (' '):rep(5 + vim.api.nvim_strwidth(config.org_agenda_time_grid.time_separator) + 1),
    }))
  else
    line:add_token(AgendaLineToken:new({
      content = grid_line.real_date:format_time() .. ' ' .. config.org_agenda_time_grid.time_separator,
    }))
  end
  line:add_token(AgendaLineToken:new({
    content = grid_line.is_now and config.org_agenda_current_time_string or config.org_agenda_time_grid.time_label,
  }))

  return line
end

---@param date_range OrgDate[]
---@param agenda_day OrgAgendaDay
---@return { real_date: OrgDate, is_same_day: boolean, is_now: boolean }[]
function OrgAgendaType:_prepare_grid_lines(date_range, agenda_day)
  if not config.org_agenda_use_time_grid then
    return {}
  end

  local time_grid_opts = config.org_agenda_time_grid
  if not time_grid_opts or not time_grid_opts.type or #time_grid_opts.type == 0 then
    return {}
  end

  local today = false
  local weekly = false
  local daily = false
  local require_timed = false
  local remove_match = false
  local remove_range_match = false

  for _, t in ipairs(time_grid_opts.type) do
    if t == 'daily' then
      daily = true
    end
    if t == 'weekly' then
      weekly = true
    end
    if t == 'today' then
      today = true
    end
    if t == 'require-timed' then
      require_timed = true
    end
    if t == 'remove-match' then
      remove_match = true
    end
    if t == 'remove-range-match' then
      remove_range_match = true
    end
  end

  local show_grid = (daily and #date_range == 1) or weekly
  if not show_grid and today then
    show_grid = agenda_day.day:is_today()
  end

  local same_day_agenda_items_with_time = {}
  local agenda_items_with_range_time = {}

  if require_timed or remove_match or remove_range_match then
    for _, agenda_item in ipairs(agenda_day.agenda_items) do
      if agenda_item.is_same_day and agenda_item.real_date:has_time() then
        table.insert(same_day_agenda_items_with_time, agenda_item)
        if remove_range_match and agenda_item.real_date:has_time_range() then
          table.insert(agenda_items_with_range_time, {
            from = agenda_item.real_date,
            hl_group = agenda_item:get_hlgroup(),
            to = Date.from_timestamp(agenda_item.real_date.timestamp_end),
          })
        end
      end
    end
  end

  if show_grid and require_timed then
    show_grid = #same_day_agenda_items_with_time > 0
  end

  if not show_grid then
    return {}
  end

  local grid_lines = {}
  local now = Date.now()
  for _, time in ipairs(self:_parse_grid_times()) do
    local date = agenda_day.day:set({
      hour = time.hour,
      min = time.min,
      date_only = false,
    })
    if remove_match then
      for _, item in ipairs(same_day_agenda_items_with_time) do
        if item.real_date:is_same(date) then
          goto continue
        end
      end
    end
    if remove_range_match then
      for _, range in ipairs(agenda_items_with_range_time) do
        if date >= range.from and date < range.to then
          table.insert(grid_lines, {
            real_date = date,
            is_same_day = true,
            is_now = false,
            is_placeholder = true,
            hl_group = range.hl_group,
          })
          goto continue
        end
      end
    end
    if date:is_today() and date > now and (#grid_lines == 0 or grid_lines[#grid_lines].real_date < now) then
      local now_line = {
        real_date = now,
        is_same_day = true,
        is_now = true,
      }
      table.insert(grid_lines, now_line)
    end
    table.insert(grid_lines, {
      real_date = date,
      is_same_day = true,
      is_now = false,
    })

    ::continue::
  end
  return grid_lines
end

function OrgAgendaType:_parse_grid_times()
  if self._grid_times then
    return self._grid_times
  end
  local grid_times = {}
  for _, time in ipairs(config.org_agenda_time_grid.times) do
    local str = tostring(time)
    table.insert(grid_times, {
      min = tonumber(str:sub(#str - 1, #str)),
      hour = tonumber(str:sub(1, #str - 2)),
    })
  end
  self._grid_times = grid_times
  return grid_times
end

---@private
---@param agenda_item OrgAgendaItem
---@param metadata table<string, any>
---@return OrgAgendaLine
function OrgAgendaType:_build_line(agenda_item, metadata)
  local headline = agenda_item.headline
  local item_hl_group = agenda_item:get_hlgroup()
  local line = AgendaLine:new({
    hl_group = item_hl_group,
    line_hl_group = headline:is_clocked_in() and 'Visual' or nil,
    headline = headline,
    metadata = {
      agenda_item = agenda_item,
      category_length = metadata.category_length,
      label_length = metadata.label_length,
    },
  })
  local prefix = require('orgmode.agenda.prefix').of('agenda', headline, agenda_item)
  if prefix then
    line:add_prefix(prefix)
  else
    line:add_token(AgendaLineToken:new({
      content = '  ' .. utils.pad_right(('%s:'):format(headline:get_category()), metadata.category_length),
    }))
    if not (agenda_item.habit and agenda_item.label == '') then
      line:add_token(AgendaLineToken:new({
        content = utils.pad_right(agenda_item.label, metadata.label_length),
      }))
    end
  end
  if agenda_item.log == 'state' then
    -- The state it changed to, as Emacs shows it: `(DONE)`
    line:add_token(AgendaLineToken:new({
      content = ('(%s)'):format(agenda_item.state_change.state),
    }))
  end
  if agenda_item.log == 'clock' then
    -- Time spent, as Emacs shows it: `(1:15)`, or `(-)` while the clock runs
    if agenda_item.clock_issue then
      line:add_token(AgendaLineToken:new({ content = agenda_item.clock_issue, hl_group = 'DiagnosticWarn' }))
    end
    local duration = agenda_item.clock.duration
    line:add_token(AgendaLineToken:new({
      content = ('(%s)'):format(duration and duration:to_string('HH:MM') or '-'),
    }))
  end
  local todo = headline:get_todo()
  if todo then
    local todo_hl_group = agenda_item:get_todo_hlgroup()
    line:add_token(AgendaLineToken:new({
      content = todo,
      hl_group = todo_hl_group,
    }))
  end
  local priority = headline:get_priority()
  if priority ~= '' then
    local priority_hl_group = agenda_item:get_priority_hlgroup()
    line:add_token(AgendaLineToken:new({
      content = ('[#%s]'):format(tostring(priority)),
      hl_group = priority_hl_group,
    }))
  end
  local title = headline:get_title()
  local title_without_date = self:_remove_date_from_title(title, agenda_item)
  line:add_token(AgendaLineToken:new({
    content = title_without_date,
    -- Markup positions are relative to the original title
    add_markup_to_headline = title_without_date == title and headline or nil,
  }))
  if agenda_item.log == 'state' and agenda_item.state_change.note then
    line:add_token(AgendaLineToken:new({
      content = '- ' .. agenda_item.state_change.note,
    }))
  end
  if not self.remove_tags and #headline:get_tags() > 0 then
    local tags_string = headline:tags_to_string()
    line:add_token(AgendaLineToken:new({
      content = tags_string,
      virt_text_pos = 'right_align',
      hl_group = '@org.agenda.tag',
    }))
  end
  if agenda_item.habit then
    -- The graph covers the line from a fixed column on, as in Emacs
    local Habit = require('orgmode.agenda.habit')
    local cells = Habit.graph_for(agenda_item.habit, Habit.days_of(agenda_item.date))
    local text = {}
    for _, cell in ipairs(cells) do
      table.insert(text, cell.char)
    end
    line:add_token(AgendaLineToken:new({
      content = table.concat(text),
      virt_text_pos = 'overlay',
      virt_text_chunks = Habit.chunks(cells),
      virt_text_win_col = config.org_habit_graph_column,
    }))
  end

  if not agenda_item.log then
    require('orgmode.agenda.blocked').dim(line, headline)
  end
  return line
end

---When item is listed because of a plain timestamp in the headline title,
---that timestamp is not repeated in the agenda line. Date ranges are kept.
---@private
---@param title string
---@param agenda_item OrgAgendaItem
---@return string
function OrgAgendaType:_remove_date_from_title(title, agenda_item)
  local date = agenda_item.headline_date
  if not date or not date:is_none() or date.is_date_range_start or date.is_date_range_end then
    return title
  end
  local start_pos, end_pos = title:find(date:to_wrapped_string(), 1, true)
  if not start_pos then
    return title
  end
  local stripped = vim.trim(title:sub(1, start_pos - 1) .. title:sub(end_pos + 1))
  return stripped ~= '' and stripped or title
end

---@param agenda_line OrgAgendaLine
---@param headline OrgHeadline
function OrgAgendaType:rerender_agenda_line(agenda_line, headline)
  agenda_line.metadata.agenda_item:set_headline(headline)
  local line = self:_build_line(agenda_line.metadata.agenda_item, agenda_line.metadata)
  self.view:replace_line(agenda_line, line)
end

-- A single timestamp can only match its local calendar day, except for
-- today's warnings and overdue tasks. Ranges and repeats need the full
-- occurrence rules, as do the separate arrival lines of overnight flights.
local function single_day(date, zone)
  if date.is_date_range_start or date.is_date_range_end or date.agenda_part or date:get_repeater() then
    return nil
  end
  return date.zoned and date:in_zone(zone) or date
end

---@return OrgAgendaDay[]
function OrgAgendaType:_get_agenda_days()
  local dates = self.from:get_range_until(self.to)
  local agenda_days = {}

  local headline_dates = {}
  for _, orgfile in ipairs(self.files:all()) do
    for _, headline in ipairs(orgfile:get_opened_headlines()) do
      for _, headline_date in ipairs(Occurrences.for_agenda(headline, headline:get_valid_dates_for_agenda(), self.from, self.to)) do
        table.insert(headline_dates, {
          headline_date = headline_date,
          headline = headline,
          day = single_day(headline_date, self.from.zone),
        })
      end
    end
  end

  local log_entries = (self.show_log or self.check_clocks) and self:_get_log_entries() or {}

  -- diary-style entries and timestamps: `%%(...) text` and `<%%(...)>`
  local Diary = require('orgmode.agenda.diary')
  local diary = {}
  for _, orgfile in ipairs(self.files:all()) do
    vim.list_extend(diary, Diary.collect(orgfile))
  end

  if config.org_agenda_include_diary then
    local paths = config.org_diary_file or '~/diary'
    vim.list_extend(diary, require('orgmode.agenda.diary_file').collect(paths))
  end

  for _, day in ipairs(dates) do
    local today = day:is_today()
    local date = { day = day, agenda_items = {}, category_length = 0, label_length = 0 }

    for index, entry in ipairs(log_entries) do
      if entry.date:is_same(day, 'day') then
        local agenda_item = AgendaItem:new_log(
          entry.kind,
          entry.headline,
          entry.date,
          day,
          #headline_dates + index,
          entry.clock,
          entry.change
        )
        if not self:_should_skip(agenda_item) then
          table.insert(date.agenda_items, agenda_item)
          date.category_length = math.max(date.category_length, vim.api.nvim_strwidth(entry.headline:get_category()))
          date.label_length = math.max(date.label_length, vim.api.nvim_strwidth(agenda_item.label))
        end
      end
    end

    for index, item in ipairs(headline_dates) do
      if today or not item.day or item.day:is_same_day(day) then
        local headline = item.headline
        local agenda_item = AgendaItem:new(item.headline_date, headline, day, index)
        if agenda_item.is_valid and self:_matches_filters(headline) and not self:_should_skip(agenda_item) then
          table.insert(date.agenda_items, agenda_item)
          date.category_length = math.max(date.category_length, vim.api.nvim_strwidth(headline:get_category()))
          date.label_length = math.max(date.label_length, vim.api.nvim_strwidth(agenda_item.label))
        end
      end
    end

    date.diary = {}
    for index, hit in ipairs(#diary > 0 and Diary.on(diary, day) or {}) do
      if hit.kind == 'entry' then
        if not hit.headline or self:_matches_filters(hit.headline) then
          if hit.time then
            table.insert(date.agenda_items, { real_date = hit.time, is_same_day = true, diary = hit, date = day })
          else
            table.insert(date.diary, hit)
          end
          date.category_length = math.max(date.category_length, vim.api.nvim_strwidth(hit.category))
        end
      else
        local agenda_item = AgendaItem:new_diary(hit.kind, hit.headline, day, #headline_dates + #log_entries + index)
        if self:_matches_filters(hit.headline) and not self:_should_skip(agenda_item) then
          table.insert(date.agenda_items, agenda_item)
          date.category_length = math.max(date.category_length, vim.api.nvim_strwidth(hit.category))
          date.label_length = math.max(date.label_length, vim.api.nvim_strwidth(agenda_item.label))
        end
      end
    end

    if today and #diary > 0 and config.org_deadline_warning_days > 0 then
      local last = day:add({ day = config.org_deadline_warning_days })
      for index, entry in ipairs(diary) do
        if entry.kind == 'deadline' and not entry.headline:is_done() and self:_matches_filters(entry.headline) then
          local due = Diary.first_match(entry.list, day, last)
          if due and not due:is_same_day(day) then
            local stamp = due:clone({ active = true, type = 'DEADLINE' })
            local warning = AgendaItem:new(stamp, entry.headline, day, #headline_dates + #log_entries + index)
            if warning.is_valid and not self:_should_skip(warning) then
              table.insert(date.agenda_items, warning)
              date.category_length = math.max(date.category_length, vim.api.nvim_strwidth(entry.category))
              date.label_length = math.max(date.label_length, vim.api.nvim_strwidth(warning.label))
            end
          end
        end
      end
    end
    if self.max_entries and self.max_entries > 0 then
      date.agenda_items = vim.list_slice(self:_sort(date.agenda_items), 1, self.max_entries)
      date.diary = vim.list_slice(date.diary, 1, self.max_entries - #date.agenda_items)
    end
    vim.list_extend(date.agenda_items, self:_prepare_grid_lines(dates, date))
    date.agenda_items = self:_sort(date.agenda_items)
    date.category_length = math.max(11, date.category_length + 1)
    date.label_length = math.min(11, date.label_length)

    table.insert(agenda_days, date)
  end

  if self.check_clocks then
    require('orgmode.agenda.clock_check').annotate(agenda_days, config.org_agenda_clock_consistency_checks)
  end
  return agenda_days
end

---What log mode adds: when each entry was closed and when it was clocked.
---A clock is listed on the day it started, as in Emacs.
---@private
---@return { kind: 'closed' | 'clock', headline: OrgHeadline, date: OrgDate, clock?: table }[]
function OrgAgendaType:_get_log_entries()
  local wanted = { clock = self.check_clocks }
  for _, kind in ipairs(self.log_mode_items or {}) do
    wanted[kind] = true
  end
  local entries = {}
  for _, orgfile in ipairs(self.files:all()) do
    for _, headline in ipairs(orgfile:get_opened_headlines()) do
      local closed = wanted.closed and headline:get_closed_date()
      local logbook = wanted.clock and headline:get_section_logbook()
      local changes = wanted.state and headline:get_state_changes() or {}
      if (closed or logbook or #changes > 0) and self:_matches_filters(headline) then
        if closed then
          table.insert(entries, { kind = 'closed', headline = headline, date = closed })
        end
        for _, clock in ipairs(logbook and logbook.items or {}) do
          if clock.start_time then
            table.insert(entries, { kind = 'clock', headline = headline, date = clock.start_time, clock = clock })
          end
        end
        -- after the closing of the same minute, as Emacs lists them
        for _, change in ipairs(changes) do
          table.insert(entries, { kind = 'state', headline = headline, date = change.date, change = change })
        end
      end
    end
  end
  return entries
end

function OrgAgendaType:toggle_entry_text()
  self.show_entry_text = not self.show_entry_text
  return self
end

function OrgAgendaType:toggle_clock_check()
  self.check_clocks = not self.check_clocks
  return self
end

function OrgAgendaType:toggle_log_mode()
  self.check_clocks = false
  self.show_log = not self.show_log
  return self
end

function OrgAgendaType:toggle_clock_report()
  self.show_clock_report = not self.show_clock_report
  return self
end

---Check the item against `org_agenda_skip_function`
---@private
---@param agenda_item OrgAgendaItem
---@return boolean
function OrgAgendaType:_should_skip(agenda_item)
  local skip_function = self.skip_function
  if not skip_function then
    return false
  end
  return skip_function({
    headline = agenda_item.headline,
    date = agenda_item.date,
    agenda_item = agenda_item,
  }) and true or false
end

function OrgAgendaType:_matches_filters(headline)
  if require('orgmode.agenda.blocked').hidden(headline) then
    return false
  end
  for _, filter in ipairs(self.valid_filters) do
    if filter and not filter:matches(headline) then
      return false
    end
  end
  return true
end

function OrgAgendaType:_set_date_range(from)
  local span = self.span
  from = (from or self.from):set({ hour = 0, min = 0, date_only = true })

  if self.start_on_weekday then
    local days = span == 'week' and 7 or tonumber(span)
    if days == 7 or days == 14 then
      from = from:set_isoweekday(self.start_on_weekday)
    end
  end
  local to = nil
  local modifier = { [span] = 1 }
  if type(span) == 'number' then
    modifier = { day = span }
  end

  to = from:add(modifier)

  if self.start_day and type(self.start_day) == 'string' then
    from = from:adjust(self.start_day)
    to = to:adjust(self.start_day)
  end

  self.span = span
  self.from = from
  self.to = to
end

---@return string
function OrgAgendaType:_get_title()
  if self.header ~= nil then
    return self.header
  end
  local span = self.span
  if type(span) == 'number' then
    span = string.format('%d days', span)
  end
  local span_number = ''
  span_number = string.format(' (W%s)', self.from:format('%V'))
  return utils.capitalize(span) .. '-agenda' .. span_number .. ':'
end

function OrgAgendaType:_format_day(day)
  return string.format('%-10s %s', day:format('%A'), day:format('%d %B %Y'))
end

---@private
---@param agenda_items OrgAgendaItem[]
---@return OrgAgendaItem[]
function OrgAgendaType:_sort(agenda_items)
  ---@param agenda_item OrgAgendaItem
  local make_entry = function(agenda_item)
    return {
      date = agenda_item.real_date,
      headline = agenda_item.headline,
      index = agenda_item.index,
      is_day_match = agenda_item.is_same_day,
      day = agenda_item.date,
      habit = agenda_item.habit,
    }
  end

  return SortingStrategy.sort(agenda_items, self.sorting_strategy, make_entry)
end

return OrgAgendaType
