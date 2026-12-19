-- Column view (Emacs: org-columns and the `columnview` dynamic block).
--
-- A format such as `%25ITEM %TODO %Effort(Est){:} %Cost{+;%.2f}` names the
-- columns: a property, an optional title, width and summary type. An entry
-- with children shows the summary of their values for a column that has a
-- summary type. The rules are those of org-colview.el.
local Align = require('orgmode.org.dblock.align')
local Clocktable = require('orgmode.org.dblock.clocktable')

local M = {}

M.default_format = '%25ITEM %TODO %3PRIORITY %TAGS'

---@class OrgColumnSpec
---@field property string upper case
---@field title string
---@field width? integer
---@field operator? string
---@field format? string

---@param format string
---@return OrgColumnSpec[]
function M.compile_format(format)
  local specs = {}
  local pos = 1
  while true do
    local start, stop, width, property = format:find('%%(%d*)([%w_%-]+)', pos)
    if not start then
      break
    end
    pos = stop + 1
    local title, operator
    if format:sub(pos, pos) == '(' then
      local close = format:find(')', pos, true)
      if close then
        title = format:sub(pos + 1, close - 1)
        pos = close + 1
      end
    end
    if format:sub(pos, pos) == '{' then
      local close = format:find('}', pos, true)
      if close then
        operator = format:sub(pos + 1, close - 1)
        pos = close + 1
      end
    end
    local spec = {
      name = property,
      property = property:upper(),
      title = (title and vim.trim(title) ~= '') and title or property,
      width = width ~= '' and tonumber(width) or nil,
    }
    if operator and vim.trim(operator) ~= '' then
      local op, fmt = operator:match('^(.-);(.*)$')
      spec.operator = op or operator
      spec.format = fmt
    end
    table.insert(specs, spec)
  end
  return specs
end

---------------------------------------------------------------------------
-- Durations and numbers, as Emacs reads them
---------------------------------------------------------------------------

local units = { min = 1, h = 60, d = 1440, w = 10080, m = 43200, y = 525960 }

---@param text string
---@return boolean
function M.is_hmm(text)
  return text:match('^%s*%d+:%d%d%s*$') ~= nil or text:match('^%s*%d+:%d%d:%d%d%s*$') ~= nil
end

---@param text string
---@return number
function M.duration_to_minutes(text)
  text = vim.trim(text)
  local hours, minutes, seconds = text:match('^(%d+):(%d%d):(%d%d)$')
  if hours then
    return tonumber(hours) * 60 + tonumber(minutes) + tonumber(seconds) / 60
  end
  hours, minutes = text:match('^(%d+):(%d%d)$')
  if hours then
    return tonumber(hours) * 60 + tonumber(minutes)
  end
  local total, found = 0, false
  local rest = text
  for amount, unit, clock in text:gmatch('([%d%.]+)%s*(%a+)') do
    if units[unit] then
      total = total + tonumber(amount) * units[unit]
      found = true
    end
    _ = clock
  end
  local tail_h, tail_m = rest:match('(%d+):(%d%d)%s*$')
  if found and tail_h then
    total = total + tonumber(tail_h) * 60 + tonumber(tail_m)
  end
  if found then
    return total
  end
  return tonumber(text) or 0
end

---What Emacs's string-to-number gives: the number a text starts with, or 0.
---@param text string
---@return number
function M.to_number(text)
  local number = vim.trim(text):match('^[-+]?%d*%.?%d+[eE][-+]?%d+') or vim.trim(text):match('^[-+]?%d*%.?%d+')
    or vim.trim(text):match('^[-+]?%d+%.?')
  return tonumber(number) or 0
end

---A number written as Emacs prints it with "%s".
local function plain(number)
  if number == math.floor(number) and math.abs(number) < 1e15 then
    -- a float keeps its ".0" in Emacs; integers do not
    return ('%d'):format(number)
  end
  local text = ('%.15g'):format(number)
  return text
end

local function emacs_format(fmt, number, was_float)
  if not fmt then
    if was_float and number == math.floor(number) then
      return ('%.1f'):format(number)
    end
    return plain(number)
  end
  local ok, text = pcall(string.format, fmt, number)
  if ok then
    return text
  end
  ok, text = pcall(string.format, fmt, plain(number))
  return ok and text or plain(number)
end

local function is_float(text)
  local trimmed = vim.trim(text)
  return (trimmed:match('^[-+]?%d*%.%d+') or trimmed:match('^[-+]?%d+%.?%d*[eE][-+]?%d')) ~= nil
end

local function numbers(values)
  local list, any_float, floats = {}, false, {}
  for i, value in ipairs(values) do
    list[i] = M.to_number(value)
    floats[i] = is_float(value)
    any_float = any_float or floats[i]
  end
  return list, any_float, floats
end

---The largest (or smallest) number; Emacs gives the value back as it was written.
local function extreme(values, fmt, better)
  local list, _, floats = numbers(values)
  local best = 1
  for i = 2, #list do
    if better(list[i], list[best]) then
      best = i
    end
  end
  return emacs_format(fmt, list[best], floats[best])
end

local function times(fun, values)
  local minutes = {}
  local all_hmm = true
  for _, value in ipairs(values) do
    table.insert(minutes, M.duration_to_minutes(value))
    if not M.is_hmm(value) then
      all_hmm = false
    end
  end
  local result = fun(minutes)
  if all_hmm then
    local whole = math.floor(result + 0.5)
    return ('%d:%02d'):format(math.floor(whole / 60), whole % 60)
  end
  return Clocktable.duration(result)
end

local function sum(list)
  local total = 0
  for _, value in ipairs(list) do
    total = total + value
  end
  return total
end

local function count(list, predicate)
  local n = 0
  for _, value in ipairs(list) do
    if predicate(value) then
      n = n + 1
    end
  end
  return n
end

local function round_half_even(value)
  local floor = math.floor(value)
  local diff = value - floor
  if diff > 0.5 or (diff == 0.5 and floor % 2 == 1) then
    return floor + 1
  end
  return floor
end

-- Age summaries accept both timestamps and canonical durations. Use one
-- reference instant throughout a view, including summaries of summaries.
local function age_summary(reduce)
  return function(values, _, now)
    local minutes = {}
    for _, value in ipairs(values) do
      local stamp = value:match('[<%[](%d%d%d%d%-%d%d%-%d%d[^>%]]*)[>%]]')
      local date = stamp and require('orgmode.objects.date').from_string(stamp)
      if date then
        table.insert(minutes, ((now or os.time()) - date.timestamp) / 60)
      elseif M.is_hmm(value) or value:match('^%-?%d+%.?%d*%s*%a+') or tonumber(value) then
        table.insert(minutes, (value:sub(1, 1) == '-' and -1 or 1) * M.duration_to_minutes(value:gsub('^%-', '')))
      else
        error('Invalid age: ' .. value, 0)
      end
    end
    local age = reduce(minutes)
    local n = math.floor(math.abs(age))
    local parts = {}
    for _, unit in ipairs({ 'd', 'h', 'min' }) do
      local count = math.floor(n / units[unit])
      if count > 0 then
        table.insert(parts, count .. unit)
        n = n % units[unit]
      end
    end
    return #parts == 0 and '0min' or (age < 0 and '-' or '') .. table.concat(parts, ' ')
  end
end

---@type table<string, fun(values: string[], fmt?: string, now?: number): string>
M.summaries = {
  ['@min'] = age_summary(function(v)     return math.min(unpack(v))
end),
  ['@max'] = age_summary(function(v)     return math.max(unpack(v))
end),
  ['@mean'] = age_summary(function(v)     return sum(v) / #v
end),
  ['+'] = function(values, fmt)
    local list, float = numbers(values)
    return emacs_format(fmt, sum(list), float)
  end,
  ['$'] = function(values)
    return ('%.2f'):format(sum((numbers(values))))
  end,
  ['X'] = function(values)
    local done = count(values, function(v) return v == '[X]' end)
    if done == #values then
      return '[X]'
    elseif done > 0 then
      return '[-]'
    end
    return '[ ]'
  end,
  ['X/'] = function(values)
    local done = count(values, function(v)
      local a, b = v:match('^%[([1-9])/([1-9])%]')
      return v == '[X]' or (a ~= nil and a == b)
    end)
    return ('[%d/%d]'):format(done, #values)
  end,
  ['X%'] = function(values)
    local done = count(values, function(v) return v == '[X]' or v == '[100%]' end)
    return ('[%d%%]'):format(round_half_even(100 * done / #values))
  end,
  max = function(values, fmt)
    return extreme(values, fmt, function(a, b) return a > b end)
  end,
  min = function(values, fmt)
    return extreme(values, fmt, function(a, b) return a < b end)
  end,
  mean = function(values, fmt)
    local list = numbers(values)
    return emacs_format(fmt, sum(list) / #list, true)
  end,
  [':'] = function(values)
    return times(sum, values)
  end,
  [':max'] = function(values)
    return times(function(list) return math.max(unpack(list)) end, values)
  end,
  [':min'] = function(values)
    return times(function(list) return math.min(unpack(list)) end, values)
  end,
  [':mean'] = function(values)
    return times(function(list) return sum(list) / #list end, values)
  end,
  ['est+'] = function(values)
    local mean, variance = 0, 0
    for _, value in ipairs(values) do
      local pieces = vim.split(value, '-', { plain = true })
      if #pieces == 2 then
        local low, high = M.to_number(pieces[1]), M.to_number(pieces[2])
        local middle = (low + high) / 2
        mean = mean + middle
        variance = variance + ((low * low + high * high) / 2 - middle * middle)
      elseif #pieces == 1 then
        mean = mean + M.to_number(pieces[1])
      end
    end
    local sd = math.sqrt(variance)
    return ('%.0f-%.0f'):format(mean - sd, mean + sd)
  end,
}

---------------------------------------------------------------------------
-- Values
---------------------------------------------------------------------------

M.special = {
  ITEM = true, TODO = true, PRIORITY = true, TAGS = true, ALLTAGS = true, SCHEDULED = true, DEADLINE = true,
  CLOSED = true, TIMESTAMP = true, TIMESTAMP_IA = true, CATEGORY = true, FILE = true, BLOCKED = true,
  CLOCKSUM = true, CLOCKSUM_T = true,
}

local function tag_string(tags)
  if #tags == 0 then
    return nil
  end
  return ':' .. table.concat(tags, ':') .. ':'
end

---The value of a property of an entry, special ones included; nil when it has none.
---@param entry table as read by Clocktable.scan
---@param property string upper case
---@param context { filename?: string, category?: string, default_priority?: string }
---@return string?
function M.value(entry, property, context)
  if property == 'ITEM' then
    return entry.title
  elseif property == 'TODO' then
    return entry.todo
  elseif property == 'PRIORITY' then
    return entry.priority or context.default_priority or 'B'
  elseif property == 'TAGS' then
    return tag_string(entry.tags)
  elseif property == 'ALLTAGS' then
    return tag_string(entry.all_tags)
  elseif property == 'SCHEDULED' then
    return entry.scheduled
  elseif property == 'DEADLINE' then
    return entry.deadline
  elseif property == 'CLOSED' then
    return entry.closed
  elseif property == 'TIMESTAMP' then
    return entry.active
  elseif property == 'TIMESTAMP_IA' then
    return entry.inactive
  elseif property == 'FILE' then
    return context.filename
  elseif property == 'CATEGORY' then
    local node = entry
    while node do
      if node.properties.CATEGORY then
        return node.properties.CATEGORY
      end
      node = node.parent
    end
    return context.category
  elseif property == 'CLOCKSUM' then
    return entry.clocksum and entry.clocksum > 0 and Clocktable.duration(entry.clocksum) or nil
  elseif property == 'CLOCKSUM_T' then
    return entry.clocksum_today and entry.clocksum_today > 0 and Clocktable.duration(entry.clocksum_today) or nil
  elseif property == 'BLOCKED' then
    return ''
  end
  return entry.properties[property]
end

---The summaries of the entries with children, for every column that has a
---summary type: `entry.summaries[column index]`.
---@param entries table[] in file order
---@param specs OrgColumnSpec[]
---@param context table
function M.summarize(entries, specs, context)
  for _, entry in ipairs(entries) do
    entry.summaries = {}
  end
  local seen = {}
  for index, spec in ipairs(specs) do
    -- only the first column of a property stores its summary in the drawers
    local update = not seen[spec.property]
    seen[spec.property] = true
    local summarize = spec.operator and not M.special[spec.property] and M.summaries[spec.operator]
    if spec.operator and not M.special[spec.property] and not summarize then
      error(('Unknown "%s" operator'):format(spec.operator), 0)
    end
    local levels = {}
    local last_level = 1000
    for i = #entries, 1, -1 do
      local entry = entries[i]
      local level = entry.level
      local value = M.value(entry, spec.property, context)
      local value_set = value ~= nil and vim.trim(value) ~= ''
      if level < last_level then
        local summary
        if summarize then
          local values = {}
          local deeper = {}
          for l in pairs(levels) do
            if l > level then
              table.insert(deeper, l)
            end
          end
          table.sort(deeper)
          for _, l in ipairs(deeper) do
            vim.list_extend(values, levels[l])
          end
          if #values > 0 then
            summary = summarize(values, spec.format, context.now)
          end
        end
        if summary then
          entry.summaries[index] = summary
          -- as Emacs: a property the entry has takes the summary as its value
          local new_value = vim.trim(summary)
          if update and value ~= nil and value ~= new_value then
            entry.properties[spec.property] = new_value
            if context.edits and entry.property_lines and entry.property_lines[spec.property] then
              context.edits[entry.property_lines[spec.property]] = { name = spec.property, value = new_value }
            end
          end
        end
        if summary or value_set then
          levels[level] = levels[level] or {}
          table.insert(levels[level], 1, summary or value)
        end
        for l in pairs(levels) do
          if l > level then
            levels[l] = nil
          end
        end
      elseif value_set then
        levels[level] = levels[level] or {}
        table.insert(levels[level], 1, value)
      end
      last_level = level
    end
  end
end

---What a column shows for an entry.
---@return string value, string displayed
function M.cell(entry, index, spec, context)
  local value = entry.summaries and entry.summaries[index] or M.value(entry, spec.property, context) or ''
  local displayed = value
  if spec.property == 'DEADLINE' or spec.property == 'SCHEDULED' or spec.property == 'TIMESTAMP' then
    displayed = value:gsub('<(%d%d%d%d%-%d%d%-%d%d[^>]*)>', '[%1]')
  elseif spec.property ~= 'ITEM' and spec.format then
    local ok, text = pcall(string.format, spec.format, M.to_number(value))
    displayed = ok and text or value
  end
  return value, displayed
end

---------------------------------------------------------------------------
-- The rows of a view
---------------------------------------------------------------------------

local function read_file(path)
  local bufnr = vim.fn.bufnr(path)
  if bufnr > 0 and vim.api.nvim_buf_is_loaded(bufnr) then
    return vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  end
  local ok, lines = pcall(vim.fn.readfile, path)
  return ok and lines or nil
end

local function keyword_line(lines, name)
  local pattern = '^#%+' .. name:gsub('%a', function(c)
    return '[' .. c:upper() .. c:lower() .. ']'
  end) .. ':%s*(.-)%s*$'
  for _, line in ipairs(lines) do
    local value = line:match(pattern)
    if value then
      return value
    end
  end
end

local function todo_keywords(lines)
  local config = require('orgmode.config')
  local words = {}
  local ok, global = pcall(function()
    return config:get_todo_keywords():keys()
  end)
  if ok and type(global) == 'table' then
    for word in pairs(global) do
      table.insert(words, word)
    end
  end
  for _, line in ipairs(lines) do
    local value = line:match('^#%+[Tt][Oo][Dd][Oo]:%s*(.*)$') or line:match('^#%+[Ss][Ee][Qq]_[Tt][Oo][Dd][Oo]:%s*(.*)$')
    if value then
      for word in value:gmatch('%S+') do
        if word ~= '|' then
          table.insert(words, (word:gsub('%(.*%)$', '')))
        end
      end
    end
  end
  return words
end

---@class OrgColumnView
---@field specs OrgColumnSpec[]
---@field rows { level: integer, line: integer, entry: table, values: string[], cells: string[] }[]
---@field filename? string

---The column view of a text.
---@param lines string[]
---@param opts { row?: integer, format?: string, filename?: string, maxlevel?: integer, match?: string, skip_empty?: boolean, exclude_tags?: string[], now?: integer }
---  `row`: a line in the entry whose subtree is shown; nil for the whole text
---@return OrgColumnView
function M.view(lines, opts)
  opts = opts or {}
  local now = opts.now or os.time()
  local entries = Clocktable.scan(lines, { keywords = todo_keywords(lines) })
  -- clock sums for CLOCKSUM
  local today_from, today_to = Clocktable.special_range('today', now)
  local today_entries = Clocktable.scan(lines, { keywords = {}, from = today_from, to = today_to })
  Clocktable.sum(entries)
  Clocktable.sum(today_entries)
  for i, entry in ipairs(entries) do
    entry.clocksum = entry.total
    entry.clocksum_today = today_entries[i] and today_entries[i].total or 0
  end

  -- the entry the view starts at
  local top
  if opts.row then
    for _, entry in ipairs(entries) do
      if entry.line <= opts.row then
        top = entry
      end
    end
  end
  -- the format: asked for, a COLUMNS property at or above the top entry, the file's, the default
  local format = opts.format
  if top then
    -- as Emacs: the view starts at the nearest entry with a COLUMNS property
    local node = top
    while node do
      if node.properties.COLUMNS then
        top = node
        format = format or node.properties.COLUMNS
        break
      end
      node = node.parent
    end
  end
  format = format or keyword_line(lines, 'COLUMNS') or M.default_format
  local specs = M.compile_format(format)

  local scope = {}
  if top then
    local inside = false
    for _, entry in ipairs(entries) do
      if entry == top then
        inside = true
        table.insert(scope, entry)
      elseif inside then
        if entry.level <= top.level then
          break
        end
        table.insert(scope, entry)
      end
    end
  else
    scope = entries
  end

  local context = {
    now = now,
    edits = opts.edits,
    filename = opts.filename,
    category = keyword_line(lines, 'CATEGORY')
      or (opts.filename and vim.fn.fnamemodify(opts.filename, ':t:r') or nil),
  }
  M.summarize(scope, specs, context)

  local matcher = Clocktable.matcher_for(opts.match)
  local excluded = {}
  for _, tag in ipairs(opts.exclude_tags or {}) do
    excluded[tag] = true
  end
  local has_item = false
  for _, spec in ipairs(specs) do
    if spec.property == 'ITEM' then
      has_item = true
    end
  end

  local rows = {}
  local skip_below
  for _, entry in ipairs(scope) do
    if skip_below and entry.level > skip_below then
      -- inside an archived or commented subtree
    else
      skip_below = nil
      local archived = vim.tbl_contains(entry.tags, 'ARCHIVE')
      if archived or entry.commented then
        skip_below = entry.level
      end
      local keep = not archived and not entry.commented
      if keep and opts.maxlevel and entry.level > opts.maxlevel then
        keep = false
      end
      if keep and matcher and not matcher(entry) then
        keep = false
      end
      if keep then
        local values, cells = {}, {}
        for index, spec in ipairs(specs) do
          local value, displayed = M.cell(entry, index, spec, context)
          values[index] = value
          cells[index] = spec.property == 'ITEM' and value or displayed
        end
        if opts.skip_empty then
          local distinct, seen = 0, {}
          for _, cell in ipairs(cells) do
            if cell ~= '' and not seen[cell] then
              seen[cell] = true
              distinct = distinct + 1
            end
          end
          if distinct == 0 or (has_item and distinct == 1) then
            keep = false
          end
        end
        if keep then
          for _, tag in ipairs(entry.all_tags) do
            if excluded[tag] then
              keep = false
            end
          end
        end
        if keep then
          table.insert(rows, { level = entry.level, line = entry.line, entry = entry, values = values, cells = cells })
        end
      end
    end
  end
  return { format = format, specs = specs, rows = rows, filename = opts.filename, edits = opts.edits }
end

---------------------------------------------------------------------------
-- The dynamic block
---------------------------------------------------------------------------

---A heading as it may stand in a table cell (org-columns--clean-item).
---@param item string
---@return string
function M.clean_item(item)
  -- an object goes with the blanks after it
  item = item:gsub('%[fn:[^%]]*%]%s*', '')
  item = item:gsub('<<<.->>>%s*', ''):gsub('<<.->>%s*', '')
  item = item:gsub('%[%d*%%%]%s*', ''):gsub('%[%d*/%d*%]%s*', '')
  item = item:gsub('src_%w+%b[]%b{}%s*', ''):gsub('src_%w+%b{}%s*', '')
  item = item:gsub('%s+$', '')
  item = item:gsub('|', '\\vert{}')
  return item
end

local function link_search(title)
  local search = vim.trim((title:gsub('%[%d*%%%]', ''):gsub('%[%d*/%d*%]', '')))
  search = search:gsub('%s+', ' ')
  return '*' .. search:gsub('([%[%]])', '\\%1')
end

---Find the entry with an ID: its file's lines and its line.
local function find_id(id, context)
  local function in_lines(lines)
    local heading
    for i, line in ipairs(lines) do
      if line:match('^%*+%s') then
        heading = i
      elseif heading then
        local value = line:match('^%s*:[Ii][Dd]:%s*(.-)%s*$')
        if value == id then
          return heading
        end
      end
    end
  end
  local row = in_lines(context.lines)
  if row then
    return context.lines, row, context.filename
  end
  local ok, org = pcall(require, 'orgmode')
  if ok and org.files then
    for _, file in ipairs(org.files:all()) do
      if file.filename ~= context.filename then
        local lines = read_file(file.filename)
        row = lines and in_lines(lines)
        if row then
          return lines, row, file.filename
        end
      end
    end
  end
  error(('Cannot find entry with :ID: %s'):format(id), 0)
end

---@param params table
---@param context OrgDblockContext
---@return string[]
function M.write(params, context)
  local id = params.id
  local lines, row, filename = context.lines, nil, context.filename
  if id == 'global' then
    row = nil
  elseif id == nil or id == false or id == 'local' then
    row = context.row
    local in_entry = false
    for i = row, 1, -1 do
      if lines[i]:match('^%*+%s') then
        in_entry = true
        break
      end
    end
    if not in_entry then
      row = nil
    end
  elseif type(id) == 'string' and id:match('^file:') then
    filename = vim.fn.fnamemodify(vim.fn.expand(id:sub(6)), ':p')
    lines = read_file(filename)
    if not lines then
      error(('No such file: "%s"'):format(id), 0)
    end
  else
    lines, row, filename = find_id(tostring(id), context)
  end

  local view = M.view(lines, {
    row = row,
    format = type(params.format) == 'string' and params.format or nil,
    filename = filename,
    maxlevel = tonumber(params.maxlevel),
    match = type(params.match) == 'string' and params.match or nil,
    skip_empty = params['skip-empty-rows'] and true or false,
    exclude_tags = type(params['exclude-tags']) == 'table' and params['exclude-tags'] or nil,
    now = context.now,
    -- summaries are stored in the drawers of the file the block is in only
    edits = lines == context.lines and {} or nil,
    collect_edits = true,
  })
  for edit_row, edit in pairs(view.edits or {}) do
    local indent = context.lines[edit_row]:match('^%s*')
    table.insert(context.edits, { row = edit_row, text = ('%s%-10s %s'):format(indent, ':' .. edit.name .. ':', edit.value) })
  end

  local item_index
  local widths, any_width = {}, false
  local titles = {}
  for index, spec in ipairs(view.specs) do
    if spec.property == 'ITEM' and not item_index then
      item_index = index
    end
    widths[index] = spec.width
    any_width = any_width or spec.width ~= nil
    titles[index] = spec.title
  end

  local hlines = params.hlines
  local tbl = { titles, 'hline' }
  for _, view_row in ipairs(view.rows) do
    if tbl[#tbl] ~= 'hline' and (hlines == true or (type(hlines) == 'number' and view_row.level <= hlines)) then
      table.insert(tbl, 'hline')
    end
    local cells = vim.deepcopy(view_row.cells)
    if item_index then
      local raw = cells[item_index]
      local item = M.clean_item(raw)
      if params.link then
        local target = link_search(raw)
        if filename and filename ~= '' then
          target = ('file:%s::%s'):format(filename, target)
        end
        item = ('[[%s][%s]]'):format(target, item)
      end
      if params.indent and view_row.level > 1 then
        item = '\\_' .. string.rep(' ', 2 * (view_row.level - 1)) .. item
      end
      cells[item_index] = item
    end
    table.insert(tbl, cells)
  end
  if params.vlines then
    for i, cells in ipairs(tbl) do
      if cells ~= 'hline' then
        table.insert(cells, 1, '')
        tbl[i] = cells
      end
    end
    local last = { '/' }
    for _ = 1, #view.specs do
      table.insert(last, '<>')
    end
    table.insert(tbl, last)
  end
  if any_width then
    local cookie = {}
    for index = 1, #view.specs do
      cookie[index] = widths[index] and ('<%d>'):format(widths[index]) or ''
    end
    table.insert(tbl, 1, cookie)
  end

  local out = {}
  local content = vim.deepcopy(context.content or {})
  -- lines such as #+NAME: before the table stay
  while content[1] and content[1]:match('^%s*#%+') and not content[1]:match('^%s*#%+[Tt][Bb][Ll][Ff][Mm]:') do
    table.insert(out, vim.trim(table.remove(content, 1)))
  end
  local table_lines = {}
  for _, cells in ipairs(tbl) do
    table.insert(table_lines, cells == 'hline' and '|-|' or ('|' .. table.concat(cells, '|') .. '|'))
  end
  local formulas = {}
  for _, line in ipairs(content) do
    if line:match('^%s*#%+[Tt][Bb][Ll][Ff][Mm]:') then
      table.insert(formulas, vim.trim(line))
    end
  end
  if #formulas > 0 then
    local Formula = require('orgmode.org.structure.formula')
    local Table = require('orgmode.org.structure.table')
    local rows = Table.parse(Align.align(table_lines))
    local new_rows = Formula.calculate(rows, Formula.parse_tblfm(formulas))
    table_lines = Table.render(new_rows, '')
  end
  vim.list_extend(out, Align.align(table_lines))
  vim.list_extend(out, formulas)
  return out
end

return M
