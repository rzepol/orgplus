-- Highlights: a colour per headline level and any groups the user sets.
-- They are applied again whenever the colourscheme or 'background' changes.
local M = {}

-- After Emacs' default org-level-1..8 faces: { dark, light, 16-colour terminal }.
M.headline_colors = {
  { '#87cefa', '#0000ff', 12 }, -- blue
  { '#eedd82', '#a0522d', 11 }, -- gold
  { '#00ffff', '#a020f0', 14 }, -- cyan
  { '#ff7f24', '#b22222', 9 }, -- orange
  { '#98fb98', '#228b22', 10 }, -- green
  { '#7fffd4', '#008b8b', 6 }, -- aquamarine
  { '#b0c4de', '#483d8b', 4 }, -- steel blue
  { '#ffa07a', '#8b2252', 13 }, -- salmon
}

---@param opts { headline_colors?: boolean | table, highlights?: table<string, table> }
function M.apply(opts)
  local headlines = opts.headline_colors
  if headlines then
    local light = vim.o.background == 'light'
    for level, c in ipairs(type(headlines) == 'table' and headlines or M.headline_colors) do
      vim.api.nvim_set_hl(0, '@org.headline.level' .. level, { fg = light and c[2] or c[1], ctermfg = c[3], bold = level == 1 })
    end
  end
  for group, spec in pairs(opts.highlights or {}) do
    vim.api.nvim_set_hl(0, group, spec)
  end
end

---@param opts { headline_colors?: boolean | table, highlights?: table<string, table> }
function M.enable(opts)
  M.apply(opts)
  vim.api.nvim_create_autocmd({ 'ColorScheme', 'OptionSet' }, {
    group = vim.api.nvim_create_augroup('orgplus_colors', { clear = true }),
    callback = function(ev)
      if ev.event == 'ColorScheme' or ev.match == 'background' then
        M.apply(opts)
      end
    end,
  })
end

return M
