-- SPDX-License-Identifier: GPL-3.0-or-later
-- Compile without executing plugin or test code. Avoid a dependency on a
-- working parser, user configuration or a writable installation directory.
local files = vim.fn.glob('{lua,ftplugin,indent,lsp,tests,trial}/**/*.lua', false, true)
assert(#files > 0, 'No Lua files found')
for _, path in ipairs(files) do
  assert(loadfile(path))
end
print(('Parsed %d Lua files'):format(#files))

local version = dofile('lua/orgplus/version.lua')
local changelog = table.concat(vim.fn.readfile('CHANGELOG.md'), '\n')
assert(changelog:match('\n## (%S+)') == version, 'First changelog entry must match orgplus ' .. version)

local dir = vim.fn.tempname()
vim.fn.mkdir(dir, 'p')
for _, path in ipairs(vim.fn.glob('doc/*.txt', false, true)) do
  assert(vim.uv.fs_copyfile(path, dir .. '/' .. vim.fs.basename(path)))
end
vim.cmd.helptags(vim.fn.fnameescape(dir))
local expected = vim.fn.readfile(dir .. '/tags', 'b')
vim.fn.delete(dir, 'rf')
assert(vim.deep_equal(expected, vim.fn.readfile('doc/tags', 'b')), 'Stale doc/tags. Run make helptags')
print('Help tags are up to date')
