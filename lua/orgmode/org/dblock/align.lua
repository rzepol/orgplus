-- A table laid out as Emacs lays it out (org-table-align): a column in which
-- at least half of the filled cells are numbers is aligned to the right.
local M = {}

---A cell as it shows: a link as its description, or as its target when it has none.
local function visible(cell)
  local out = {}
  local pos = 1
  while true do
    local open = cell:find('[[', pos, true)
    if not open then
      break
    end
    -- the target ends at the first "]" that is not escaped
    local i = open + 2
    local target_end
    while i <= #cell do
      local char = cell:sub(i, i)
      if char == '\\' then
        i = i + 1
      elseif char == ']' then
        target_end = i
        break
      end
      i = i + 1
    end
    if not target_end then
      break
    end
    local after = cell:sub(target_end + 1, target_end + 1)
    if after == ']' then
      table.insert(out, cell:sub(pos, open - 1))
      table.insert(out, cell:sub(open + 2, target_end - 1))
      pos = target_end + 2
    elseif after == '[' then
      local close = cell:find(']]', target_end + 2, true)
      if not close then
        break
      end
      table.insert(out, cell:sub(pos, open - 1))
      table.insert(out, cell:sub(target_end + 2, close - 1))
      pos = close + 2
    else
      table.insert(out, cell:sub(pos, target_end))
      pos = target_end + 1
    end
  end
  table.insert(out, cell:sub(pos))
  return table.concat(out)
end

---@param cell string
---@return integer
function M.width(cell)
  return vim.fn.strdisplaywidth(visible(cell))
end

---@param cell string
---@return boolean
function M.is_number(cell)
  if cell:match('^[<>]?[-+^.0-9]*[0-9][-+^.0-9eEdDx()%%:]*$') then
    return true
  end
  return cell == 'nan' or cell:match('^[-+u]?inf$') ~= nil
end

---@param line string a table line
---@return string[]? cells nil for a rule
function M.cells(line)
  local body = vim.trim(line)
  if body:match('^|%-') then
    return nil
  end
  body = body:gsub('^|', ''):gsub('|%s*$', '')
  local cells = {}
  for cell in (body .. '|'):gmatch('(.-)|') do
    table.insert(cells, vim.trim(cell))
  end
  return cells
end

---@param lines string[] table lines, rules written as `|-`
---@return string[]
function M.align(lines)
  local rows = {}
  local columns = 0
  for _, line in ipairs(lines) do
    local cells = M.cells(line)
    table.insert(rows, cells or false)
    if cells then
      columns = math.max(columns, #cells)
    end
  end
  local widths, numbers = {}, {}
  for c = 1, columns do
    local width, filled, numeric = 1, 0, 0
    for _, cells in ipairs(rows) do
      local cell = cells and cells[c] or ''
      if cells and cell ~= '' then
        width = math.max(width, M.width(cell))
        filled = filled + 1
        if M.is_number(cell) then
          numeric = numeric + 1
        end
      end
    end
    widths[c] = width
    numbers[c] = filled > 0 and numeric / filled >= 0.5
  end
  local result = {}
  for _, cells in ipairs(rows) do
    local parts = {}
    for c = 1, columns do
      if not cells then
        table.insert(parts, string.rep('-', widths[c] + 2))
      else
        local cell = cells[c] or ''
        local pad = string.rep(' ', widths[c] - M.width(cell))
        table.insert(parts, numbers[c] and (' ' .. pad .. cell .. ' ') or (' ' .. cell .. pad .. ' '))
      end
    end
    table.insert(result, '|' .. table.concat(parts, cells and '|' or '+') .. '|')
  end
  return result
end

return M
