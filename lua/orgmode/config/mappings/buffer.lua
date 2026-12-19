-- SPDX-License-Identifier: GPL-3.0-or-later
-- Org ftplugin bindings live only as long as the filetype. Remember the
-- actual keys (including the leader at install time) for b:undo_ftplugin.
local M = {}

function M.attach(buf, config)
  if config.mappings.disable_all then
    return
  end
  local installed = {}
  local function bind(mode, lhs, rhs, opts)
    if vim.fn.maparg(lhs, mode, false, true).buffer == 1 then
      return
    end
    vim.keymap.set(mode, lhs, rhs, opts)
    table.insert(installed, { mode, vim.fn.keytrans(vim.keycode(lhs)), rhs })
  end

  config:setup_mappings('org', buf, bind)
  config:setup_mappings('text_objects', buf, bind)
  for _, char in ipairs({ '*', '=', '/', '+', '~', '_' }) do
    bind('x', 'i' .. char, ':<C-u>normal! T' .. char .. 'vt' .. char .. '<CR>', { buffer = buf })
    bind('o', 'i' .. char, ':normal vi' .. char .. '<CR>', { buffer = buf })
    bind('x', 'a' .. char, ':<C-u>normal! F' .. char .. 'vf' .. char .. '<CR>', { buffer = buf })
    bind('o', 'a' .. char, ':normal va' .. char .. '<CR>', { buffer = buf })
  end

  for _, name in ipairs({ 'today', 'now', 'itoday', 'inow' }) do
    local lhs = ':' .. name .. ':'
    if vim.fn.maparg(lhs, 'i', true, true).buffer ~= 1 then
      local method = name:gsub('^i', '')
      local rhs = ([[<C-R>=luaeval("require('orgmode.objects.date').%s():to_wrapped_string(%s)")<CR>]]):format(
        method,
        tostring(name == method)
      )
      vim.cmd.inoreabbrev('<silent><buffer> ' .. lhs .. ' ' .. rhs)
      table.insert(installed, { 'i', lhs, rhs, true })
    end
  end
  vim.b[buf].orgplus_bindings = installed
end

function M.detach()
  for _, entry in ipairs(vim.b.orgplus_bindings or {}) do
    local mode, lhs, rhs, abbr = unpack(entry)
    local current = vim.fn.maparg(lhs, mode, abbr or false, true)
    if current.buffer == 1 and current.rhs == rhs then
      if abbr then
        vim.cmd.iunabbrev('<buffer> ' .. lhs)
      else
        vim.keymap.del(mode, lhs, { buffer = true })
      end
    end
  end
  vim.b.orgplus_bindings = nil
end

return M
