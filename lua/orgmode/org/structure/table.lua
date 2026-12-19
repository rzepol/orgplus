-- Editing the structure of a table: moving, inserting and deleting rows and
-- columns, rules, sorting, and making a table from plain lines (Emacs:
-- org-table-move-column, org-table-insert-row, org-table-sort-lines, ...).
--
-- A table is handled as a list of rows; a row is the list of its cells, or
-- the string 'hr' for a rule. The functions up to `render` take and return
-- such lists and know nothing of buffers.
local M = {}

---@alias OrgTableRows (string[] | 'hr')[]

---@param line string | nil
---@return boolean
function M.is_table_line(line)
  return line ~= nil and line:match('^%s*|') ~= nil
end

--- First and last line of the table that line I belongs to.
---@param lines string[]
---@param i integer
---@return integer | nil, integer | nil
function M.bounds(lines, i)
  if not M.is_table_line(lines[i]) then
    return nil, nil
  end
  local first, last = i, i
  while M.is_table_line(lines[first - 1]) do
    first = first - 1
  end
  while M.is_table_line(lines[last + 1]) do
    last = last + 1
  end
  return first, last
end

--- The rows of a table and the indentation of its first line.
---@param lines string[]
---@return OrgTableRows, string
function M.parse(lines)
  local rows = {}
  for _, line in ipairs(lines) do
    local body = line:gsub('^%s*|', '', 1)
    if body:match('^%-') then
      table.insert(rows, 'hr')
    else
      body = body:gsub('|%s*$', '', 1)
      local cells = {}
      for cell in (body .. '|'):gmatch('([^|]*)|') do
        table.insert(cells, vim.trim(cell))
      end
      table.insert(rows, cells)
    end
  end
  return rows, (lines[1] or ''):match('^%s*')
end

--- Number of columns: that of the widest row.
function M.width(rows)
  local width = 0
  for _, row in ipairs(rows) do
    if row ~= 'hr' then
      width = math.max(width, #row)
    end
  end
  return width
end

--- Give every row the same number of cells.
local function square(rows)
  local width = math.max(M.width(rows), 1)
  local out = {}
  for _, row in ipairs(rows) do
    if row == 'hr' then
      table.insert(out, 'hr')
    else
      local cells = vim.list_slice(row)
      for c = #cells + 1, width do
        cells[c] = ''
      end
      table.insert(out, cells)
    end
  end
  return out, width
end

--- The lines of a table, aligned as the editor aligns tables elsewhere.
---@param rows OrgTableRows
---@param indent? string
---@return string[]
function M.render(rows, indent)
  local squared = square(rows)
  local Table = require('orgmode.files.elements.table')
  local lines = Table.from_list(squared, 1, 1):draw()
  return vim.tbl_map(function(line)
    return (indent or '') .. line
  end, lines)
end

--- Column of the table that byte column COL (0-based) of LINE is in.
---@return integer
function M.column_at(line, col)
  local count = 0
  local seen_first = false
  for i = 1, math.min(col + 1, #line) do
    local ch = line:sub(i, i)
    if ch == '|' or (seen_first and ch == '+' and line:match('^%s*|%-')) then
      count = count + 1
      seen_first = true
    end
  end
  return math.max(count, 1)
end

--- Byte column (0-based) where the text of cell C starts in a rendered LINE.
function M.cell_col(line, c)
  local count = 0
  for i = 1, #line do
    local ch = line:sub(i, i)
    if ch == '|' or (count > 0 and ch == '+' and line:match('^%s*|%-')) then
      count = count + 1
      if count == c then
        return math.min(i + 1, math.max(#line - 1, 0))
      end
    end
  end
  return 0
end

-- Each operation returns the new rows and where the cursor belongs (row,
-- column), or nil and a message when it cannot be done.

---@param delta integer -1 left, 1 right
function M.move_column(rows, r, c, delta)
  local out, width = square(rows)
  local target = c + delta
  if c < 1 or c > width or target < 1 or target > width then
    return nil, 'cannot move the column further'
  end
  for _, row in ipairs(out) do
    if row ~= 'hr' then
      row[c], row[target] = row[target], row[c]
    end
  end
  return out, r, target
end

function M.delete_column(rows, r, c)
  local out, width = square(rows)
  if c < 1 or c > width then
    return nil, 'no such column'
  end
  if width == 1 then
    return nil, 'this is the only column; delete the lines to remove the table'
  end
  for _, row in ipairs(out) do
    if row ~= 'hr' then
      table.remove(row, c)
    end
  end
  return out, r, math.min(c, width - 1)
end

--- A new, empty column to the left of column C.
function M.insert_column(rows, r, c)
  local out, width = square(rows)
  c = math.max(1, math.min(c, width + 1))
  for _, row in ipairs(out) do
    if row ~= 'hr' then
      table.insert(row, c, '')
    end
  end
  return out, r, c
end

---@param delta integer -1 up, 1 down
function M.move_row(rows, r, c, delta)
  local out = square(rows)
  local target = r + delta
  if target < 1 or target > #out then
    return nil, 'cannot move the row further'
  end
  out[r], out[target] = out[target], out[r]
  return out, target, c
end

function M.delete_row(rows, r, c)
  local out = square(rows)
  if #out == 1 then
    return nil, 'this is the only row; delete the line to remove the table'
  end
  table.remove(out, r)
  return out, math.min(r, #out), c
end

--- A new, empty row above row R; the cursor goes to its first cell.
function M.insert_row(rows, r)
  local out, width = square(rows)
  local cells = {}
  for i = 1, width do
    cells[i] = ''
  end
  table.insert(out, r, cells)
  return out, r, 1
end

--- A rule below row R.
function M.insert_hline(rows, r, c)
  local out = square(rows)
  table.insert(out, r + 1, 'hr')
  return out, r, c
end

local function number_of(cell)
  local text = cell:gsub(',', '')
  return tonumber(text:match('^%s*([%+%-]?%d*%.?%d+[eE]?[%+%-]?%d*)')) or tonumber(text:match('^%s*[%+%-]?%d+')) or 0
end

--- A cell as a time: an org timestamp, or a clock or duration `H:MM[:SS]`.
local function time_of(cell)
  local y, m, d = cell:match('(%d%d%d%d)%-(%d%d)%-(%d%d)')
  if y then
    local tz = require('orgmode.objects.tz')
    local h, mi = cell:match('%d%d%d%d%-%d%d%-%d%d[^%d]*(%d%d?):(%d%d)')
    return tz.days_from_civil(tonumber(y), tonumber(m), tonumber(d)) * 86400 + (tonumber(h) or 0) * 3600 + (tonumber(mi) or 0) * 60
  end
  local h, mi, s = cell:match('(%d+):(%d%d):?(%d*)')
  if h then
    return tonumber(h) * 3600 + tonumber(mi) * 60 + (tonumber(s) or 0)
  end
  return 0
end

--- Sort the rows around row R (up to the rules above and below) by column C.
---@param type string a alphabetic, n numeric, t time; a capital reverses
function M.sort(rows, r, c, type)
  local key_of = ({ a = string.lower, n = number_of, t = time_of })[type:lower()]
  if not key_of then
    return nil, 'unknown sorting type: ' .. type
  end
  local out = square(rows)
  if out[r] == 'hr' then
    return nil, 'the cursor is on a rule; put it on a row of the part to sort'
  end
  local first, last = r, r
  while first > 1 and out[first - 1] ~= 'hr' do
    first = first - 1
  end
  while last < #out and out[last + 1] ~= 'hr' do
    last = last + 1
  end
  local records = {}
  for i = first, last do
    table.insert(records, { key = key_of(out[i][c] or ''), position = i, row = out[i] })
  end
  local reverse = type:lower() ~= type
  table.sort(records, function(a, b)
    if a.key ~= b.key then
      if reverse then
        return a.key > b.key
      end
      return a.key < b.key
    end
    return a.position < b.position
  end)
  for i, record in ipairs(records) do
    out[first + i - 1] = record.row
  end
  -- The cursor stays on its line, as in Emacs
  return out, r, c
end

--- Rows from plain lines: split at tabs if every line has one, else at
--- commas if every line has one, else at runs of blanks.
---@param lines string[]
---@return OrgTableRows
function M.from_text(lines)
  local function every(pattern)
    for _, line in ipairs(lines) do
      if line:find('%S') and not line:find(pattern) then
        return false
      end
    end
    return true
  end
  local separator = every('\t') and '\t' or every(',') and ',' or nil
  local rows = {}
  for _, line in ipairs(lines) do
    if line:find('%S') then
      local cells = {}
      if separator then
        for cell in (line .. separator):gmatch('([^' .. separator .. ']*)' .. separator) do
          table.insert(cells, vim.trim((cell:gsub('|', '\\vert{}'))))
        end
      else
        for cell in line:gmatch('%S+') do
          table.insert(cells, (cell:gsub('|', '\\vert{}')))
        end
      end
      table.insert(rows, cells)
    end
  end
  return rows
end

--- The fields of a line of a CSV file: a field between double quotes may
--- hold commas, and `""` in it is one quote.
---@param line string
---@return string[]
function M.csv_fields(line)
  local fields, pos = {}, 1
  while true do
    local field
    if line:sub(pos, pos) == '"' then
      local parts, i = {}, pos + 1
      while true do
        local quote = line:find('"', i, true)
        if not quote then
          table.insert(parts, line:sub(i))
          i = #line + 1
          break
        end
        table.insert(parts, line:sub(i, quote - 1))
        if line:sub(quote + 1, quote + 1) == '"' then
          table.insert(parts, '"')
          i = quote + 2
        else
          i = quote + 1
          break
        end
      end
      field = table.concat(parts)
      -- what follows the closing quote up to the comma belongs to the field
      local comma = line:find(',', i, true)
      field = field .. line:sub(i, (comma or (#line + 1)) - 1)
      pos = comma and comma + 1 or nil
    else
      local comma = line:find(',', pos, true)
      field = line:sub(pos, (comma or (#line + 1)) - 1)
      pos = comma and comma + 1 or nil
    end
    table.insert(fields, field)
    if not pos then
      return fields
    end
  end
end

--- Rows from the lines of a file (Emacs: org-table-import). The separator
--- is found as for M.from_text unless given: 'csv', 'tsv' or 'blank'.
---@param lines string[]
---@param separator? 'csv' | 'tsv' | 'blank'
---@return OrgTableRows
function M.import_rows(lines, separator)
  local function every(pattern)
    for _, line in ipairs(lines) do
      if line:find('%S') and not line:find(pattern, 1, true) then
        return false
      end
    end
    return true
  end
  separator = separator or (every('\t') and 'tsv') or (every(',') and 'csv') or 'blank'
  local rows = {}
  -- empty lines around the text are dropped; one inside is an empty row
  local first, last = 1, #lines
  while first <= last and not lines[first]:find('%S') do
    first = first + 1
  end
  while last >= first and not lines[last]:find('%S') do
    last = last - 1
  end
  for index = first, last do
    local line = lines[index]:gsub('\r$', '')
    if not line:find('%S') then
      table.insert(rows, { '' })
    else
      local cells
      if separator == 'csv' then
        cells = M.csv_fields(line)
      elseif separator == 'tsv' then
        cells = vim.split(line, '\t', { plain = true })
      else
        cells = vim.split(vim.trim(line), '%s+')
      end
      for i, cell in ipairs(cells) do
        cells[i] = vim.trim((cell:gsub('|', '\\vert{}')))
      end
      table.insert(rows, cells)
    end
  end
  return rows
end

--- The table as the text of a file (Emacs: org-table-export).
---@param rows OrgTableRows
---@param format 'tsv' | 'csv' | 'org' | 'html' | 'latex' | 'texinfo'
---@return string[] lines
function M.export_lines(rows, format)
  if format == 'org' then
    return M.render(rows, '')
  elseif format == 'texinfo' then
    return require('orgmode.export.table_texinfo').export(M.render(rows, ''))
  elseif format == 'latex' or format == 'html' then
    local lines = M.render(rows, '')
    if format == 'latex' then
      table.insert(lines, 1, '#+ATTR_LATEX: :center nil')
    end
    local body = require('orgmode.export.' .. format).export(lines, { body_only = true })
    return vim.split(vim.trim(body), '\n', { plain = true })
  end
  local out = {}
  for _, row in ipairs(rows) do
    if type(row) == 'table' then
      local cells = {}
      for i, cell in ipairs(row) do
        cell = vim.trim(cell)
        if format == 'csv' and cell:find('[",]') then
          cell = '"' .. cell:gsub('"', '""') .. '"'
        end
        cells[i] = cell
      end
      table.insert(out, table.concat(cells, format == 'csv' and ',' or '\t'))
    end
  end
  return out
end

local formats = {
  csv = 'csv',
  org = 'org',
  tsv = 'tsv',
  htm = 'html',
  html = 'html',
  tex = 'latex',
  latex = 'latex',
  texi = 'texinfo',
  texinfo = 'texinfo',
}

--- Unknown file extensions retain the tab-separated default.
function M.format_of(file)
  local ext = (file:match('%.(%w+)$') or ''):lower()
  return formats[ext] or 'tsv'
end

--- An empty table of COLUMNS by ROWS with a rule below its first row.
function M.empty(columns, row_count)
  local rows = {}
  for r = 1, row_count do
    local cells = {}
    for c = 1, columns do
      cells[c] = ''
    end
    table.insert(rows, cells)
    if r == 1 then
      table.insert(rows, 'hr')
    end
  end
  return rows
end

-- Commands on the buffer.

-- Replaced in tests.
M._read_key = function(prompt)
  vim.api.nvim_echo({ { prompt } }, false, {})
  local ok, key = pcall(vim.fn.getcharstr)
  vim.cmd('redraw')
  vim.api.nvim_echo({ { '' } }, false, {})
  return ok and key or nil
end
M._read_text = function(prompt, default)
  local ok, text = pcall(vim.fn.input, prompt, default or '')
  return ok and text or nil
end

--- Whether the cursor is on a table line.
function M.at_cursor()
  return M.is_table_line(vim.api.nvim_get_current_line())
end

-- Tab and backtab follow the fields of a real Org table, skipping
-- separators. Leave folding and source block contents to their own keys.
function M.navigate(direction)
  if
    not vim.bo.modifiable
    or not M.at_cursor()
    or vim.fn.foldclosed('.') ~= -1
    or not require('orgmode.files.elements.table').from_current_node()
  then
    return false
  end
  require('orgmode.org.structure.formula').recalculate(true)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local first, last = cursor[1], cursor[1]
  while first > 1 and M.is_table_line(vim.fn.getline(first - 1)) do
    first = first - 1
  end
  while M.is_table_line(vim.fn.getline(last + 1)) do
    last = last + 1
  end
  local original = vim.api.nvim_buf_get_lines(0, first - 1, last, false)
  local rows, indent = M.parse(original)
  local width, r = math.max(M.width(rows), 1), cursor[1] - first + 1
  local c = math.min(width, M.column_at(original[r], cursor[2])) + direction
  if rows[r] == 'hr' or c < 1 or c > width then
    repeat
      r = r + direction
    until rows[r] ~= 'hr'
    if r < 1 then
      return true
    end
    c = direction > 0 and 1 or width
    if r > #rows then
      rows[r] = {}
      for i = 1, width do
        rows[r][i] = ''
      end
    end
  end
  local lines = M.render(rows, indent)
  if not vim.deep_equal(lines, original) then
    vim.api.nvim_buf_set_lines(0, first - 1, last, false, lines)
  end
  vim.api.nvim_win_set_cursor(0, { first + r - 1, M.cell_col(lines[r], c) })
  return true
end

--- Run OPERATION(rows, row, column, ...) on the table at the cursor and put
--- the cursor where the operation says.
---@param operation string name of a function of this module
---@return boolean done
function M.edit(operation, ...)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local lnum, col = unpack(vim.api.nvim_win_get_cursor(0))
  local first, last = M.bounds(lines, lnum)
  if not first then
    return false
  end
  local rows, indent = M.parse(vim.list_slice(lines, first, last))
  local r, c = lnum - first + 1, math.min(M.column_at(lines[lnum], col), math.max(M.width(rows), 1))
  local new_rows, new_r, new_c = M[operation](rows, r, c, ...)
  if not new_rows then
    vim.notify('[orgplus] ' .. tostring(new_r), vim.log.levels.WARN)
    return true
  end
  local new_lines = M.render(new_rows, indent)
  -- the formulas below the table follow the rows and columns that moved
  local formula = require('orgmode.org.structure.formula')
  local key, map = formula.reference_map(operation, rows, r, c, new_rows, new_r, { ... })
  if key then
    local after = last
    while formula.is_tblfm_line(lines[after + 1]) do
      after = after + 1
    end
    local fixed = {}
    for i = last + 1, after do
      table.insert(fixed, formula.fix_references(lines[i], key, map))
    end
    if after > last then
      vim.api.nvim_buf_set_lines(0, last, after, false, fixed)
    end
  end
  vim.api.nvim_buf_set_lines(0, first - 1, last, false, new_lines)
  local line = new_lines[new_r] or new_lines[#new_lines]
  vim.api.nvim_win_set_cursor(0, { first + math.min(new_r, #new_lines) - 1, M.cell_col(line, new_c) })
  return true
end

--- Sort the rows around the cursor by the column of the cursor.
---@param type? string asked for when nil
function M.sort_at_cursor(type)
  type = type or M._read_key('Sort table rows: [a]lpha  [n]umeric  [t]ime   A/N/T means reversed: ')
  if not type or type == '\27' then
    return
  end
  M.edit('sort', type)
end

--- Turn the lines FIRST to LAST into a table.
function M.convert(first, last)
  local lines = vim.api.nvim_buf_get_lines(0, first - 1, last, false)
  local rows = M.from_text(lines)
  if #rows == 0 then
    return
  end
  local new_lines = M.render(rows, lines[1]:match('^%s*'))
  vim.api.nvim_buf_set_lines(0, first - 1, last, false, new_lines)
  vim.api.nvim_win_set_cursor(0, { first, M.cell_col(new_lines[1], 1) })
end

--- Make a table: from the selected lines, or an empty one whose size is
--- asked for (`5x2`: columns by rows).
---@param size? string
function M.create(size)
  local mode = vim.fn.mode()
  if mode == 'v' or mode == 'V' or mode == '\22' then
    local a, b = vim.fn.line('v'), vim.fn.line('.')
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
    return M.convert(math.min(a, b), math.max(a, b))
  end
  if M.at_cursor() then
    return vim.notify('[orgplus] the cursor is in a table already', vim.log.levels.WARN)
  end
  size = size or M._read_text('Table size, columns x rows: ', '5x2')
  local columns, row_count = (size or ''):match('^%s*(%d+)%s*[xX]%s*(%d+)%s*$')
  columns, row_count = tonumber(columns), tonumber(row_count)
  if not columns or columns < 1 or row_count < 1 then
    return
  end
  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local current = vim.api.nvim_get_current_line()
  local new_lines = M.render(M.empty(columns, row_count), current:match('^%s*'))
  if current:find('%S') then
    vim.api.nvim_buf_set_lines(0, lnum, lnum, false, new_lines)
    lnum = lnum + 1
  else
    vim.api.nvim_buf_set_lines(0, lnum - 1, lnum, false, new_lines)
  end
  vim.api.nvim_win_set_cursor(0, { lnum, M.cell_col(new_lines[1], 1) })
end

--- Insert the contents of FILE as a table at the cursor line.
---@param file? string asked for when nil
---@param separator? 'csv' | 'tsv' | 'blank'
function M.import(file, separator)
  file = file or M._read_text('Import file as a table: ', '')
  if not file or vim.trim(file) == '' then
    return false
  end
  file = vim.fn.expand(vim.trim(file))
  if vim.fn.filereadable(file) ~= 1 then
    vim.notify('[orgplus] cannot read ' .. file, vim.log.levels.WARN)
    return false
  end
  if not separator and file:lower():match('%.csv$') then
    separator = 'csv'
  elseif not separator and file:lower():match('%.tsv$') then
    separator = 'tsv'
  end
  local rows = M.import_rows(vim.fn.readfile(file), separator)
  if #rows == 0 then
    vim.notify('[orgplus] nothing to import in ' .. file, vim.log.levels.WARN)
    return false
  end
  local row = vim.fn.line('.')
  local current = vim.api.nvim_get_current_line()
  local new_lines = M.render(rows, current:match('^%s*'))
  if current:find('%S') then
    -- below a line with text
    vim.api.nvim_buf_set_lines(0, row, row, false, new_lines)
    row = row + 1
  else
    vim.api.nvim_buf_set_lines(0, row - 1, row, false, new_lines)
  end
  vim.api.nvim_win_set_cursor(0, { row, M.cell_col(new_lines[1], 1) })
  return true
end

--- Write the table at the cursor to FILE. The file and the format default
--- to the `TABLE_EXPORT_FILE` and `TABLE_EXPORT_FORMAT` properties of the
--- entry; without a format the ending of the file decides.
---@param file? string
---@param format? string 'tsv', 'csv', 'org' or Emacs's `orgtbl-to-csv`
function M.export(file, format)
  if not M.at_cursor() then
    vim.notify('[orgplus] the cursor is not in a table', vim.log.levels.WARN)
    return false
  end
  local headline = require('orgmode').files:get_closest_headline_or_nil()
  local function property(name)
    local value = headline and headline:get_property(name, true)
    return value and vim.trim(value) ~= '' and vim.trim(value) or nil
  end
  file = file or property('TABLE_EXPORT_FILE') or M._read_text('Export table to file: ', '')
  if not file or vim.trim(file) == '' then
    return false
  end
  file = vim.fn.expand(vim.trim(file))
  if file:sub(1, 1) ~= '/' then
    file = vim.fn.expand('%:p:h') .. '/' .. file
  end
  format = format or property('TABLE_EXPORT_FORMAT')
  format = format and format:lower():gsub('^orgtbl%-to%-', ''):gsub('^orgtbl$', 'org') or M.format_of(file)
  if not formats[format] then
    vim.notify('[orgplus] unknown table export format: ' .. format, vim.log.levels.WARN)
    return false
  end
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local first, last = M.bounds(lines, vim.fn.line('.'))
  local rows = M.parse(vim.list_slice(lines, first, last))
  if vim.fn.filereadable(file) == 1 and not M._overwrite(file) then
    return false
  end
  format = formats[format]
  vim.fn.writefile(M.export_lines(rows, format), file)
  vim.api.nvim_echo({ { ('Table written to %s (%s)'):format(vim.fn.fnamemodify(file, ':~'), format) } }, false, {})
  return true
end

-- Replaced in tests.
M._overwrite = function(file)
  return vim.fn.confirm(('%s exists. Overwrite?'):format(file), '&Yes\n&No', 2) == 1
end

return M
