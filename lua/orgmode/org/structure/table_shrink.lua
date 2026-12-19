-- Shrunk table columns (Emacs: org-table-toggle-column-width, C-c TAB).
--
-- A column with a width cookie `<N>` is shown N characters wide, followed
-- by `…`; a column without one is shown as `…` alone. Nothing is changed in
-- the file: the rest of each field is concealed. The line of the cursor
-- shows the whole field in insert mode, so a field is edited as usual.
local Table = require('orgmode.org.structure.table')

local M = {}

M.indicator = '…'

local ns = vim.api.nvim_create_namespace('orgplus_table_shrink')
local anchors = vim.api.nvim_create_namespace('orgplus_table_shrink_anchor')

---bufnr -> { [anchor extmark id] = { [column] = true } }
local state = {}

---The fields of a table line: byte ranges between the separators.
---@param line string
---@return { from: integer, to: integer }[] 0-based, end exclusive
function M.fields(line)
  local rule = line:match('^%s*|%-') ~= nil
  local out = {}
  local start
  for i = 1, #line do
    local ch = line:sub(i, i)
    if ch == '|' or (rule and start and ch == '+') then
      if start then
        table.insert(out, { from = start, to = i - 1 })
      end
      start = i
    end
  end
  return out
end

---The width of the cookie of each column that has one.
---@param lines string[] the lines of one table
---@return table<integer, integer>
function M.cookies(lines)
  local widths = {}
  for _, line in ipairs(lines) do
    if not line:match('^%s*|%-') then
      for column, field in ipairs(M.fields(line)) do
        local width = vim.trim(line:sub(field.from + 1, field.to)):match('^<[lrc]?(%d+)>$')
        if width and not widths[column] then
          widths[column] = tonumber(width)
        end
      end
    end
  end
  return widths
end

---What to conceal of one field so that WIDTH characters and the indicator
---are left.
---@param line string
---@param field { from: integer, to: integer }
---@param width integer
---@return { from: integer, to: integer, char: string }[] byte ranges, 0-based, end exclusive
function M.conceal_ranges(line, field, width)
  local inside = line:sub(field.from + 1, field.to)
  local chars = vim.fn.strchars(inside)
  -- a field no wider than what is shown stays as it is
  if chars <= width + 2 then
    return {}
  end
  if line:match('^%s*|%-') then
    return { { from = field.from + 1 + width, to = field.to, char = M.indicator } }
  end
  local lead = #inside:match('^%s*')
  local text = vim.trim(inside)
  local length = vim.fn.strchars(text)
  local out = {}
  if length == 0 then
    table.insert(out, { from = field.from + 1 + width, to = field.to, char = M.indicator })
  elseif length >= width then
    -- the text from its start; the blanks before it but one are hidden
    if lead > 1 then
      table.insert(out, { from = field.from + 1, to = field.from + lead, char = '' })
    end
    local shown = #vim.fn.strcharpart(text, 0, width)
    table.insert(out, { from = field.from + lead + shown, to = field.to, char = M.indicator })
  else
    -- the whole text with blanks around it, those before it first
    local missing = width - length
    local before = lead - 1
    local text_end = field.from + lead + #text
    if before >= missing then
      if before > missing then
        table.insert(out, { from = field.from + 1, to = field.from + lead - missing, char = '' })
      end
      table.insert(out, { from = text_end, to = field.to, char = M.indicator })
    else
      table.insert(out, { from = text_end + (missing - before), to = field.to, char = M.indicator })
    end
  end
  return out
end

---What a line looks like with the ranges concealed (for tests and messages).
---@param line string
---@param ranges { from: integer, to: integer, char: string }[]
---@return string
function M.shown(line, ranges)
  table.sort(ranges, function(a, b)
    return a.from < b.from
  end)
  local out, at = {}, 0
  for _, range in ipairs(ranges) do
    table.insert(out, line:sub(at + 1, range.from))
    table.insert(out, range.char)
    at = range.to
  end
  table.insert(out, line:sub(at + 1))
  return table.concat(out)
end

---Draw the shrunk columns of a buffer again.
---@param buf integer
function M.refresh(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    state[buf] = nil
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local tables = state[buf]
  if not tables then
    return
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local drawn = {}
  for id, columns in pairs(tables) do
    local mark = vim.api.nvim_buf_get_extmark_by_id(buf, anchors, id, {})
    local first, last = nil, nil
    if mark[1] then
      first, last = Table.bounds(lines, mark[1] + 1)
    end
    if not first or drawn[first] or next(columns) == nil then
      -- the table is gone, or two anchors ended up in one table
      if first and drawn[first] and next(columns) ~= nil then
        for column in pairs(columns) do
          tables[drawn[first]][column] = true
        end
      end
      vim.api.nvim_buf_del_extmark(buf, anchors, id)
      tables[id] = nil
    else
      drawn[first] = id
      local cookies = M.cookies(vim.list_slice(lines, first, last))
      for row = first, last do
        local fields = M.fields(lines[row])
        for column in pairs(columns) do
          local field = fields[column]
          if field then
            for _, range in ipairs(M.conceal_ranges(lines[row], field, cookies[column] or 0)) do
              vim.api.nvim_buf_set_extmark(buf, ns, row - 1, range.from, { end_col = range.to, conceal = range.char })
            end
          end
        end
      end
    end
  end
  if next(tables) == nil then
    state[buf] = nil
    require('orgmode.org.structure.conceal_win').release(buf, 'table_shrink')
  else
    require('orgmode.org.structure.conceal_win').acquire(buf, 'table_shrink')
  end
end

local attached = {}

local function attach(buf)
  if attached[buf] then
    return
  end
  attached[buf] = true
  local group = vim.api.nvim_create_augroup('orgplus_table_shrink_' .. buf, { clear = true })
  vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI', 'InsertLeave' }, {
    group = group,
    buffer = buf,
    callback = function()
      if state[buf] then
        M.refresh(buf)
      end
    end,
  })
  vim.api.nvim_create_autocmd('BufWipeout', {
    group = group,
    buffer = buf,
    callback = function()
      state[buf] = nil
      attached[buf] = nil
    end,
  })
end

---The shrunk columns of the table that line ROW (1-based) is in, with the
---anchor they are kept under; made when missing and CREATE is set.
local function entry_of(buf, lines, row, create)
  local first = Table.bounds(lines, row)
  if not first then
    return nil
  end
  state[buf] = state[buf] or {}
  for id, columns in pairs(state[buf]) do
    local mark = vim.api.nvim_buf_get_extmark_by_id(buf, anchors, id, {})
    if mark[1] and Table.bounds(lines, mark[1] + 1) == first then
      return columns, id
    end
  end
  if not create then
    if next(state[buf]) == nil then
      state[buf] = nil
    end
    return nil
  end
  local id = vim.api.nvim_buf_set_extmark(buf, anchors, first - 1, 0, {})
  state[buf][id] = {}
  attach(buf)
  return state[buf][id], id
end

---Whether a column of the table at ROW is shrunk.
---@return boolean
function M.is_shrunk(buf, row, column)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local columns = entry_of(buf, lines, row, false)
  return columns ~= nil and columns[column] == true
end

---Shrink or expand one column of the table at ROW.
---@param buf integer
---@param row integer 1-based
---@param column integer
---@return boolean|nil shrunk nil when ROW is not in a table
function M.toggle_column(buf, row, column)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local columns = entry_of(buf, lines, row, true)
  if not columns then
    return nil
  end
  columns[column] = not columns[column] or nil
  M.refresh(buf)
  return columns[column] == true
end

---Shrink every column of the table at ROW that has a width cookie.
---@return integer|nil count nil when ROW is not in a table
function M.shrink_table(buf, row)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local first, last = Table.bounds(lines, row)
  if not first then
    return nil
  end
  local count = 0
  local cookies = M.cookies(vim.list_slice(lines, first, last))
  if next(cookies) then
    local columns = entry_of(buf, lines, row, true)
    for column in pairs(cookies) do
      columns[column] = true
      count = count + 1
    end
  end
  M.refresh(buf)
  return count
end

---Show every column of the table at ROW in full again.
---@return boolean had whether any column was shrunk
function M.expand_table(buf, row)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local columns = entry_of(buf, lines, row, false)
  if not columns then
    return false
  end
  local had = next(columns) ~= nil
  for column in pairs(columns) do
    columns[column] = nil
  end
  M.refresh(buf)
  return had
end

---Shrink the columns with a width cookie of every table of the buffer
---(Emacs: org-startup-shrink-all-tables, `#+STARTUP: shrink`).
---@return integer tables
function M.shrink_all(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local row, tables = 1, 0
  while row <= #lines do
    local first, last = Table.bounds(lines, row)
    if first then
      if (M.shrink_table(buf, first) or 0) > 0 then
        tables = tables + 1
      end
      row = last + 1
    else
      row = row + 1
    end
  end
  return tables
end

---Whether the buffer asks for shrunk tables when it is opened.
function M.wanted_at_startup(buf)
  local wanted = require('orgmode.config').org_startup_shrink_all_tables == true
  for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, math.min(vim.api.nvim_buf_line_count(buf), 200), false)) do
    local words = line:match('^#%+[Ss][Tt][Aa][Rr][Tt][Uu][Pp]:%s*(.*)$')
    if words then
      for word in words:gmatch('%S+') do
        if word == 'shrink' then
          wanted = true
        elseif word == 'noshrink' then
          wanted = false
        end
      end
    end
  end
  return wanted
end

local function echo(message)
  vim.api.nvim_echo({ { message } }, false, {})
end

---Key: shrink or expand the column at the cursor.
function M.toggle_at_cursor()
  local buf = vim.api.nvim_get_current_buf()
  local cursor = vim.api.nvim_win_get_cursor(0)
  local line = vim.api.nvim_get_current_line()
  if not Table.is_table_line(line) then
    return echo('Not in a table')
  end
  local column = Table.column_at(line, cursor[2])
  local shrunk = M.toggle_column(buf, cursor[1], column)
  echo(('Column %d %s'):format(column, shrunk and 'shrunk' or 'expanded'))
end

---Key: shrink the columns with a width cookie of the table at the cursor,
---or expand the table when it has a shrunk column.
function M.toggle_table_at_cursor()
  local buf = vim.api.nvim_get_current_buf()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  if not Table.is_table_line(vim.api.nvim_get_current_line()) then
    return echo('Not in a table')
  end
  if M.expand_table(buf, row) then
    return echo('Table expanded')
  end
  local count = M.shrink_table(buf, row)
  if count == 0 then
    return echo('No column of this table has a width cookie such as <10>')
  end
  echo(('%d column%s shrunk'):format(count, count == 1 and '' or 's'))
end

return M
