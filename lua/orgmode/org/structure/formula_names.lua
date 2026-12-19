-- The control column is part of the table for coordinates. A rule
-- occupies a physical line, but has no @ number and cannot be named.
local M = {}

local function name(text)
  return text:match('^[a-zA-Z][%w_]*$')
end

function M.constants(lines)
  local values = {}
  local block
  for _, line in ipairs(lines) do
    if block then
      if line:lower():match('^%s*#%+end_' .. block .. '%s*$') then
        block = nil
      end
    elseif line:match('^%s*#%+') then
      block = line:lower():match('^%s*#%+begin_([%w_]+)')
      local text = line:match('^%s*#%+[Cc][Oo][Nn][Ss][Tt][Aa][Nn][Tt][Ss]:%s*(.*)')
      if text then
        for key, value in text:gmatch('([%a][%w_]*)%s*=%s*(%S+)') do
          values[key] = value
        end
      end
    end
  end
  return values
end

function M.analyze(t, opts)
  local columns, locations, values = {}, {}, {}
  local has_columns = false
  for r, index in ipairs(t.data) do
    local row = t.rows[index]
    local mark = row[1]
    if mark and mark:match('^[!$^_#*]$') then
      t.marked = true
    end
    if mark == '!' and not has_columns then
      has_columns = true
      for c = 2, #row do
        if name(row[c]) then
          columns[row[c]] = columns[row[c]] or c
        end
      end
    elseif mark == '$' then
      for c = 2, #row do
        local key, value = row[c]:match('^([%w_%%]+)%s*=%s*(.*)$')
        if key and (name(key) or key == '%') then
          values[key] = value
        end
      end
    elseif mark == '_' or mark == '^' then
      local delta = mark == '_' and 1 or -1
      local adjacent = t.rows[index + delta]
      if type(adjacent) == 'table' then
        for c = 2, #row do
          local key = name(row[c])
          if key then
            locations[key] = ('@%d$%d'):format(r + delta, c)
            -- Org substitutes the starting values before running any formula.
            values[key] = adjacent[c] or ''
          end
        end
      end
    end
  end
  t.columns, t.locations, t.values = columns, locations, values
  t.constant = function(key)
    local value = values[key]
      or (opts.constants or {})[key]
      or require('orgmode.config').org_table_formula_constants[key]
    if value == nil and opts.property and key:match('^PROP_') then
      value = opts.property(key:sub(6))
    end
    if value == nil then
      error('unknown table name $' .. key, 0)
    end
    return tostring(value)
  end
end

-- Field names take precedence on the left. Also allow a named column
-- as a destination so a single format can survive column reordering.
function M.destination(t, lhs)
  return (
    lhs:gsub('%$([%a][%w_]*)', function(key)
      return t.locations[key] or (t.columns[key] and '$' .. t.columns[key])
    end)
  )
end

function M.selected(t, r)
  local mark = t.rows[t.data[r]][1]
  if t.marked then
    return mark == '#' or mark == '*'
  end
  return mark ~= '/'
end

return M
