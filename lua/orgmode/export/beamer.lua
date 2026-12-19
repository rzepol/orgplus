-- Beamer export (Emacs: ox-beamer): a presentation as a LaTeX document of
-- the class `beamer`.
--
-- Entries at the frame level (`#+OPTIONS: H:n`, 1 unless set) are frames,
-- those above it sections, those below it blocks. The properties
-- BEAMER_env, BEAMER_opt, BEAMER_act, BEAMER_col, BEAMER_ref and
-- BEAMER_subtitle shape an entry as in Emacs. The work is done in the
-- LaTeX exporter, which this turns to Beamer.
local Latex = require('orgmode.export.latex')

local M = {}

---@param lines string[]
---@param opts? table see Ox.prepare
---@return string latex, table info
function M.export(lines, opts)
  opts = vim.tbl_extend('force', {}, opts or {})
  opts.backend = 'latex'
  opts.beamer = true
  opts.defaults = vim.tbl_extend('keep', opts.defaults or {}, { H = 1 })
  return Latex.export(lines, opts)
end

function M.select_environment()
  local buf = vim.api.nvim_get_current_buf()
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local headline = require('orgmode').files:get_closest_headline()
  if not headline then
    return
  end
  local choices = Latex.beamer_environments()
  table.insert(choices, 1, '(default)')
  vim.ui.select(choices, { prompt = 'Beamer environment' }, function(choice)
    if choice and vim.api.nvim_get_current_buf() == buf and vim.api.nvim_buf_get_changedtick(buf) == tick then
      if choice ~= '(default)' then
        headline:set_property('BEAMER_ENV', choice)
      elseif headline:get_property('BEAMER_ENV', false) then
        headline:set_property('BEAMER_ENV', nil)
      end
    end
  end)
end

return M
