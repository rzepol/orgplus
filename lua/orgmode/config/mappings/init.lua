local m = require('orgmode.config.mappings.map_entry')

return {
  global = {
    org_agenda = m.action('agenda.prompt', { opts = { buffer = false, desc = 'org agenda', help_desc = 'Open the agenda menu' } }),
    org_capture = m.action('capture.prompt', { modes = { 'n', 'x' }, opts = { buffer = false, desc = 'org capture', help_desc = 'Capture a new entry' } }),
  },
  agenda = {
    org_agenda_later = m.action(
      'agenda.advance_span',
      { args = { 1 }, opts = { desc = 'org next agenda span', help_desc = 'Go forward one span' } }
    ),
    org_agenda_earlier = m.action(
      'agenda.advance_span',
      { args = { -1 }, opts = { desc = 'org prev agenda span', help_desc = 'Go backward one span' } }
    ),
    org_agenda_goto_today = m.action(
      'agenda.reset',
      { opts = { desc = 'org goto today', help_desc = "Go to today's span" } }
    ),
    org_agenda_day_view = m.action(
      'agenda.change_span',
      { args = { 'day' }, opts = { desc = 'org day view', help_desc = 'Show day view' } }
    ),
    org_agenda_week_view = m.action(
      'agenda.change_span',
      { args = { 'week' }, opts = { desc = 'org week view', help_desc = 'Show week view' } }
    ),
    org_agenda_month_view = m.action(
      'agenda.change_span',
      { args = { 'month' }, opts = { desc = 'org month view', help_desc = 'Show month view' } }
    ),
    org_agenda_year_view = m.action(
      'agenda.change_span',
      { args = { 'year' }, opts = { desc = 'org year view', help_desc = 'Show year view' } }
    ),
    org_agenda_quit = m.action('agenda.quit', { opts = { desc = 'org close agenda', help_desc = 'Close agenda' } }),
    org_agenda_switch_to = m.action(
      'agenda.switch_to_item',
      { opts = { desc = 'org open agenda item (same buffer)', help_desc = 'Open in current window' } }
    ),
    org_agenda_goto = m.action(
      'agenda.goto_item',
      { opts = { desc = 'org open agenda item (split buffer)', help_desc = 'Open in another window' } }
    ),
    org_agenda_goto_date = m.action(
      'agenda.goto_date',
      { opts = { desc = 'org goto date', help_desc = 'Jump to specific date' } }
    ),
    org_agenda_redo = m.action(
      'agenda.redo',
      { args = { 'mapping' }, opts = { desc = 'org redo', help_desc = 'Reload org files and redraw' } }
    ),
    org_agenda_todo = m.action(
      'agenda.change_todo_state',
      { opts = { desc = 'org cycle todo state', help_desc = 'Change TODO state of an item' } }
    ),
    org_agenda_clock_in = m.action(
      'agenda.clock_in',
      { opts = { desc = 'org clock in', help_desc = 'Clock in item under cursor' } }
    ),
    org_agenda_clock_out = m.action(
      'agenda.clock_out',
      { opts = { desc = 'org clock out', help_desc = 'Clock out currently active clocked item' } }
    ),
    org_agenda_clock_cancel = m.action(
      'agenda.clock_cancel',
      { opts = { desc = 'org clock cancel', help_desc = 'Cancel clocking on currently active clocked item' } }
    ),
    org_agenda_set_effort = m.action(
      'agenda.set_effort',
      { opts = { desc = 'org set effort', help_desc = 'Set effort estimate for item under cursor' } }
    ),
    org_agenda_set_property = m.action(
      'agenda.set_property',
      { opts = { desc = 'org set property', help_desc = 'Set a property of the entry' } }
    ),
    org_agenda_delete_property = m.action(
      'agenda.delete_property',
      { opts = { desc = 'org delete property', help_desc = 'Delete a property of the entry' } }
    ),
    org_agenda_clock_goto = m.action(
      'clock.org_clock_goto',
      { opts = { desc = 'org goto active clock item', help_desc = 'Jump to currently active clock item' } }
    ),
    org_agenda_clockreport_mode = m.action(
      'agenda.toggle_clock_report',
      { opts = { desc = 'org clockreport mode', help_desc = 'Toggle clock report for current agenda time range' } }
    ),
    org_agenda_clock_check = m.action('agenda.toggle_clock_check', {
      opts = { desc = 'org clock checks', help_desc = 'Check for gaps, overlaps and unusual clock durations' },
    }),
    org_agenda_log_mode = m.action(
      'agenda.toggle_log_mode',
      { opts = { desc = 'org log mode', help_desc = 'Toggle log mode: what was closed and clocked each day' } }
    ),
    org_agenda_write = m.action(
      'agenda.write',
      { opts = { desc = 'org write agenda', help_desc = 'Write the agenda as text, HTML, Org, iCalendar, PDF or PostScript' } }
    ),
    org_agenda_entry_text_mode = m.action(
      'agenda.toggle_entry_text',
      { opts = { desc = 'org entry text mode', help_desc = 'Toggle entry text mode: the first lines of each entry below its line' } }
    ),
    org_agenda_columns = m.action('agenda.columns', {
      opts = { desc = 'org agenda columns', help_desc = 'Show the listed entries in columns' },
    }),
    org_agenda_toggle_inactive_timestamps = m.action('agenda.toggle_inactive_timestamps', {
      opts = { desc = 'org agenda inactive timestamps', help_desc = 'List inactive timestamps too, or leave them out' },
    }),
    org_agenda_follow_mode = m.action(
      'agenda.toggle_follow_mode',
      { opts = { desc = 'org follow mode', help_desc = 'Toggle follow mode: the other window shows the entry of the cursor line' } }
    ),
    org_agenda_show = m.action(
      'agenda.show_item',
      { opts = { desc = 'org show entry', help_desc = 'Show the entry in the other window, staying in the agenda' } }
    ),
    org_agenda_toggle_habits = m.action(
      'agenda.toggle_habits',
      { opts = { desc = 'org toggle habits', help_desc = 'Show or hide habits' } }
    ),
    org_agenda_bulk_mark_all = m.action('agenda.bulk_mark_all', {
      opts = { desc = 'org mark all visible entries', help_desc = 'Mark all visible entries' },
    }),
    org_agenda_bulk_mark_matching = m.action('agenda.bulk_mark_matching', {
      opts = { desc = 'org mark entries matching a vim regular expression', help_desc = 'Mark entries matching a Vim regular expression' },
    }),
    org_agenda_bulk_mark = m.action('agenda.bulk_mark', {
      modes = { 'n', 'x' },
      opts = { desc = 'org mark for bulk action', help_desc = 'Mark the entry (or the selected lines) for a bulk action' },
    }),
    org_agenda_bulk_unmark = m.action('agenda.bulk_unmark', {
      modes = { 'n', 'x' },
      opts = { desc = 'org unmark', help_desc = 'Remove the mark of the entry (or of the selected lines)' },
    }),
    org_agenda_bulk_unmark_all = m.action(
      'agenda.bulk_unmark_all',
      { opts = { desc = 'org unmark all', help_desc = 'Remove all marks' } }
    ),
    org_agenda_date_later = m.action('agenda.date_later', {
      opts = { desc = 'org date later', help_desc = 'Move the date of the entry a day later (with a count: days)' },
    }),
    org_agenda_date_earlier = m.action('agenda.date_earlier', {
      opts = { desc = 'org date earlier', help_desc = 'Move the date of the entry a day earlier' },
    }),
    org_agenda_bulk_action = m.action('agenda.bulk_action', {
      opts = {
        desc = 'org bulk action',
        help_desc = 'Act on all marked entries: $ archive, t todo, + - tag, s schedule, d deadline, r refile',
      },
    }),
    org_agenda_priority = m.action(
      'agenda.set_priority',
      { opts = { desc = 'org set priority', help_desc = 'Set priority for current item' } }
    ),
    org_agenda_priority_up = m.action(
      'agenda.priority_up',
      { opts = { desc = 'org increase priority', help_desc = 'Increase priority for current item' } }
    ),
    org_agenda_priority_down = m.action(
      'agenda.priority_down',
      { opts = { desc = 'org decrease priority', help_desc = 'Decrease priority for current item' } }
    ),
    org_agenda_drag_line_up = m.action('agenda.drag_line_up', {
      opts = { desc = 'org drag line up', help_desc = 'Move the line up in the view' },
    }),
    org_agenda_drag_line_down = m.action('agenda.drag_line_down', {
      opts = { desc = 'org drag line down', help_desc = 'Move the line down in the view' },
    }),
    org_agenda_kill = m.action(
      'agenda.kill',
      { opts = { desc = 'org delete entry', help_desc = 'Delete the entry from its file, after asking' } }
    ),
    org_agenda_archive = m.action(
      'agenda.archive',
      { opts = { desc = 'org archive subtree', help_desc = 'Archive headline to archive file' } }
    ),
    org_agenda_toggle_archive_tag = m.action(
      'agenda.toggle_archive_tag',
      { opts = { desc = 'org toggle archive tag', help_desc = 'Toggle "ARCHIVE" tag on current headline' } }
    ),
    org_agenda_set_tags = m.action(
      'agenda.set_tags',
      { opts = { desc = 'org set tags', help_desc = 'Change tags of current headline' } }
    ),
    org_agenda_deadline = m.action(
      'agenda.set_deadline',
      { opts = { desc = 'org deadline', help_desc = 'Insert/Update deadline date on current headline' } }
    ),
    org_agenda_schedule = m.action(
      'agenda.set_schedule',
      { opts = { desc = 'org schedule', help_desc = 'Insert/Update scheduled date on current headline' } }
    ),
    org_agenda_additional = m.action('agenda.open_additional', {
      opts = { desc = 'org open another independent agenda', help_desc = 'Open another independent agenda' },
    }),
    org_agenda_limit = m.action('agenda.limit', {
      opts = { desc = 'org limit entries per day or list', help_desc = 'Limit entries per day or list' },
    }),
    org_agenda_filter = m.action('agenda.filter', {
      opts = {
        desc = 'org filter',
        help_desc = 'Open prompt that allows filtering by category, tags and title(vim regex)',
      },
    }),
    org_agenda_open_at_point = m.action(
      'agenda.open_at_point',
      { opts = { desc = 'org open', help_desc = 'Open hyperlink under cursor' } }
    ),
    org_agenda_refile = m.action('agenda.refile', {
      opts = {
        desc = 'org refile',
        help_desc = 'Refile headline to specific destination',
      },
    }),
    org_agenda_refile_copy = m.action('agenda.refile_copy', {
      opts = {
        desc = 'org refile copy',
        help_desc = 'Copy headline to a destination; the original stays',
      },
    }),
    org_agenda_preview = m.action('agenda.preview_item', {
      opts = {
        desc = 'org preview',
        help_desc = 'Preview agenda item in floating window',
      },
    }),
    org_agenda_add_note = m.action(
      'agenda.add_note',
      { opts = { desc = 'org add note', help_desc = 'Add a note to the current headline' } }
    ),
    org_agenda_show_help = m.action(
      'org_mappings.show_help',
      { args = { 'agenda' }, opts = { desc = 'org show help', help_desc = 'Show this help' } }
    ),
    org_agenda_save_all = m.custom([[<Cmd>lua require('orgmode.files.disk').agenda_save_all()<CR>]], {
      opts = { desc = 'org save all org files', help_desc = 'Save all org files' },
    }),
    org_agenda_gcal_push = m.command('OrgplusGcalPush', {
      opts = { desc = 'org push to Google Calendar', help_desc = 'Google Calendar: create or update the event of this entry' },
    }),
    org_agenda_gcal_push_dry = m.command('OrgplusGcalPush dry', {
      opts = { desc = 'org Google Calendar dry run', help_desc = 'Google Calendar: show what a push would send' },
    }),
    org_agenda_gcal_fetch = m.command('OrgplusGcalFetch', {
      opts = { desc = 'org fetch from Google Calendar', help_desc = 'Google Calendar: fetch new and changed events into the org files' },
    }),
    org_agenda_gcal_delete = m.command('OrgplusGcalDelete', {
      opts = { desc = 'org delete from Google Calendar', help_desc = 'Google Calendar: delete the event of this entry' },
    }),
    org_agenda_gcal_login = m.command('OrgplusGcalLogin', {
      opts = { desc = 'org Google Calendar login', help_desc = 'Google Calendar: log in (one time)' },
    }),
    org_agenda_conflicts = m.command('OrgplusConflicts', {
      opts = { desc = 'org list sync conflicts', help_desc = 'List Syncthing conflict copies of org files' },
    }),
  },
  capture = {
    org_capture_finalize = m.action(
      'capture.refile',
      { opts = { desc = 'org finalize', help_desc = 'Save to default notes file and close the window' } }
    ),
    org_capture_refile = m.action(
      'capture.refile_to_destination',
      { opts = { desc = 'org refile', help_desc = 'Save to specific destination' } }
    ),
    org_capture_kill = m.action('capture.kill', { opts = { desc = 'org kill', help_desc = 'Close without saving' } }),
    org_capture_show_help = m.action(
      'org_mappings.show_help',
      { args = { 'capture' }, opts = { desc = 'org show help', help_desc = 'Show this help' } }
    ),
  },
  note = {
    org_note_finalize = m.action(
      'capture.closing_note.finish',
      { opts = { desc = 'org finalize note', help_desc = 'Save note and close the window' } }
    ),
    org_note_kill = m.action(
      'capture.closing_note.kill',
      { opts = { desc = 'org kill note', help_desc = 'Close without saving' } }
    ),
  },
  org = {
    org_refile = m.action(
      'capture.refile_headline_to_destination',
      { opts = { desc = 'org refile', help_desc = 'Refile headline to specific destination' } }
    ),
    org_refile_copy = m.action(
      'capture.copy_headline_to_destination',
      { opts = { desc = 'org refile copy', help_desc = 'Copy headline to a destination; the original stays' } }
    ),
    org_timestamp_up_day = m.action(
      'org_mappings.timestamp_up_day',
      { opts = { desc = 'org increase timestamp (day)', help_desc = 'Increase timestamp by one day' } }
    ),
    org_timestamp_down_day = m.action(
      'org_mappings.timestamp_down_day',
      { opts = { desc = 'org decrease timestamp (day)', help_desc = 'Decrease timestamp by one day' } }
    ),
    org_timestamp_up = m.action('org_mappings.timestamp_up', {
      opts = {
        desc = 'org increase timestamp',
        help_desc = 'Increase date part under cursor (year/month/day/hour/minute/repeater/active|inactive)',
      },
    }),
    org_timestamp_down = m.action('org_mappings.timestamp_down', {
      opts = {
        desc = 'org decrease timestamp',
        help_desc = 'Decrease date part under cursor (year/month/day/hour/minute/repeater/active|inactive)',
      },
    }),
    org_change_date = m.action(
      'org_mappings.change_date',
      { opts = { desc = 'org change date', help_desc = 'Change date under cursor via calendar popup' } }
    ),
    org_todo = m.action(
      'org_mappings.todo_next_state',
      { opts = { desc = 'org next todo state', help_desc = 'Forward change TODO state of current headline' } }
    ),
    org_todo_prev = m.action(
      'org_mappings.todo_prev_state',
      { opts = { desc = 'org prev todo state', help_desc = 'Backward change TODO state of current headline' } }
    ),
    org_priority = m.action(
      'org_mappings.set_priority',
      { opts = { desc = 'org cycle priority', help_desc = 'Change the priority of the current headline' } }
    ),
    org_priority_up = m.action(
      'org_mappings.priority_up',
      { opts = { desc = 'org increase priority', help_desc = 'Increase priority of headline' } }
    ),
    org_priority_down = m.action(
      'org_mappings.priority_down',
      { opts = { desc = 'org decrease priority', help_desc = 'Decrease priority of headline' } }
    ),
    org_toggle_checkbox = m.action(
      'org_mappings.toggle_checkbox',
      { opts = { desc = 'org toggle checkbox', help_desc = 'Toggle checkbox' } }
    ),
    org_toggle_heading = m.action(
      'org_mappings.toggle_heading',
      { opts = { desc = 'org toggle headline', help_desc = 'Toggle current line to headline and vice versa' } }
    ),
    org_open_at_point = m.action(
      'org_mappings.open_at_point',
      { opts = { desc = 'org open', help_desc = 'Open hyperlink or date under cursor' } }
    ),
    org_edit_special = m.action(
      'org_mappings.edit_special',
      { opts = { desc = 'org edit special', help_desc = 'Edit the source block under the cursor in another buffer' } }
    ),
    org_add_note = m.action(
      'org_mappings.add_note',
      { opts = { desc = 'org add note', help_desc = 'Add a note to the current headline' } }
    ),
    org_cycle = m.action('org_mappings.cycle', { opts = { desc = 'org toggle fold', help_desc = 'Toggle folding' } }),
    org_global_cycle = m.action(
      'org_mappings.global_cycle',
      { opts = { desc = 'org toggle fold (whole file)', help_desc = 'Toggle folding (whole file)' } }
    ),
    org_archive_subtree = m.action(
      'org_mappings.archive',
      { opts = { desc = 'org archive subtree', help_desc = 'Archive subtree to archive file' } }
    ),
    org_set_tags_command = m.action(
      'org_mappings.set_tags',
      { opts = { desc = 'org set tags', help_desc = 'Change tags of current headline' } }
    ),
    org_toggle_archive_tag = m.action(
      'org_mappings.toggle_archive_tag',
      { opts = { desc = 'org toggle archive tag', help_desc = 'Toggle "ARCHIVE" tag on current headline' } }
    ),
    org_toggle_ordered_property = m.action(
      'org_mappings.toggle_ordered_property',
      { opts = { desc = 'org toggle ordered', help_desc = 'Toggle the ORDERED property: children must be done in sequence' } }
    ),
    org_do_promote = m.action(
      'org_mappings.do_promote',
      { opts = { desc = 'org promote headline', help_desc = 'Promote headline' } }
    ),
    org_do_demote = m.action(
      'org_mappings.do_demote',
      { opts = { desc = 'org demote headline', help_desc = 'Demote headline' } }
    ),
    org_promote_subtree = m.action(
      'org_mappings.do_promote',
      { args = { true }, opts = { desc = 'org promote subtree', help_desc = 'Promote whole subtree' } }
    ),
    org_demote_subtree = m.action(
      'org_mappings.do_demote',
      { args = { true }, opts = { desc = 'org demote subtree', help_desc = 'Demote whole subtree' } }
    ),
    org_meta_return = m.action(
      'org_mappings.meta_return',
      { opts = { desc = 'org meta return', help_desc = 'Add headline, list item or checkbox (context aware)' } }
    ),
    org_insert_heading_respect_content = m.action('org_mappings.insert_heading_respect_content', {
      opts = { desc = 'org insert headline (respect content)', help_desc = 'Add new headline after current subtree' },
    }),
    org_insert_todo_heading = m.action(
      'org_mappings.insert_todo_heading',
      { opts = { desc = 'org insert todo', help_desc = 'Add new TODO headline on line right after current line' } }
    ),
    org_insert_todo_heading_respect_content = m.action('org_mappings.insert_todo_heading_respect_content', {
      opts = { desc = 'org insert todo (respect content)', help_desc = 'Add new TODO headline after current subtree' },
    }),
    org_move_subtree_up = m.action(
      'org_mappings.move_subtree_up',
      { opts = { desc = 'org move subtree up', help_desc = 'Move subtree up' } }
    ),
    org_move_subtree_down = m.action(
      'org_mappings.move_subtree_down',
      { opts = { desc = 'org move subtree down', help_desc = 'Move subtree down' } }
    ),
    org_beamer_select_environment = m.custom([[<Cmd>lua require('orgmode.export.beamer').select_environment()<CR>]], {
      opts = { desc = 'org select Beamer environment', help_desc = 'Choose the Beamer environment of this entry' },
    }),
    org_export = m.action('org_mappings.export', { modes = { 'n', 'x' }, opts = { desc = 'org export', help_desc = 'Open export options' } }),
    org_return = m.action('org_mappings.org_return', { modes = { 'i' }, opts = { desc = 'org return' } }),
    org_next_visible_heading = m.action('org_mappings.next_visible_heading', {
      modes = { 'n', 'x' },
      opts = { desc = 'org next visible headline', help_desc = 'Go to next headline (any level)' },
    }),
    org_previous_visible_heading = m.action('org_mappings.previous_visible_heading', {
      modes = { 'n', 'x' },
      opts = { desc = 'org prev visible headline', help_desc = 'Go to previous headline (any level)' },
    }),
    org_forward_heading_same_level = m.action(
      'org_mappings.forward_heading_same_level',
      { opts = { desc = 'org next headline (same level)', help_desc = 'Go to next headline at the same level' } }
    ),
    org_backward_heading_same_level = m.action(
      'org_mappings.backward_heading_same_level',
      { opts = { desc = 'org prev headline (same level)', help_desc = 'Go to previous headline at the same level' } }
    ),
    outline_up_heading = m.action(
      'org_mappings.outline_up_heading',
      { opts = { desc = 'org goto parent headline', help_desc = 'Go to parent headline' } }
    ),
    org_deadline = m.action(
      'org_mappings.org_deadline',
      { opts = { desc = 'org deadline', help_desc = 'Insert/Update deadline date' } }
    ),
    org_schedule = m.action(
      'org_mappings.org_schedule',
      { opts = { desc = 'org schedule', help_desc = 'Insert/Update scheduled date' } }
    ),
    org_time_stamp = m.action(
      'org_mappings.org_time_stamp',
      { opts = { desc = 'org timestamp', help_desc = 'Insert date under cursor' } }
    ),
    org_time_stamp_inactive = m.action('org_mappings.org_time_stamp', {
      args = { true },
      opts = { desc = 'org timestamp (inactive)', help_desc = 'Insert/Update inactive date under cursor' },
    }),
    org_insert_link = m.action('org_mappings.insert_link', {
      modes = { 'n', 'x' },
      opts = {
        desc = 'org insert link',
        help_desc = 'Insert or Update a hyperlink under cursor. Visual selection used as description',
      },
    }),
    org_store_link = m.action(
      'org_mappings.store_link',
      { opts = { desc = 'org store link', help_desc = 'Store link to current headline' } }
    ),
    org_clock_in_last = m.action(
      'clock.org_clock_in_last',
      { opts = { desc = 'org clock in last', help_desc = 'Clock in to the entry clocked last' } }
    ),
    org_clock_select = m.action(
      'clock.org_clock_select',
      { opts = { desc = 'org clock select', help_desc = 'Clock in to one of the entries clocked recently' } }
    ),
    org_clock_goto_select = m.action('clock.org_clock_select', {
      args = { 'goto' },
      opts = { desc = 'org clock goto select', help_desc = 'Go to one of the entries clocked recently' },
    }),
    org_clock_in = m.action(
      'clock.org_clock_in',
      { opts = { desc = 'org clock in', help_desc = 'Clock in current headline' } }
    ),
    org_clock_out = m.action(
      'clock.org_clock_out',
      { opts = { desc = 'org clock out', help_desc = 'Clock out current headline' } }
    ),
    org_clock_cancel = m.action(
      'clock.org_clock_cancel',
      { opts = { desc = 'org clock cancel', help_desc = 'Cancel active clock on current headline' } }
    ),
    org_clock_goto = m.action(
      'clock.org_clock_goto',
      { opts = { desc = 'org clock goto', help_desc = 'Jump to currently clocked in headline' } }
    ),
    org_set_effort = m.action(
      'clock.org_set_effort',
      { opts = { desc = 'org set effort', help_desc = 'Set effort estimate on current headline' } }
    ),
    org_attach = m.custom([[<Cmd>lua require('orgmode.org.attach').dispatch()<CR>]], {
      opts = { desc = 'org attach', help_desc = 'Attachments of the entry: attach, open, delete a file' },
    }),
    org_set_property = m.action(
      'org_mappings.set_property',
      { opts = { desc = 'org set property', help_desc = 'Set a property of the entry' } }
    ),
    org_delete_property = m.action(
      'org_mappings.delete_property',
      { opts = { desc = 'org delete property', help_desc = 'Delete a property of the entry' } }
    ),
    org_show_help = m.action('org_mappings.show_help', {
      args = { 'org' },
      opts = { desc = 'org show help', help_desc = 'Show this help' },
    }),
    org_babel_tangle = m.action(
      'org_mappings.org_babel_tangle',
      { opts = { desc = 'org tangle', help_desc = 'Tangle current file' } }
    ),
    org_toggle_timestamp_type = m.action(
      'org_mappings.org_toggle_timestamp_type',
      { opts = { desc = 'org toggle timestamp type', help_desc = 'Toggle timestamp active/inactive type' } }
    ),
    org_gcal_push = m.command('OrgplusGcalPush', {
      opts = { desc = 'org push to Google Calendar', help_desc = 'Google Calendar: create or update the event of this entry' },
    }),
    org_gcal_push_dry = m.command('OrgplusGcalPush dry', {
      opts = { desc = 'org Google Calendar dry run', help_desc = 'Google Calendar: show what a push would send' },
    }),
    org_gcal_fetch = m.command('OrgplusGcalFetch', {
      opts = { desc = 'org fetch from Google Calendar', help_desc = 'Google Calendar: fetch new and changed events into the org files' },
    }),
    org_gcal_delete = m.command('OrgplusGcalDelete', {
      opts = { desc = 'org delete from Google Calendar', help_desc = 'Google Calendar: delete the event of this entry' },
    }),
    org_gcal_login = m.command('OrgplusGcalLogin', {
      opts = { desc = 'org Google Calendar login', help_desc = 'Google Calendar: log in (one time)' },
    }),
    org_conflicts = m.command('OrgplusConflicts', {
      opts = { desc = 'org list sync conflicts', help_desc = 'List Syncthing conflict copies of org files' },
    }),
    org_copy_subtree = m.custom([[<Cmd>lua require('orgmode.org.structure').copy_subtree()<CR>]], {
      opts = { desc = 'org copy subtree', help_desc = 'Copy the subtree (a count takes that many)' },
    }),
    org_cut_subtree = m.custom([[<Cmd>lua require('orgmode.org.structure').cut_subtree()<CR>]], {
      opts = { desc = 'org cut subtree', help_desc = 'Cut the subtree' },
    }),
    org_paste_subtree = m.custom([[<Cmd>lua require('orgmode.org.structure').paste_subtree('after')<CR>]], {
      opts = { desc = 'org paste subtree after', help_desc = 'Paste a subtree after this one, at its level' },
    }),
    org_paste_subtree_before = m.custom([[<Cmd>lua require('orgmode.org.structure').paste_subtree('before')<CR>]], {
      opts = { desc = 'org paste subtree before', help_desc = 'Paste a subtree before this entry, at its level' },
    }),
    org_paste_subtree_child = m.custom([[<Cmd>lua require('orgmode.org.structure').paste_subtree('child')<CR>]], {
      opts = { desc = 'org paste subtree as child', help_desc = 'Paste a subtree as a child of this entry' },
    }),
    org_sort = m.custom([[<Cmd>lua require('orgmode.org.structure').sort()<CR>]], {
      opts = { desc = 'org sort', help_desc = 'Sort the children of the entry, or the list or table rows at the cursor' },
    }),
    org_cycle_list_bullet = m.custom([[<Cmd>lua require('orgmode.org.structure').cycle_list_bullet()<CR>]], {
      opts = { desc = 'org cycle list bullet', help_desc = 'Change the bullet of the list: - + * 1. 1)' },
    }),
    org_columns = m.custom([[<Cmd>lua require('orgmode.org.structure').columns()<CR>]], {
      opts = { desc = 'org columns', help_desc = 'Column view of the entry at the cursor (of the file when before the first heading)' },
    }),
    org_columns_global = m.custom([[<Cmd>lua require('orgmode.org.structure').columns(true)<CR>]], {
      opts = { desc = 'org columns (file)', help_desc = 'Column view of the whole file' },
    }),
    org_columns_insert_dblock = m.custom([[<Cmd>lua require('orgmode.org.structure').columns_insert_dblock()<CR>]], {
      opts = { desc = 'org insert column view block', help_desc = 'Insert a column view table (dynamic block) after the cursor line' },
    }),
    org_dblock_update = m.custom([[<Cmd>lua require('orgmode.org.structure').dblock_update()<CR>]], {
      opts = { desc = 'org update dynamic block', help_desc = 'Write the dynamic block at the cursor again (clock table, column view)' },
    }),
    org_babel_execute = m.custom([[<Cmd>lua require('orgmode.babel').execute()<CR>]], {
      opts = { desc = 'org evaluate source block', help_desc = 'Evaluate the source block, call or inline code at the cursor' },
    }),
    org_babel_execute_async = m.custom([[<Cmd>lua require('orgmode.babel').execute(true)<CR>]], {
      opts = { desc = 'org evaluate asynchronously', help_desc = 'Run the block at the cursor in the background' },
    }),
    org_babel_cancel = m.custom([[<Cmd>lua require('orgmode.babel').cancel()<CR>]], {
      opts = { desc = 'org cancel evaluation', help_desc = 'Cancel background Babel jobs for this buffer' },
    }),
    org_babel_execute_buffer = m.custom([[<Cmd>lua require('orgmode.babel').execute_buffer()<CR>]], {
      opts = { desc = 'org evaluate buffer', help_desc = 'Evaluate every source block of the file' },
    }),
    org_babel_execute_subtree = m.custom([[<Cmd>lua require('orgmode.babel').execute_subtree()<CR>]], {
      opts = { desc = 'org evaluate subtree', help_desc = 'Evaluate every source block of the entry' },
    }),
    org_babel_remove_result = m.custom([[<Cmd>lua require('orgmode.babel').remove_result()<CR>]], {
      opts = { desc = 'org remove result', help_desc = 'Delete the result of the source block at the cursor' },
    }),
    org_babel_remove_all_results = m.custom([[<Cmd>lua require('orgmode.babel').remove_all_results()<CR>]], {
      opts = { desc = 'org remove all results', help_desc = 'Delete the results of every source block of the file' },
    }),
    org_babel_next_block = m.custom([[<Cmd>lua require('orgmode.babel').goto_block(1)<CR>]], {
      opts = { desc = 'org next source block', help_desc = 'Go to the next source block' },
    }),
    org_babel_previous_block = m.custom([[<Cmd>lua require('orgmode.babel').goto_block(-1)<CR>]], {
      opts = { desc = 'org previous source block', help_desc = 'Go to the previous source block' },
    }),
    org_babel_goto_named = m.custom([[<Cmd>lua require('orgmode.babel').goto_named()<CR>]], {
      opts = { desc = 'org go to named block', help_desc = 'Go to a source block by name' },
    }),
    org_babel_goto_result = m.custom([[<Cmd>lua require('orgmode.babel').goto_result()<CR>]], {
      opts = { desc = 'org go to result', help_desc = 'Go to the result of the source block at the cursor' },
    }),
    org_babel_kill_sessions = m.custom([[<Cmd>lua require('orgmode.babel').kill_sessions()<CR>]], {
      opts = { desc = 'org end sessions', help_desc = 'End the sessions of source blocks (:session)' },
    }),
    org_babel_expand = m.custom([[<Cmd>lua require('orgmode.babel').expand()<CR>]], {
      opts = { desc = 'org expand source block', help_desc = 'Show the block as it would run, noweb references filled in' },
    }),
    org_dblock_update_all = m.custom([[<Cmd>lua require('orgmode.org.structure').dblock_update_all()<CR>]], {
      opts = { desc = 'org update all dynamic blocks', help_desc = 'Write every dynamic block of the file again' },
    }),
    org_clock_report = m.custom([[<Cmd>lua require('orgmode.org.structure').clock_report()<CR>]], {
      opts = { desc = 'org clock report', help_desc = 'Insert a clock table for the entry or file, or update the one at the cursor' },
    }),
    org_footnote_new = m.custom([[<Cmd>lua require('orgmode.org.structure').footnote_new()<CR>]], {
      opts = { desc = 'org new footnote', help_desc = 'New footnote after the cursor; its definition goes under Footnotes' },
    }),
    org_toggle_item = m.custom([[<Cmd>lua require('orgmode.org.structure').toggle_item()<CR>]], {
      modes = { 'n', 'x' },
      opts = { desc = 'org toggle item', help_desc = 'Turn the line or the selected lines into list items, and back' },
    }),
    org_toggle_checkbox_presence = m.custom(
      [[<Cmd>lua require('orgmode.org.structure').toggle_checkbox_presence()<CR>]],
      {
        modes = { 'n', 'x' },
        opts = { desc = 'org add or remove checkbox', help_desc = 'Give the list items a checkbox [ ], or take it away' },
      }
    ),
    org_update_cookies = m.custom([[<Cmd>lua require('orgmode.org.structure').update_cookies()<CR>]], {
      opts = { desc = 'org update counters', help_desc = 'Count again for every heading with a counter [/] or [%]' },
    }),
    org_timer_start = m.custom(
      [[<Cmd>lua require('orgmode.clock.timer').start_command()<CR>]],
      { modes = { 'n', 'x' }, opts = { desc = 'org timer start', help_desc = 'Start timer, with a count set its offset, in visual mode shift selected times' } }
    ),
    org_timer_insert = m.custom([[<Cmd>lua require('orgmode.clock.timer').insert()<CR>]], {
      opts = { desc = 'org timer insert', help_desc = 'Write the value of the timer (H:MM:SS) at the cursor' },
    }),
    org_timer_item = m.custom([[<Cmd>lua require('orgmode.clock.timer').item()<CR>]], {
      opts = { desc = 'org timer item', help_desc = 'Start a list item with the value of the timer' },
    }),
    org_timer_pause_or_continue = m.custom([[<Cmd>lua require('orgmode.clock.timer').pause_or_continue()<CR>]], {
      opts = { desc = 'org timer pause', help_desc = 'Pause the timer, or let it go on' },
    }),
    org_timer_stop = m.custom([[<Cmd>lua require('orgmode.clock.timer').stop()<CR>]], {
      opts = { desc = 'org timer stop', help_desc = 'Stop the timer' },
    }),
    org_timer_set_timer = m.custom([[<Cmd>lua require('orgmode.clock.timer').set_timer()<CR>]], {
      opts = { desc = 'org countdown', help_desc = 'Start a countdown: for the Effort of the entry, else for a time asked for' },
    }),
    org_insert_block = m.custom([[<Cmd>lua require('orgmode.org.structure').insert_block()<CR>]], {
      modes = { 'n', 'x' },
      opts = { desc = 'org insert block', help_desc = 'Insert a block (src, quote, example, ...), or put one around the selection' },
    }),
    org_insert_inline_task = m.custom([[<Cmd>lua require('orgmode.org.structure').insert_inline_task()<CR>]], {
      opts = { desc = 'org insert inline task', help_desc = 'Insert an inline task' },
    }),
    org_toggle_narrow_to_element = m.custom([[<Cmd>lua require('orgmode.org.structure').toggle_narrow_element()<CR>]], {
      opts = { desc = 'org narrow to block', help_desc = 'Show only the block, table, list or paragraph at the cursor; again to show everything' },
    }),
    org_toggle_narrow_to_subtree = m.custom([[<Cmd>lua require('orgmode.org.structure').toggle_narrow()<CR>]], {
      opts = { desc = 'org narrow to subtree', help_desc = 'Show only this subtree; again to show everything' },
    }),
    org_sparse_tree = m.custom([[<Cmd>lua require('orgmode.org.structure').sparse_tree()<CR>]], {
      opts = { desc = 'org sparse tree', help_desc = 'Sparse tree: show only matching entries' },
    }),
    org_table_move_column_left = m.custom([[<Cmd>lua require('orgmode.org.structure').table('move_column', -1)<CR>]], {
      opts = { desc = 'org table move the column left', help_desc = 'Table: move the column left' },
    }),
    org_table_move_column_right = m.custom([[<Cmd>lua require('orgmode.org.structure').table('move_column', 1)<CR>]], {
      opts = { desc = 'org table move the column right', help_desc = 'Table: move the column right' },
    }),
    org_table_move_row_up = m.custom([[<Cmd>lua require('orgmode.org.structure').table('move_row', -1)<CR>]], {
      opts = { desc = 'org table move the row up', help_desc = 'Table: move the row up' },
    }),
    org_table_move_row_down = m.custom([[<Cmd>lua require('orgmode.org.structure').table('move_row', 1)<CR>]], {
      opts = { desc = 'org table move the row down', help_desc = 'Table: move the row down' },
    }),
    org_table_delete_column = m.custom([[<Cmd>lua require('orgmode.org.structure').table('delete_column')<CR>]], {
      opts = { desc = 'org table delete the column', help_desc = 'Table: delete the column' },
    }),
    org_table_insert_column = m.custom([[<Cmd>lua require('orgmode.org.structure').table('insert_column')<CR>]], {
      opts = { desc = 'org table insert a column to the left', help_desc = 'Table: insert a column to the left' },
    }),
    org_table_delete_row = m.custom([[<Cmd>lua require('orgmode.org.structure').table('delete_row')<CR>]], {
      opts = { desc = 'org table delete the row', help_desc = 'Table: delete the row' },
    }),
    org_table_insert_row = m.custom([[<Cmd>lua require('orgmode.org.structure').table('insert_row')<CR>]], {
      opts = { desc = 'org table insert a row above', help_desc = 'Table: insert a row above' },
    }),
    org_table_insert_hline = m.custom([[<Cmd>lua require('orgmode.org.structure').table('insert_hline')<CR>]], {
      opts = { desc = 'org table insert a rule below the row', help_desc = 'Table: insert a rule below the row' },
    }),
    org_table_recalculate = m.custom([[<Cmd>lua require('orgmode.org.structure').table_recalculate()<CR>]], {
      opts = { desc = 'org table recalculate', help_desc = 'Table: work out the formulas (#+TBLFM:) again' },
    }),
    org_table_edit_formulas = m.custom([[<Cmd>lua require('orgmode.org.structure.formula_editor').open()<CR>]], {
      opts = { desc = 'org table edit formulas', help_desc = 'Table: edit all formulas in a separate window' },
    }),
    org_table_column_formula = m.custom([[<Cmd>lua require('orgmode.org.structure').table_formula('column')<CR>]], {
      opts = { desc = 'org table column formula', help_desc = 'Table: set the formula of the column' },
    }),
    org_table_field_formula = m.custom([[<Cmd>lua require('orgmode.org.structure').table_formula('field')<CR>]], {
      opts = { desc = 'org table field formula', help_desc = 'Table: set the formula of the field' },
    }),
    org_table_import = m.custom([[<Cmd>lua require('orgmode.org.structure.table').import()<CR>]], {
      opts = { desc = 'org table import', help_desc = 'Table: insert a CSV, TSV or blank-separated file as a table' },
    }),
    org_table_toggle_column_width = m.custom([[<Cmd>lua require('orgmode.org.structure.table_shrink').toggle_at_cursor()<CR>]], {
      opts = { desc = 'org table shrink column', help_desc = 'Table: shrink the column at the cursor to its <N> width, or expand it' },
    }),
    org_table_toggle_shrink = m.custom([[<Cmd>lua require('orgmode.org.structure.table_shrink').toggle_table_at_cursor()<CR>]], {
      opts = { desc = 'org table shrink', help_desc = 'Table: shrink every column with a <N> width cookie, or expand the table' },
    }),
    org_table_plot = m.custom([[<Cmd>lua require('orgmode.org.structure.plot').plot()<CR>]], {
      opts = { desc = 'org table plot', help_desc = 'Table: plot it with gnuplot, by its #+PLOT: line' },
    }),
    org_table_export = m.custom([[<Cmd>lua require('orgmode.org.structure.table').export()<CR>]], {
      opts = { desc = 'org table export', help_desc = 'Table: export CSV, TSV, Org, HTML, LaTeX or Texinfo' },
    }),
    org_table_create = m.custom([[<Cmd>lua require('orgmode.org.structure').create_table()<CR>]], {
      modes = { 'n', 'x' },
      opts = { desc = 'org table create', help_desc = 'Table: make one from the selected lines, or an empty one' },
    }),
    org_toggle_bullets = m.custom([[<Cmd>lua require('orgmode.org.structure').toggle_bullets()<CR>]], {
      opts = { desc = 'org toggle heading bullets', help_desc = 'Show or hide bullets in place of heading stars' },
    }),
    org_cite_insert = m.custom([[<Cmd>lua require('orgmode.org.cite').insert()<CR>]], {
      opts = { desc = 'org cite insert', help_desc = 'Insert a citation, choosing from the bibliography' },
    }),
    org_archive_to_archive_sibling = m.custom(
      [[<Cmd>lua require('orgmode.org.archive_location').archive_sibling_at_cursor()<CR>]],
      { opts = { desc = 'org archive to sibling', help_desc = 'Archive below a sibling entry "Archive"' } }
    ),
    org_clock_resolve = m.custom([[<Cmd>lua require('orgmode.clock.resolve').resolve()<CR>]], {
      opts = { desc = 'org resolve clocks', help_desc = 'Go through the clocks left running' },
    }),
    org_footnote_action = m.custom([[<Cmd>lua require('orgmode.org.structure.footnote_tools').action()<CR>]], {
      opts = { desc = 'org footnote action', help_desc = 'Footnotes: sort, renumber, normalize or delete' },
    }),
    org_encrypt_entry = m.custom([[<Cmd>lua require('orgmode.org.crypt').encrypt_entry()<CR>]], {
      opts = { desc = 'org encrypt entry', help_desc = 'Encrypt the text of the entry with GnuPG' },
    }),
    org_decrypt_entry = m.custom([[<Cmd>lua require('orgmode.org.crypt').decrypt_entry()<CR>]], {
      opts = { desc = 'org decrypt entry', help_desc = 'Decrypt the entry' },
    }),
    org_feed_update_all = m.custom([[<Cmd>lua require('orgmode.org.feed').update_all()<CR>]], {
      opts = { desc = 'org feed update all', help_desc = 'Fetch the feeds of org_feed_alist and add their new items' },
    }),
    org_feed_goto_inbox = m.custom([[<Cmd>lua require('orgmode.org.feed').choose_inbox()<CR>]], {
      opts = { desc = 'org feed goto inbox', help_desc = 'Go to the heading of a feed' },
    }),
    org_toggle_latex_preview = m.custom([[<Cmd>lua require('orgmode.org.structure').toggle_latex_preview()<CR>]], {
      opts = { desc = 'org toggle formula preview', help_desc = 'Show the formulas of the buffer as pictures below their lines, or hide them' },
    }),
    org_preview_link = m.custom([[<Cmd>lua require('orgmode.org.links.preview').show()<CR>]], {
      opts = { desc = 'org preview link', help_desc = 'Preview the target of the link under the cursor' },
    }),
    org_toggle_inline_images = m.custom([[<Cmd>lua require('orgmode.org.structure').toggle_inline_images()<CR>]], {
      opts = { desc = 'org toggle inline images', help_desc = 'Show the pictures of image links below them, or hide them' },
    }),
    org_toggle_pretty_entities = m.custom([[<Cmd>lua require('orgmode.org.structure').toggle_pretty_entities()<CR>]], {
      opts = { desc = 'org toggle pretty entities', help_desc = 'Show entities, sub/superscripts and rules as characters, or as written' },
    }),
    org_toggle_timestamp_overlays = m.custom([[<Cmd>lua require('orgmode.org.structure').toggle_custom_time()<CR>]], {
      opts = { desc = 'org toggle custom timestamps', help_desc = 'Show timestamps in the custom format, or as written' },
    }),
    org_toggle_numbering = m.custom([[<Cmd>lua require('orgmode.org.structure').toggle_numbering()<CR>]], {
      opts = { desc = 'org toggle numbering', help_desc = 'Show or hide heading numbers' },
    }),
  },
  edit_src = {
    org_edit_src_abort = m.custom(
      [[<Cmd>lua require('orgmode.objects.edit_special').abort()<CR>]],
      { opts = { desc = 'org abort', help_desc = 'Abort edit special buffer changes and discard content' } }
    ),
    org_edit_src_show_help = m.custom(
      [[<Cmd>lua require('orgmode.objects.help').show('edit_src')<CR>]],
      { opts = { desc = 'org show help', help_desc = 'Show this help' } }
    ),
    org_edit_src_save = m.custom(
      [[<Cmd>lua require('orgmode.objects.edit_special'):new():write()<CR>]],
      { opts = { desc = 'org save', help_desc = 'Apply changes from the special buffer to the source Org buffer' } }
    ),
    org_edit_src_save_exit = m.custom(
      [[<Cmd>lua require('orgmode.objects.edit_special'):new():write_end_exit()<CR>]],
      {
        opts = {
          desc = 'org save and exit',
          help_desc = 'Apply changes from the special buffer to the source Org buffer and exit',
        },
      }
    ),
  },
  text_objects = {
    inner_heading = m.text_object('inner_heading', { help_desc = 'Select inner headline' }),
    around_heading = m.text_object('around_heading', { help_desc = 'Select around headline' }),
    inner_subtree = m.text_object('inner_subtree', { help_desc = 'Select inner subtree' }),
    around_subtree = m.text_object('around_subtree', { help_desc = 'Select around subtree' }),
    inner_heading_from_root = m.text_object(
      'inner_heading_from_root',
      { help_desc = 'Select inner headline from root headline' }
    ),
    around_heading_from_root = m.text_object(
      'around_heading_from_root',
      { help_desc = 'Select around headline from root headline' }
    ),
    inner_subtree_from_root = m.text_object(
      'inner_subtree_from_root',
      { help_desc = 'Select inner subtree from root headline' }
    ),
    around_subtree_from_root = m.text_object(
      'around_subtree_from_root',
      { help_desc = 'Select around subtree from root headline' }
    ),
  },
}
