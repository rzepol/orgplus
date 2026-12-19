-- Keep workflow choices here. Both presets use the same paths and core engine.
local M = {}

--- Expand the home directory and environment, leaving glob patterns intact.
function M.path(dir, name)
  name = vim.fs.normalize(name)
  if vim.startswith(name, '/') or name:match('^%a:/') then
    return name
  end
  return vim.fs.joinpath(dir, name)
end

local function extended(notes_file)
  return {
    org_todo_keywords = {
      'NEXT(n/!)',
      'TODO(t/!)',
      'WAITING(w/!)',
      'SOMEDAY(s/!)',
      'WORKING(p/!)',
      'DELEGATED(l/!)',
      '|',
      'DONE(d/!)',
      'CANCELLED(c/!)',
    },
    org_log_into_drawer = 'LOGBOOK',
    -- Skip function for past events.
    org_agenda_skip_function = require('orgmode.agenda.skip').skip_past_events,
    -- t / T / F: travel event (single time, range) and flight, each prompting for a zone.
    org_capture_templates = require('orgmode.capture.travel').templates({ target = notes_file }),
    -- Emacs default order: habits last, timed entries first, then by urgency, then by agenda file order.
    org_agenda_sorting_strategy = {
      agenda = { 'habit-down', 'time-up', 'urgency-down', 'category-keep' },
      todo = { 'priority-down', 'category-keep' },
      tags = { 'priority-down', 'category-keep' },
    },
    org_enforce_todo_dependencies = true,
    org_log_reschedule = 'note',
    win_split_mode = 'vertical',
    org_tags_column = -77, -- Emacs default
    org_adapt_indentation = false, -- Emacs default: follow the entry's existing indentation
    org_cycle_separator_lines = 1,
  }
end

local function templates(notes_file)
  return {
    t = { description = 'Task', template = '* TODO %?\n  %u', target = notes_file },
    n = { description = 'Note', template = '* %?\n  %U\n  %i', target = notes_file },
    e = { description = 'Event', template = '* %?\n  %^T', target = notes_file },
  }
end

--- Convert the public preset and paths into core options. Explicit Org
--- overrides are applied by the caller after building these defaults.
function M.build(org_dir, opts)
  opts = opts or {}
  local dir = vim.fs.abspath(vim.fs.normalize(org_dir))
  local names = opts.agenda_files or { '*.org' }
  local first = names[1]
  local notes = opts.notes_file or (first and not first:find('[*?%[]') and first) or 'refile.org'
  local target = M.path(dir, notes)
  if opts.orgmode and opts.orgmode.org_default_notes_file then
    target = opts.orgmode.org_default_notes_file
  end
  local legacy = opts.preset == 'extended'
  local settings = legacy and extended(target) or { org_capture_templates = templates(target) }
  settings.org_agenda_files = vim.tbl_map(function(name)
    return M.path(dir, name)
  end, names)
  settings.org_default_notes_file = target
  settings.org_log_done = false
  settings.org_agenda_include_holidays = opts.holidays ~= false and (legacy or opts.holidays ~= nil)
  settings.org_agenda_custom_commands = {
    n = { description = 'Agenda and all TODOs', types = { { type = 'agenda' }, { type = 'todo' } } },
  }
  return settings
end

return M
