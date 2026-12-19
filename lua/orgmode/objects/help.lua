local utils = require('orgmode.utils')
local config = require('orgmode.config')

local Help = {
  buf = nil,
  win = nil,
}

function Help.show(type)
  local content = Help.prepare_content(type)
  local longest = utils.reduce(content, function(acc, item)
    return math.max(acc, item:len())
  end, 0)

  local window_opts = {
    relative = 'editor',
    width = math.min(longest + 2, vim.o.columns - 2),
    height = math.min(#content + 1, vim.o.lines - 2),
    anchor = 'NW',
    style = 'minimal',
    border = config.win_border,
    row = 5,
    col = vim.o.columns / 4,
  }

  window_opts.row = (vim.o.lines - window_opts.height) / 2
  window_opts.col = (vim.o.columns - window_opts.width) / 2

  Help.buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(Help.buf, 'orghelp')
  vim.api.nvim_set_option_value('filetype', 'orghelp', { buf = Help.buf })
  vim.api.nvim_set_option_value('bufhidden', 'wipe', { buf = Help.buf })
  Help.win = vim.api.nvim_open_win(Help.buf, true, window_opts)

  vim.api.nvim_buf_set_lines(Help.buf, 0, -1, true, content)

  vim.api.nvim_set_option_value('winhl', 'Normal:Normal', { win = Help.win })
  vim.api.nvim_set_option_value('wrap', false, { win = Help.win })
  vim.api.nvim_set_option_value('conceallevel', 3, { win = Help.win })
  vim.api.nvim_set_option_value('concealcursor', 'nvic', { win = Help.win })
  vim.api.nvim_set_option_value('modifiable', false, { buf = Help.buf })
  vim.api.nvim_buf_set_var(Help.buf, 'indent_blankline_enabled', false)

  vim.keymap.set('n', 'q', ':call nvim_win_close(win_getid(), v:true)<CR>', { buffer = Help.buf, silent = true })
  vim.keymap.set('n', '<Esc>', ':call nvim_win_close(win_getid(), v:true)<CR>', { buffer = Help.buf, silent = true })

  local org_help_augroup = vim.api.nvim_create_augroup('org_help', { clear = true })
  vim.api.nvim_create_autocmd('BufWipeout', {
    buffer = Help.buf,
    group = org_help_augroup,
    callback = function()
      require('orgmode.objects.help').dispose()
    end,
  })
end

function Help.dispose()
  Help.win = nil
  Help.buf = nil
end

-- The help window lists every mapping, grouped by what it is for. A mapping
-- that is not placed in a section below is listed under "Other", so nothing
-- is left out when a mapping is added.
local layout = {
  org = {
    { 'Entry', {
      'org_todo', 'org_todo_prev', 'org_set_tags_command', 'org_priority', 'org_priority_up', 'org_priority_down',
      'org_add_note', 'org_refile', 'org_refile_copy', 'org_archive_subtree', 'org_toggle_archive_tag', 'org_toggle_ordered_property', 'org_set_effort',
      'org_set_property', 'org_delete_property', 'org_attach',
    } },
    { 'Dates', {
      'org_schedule', 'org_deadline', 'org_time_stamp', 'org_time_stamp_inactive', 'org_change_date',
      'org_toggle_timestamp_type', 'org_timestamp_up_day', 'org_timestamp_down_day', 'org_timestamp_up',
      'org_timestamp_down',
    } },
    { 'Headings and lists', {
      'org_meta_return', 'org_insert_heading_respect_content', 'org_insert_todo_heading',
      'org_insert_todo_heading_respect_content', 'org_toggle_heading', 'org_do_promote', 'org_do_demote',
      'org_promote_subtree', 'org_demote_subtree', 'org_move_subtree_up', 'org_move_subtree_down',
      'org_toggle_checkbox', 'org_cycle_list_bullet', 'org_sort', 'org_insert_inline_task',
      'org_toggle_item', 'org_toggle_checkbox_presence', 'org_update_cookies', 'org_insert_block', 'org_footnote_new',
    } },
    { 'Subtrees', {
      'org_copy_subtree', 'org_cut_subtree', 'org_paste_subtree', 'org_paste_subtree_before',
      'org_paste_subtree_child',
    } },
    { 'Moving and folding', {
      'org_cycle', 'org_global_cycle', 'org_next_visible_heading', 'org_previous_visible_heading',
      'org_forward_heading_same_level', 'org_backward_heading_same_level', 'outline_up_heading',
      'org_sparse_tree', 'org_toggle_narrow_to_subtree', 'org_toggle_narrow_to_element', 'org_toggle_numbering', 'org_toggle_bullets', 'org_toggle_timestamp_overlays', 'org_toggle_pretty_entities', 'org_preview_link', 'org_toggle_inline_images', 'org_toggle_latex_preview', 'org_cite_insert', 'org_footnote_action', 'org_clock_resolve', 'org_archive_to_archive_sibling', 'org_encrypt_entry', 'org_decrypt_entry', 'org_feed_update_all', 'org_feed_goto_inbox',
    } },
    { 'Tables', {
      'org_table_move_column_left', 'org_table_move_column_right', 'org_table_move_row_up',
      'org_table_move_row_down', 'org_table_delete_column', 'org_table_insert_column',
      'org_table_delete_row', 'org_table_insert_row', 'org_table_insert_hline', 'org_table_create', 'org_table_import', 'org_table_export', 'org_table_plot', 'org_table_toggle_column_width', 'org_table_toggle_shrink',
      'org_table_recalculate', 'org_table_edit_formulas', 'org_table_column_formula', 'org_table_field_formula',
    } },
    { 'Links, source blocks, export', {
      'org_open_at_point', 'org_insert_link', 'org_store_link', 'org_edit_special', 'org_babel_tangle', 'org_export', 'org_beamer_select_environment',
    } },
    { 'Clock', { 'org_clock_in', 'org_clock_in_last', 'org_clock_select', 'org_clock_goto_select', 'org_clock_out', 'org_clock_cancel', 'org_clock_goto', 'org_clock_report' } },
    { 'Timer', {
      'org_timer_start', 'org_timer_insert', 'org_timer_item', 'org_timer_pause_or_continue', 'org_timer_stop',
      'org_timer_set_timer',
    } },
    { 'Source blocks', {
      'org_babel_execute_async', 'org_babel_cancel',
      'org_babel_execute', 'org_babel_execute_buffer', 'org_babel_execute_subtree', 'org_babel_remove_result',
      'org_babel_remove_all_results', 'org_babel_next_block', 'org_babel_previous_block', 'org_babel_goto_named',
      'org_babel_goto_result', 'org_babel_expand', 'org_babel_kill_sessions',
    } },
    { 'Columns and dynamic blocks', {
      'org_columns', 'org_columns_global', 'org_columns_insert_dblock', 'org_dblock_update', 'org_dblock_update_all',
    } },
    { 'Google Calendar and files', {
      'org_gcal_push', 'org_gcal_push_dry', 'org_gcal_fetch', 'org_gcal_delete', 'org_gcal_login', 'org_conflicts',
    } },
    { 'Help', { 'org_show_help' } },
  },
  agenda = {
    { 'View', {
      'org_agenda_later', 'org_agenda_earlier', 'org_agenda_goto_today', 'org_agenda_goto_date',
      'org_agenda_day_view', 'org_agenda_week_view', 'org_agenda_month_view', 'org_agenda_year_view',
      'org_agenda_additional', 'org_agenda_limit', 'org_agenda_filter', 'org_agenda_clockreport_mode', 'org_agenda_log_mode', 'org_agenda_clock_check', 'org_agenda_follow_mode', 'org_agenda_toggle_inactive_timestamps', 'org_agenda_columns', 'org_agenda_entry_text_mode', 'org_agenda_write', 'org_agenda_toggle_habits', 'org_agenda_redo', 'org_agenda_quit',
    } },
    { 'Entry at the cursor', {
      'org_agenda_switch_to', 'org_agenda_goto', 'org_agenda_show', 'org_agenda_preview', 'org_agenda_open_at_point',
      'org_agenda_todo', 'org_agenda_set_tags', 'org_agenda_priority', 'org_agenda_priority_up',
      'org_agenda_priority_down', 'org_agenda_add_note', 'org_agenda_schedule', 'org_agenda_deadline',
      'org_agenda_date_later', 'org_agenda_date_earlier',
      'org_agenda_refile', 'org_agenda_refile_copy', 'org_agenda_archive', 'org_agenda_kill', 'org_agenda_drag_line_up', 'org_agenda_drag_line_down', 'org_agenda_toggle_archive_tag', 'org_agenda_set_effort',
      'org_agenda_set_property', 'org_agenda_delete_property',
    } },
    { 'Several entries at once', {
      'org_agenda_bulk_mark_all', 'org_agenda_bulk_mark_matching', 'org_agenda_bulk_mark', 'org_agenda_bulk_unmark', 'org_agenda_bulk_unmark_all', 'org_agenda_bulk_action',
    } },
    { 'Clock', {
      'org_agenda_clock_in', 'org_agenda_clock_out', 'org_agenda_clock_cancel', 'org_agenda_clock_goto',
    } },
    { 'Google Calendar and files', {
      'org_agenda_gcal_push', 'org_agenda_gcal_push_dry', 'org_agenda_gcal_fetch', 'org_agenda_gcal_delete', 'org_agenda_gcal_login',
      'org_agenda_conflicts', 'org_agenda_save_all',
    } },
    { 'Help', { 'org_agenda_show_help' } },
  },
}

-- Shown at the end of the org and agenda help: what has no key.
local commands = {
  { ':OrgplusGcalPush force', 'Google Calendar: push, overwriting changes made on Google' },
  { ':OrgplusGcalFetch dry', 'Google Calendar: show what a fetch would change' },
  { ':OrgplusGcalFetch full', 'Google Calendar: refresh the entire fetch window' },
  { ':OrgplusGcalDelete force', 'Google Calendar: delete even if the event changed on Google' },
  { ':help org', 'The manual' },
}

---@param keys string | string[] | boolean | nil
---@param entry OrgMapEntry
---@return string | nil
local function format_keys(keys, entry)
  if not keys then
    return nil
  end
  local visible = {}
  for _, key in ipairs(type(keys) == 'table' and keys or { keys }) do
    local lhs = key:gsub('<prefix>', function() return config.mappings.prefix end)
    local map = not entry.opts.buffer and vim.fn.maparg(lhs, 'n', false, true)
    if not map or vim.tbl_isempty(map) or map.rhs == entry.handler then
      table.insert(visible, lhs)
    end
  end
  return #visible > 0 and table.concat(visible, ', ') or nil
end

---@param category string
---@param names string[]
---@return { keys: string, description: string }[]
local function rows_for(category, names)
  if config.mappings.disable_all then return {} end
  local definitions = require('orgmode.config.mappings')[category]
  local rows = {}
  for _, name in ipairs(names) do
    local entry = definitions[name]
    if entry and entry.help_desc and entry:available() then
      local keys = format_keys(config.mappings[category][name], entry)
      if keys then
        table.insert(rows, { keys = keys, description = entry.help_desc })
      end
    end
  end
  return rows
end

--- Names of the mappings of a category that have a help text, sorted.
local function documented(category)
  local names = {}
  for name, mapping in pairs(require('orgmode.config.mappings')[category]) do
    if mapping.help_desc then
      table.insert(names, name)
    end
  end
  table.sort(names)
  return names
end

--- The sections of the help for a kind of buffer, in display order.
---@param buffer_type string
---@return { title: string, rows: { keys: string, description: string }[] }[]
function Help.sections(buffer_type)
  local sections = {}
  local function add(title, rows)
    if #rows > 0 then
      table.insert(sections, { title = title, rows = rows })
    end
  end
  local function add_category(category, title)
    if not layout[category] then
      return add(title, rows_for(category, documented(category)))
    end
    local placed = {}
    for _, section in ipairs(layout[category]) do
      for _, name in ipairs(section[2]) do
        placed[name] = true
      end
    end
    local other = vim.tbl_filter(function(name)
      return not placed[name]
    end, documented(category))
    for _, section in ipairs(layout[category]) do
      if section[1] == 'Help' then
        add('Other', rows_for(category, other))
      end
      local title = section[1]
      if title == 'Google Calendar and files' and vim.fn.exists(':OrgplusGcalPush') ~= 2 then
        title = 'Files'
      end
      add(title, rows_for(category, section[2]))
    end
  end

  if buffer_type == 'org' or buffer_type == 'agenda' then
    add('Anywhere', rows_for('global', { 'org_agenda', 'org_capture' }))
    add_category(buffer_type)
    if buffer_type == 'org' then
      add_category('text_objects', 'Text objects')
    end
    local command_rows = {}
    for _, command in ipairs(commands) do
      if vim.fn.exists(command[1]:match('^%S+')) == 2 then
        table.insert(command_rows, { keys = command[1], description = command[2] })
      end
    end
    add('Commands without a key', command_rows)
  else
    local titles = { capture = 'Capture', note = 'Note', edit_src = 'Edit src' }
    add_category(buffer_type, titles[buffer_type])
    if buffer_type == 'capture' or buffer_type == 'note' then
      add_category('org')
      add_category('text_objects', 'Text objects')
    end
  end
  return sections
end

---@return string[]
function Help.prepare_content(buffer_type)
  local titles = { org = 'Org', capture = 'Capture + Org', note = 'Note + Org', agenda = 'Agenda', edit_src = 'Edit src' }
  local sections = Help.sections(buffer_type)
  local width = #'<Esc>, q'
  for _, section in ipairs(sections) do
    for _, row in ipairs(section.rows) do
      width = math.max(width, vim.fn.strdisplaywidth(row.keys))
    end
  end
  local format = '  `%-' .. width .. 's` - %s'

  local content = {}
  for _, section in ipairs(sections) do
    table.insert(content, ('  __%s__'):format(section.title))
    for _, row in ipairs(section.rows) do
      table.insert(content, format:format(row.keys, row.description))
    end
    table.insert(content, '')
  end
  table.insert(content, format:format('<Esc>, q', 'Close this help'))

  local scroll_more_text = ''
  if #content > vim.o.lines - 2 then
    scroll_more_text = ' (Scroll down for more)'
  end

  return vim.list_extend({
    string.format(' **Keys - %s:%s**', titles[buffer_type], scroll_more_text),
    '',
  }, content)
end

return Help
