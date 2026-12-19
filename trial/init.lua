-- Trial config: the plugin with its default settings.
-- Launched by bin/trial, which isolates it from the real nvim config.
local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
local org_dir = assert(vim.env.ORGPLUS_ORG_DIR, 'run this through bin/trial')

vim.opt.rtp:prepend(root)

vim.g.mapleader = ' '
vim.opt.number = true
vim.opt.wrap = true
vim.opt.conceallevel = 2
vim.opt.autoread = true

local credentials = vim.env.ORGPLUS_GCAL_CREDENTIALS
require('orgplus').setup({
  org_dir = org_dir,
  preset = vim.env.ORGPLUS_PRESET,
  calendar_id = vim.env.ORGPLUS_CALENDAR_ID,
  gcal = credentials and { credentials_file = credentials },
})

local first = vim.env.ORGPLUS_TRIAL_START
if not first or first == '' then
  local pattern = vim.fn.escape(org_dir, '*?[{') .. '/*.org'
  first = vim.fn.glob(pattern, false, true)[1] or 'refile.org'
end
local path = require('orgmode.config.preset').path(org_dir, first)
vim.cmd.edit(vim.fn.fnameescape(path))
