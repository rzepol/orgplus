-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 orgplus contributors
-- See LICENSE and THIRD_PARTY_NOTICES.md in the project root.

-- The setup entry point: one call configures everything in lua/orgmode with
-- the preset in orgmode.config.preset. Nothing else lives in this module.
local M = { version = require('orgplus.version') }
local runtime = require('orgplus.runtime')
if vim.fn.has('nvim-0.13') ~= 1 then
  error('[orgplus] ' .. runtime.problem(), 0)
end
local config = require('orgplus.config')
M.config = config.resolve({})

local function check_runtime()
  local problem = runtime.problem()
  if problem then
    error('[orgplus] ' .. problem, 0)
  end
end

--- Build the pinned parser explicitly, even before setup.
function M.install_parser(opts)
  check_runtime()
  local parser = require('orgplus.parser')
  if opts then
    parser.configure(config.resolve({ parser = opts }).parser)
  end
  return parser.reinstall()
end

---@param opts? table
function M.setup(opts)
  check_runtime()
  if opts == nil then
    opts = {}
  end
  local cfg = config.resolve(opts)
  local preset = require('orgmode.config.preset')
  require('orgplus.parser').configure(cfg.parser)
  local org = require('orgmode')
  -- Keep the existing add-on path for callers that already set up the core.
  if opts.org_dir ~= nil or opts.preset ~= nil or not org.is_setup_called() then
    local settings = preset.build(cfg.org_dir, cfg)
    org.setup(vim.tbl_deep_extend('force', settings, cfg.orgmode))
  end
  M.config = cfg
  if cfg.zoneinfo_dir then
    local tz = require('orgmode.objects.tz')
    tz.zoneinfo_dir = cfg.zoneinfo_dir
    tz.clear_cache()
  end
  require('orgmode.colors.headlines').enable({ headline_colors = cfg.headline_colors, highlights = cfg.highlights })
  local capture = require('orgmode.capture.travel')
  if cfg.zones then
    capture.config.zones = cfg.zones
  end
  capture.config.calendar_id = cfg.calendar_id
  capture.config.calendar = cfg.capture_calendar
  require('orgmode.org.links.types.document').config.viewer = cfg.pdf_viewer
  require('orgmode.org.structure').setup({
    numbering = cfg.numbering,
    inline_tasks = cfg.inline_tasks,
    bullets = cfg.bullets,
    linebreak = cfg.linebreak,
  })
  if cfg.annotate then
    require('orgmode.ui.zone_times').enable()
  end
  if cfg.holidays then
    local holidays = require('orgmode.agenda.holidays')
    holidays.config = vim.tbl_extend('force', holidays.config, cfg.holidays)
    holidays.clear_cache()
  end
  if cfg.disk then
    require('orgmode.files.disk').enable(cfg.disk)
  end
  if cfg.gcal then
    local gcal_opts = vim.tbl_extend('force', { calendar_id = cfg.calendar_id }, cfg.gcal)
    for _, key in ipairs({ 'credentials_file', 'token_file' }) do
      gcal_opts[key] = gcal_opts[key] and vim.fn.expand(gcal_opts[key])
    end
    -- Files of fetched calendars are named like agenda files: relative to org_dir
    local files = {}
    for calendar, file in pairs(gcal_opts.files or {}) do
      files[calendar] = preset.path(cfg.org_dir, file)
    end
    gcal_opts.files = files
    require('orgmode.gcal').setup(gcal_opts)
  end
  return M
end

return M
