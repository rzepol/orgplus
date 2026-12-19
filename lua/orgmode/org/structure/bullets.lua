-- A bullet shown in place of the stars of a heading (Emacs: org-bullets).
-- The last star is drawn as the bullet of its level and the stars before it
-- as spaces. Display only: the file keeps its stars.
local outline = require('orgmode.files.outline')

local M = {}

M.config = {
  -- Show bullets in every org buffer.
  startup = true,
  -- One per level, used again from the start for deeper levels.
  symbols = { '◉', '○', '✸', '✿' },
}

local ns = vim.api.nvim_create_namespace('orgplus_bullets')

--- What is shown over the stars of each heading in LINES.
---@param lines string[]
---@param symbols? string[]
---@return table<integer, string> text by line
function M.bullets(lines, symbols)
  symbols = symbols or M.config.symbols
  local out = {}
  if #symbols == 0 then
    return out
  end
  for i, line in ipairs(lines) do
    local level = outline.level(line)
    if level then
      out[i] = (' '):rep(level - 1) .. symbols[(level - 1) % #symbols + 1]
    end
  end
  return out
end

local attached = {} -- bufnr -> true while bullets are on
local pending = {}

function M.render(buf, first, last)
  first, last = first or 0, last or -1
  if not vim.api.nvim_buf_is_valid(buf) then
    attached[buf] = nil
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, ns, first, last)
  if not attached[buf] then
    return
  end
  local lines = vim.api.nvim_buf_get_lines(buf, first, last, false)
  for lnum, text in pairs(M.bullets(lines)) do
    local level = outline.level(lines[lnum])
    vim.api.nvim_buf_set_extmark(buf, ns, first + lnum - 1, 0, {
      virt_text = { { text, ('@org.headline.level%d'):format((level - 1) % 8 + 1) } },
      virt_text_pos = 'overlay',
      hl_mode = 'combine',
    })
  end
end

-- Coalesce replacements within a redraw. If rows shifted, refresh all
-- bullets so the pending range and any displaced marks remain correct.
local function schedule(buf, first, last)
  first, last = first or 0, last or -1
  local range = pending[buf]
  if range then
    range.first = math.min(range.first, first)
    range.last = (last == -1 or range.last == -1) and -1 or math.max(range.last, last)
    return
  end
  range = { first = first, last = last }
  pending[buf] = range
  vim.schedule(function()
    pending[buf] = nil
    M.render(buf, range.first, range.last)
  end)
end

function M.is_enabled(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  return attached[buf] == true
end

function M.enable(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  if attached[buf] then
    return
  end
  attached[buf] = true
  vim.api.nvim_buf_attach(buf, false, {
    on_lines = function(_, _, _, first, old_end, new_end)
      if not attached[buf] then
        return true
      end
      if old_end == new_end then
        -- A whole-line replacement can move a mark to the next row.
        schedule(buf, first, new_end + 1)
      else
        schedule(buf)
      end
    end,
    on_reload = function()
      schedule(buf)
    end,
    on_detach = function()
      attached[buf] = nil
    end,
  })
  M.render(buf)
end

function M.disable(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  attached[buf] = nil
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  end
end

function M.toggle(buf)
  if M.is_enabled(buf) then
    M.disable(buf)
  else
    M.enable(buf)
  end
end

--- Bullets shown in BUF, as { [line] = text }; for tests.
function M.shown(buf)
  local out = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf or 0, ns, 0, -1, { details = true })) do
    out[mark[2] + 1] = mark[4].virt_text[1][1]
  end
  return out
end

return M
