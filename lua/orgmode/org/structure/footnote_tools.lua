-- Footnotes as a whole (Emacs: org-footnote-action with a prefix): sort
-- the definitions by their first reference, renumber the numbered ones,
-- normalize all of them to numbers, delete one.
local config = require('orgmode.config')
local footnote = require('orgmode.org.structure.footnote')
local outline = require('orgmode.files.outline')
local M = {}

local function level_of(line)
  local stars = line:match('^(%*+)%s')
  return stars and #stars or nil
end

--- The references of LINES in the order they are read:
--- { row, from, to, label, inline? } with 1-based inclusive columns.
function M.references(lines)
  local out = {}
  for row, line in ipairs(lines) do
    local init = 1
    while true do
      local start = line:find('[fn:', init, true)
      if not start then
        break
      end
      -- up to the matching bracket
      local depth, stop = 0, nil
      for index = start, #line do
        local c = line:sub(index, index)
        if c == '[' then
          depth = depth + 1
        elseif c == ']' then
          depth = depth - 1
          if depth == 0 then
            stop = index
            break
          end
        end
      end
      if not stop then
        break
      end
      local inner = line:sub(start + 4, stop - 1)
      local label, text = inner:match('^([%w_%-]*):(.*)$')
      if not label then
        label = inner:match('^[%w_%-]+$')
      end
      local definition = start == 1 and text == nil
      if label and not definition and not (label == '' and text == nil) then
        table.insert(out, { row = row, from = start, to = stop, label = label, inline = text })
      end
      init = stop + 1
    end
  end
  return out
end

--- The definitions of LINES: { label, first, last, lines } where the rows
--- do not include the empty lines after the text.
function M.definitions(lines)
  local out = {}
  local row = 1
  while row <= #lines do
    local label = lines[row]:match('^%[fn:([%w_%-]+)%]')
    if label then
      local last = row
      local index = row + 1
      while index <= #lines do
        local line = lines[index]
        if level_of(line) or line:match('^%[fn:[%w_%-]+%]') then
          break
        end
        if line:match('^%s*$') then
          if not lines[index + 1] or lines[index + 1]:match('^%s*$') then
            break
          end
        else
          last = index
        end
        index = index + 1
      end
      table.insert(out, { label = label, first = row, last = last, lines = vim.list_slice(lines, row, last) })
      row = last + 1
    else
      row = row + 1
    end
  end
  return out
end

--- Labels in the order of their first reference.
local function order_of(references)
  local order, seen = {}, {}
  for _, ref in ipairs(references) do
    if ref.label ~= '' and not seen[ref.label] then
      seen[ref.label] = true
      table.insert(order, ref.label)
    end
  end
  return order, seen
end

--- LINES without their definitions (and the empty lines after each), and
--- the row of the "Footnotes" heading, made at the end when missing.
local function without_definitions(lines, definitions)
  local drop = {}
  for _, definition in ipairs(definitions) do
    for row = definition.first, definition.last do
      drop[row] = true
    end
    local after = definition.last + 1
    while lines[after] and lines[after]:match('^%s*$') do
      drop[after] = true
      after = after + 1
    end
  end
  local out = {}
  for row, line in ipairs(lines) do
    if not drop[row] then
      table.insert(out, line)
    end
  end
  if not config.org_footnote_section then
    return out
  end
  local section
  for row, line in ipairs(out) do
    if footnote.is_section(line) then
      section = row
    end
  end
  if section then
    -- A section that held nothing but definitions goes to the end of the
    -- file, as in Emacs. One with other text stays where it is (Emacs
    -- deletes that text).
    local after = section + 1
    while out[after] and out[after]:match('^%s*$') do
      after = after + 1
    end
    if out[after] and level_of(out[after]) then
      for _ = section, after - 1 do
        table.remove(out, section)
      end
      section = nil
    end
  end
  if not section then
    while #out > 0 and out[#out]:match('^%s*$') do
      table.remove(out)
    end
    table.insert(out, '')
    table.insert(out, '* ' .. config.org_footnote_section)
    section = #out
  end
  return out, section
end

--- Put DEFINITIONS (each a list of lines) below the Footnotes heading.
local function place(lines, section, texts)
  -- what the section holds besides definitions stays after them
  local at = section + 1
  while lines[at] and lines[at]:match('^%s*$') do
    table.remove(lines, at)
  end
  local block = {}
  for _, text in ipairs(texts) do
    table.insert(block, '')
    vim.list_extend(block, text)
  end
  if lines[at] and #block > 0 then
    table.insert(block, '')
  end
  for index, line in ipairs(block) do
    table.insert(lines, at + index - 1, line)
  end
  return lines
end

-- Place each definition once, at the end of the section containing its
-- first reference. Work backwards so insertions cannot move earlier rows.
local function place_by_section(lines, texts)
  local ends, groups = {}, {}
  local next_heading = 0
  for _, ref in ipairs(M.references(lines)) do
    if ref.row >= next_heading then
      next_heading = outline.next_heading(lines, ref.row) or #lines + 1
    end
    ends[ref.label] = ends[ref.label] or next_heading
  end
  for _, text in ipairs(texts) do
    local label = text[1]:match('^%[fn:([^%]]+)%]')
    local at = ends[label] or #lines + 1
    groups[at] = groups[at] or {}
    table.insert(groups[at], text)
  end
  for at = #lines + 1, 1, -1 do
    if groups[at] then
      local last = at - 1
      while last > 0 and vim.trim(lines[last]) == '' do
        last = last - 1
      end
      place(lines, last, groups[at])
    end
  end
  return lines
end

---Sort the definitions by the first reference to each; those nothing
---refers to come last (Emacs: org-footnote-sort).
---@param lines string[]
---@return string[]
function M.sort(lines)
  local definitions = M.definitions(lines)
  if #definitions == 0 then
    return lines
  end
  local order = order_of(M.references(lines))
  local by_label = {}
  for _, definition in ipairs(definitions) do
    by_label[definition.label] = by_label[definition.label] or definition
  end
  local texts, used = {}, {}
  for _, label in ipairs(order) do
    if by_label[label] and not used[label] then
      used[label] = true
      table.insert(texts, by_label[label].lines)
    end
  end
  for _, definition in ipairs(definitions) do
    if not used[definition.label] then
      used[definition.label] = true
      table.insert(texts, definition.lines)
    end
  end
  local out, section = without_definitions(lines, definitions)
  if not section then
    return place_by_section(out, texts)
  end
  return place(out, section, texts)
end

--- Write other labels: MAP is old label -> new label, for references and
--- for the labels of definitions.
local function relabel(lines, map)
  local out = {}
  for row, line in ipairs(lines) do
    out[row] = line:gsub('%[fn:([%w_%-]+)([%]:])', function(label, close)
      return ('[fn:%s%s'):format(map[label] or label, close)
    end)
  end
  return out
end

---Give the numbered footnotes the numbers 1, 2, 3 in the order of their
---first reference (Emacs: org-footnote-renumber-fn:N).
function M.renumber(lines)
  local order, referred = order_of(M.references(lines))
  local map, count = {}, 0
  for _, label in ipairs(order) do
    if label:match('^%d+$') then
      count = count + 1
      map[label] = tostring(count)
    end
  end
  for _, definition in ipairs(M.definitions(lines)) do
    local label = definition.label
    if label:match('^%d+$') and not referred[label] and not map[label] then
      count = count + 1
      map[label] = tostring(count)
    end
  end
  return relabel(lines, map)
end

---Make every footnote a numbered one with a definition, numbered and
---sorted by the first reference (Emacs: org-footnote-normalize).
function M.normalize(lines)
  -- inline footnotes become references with a definition
  local references = M.references(lines)
  local work = vim.deepcopy(lines)
  local extra = {}
  local taken = {}
  for _, definition in ipairs(M.definitions(lines)) do
    taken[definition.label] = true
  end
  for _, ref in ipairs(references) do
    if ref.label ~= '' then
      taken[ref.label] = true
    end
  end
  local made = 0
  for index = #references, 1, -1 do
    local ref = references[index]
    if ref.inline then
      local label = ref.label
      if label == '' then
        repeat
          made = made + 1
          label = 'orgplus-inline-' .. made
        until not taken[label]
        taken[label] = true
      end
      local line = work[ref.row]
      work[ref.row] = line:sub(1, ref.from - 1) .. ('[fn:%s]'):format(label) .. line:sub(ref.to + 1)
      table.insert(extra, 1, { label = label, text = ref.inline })
    end
  end
  if #extra > 0 then
    work = without_definitions(work, {})
    for _, one in ipairs(extra) do
      table.insert(work, '')
      table.insert(work, ('[fn:%s] %s'):format(one.label, one.text))
    end
  end
  -- every label gets a number, in the order of the first reference
  local order, referred = order_of(M.references(work))
  local map, count = {}, 0
  for _, label in ipairs(order) do
    count = count + 1
    map[label] = '\1' .. count
  end
  for _, definition in ipairs(M.definitions(work)) do
    if not referred[definition.label] and not map[definition.label] then
      count = count + 1
      map[definition.label] = '\1' .. count
    end
  end
  work = relabel(work, map)
  for row, line in ipairs(work) do
    work[row] = line:gsub('%[fn:\1(%d+)', '[fn:%1')
  end
  return M.sort(work)
end

---Renumber and sort (Emacs: `S`).
function M.renumber_and_sort(lines)
  return M.sort(M.renumber(lines))
end

---Delete the footnote LABEL: its references and its definition.
---@return string[] lines, integer removed how many references and definitions went
function M.delete(lines, label)
  local removed = 0
  local work = vim.deepcopy(lines)
  local references = M.references(work)
  for index = #references, 1, -1 do
    local ref = references[index]
    if ref.label == label then
      local line = work[ref.row]
      work[ref.row] = line:sub(1, ref.from - 1) .. line:sub(ref.to + 1)
      removed = removed + 1
    end
  end
  local definitions = M.definitions(work)
  for index = #definitions, 1, -1 do
    local definition = definitions[index]
    if definition.label == label then
      local last = definition.last
      while work[last + 1] and work[last + 1]:match('^%s*$') do
        last = last + 1
      end
      for _ = definition.first, last do
        table.remove(work, definition.first)
      end
      removed = removed + 1
    end
  end
  return work, removed
end

--- The label of the footnote the cursor is on: a reference under the
--- cursor, or the definition of the cursor's line.
function M.label_at(lines, row, col)
  for _, ref in ipairs(M.references(lines)) do
    if ref.row == row and col >= ref.from and col <= ref.to and ref.label ~= '' then
      return ref.label
    end
  end
  for _, definition in ipairs(M.definitions(lines)) do
    if row >= definition.first and row <= definition.last then
      return definition.label
    end
  end
  return nil
end

local function apply(change)
  local buf = vim.api.nvim_get_current_buf()
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local new = change(lines)
  if table.concat(new, '\n') ~= table.concat(lines, '\n') then
    local view = vim.fn.winsaveview()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, new)
    pcall(vim.fn.winrestview, view)
    return true
  end
  return false
end

--- Asks which action; replaced in tests.
M._ask = function()
  vim.api.nvim_echo({ { 'Footnotes: [s]ort  [r]enumber  [S] renumber and sort  [n]ormalize  [d]elete: ' } }, false, {})
  local ok, char = pcall(vim.fn.getcharstr)
  vim.cmd('redraw')
  return ok and char or nil
end

--- Sort, renumber, normalize or delete (Emacs: C-u C-c C-x f).
function M.action(choice)
  choice = choice or M._ask()
  if choice == 's' then
    apply(M.sort)
  elseif choice == 'r' then
    apply(M.renumber)
  elseif choice == 'S' then
    apply(M.renumber_and_sort)
  elseif choice == 'n' then
    apply(M.normalize)
  elseif choice == 'd' then
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    local label = M.label_at(vim.api.nvim_buf_get_lines(0, 0, -1, false), row, col + 1)
    if not label then
      return vim.notify('[orgplus] the cursor is not on a footnote', vim.log.levels.WARN)
    end
    local count = 0
    apply(function(lines)
      local new, removed = M.delete(lines, label)
      count = removed
      return new
    end)
    vim.notify(('[orgplus] footnote %s deleted (%d places)'):format(label, count))
  end
end

return M
