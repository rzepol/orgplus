-- Grid and radar plots use the same column selection, but have different
-- data layouts. Generate numeric coordinates here so labels never enter
-- a gnuplot expression.
local M = {}

function M.quote(text)
  return "'" .. tostring(text):gsub("'", "''") .. "'"
end

local function columns(rows, params, count)
  local selected = {}
  local ind = params.ind
  if params.plot_type == 'radar' and ind == 0 then
    ind = 1
  end
  if type(ind) ~= 'number' or ind < 0 or ind > count or ind % 1 ~= 0 then
    error('Invalid independent column for ' .. params.plot_type, 0)
  end
  for c = 1, count do
    if c ~= ind and (not params.deps or vim.tbl_contains(params.deps, c)) then
      table.insert(selected, c)
    end
  end
  if #rows == 0 or #selected == 0 then
    error('No data for ' .. params.plot_type, 0)
  end
  return selected, ind
end

function M.prepare(rows, params, count)
  local selected, ind = columns(rows, params, count)
  params.selected = selected
  if params.plot_type == 'grid' then
    if ind > 0 then
      local labels = {}
      for i, row in ipairs(rows) do
        labels[i] = M.quote(row[ind] or '') .. ' ' .. i
      end
      params.yticks = table.concat(labels, ', ')
    end
    return
  end

  if #rows < 3 then
    error('A radar plot needs at least three axes', 0)
  end
  local ticks = tonumber(params.ticks or 5)
  if not ticks or ticks < 0 or ticks > 100 or ticks % 1 ~= 0 then
    error('Expected 0 to 100 radar ticks', 0)
  end
  params.ticks = ticks
  params.axes = {}
  for i, row in ipairs(rows) do
    local lo, hi = math.huge, -math.huge
    for _, c in ipairs(selected) do
      local n = tonumber(row[c])
      if not n or n ~= n or math.abs(n) == math.huge then
        error(('Expected a number on radar axis %d, column %d'):format(i, c), 0)
      end
      lo, hi = math.min(n, lo), math.max(n, hi)
    end
    -- Round outwards to the same order of magnitude as Org Plot.
    if lo == hi then
      lo, hi = math.min(0, lo), math.max(0, hi)
      if lo == hi then
        hi = 1
      end
    end
    local factor = 10 ^ math.ceil(1 - math.log10(hi - lo))
    lo = tonumber(params.ymin) or math.floor(lo * factor) / factor
    hi = tonumber(params.ymax) or math.ceil(hi * factor) / factor
    if hi <= lo then
      error('Radar maximum must exceed the minimum', 0)
    end
    local angle = 2 * math.pi * (i - 1) / #rows
    params.axes[i] = { x = math.sin(angle), y = math.cos(angle), name = row[ind], lo = lo, hi = hi }
  end
end

-- Each cell contributes both vertical corners on both edges. Blank
-- lines separate scans so pm3d fills the rectangles without interpolating.
function M.grid(rows, params)
  local out = {}
  for j, c in ipairs(params.selected) do
    for x = j - 1, j do
      for i, row in ipairs(rows) do
        local z = tonumber(row[c]) or 0
        table.insert(out, ('%f  %f  %f'):format(x, i - 0.5, z))
        table.insert(out, ('%f  %f  %f'):format(x, i + 0.5, z))
      end
      table.insert(out, '')
    end
  end
  return out
end

function M.radar(rows, params)
  local out = {}
  for i, axis in ipairs(params.axes) do
    local coords = {}
    for _, c in ipairs(params.selected) do
      local r = (tonumber(rows[i][c]) - axis.lo) / (axis.hi - axis.lo)
      r = math.max(0, math.min(1, r))
      table.insert(coords, ('%.12g\t%.12g'):format(r * axis.x, r * axis.y))
    end
    table.insert(out, table.concat(coords, '\t'))
  end
  table.insert(out, out[1])
  return out
end

function M.radar_script(params, data_file)
  local out = {
    'set size ratio -1',
    'unset border',
    'unset tics',
    'set xrange [-1.4:1.4]',
    'set yrange [-1.3:1.3]',
    'set key outside',
  }
  local function segment(x1, y1, x2, y2)
    table.insert(out, ("set arrow from %g,%g to %g,%g nohead back lc rgb '#bbbbbb'"):format(x1, y1, x2, y2))
  end
  local axes = params.axes
  for i, axis in ipairs(axes) do
    local next_axis = axes[i % #axes + 1]
    segment(0, 0, axis.x, axis.y)
    table.insert(
      out,
      ('set label %s at %g,%g center noenhanced'):format(M.quote(axis.name), axis.x * 1.15, axis.y * 1.15)
    )
    local ticks = math.max(1, params.ticks)
    for tick = 1, ticks do
      local r = tick / ticks
      segment(axis.x * r, axis.y * r, next_axis.x * r, next_axis.y * r)
      if params.ticks > 0 and (i == 1 or not (params.ymin and params.ymax)) then
        local label = ('%.4g'):format(axis.lo + r * (axis.hi - axis.lo))
        table.insert(out, ('set label %s at %g,%g offset 0.3,0.3'):format(M.quote(label), axis.x * r, axis.y * r))
      end
    end
  end
  local plots = {}
  for j, c in ipairs(params.selected) do
    local title = params.labels and params.labels[c] or c
    plots[j] = ('%s using %d:%d with linespoints lw 2 title %s'):format(
      M.quote(data_file),
      j * 2 - 1,
      j * 2,
      M.quote(title)
    )
  end
  table.insert(out, 'plot ' .. table.concat(plots, ', '))
  return table.concat(out, '\n')
end

return M
