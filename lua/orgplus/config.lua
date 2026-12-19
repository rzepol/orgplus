-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 orgplus contributors
-- See LICENSE and THIRD_PARTY_NOTICES.md in the project root.

-- Resolve the public options before registering commands, mappings or timers.
local M = {}

local defaults = {
  preset = 'default',
  org_dir = '~/org',
  -- Optional prebuilt parser, offline Git mirror or automatic install policy.
  parser = {},
  zoneinfo_dir = nil,
  -- Agenda files, relative to org_dir (patterns allowed). nil: every *.org.
  agenda_files = nil,
  -- Where captured entries go. nil: first literal agenda file or refile.org.
  notes_file = nil,
  -- nvim-orgmode options that override those in orgmode.config.preset.
  orgmode = {},
  -- A colour per headline level. false keeps the colourscheme's; a list of
  -- { dark, light, cterm } replaces the built-in colours.
  headline_colors = false,
  -- Extra highlight groups, e.g. { Folded = { link = 'Normal' } }; kept
  -- across colourscheme changes.
  highlights = {},
  -- Show machine-local times beside zoned timestamps in org buffers.
  annotate = true,
  -- Zones offered first when capturing (nil keeps the built-in list).
  zones = nil,
  -- Google calendar id written into captured entries and used when pushing
  -- an entry that has no :calendar-id: (nil omits it).
  calendar_id = nil,
  -- Pick the start date of a captured event in the calendar window.
  -- false: type it instead ("fri 20:00", "2027-12-05 20:00", ...).
  capture_calendar = true,
  -- Numbers before heading titles ("1.2 Title"), shown but not written.
  -- true: in every file; a table also sets max_level, skip_tags,
  -- skip_commented, skip_unnumbered, skip_footnotes. A file decides for
  -- itself with `#+STARTUP: num` or `nonum`; `<Leader>os#` toggles.
  numbering = false,
  -- A bullet in place of the stars of a heading, as org-bullets shows them.
  -- false keeps the stars; a list sets the characters, one per level.
  bullets = false,
  -- Wrap long lines between words, with the continuation indented like the
  -- start of the line (Emacs: visual-line-mode).
  linebreak = false,
  -- Headings with 15 or more stars are inline tasks: part of the text of
  -- their entry. A number changes the 15; false makes them ordinary headings.
  inline_tasks = true,
  -- Viewer for links to PDF and similar documents (`docview:`, `file:x.pdf::12`).
  -- nil: the desktop's default if known, else the first installed of zathura,
  -- okular, evince, sioyek, mupdf. A name, or a command such as
  -- { 'zathura', '-P', '{page}', '{file}' }.
  pdf_viewer = nil,
  -- Google Calendar push and fetch. Set to false to leave the commands undefined.
  -- Fields: credentials_file, token_file; files = { [calendar id] = org file }
  -- for the calendars to fetch; fetch_days_back, fetch_days_ahead,
  -- remove_cancelled, recurring, incremental, sync_directory (see orgmode.gcal for defaults).
  gcal = false,
  -- Holidays in the agenda. false turns them off; a table is passed to
  -- orgmode.agenda.holidays (categories, extra, zone).
  holidays = false,
  -- Re-read org buffers whose file changed on disk, and :OrgplusConflicts.
  -- false turns it off; a table is passed to orgmode.files.disk (interval, notify,
  -- conflict_dirs, warn_conflicts).
  disk = false,
}

local extended = {
  headline_colors = true,
  bullets = true,
  linebreak = true,
  gcal = true,
  holidays = true,
  disk = true,
}

local function nonempty(name, value)
  vim.validate('orgplus.' .. name, value, function(v)
    return type(v) == 'string' and v:find('%S') ~= nil
  end, 'a nonempty string')
end

local function string_list(name, values)
  vim.validate('orgplus.' .. name, values, vim.islist, 'a list')
  for i, value in ipairs(values) do
    nonempty(('%s[%d]'):format(name, i), value)
  end
end

function M.resolve(opts)
  vim.validate('orgplus options', opts, 'table')
  local overrides = opts.preset == 'extended' and extended or {}
  local cfg = vim.deepcopy(vim.tbl_extend('force', defaults, overrides, opts))
  vim.validate('orgplus.preset', cfg.preset, function(v)
    return v == 'default' or v == 'extended'
  end, "'default' or 'extended'")
  nonempty('org_dir', cfg.org_dir)
  cfg.org_dir = vim.fs.abspath(vim.fs.normalize(cfg.org_dir))
  vim.validate('orgplus.parser', cfg.parser, 'table')
  vim.validate('orgplus.parser.auto_install', cfg.parser.auto_install, 'boolean', true)
  for _, key in ipairs({ 'path', 'source' }) do
    if cfg.parser[key] ~= nil then
      nonempty('parser.' .. key, cfg.parser[key])
      cfg.parser[key] = vim.fs.abspath(vim.fs.normalize(cfg.parser[key]))
    end
  end
  if cfg.parser.path and cfg.parser.source then
    error('orgplus.parser.path and orgplus.parser.source are mutually exclusive', 0)
  end
  if cfg.zoneinfo_dir ~= nil then
    nonempty('zoneinfo_dir', cfg.zoneinfo_dir)
    cfg.zoneinfo_dir = vim.fs.abspath(vim.fs.normalize(cfg.zoneinfo_dir))
  end
  if cfg.agenda_files ~= nil then
    string_list('agenda_files', cfg.agenda_files)
  end
  if cfg.notes_file ~= nil then
    nonempty('notes_file', cfg.notes_file)
  end
  if cfg.zones ~= nil then
    string_list('zones', cfg.zones)
  end
  vim.validate('orgplus.orgmode', cfg.orgmode, 'table')
  vim.validate('orgplus.orgmode.mappings', cfg.orgmode.mappings, 'table', true)
  local mappings = cfg.orgmode.mappings or {}
  vim.validate('orgplus.orgmode.mappings.prefix', mappings.prefix, 'string', true)
  vim.validate('orgplus.orgmode.mappings.disable_all', mappings.disable_all, 'boolean', true)
  vim.validate('orgplus.orgmode.org_default_notes_file', cfg.orgmode.org_default_notes_file, 'string', true)
  local files = cfg.orgmode.org_agenda_files
  if files ~= nil and type(files) ~= 'string' then
    string_list('orgmode.org_agenda_files', files)
  end
  vim.validate('orgplus.highlights', cfg.highlights, 'table')
  vim.validate('orgplus.calendar_id', cfg.calendar_id, 'string', true)
  vim.validate('orgplus.numbering', cfg.numbering, { 'boolean', 'table' })
  vim.validate('orgplus.inline_tasks', cfg.inline_tasks, function(v)
    return type(v) == 'boolean' or (type(v) == 'number' and v > 0 and v % 1 == 0)
  end, 'a boolean or a positive integer')
  if type(cfg.bullets) == 'table' then
    string_list('bullets', cfg.bullets)
  end
  if type(cfg.headline_colors) == 'table' then
    vim.validate('orgplus.headline_colors', cfg.headline_colors, vim.islist, 'a list')
    for i, colors in ipairs(cfg.headline_colors) do
      vim.validate(('orgplus.headline_colors[%d]'):format(i), colors, 'table')
    end
  end
  for _, key in ipairs({ 'annotate', 'capture_calendar', 'linebreak' }) do
    vim.validate('orgplus.' .. key, cfg[key], 'boolean')
  end
  for _, key in ipairs({ 'headline_colors', 'bullets', 'gcal', 'holidays', 'disk' }) do
    vim.validate('orgplus.' .. key, cfg[key], { 'boolean', 'table' })
  end
  for _, key in ipairs({ 'gcal', 'holidays', 'disk' }) do
    if cfg[key] == true then
      cfg[key] = {}
    end
  end
  if cfg.gcal then
    local gcal = cfg.gcal
    vim.validate('orgplus.gcal.files', gcal.files, 'table', true)
    for calendar, file in pairs(gcal.files or {}) do
      nonempty('gcal.files calendar id', calendar)
      nonempty('gcal.files[' .. calendar .. ']', file)
    end
    for _, key in ipairs({ 'credentials_file', 'token_file', 'sync_directory' }) do
      if gcal[key] ~= nil then
        nonempty('gcal.' .. key, gcal[key])
      end
    end
    for _, key in ipairs({ 'incremental', 'remove_cancelled' }) do
      vim.validate('orgplus.gcal.' .. key, gcal[key], 'boolean', true)
    end
    for _, key in ipairs({ 'fetch_days_back', 'fetch_days_ahead' }) do
      vim.validate('orgplus.gcal.' .. key, gcal[key], 'number', true)
    end
    if gcal.recurring ~= nil and gcal.recurring ~= 'nested' and gcal.recurring ~= 'series' then
      error("orgplus.gcal.recurring must be 'nested' or 'series'", 0)
    end
  end
  if cfg.holidays and cfg.holidays.categories ~= nil then
    string_list('holidays.categories', cfg.holidays.categories)
  end
  if cfg.disk then
    vim.validate('orgplus.disk.interval', cfg.disk.interval, 'number', true)
    vim.validate('orgplus.disk.notify', cfg.disk.notify, 'boolean', true)
    vim.validate('orgplus.disk.warn_conflicts', cfg.disk.warn_conflicts, 'boolean', true)
    if cfg.disk.conflict_dirs ~= nil then
      string_list('disk.conflict_dirs', cfg.disk.conflict_dirs)
    end
  end
  return cfg
end

return M
