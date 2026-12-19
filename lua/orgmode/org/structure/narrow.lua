-- Narrowing to a subtree: the rest of the buffer is hidden and the cursor
-- stays inside (Emacs: org-narrow-to-subtree, widen).
--
-- The hidden lines are still in the buffer. Commands that address the whole
-- buffer (`:%s`, `:g`) reach them; `gg` and `G` are remapped while narrowed.
local outline = require('orgmode.files.outline')

local M = {}

local ns = vim.api.nvim_create_namespace('orgplus_narrow')
local state = {} -- bufnr -> { first = mark id, last = mark id, win options, group }

local function current(buf)
  return (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
end

--- Visible range of a narrowed buffer, 1-based and inclusive; nil when not narrowed.
---@return integer | nil first, integer | nil last
function M.range(buf)
  buf = current(buf)
  local s = state[buf]
  if not s then
    return nil, nil
  end
  local first = vim.api.nvim_buf_get_extmark_by_id(buf, ns, s.first, {})[1]
  local last = vim.api.nvim_buf_get_extmark_by_id(buf, ns, s.last, {})[1]
  if not first or not last then
    return nil, nil
  end
  local count = vim.api.nvim_buf_line_count(buf)
  return math.min(first + 1, count), math.min(math.max(last, first + 1), count)
end

function M.is_narrowed(buf)
  return state[current(buf)] ~= nil
end

--- Redraw the hidden parts from the two boundary marks.
local function conceal(buf)
  local s = state[buf]
  for _, id in ipairs(s.hidden or {}) do
    pcall(vim.api.nvim_buf_del_extmark, buf, ns, id)
  end
  s.hidden = {}
  local first, last = M.range(buf)
  local count = vim.api.nvim_buf_line_count(buf)
  if first > 1 then
    table.insert(s.hidden, vim.api.nvim_buf_set_extmark(buf, ns, 0, 0, { end_row = first - 2, end_col = 0, conceal_lines = '' }))
  end
  if last < count then
    table.insert(s.hidden, vim.api.nvim_buf_set_extmark(buf, ns, last, 0, { end_row = count - 1, end_col = 0, conceal_lines = '' }))
  end
end

local function clamp(buf)
  local first, last = M.range(buf)
  if not first then
    return
  end
  local pos = vim.api.nvim_win_get_cursor(0)
  if pos[1] < first then
    vim.api.nvim_win_set_cursor(0, { first, 0 })
  elseif pos[1] > last then
    vim.api.nvim_win_set_cursor(0, { last, 0 })
  end
end

--- Show only lines FIRST..LAST of the buffer.
function M.narrow_to(first, last, buf)
  buf = current(buf)
  if state[buf] then
    M.widen(buf)
  end
  local win = vim.api.nvim_get_current_win()
  local s = {
    win = win,
    conceallevel = vim.wo[win].conceallevel,
    concealcursor = vim.wo[win].concealcursor,
    group = vim.api.nvim_create_augroup('orgplus_narrow_' .. buf, { clear = true }),
  }
  -- The first mark sits on the heading and moves with it; the second is on
  -- the line after the region, so text added at its end stays inside.
  s.first = vim.api.nvim_buf_set_extmark(buf, ns, first - 1, 0, { right_gravity = false })
  s.last = vim.api.nvim_buf_set_extmark(buf, ns, last, 0, { right_gravity = true, strict = false })
  state[buf] = s
  vim.wo[win].conceallevel = math.max(vim.wo[win].conceallevel, 2)
  vim.wo[win].concealcursor = 'nvic'
  conceal(buf)

  vim.api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI' }, {
    group = s.group,
    buffer = buf,
    callback = function()
      clamp(buf)
    end,
  })
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI' }, {
    group = s.group,
    buffer = buf,
    callback = function()
      if state[buf] then
        conceal(buf)
      end
    end,
  })
  vim.api.nvim_create_autocmd('BufUnload', {
    group = s.group,
    buffer = buf,
    callback = function()
      state[buf] = nil
    end,
  })
  -- gg and G stay inside the region, also as the motion of an operator.
  for _, key in ipairs({ 'gg', 'G' }) do
    vim.keymap.set({ 'n', 'x', 'o' }, key, function()
      if vim.v.count > 0 then
        return key
      end
      local a, b = M.range(buf)
      return (key == 'gg' and a or b) .. 'G'
    end, { buffer = buf, expr = true, desc = 'org narrowed: ' .. key })
  end
  vim.b[buf].org_narrowed = true
  clamp(buf)
end

--- Narrow to the subtree of the entry the cursor is in.
function M.narrow(buf)
  buf = current(buf)
  local lines = outline.buf_lines(buf)
  local head = outline.heading_above(lines, vim.fn.line('.'))
  if not head then
    return vim.notify('[org] Before the first heading', vim.log.levels.WARN)
  end
  vim.cmd('silent! normal! zv')
  M.narrow_to(head, outline.subtree_end(lines, head), buf)
  vim.api.nvim_echo({ { 'Narrowed to subtree' } }, false, {})
end

--- The lines of the block or element around line ROW: a `#+begin_` block
--- with its two marker lines, a drawer, a table, a list, or else the
--- paragraph (Emacs: org-narrow-to-block, org-narrow-to-element).
---@param lines string[]
---@param row integer
---@return integer|nil first, integer|nil last, string|nil kind
function M.element_range(lines, row)
  local function is_heading(line)
    return line:match('^%*+ ') ~= nil
  end
  if not lines[row] or is_heading(lines[row]) then
    return nil, nil, nil
  end
  -- the entry the line is in bounds the search
  local top, bottom = 1, #lines
  for j = row, 1, -1 do
    if is_heading(lines[j]) then
      top = j + 1
      break
    end
  end
  for j = row, #lines do
    if is_heading(lines[j]) then
      bottom = j - 1
      break
    end
  end
  -- a block or a drawer around the line
  for j = row, top, -1 do
    local low = lines[j]:lower()
    local name = low:match('^%s*#%+begin_(%S+)')
    local drawer = not name and lines[j]:match('^%s*:([%w_-]+):%s*$')
    if j < row and (low:match('^%s*#%+end_') or low:match('^%s*:end:%s*$')) then
      break
    end
    if name or (drawer and drawer:lower() ~= 'end') then
      local closing = name and ('^%s*#%+end_' .. vim.pesc(name)) or '^%s*:end:%s*$'
      for k = j + 1, bottom do
        if lines[k]:lower():match(closing) then
          if k >= row then
            return j, k, name and 'block' or 'drawer'
          end
          break
        end
      end
      break
    end
  end
  local function grow(test)
    local first, last = row, row
    while first > top and test(lines[first - 1]) do
      first = first - 1
    end
    while last < bottom and test(lines[last + 1]) do
      last = last + 1
    end
    return first, last
  end
  if lines[row]:match('^%s*|') then
    local first, last = grow(function(line)
      return line:match('^%s*|') ~= nil
    end)
    -- the formulas belong to the table
    while last < bottom and lines[last + 1]:match('^%s*#%+[Tt][Bb][Ll][Ff][Mm]:') do
      last = last + 1
    end
    return first, last, 'table'
  end
  local function is_item(line)
    return line:match('^%s*[-+] ') ~= nil or line:match('^%s+%* ') ~= nil or line:match('^%s*%d+[.)] ') ~= nil
  end
  -- a list: from its first item to the last line that belongs to it
  local item_row
  for j = row, top, -1 do
    if lines[j]:match('^%s*$') and (lines[j - 1] or ''):match('^%s*$') then
      break
    end
    if is_item(lines[j]) then
      item_row = j
      if #lines[j]:match('^%s*') == 0 then
        break
      end
    elseif not lines[j]:match('^%s') and not lines[j]:match('^%s*$') then
      break
    end
  end
  if item_row and (is_item(lines[row]) or lines[row]:match('^%s') or lines[row]:match('^%s*$')) then
    local indent = #lines[item_row]:match('^%s*')
    local first = item_row
    while first > top do
      local above = lines[first - 1]
      if is_item(above) and #above:match('^%s*') <= indent then
        indent = #above:match('^%s*')
        first = first - 1
      elseif above:match('^%s*$') or #above:match('^%s*') > indent then
        if above:match('^%s*$') and (lines[first - 2] or ''):match('^%s*$') then
          break
        end
        first = first - 1
      else
        break
      end
    end
    while first < row and not is_item(lines[first]) do
      first = first + 1
    end
    local last = first
    for j = first + 1, bottom do
      local line = lines[j]
      if line:match('^%s*$') then
        if (lines[j + 1] or ''):match('^%s*$') or j == bottom then
          break
        end
      elseif is_item(line) and #line:match('^%s*') >= indent then
        last = j
      elseif #line:match('^%s*') > indent then
        last = j
      else
        break
      end
    end
    if row >= first and row <= last then
      return first, last, 'list'
    end
  end
  if lines[row]:match('^%s*$') then
    return nil, nil, nil
  end
  local first, last = grow(function(line)
    return not line:match('^%s*$') and not line:match('^%s*|') and not line:lower():match('^%s*#%+begin_') and not line:lower():match('^%s*#%+end_')
  end)
  return first, last, 'paragraph'
end

--- Narrow to the block or element the cursor is in.
function M.narrow_element(buf)
  buf = current(buf)
  local lines = outline.buf_lines(buf)
  local first, last, kind = M.element_range(lines, vim.fn.line('.'))
  if not first then
    return vim.notify('[org] No block or element at the cursor', vim.log.levels.WARN)
  end
  vim.cmd('silent! normal! zv')
  M.narrow_to(first, last, buf)
  vim.api.nvim_echo({ { 'Narrowed to ' .. kind } }, false, {})
end

function M.toggle_element(buf)
  if M.is_narrowed(buf) then
    M.widen(buf)
    vim.api.nvim_echo({ { 'Widened' } }, false, {})
  else
    M.narrow_element(buf)
  end
end

function M.widen(buf)
  buf = current(buf)
  local s = state[buf]
  if not s then
    return
  end
  state[buf] = nil
  pcall(vim.api.nvim_del_augroup_by_id, s.group)
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    for _, key in ipairs({ 'gg', 'G' }) do
      pcall(vim.keymap.del, { 'n', 'x', 'o' }, key, { buffer = buf })
    end
    vim.b[buf].org_narrowed = nil
  end
  if vim.api.nvim_win_is_valid(s.win) then
    vim.wo[s.win].conceallevel = s.conceallevel
    vim.wo[s.win].concealcursor = s.concealcursor
  end
end

function M.toggle(buf)
  if M.is_narrowed(buf) then
    M.widen(buf)
    vim.api.nvim_echo({ { 'Widened' } }, false, {})
  else
    M.narrow(buf)
  end
end

return M
