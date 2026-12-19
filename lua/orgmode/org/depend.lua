-- Dependencies between entries by property (Emacs: org-depend, from
-- org-contrib).
--
--   :TRIGGER: chain-siblings(NEXT)
--       when this entry is done, the next entry at its level gets the
--       keyword NEXT and this trigger, so the chain goes on
--   :TRIGGER: chain-siblings-scheduled
--       the next entry at its level gets this entry's SCHEDULED date
--   :TRIGGER: some-id(TODO)
--       the entry with the ID `some-id` gets the keyword TODO
--   :BLOCKER: previous-sibling
--       cannot be done before the entry above it at its level is
--   :BLOCKER: some-id other-id
--       cannot be done before those entries are
--
-- Several values in one property are separated by blanks. Entries are
-- looked for in the same file.
local M = {}

local function level_of(line)
  local stars = line:match('^(%*+)%s')
  return stars and #stars or nil
end

--- The row of the heading of ROW's entry.
local function heading_of(lines, row)
  while row >= 1 and not level_of(lines[row]) do
    row = row - 1
  end
  return row >= 1 and row or nil
end

--- The rows of the property drawer of the entry at ROW.
local function drawer(lines, row)
  local index = row + 1
  while lines[index] and lines[index]:match('^%s*[A-Z]+:%s') and not lines[index]:match('^%s*:') do
    index = index + 1
  end
  if not (lines[index] and lines[index]:match('^%s*:PROPERTIES:%s*$')) then
    return nil, index
  end
  for last = index + 1, #lines do
    if lines[last]:match('^%s*:END:%s*$') then
      return index, last
    end
    if level_of(lines[last]) then
      break
    end
  end
  return nil, index
end

---@return string? value
function M.property(lines, row, name)
  local first, last = drawer(lines, row)
  if not first then
    return nil
  end
  for index = first + 1, last - 1 do
    local key, value = lines[index]:match('^%s*:([^:%s]+):%s*(.-)%s*$')
    if key and key:upper() == name:upper() then
      return value
    end
  end
  return nil
end

--- Add VALUE to the blank-separated values of a property; LINES changes.
function M.add_to_property(lines, row, name, value)
  local first, last = drawer(lines, row)
  if not first then
    local _, at = drawer(lines, row)
    table.insert(lines, at, ':PROPERTIES:')
    table.insert(lines, at + 1, ('%-10s %s'):format(':' .. name .. ':', value))
    table.insert(lines, at + 2, ':END:')
    return
  end
  for index = first + 1, last - 1 do
    local key, old = lines[index]:match('^%s*:([^:%s]+):%s*(.-)%s*$')
    if key and key:upper() == name:upper() then
      for _, one in ipairs(vim.split(old, '%s+', { trimempty = true })) do
        if one == value then
          return
        end
      end
      lines[index] = ('%-10s %s'):format(':' .. name .. ':', vim.trim(old .. ' ' .. value))
      return
    end
  end
  table.insert(lines, last, ('%-10s %s'):format(':' .. name .. ':', value))
end

local function sibling(lines, row, step)
  local level = level_of(lines[row])
  local index = row + step
  while index >= 1 and index <= #lines do
    local other = level_of(lines[index])
    if other then
      if other == level then
        return index
      elseif other < level then
        return nil
      end
    end
    index = index + step
  end
  return nil
end

--- The keyword of a heading line, among KEYWORDS (word -> is it done).
local function keyword_of(line, keywords)
  local word = line:match('^%*+%s+(%S+)')
  if word and keywords[word] ~= nil then
    return word
  end
  return nil
end

local function is_done(line, keywords)
  local word = keyword_of(line, keywords)
  return word ~= nil and keywords[word] == true
end

local function set_keyword(lines, row, keyword, keywords)
  local stars, rest = lines[row]:match('^(%*+)%s+(.*)$')
  local old = keyword_of(lines[row], keywords)
  if old then
    rest = rest:sub(#old + 1):gsub('^%s+', '')
  end
  lines[row] = stars .. ' ' .. keyword .. (rest ~= '' and (' ' .. rest) or '')
end

local function find_id(lines, id)
  for row, line in ipairs(lines) do
    if level_of(line) and M.property(lines, row, 'ID') == id then
      return row
    end
  end
  return nil
end

local function scheduled_of(lines, row)
  local line = lines[row + 1]
  return line and line:match('SCHEDULED:%s*(%b<>)') or nil
end

local function set_scheduled(lines, row, stamp)
  local line = lines[row + 1]
  if line and line:match('^%s*[A-Z]+:%s') and not line:match('^%s*:') and (line:match('SCHEDULED:') or line:match('DEADLINE:') or line:match('CLOSED:')) then
    if line:match('SCHEDULED:') then
      lines[row + 1] = line:gsub('SCHEDULED:%s*%b<>', function()
        return 'SCHEDULED: ' .. stamp
      end, 1)
    else
      local indent = line:match('^%s*')
      lines[row + 1] = indent .. 'SCHEDULED: ' .. stamp .. ' ' .. line:sub(#indent + 1)
    end
  else
    table.insert(lines, row + 1, 'SCHEDULED: ' .. stamp)
  end
end

---What keeps the entry of ROW from being done, by its BLOCKER property.
---@param lines string[]
---@param row integer
---@param keywords table<string, boolean> keyword -> whether it is a done keyword
---@return string? blocker the heading that blocks, or nil
function M.blocker(lines, row, keywords)
  row = heading_of(lines, row)
  if not row then
    return nil
  end
  local value = M.property(lines, row, 'BLOCKER')
  if not value then
    return nil
  end
  for _, one in ipairs(vim.split(value, '%s+', { trimempty = true })) do
    local other
    if one == 'previous-sibling' then
      other = sibling(lines, row, -1)
    else
      other = find_id(lines, one)
    end
    if other and other ~= row and not is_done(lines[other], keywords) then
      return (lines[other]:gsub('^%*+%s+', ''))
    end
  end
  return nil
end

---Do what the TRIGGER property of the entry of ROW says, now that the
---entry is done. LINES changes.
---@return string[] what was done, in words
function M.trigger(lines, row, keywords)
  local done = {}
  row = heading_of(lines, row)
  local value = row and M.property(lines, row, 'TRIGGER')
  if not value then
    return done
  end
  for _, one in ipairs(vim.split(value, '%s+', { trimempty = true })) do
    local chained = one:match('^chain%-siblings%((.-)%)$')
    local name, keyword = one:match('^([^()]+)%(([^)]*)%)$')
    if chained then
      local next_row = sibling(lines, row, 1)
      if next_row then
        set_keyword(lines, next_row, chained, keywords)
        M.add_to_property(lines, next_row, 'TRIGGER', one)
        table.insert(done, ('%s: %s'):format(chained, (lines[next_row]:gsub('^%*+%s+', ''))))
      end
    elseif one == 'chain-siblings-scheduled' then
      local stamp = scheduled_of(lines, row)
      local next_row = sibling(lines, row, 1)
      if stamp and next_row then
        -- the drawer first: the planning line goes above it
        M.add_to_property(lines, next_row, 'TRIGGER', one)
        set_scheduled(lines, next_row, stamp)
        table.insert(done, ('scheduled %s: %s'):format(stamp, (lines[next_row]:gsub('^%*+%s+', ''))))
      end
    elseif name and not name:match('^chain%-') then
      local other = find_id(lines, name)
      if other and keyword ~= '' then
        set_keyword(lines, other, keyword, keywords)
        table.insert(done, ('%s: %s'):format(keyword, (lines[other]:gsub('^%*+%s+', ''))))
      end
    end
  end
  return done
end

--- The keywords of a headline's file: word -> whether it is a done keyword.
function M.keywords_of(headline)
  local out = {}
  local ok, keywords = pcall(function()
    return headline.file:get_todo_keywords():all()
  end)
  for _, keyword in ipairs(ok and keywords or {}) do
    out[keyword.value] = keyword.type == 'DONE'
  end
  return out
end

--- For the command that changes a keyword: the blocker of the entry at the
--- cursor's buffer row.
function M.blocker_in_buffer(buf, row, keywords)
  return M.blocker(vim.api.nvim_buf_get_lines(buf, 0, -1, false), row, keywords)
end

--- For the same command, after the entry became done.
function M.trigger_in_buffer(buf, row, keywords)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local before = table.concat(lines, '\n')
  local done = M.trigger(lines, row, keywords)
  if table.concat(lines, '\n') ~= before then
    -- only the rows that differ, so that marks and folds elsewhere stay
    local old = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local first = 1
    while old[first] and old[first] == lines[first] do
      first = first + 1
    end
    local old_last, new_last = #old, #lines
    while old_last >= first and new_last >= first and old[old_last] == lines[new_last] do
      old_last = old_last - 1
      new_last = new_last - 1
    end
    vim.api.nvim_buf_set_lines(buf, first - 1, old_last, false, vim.list_slice(lines, first, new_last))
  end
  return done
end

return M
