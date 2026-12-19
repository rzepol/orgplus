local Date = require('orgmode.objects.date')
local utils = require('orgmode.utils')
local config = require('orgmode.config')
local colors = require('orgmode.colors')
local Calendar = require('orgmode.objects.calendar')
local AgendaFilter = require('orgmode.agenda.filter')
local Menu = require('orgmode.ui.menu')
local Promise = require('orgmode.utils.promise')
local AgendaTypes = require('orgmode.agenda.types')
local Input = require('orgmode.ui.input')
local OrgHyperlink = require('orgmode.org.links.hyperlink')
local Bulk = require('orgmode.agenda.bulk')

---@class OrgAgenda
---@field highlights table[]
---@field views OrgAgendaViewType[]
---@field filters OrgAgendaFilter
---@field files OrgFiles
---@field links OrgLinks
---@field buf? integer
---@field additional? boolean
---@field persistent_marks? boolean
---@field marks OrgBulkMark[] entries marked for a bulk action
local Agenda = {}
local owners = {}

-- Mappings and API calls address the agenda in the current buffer. From
-- an Org file the primary agenda remains the default.
function Agenda:current()
  return owners[vim.api.nvim_get_current_buf()] or self
end

function Agenda:open_additional(key)
  local agenda = Agenda:new({ files = self.files, links = self.links })
  agenda.additional = true
  if key then
    return agenda:open_by_key(key)
  end
  return agenda:prompt()
end

---@param opts? { files: OrgFiles, links: OrgLinks }
---@return OrgAgenda
function Agenda:new(opts)
  opts = opts or {}
  local data = {
    filters = AgendaFilter:new(),
    views = {},
    content = {},
    highlights = {},
    files = opts.files,
    links = opts.links,
    marks = {},
  }
  setmetatable(data, self)
  self.__index = self
  return data
end

---@param type OrgAgendaTypes
---@param opts? table
function Agenda:open_view(type, opts)
  -- a view opened directly belongs to no command of the menu
  self:_remember()
  self.command_key = nil
  self.filters:reset()
  local view_opts = vim.tbl_extend('force', opts or {}, {
    files = self.files,
    agenda_filter = self.filters,
  })

  local view = AgendaTypes[type]:new(view_opts)
  if not view then
    return
  end
  self.views = { view }
  self.marks = {}
  return self:prepare_and_render()
end

function Agenda:prepare_and_render()
  -- follow mode set to start with the agenda
  self:is_following()
  return Promise.map(function(view)
    return view:prepare()
  end, self.views):next(function(views)
    local valid_views = vim.tbl_filter(function(view)
      return view ~= false
    end, views)

    -- Some of the views returned false, abort render
    if #valid_views ~= #self.views then
      return
    end

    self.views = views
    return self:render()
  end)
end

function Agenda:render()
  local win = self:_get_window()
  if win and win ~= vim.api.nvim_get_current_win() then
    return vim.api.nvim_win_call(win, function()
      self:render()
    end)
  end
  local line = vim.fn.line('.')
  local bufnr = self:_open_window()
  require('orgmode.files.file').with_priority_cache(function()
    for i, view in ipairs(self.views) do
      view:render(bufnr, line)
      if #self.views > 1 and i < #self.views and #view:get_lines() > 0 then
        colors.add_hr(bufnr, vim.api.nvim_buf_line_count(bufnr), config.org_agenda_block_separator)
      end
    end
  end)
  vim.bo[bufnr].modifiable = false
  self:_show_marks(bufnr)

  if vim.w.org_window_split_mode == 'horizontal' then
    local win_height = math.max(math.min(34, vim.api.nvim_buf_line_count(bufnr)), config.org_agenda_min_height)
    local untouched = vim.w.org_window_pos
      and vim.deep_equal(vim.fn.win_screenpos(0), vim.w.org_window_pos)
      and vim.fn.winheight(0) == vim.w.org_window_height
    if untouched then
      vim.cmd(string.format('resize %d', win_height))
      vim.w.org_window_pos = vim.fn.win_screenpos(0)
      vim.w.org_window_height = vim.fn.winheight(0)
    else
      vim.w.org_window_pos = nil
    end
  end
end

function Agenda:agenda(opts)
  return self:open_view('agenda', opts)
end

-- TODO: Introduce searching ALL/DONE
function Agenda:todos(opts)
  return self:open_view('todo', opts)
end

function Agenda:search()
  return self:open_view('search')
end

function Agenda:tags(opts)
  return self:open_view('tags', opts)
end

function Agenda:tags_todo(opts)
  return self:open_view('tags_todo', opts)
end

---The projects in which nothing says what to do next.
function Agenda:stuck(opts)
  return self:open_view('stuck', opts)
end

function Agenda:_build_custom_commands()
  if not config.org_agenda_custom_commands then
    return {}
  end
  local custom_commands = {}
  ---@param opts OrgAgendaCustomCommandType
  local get_type_opts = function(opts, id)
    local opts_by_type = {
      agenda = {
        span = opts.org_agenda_span,
        start_day = opts.org_agenda_start_day,
        start_on_weekday = opts.org_agenda_start_on_weekday,
        show_log = opts.org_agenda_start_with_log_mode,
      },
      todo = {},
      tags = {
        match_query = opts.match,
        todo_ignore_scheduled = opts.org_agenda_todo_ignore_scheduled,
        todo_ignore_deadlines = opts.org_agenda_todo_ignore_deadlines,
      },
      tags_todo = {
        match_query = opts.match,
        todo_ignore_scheduled = opts.org_agenda_todo_ignore_scheduled,
        todo_ignore_deadlines = opts.org_agenda_todo_ignore_deadlines,
      },
    }

    if not opts_by_type[opts.type] then
      return
    end

    opts_by_type[opts.type].sorting_strategy = opts.org_agenda_sorting_strategy
    opts_by_type[opts.type].agenda_filter = self.filters
    opts_by_type[opts.type].files = self.files
    opts_by_type[opts.type].header = opts.org_agenda_overriding_header
    opts_by_type[opts.type].agenda_files = opts.org_agenda_files
    opts_by_type[opts.type].tag_filter = opts.org_agenda_tag_filter_preset
    opts_by_type[opts.type].category_filter = opts.org_agenda_category_filter_preset
    opts_by_type[opts.type].remove_tags = opts.org_agenda_remove_tags
    opts_by_type[opts.type].max_entries = opts.org_agenda_max_entries
    opts_by_type[opts.type].id = id

    return opts_by_type[opts.type]
  end
  for shortcut, command in utils.sorted_pairs(config.org_agenda_custom_commands) do
    table.insert(custom_commands, {
      label = command.description or '',
      key = shortcut,
      action = function()
        local views = {}
        for i, agenda_type in ipairs(command.types) do
          local opts = get_type_opts(agenda_type, ('%s_%s_%d'):format(shortcut, agenda_type.type, i))
          if not opts then
            utils.echo_error('Invalid custom agenda command type ' .. agenda_type.type)
            break
          end
          table.insert(views, AgendaTypes[agenda_type.type]:new(opts))
        end
        self.views = views
        self.marks = {}
        return self:prepare_and_render():next(function()
          if #self.views > 1 then
            vim.fn.cursor({ 1, 0 })
          end
        end)
      end,
    })
  end
  return custom_commands
end

---@private
---@return OrgMenu
function Agenda:_build_menu()
  local menu = Menu:new({
    title = 'Press key for an agenda command',
    prompt = 'Press key for an agenda command',
  })

  menu:add_option({
    label = 'Agenda for current week or day',
    key = 'a',
    action = function()
      return self:agenda()
    end,
  })
  menu:add_option({
    label = 'List of all TODO entries',
    key = 't',
    action = function()
      return self:todos()
    end,
  })
  menu:add_option({
    label = 'Match a TAGS/PROP/TODO query',
    key = 'm',
    action = function()
      return self:tags()
    end,
  })
  menu:add_option({
    label = 'Like m, but only TODO entries',
    key = 'M',
    action = function()
      return self:tags_todo()
    end,
  })
  menu:add_option({
    label = 'Search for keywords',
    key = 's',
    action = function()
      return self:search()
    end,
  })

  menu:add_option({
    label = 'List stuck projects',
    key = '#',
    action = function()
      return self:stuck()
    end,
  })

  local custom_commands = self:_build_custom_commands()
  if #custom_commands > 0 then
    for _, command in ipairs(custom_commands) do
      menu:add_option({
        label = command.label,
        key = command.key,
        action = command.action,
      })
    end
  end

  -- Sticky agendas: a command opened again comes back as it was left
  for _, item in ipairs(menu.items) do
    if item.action and item.key then
      local run, key = item.action, item.key
      item.action = function()
        return self:_run_command(key, run)
      end
    end
  end

  menu:add_option({ label = 'Quit', key = 'q' })
  menu:add_separator({ icon = ' ', length = 1 })

  return menu
end

---Keep the view of the command shown now, for when it is asked for again.
---@private
function Agenda:_remember()
  if self.command_key and self.views and #self.views > 0 then
    self.sticky = self.sticky or {}
    self.sticky[self.command_key] = { views = self.views, marks = self.marks, filter = self.filters.value }
  end
end

---Run the agenda command of KEY. With `org_agenda_sticky`, a command that
---was shown before comes back as it was left: the dates it had been moved
---to, its filter, log mode and marks. Its entries are read again from the
---files. `r` (redo) starts it afresh, as does `Agenda:forget()`.
---@private
---@param key string
---@param run fun(): any
function Agenda:_run_command(key, run)
  self:_remember()
  local kept = config.org_agenda_sticky and self.sticky and self.sticky[key]
  if kept then
    self.command_key = key
    self.filters:reset()
    self.views = kept.views
    self.marks = kept.marks or {}
    if kept.filter and kept.filter ~= '' then
      self.filters:parse(kept.filter, true)
    end
    self:is_following()
    return self:redo()
  end
  self.command_key = nil
  local result = run()
  self.command_key = key
  return result
end

---Forget the kept views of sticky agendas: KEY's, or all of them.
---@param key? string
function Agenda:forget(key)
  if key then
    (self.sticky or {})[key] = nil
  else
    self.sticky = {}
  end
  if not key or key == self.command_key then
    self.command_key = nil
  end
end

---Emacs: org-toggle-sticky-agenda
function Agenda:toggle_sticky()
  config.org_agenda_sticky = not config.org_agenda_sticky
  if not config.org_agenda_sticky then
    self:forget()
  end
  utils.echo_info(config.org_agenda_sticky and 'Sticky agenda is on' or 'Sticky agenda is off')
end

---@private
---@return number | nil window id of the open agenda window
function Agenda:_get_window()
  if not self.buf or owners[self.buf] ~= self then
    return
  end
  if vim.api.nvim_get_current_buf() == self.buf then
    return vim.api.nvim_get_current_win()
  end
  local win = vim.fn.bufwinid(self.buf)
  if win ~= -1 then
    return win
  end
  return vim.fn.win_findbuf(self.buf)[1]
end

---@private
---@return number buffer number
function Agenda:_open_window()
  -- if an agenda window is already open, return it
  local win = self:_get_window()
  if win then
    local buf = vim.api.nvim_win_get_buf(win)
    vim.bo[buf].modifiable = true
    colors.apply_highlights({}, true, buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, true, {})
    return buf
  end

  if self.additional then
    vim.cmd('botright vnew')
  else
    utils.open_window('orgagenda', math.max(34, config.org_agenda_min_height), config.win_split_mode, config.win_border)
  end
  local buf = vim.api.nvim_get_current_buf()
  self.buf = buf
  owners[buf] = self
  vim.api.nvim_create_autocmd('BufWipeout', {
    buffer = buf,
    once = true,
    callback = function()
      owners[buf] = nil
      if self.buf == buf then
        self.buf = nil
      end
    end,
  })
  vim.cmd([[setf orgagenda]])
  if self.follow_mode then self:_watch_cursor() end
  vim.cmd([[setlocal buftype=nofile bufhidden=wipe nobuflisted nolist noswapfile nowrap nospell]])
  vim.w.org_window_pos = vim.fn.win_screenpos(0)
  vim.w.org_window_height = vim.fn.winheight(0)
  config:setup_mappings('agenda', vim.api.nvim_get_current_buf())
  return vim.fn.bufnr()
end

---@param key string
function Agenda:open_by_key(key)
  local menu = self:_build_menu()
  local item = menu:get_entry_by_key(key)
  if not item then
    return utils.echo_error('No agenda view with key ' .. key)
  end
  return item.action()
end

function Agenda:prompt()
  local menu = self:_build_menu()
  return menu:open()
end

function Agenda:reset()
  return self:_call_view_and_render('reset')
end

---@param source? string
---@param preserve_cursor_pos? boolean
function Agenda:redo(source, preserve_cursor_pos)
  self:_call_all_views('redo')
  local restore_view = preserve_cursor_pos and self:_save_view()
  return self.files
    :load(true)
    :next(function()
      if source == 'mapping' then
        return self:_call_view_async('redraw')
      end
      return true
    end)
    :next(function()
      local win = self:_get_window()
      if win then
        vim.api.nvim_win_call(win, function()
          self:render()
        end)
      else
        self:render()
      end
      if restore_view then
        restore_view()
      end
    end)
end

---@param a OrgAgendaLineHeadlineRef
---@param b OrgAgendaLineHeadlineRef
---@return boolean
local function same_headline(a, b)
  if a.filename ~= b.filename then
    return false
  end
  if a.id then
    return a.id == b.id
  end
  return a.title == b.title
end

---Redo can run while an org buffer is current (remote edits, user
---autocommands on write), so the view is taken from the agenda window,
---not from the current one.
---@private
---@return fun() | nil
function Agenda:_save_view()
  local win = self:_get_window()
  if not win then
    return nil
  end
  local view = vim.api.nvim_win_call(win, vim.fn.winsaveview)
  local agenda_line = vim.api.nvim_win_call(win, function()
    return select(2, self:_get_headline())
  end)
  local ref = agenda_line and agenda_line.headline_ref
  local row = view.lnum - view.topline

  return function()
    local target_win = self:_get_window()
    if not target_win then
      return
    end
    local line_nr = ref and self:_find_line_nr(ref, view.lnum)
    if line_nr then
      view.lnum = line_nr
      local height = vim.api.nvim_win_get_height(target_win)
      if line_nr < view.topline or line_nr >= view.topline + height then
        view.topline = math.max(1, line_nr - row)
      end
    end
    vim.api.nvim_win_call(target_win, function()
      vim.fn.winrestview(view)
    end)
  end
end

---A headline can occupy several agenda lines (scheduled and deadline,
---repeats), so the one nearest the previous cursor line wins. Headlines
---without an ID that share a title are told apart by their line in the
---file, as long as it is unchanged.
---@private
---@param ref OrgAgendaLineHeadlineRef
---@param lnum number
---@return number | nil
function Agenda:_find_line_nr(ref, lnum)
  local nearest = nil
  local nearest_same_start = nil
  local function closer(line_nr, current)
    return not current or math.abs(line_nr - lnum) < math.abs(current - lnum)
  end
  for _, view in ipairs(self.views) do
    for _, line in ipairs(view:get_lines()) do
      local line_ref = line.headline_ref
      if line_ref and same_headline(ref, line_ref) then
        if closer(line.line_nr, nearest) then
          nearest = line.line_nr
        end
        if line_ref.start_line == ref.start_line and closer(line.line_nr, nearest_same_start) then
          nearest_same_start = line.line_nr
        end
      end
    end
  end
  return nearest_same_start or nearest
end

function Agenda:advance_span(direction)
  return self:_call_view_and_render('advance_span', direction, vim.v.count1)
end

function Agenda:change_span(span)
  return self:_call_view_and_render('change_span', span)
end

function Agenda:open_day(day)
  return self:open_view('agenda', {
    span = 'day',
    from = day,
  })
end

function Agenda:goto_date()
  local views = {}
  for _, view in ipairs(self.views) do
    ---@diagnostic disable-next-line: undefined-field
    if view.goto_date and view.view:is_in_range() then
      table.insert(views, view)
    end
  end

  if #views == 0 then
    return utils.echo_error('No available views to jump to date.')
  end

  return Calendar.new({ date = Date.now(), title = 'Go to agenda date' }):open():next(function(date)
    if not date then
      return nil
    end
    for _, view in ipairs(views) do
      view:goto_date(date)
    end
    return self:render()
  end)
end

--- Open the folds of the entry the cursor was just put on, so that all of
--- it is seen (Emacs: org-fold-show-subtree in org-agenda-after-show-hook).
local function show_subtree(headline)
  if config.org_agenda_show_subtree_on_jump ~= false then
    local range = headline:get_range()
    pcall(vim.cmd, ('silent! %d,%dfoldopen!'):format(range.start_line, range.end_line))
  end
end

local function visit_diary(agenda, other_window)
  for _, view in ipairs(agenda.views) do
    local line = view:get_line(vim.fn.line('.'))
    local hit = line and line.metadata.diary
    if hit and hit.filename then
      if other_window then
        vim.cmd('aboveleft split')
      end
      vim.cmd.edit(vim.fn.fnameescape(hit.filename))
      vim.api.nvim_win_set_cursor(0, { math.min(hit.line, vim.api.nvim_buf_line_count(0)), 0 })
      vim.cmd('normal! zv')
      return
    end
  end
end

function Agenda:switch_to_item()
  local item = self:_get_headline()
  if not item then
    return visit_diary(self, false)
  end
  utils.goto_headline(item)
  show_subtree(item)
end

function Agenda:change_todo_state()
  return self:_remote_edit({
    action = 'org_mappings.todo_next_state',
    update_in_place = true,
  })
end

function Agenda:clock_in()
  return self:_remote_edit({
    action = 'clock.org_clock_in',
    redo = true,
  })
end

function Agenda:add_note()
  return self:_remote_edit({
    action = 'org_mappings.add_note',
    redo = true,
  })
end

function Agenda:refile()
  return self:_remote_edit({
    action = 'capture.refile_headline_to_destination',
    redo = true,
  })
end

function Agenda:refile_copy()
  return self:_remote_edit({
    action = 'capture.copy_headline_to_destination',
    redo = true,
  })
end

function Agenda:preview_item()
  local headline = self:get_headline_at_cursor()
  if not headline then
    return
  end

  local lines = headline:get_lines()
  local offset = 4
  local width = lines[1]:len() + offset

  vim.tbl_map(function(line)
    width = math.max(width, line:len() + offset)
  end, lines)

  local win_opts = vim.tbl_deep_extend('force', {
    width = width,
  }, config.ui.agenda.preview_window or {})

  local buf = vim.lsp.util.open_floating_preview(lines, '', win_opts)
  vim.api.nvim_set_option_value('filetype', 'org', { buf = buf })
end

function Agenda:clock_out()
  return self:_remote_edit({
    action = 'clock.org_clock_out',
    redo = true,
    getter = function()
      local last_clocked = self.files:get_clocked_headline()
      if last_clocked and last_clocked:is_clocked_in() then
        return last_clocked
      end
    end,
  })
end

function Agenda:clock_cancel()
  return self:_remote_edit({
    action = 'clock.org_clock_cancel',
    redo = true,
    getter = function()
      local last_clocked = self.files:get_clocked_headline()
      if last_clocked and last_clocked:is_clocked_in() then
        return last_clocked
      end
    end,
  })
end

function Agenda:set_effort()
  return self:_remote_edit({ action = 'clock.org_set_effort' })
end

function Agenda:set_property()
  -- A property can change where and how the entry is listed (CATEGORY, TIMEZONE)
  return self:_remote_edit({ action = 'org_mappings.set_property', redo = true })
end

function Agenda:delete_property()
  return self:_remote_edit({ action = 'org_mappings.delete_property', redo = true })
end

function Agenda:set_priority()
  return self:_remote_edit({
    action = 'org_mappings.set_priority',
    update_in_place = true,
  })
end

function Agenda:priority_up()
  return self:_remote_edit({
    action = 'org_mappings.priority_up',
    update_in_place = true,
  })
end

function Agenda:priority_down()
  return self:_remote_edit({
    action = 'org_mappings.priority_down',
    update_in_place = true,
  })
end

function Agenda:archive()
  return self:_remote_edit({
    action = 'org_mappings.archive',
    redo = true,
  })
end

--- Move the line of the cursor up or down by one in the agenda (Emacs:
--- M-up, M-down). Only the view changes, until it is redrawn; an entry
--- does not leave its day or block.
---@param direction 'up' | 'down'
function Agenda:drag_line(direction)
  local row = vim.fn.line('.')
  local other_row = row + (direction == 'up' and -1 or 1)
  for _, view in ipairs(self.views) do
    local lines = view:get_lines()
    local here, there
    for index, line in ipairs(lines) do
      if line.line_nr == row then
        here = index
      elseif line.line_nr == other_row then
        there = index
      end
    end
    if here and there then
      if not (lines[here].headline and lines[there].headline) then
        return utils.echo_warning('The line cannot be moved past this one.')
      end
      lines[here], lines[there] = lines[there], lines[here]
      lines[here].line_nr, lines[there].line_nr = lines[there].line_nr, lines[here].line_nr
      lines[here]:render()
      lines[there]:render()
      vim.api.nvim_win_set_cursor(0, { other_row, vim.fn.col('.') - 1 })
      return self:_show_marks()
    end
  end
end

function Agenda:drag_line_up()
  return self:drag_line('up')
end

function Agenda:drag_line_down()
  return self:drag_line('down')
end

--- Asks before an entry is deleted; replaced in tests.
Agenda._confirm_kill = function(message)
  return vim.fn.confirm(message, '&Yes\n&No', 2) == 1
end

--- Delete the entry of the line from its file (Emacs: C-k in the agenda).
--- The text goes to the unnamed register, as with a cut.
function Agenda:kill()
  local headline = self:_get_headline()
  if not headline then
    return
  end
  local count = #headline:get_lines()
  local name = vim.fn.fnamemodify(headline.file.filename, ':t')
  if not Agenda._confirm_kill(('Delete entry with %d lines in %s?'):format(count, name)) then
    return
  end
  return self:_remote_edit({
    action = 'org_mappings.kill_subtree',
    redo = true,
  })
end

function Agenda:toggle_archive_tag()
  return self:_remote_edit({
    action = 'org_mappings.toggle_archive_tag',
    update_in_place = true,
  })
end

function Agenda:set_tags()
  return self:_remote_edit({
    action = 'org_mappings.set_tags',
    update_in_place = true,
  })
end

function Agenda:set_deadline()
  return self:_remote_edit({
    action = 'org_mappings.org_deadline',
    redo = true,
  })
end

function Agenda:set_schedule()
  return self:_remote_edit({
    action = 'org_mappings.org_schedule',
    redo = true,
  })
end

---Move the date that put the entry on this line by DAYS (Emacs:
---org-agenda-date-later, S-right). It is the scheduled date, the deadline or
---the plain timestamp the line stands for; a repeater and a time are kept.
---@param days integer
function Agenda:date_shift(days)
  local headline, agenda_line = self:_get_headline()
  if not headline then
    return
  end
  local item = agenda_line.metadata and agenda_line.metadata.agenda_item
  local date = item and item.headline_date
  if not date or not date.range or item.log then
    return utils.echo_warning('This line has no date that can be moved.')
  end
  return headline.file
    :update(function()
      local new_date = date:adjust(('%s%dd'):format(days < 0 and '-' or '+', math.abs(days)))
      local line = vim.fn.getline(date.range.start_line)
      vim.fn.setline(
        date.range.start_line,
        line:sub(1, date.range.start_col - 1) .. new_date:to_wrapped_string() .. line:sub(date.range.end_col + 1)
      )
      return new_date
    end)
    :next(function(new_date)
      utils.echo_info(('%s: %s'):format(headline:get_title(), new_date:to_wrapped_string()))
      return self:redo('remote_edit', true)
    end)
end

function Agenda:date_later()
  return self:date_shift(vim.v.count1)
end

function Agenda:date_earlier()
  return self:date_shift(-vim.v.count1)
end

---Draw the marks of the bulk actions again.
---@private
---@param bufnr? number
function Agenda:_show_marks(bufnr)
  if not bufnr then
    local win = self:_get_window()
    bufnr = win and vim.api.nvim_win_get_buf(win)
  end
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  local lines = {}
  for _, view in ipairs(self.views) do
    vim.list_extend(lines, view:get_lines())
  end
  Bulk.show(bufnr, lines, self.marks or {})
end

---The lines the mark keys act on: the selection in visual mode, else the
---line of the cursor and, with a count, the ones after it.
---@private
---@return number first, number last
function Agenda:_mark_range()
  local mode = vim.fn.mode()
  if mode == 'v' or mode == 'V' or mode == '\22' then
    local first, last = vim.fn.line('v'), vim.fn.line('.')
    vim.api.nvim_feedkeys(utils.esc('<Esc>'), 'nx', false)
    return math.min(first, last), math.max(first, last)
  end
  local first = vim.fn.line('.')
  return first, math.min(vim.fn.line('$'), first + vim.v.count1 - 1)
end

---@private
---@param add boolean
---@param first? number
---@param last? number
function Agenda:_bulk_set(add, first, last)
  local from_selection = first == nil and vim.fn.mode() ~= 'n'
  if not first then
    first, last = self:_mark_range()
  end
  local changed = 0
  for line_nr = first, last or first do
    for _, view in ipairs(self.views) do
      local line = view:get_line(line_nr)
      if line and line.headline_ref then
        local done = (add and Bulk.mark or Bulk.unmark)(self.marks, line.headline_ref)
        changed = changed + (done and 1 or 0)
      end
    end
  end
  self:_show_marks()
  if not from_selection then
    -- to the next line, as in Emacs, so that the key can be repeated
    vim.fn.cursor({ math.min(vim.fn.line('$'), (last or first) + 1), vim.fn.col('.') })
  end
  return changed
end

---Mark the entry at the cursor for a bulk action.
---@param first? number
---@param last? number
function Agenda:bulk_mark(first, last)
  return self:_bulk_set(true, first, last)
end

---@param first? number
---@param last? number
function Agenda:bulk_unmark(first, last)
  return self:_bulk_set(false, first, last)
end

function Agenda:bulk_mark_all()
  return self:bulk_mark_matching('')
end

function Agenda:bulk_mark_matching(pattern)
  if pattern == nil then
    return Input.open('Mark matching agenda lines: ', ''):next(function(value)
      if value and value ~= '' then
        return self:bulk_mark_matching(value)
      end
    end)
  end
  local ok, regex = pcall(vim.regex, pattern)
  if not ok then
    utils.echo_warning('Invalid pattern: ' .. pattern)
    return 0
  end
  local text = vim.api.nvim_buf_get_lines(self.buf, 0, -1, false)
  local count = 0
  for _, view in ipairs(self.views) do
    for _, line in ipairs(view:get_lines()) do
      if line.headline_ref and regex:match_str(text[line.line_nr]) and Bulk.mark(self.marks, line.headline_ref) then
        count = count + 1
      end
    end
  end
  self:_show_marks()
  return count
end

function Agenda:bulk_unmark_all()
  local count = #self.marks
  self.marks = {}
  self:_show_marks()
  utils.echo_info(count == 0 and 'No entries were marked' or ('Unmarked %d'):format(count))
  return count
end

---Do one thing to every marked entry.
---@param key? string the action (`$`, `t`, `+`, `-`, `s`, `d`, `r`); asked for when not given
---@param arg? any what the action needs; asked for when not given
function Agenda:bulk_action(key, arg)
  if #self.marks == 0 then
    utils.echo_warning('No entries are marked (m marks the entry at the cursor)')
    return Promise.resolve(nil)
  end
  if not key then
    vim.api.nvim_echo({ { ('%s (%d marked): '):format(Bulk.prompt, #self.marks), 'Question' } }, false, {})
    local ok, char = pcall(vim.fn.getcharstr)
    vim.cmd('redraw')
    key = ok and char or nil
  end
  if key == 'p' then
    self.persistent_marks = not utils.if_nil(self.persistent_marks, config.org_agenda_persistent_marks)
    utils.echo_info(self.persistent_marks and 'Keeping bulk marks' or 'Clearing marks after bulk actions')
    return Promise.resolve(nil)
  end
  if not key or not Bulk.actions[key] then
    utils.echo_info('Bulk action cancelled')
    return Promise.resolve(nil)
  end
  return Promise.resolve(arg == nil and Bulk.ask(key) or arg):next(function(value)
    if value == nil then
      utils.echo_info('Bulk action cancelled')
      return nil
    end
    return Bulk.execute(self.marks, key, value):next(function(report)
      if not utils.if_nil(self.persistent_marks, config.org_agenda_persistent_marks) then
        self.marks = {}
      end
      return self:redo('bulk', true):next(function()
        local text = Bulk.describe(report)
        if #report.failed > 0 then
          utils.echo_warning(table.concat(text, '\n'))
        else
          utils.echo_info(text[1])
        end
        return report
      end)
    end)
  end)
end

function Agenda.as_file_lines(lines, file)
  return require('orgmode.agenda.export').as_file_lines(lines, file)
end

---Write the agenda as it is shown to a file (Emacs: org-agenda-write,
---C-x C-w). The file extension selects the format.
---@param file? string asked for when nil
---@return OrgPromise<string | nil> the file written
function Agenda:write(file)
  local lines = vim.api.nvim_buf_get_lines(self.buf, 0, -1, false)
  local rows = {}
  for _, view in ipairs(self.views) do
    for _, row in ipairs(view:get_lines()) do
      rows[row.line_nr] = row
    end
  end
  return Promise.resolve(file or Input.open('Write agenda to file: ', '', 'file')):next(function(name)
    if not name or vim.trim(name) == '' then
      return nil
    end
    name = vim.fn.fnamemodify(vim.fs.normalize(vim.trim(name)), ':p')
    if vim.fn.filereadable(name) == 1 and vim.fn.confirm(name .. ' exists. Overwrite?', '&Yes\n&No', 2) ~= 1 then
      return nil
    end
    local ok, err = pcall(require('orgmode.agenda.export').write, name, lines, rows)
    if not ok then
      utils.echo_warning(tostring(err))
      return nil
    end
    utils.echo_info('Wrote ' .. vim.fn.fnamemodify(name, ':~'))
    return name
  end)
end

---Export custom commands in sequence without replacing a live agenda.
---@param targets table<string, string> command keys mapped to file names
function Agenda:write_commands(targets)
  local origin = vim.api.nvim_get_current_win()
  local sequence = Promise.resolve({})
  for key, file in utils.sorted_pairs(targets) do
    sequence = sequence:next(function(written)
      assert((config.org_agenda_custom_commands or {})[key], 'Unknown custom agenda command ' .. key)
      local agenda = Agenda:new({ files = self.files, links = self.links })
      agenda.additional = true
      return agenda
        :open_by_key(key)
        :next(function()
          if agenda.buf then
            return agenda:write(file)
          end
        end)
        :next(function(name)
          written[key] = name
          return written
        end)
        :finally(function()
          local win = agenda:_get_window()
          if win then
            vim.api.nvim_win_close(win, true)
          end
          if vim.api.nvim_win_is_valid(origin) then
            vim.api.nvim_set_current_win(origin)
          end
        end)
    end)
  end
  return sequence
end

---Entry text mode: the first lines of each entry below its line (Emacs: E)
function Agenda:toggle_entry_text()
  if not self:_call_view('toggle_entry_text') then
    return utils.echo_info('Entry text mode is for the agenda view')
  end
  return self:redo('agenda', true)
end

function Agenda:toggle_clock_check()
  if not self:_call_view('toggle_clock_check') then
    return utils.echo_info('Clock checks are for the agenda view')
  end
  return self:redo('agenda', true)
end

function Agenda:toggle_log_mode()
  if not self:_call_view('toggle_log_mode') then
    return utils.echo_info('Log mode is for the agenda view')
  end
  return self:redo('agenda', true)
end

---The entries of the agenda in columns (Emacs: C-c C-x C-c in the agenda)
function Agenda:columns()
  return require('orgmode.agenda.columns').open(self)
end

---List inactive timestamps too, or not (Emacs: `[` in the agenda)
function Agenda:toggle_inactive_timestamps()
  config.org_agenda_include_inactive_timestamps = not config.org_agenda_include_inactive_timestamps
  utils.echo_info(
    config.org_agenda_include_inactive_timestamps and 'Inactive timestamps are listed' or 'Inactive timestamps are left out'
  )
  return self:redo('agenda', true)
end

---Show or hide habits in the agenda (Emacs: K)
function Agenda:toggle_habits()
  config.org_habit_show_habits = not config.org_habit_show_habits
  utils.echo_info(config.org_habit_show_habits and 'Habits are shown' or 'Habits are hidden')
  return self:redo('agenda', true)
end

function Agenda:toggle_clock_report()
  self:_call_view('toggle_clock_report')
  return self:redo('agenda', true)
end

---@private
---@return OrgHeadline | nil, OrgAgendaLine | nil, OrgAgendaViewType | nil
function Agenda:_get_headline()
  local line = vim.fn.line('.')
  for _, view in ipairs(self.views) do
    local agenda_line = view:get_line(line)
    if agenda_line and agenda_line.headline then
      return agenda_line.headline, agenda_line, view
    end
  end
end

function Agenda:goto_item()
  local item = self:_get_headline()
  if not item then
    return visit_diary(self, true)
  end
  local target_window = nil
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local ft = vim.api.nvim_get_option_value('filetype', {
      buf = vim.api.nvim_win_get_buf(win),
    })
    if ft == 'org' then
      target_window = win
    end
  end

  if not target_window then
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      local buf = vim.api.nvim_win_get_buf(win)
      local ft = vim.api.nvim_get_option_value('filetype', { buf = buf })
      local modifiable = vim.api.nvim_get_option_value('modifiable', { buf = buf })
      if ft == '' and modifiable then
        target_window = win
      end
    end
  end

  if target_window then
    vim.cmd(vim.fn.win_id2win(target_window) .. 'wincmd w')
  else
    vim.cmd([[aboveleft split]])
  end

  utils.goto_headline(item)
  show_subtree(item)
end

---Show the entry of the cursor line in the other window, staying in the
---agenda (Emacs: org-agenda-show, and what follow mode does on every move).
---@return boolean shown
function Agenda:show_item()
  local item = self:_get_headline()
  if not item then
    return false
  end
  local agenda_win = vim.api.nvim_get_current_win()
  self._following = true
  local ok, err = pcall(function()
    self:goto_item()
    vim.cmd('normal! zt')
  end)
  if vim.api.nvim_win_is_valid(agenda_win) then
    vim.api.nvim_set_current_win(agenda_win)
  end
  self._following = false
  if not ok then
    utils.echo_warning(tostring(err))
    return false
  end
  return true
end

---Is follow mode on? nil reads the setting the first time.
function Agenda:is_following()
  if self.follow_mode == nil then
    self.follow_mode = config.org_agenda_start_with_follow_mode and true or false
    if self.follow_mode then
      self:_watch_cursor()
    end
  end
  return self.follow_mode
end

---@private
function Agenda:_watch_cursor()
  if not self.buf or self._watched == self.buf then
    return
  end
  self._watched = self.buf
  vim.api.nvim_create_autocmd('CursorMoved', {
    buffer = self.buf,
    callback = function()
      if not self.follow_mode or self._following or vim.bo.filetype ~= 'orgagenda' then
        return
      end
      local line = vim.fn.line('.')
      local buf = vim.api.nvim_get_current_buf()
      if self._followed_line == line and self._followed_buf == buf then
        return
      end
      self._followed_line, self._followed_buf = line, buf
      self:show_item()
    end,
  })
end

---Follow mode: the other window shows the entry of the line the cursor
---moves to (Emacs: F).
function Agenda:toggle_follow_mode()
  self.follow_mode = not self:is_following()
  if self.follow_mode then
    self:_watch_cursor()
    self._followed_line, self._followed_buf = vim.fn.line('.'), vim.api.nvim_get_current_buf()
    self:show_item()
  end
  utils.echo_info('Follow mode is ' .. (self.follow_mode and 'on' or 'off'))
  return self.follow_mode
end

function Agenda:limit(value)
  if value == nil then
    return Input.open('Maximum entries per day or list (0 clears): ', ''):next(function(input)
      if input then
        return self:limit(input)
      end
    end)
  end
  local n = tonumber(value)
  if not n or n < 0 or n ~= math.floor(n) then
    return utils.echo_warning('Expected a nonnegative integer')
  end
  for _, view in ipairs(self.views) do
    view.max_entries = n
  end
  return self:redo('limit', true)
end

function Agenda:filter()
  local this = self
  self.filters:parse_available_filters(self.views)
  return Input.open('Filter [+cat-tag/regexp/ +effort<=1:00 +top=Project]: ', self.filters.value, function(arg_lead)
    return utils.prompt_autocomplete(arg_lead, this.filters:get_completion_list(), { '+', '-' })
  end):next(function(value)
    if not value or value == self.filters.value then
      return false
    end
    self.filters:parse(value)
    return self:redo('filter', true)
  end)
end

---@param opts table
function Agenda:_remote_edit(opts)
  opts = opts or {}
  local action = opts.action
  if not action then
    return
  end
  local getter = opts.getter
    or function()
      local headline, agenda_line, view = self:_get_headline()
      if not headline then
        return
      end
      return headline, agenda_line, view
    end
  local headline, agenda_line, view = getter()
  if not headline then
    return
  end
  local old_range = headline:get_range()

  local update = headline.file:update(function(_)
    vim.fn.cursor({ headline:get_range().start_line, 1 })
    return Promise.resolve(require('orgmode').action(action)):next(function()
      return self.files:get_closest_headline_or_nil()
    end)
  end)

  update:next(function(updated_headline)
    ---@cast updated_headline OrgHeadline
    if opts.redo then
      return self:redo('remote_edit', true)
    end
    if not opts.update_in_place or not updated_headline then
      return
    end
    local line_range_same = updated_headline:get_range():is_same_line_range(old_range)

    local update_item_inline = function()
      if not agenda_line or not view then
        return
      end
      view:rerender_agenda_line(agenda_line, updated_headline)
      return self:_show_marks()
    end

    if line_range_same then
      return update_item_inline()
    end

    return self:redo('remote_edit', true)
  end)
end

---@return OrgHeadline | nil
function Agenda:get_headline_at_cursor()
  local line_nr = vim.fn.line('.')

  for _, view in ipairs(self.views) do
    local agenda_line = view:get_line(line_nr)
    if agenda_line and agenda_line.headline then
      return agenda_line.headline
    end
  end
end

function Agenda:open_at_point()
  local link = OrgHyperlink.from_extmarks_at_cursor()

  if link then
    return self.links:follow(link.url:to_string())
  end

  utils.echo_error('No link found under cursor')
end

function Agenda:quit()
  self:_remember()
  vim.api.nvim_win_close(0, true)
end

function Agenda:_call_view(method, ...)
  local executed = false
  for _, view in ipairs(self.views) do
    if view[method] and view.view:is_in_range() then
      view[method](view, ...)
      executed = true
    end
  end

  return executed
end

function Agenda:_call_view_async(method, ...)
  local args = { ... }
  return Promise.map(function(view)
    if view[method] and view.view:is_in_range() then
      return view[method](view, unpack(args))
    end
  end, self.views):next(function(views)
    for _, view in ipairs(views) do
      if view then
        return true
      end
    end
    return false
  end)
end

function Agenda:_call_all_views(method, ...)
  local executed = false
  for _, view in ipairs(self.views) do
    if view[method] then
      view[method](view, ...)
      executed = true
    end
  end

  return executed
end

function Agenda:_call_view_and_render(method, ...)
  local executed = self:_call_view(method, ...)
  if executed then
    return self:render()
  end
end

return Agenda
