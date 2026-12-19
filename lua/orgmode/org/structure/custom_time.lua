-- Timestamps shown in another format (Emacs: org-display-custom-times,
-- org-time-stamp-custom-formats, C-c C-x C-t). Display only: the file keeps
-- the standard form, and the brackets stay as they are.
local config = require('orgmode.config')

local M = {}

local ns = vim.api.nvim_create_namespace('orgplus_custom_time')

---@return string[] { for a date, for a date with a time }
function M.formats()
  local f = config.org_time_stamp_custom_formats or {}
  return { f[1] or '%m/%d/%y %a', f[2] or '%m/%d/%y %a %H:%M' }
end

--- The length of what stays as written at the end of a timestamp: the end
--- of a time range and a repeater, as Emacs leaves them.
local function kept_tail(inner)
  local tail = 0
  local rest = inner
  local repeater = rest:match('( [.+]?%+%d+[hdwmy]/%d+[hdwmy])$') or rest:match('( [.+]?%+%d+[hdwmy])$')
  if repeater then
    tail = tail + #repeater
    rest = rest:sub(1, #rest - #repeater)
  end
  local range_end = rest:match('(%-%d+:%d+)$')
  if range_end then
    tail = tail + #range_end
  end
  return tail
end

---What is shown for each timestamp of LINE.
---@param line string
---@param formats? string[]
---@return { from: integer, to: integer, text: string }[] columns are 0-based, `to` exclusive
function M.spans(line, formats)
  formats = formats or M.formats()
  local out = {}
  local init = 1
  while true do
    local s, e, open, inner, close = line:find('([<%[])(%d%d%d%d%-%d%d?%-%d%d?[^>%]\n]*)([>%]])', init)
    if not s then
      break
    end
    init = e + 1
    -- Emacs does not ask for the two brackets to be of one kind
    if open and close then
      local year, month, day = inner:match('^(%d%d%d%d)%-(%d%d?)%-(%d%d?)')
      local hour, min = inner:match('^%S+%s+%S-%s*(%d%d?):(%d%d)')
      if not hour then
        hour, min = inner:match('^%S+%s+(%d%d?):(%d%d)')
      end
      local ok, text = pcall(function()
        local time = os.time({
          year = tonumber(year),
          month = tonumber(month),
          day = tonumber(day),
          hour = tonumber(hour) or 0,
          min = tonumber(min) or 0,
          sec = 0,
        })
        return os.date(hour and formats[2] or formats[1], time)
      end)
      if ok and type(text) == 'string' then
        table.insert(out, { from = s, to = e - 1 - kept_tail(inner), text = text })
      end
    end
  end
  return out
end

local attached = {} -- bufnr -> true while the display is on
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
  local formats = M.formats()
  for lnum, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    if line:find('%d%d%d%d%-%d') then
      for _, span in ipairs(M.spans(line, formats)) do
        vim.api.nvim_buf_set_extmark(buf, ns, lnum - 1, span.from, {
          end_col = span.to,
          conceal = '',
        })
        vim.api.nvim_buf_set_extmark(buf, ns, lnum - 1, span.from, {
          virt_text = { { span.text, '@org.timestamp.active' } },
          virt_text_pos = 'inline',
          hl_mode = 'combine',
        })
      end
    end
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

--- The written form must be hidden for the other one to take its place.
local function set_window(buf, on)
  local win = require('orgmode.org.structure.conceal_win')
  if on then
    win.acquire(buf, 'custom_time')
  else
    win.release(buf, 'custom_time')
  end
end

function M.is_enabled(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  return attached[buf] == true
end

function M.enable(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  set_window(buf, true)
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
  set_window(buf, false)
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  end
end

function M.toggle(buf)
  if M.is_enabled(buf) then
    M.disable(buf)
    vim.api.nvim_echo({ { 'Time stamp overlays removed' } }, false, {})
  else
    M.enable(buf)
    vim.api.nvim_echo({ { 'Time stamps are overlaid with custom format' } }, false, {})
  end
end

--- What is shown in BUF, as a list of { line, from, to, text }; for tests.
function M.shown(buf)
  local out = {}
  local hidden = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf or 0, ns, 0, -1, { details = true })) do
    local key = mark[2] .. ':' .. mark[3]
    if mark[4].end_col then
      hidden[key] = mark[4].end_col
    end
  end
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf or 0, ns, 0, -1, { details = true })) do
    if mark[4].virt_text then
      table.insert(out, { line = mark[2] + 1, from = mark[3], to = hidden[mark[2] .. ':' .. mark[3]], text = mark[4].virt_text[1][1] })
    end
  end
  return out
end

return M
