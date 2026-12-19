-- Slides in Typst: a presentation without a slide package.
--
-- Entries at the frame level (`#+OPTIONS: H:n`, 1 unless set) start a new
-- page each, those above it get a page of their own with the title in its
-- middle, those below it are blocks on the slide. The work is done in the
-- Typst exporter. A slide package (Touying, Polylux) can be put on top with
-- `#+TYPST_HEADER:` lines.
local Typst = require('orgmode.export.typst')

local M = {}

---@param lines string[]
---@param opts? table see Ox.prepare
---@return string typst, table info
function M.export(lines, opts)
  opts = vim.tbl_extend('force', {}, opts or {})
  opts.backend = 'typst'
  opts.slides = true
  opts.defaults = vim.tbl_extend('keep', opts.defaults or {}, { H = 1, toc = false })
  return Typst.export(lines, opts)
end

return M
