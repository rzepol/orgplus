-- SPDX-License-Identifier: GPL-3.0-or-later
-- Keep this independent of orgmode.* so a conflicting plugin can be diagnosed
-- before its modules, queries and ftplugins are mixed with ours.
local M = {}
M.root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h:h')

function M.canonical(path)
  return vim.uv.fs_realpath(path) or vim.fs.normalize(path)
end

function M.files(pattern)
  local files, seen = {}, {}
  for _, path in ipairs(vim.api.nvim_get_runtime_file(pattern, true)) do
    local key = M.canonical(path)
    if not seen[key] then
      seen[key] = true
      table.insert(files, path)
    end
  end
  return files
end

function M.problem()
  if vim.fn.has('nvim-0.13') ~= 1 then
    return 'orgplus requires Neovim 0.13 or newer.'
  end
  local expected = M.canonical(vim.fs.joinpath(M.root, 'lua/orgmode/init.lua'))
  local modules = M.files('lua/orgmode/init.lua')
  vim.list_extend(modules, M.files('lua/orgmode.lua'))
  local loaded = package.loaded.orgmode
  if type(loaded) == 'table' and type(loaded.setup) == 'function' then
    table.insert(modules, debug.getinfo(loaded.setup, 'S').source:sub(2))
  end
  for _, path in ipairs(modules) do
    if M.canonical(path) ~= expected then
      return ('Conflicting orgmode module at %s. Disable the other orgmode plugin and restart Neovim.'):format(path)
    end
  end
end

return M
