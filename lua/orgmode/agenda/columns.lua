-- Column view of the agenda (Emacs: C-c C-x C-c in the agenda).
--
-- The entries listed in the agenda, in its order, one line each, with one
-- column per property of the format. The format is
-- `org_agenda_overriding_columns_format`, else the `#+COLUMNS:` of the
-- first entry's file, else the default. Shown in a window of its own.
local config = require('orgmode.config')
local Columnview = require('orgmode.org.dblock.columnview')
local Columns = require('orgmode.org.structure.columns')

local M = {}

---@type table<integer, table> state of the open views, by buffer
M.views = {}

local function file_lines(path)
  local buf = vim.fn.bufnr(path)
  if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) and vim.api.nvim_buf_get_name(buf) == vim.fn.fnamemodify(path, ':p') then
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  end
  local ok, lines = pcall(vim.fn.readfile, path)
  return ok and lines or nil
end

---The format for a column view of ENTRIES.
---@param entries { filename: string, line: integer }[]
---@return string
function M.format_for(entries)
  local override = config.org_agenda_overriding_columns_format
  if override and override ~= '' then
    return override
  end
  local first = entries[1]
  local lines = first and file_lines(first.filename)
  for _, line in ipairs(lines or {}) do
    local value = line:match('^#%+[Cc][Oo][Ll][Uu][Mm][Nn][Ss]:%s*(.-)%s*$')
    if value and value ~= '' then
      return value
    end
  end
  return config.org_columns_default_format or Columnview.default_format
end

---The view of ENTRIES: the columns of FORMAT and one row per entry, in the
---order given. An entry listed twice gets two rows.
---@param entries { filename: string, line: integer }[]
---@param format? string
---@return { specs: table[], rows: table[] }
function M.view(entries, format)
  format = format or M.format_for(entries)
  local per_file = {}
  local rows = {}
  local specs
  for _, entry in ipairs(entries) do
    local view = per_file[entry.filename]
    if view == nil then
      local lines = file_lines(entry.filename)
      view = lines and Columnview.view(lines, { format = format, filename = entry.filename }) or false
      if view then
        view.lines = lines
      end
      per_file[entry.filename] = view
    end
    if view then
      specs = specs or view.specs
      for _, row in ipairs(view.rows) do
        if row.line == entry.line then
          table.insert(rows, {
            level = row.level,
            line = row.line,
            filename = entry.filename,
            lines = view.lines,
            entry = row.entry,
            ref = entry.ref,
            cells = row.cells,
            values = row.values,
          })
          break
        end
      end
    end
  end
  return { specs = specs or Columnview.compile_format(format), rows = rows }
end

---The entries of the agenda shown now, top to bottom.
---@param agenda OrgAgenda
---@return { filename: string, line: integer }[]
function M.entries_of(agenda)
  local out = {}
  for _, view in ipairs(agenda.views or {}) do
    -- a view that has not been drawn yet has no lines
    for _, line in ipairs(view.view and view:get_lines() or {}) do
      local headline = line.headline
      if headline and headline.file then
        table.insert(out, { filename = headline.file.filename, line = line.headline_ref.start_line, ref = line.headline_ref })
      end
    end
  end
  return out
end

local function draw(state)
  state.view = M.view(state.entries, state.format)
  local lines, starts = Columns.render(state.view)
  state.starts = starts
  vim.bo[state.buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
  vim.bo[state.buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(state.buf, state.ns, 0, -1)
  vim.api.nvim_buf_set_extmark(state.buf, state.ns, 0, 0, { line_hl_group = 'Title' })
end

-- Recheck the displayed snapshot inside the guarded edit, including
-- changes made by buffer-enter hooks or while the input prompt was open.
local function write(state, row, spec, value)
  local file = require('orgmode').files:get(row.filename)
  file:update_sync(function()
    local headline = file:get_closest_headline({ row.line, 0 })
    local ref = row.ref
    if
      not vim.deep_equal(row.lines, vim.api.nvim_buf_get_lines(0, 0, -1, false))
      or headline:get_range().start_line ~= row.line
      or (ref.id and headline:get_property('id', false) ~= ref.id)
      or headline:get_title() ~= ref.title
    then
      error('Entry changed. Refresh columns before editing.', 0)
    end
    Columns.apply_value(headline, row, spec, value)
  end)
  state.agenda:redo('columns', true):wait()
  state.entries = M.entries_of(state.agenda)
end

function M.goto_entry()
  local state = M.views[vim.api.nvim_get_current_buf()]
  local row = state and state.view.rows[vim.api.nvim_win_get_cursor(0)[1] - 1]
  if not row then
    return
  end
  vim.cmd('wincmd p')
  vim.cmd('edit ' .. vim.fn.fnameescape(row.filename))
  vim.api.nvim_win_set_cursor(0, { row.line, 0 })
  vim.cmd('normal! zv')
end

function M.refresh()
  local state = M.views[vim.api.nvim_get_current_buf()]
  if state then
    local cursor = vim.api.nvim_win_get_cursor(0)
    state.agenda:redo('columns', true):wait()
    state.entries = M.entries_of(state.agenda)
    draw(state)
    pcall(vim.api.nvim_win_set_cursor, 0, cursor)
  end
end

function M.close()
  local buf = vim.api.nvim_get_current_buf()
  if M.views[buf] then
    M.views[buf] = nil
    vim.cmd('bwipeout!')
  end
end

---Open the column view for the entries of the agenda.
---@param agenda? OrgAgenda
function M.open(agenda)
  agenda = agenda or require('orgmode').agenda:current()
  local entries = M.entries_of(agenda)
  if #entries == 0 then
    return vim.notify('[orgplus] No entries to show in columns', vim.log.levels.WARN)
  end
  local state = { entries = entries, format = M.format_for(entries), agenda = agenda, write = write, redraw = draw }
  local view = M.view(entries, state.format)
  local height = math.min(#view.rows + 1, math.max(5, math.floor(vim.o.lines / 2)))
  vim.cmd(('botright %dnew'):format(height))
  local buf = vim.api.nvim_get_current_buf()
  state.buf = buf
  state.ns = vim.api.nvim_create_namespace('orgplus_agenda_columns')
  M.views[buf] = state
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = 'orgcolumns'
  vim.wo.wrap = false
  vim.wo.number = false
  vim.wo.relativenumber = false
  vim.wo.cursorline = true
  draw(state)
  local function map(key, fn, desc)
    vim.keymap.set('n', key, fn, { buffer = buf, nowait = true, silent = true, desc = desc })
  end
  map('<CR>', M.goto_entry, 'org agenda columns: go to the entry')
  map('<Tab>', M.goto_entry, 'org agenda columns: go to the entry')
  map('e', function()
    Columns.edit(state)
  end, 'org agenda columns: edit value')
  map('f', function()
    Columns.edit_format(state)
  end, 'org agenda columns: edit format')
  map('n', function()
    Columns.cycle(1, state)
  end, 'org agenda columns: next value')
  map('p', function()
    Columns.cycle(-1, state)
  end, 'org agenda columns: previous value')
  map('r', M.refresh, 'org agenda columns: read the files again')
  map('g', M.refresh, 'org agenda columns: read the files again')
  map('q', M.close, 'org agenda columns: close')
  vim.api.nvim_create_autocmd('BufWipeout', {
    buffer = buf,
    once = true,
    callback = function()
      M.views[buf] = nil
    end,
  })
  pcall(vim.api.nvim_win_set_cursor, 0, { 2, 0 })
  return buf
end

return M
