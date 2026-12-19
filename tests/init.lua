-- Minimal init for the test suite. Everything is resolved relative to the repo.
local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.g.orgplus_root = root
vim.opt.rtp:prepend(root)
require('orgplus.parser').configure({ path = vim.env.ORGPLUS_TEST_PARSER, source = vim.env.ORGPLUS_TEST_GRAMMAR })
vim.opt.swapfile = false
vim.opt.shada = ''
package.path = root .. '/tests/?.lua;' .. root .. '/?.lua;' .. package.path

-- Work on a throwaway copy of the fixtures: a test that writes to an agenda
-- file (or a capture that gets refiled) must never touch the files in the repo.
local org_dir = vim.fn.tempname() .. '-fixtures'
vim.fn.mkdir(org_dir, 'p')
for _, file in ipairs(vim.fn.glob(root .. '/tests/fixtures/*.org', false, true)) do
  vim.fn.writefile(vim.fn.readfile(file, 'b'), org_dir .. '/' .. vim.fn.fnamemodify(file, ':t'), 'b')
end
vim.g.orgplus_fixtures = org_dir

-- These fixtures and the Emacs oracle exercise the original workflow.
local settings = require('orgmode.config.preset').build(org_dir, {
  preset = 'extended',
  agenda_files = { 'personal.org', 'gcal.org', 'work.org', 'cantatas.org' },
})
require('orgmode').setup(settings)
