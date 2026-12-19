-- Hooks are supplied by trusted configuration, never by the document.
local M = {}

function M.apply(opts, stage, value, info)
  local global = require('orgmode.config').org_export_filters or {}
  for _, hooks in ipairs({ global, opts.filters or {} }) do
    local list = hooks[stage]
    if type(list) == 'function' then
      list = { list }
    end
    for _, fn in ipairs(list or {}) do
      local changed = fn(value, opts.format or opts.backend, info or opts)
      if changed ~= nil then
        value = changed
      end
    end
  end
  return value
end

-- Snapshot the window before expanding includes or renumbering the subtree.
-- Retain the first line of closed folds, as displayed by Neovim.
function M.visible(lines, subtree, region)
  local hidden = {}
  local spaces = vim.api.nvim_get_namespaces()
  for _, name in ipairs({ 'orgplus_hidden_bodies', 'orgplus_narrow' }) do
    if spaces[name] then
      for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, spaces[name], 0, -1, { details = true })) do
        local last = mark[4].end_row
        if last then
          for row = mark[2] + 1, last + 1 do
            hidden[row] = true
          end
        end
      end
    end
  end
  local out, at = {}, nil
  local row = 1
  while row <= #lines do
    if not hidden[row] and (not region or (row >= region[1] and row <= region[2])) then
      table.insert(out, lines[row])
      if subtree == row then
        at = #out
      end
    end
    row = math.max(row, vim.fn.foldclosedend(row)) + 1
  end
  if subtree and not at then
    error('The selected entry is hidden', 0)
  end
  return out, at
end

return M
