-- SPDX-License-Identifier: GPL-3.0-or-later
-- Inspection only. Never download, install, load an unknown parser, or
-- contact an integration from :checkhealth.
local h = vim.health
local runtime = require('orgplus.runtime')
local M = {}

local function check_parser()
  local parser = require('orgplus.parser')
  local info = parser.status()
  h.start('Org Tree-sitter parser')
  h.info(('Pinned tree-sitter-org %s (%s)'):format(parser.version, parser.revision))
  if info.load_error then
    h.error(info.load_error .. ' Check parser.path or rebuild with :lua require("orgplus").install_parser().')
  elseif info.kind == 'preloaded' then
    h.warn('An Org parser was already loaded. Its path and version cannot be verified.')
  elseif not info.path then
    h.error('No usable Org parser found. Run :lua require("orgplus").install_parser() or set parser.path.')
  elseif vim.fn.filereadable(info.path) ~= 1 then
    h.error('Cannot read Org parser at ' .. info.path)
  else
    h.info(('%s parser at %s'):format(info.kind, info.path))
    if info.kind == 'external' or info.kind == 'explicit' then
      h.info('The external parser provider controls the version.')
    end
  end
  if info.loaded then
    local ok, query = pcall(vim.treesitter.query.get, 'org', 'highlights')
    if ok and query then
      h.ok('Loaded Org parser accepts the highlight queries')
    else
      h.error('Org highlight queries are missing or incompatible. Check the parser and queries/org on runtimepath.')
    end
  end
  if info.restart then
    h.warn('A new parser was installed. Restart Neovim to load it.')
  end
  if #info.locations > 1 then
    h.warn('Multiple Org parsers on runtimepath\n' .. table.concat(info.locations, '\n'))
  end
  local compiler = parser.compiler()
  if compiler and vim.fn.executable('git') == 1 then
    h.ok('Build tools available (git and ' .. compiler .. ')')
  else
    h.info('Building a parser requires Git and a C11 compiler. A prebuilt parser needs neither.')
  end
  if info.source and vim.fn.isdirectory(info.source) ~= 1 then
    h.error('Missing local parser.source repository at ' .. info.source)
  end
end

local function check_setup()
  h.start('Org files')
  local org = package.loaded.orgmode
  if not org or not org.is_setup_called() then
    h.warn('Setup has not completed. Call require("orgplus").setup() after loading the plugin.')
    return
  end
  local config = require('orgmode.config')
  local plus = package.loaded.orgplus
  local cfg = plus and plus.config
  h.ok('Setup complete' .. (cfg and ' with preset ' .. cfg.preset or ''))
  if #config.org_agenda_files == 0 then
    h.info('Empty agenda file list')
  else
    h.info('Agenda files ' .. vim.inspect(config.org_agenda_files))
  end
  local notes = config.org_default_notes_file
  if notes == '' then
    h.info('No default capture file set')
  else
    h.info('Capture target ' .. notes)
    local parent = vim.fs.dirname(notes)
    if vim.fn.filereadable(notes) == 1 and vim.fn.filewritable(notes) == 0 then
      h.warn('The capture file is read-only.')
    elseif parent and vim.fn.isdirectory(parent) == 0 then
      h.info('The capture directory does not yet exist. First capture can create it.')
    end
  end
  if vim.fn.has('win32') == 1 and not vim.o.shellslash then
    h.warn('Set vim.opt.shellslash = true if links use incorrect path separators.')
  end

  h.start('Optional features')
  local tz = require('orgmode.objects.tz')
  if tz.load('UTC') then
    h.ok('Time zone database at ' .. tz.zoneinfo_dir)
  else
    h.warn('Cannot read UTC in ' .. tz.zoneinfo_dir .. '. Install tzdata or set zoneinfo_dir for named time zones.')
  end
  local gcal = cfg and cfg.gcal
  if gcal then
    if vim.fn.executable('curl') ~= 1 then
      h.warn('Google Calendar requires curl.')
    end
    if vim.fn.filereadable(require('orgmode.gcal').config.credentials_file) ~= 1 then
      h.warn('Google Calendar is enabled but credentials are unreadable. Set gcal.credentials_file.')
    end
  else
    h.info('Google Calendar disabled')
  end
  for _, tool in ipairs({
    { 'curl', 'HTTP requests' },
    { 'openssl', 'Google service accounts' },
    { 'gpg', 'entry encryption' },
    { 'pandoc', 'Pandoc export' },
    { 'typst', 'Typst compilation' },
    { 'gnuplot', 'table plots' },
    { 'pdflatex', 'PDF export' },
    { 'rsync', 'remote publishing' },
  }) do
    local path = vim.fn.exepath(tool[1])
    h.info(('%s (%s)  %s'):format(tool[1], tool[2], path ~= '' and path or 'unavailable'))
  end
end

function M.check()
  h.start('orgplus ' .. require('orgplus.version'))
  local issue = runtime.problem()
  if issue then
    h.error(issue)
    return
  end
  h.ok('Neovim ' .. tostring(vim.version()))
  h.ok('Plugin at ' .. runtime.root)
  check_parser()
  check_setup()
end

return M
