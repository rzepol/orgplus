-- Plot a table with gnuplot (Emacs: org-plot/gnuplot, C-c " g).
--
-- Options come from `#+PLOT:` lines directly above the table:
--   #+PLOT: title:"Results" ind:1 deps:(2 3) type:2d with:lines file:"out.png"
-- The table is written to a data file, a gnuplot script is built for it as
-- Emacs builds it, and gnuplot is run on that script.
local Table = require('orgmode.org.structure.table')

local Matrix = require('orgmode.org.structure.plot_matrix')
local quote = Matrix.quote
local M = {}

local option_names = {
  type = 'plot_type', script = 'script', line = 'line', set = 'set', title = 'title', ind = 'ind',
  deps = 'deps', with = 'with', file = 'file', labels = 'labels', map = 'map', timeind = 'timeind',
  timefmt = 'timefmt', min = 'ymin', ymin = 'ymin', max = 'ymax', ymax = 'ymax', xmin = 'xmin',
  xmax = 'xmax', ticks = 'ticks', trans = 'transpose', transpose = 'transpose',
}
-- in the order Emacs looks for them
local option_order = {
  'type', 'script', 'line', 'set', 'title', 'ind', 'deps', 'with', 'file', 'labels', 'map', 'timeind',
  'timefmt', 'min', 'ymin', 'max', 'ymax', 'xmin', 'xmax', 'ticks', 'trans', 'transpose',
}
local multiple = { set = true, line = true }

--- The value after `name:` at INIT in TEXT: a quoted string, a list in
--- parentheses, or a word. Returns the value and where it ends.
local function value_at(text, name, init)
  local from = init
  while true do
    local s, e = text:find(name .. ':', from, true)
    if not s then
      return nil
    end
    local rest = text:sub(e + 1)
    local quoted = rest:match('^"([^"]+)"')
    if quoted then
      return quoted, e + #quoted + 2
    end
    local list = rest:match('^%(([^)]+)%)')
    if list then
      local items = {}
      for item in list:gmatch('%S+') do
        table.insert(items, tonumber(item) or (item:gsub('^"', ''):gsub('"$', '')))
      end
      return items, e + #list + 2
    end
    local word = rest:match('^[^ \t\n\r;,]*')
    return tonumber(word) or word, e + #word
  end
end

---Read the options of one `#+PLOT:` line into PARAMS.
---@param params table
---@param options string
---@return table
function M.add_options(params, options)
  for _, name in ipairs(option_order) do
    local key = option_names[name]
    if multiple[name] then
      local init = 1
      while true do
        local value, stop = value_at(options, name, init)
        if value == nil then
          break
        end
        params[key] = params[key] or {}
        -- as Emacs: the latest comes first
        table.insert(params[key], 1, value)
        init = stop + 1
      end
    else
      local value = value_at(options, name, 1)
      if value ~= nil then
        params[key] = value
      end
    end
  end
  return params
end

local function is_number(text)
  return text:match('^[<>]?[-+^.0-9]*[0-9][-+^.0-9eEdDx()%%:]*$') ~= nil
    or text == 'nan'
    or text:match('^[-+u]?inf$') ~= nil
end

local function timestamp_of(text)
  local y, m, d = text:match('[<%[](%d%d%d%d)%-(%d%d)%-(%d%d)')
  if not y then
    return nil
  end
  local hour, min = text:match('(%d%d?):(%d%d)')
  return os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = tonumber(hour) or 0, min = tonumber(min) or 0, sec = 0 })
end

---A field as gnuplot reads it.
---@param text string
---@param timefmt? string
---@return string
function M.quote_field(text, timefmt)
  if is_number(text) then
    return text
  end
  local time = timestamp_of(text)
  if time then
    return os.date(timefmt or '%Y-%m-%d-%H:%M:%S', time)
  end
  return '"' .. text:gsub('"', '""') .. '"'
end

---@param rows string[][]
---@param params table
---@return string[] lines of the data file
function M.data(rows, params)
  if params.plot_type == 'grid' then
    return Matrix.grid(rows, params)
  end
  if params.plot_type == 'radar' then
    return Matrix.radar(rows, params)
  end
  local out = {}
  for _, row in ipairs(rows) do
    local cells = {}
    for i, cell in ipairs(row) do
      cells[i] = M.quote_field(vim.trim(cell), params.timefmt)
    end
    table.insert(out, table.concat(cells, '\t'))
  end
  return out
end

---What is plotted: the options and rows of the table whose lines are given.
---@param table_lines string[] the lines of the table
---@param option_lines string[] the `#+` lines directly above it, nearest first
---@return table params, string[][] rows, integer columns
function M.prepare(table_lines, option_lines)
  local params = { plot_type = '2d', with = 'lines', ind = 0 }
  for _, line in ipairs(option_lines) do
    local options = line:match('#%+[Pp][Ll][Oo][Tt]: +(.*)$')
    if options then
      M.add_options(params, options)
    end
  end
  local parsed = Table.parse(table_lines)
  if params.transpose == 'y' or params.transpose == 'yes' or params.transpose == 't' then
    local plain = vim.tbl_filter(function(row)
      return type(row) == 'table'
    end, parsed)
    local had_rule = #plain ~= #parsed
    local turned = {}
    for c = 1, #(plain[1] or {}) do
      turned[c] = {}
      for r = 1, #plain do
        turned[c][r] = plain[r][c] or ''
      end
    end
    parsed = turned
    if had_rule then
      table.insert(parsed, 2, 'hline')
    end
  end
  local first = type(parsed[1]) == 'table' and parsed[1] or parsed[2]
  local columns = first and #first or 0
  local rows = {}
  if type(parsed[1]) == 'table' and parsed[2] ~= nil and type(parsed[2]) ~= 'table' then
    params.labels = vim.tbl_map(vim.trim, parsed[1])
    table.remove(parsed, 1)
  end
  for _, row in ipairs(parsed) do
    if type(row) == 'table' then
      table.insert(rows, vim.tbl_map(vim.trim, row))
    end
  end
  -- what the independent column holds
  if params.plot_type == '2d' and type(params.ind) == 'number' and params.ind > 0 then
    local all_time, all_number = #rows > 0, true
    for _, row in ipairs(rows) do
      local cell = row[params.ind] or ''
      if not cell:match('[<%[]%d%d%d%d%-%d%d%-%d%d') then
        all_time = false
      end
      if not is_number(cell) then
        all_number = false
      end
    end
    if all_time then
      params.timeind = true
    elseif params.with == 'hist' or not all_number then
      params.textind = true
    end
  end
  if params.plot_type == 'grid' or params.plot_type == 'radar' then
    Matrix.prepare(rows, params, columns)
  end
  return params, rows, columns
end

---The gnuplot script, as Emacs writes it.
---@param params table
---@param data_file string
---@param columns integer
---@param preface? boolean only the settings, for a script of the user
---@return string
function M.script(params, data_file, columns, preface)
  local kind = params.plot_type
  if kind ~= '2d' and kind ~= '3d' and kind ~= 'grid' and kind ~= 'radar' then
    error(('Org-plot type `%s\' is not built'):format(tostring(kind)), 0)
  end
  local out = { 'reset' }
  local file = params.file
  local terminal = file and file:match('%.([%w_]+)$') or 'GNUTERM'
  table.insert(out, ('set term %s '):format(terminal))
  if file then
    table.insert(out, 'set output ' .. quote(vim.fn.fnamemodify(vim.fs.normalize(file), ':p')))
  end
  if kind == 'grid' then
    table.insert(out, params.map and 'set pm3d map' or 'set map')
  elseif kind == '3d' and params.map then
    table.insert(out, 'set map')
  end
  table.insert(out, '')
  if params.title then
    table.insert(out, 'set title ' .. quote(params.title))
  end
  for _, line in ipairs(params.line or {}) do
    table.insert(out, line)
  end
  for _, set in ipairs(params.set or {}) do
    table.insert(out, 'set ' .. set)
  end
  local has_separator = false
  for _, line in ipairs(out) do
    if line:match('^set datafile separator') then
      has_separator = true
    end
  end
  if not has_separator and kind == 'grid' then
    -- The grid generator emits space-separated coordinates, not TSV.
    table.insert(out, 'set datafile separator whitespace')
  elseif not has_separator then
    table.insert(out, 'set datafile separator "\\t"')
  end
  if params.yticks then table.insert(out, 'set ytics (' .. params.yticks .. ')') end
  if params.timeind then
    table.insert(out, 'set xdata time')
    table.insert(out, ('set timefmt "%s"'):format(params.timefmt or '%Y-%m-%d-%H:%M:%S'))
  end
  if not preface and kind == 'radar' then
    table.insert(out, Matrix.radar_script(params, data_file))
  elseif not preface and kind == 'grid' then
    table.insert(out, ("splot %s with pm3d title ''"):format(quote(data_file)))
  elseif not preface then
    local plots = {}
    if kind == '3d' then
      table.insert(plots, ("%s matrix with %s title ''"):format(quote(data_file), params.with))
    else
      local ind = params.ind
      local text_ind = params.textind or params.with == 'histograms'
      local deps
      if type(params.deps) == 'table' then
        deps = {}
        for _, d in ipairs(params.deps) do
          deps[d] = true
        end
      end
      for col = 1, columns do
        local skip = (ind and col == ind) or (deps and not deps[col])
        if not skip then
          table.insert(plots, ('%s using %s%d%s with %s title %s'):format(
            quote(data_file),
            (ind and ind > 0 and not text_ind) and (ind .. ':') or '',
            col,
            text_ind and (':xticlabel(%d)'):format(ind) or '',
            params.with,
            quote((params.labels and params.labels[col]) or tostring(col))
          ))
        end
      end
    end
    table.insert(out, (kind == '3d' and 'splot ' or 'plot ') .. table.concat(plots, ',\\\n    '))
  end
  return table.concat(out, '\n')
end

---The table at or below ROW of LINES with the `#+` lines above it.
---@param lines string[]
---@param row integer
---@return string[]? table_lines, string[]? option_lines
function M.find(lines, row)
  local at = row
  while at <= #lines and not Table.is_table_line(lines[at]) do
    at = at + 1
  end
  if at > #lines then
    return nil, nil
  end
  local first, last = Table.bounds(lines, at)
  local options = {}
  local above = first - 1
  while above >= 1 and lines[above]:match('^%s*#%+') do
    table.insert(options, lines[above])
    above = above - 1
  end
  return vim.list_slice(lines, first, last), options
end

--- Runs gnuplot; replaced in tests.
M._run = function(script_file, done)
  vim.system({ 'gnuplot', '-persist', script_file }, { text = true }, vim.schedule_wrap(done))
end

---Plot the table at or below the cursor.
---@return boolean started
function M.plot()
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local table_lines, option_lines = M.find(lines, vim.api.nvim_win_get_cursor(0)[1])
  if not table_lines then
    vim.notify('[orgplus] no table at or below the cursor', vim.log.levels.WARN)
    return false
  end
  local valid, params, rows, columns = pcall(M.prepare, table_lines, option_lines)
  if not valid then
    vim.notify('[orgplus] ' .. tostring(params), vim.log.levels.WARN)
    return false
  end
  local data_file = vim.fn.tempname() .. '-org-plot'
  vim.fn.writefile(M.data(rows, params), data_file)
  local ok, script = pcall(M.script, params, data_file, columns, params.script ~= nil)
  if not ok then
    vim.notify('[orgplus] ' .. tostring(script), vim.log.levels.WARN)
    return false
  end
  if params.script then
    local readable, own = pcall(vim.fn.readfile, vim.fn.expand(params.script))
    if not readable then
      vim.notify('[orgplus] cannot read the script ' .. params.script, vim.log.levels.WARN)
      return false
    end
    script = script .. '\n' .. (table.concat(own, '\n'):gsub('%$datafile', (data_file:gsub('%%', '%%%%'))))
  end
  local script_file = vim.fn.tempname() .. '-org-plot.gp'
  vim.fn.writefile(vim.split(script, '\n'), script_file)
  M.last = { script = script, script_file = script_file, data_file = data_file, params = params }
  if M._run == nil or (vim.fn.executable('gnuplot') ~= 1 and not M._forced) then
    vim.notify(('[orgplus] gnuplot is not installed; the script is in %s'):format(script_file), vim.log.levels.WARN)
    return false
  end
  local buf = vim.api.nvim_get_current_buf()
  M._run(script_file, function(result)
    if result and result.code ~= 0 then
      vim.notify('[orgplus] gnuplot failed: ' .. vim.trim(result.stderr or ''), vim.log.levels.ERROR)
      return
    end
    if params.file then
      vim.notify('[orgplus] plotted to ' .. params.file)
      local images = require('orgmode.org.structure.images')
      if vim.api.nvim_buf_is_valid(buf) and images.is_enabled(buf) then
        images.scan(buf)
        images.place(buf)
      end
    end
  end)
  return true
end

return M
