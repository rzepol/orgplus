-- Shows, at the end of a timestamp line of a zoned entry, what that time is
-- on this machine. Display only: the buffer text is never changed.
local tz = require('orgmode.objects.tz')

local M = {}

M.namespace = vim.api.nvim_create_namespace('orgplus_zone_times')
M.hl_group = 'Comment'

local function same_clock(a, b)
  return a.year == b.year and a.month == b.month and a.day == b.day and a.hour == b.hour and a.min == b.min
end

--- Text for a date written in the zone of its entry, as the machine's clock
--- has it; nil when that is what is written already.
---@param date table OrgDate as written
---@return string | nil
function M.describe(date)
  local written = date:as_time_range()
  local view = written:in_zone()
  local text = view:format('%H:%M')
  local same = same_clock(written, view)
  local finish = view:get_end()
  if finish then
    text = text .. '-' .. finish:format('%H:%M')
    local offset = view:get_end_day_offset()
    if offset > 0 then
      text = text .. '+' .. offset
    end
    local written_end = written:get_end()
    same = same and offset == 0 and written_end.hour == finish.hour and written_end.min == finish.min
  end
  if same then
    return nil
  end
  if view.day ~= written.day or view.month ~= written.month or view.year ~= written.year then
    text = view:format('%a %d ') .. text
  end
  local _, zone = tz.system()
  local _, abbreviation = zone:offset_at(view.timestamp)
  return ('→ %s %s'):format(text, abbreviation)
end

-- Keep only the last refresh. Values contain strings and relative line
-- numbers, never nodes or references back to the file.
local previous = setmetatable({}, { __mode = 'k' })

local function entry_annotations(headline, row)
  local out = {}
  if headline:get_zones() then
    for _, date in ipairs(headline:get_all_dates()) do
      -- The end of `<start>--<end>` is described with its start.
      if date.zoned and date.range and not date.is_date_range_end then
        local text = M.describe(date)
        if text then
          table.insert(out, { offset = date.range.start_line - row, text = text })
        end
      end
    end
  end
  return out
end

--- Compute the annotations for a parsed file.
---@param file OrgFile
---@return { line: integer, text: string }[] line is 1-based
function M.annotations(file)
  if not require('orgmode.config').org_use_timezone_property or file:is_archive_file() then
    return {}
  end
  local Headline = require('orgmode.files.headline')
  local outline = require('orgmode.files.outline')
  local _, zone = tz.system()
  local last = previous[file]
  local cached = last and last.zone == zone and last.entries or {}
  local entries, out = {}, {}
  -- TIMEZONE is never inherited. Query the current tree so splits, merges
  -- and moved subtrees use their new boundaries even after unsaved edits.
  for _, drawer in ipairs(file:get_ts_captures('(section property_drawer: (property_drawer) @drawer)')) do
    local section = drawer:parent()
    local node = section:field('headline')[1]
    if
      node
      and file:get_node_text(drawer):lower():find('timezone', 1, true)
      and not outline.is_inline_end(file:get_node_text(node))
    then
      -- Only this entry's heading, plan, drawer and body affect its times.
      local row = node:start()
      local body = section:field('body')[1] or drawer
      local finish, col = body:end_()
      local key = file:get_node_text(section, { row, 0, finish, col })
      local marks = cached[key] or entry_annotations(Headline:new(node, file), row)
      entries[key] = marks
      for _, mark in ipairs(marks) do
        table.insert(out, { line = row + mark.offset, text = mark.text })
      end
    end
  end
  previous[file] = { zone = zone, entries = entries }
  return out
end

--- Redraw the annotations of a buffer.
---@param bufnr? integer
function M.refresh(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_loaded(bufnr) then
    return
  end
  vim.api.nvim_buf_clear_namespace(bufnr, M.namespace, 0, -1)
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == '' then
    return
  end
  local ok, file = pcall(function()
    return require('orgmode').files:load_file_sync(name)
  end)
  if not ok or not file then
    return
  end
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  for _, a in ipairs(M.annotations(file)) do
    if a.line >= 1 and a.line <= line_count then
      vim.api.nvim_buf_set_extmark(bufnr, M.namespace, a.line - 1, 0, {
        virt_text = { { a.text, M.hl_group } },
        virt_text_pos = 'eol',
        hl_mode = 'combine',
      })
    end
  end
end

local pending = {}

--- Refresh shortly after the last change.
function M.schedule(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if pending[bufnr] then
    return
  end
  pending[bufnr] = true
  vim.defer_fn(function()
    pending[bufnr] = nil
    if vim.api.nvim_buf_is_valid(bufnr) then
      pcall(M.refresh, bufnr)
    end
  end, 150)
end

--- Keep org buffers annotated.
function M.enable()
  local group = vim.api.nvim_create_augroup('orgplus_zone_times', { clear = true })
  vim.api.nvim_create_autocmd({ 'BufWinEnter', 'BufWritePost', 'TextChanged', 'InsertLeave' }, {
    group = group,
    pattern = { '*.org', '*.org_archive' },
    callback = function(args)
      M.schedule(args.buf)
    end,
  })
end

return M
