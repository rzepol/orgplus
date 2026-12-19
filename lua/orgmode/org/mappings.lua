local Calendar = require('orgmode.objects.calendar')
local Date = require('orgmode.objects.date')
local EditSpecial = require('orgmode.objects.edit_special')
local Help = require('orgmode.objects.help')
local OrgHyperlink = require('orgmode.org.links.hyperlink')
local PriorityState = require('orgmode.objects.priority_state')
local TodoState = require('orgmode.objects.todo_state')
local config = require('orgmode.config')
local constants = require('orgmode.utils.constants')
local ts_utils = require('orgmode.utils.treesitter')
local utils = require('orgmode.utils')
local Table = require('orgmode.files.elements.table')
local EventManager = require('orgmode.events')
local events = EventManager.event
local Babel = require('orgmode.babel')
local Promise = require('orgmode.utils.promise')
local Input = require('orgmode.ui.input')
local Footnote = require('orgmode.objects.footnote')

---Schedule a fold update for the given range. Call after buffer edits.
---OrgRange is 1-indexed; vim._foldupdate expects 0-indexed lines.
---@param range OrgRange
local function schedule_fold_update(range)
  local bufnr = vim.api.nvim_get_current_buf()
  vim.schedule(function()
    if not vim.api.nvim_buf_is_valid(bufnr) then
      return
    end
    local start_line = range.start_line - 1
    local end_line = math.min(range.end_line, vim.api.nvim_buf_line_count(bufnr))
    for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
      if vim.wo[win].foldmethod == 'expr' then
        vim._foldupdate(win, start_line, end_line)
      end
    end
  end)
end

---@class OrgMappings
---@field capture OrgCapture
---@field agenda OrgAgenda
---@field files OrgFiles
---@field links OrgLinks
---@field completion OrgCompletion
local OrgMappings = {}

---@param data table
function OrgMappings:new(data)
  local opts = {}
  opts.global_cycle_mode = 'all'
  opts.capture = data.capture
  opts.agenda = data.agenda
  opts.files = data.files
  opts.links = data.links
  opts.completion = data.completion
  setmetatable(opts, self)
  self.__index = self
  return opts
end

-- TODO:
-- Support archiving to headline
--- Cut the entry at the cursor with all below it (for the agenda's kill).
function OrgMappings:kill_subtree()
  return require('orgmode.org.structure').cut_subtree()
end

function OrgMappings:archive()
  return self.capture:refile_file_headline_to_archive(self.files:get_closest_headline())
end

---Set a property of the entry at the cursor.
---@param name? string
---@param value? string
function OrgMappings:set_property(name, value)
  return require('orgmode.org.properties').set(self.files:get_closest_headline(), name, value)
end

---Delete a property of the entry at the cursor.
---@param name? string
function OrgMappings:delete_property(name)
  return require('orgmode.org.properties').delete(self.files:get_closest_headline(), name)
end

---@param tags? string|string[]
function OrgMappings:set_tags(tags)
  local headline = self.files:get_closest_headline()
  local headline_tags = headline:get_own_tags()
  local current_tags = utils.tags_to_string(headline_tags)
  -- Capture range before promise chain — TS nodes become stale after edits
  local range = headline:get_range()

  return Promise.resolve()
    :next(function()
      if not tags then
        -- The tag menu, when tags are declared with keys (`#+TAGS: work(w)`)
        local TagMenu = require('orgmode.org.tag_menu')
        local declared = headline.file:get_tag_alist()
        local use_menu = config.org_use_fast_tag_selection
        if use_menu == true or (use_menu == 'auto' and TagMenu.has_keys(declared)) then
          if #declared == 0 then
            declared = TagMenu.parse({ table.concat(headline.file:get_tags(), ' ') })
          end
          local chosen = TagMenu.open(TagMenu.items(declared, headline_tags), headline_tags)
          return chosen and utils.tags_to_string(chosen) or nil
        end
        return Input.open('Tags: ', current_tags, function(arg_lead)
          return utils.prompt_autocomplete(arg_lead, self.files:get_tags())
        end)
      end
      if type(tags) == 'table' then
        tags = utils.tags_to_string(tags)
      end

      return tags
    end)
    :next(function(new_tags)
      if not new_tags then
        return
      end

      headline:set_tags(new_tags)
      schedule_fold_update(range)
    end)
end

---@return nil
function OrgMappings:toggle_archive_tag()
  local headline = self.files:get_closest_headline()
  local range = headline:get_range()
  headline:toggle_tag('ARCHIVE')
  schedule_fold_update(range)
end

---Emacs: org-toggle-ordered-property (C-c C-x o)
function OrgMappings:toggle_ordered_property()
  local headline = self.files:get_closest_headline()
  local ordered = headline:get_property('ORDERED', false)
  if ordered and ordered ~= '' and ordered:lower() ~= 'nil' then
    headline:set_property('ORDERED', nil)
    utils.echo_info('Subtasks can be completed in arbitrary order')
  else
    headline:set_property('ORDERED', 't')
    utils.echo_info('Subtasks must be completed in sequence')
  end
end

function OrgMappings:cycle()
  require('orgmode.org.structure.visibility').clear()
  if require('orgmode.org.structure.table').navigate(1) then
    return
  end
  local file = self.files:get_current_file()
  if not file then
    return
  end
  local line = vim.fn.line('.') or 0
  if not vim.wo.foldenable then
    vim.wo.foldenable = true
    vim.cmd([[silent! norm!zx]])
  end
  local level = vim.fn.foldlevel(line)
  if level == 0 then
    return utils.echo_info('No fold')
  end
  local is_fold_closed = vim.fn.foldclosed(line) ~= -1
  if is_fold_closed then
    return vim.cmd([[silent! norm!zo]])
  end
  local section = file:get_closest_headline_or_nil({ line, 0 })

  if not section then
    -- Toggle drawers
    if vim.fn.getline(line):match('^%s*:[^:]*:%s*$') then
      vim.cmd([[silent! norm!za]])
    end
    return
  end

  local is_expandable = function(headline)
    return headline:has_child_headlines() or not headline:is_one_line()
  end

  -- Skip one liner
  if not is_expandable(section) then
    return
  end

  local children = section:get_child_headlines()
  local close = #children == 0

  if not close then
    local has_nested_children = false
    for _, child in ipairs(children) do
      local is_child_expandable = is_expandable(child)
      if not has_nested_children and is_child_expandable then
        has_nested_children = true
      end
      local child_range = child:get_range()
      if is_child_expandable and vim.fn.foldclosed(child_range.start_line) == -1 then
        vim.cmd(string.format('silent! keepjumps norm!%dggzc', child_range.start_line))
        close = true
      end
    end
    vim.cmd(string.format('silent! keepjumps norm!%dgg', line))
    if not close and not has_nested_children then
      close = true
    end
  end

  if close then
    return vim.cmd([[silent! norm!zc]])
  end
  return vim.cmd([[silent! norm!zczO]])
end

function OrgMappings:global_cycle()
  require('orgmode.org.structure.visibility').clear()
  if require('orgmode.org.structure.table').navigate(-1) then
    return
  end
  if not vim.wo.foldenable or self.global_cycle_mode == 'Show All' then
    self.global_cycle_mode = 'Overview'
    utils.echo_info(self.global_cycle_mode)
    return vim.cmd([[silent! norm!zMzX]])
  end
  if self.global_cycle_mode == 'Contents' then
    self.global_cycle_mode = 'Show All'
    utils.echo_info(self.global_cycle_mode)
    return vim.cmd([[silent! norm!zR]])
  end
  self.global_cycle_mode = 'Contents'
  utils.echo_info(self.global_cycle_mode)
  require('orgmode.org.structure.visibility').contents(require('orgmode.files.outline').buf_lines())
end

function OrgMappings:org_babel_tangle()
  return Babel.tangle(self.files:get_current_file())
end

function OrgMappings:toggle_checkbox()
  -- On a `#+TBLFM:` line the key works the table out, as C-c C-c does in Emacs
  if require('orgmode.org.structure.formula').is_tblfm_line(vim.api.nvim_get_current_line()) then
    return require('orgmode.org.structure.formula').recalculate()
  end
  -- ... and on the first line of a dynamic block it writes the block again
  if require('orgmode.org.dblock').begin_of(vim.api.nvim_get_current_line()) then
    return require('orgmode.org.dblock').update_at_cursor()
  end
  -- ... and on a source block, a call or its result it evaluates the code
  local babel_line = vim.api.nvim_get_current_line():lower()
  if
    babel_line:match('^%s*#%+begin_src')
    or babel_line:match('^%s*#%+end_src')
    or babel_line:match('^%s*#%+call:')
    or babel_line:match('^%s*#%+results')
  then
    if Babel.execute() then
      return
    end
  end
  local win_view = vim.fn.winsaveview() or {}
  -- move to the first non-blank character so the current treesitter node is the listitem
  vim.cmd([[normal! _]])

  local listitem = self.files:get_closest_listitem()
  if listitem then
    listitem:update_checkbox('toggle')
  end

  vim.fn.winrestview(win_view)
end

function OrgMappings:timestamp_up_day()
  return self:_adjust_date(vim.v.count1, 'd', vim.v.count1 .. config.mappings.org.org_timestamp_up_day)
end

function OrgMappings:timestamp_down_day()
  return self:_adjust_date(-vim.v.count1, 'd', vim.v.count1 .. config.mappings.org.org_timestamp_down_day)
end

function OrgMappings:timestamp_up()
  return self:_adjust_date_part('+', vim.v.count1, vim.v.count1 .. config.mappings.org.org_timestamp_up)
end

function OrgMappings:timestamp_down()
  return self:_adjust_date_part('-', vim.v.count1, vim.v.count1 .. config.mappings.org.org_timestamp_down)
end

function OrgMappings:_adjust_date_part(direction, amount, fallback)
  local date_on_cursor = self:_get_date_under_cursor()
  local get_adj = function(span, count)
    return string.format('%d%s', count or amount, span)
  end
  local minute_adj = get_adj('M', tonumber(config.org_time_stamp_rounding_minutes) * amount)
  ---@param date OrgDate
  local do_replacement = function(date)
    local col = vim.fn.col('.') or 0
    local char = vim.fn.getline('.'):sub(col, col)
    local raw_date_value = vim.fn.getline('.'):sub(date.range.start_col + 1, date.range.end_col - 1)
    if col == date.range.start_col or col == date.range.end_col then
      date.active = not date.active
      return self:_replace_date(date)
    end
    local col_from_start = col - date.range.start_col
    local parts = Date.from_string(raw_date_value):parse_parts()
    local adj = nil
    local modify_end_time = false
    local part = nil
    for _, p in ipairs(parts) do
      if col_from_start >= p.from and col_from_start <= p.to then
        part = p
        break
      end
    end

    if not part then
      return
    end

    local offset = col_from_start - part.from

    if part.type == 'date' then
      if offset <= 4 then
        adj = get_adj('y')
      elseif offset <= 7 then
        adj = get_adj('m')
      else
        adj = get_adj('d')
      end
    end

    if part.type == 'dayname' then
      adj = get_adj('d')
    end

    if part.type == 'time' then
      if offset <= 2 then
        adj = get_adj('h')
      else
        adj = minute_adj
      end
    end

    if part.type == 'time_range' then
      if offset <= 2 then
        adj = get_adj('h')
      elseif offset <= 5 then
        adj = minute_adj
      elseif offset <= 8 then
        adj = get_adj('h')
        modify_end_time = true
      else
        adj = minute_adj
        modify_end_time = true
      end
    end

    if part.type == 'adjustment' then
      local map = { h = 'd', d = 'w', w = 'm', m = 'y', y = 'h' }
      if map[char] then
        vim.cmd(string.format('norm!r%s', map[char]))
      end
      return true
    end

    if not adj then
      return false
    end

    local new_date = nil
    if modify_end_time then
      new_date = date:adjust_end_time(direction .. adj)
    else
      new_date = date:adjust(direction .. adj)
    end

    self:_replace_date(new_date)

    if date:is_logbook() and date.related_date then
      local item = self.files:get_closest_headline_or_nil()
      if item then
        local logbook = item:get_logbook()
        if logbook then
          logbook:recalculate_estimate(new_date.range.start_line)
        end
      end
    end
    return true
  end

  if date_on_cursor then
    local replaced = do_replacement(date_on_cursor)
    if replaced then
      return true
    end
  end

  return vim.api.nvim_feedkeys(utils.esc(fallback), 'n', true)
end

function OrgMappings:change_date()
  local date = self:_get_date_under_cursor()
  if not date then
    return
  end
  return Calendar.new({ date = date, title = 'Change date' }):open():next(function(new_date)
    if new_date then
      self:_replace_date(new_date)
    end
  end)
end

function OrgMappings:priority_up()
  self:set_priority('up')
end

function OrgMappings:priority_down()
  self:set_priority('down')
end

function OrgMappings:set_priority(direction)
  local headline = self.files:get_closest_headline()
  local current_priority = headline:get_priority()
  local prio_range = headline.file:get_priority_range()
  local priority_state = PriorityState:new(current_priority, prio_range, config.org_priority_start_cycle_with_default)

  local new_priority = direction
  if direction == 'up' then
    new_priority = priority_state:increase()
  elseif direction == 'down' then
    new_priority = priority_state:decrease()
  elseif direction == nil then
    new_priority = priority_state:prompt_user()
    if new_priority == nil then
      return
    end
  end

  local range = headline:get_range()
  headline:set_priority(new_priority)
  schedule_fold_update(range)
end

function OrgMappings:todo_next_state()
  return self:_todo_change_state('next')
end

function OrgMappings:todo_prev_state()
  return self:_todo_change_state('prev')
end

function OrgMappings:toggle_heading()
  local line_number = vim.fn.line('.')
  local line = vim.fn.getline(line_number)
  local parent = self.files:get_closest_headline_or_nil()

  local set_line_and_dispatch_event = function(line_content, action)
    vim.fn.setline(line_number, line_content)
    EventManager.dispatch(
      events.HeadingToggled:new(line_number, action, self.files:get_closest_headline_or_nil({ line_number, 0 }))
    )
  end
  -- Convert to headline
  if not parent then
    return set_line_and_dispatch_event('* ' .. line, 'line_to_headline')
  end

  -- Convert headline to plain text
  if parent:get_range().start_line == vim.api.nvim_win_get_cursor(0)[1] then
    line = line:gsub('^%*+%s', '')
    return set_line_and_dispatch_event(line, 'headline_to_line')
  end

  line = line:gsub('^(%s*)', '')
  if line:match('^[%*-]%s') then -- handle lists
    line = line:gsub('^[%*-]%s', '') -- strip bullet
    local todo_keywords = self.files:get_current_file():get_todo_keywords()
    line = line:gsub('^%[([X%s])%]%s', function(checkbox_state)
      if checkbox_state == 'X' then
        return todo_keywords:first_by_type('DONE').value .. ' '
      else
        return todo_keywords:first_by_type('TODO').value .. ' '
      end
    end)
  end

  line = string.rep('*', parent:get_level() + 1) .. ' ' .. line

  return set_line_and_dispatch_event(line, 'line_to_child_headline')
end

---Prompt for a note
---@private
---@param template string
---@param indent string
---@param title string
---@return OrgPromise<string[]>
function OrgMappings:_get_note(template, indent, title)
  return self.capture:build_note_capture(title):open():next(function(closing_note)
    if closing_note == nil then
      return
    end

    for i, line in ipairs(closing_note) do
      closing_note[i] = indent .. '  ' .. line
    end

    return vim.list_extend({ template }, closing_note)
  end)
end

-- Changing the TODO state of an entry, in three steps:
--   1. the keyword itself changes (_change_todo_state)
--   2. an entry that became done or was reopened is closed or reopened
--      (_close_entry), or, if it has a repeating date, moved to its next
--      occurrence and reset (_repeat_entry)
--   3. the change is logged as its keywords ask (_log_state_change)
-- Each step returns nil or a promise of the note the user is asked for.

---@class OrgTodoChange
---@field item OrgHeadline the entry, read after its keyword changed
---@field headline OrgHeadline the entry as it was before
---@field old_state? string
---@field is_done boolean it became done
---@field is_undone boolean it was done and is not any more
---@field state_log 'time' | 'note' | nil what the keywords ask to be logged
---@field indent string

---@param direction? string 'next' or 'prev'
---@param target? string keyword to set instead (`''` removes the keyword), without asking
function OrgMappings:_todo_change_state(direction, target)
  local headline = self.files:get_closest_headline()
  local old_state = headline:get_todo()
  local was_done = headline:is_done()

  local range = headline:get_range()

  local changed = self:_change_todo_state(direction, true, target)

  if not changed then
    return
  end

  local item = self.files:get_closest_headline()
  EventManager.dispatch(events.TodoChanged:new(item, old_state, was_done))

  schedule_fold_update(range)

  ---@type OrgTodoChange
  local change = {
    item = item,
    headline = headline,
    old_state = old_state,
    is_done = item:is_done() and not was_done,
    is_undone = not item:is_done() and was_done,
    -- Per-keyword logging, configured as KEYWORD(k@/!)
    state_log = self:_get_state_change_log(item, old_state),
    indent = headline:get_indent(),
  }

  -- State was changed in the same group (TODO NEXT | DONE)
  -- For example: Changed from TODO to NEXT
  if not change.is_done and not change.is_undone then
    return self:_log_state_change(item, old_state, change.state_log)
  end

  local repeater_dates = item:get_repeater_dates()
  if #repeater_dates == 0 then
    return self:_close_entry(change)
  end
  return self:_repeat_entry(change, repeater_dates)
end

---The note asked for when an entry is closed with `org_log_done = 'note'`.
---@private
---@param change OrgTodoChange
function OrgMappings:_get_closing_note(change)
  local text = ('%s- CLOSING NOTE %s \\\\'):format(change.indent, Date.now():to_wrapped_string(false))
  return self:_get_note(text, change.indent, 'Insert note for closed todo item'):next(function(closing_note)
    return change.item:add_note(closing_note)
  end)
end

---An entry without a repeating date became done or was reopened: set or
---remove its CLOSED date and log the change.
---@private
---@param change OrgTodoChange
function OrgMappings:_close_entry(change)
  local prompt_done_note = config.org_log_done == 'note'
  local log_closed_time = config.org_log_done == 'time'

  if prompt_done_note or log_closed_time then
    if change.is_done then
      change.headline:set_closed_date()
    elseif change.is_undone then
      change.headline:remove_closed_date()
    end
    change.item = self.files:get_closest_headline()
  end

  -- A note is asked for on closing only, and a state change note has
  -- precedence over the closing note
  if change.is_undone or not prompt_done_note or change.state_log then
    return self:_log_state_change(change.item, change.old_state, change.state_log)
  end

  return self:_get_closing_note(change)
end

---An entry with a repeating date became done: move its dates to the next
---occurrence, put it back to its first state and log the repeat.
---@private
---@param change OrgTodoChange
---@param repeater_dates OrgDate[]
function OrgMappings:_repeat_entry(change, repeater_dates)
  local item = change.item
  local old_state = change.old_state

  for _, date in ipairs(repeater_dates) do
    self:_replace_date(date:apply_repeater())
  end

  local new_todo = item:get_todo()

  -- Reset to first TODO of the same sequence for repeating tasks
  local todos = item.file:get_todo_keywords()
  local todo_state = TodoState:new({ current_state = new_todo, todos = todos })
  local reset_keyword = todo_state:get_reset_todo(item, old_state)

  item:set_todo(reset_keyword.value)

  local prompt_done_note = config.org_log_done == 'note'
  local prompt_repeat_note = config.org_log_repeat == 'note'
  local log_repeat_enabled = config.org_log_repeat ~= false
  local repeat_note_template = ('%s- State %-12s from %-12s [%s]'):format(
    change.indent,
    [["]] .. new_todo .. [["]],
    [["]] .. (old_state or '') .. [["]],
    Date.now():to_string()
  )

  if log_repeat_enabled then
    item:set_property('LAST_REPEAT', Date.now():to_wrapped_string(false))
  end

  if not prompt_repeat_note and not prompt_done_note then
    -- If user is not prompted for a note, use a default repeat note
    if log_repeat_enabled then
      return item:add_note({ repeat_note_template })
    end
    return item
  end

  -- Done note has precedence over repeat note
  if prompt_done_note then
    return self:_get_closing_note(change)
  end

  local repeat_note_title = ('Insert note for state change from "%s" to "%s"'):format(old_state or '', new_todo)
  return self:_get_note(repeat_note_template .. ' \\\\', change.indent, repeat_note_title):next(function(closing_note)
    return item:add_note(closing_note)
  end)
end

---What to log for the todo state change that just happened on the headline.
---Entering the new state has precedence over leaving the old one.
---@private
---@param headline OrgHeadline headline with the new state already set
---@param old_state? string
---@return 'time' | 'note' | nil
function OrgMappings:_get_state_change_log(headline, old_state)
  local new_state = headline:get_todo()
  -- Removing the keyword is never logged
  if not new_state or new_state == '' then
    return nil
  end
  local todos = headline.file:get_todo_keywords()
  local new_keyword = todos:find(new_state)
  local old_keyword = old_state and old_state ~= '' and todos:find(old_state) or nil
  return (new_keyword and new_keyword.log_enter) or (old_keyword and old_keyword.log_leave) or nil
end

---@private
---@param headline OrgHeadline
---@param old_state? string
---@param log_type 'time' | 'note' | nil
---@return OrgHeadline | OrgPromise<OrgHeadline>
function OrgMappings:_log_state_change(headline, old_state, log_type)
  if not log_type then
    return headline
  end
  local new_state = headline:get_todo() or ''
  local indent = headline:get_indent()
  local note = ('%s- State %-12s from %-12s [%s]'):format(
    indent,
    '"' .. new_state .. '"',
    old_state and old_state ~= '' and ('"' .. old_state .. '"') or '',
    Date.now():to_string()
  )

  if log_type == 'time' then
    return headline:add_note({ note })
  end

  local title = ('Insert note for state change from "%s" to "%s"'):format(old_state or '', new_state)
  return self:_get_note(note .. ' \\\\', indent, title):next(function(lines)
    return headline:add_note(lines or { note })
  end)
end

function OrgMappings:do_promote(whole_subtree)
  local count = vim.v.count1
  if require('orgmode.org.structure.inlinetask').shift(-count) then return end
  local win_view = vim.fn.winsaveview() or {}
  -- move to the first non-blank character so the current treesitter node is the listitem
  vim.cmd([[normal! _]])

  local node = ts_utils.get_node_at_cursor()
  if node and node:type() == 'bullet' then
    local listitem = self.files:get_closest_listitem()
    if listitem then
      listitem:promote(whole_subtree)
      vim.fn.winrestview(win_view)
      return
    end
  end

  local headline = self.files:get_closest_headline()
  local old_level = headline:get_level()
  local foldclosed = vim.fn.foldclosed('.')
  headline:promote(count, whole_subtree)
  if foldclosed > -1 and vim.fn.foldclosed('.') == -1 then
    vim.cmd([[norm!zc]])
  end
  EventManager.dispatch(events.HeadlinePromoted:new(self.files:get_closest_headline(), old_level))
  vim.fn.winrestview(win_view)
end

function OrgMappings:do_demote(whole_subtree)
  local count = vim.v.count1
  if require('orgmode.org.structure.inlinetask').shift(count) then return end
  local win_view = vim.fn.winsaveview() or {}
  -- move to the first non-blank character so the current treesitter node is the listitem
  vim.cmd([[normal! _]])

  local node = ts_utils.get_node_at_cursor()
  if node and node:type() == 'bullet' then
    local listitem = self.files:get_closest_listitem()
    if listitem then
      listitem:demote(whole_subtree)
      vim.fn.winrestview(win_view)

      return
    end
  end

  local headline = self.files:get_closest_headline()
  local old_level = headline:get_level()
  local foldclosed = vim.fn.foldclosed('.')
  headline:demote(count, whole_subtree)
  if foldclosed > -1 and vim.fn.foldclosed('.') == -1 then
    vim.cmd([[norm!zc]])
  end
  EventManager.dispatch(events.HeadlineDemoted:new(self.files:get_closest_headline(), old_level))
  vim.fn.winrestview(win_view)
end

function OrgMappings:org_return()
  local actions = {
    function()
      local tbl = Table.from_current_node()
      if tbl then
        require('orgmode.org.structure.formula').recalculate(true)
        return tbl:handle_cr()
      end
      return false
    end,
    function()
      if not config.mappings.org_return_uses_meta_return then
        return false
      end

      if vim.trim(vim.fn.getline('.'):sub(vim.fn.col('.'), vim.fn.col('$'))) ~= '' then
        return false
      end

      return self:meta_return()
    end,
  }

  for _, action in ipairs(actions) do
    local handled = action()
    if handled then
      return
    end
  end

  local global_cr_keymap = utils.get_keymap({
    mode = 'i',
    lhs = '<CR>',
  })

  if not global_cr_keymap or vim.tbl_isempty(global_cr_keymap) then
    return vim.api.nvim_feedkeys(utils.esc('<CR>'), 'n', true)
  end

  local function get_rhs()
    if global_cr_keymap.callback then
      local result = global_cr_keymap.callback()
      if global_cr_keymap.expr == 0 or not result then
        return
      end
      return vim.api.nvim_replace_termcodes(result, true, true, true)
    end

    if global_cr_keymap.expr > 0 then
      -- expr rhs: the string is a Vimscript expression, eval it first
      local ok, result = pcall(vim.api.nvim_eval, global_cr_keymap.rhs)
      if ok then
        return vim.api.nvim_replace_termcodes(result, true, true, true)
      end
    end

    return vim.api.nvim_replace_termcodes(global_cr_keymap.rhs, true, true, true)
  end

  local rhs = get_rhs()
  if rhs then
    return vim.api.nvim_feedkeys(rhs, 'n', true)
  end
end

function OrgMappings:handle_return(suffix)
  vim.deprecate('org_mappings.handle_return', 'org_mappings.meta_return', '0.4', 'orgmode', false)
  return self:meta_return(suffix)
end

function OrgMappings:meta_return(suffix)
  suffix = suffix or ''
  local item = ts_utils.closest_item_or_headline_node()

  if not item then
    return
  end

  if item:type() == 'headline' then
    local linenr = vim.fn.line('.') or 0
    local _, level = item:field('stars')[1]:end_()
    local content = config:respect_blank_before_new_entry({ ('*'):rep(level) .. ' ' .. suffix })
    vim.fn.append(linenr, content)
    vim.fn.cursor(linenr + #content, 1)
    vim.cmd([[startinsert!]])
    return true
  end

  -- item is a listitem here
  return self:_insert_item_below(item)
end

---@private
---@param listitem OrgListitem
function OrgMappings:_insert_item_below(listitem)
  local line = vim.fn.getline(listitem:start() + 1)
  local srow, _, end_row, end_col = listitem:range()
  local is_multiline = (end_row - srow) > 1 or end_col == 0
  -- For last item in file, ts grammar is not parsing the end column as 0
  -- while in other cases end column is always 0
  local is_last_item_in_file = end_col ~= 0
  if not is_multiline or is_last_item_in_file then
    end_row = end_row + 1
  end
  local range = {
    start = { line = end_row, character = 0 },
    ['end'] = { line = end_row, character = 0 },
  }

  local checkbox = line:match('^(%s*[%+%-%*])%s*%[[%sXx%-]?%]')
  local plain_list = line:match('^%s*[%+%-%*]')
  local indent, number_in_list, closer = line:match('^(%s*)(%d+)([%)%.])%s?')
  local text_edits = config:respect_blank_before_new_entry({}, 'plain_list_item', {
    range = range,
    newText = '\n',
  })
  local add_empty_line = #text_edits > 0
  if checkbox then
    table.insert(text_edits, {
      range = range,
      newText = checkbox .. ' [ ] \n',
    })
  elseif plain_list then
    table.insert(text_edits, {
      range = range,
      newText = plain_list .. ' \n',
    })
  elseif number_in_list then
    local next_sibling = listitem
    local counter = 1
    while next_sibling do
      local bullet = next_sibling:child(0)
      local text = bullet and vim.treesitter.get_node_text(bullet, 0) or ''
      local new_text = tostring(tonumber(text:match('%d+')) + 1) .. closer

      if counter == 1 then
        table.insert(text_edits, {
          range = range,
          newText = indent .. new_text .. ' ' .. '\n',
        })
      else
        table.insert(text_edits, {
          range = ts_utils.node_to_lsp_range(bullet),
          newText = new_text,
        })
      end

      counter = counter + 1
      next_sibling = next_sibling:next_sibling()
    end
  end

  if #text_edits > 0 then
    vim.lsp.util.apply_text_edits(text_edits, vim.api.nvim_get_current_buf(), constants.default_offset_encoding)

    vim.fn.cursor(end_row + 1 + (add_empty_line and 1 or 0), 99999) -- +1 for next line, go to end of line with arbitrary big column number

    -- update all parents when we insert a new checkbox
    if checkbox then
      local new_listitem = self.files:get_closest_listitem()
      if new_listitem then
        new_listitem:update_checkbox('off')
      end
    end

    vim.cmd([[startinsert!]])
    return true
  end
end

function OrgMappings:insert_heading_respect_content(suffix)
  suffix = suffix or ''
  local item = self.files:get_closest_headline_or_nil()
  if not item then
    self:_insert_heading_from_plain_line(suffix)
  else
    local line = config:respect_blank_before_new_entry({ string.rep('*', item:get_level()) .. ' ' .. suffix })
    local end_line = item:get_range().end_line
    vim.fn.append(end_line, line)
    vim.fn.cursor(end_line + #line, 1)
  end
  return vim.cmd([[startinsert!]])
end

function OrgMappings:insert_todo_heading_respect_content()
  local todo_keywords = self.files:get_current_file():get_todo_keywords()
  return self:insert_heading_respect_content(todo_keywords:first_by_type('TODO').value .. ' ')
end

function OrgMappings:insert_todo_heading()
  local item = self.files:get_closest_headline_or_nil()
  local todo_keywords = self.files:get_current_file():get_todo_keywords()
  local first_todo_keyword = todo_keywords:first_by_type('TODO')
  if not item then
    self:_insert_heading_from_plain_line(first_todo_keyword.value .. ' ')
    return vim.cmd([[startinsert!]])
  else
    -- After the entry's own lines (planning, drawers, text) and before its
    -- first child. Emacs puts the new heading directly below the heading
    -- line, which hands the entry's SCHEDULED line, property drawer and text
    -- to the new heading.
    local start_line = item:get_range().start_line
    local last = vim.api.nvim_buf_line_count(0)
    local target = start_line
    for linenr = start_line + 1, last do
      local line = vim.fn.getline(linenr)
      if line:match('^%*+%s') then
        break
      end
      if line:match('%S') then
        target = linenr
      end
    end
    local content = config:respect_blank_before_new_entry({
      ('*'):rep(item:get_level()) .. ' ' .. first_todo_keyword.value .. ' ',
    })
    vim.fn.append(target, content)
    vim.fn.cursor(target + #content, 1)
    return vim.cmd([[startinsert!]])
  end
end

function OrgMappings:_insert_heading_from_plain_line(suffix)
  suffix = suffix or ''
  local linenr = vim.fn.line('.') or 0
  local line = vim.fn.getline(linenr)
  local heading_prefix = '* ' .. suffix

  if #line == 0 then
    line = heading_prefix
    vim.fn.setline(linenr, line)
    vim.fn.cursor(linenr, 0 + #line)
  else
    if vim.fn.col('.') == 1 then
      -- promote whole line to heading
      line = heading_prefix .. line
      vim.fn.setline(linenr, line)
      vim.fn.cursor(linenr, 0 + #line)
    else
      -- split at cursor
      local left = string.sub(line, 0, vim.fn.col('.') - 1)
      local right = string.sub(line, vim.fn.col('.') or 0, #line)
      line = heading_prefix .. right
      vim.fn.setline(linenr, left)
      vim.fn.append(linenr, line)
      vim.fn.cursor(linenr + 1, 0 + #line)
    end
  end
end

-- Inserts a new link after the cursor position or modifies the link the cursor is
-- currently on
function OrgMappings:insert_link()
  local link = OrgHyperlink.at_cursor()
  -- Capture the selection now. Opening the prompt can end visual mode, so it
  -- cannot be read back once the input promise resolves.
  local visual = utils.get_visual_region()
  return Input.open('Links: ', link and link.url:to_string() or '', function(arg_lead)
    return self.completion:complete_links_from_input(arg_lead)
  end):next(function(link_location)
    if not link_location then
      return false
    end

    if vim.trim(link_location) == '' then
      utils.echo_warning('No Link selected')
      return false
    end

    return self.links:insert_link(link_location, link and link.desc, visual)
  end)
end

function OrgMappings:store_link()
  local headline = self.files:get_closest_headline()
  self.links:store_link_to_headline(headline)
  return utils.echo_info('Stored: ' .. headline:get_title())
end

---@private
---@param direction 'up' | 'down'
---@return boolean handled true if the cursor is on a list item bullet
function OrgMappings:_move_listitem(direction)
  local win_view = vim.fn.winsaveview() or {}
  -- move to the first non-blank character so the current treesitter node is the listitem
  vim.cmd([[normal! _]])

  local node = ts_utils.get_node_at_cursor()
  local listitem = node and node:type() == 'bullet' and self.files:get_closest_listitem()
  if not listitem then
    vim.fn.winrestview(win_view)
    return false
  end

  local offset = listitem:move(direction)
  if offset then
    win_view.lnum = win_view.lnum + offset
  end
  vim.fn.winrestview(win_view)
  if not offset then
    utils.echo_warning(('Cannot move this item further %s.'):format(direction))
  end
  return true
end

function OrgMappings:move_subtree_up()
  if self:_move_listitem('up') then
    return
  end
  local item = self.files:get_closest_headline()
  local prev_headline = item:get_prev_headline_same_level()
  if not prev_headline then
    return utils.echo_warning('Cannot move past superior level.')
  end
  local range = item:get_range()
  local target_line = prev_headline:get_range().start_line - 1
  local foldclosed = vim.fn.foldclosed('.')
  vim.cmd(string.format(':%d,%dmove %d', range.start_line, range.end_line, target_line))
  local pos = vim.fn.getcurpos()
  vim.fn.cursor(target_line + 1, pos[3])
  if foldclosed > -1 and vim.fn.foldlevel('.') > 0 and vim.fn.foldclosed('.') == -1 then
    vim.cmd([[norm!zc]])
  end
end

function OrgMappings:move_subtree_down()
  if self:_move_listitem('down') then
    return
  end
  local item = self.files:get_closest_headline()
  local next_headline = item:get_next_headline_same_level()
  if not next_headline then
    return utils.echo_warning('Cannot move past superior level.')
  end
  local range = item:get_range()
  local target_line = next_headline:get_range().end_line
  local foldclosed = vim.fn.foldclosed('.')
  vim.cmd(string.format(':%d,%dmove %d', range.start_line, range.end_line, target_line))
  local pos = vim.fn.getcurpos()
  vim.fn.cursor(target_line + range.start_line - range.end_line, pos[3])
  if foldclosed > -1 and vim.fn.foldlevel('.') > 0 and vim.fn.foldclosed('.') == -1 then
    vim.cmd([[norm!zc]])
  end
end

function OrgMappings:show_help(type)
  return Help.show(type)
end

function OrgMappings:edit_special()
  local edit_special = EditSpecial:new()
  edit_special:init_in_org_buffer()
  edit_special:init()
end

function OrgMappings:_edit_special_callback()
  EditSpecial:new():done()
end

function OrgMappings:add_note()
  local headline = self.files:get_closest_headline()
  local indent = headline:get_indent()
  local text = ('%s- Note taken on %s \\\\'):format(indent, Date.now():to_wrapped_string(false))
  return self
    :_get_note(text, indent, string.format('Insert note for %s.', headline:get_title() or 'entry'))
    :next(function(note)
      if not note then
        return false
      end
      return headline:add_note(note)
    end)
end

function OrgMappings:open_at_point()
  local link = OrgHyperlink.at_cursor()

  if link then
    return self.links:follow(link.url:to_string())
  end

  -- the words of a radio target (`<<<words>>>`) lead to it
  if require('orgmode.org.links.radio').follow() then
    return
  end

  -- a citation leads to its entry in the bibliography
  if require('orgmode.org.cite').follow() then
    return
  end

  local date = self:_get_date_under_cursor()
  if date then
    return self.agenda:open_day(date)
  end

  local footnote = Footnote.at_cursor()
  if footnote then
    if footnote.is_reference then
      return self:_jump_to_footnote_definition(footnote)
    end
    return self:_jump_to_footnote_reference(footnote)
  end
end

function OrgMappings:_jump_to_footnote_reference(footnote_definition)
  local file = self.files:get_current_file()
  local reference = file:find_footnote_reference(footnote_definition)

  if not reference then
    return utils.echo_info(('Cannot find reference for footnote "%s"'):format(footnote_definition:get_name()))
  end

  return vim.fn.cursor({ reference.range.start_line, reference.range.start_col })
end

---@param footnote_reference OrgFootnote
function OrgMappings:_jump_to_footnote_definition(footnote_reference)
  local file = self.files:get_current_file()
  local footnote = file:find_footnote_definition(footnote_reference)

  if not footnote then
    local choice = vim.fn.confirm('No footnote found. Create one?', '&Yes\n&No')
    if choice ~= 1 then
      return
    end

    return require('orgmode.org.structure.footnote').create_definition(footnote_reference.label)
  end

  return vim.fn.cursor({ footnote.range.start_line, footnote.range.start_col })
end

function OrgMappings:export()
  local mode = vim.fn.mode()
  local selection
  if mode == 'v' or mode == 'V' or mode == '\22' then
    selection = vim.fn.getregion(vim.fn.getpos('v'), vim.fn.getpos('.'), { type = mode })
    vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
  end
  return require('orgmode.export').prompt(selection)
end

---Find and move cursor to next visible heading.
---@return integer
function OrgMappings:next_visible_heading()
  return vim.fn.search([[^\*\+\s\+]], 'W', 0, 0, self._skip_invisible_heading)
end

---Find and move cursor to previous visible heading.
---@return integer
function OrgMappings:previous_visible_heading()
  return vim.fn.search([[^\*\+\s\+]], 'bW', 0, 0, self._skip_invisible_heading)
end

---Check if heading is visible. If not, skip it.
---@return integer
function OrgMappings:_skip_invisible_heading()
  -- Inline tasks are not headings of the outline
  if require('orgmode.files.outline').is_inline(vim.fn.getline('.')) then
    return 1
  end
  local fold = vim.fn.foldclosed('.')
  if fold == -1 or vim.fn.line('.') == fold then
    return 0
  end
  return 1
end

function OrgMappings:forward_heading_same_level()
  local item = self.files:get_closest_headline()
  local next_headline_same_level = item:get_next_headline_same_level()
  if not next_headline_same_level then
    return
  end
  return vim.fn.cursor(next_headline_same_level:get_range().start_line, 1)
end

function OrgMappings:backward_heading_same_level()
  local item = self.files:get_closest_headline()
  local prev_headline_same_level = item:get_prev_headline_same_level()
  if not prev_headline_same_level then
    return
  end
  return vim.fn.cursor(prev_headline_same_level:get_range().start_line, 1)
end

function OrgMappings:outline_up_heading()
  local item = self.files:get_closest_headline()
  local parent = item:get_parent_headline()
  if not parent then
    return utils.echo_info('Already at top level of the outline')
  end
  return vim.fn.cursor(parent:get_range().start_line, 1)
end

function OrgMappings:org_deadline()
  local headline = self.files:get_closest_headline()
  local deadline_date = headline:get_deadline_date()
  return Calendar.new({ date = deadline_date or Date.today(), clearable = true, title = 'Set deadline' })
    :open()
    :next(function(new_date, cleared)
      return self:set_plan_date('deadline', new_date, cleared, headline)
    end)
end

function OrgMappings:org_schedule()
  local headline = self.files:get_closest_headline()
  local scheduled_date = headline:get_scheduled_date()
  return Calendar.new({ date = scheduled_date or Date.today(), clearable = true, title = 'Set schedule' })
    :open()
    :next(function(new_date, cleared)
      return self:set_plan_date('scheduled', new_date, cleared, headline)
    end)
end

---Set, change or remove the scheduled or deadline date of an entry and log
---the change as `org_log_reschedule` and `org_log_redeadline` ask.
---@param type 'scheduled' | 'deadline'
---@param new_date? OrgDate
---@param cleared? boolean remove the date
---@param headline? OrgHeadline default: the entry at the cursor
function OrgMappings:set_plan_date(type, new_date, cleared, headline)
  headline = headline or self.files:get_closest_headline()
  local scheduled = type == 'scheduled'
  local old_date = scheduled and headline:get_scheduled_date() or headline:get_deadline_date()
  if cleared then
    if scheduled then
      headline:remove_scheduled_date()
    else
      headline:remove_deadline_date()
    end
    return self:_log_plan_date_change(headline, type, old_date, nil)
  end
  if not new_date then
    return nil
  end
  if scheduled then
    headline:set_scheduled_date(new_date, true)
  else
    headline:set_deadline_date(new_date, true)
  end
  return self:_log_plan_date_change(headline, type, old_date, new_date)
end

---Log a change of an existing scheduled or deadline date,
---according to `org_log_reschedule` and `org_log_redeadline`.
---@private
---@param headline OrgHeadline
---@param type 'scheduled' | 'deadline'
---@param old_date? OrgDate
---@param new_date? OrgDate nil when the date was removed
function OrgMappings:_log_plan_date_change(headline, type, old_date, new_date)
  local log_type = type == 'scheduled' and config.org_log_reschedule or config.org_log_redeadline
  if not old_date or not log_type then
    return
  end
  local old = old_date:to_wrapped_string(false)
  if new_date and new_date:to_wrapped_string(false) == old then
    return
  end

  local labels = {
    scheduled = { changed = 'Rescheduled from', removed = 'Not scheduled, was' },
    deadline = { changed = 'New deadline from', removed = 'Removed deadline, was' },
  }
  headline = headline:refresh()
  local indent = headline:get_indent()
  local note = ('%s- %s "%s" on %s'):format(
    indent,
    labels[type][new_date and 'changed' or 'removed'],
    old,
    Date.now():to_wrapped_string(false)
  )

  if log_type ~= 'note' then
    return headline:add_note({ note })
  end

  local title = ('Insert note for %s'):format(type == 'scheduled' and 'rescheduling' or 'changing the deadline')
  return self:_get_note(note .. ' \\\\', indent, title):next(function(lines)
    return headline:add_note(lines or { note })
  end)
end

---@param inactive boolean
function OrgMappings:org_time_stamp(inactive)
  local date = self:_get_date_under_cursor()

  if date then
    return Calendar.new({ date = date, title = 'Replace date' }):open():next(function(new_date)
      if not new_date then
        return
      end
      self:_replace_date(new_date)
    end)
  end

  local date_start = self:_get_date_under_cursor(-1)

  return Calendar.new({ date = Date.today() }):open():next(function(new_date)
    if not new_date then
      return nil
    end
    local date_string = new_date:to_wrapped_string(not inactive)
    if date_start then
      date_string = '--' .. date_string
      vim.cmd('norm!x')
    end
    vim.cmd(string.format('norm!a%s', date_string))
  end)
end

function OrgMappings:org_toggle_timestamp_type()
  local date = self:_get_date_under_cursor()
  if not date then
    return
  end

  date.active = not date.active
  self:_replace_date(date)
end

---@param direction? string
---@param use_fast_access? boolean
---@param target? string keyword to set, without asking
---@return boolean
function OrgMappings:_change_todo_state(direction, use_fast_access, target)
  local headline = self.files:get_closest_headline()
  local current_keyword = headline:get_todo() or ''

  local todos = headline.file:get_todo_keywords()

  local todo_state = TodoState:new({ current_state = current_keyword, todos = todos })
  local next_state = nil

  if target then
    if target == '' then
      next_state = require('orgmode.objects.todo_keywords.todo_keyword'):empty()
    else
      next_state = todos:find(target)
      if not next_state then
        utils.echo_warning(('"%s" is not a TODO keyword of %s'):format(target, headline.file.filename))
        return false
      end
    end
  elseif use_fast_access and todo_state:has_fast_access() then
    next_state = todo_state:open_fast_access()
  else
    if direction == 'next' then
      next_state = todo_state:get_next()
    elseif direction == 'prev' then
      next_state = todo_state:get_prev()
    end
  end

  if not next_state then
    return false
  end

  if next_state.value == current_keyword then
    if current_keyword ~= '' then
      utils.echo_info('TODO state was already ', { {
        next_state.value,
        next_state.hl,
      } })
    end
    return false
  end

  if config.org_enforce_todo_dependencies and next_state.type == 'DONE' then
    local blocker = headline:get_todo_blocker()
    if blocker then
      utils.echo_warning(
        ('TODO state change from %s to %s blocked (by "%s")'):format(
          current_keyword,
          next_state.value,
          blocker:get_headline_line_content():gsub('^%*+%s+', '')
        )
      )
      return false
    end
  end

  if config.org_enforce_todo_checkbox_dependencies and next_state.type == 'DONE' and headline:has_open_checkbox() then
    utils.echo_warning(
      ('TODO state change from %s to %s blocked (by "contained checkbox")'):format(current_keyword, next_state.value)
    )
    return false
  end

  -- dependencies by property (org-depend): BLOCKER holds an entry back,
  -- TRIGGER acts once it is done
  local depend = config.org_depend ~= false and next_state.type == 'DONE' and not headline:is_done()
  local Depend, keywords, row
  if depend then
    Depend = require('orgmode.org.depend')
    keywords = Depend.keywords_of(headline)
    row = headline:get_range().start_line
    local blocker = Depend.blocker_in_buffer(0, row, keywords)
    if blocker then
      utils.echo_warning(('TODO state change from %s to %s blocked (by "%s")'):format(current_keyword, next_state.value, blocker))
      return false
    end
  end

  headline:set_todo(next_state.value)
  if depend then
    Depend.trigger_in_buffer(0, row, keywords)
  end
  return true
end

---@param date OrgDate
function OrgMappings:_replace_date(date)
  local line = vim.fn.getline(date.range.start_line)
  local view = vim.fn.winsaveview() or {}
  vim.fn.setline(
    date.range.start_line,
    string.format(
      '%s%s%s',
      line:sub(1, date.range.start_col - 1),
      date:to_wrapped_string(),
      line:sub(date.range.end_col + 1)
    )
  )
  vim.fn.winrestview(view)
  return true
end

---@return OrgDate|nil
function OrgMappings:_get_date_under_cursor(col_offset)
  col_offset = col_offset or 0
  local col = vim.fn.col('.') + col_offset
  local line = vim.fn.line('.') or 0
  local item = self.files:get_closest_headline_or_nil()
  local dates = {}
  if item then
    dates = item:get_all_dates()
  else
    dates = Date.from_node(ts_utils.closest_node(ts_utils.get_node(), 'timestamp'))
  end

  local valid_dates = vim.tbl_filter(function(date)
    return date.range:is_in_range(line, col)
  end, dates)
  return valid_dates[1]
end

---@param amount number
---@param span string
---@param fallback string
function OrgMappings:_adjust_date(amount, span, fallback)
  local adjustment = string.format('%s%d%s', amount > 0 and '+' or '', amount, span)
  local date = self:_get_date_under_cursor()
  if date then
    local new_date = date:adjust(adjustment)
    return self:_replace_date(new_date)
  end

  local is_count_mapping = vim.tbl_contains({ '<c-a>', '<c-x>' }, fallback:lower())
  if not is_count_mapping then
    return vim.api.nvim_feedkeys(utils.esc(fallback), 'n', true)
  end

  local num = vim.fn.search([[\d]], 'c', vim.fn.line('.'))
  if num == 0 then
    return vim.api.nvim_feedkeys(utils.esc(fallback), 'n', true)
  end

  date = self:_get_date_under_cursor()
  if date then
    local new_date = date:adjust(adjustment)
    return self:_replace_date(new_date)
  end

  return vim.api.nvim_feedkeys(utils.esc(fallback), 'n', true)
end

---@param headline OrgHeadline
function OrgMappings:_goto_headline(headline)
  local current_file_path = utils.current_file_path()
  if headline.file.filename ~= current_file_path then
    vim.cmd(string.format('edit %s', headline.file.filename))
  else
    vim.cmd([[normal! m']]) -- add link source to jumplist
  end
  vim.fn.cursor({ headline:get_range().start_line, 1 })
  vim.cmd([[normal! zv]])
end

return OrgMappings
