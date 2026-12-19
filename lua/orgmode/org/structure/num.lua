-- Numbers shown in front of heading titles ("1.2 Title"), as virtual text:
-- the file is not changed (Emacs: org-num-mode).
local outline = require('orgmode.files.outline')

local M = {}

M.config = {
  -- Number headings in every org buffer from the start (Emacs:
  -- org-startup-numerated). `#+STARTUP: num` / `nonum` decide per file.
  startup = false,
  max_level = nil, -- deeper headings are not numbered
  skip_tags = {}, -- headings with one of these tags, and their subtrees
  skip_commented = false, -- COMMENT headings
  skip_unnumbered = false, -- headings with a non-nil UNNUMBERED property
  skip_footnotes = false, -- the "Footnotes" heading
  -- Text shown for a list of numbers.
  format = function(numbers)
    return table.concat(numbers, '.') .. ' '
  end,
}

local ns = vim.api.nvim_create_namespace('orgplus_num')

--- Whether the heading on line I has a non-nil UNNUMBERED property.
local function unnumbered(lines, i)
  local value = outline.properties(lines, i).UNNUMBERED
  return value ~= nil and value ~= 'nil'
end

--- Numbers of every numbered heading in LINES.
---@param lines string[]
---@param opts? table fields of M.config
---@return table<integer, integer[]> numbers by line
function M.numbering(lines, opts)
  opts = vim.tbl_extend('force', M.config, opts or {})
  local skip_tags = {}
  for _, tag in ipairs(opts.skip_tags or {}) do
    skip_tags[tag] = true
  end
  local out = {}
  local current = {} -- numbers of the last numbered heading, top level first
  local skip_level
  for i, line in ipairs(lines) do
    local level = outline.level(line)
    if level and not (opts.max_level and level > opts.max_level) then
      local title, _, _, tags = outline.parts(line)
      local skip = (opts.skip_footnotes and title == 'Footnotes')
        or (opts.skip_commented and (title == 'COMMENT' or title:match('^COMMENT%s') ~= nil))
        or (opts.skip_unnumbered and unnumbered(lines, i))
      if not skip and tags then
        for tag in tags:gmatch('[^:]+') do
          skip = skip or skip_tags[tag] == true
        end
      end
      if skip_level and level > skip_level then
        -- inside a skipped subtree
      elseif skip then
        skip_level = level
      else
        skip_level = nil
        if #current == 0 then
          for n = 1, level - 1 do
            current[n] = 0
          end
          current[level] = 1
        elseif level <= #current then
          for n = #current, level + 1, -1 do
            current[n] = nil
          end
          current[level] = current[level] + 1
        else
          for n = #current + 1, level - 1 do
            current[n] = 0
          end
          current[level] = 1
        end
        out[i] = vim.deepcopy(current)
      end
    end
  end
  return out
end

local attached = {} -- bufnr -> true while numbering is on
local pending = {}

function M.render(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    attached[buf] = nil
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  if not attached[buf] then
    return
  end
  local lines = outline.buf_lines(buf)
  for lnum, numbers in pairs(M.numbering(lines)) do
    local level = outline.level(lines[lnum])
    vim.api.nvim_buf_set_extmark(buf, ns, lnum - 1, level + 1, {
      virt_text = { { M.config.format(numbers), ('@org.headline.level%d'):format((level - 1) % 8 + 1) } },
      virt_text_pos = 'inline',
      right_gravity = false,
    })
  end
end

local function schedule(buf)
  if pending[buf] then
    return
  end
  pending[buf] = true
  vim.schedule(function()
    pending[buf] = nil
    M.render(buf)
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
    on_lines = function()
      if not attached[buf] then
        return true
      end
      schedule(buf)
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

--- Numbers shown in BUF, as { [line] = text }; for tests.
function M.shown(buf)
  local out = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf or 0, ns, 0, -1, { details = true })) do
    out[mark[2] + 1] = mark[4].virt_text[1][1]
  end
  return out
end

return M
