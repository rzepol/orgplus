if vim.b.did_ftplugin or vim.b.org_tmp_edit_window then
  return
end
---@diagnostic disable-next-line: inject-field
vim.b.did_ftplugin = true

local config = require('orgmode.config')

vim.treesitter.start()

local bufnr = vim.api.nvim_get_current_buf()

require('orgmode.config.mappings.buffer').attach(bufnr, config)
config:setup_foldlevel()

vim.bo.modeline = false
vim.opt_local.fillchars:append('fold: ')
-- The first fold expression can otherwise see an unfinished async parse
-- and cache zero levels. Startup visibility needs the folds immediately.
vim.treesitter.get_parser(bufnr):parse()
vim.opt_local.foldmethod = 'expr'
vim.opt_local.foldexpr = 'v:lua.vim.treesitter.foldexpr()'
if config.ui.folds.colored then
  vim.opt_local.foldtext = ''
else
  vim.opt_local.foldtext = 'v:lua.require("orgmode.org.indent").foldtext()'
end
-- #+STARTUP: keywords, :VISIBILITY: properties, heading numbers, inline tasks
local structure = require('orgmode.org.structure')
local startup = structure.attach(bufnr)
local indented = startup.indent
if indented == nil then
  indented = config.org_startup_indented
end
if indented then
  require('orgmode.ui.virtual_indent'):new(bufnr):attach()
end
vim.opt_local.formatexpr = 'v:lua.require("orgmode.org.format")()'
vim.opt_local.omnifunc = 'v:lua.orgmode.omnifunc'
vim.opt_local.commentstring = '# %s'
vim.bo.indentkeys = ('%s,%s'):format(vim.bo.indentkeys, '=~end_src,=~end_example,<:>')

_G.orgmode.omnifunc = function(findstart, base)
  return require('orgmode').completion:omnifunc(findstart, base)
end

if config.org_highlight_latex_and_related then
  vim.bo[bufnr].syntax = 'ON'
end

vim.b.undo_ftplugin = table.concat({
  'setlocal',
  'commentstring<',
  'fillchars<',
  structure.linebreak and 'linebreak< breakindent<' or '',
  'foldmethod<',
  'modeline<',
  'foldtext<',
  'foldlevel<',
  'foldexpr<',
  'formatexpr<',
  'omnifunc<',
  'indentkeys<',
  '| unlet! b:org_tmp_edit_window',
  [[| call luaeval("require('orgmode.config.mappings.buffer').detach()")]],
}, ' ')

-- Manually attach Snacks.image module to ensure that images are shown.
-- Snacks usually handles this automatically, but if Orgmode plugin is loaded after Snacks, it will not pick it up.
if vim.tbl_get(_G, 'Snacks', 'image', 'config', 'enabled') and vim.tbl_get(_G, 'Snacks', 'image', 'config', 'doc', 'enabled') then
  require('snacks.image.doc').attach(bufnr)
end
