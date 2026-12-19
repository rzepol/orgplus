-- Column view in a window of its own (Emacs: org-columns, C-c C-x C-c).
--
-- Emacs lays the columns over the headings of the buffer. Here the view is a
-- small window below the file: one line per entry, one column per property
-- of the format. Values are edited from the view and written to the file.
local Columnview = require('orgmode.org.dblock.columnview')
local Align = require('orgmode.org.dblock.align')

local M = {}

---@type table<integer, table> state of the open views, by buffer
M.views = {}

local function warn(message)
  vim.notify('[orgplus] ' .. message, vim.log.levels.WARN)
end

local function display_width(text)
  return vim.fn.strdisplaywidth(text)
end

local function fit(text, width)
  if display_width(text) <= width then
    return text .. string.rep(' ', width - display_width(text))
  end
  local cut = vim.fn.strcharpart(text, 0, math.max(width - 2, 0))
  while display_width(cut) > width - 2 and cut ~= '' do
    cut = vim.fn.strcharpart(cut, 0, vim.fn.strchars(cut) - 1)
  end
  cut = cut .. string.rep('.', math.min(width, 2))
  return cut .. string.rep(' ', width - display_width(cut))
end

local function shown_link(text)
  text = text:gsub('%[%[([^%]]-)%]%[(.-)%]%]', '%2')
  text = text:gsub('%[%[(.-)%]%]', '%1')
  return text
end

---The lines of a view and where its columns start.
---@param view OrgColumnView
---@return string[] lines, integer[] starts display position of each column, integer[] widths
function M.render(view)
  local cells = {}
  local widths = {}
  for index, spec in ipairs(view.specs) do
    widths[index] = display_width(spec.title)
  end
  for r, row in ipairs(view.rows) do
    cells[r] = {}
    for index, spec in ipairs(view.specs) do
      local text = row.cells[index]
      if spec.property == 'ITEM' then
        text = string.rep('*', row.level) .. ' ' .. shown_link(text)
      end
      cells[r][index] = text
      widths[index] = math.max(widths[index], display_width(text))
    end
  end
  for index, spec in ipairs(view.specs) do
    if spec.width then
      widths[index] = spec.width
    end
  end
  local function line_of(texts)
    local parts = {}
    for index = 1, #view.specs do
      parts[index] = fit(texts[index] or '', widths[index])
    end
    return (table.concat(parts, ' | '):gsub('%s+$', ''))
  end
  local titles = {}
  for index, spec in ipairs(view.specs) do
    titles[index] = spec.title
  end
  local lines = { line_of(titles) }
  for r = 1, #view.rows do
    table.insert(lines, line_of(cells[r]))
  end
  local starts = {}
  local col = 0
  for index = 1, #view.specs do
    starts[index] = col
    col = col + widths[index] + 3
  end
  return lines, starts, widths
end

---The column a cursor position is in. Cells hold text of several bytes per
---character, so the separators of the line itself are counted.
---@param line string
---@param col integer 0-based byte
---@return integer
function M.column_at(line, col)
  -- Rendering trims padding, including the space after a final empty cell separator.
  line = line .. ' '
  local index = 1
  local pos = 1
  while true do
    local found = line:find(' | ', pos, true)
    if not found or found > col + 1 then
      break
    end
    index = index + 1
    pos = found + 3
  end
  return index
end

local function source_lines(state)
  if not vim.api.nvim_buf_is_valid(state.source) then
    return nil
  end
  return vim.api.nvim_buf_get_lines(state.source, 0, -1, false)
end

local function build(state)
  local lines = source_lines(state)
  if not lines then
    return nil
  end
  local view = Columnview.view(lines, {
    row = state.row,
    format = state.format,
    filename = vim.api.nvim_buf_get_name(state.source),
    edits = {},
  })
  -- summaries go into the drawers that have the property, as in Emacs
  for row, edit in pairs(view.edits or {}) do
    local indent = lines[row]:match('^%s*')
    local text = ('%s%-10s %s'):format(indent, ':' .. edit.name .. ':', edit.value)
    if lines[row] ~= text then
      vim.api.nvim_buf_set_lines(state.source, row - 1, row, false, { text })
    end
  end
  return view
end

local function draw(state)
  local view = build(state)
  if not view then
    return
  end
  state.view = view
  local lines, starts = M.render(view)
  state.starts = starts
  vim.bo[state.buf].modifiable = true
  vim.api.nvim_buf_set_lines(state.buf, 0, -1, false, lines)
  vim.bo[state.buf].modifiable = false
  vim.bo[state.buf].modified = false
  vim.api.nvim_buf_clear_namespace(state.buf, state.ns, 0, -1)
  vim.api.nvim_buf_set_extmark(state.buf, state.ns, 0, 0, { line_hl_group = 'Title' })
end

local function state_here()
  return M.views[vim.api.nvim_get_current_buf()]
end

local function row_here(state)
  local line = vim.api.nvim_win_get_cursor(0)[1]
  return state.view.rows[line - 1], line
end

---Go to the entry of the line in the file.
function M.goto_entry()
  local state = state_here()
  local row = state and row_here(state)
  if not row then
    return
  end
  local win = vim.fn.bufwinid(state.source)
  if win == -1 then
    vim.cmd('wincmd p')
    vim.api.nvim_set_current_buf(state.source)
  else
    vim.api.nvim_set_current_win(win)
  end
  vim.api.nvim_win_set_cursor(0, { row.line, 0 })
  vim.cmd('normal! zv')
end

local function headline_at(state, line)
  local org = require('orgmode')
  local file = org.files:get(vim.api.nvim_buf_get_name(state.source))
  return file and file:get_closest_headline({ line, 0 })
end

---The values a property may take: `NAME_ALL` on the entry, above it, or on
---a `#+PROPERTY:` line; the two checkbox values for a checkbox column.
---@return string[]
function M.allowed_values(state, row, spec)
  local name = spec.property .. '_ALL'
  local text
  local node = row.entry
  while node and not text do
    text = node.properties[name]
    node = node.parent
  end
  if not text then
    for _, line in ipairs(row.lines or source_lines(state) or {}) do
      local key, value = line:match('^#%+[Pp][Rr][Oo][Pp][Ee][Rr][Tt][Yy]:%s*(%S+)%s+(.-)%s*$')
      if key and key:upper() == name then
        text = value
        break
      end
    end
  end
  local values = {}
  if text then
    local rest = text
    while rest ~= '' do
      rest = rest:gsub('^%s+', '')
      local quoted, after = rest:match('^"(.-)"(.*)$')
      if quoted then
        table.insert(values, quoted)
        rest = after
      else
        local word, tail = rest:match('^(%S+)(.*)$')
        if not word then
          break
        end
        table.insert(values, word)
        rest = tail
      end
    end
  elseif spec.operator and spec.operator:match('^X') then
    values = { '[ ]', '[X]' }
  end
  return values
end

-- Both views use the same entry commands in the source buffer.
function M.apply_value(headline, row, spec, value)
  if spec.property == 'TODO' then
    -- Use the same file keywords, dependency checks and triggers as
    -- an explicit TODO command, even in the hidden source buffer.
    local view = vim.fn.winsaveview()
    vim.api.nvim_win_set_cursor(0, { row.line, 0 })
    local mappings = require('orgmode').org_mappings
    local ok, changed = pcall(mappings._change_todo_state, mappings, nil, false, value)
    vim.fn.winrestview(view)
    if not ok then
      error(changed, 0)
    end
  elseif spec.property == 'PRIORITY' then
    headline:set_priority(value)
  elseif spec.property == 'TAGS' then
    local tags = {}
    for tag in value:gmatch('[^:%s]+') do
      table.insert(tags, tag)
    end
    headline:set_tags(tags)
  else
    local name = row.entry.property_names and row.entry.property_names[spec.property] or spec.name
    headline:set_property(name, value ~= '' and value or nil)
  end
end

function M.set_value(state, row, spec, value)
  local ok, err = pcall(function()
    if state.write then
      return state.write(state, row, spec, value)
    end
    vim.api.nvim_buf_call(state.source, function()
      M.apply_value(headline_at(state, row.line), row, spec, value)
    end)
  end)
  if not ok then
    warn(tostring(err))
    return false
  end
  return true
end

local function editable(spec)
  if spec.property == 'TODO' or spec.property == 'PRIORITY' or spec.property == 'TAGS' then
    return true
  end
  return not Columnview.special[spec.property]
end

local function cursor_cell(state)
  local row, line = row_here(state)
  if not row then
    return nil
  end
  local col = vim.api.nvim_win_get_cursor(0)[2]
  -- Use rendered display positions. A property value or title can itself
  -- contain a separator, and a final empty cell ends at the last bar.
  local width = display_width(vim.api.nvim_get_current_line():sub(1, col))
  local index = 1
  for i = 2, #state.starts do
    if width < state.starts[i] - 2 then
      break
    end
    index = i
  end
  return row, state.view.specs[index], index, line
end

local function redraw_keeping_cursor(state)
  local cursor = vim.api.nvim_win_get_cursor(0)
  if state.redraw then
    state.redraw(state)
  else
    draw(state)
  end
  pcall(vim.api.nvim_win_set_cursor, 0, cursor)
end

M._input = function(prompt, default, completion)
  local opts = { prompt = prompt, default = default or '', cancelreturn = vim.NIL }
  if completion then
    M._completion = completion
    opts.completion = "customlist,v:lua.require'orgmode.org.structure.columns'._complete"
  end
  local ok, text = pcall(vim.fn.input, opts)
  if not ok or text == vim.NIL then
    return nil
  end
  return text
end

function M._complete(lead)
  return vim.tbl_filter(function(value)
    return value:sub(1, #lead) == lead
  end, M._completion or {})
end

---Ask for a new value of the cell at the cursor (Emacs: e).
function M.edit(state)
  state = state or state_here()
  if not state then
    return
  end
  local row, spec = cursor_cell(state)
  if not row or not spec then
    return
  end
  if not editable(spec) then
    return warn(('The %s column cannot be changed here'):format(spec.title))
  end
  local current = Columnview.value(row.entry, spec.property, {}) or ''
  if spec.property == 'PRIORITY' and not row.entry.priority then
    current = ''
  end
  local allowed = M.allowed_values(state, row, spec)
  if spec.property == 'TODO' then
    allowed = {}
    local ok, keys = pcall(function()
      return require('orgmode.config'):get_todo_keywords():keys()
    end)
    for word in pairs(ok and keys or {}) do
      table.insert(allowed, word)
    end
    table.sort(allowed)
  end
  local value = M._input(spec.title .. ': ', current, #allowed > 0 and allowed or nil)
  if value == nil or value == current then
    return
  end
  if M.set_value(state, row, spec, vim.trim(value)) then
    redraw_keeping_cursor(state)
  end
end

---The next (or previous) allowed value for the cell at the cursor (Emacs: n, p).
---@param step integer 1 or -1
function M.cycle(step, state)
  state = state or state_here()
  if not state then
    return
  end
  local row, spec = cursor_cell(state)
  if not row or not spec then
    return
  end
  if not editable(spec) then
    return warn(('The %s column cannot be changed here'):format(spec.title))
  end
  local allowed = M.allowed_values(state, row, spec)
  if #allowed == 0 then
    return warn(('No allowed values for %s: set %s_ALL, or press e'):format(spec.title, spec.name))
  end
  local current = Columnview.value(row.entry, spec.property, {}) or ''
  local at = 0
  for i, value in ipairs(allowed) do
    if value == current then
      at = i
    end
  end
  local next_value = allowed[((at - 1 + step) % #allowed) + 1]
  if at == 0 then
    next_value = step > 0 and allowed[1] or allowed[#allowed]
  end
  if M.set_value(state, row, spec, next_value) then
    redraw_keeping_cursor(state)
  end
end

---Edit the layout of this window without rewriting a shared #+COLUMNS.
function M.edit_format(state)
  state = state or state_here()
  local format = M._input('Columns: ', state.format or state.view.format)
  if not format then
    return
  end
  local specs = Columnview.compile_format(format)
  if #specs == 0 then
    return warn('Expected a column format such as %ITEM %Effort{:}')
  end
  for _, spec in ipairs(specs) do
    if spec.operator and not Columnview.summaries[spec.operator] then
      return warn('Unknown column summary: ' .. spec.operator)
    end
  end
  local previous = state.format
  state.format = format
  local ok, err = pcall(redraw_keeping_cursor, state)
  if not ok then
    state.format = previous
    warn(tostring(err))
  end
end

function M.refresh()
  local state = state_here()
  if state then
    redraw_keeping_cursor(state)
  end
end

function M.close()
  local buf = vim.api.nvim_get_current_buf()
  if M.views[buf] then
    M.views[buf] = nil
    vim.cmd('bwipeout!')
  end
end

---Open the column view: for the entry at the cursor (from the nearest entry
---above with a COLUMNS property), or for the whole file.
---@param global? boolean the whole file
function M.open(global)
  local source = vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(source, 0, -1, false)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local in_entry = false
  for i = row, 1, -1 do
    if lines[i]:match('^%*+%s') then
      in_entry = true
      break
    end
  end
  local state = { source = source, row = (not global and in_entry) and row or nil }
  local view = build(state)
  if not view then
    return
  end
  if #view.rows == 0 then
    return warn('No entries to show in columns')
  end
  local height = math.min(#view.rows + 1, math.max(5, math.floor(vim.o.lines / 2)))
  vim.cmd(('botright %dnew'):format(height))
  local buf = vim.api.nvim_get_current_buf()
  state.buf = buf
  state.ns = vim.api.nvim_create_namespace('orgplus_columns')
  M.views[buf] = state
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = 'orgcolumns'
  vim.wo.wrap = false
  vim.wo.number = false
  vim.wo.relativenumber = false
  vim.wo.cursorline = true
  pcall(vim.api.nvim_buf_set_name, buf, 'orgcolumns')
  draw(state)
  local function map(key, fn, desc)
    vim.keymap.set('n', key, fn, { buffer = buf, nowait = true, silent = true, desc = desc })
  end
  map('<CR>', M.goto_entry, 'org columns: go to the entry')
  map('<Tab>', M.goto_entry, 'org columns: go to the entry')
  map('f', M.edit_format, 'org columns: edit the format')
  map('e', M.edit, 'org columns: edit the value')
  map('n', function() M.cycle(1) end, 'org columns: next allowed value')
  map('p', function() M.cycle(-1) end, 'org columns: previous allowed value')
  map('<S-Right>', function() M.cycle(1) end, 'org columns: next allowed value')
  map('<S-Left>', function() M.cycle(-1) end, 'org columns: previous allowed value')
  map('r', M.refresh, 'org columns: read the file again')
  map('g', M.refresh, 'org columns: read the file again')
  map('q', M.close, 'org columns: close')
  map('?', function()
    vim.notify('[orgplus] columns: <CR> go to entry   e edit   n/p next/previous allowed value   r refresh   q close')
  end, 'org columns: keys')
  vim.api.nvim_create_autocmd('BufWipeout', {
    buffer = buf,
    once = true,
    callback = function()
      M.views[buf] = nil
    end,
  })
  if #view.rows > 0 then
    pcall(vim.api.nvim_win_set_cursor, 0, { 2, 0 })
  end
  _ = Align
end

return M
