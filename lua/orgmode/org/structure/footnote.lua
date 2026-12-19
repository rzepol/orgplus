-- New footnotes (Emacs: org-footnote-new, C-c C-x f).
--
-- The reference `[fn:N]` goes after the cursor and the definition into the
-- "Footnotes" section, which is made at the end of the file when it is missing.
local M = {}

local config = require('orgmode.config')
local outline = require('orgmode.files.outline')

function M.is_section(line)
  local name = config.org_footnote_section
  return name and line:match('^%*+%s+' .. vim.pesc(name) .. '%s*$')
end

---The lowest number no footnote of the text uses yet.
---@param lines string[]
---@return string
function M.next_label(lines)
  local used = {}
  for _, line in ipairs(lines) do
    for label in line:gmatch('%[fn:(%d+)[%]:]') do
      used[tonumber(label)] = true
    end
  end
  local n = 1
  while used[n] do
    n = n + 1
  end
  return tostring(n)
end

---The heading line of the footnote section.
---@param lines string[]
---@return integer? heading
local function section_range(lines)
  local heading
  for i, line in ipairs(lines) do
    if M.is_section(line) then
      heading = i
    end
  end
  if not heading then
    return nil
  end
  return heading
end

---The text with an empty definition for `label` added.
---@param lines string[]
---@param label string
---@return string[] lines, integer row of the definition
function M.with_definition(lines, label, row)
  local result = vim.deepcopy(lines)
  local definition = ('[fn:%s] '):format(label)
  if not config.org_footnote_section then
    local at = outline.next_heading(result, row or #lines) or (#lines + 1)
    while at > (row or 1) + 1 and vim.trim(result[at - 1]) == '' do
      at = at - 1
    end
    table.insert(result, at, '')
    table.insert(result, at + 1, definition)
    return result, at + 1
  end
  local heading = section_range(result)
  if not heading then
    while #result > 0 and vim.trim(result[#result]) == '' do
      table.remove(result)
    end
    vim.list_extend(result, { '', '* ' .. config.org_footnote_section, '', definition })
    return result, #result
  end
  -- first in the section, as Emacs and nvim-orgmode place it
  table.insert(result, heading + 1, definition)
  return result, heading + 1
end

---The text with a new footnote: the reference after column `col` (0-based
---byte of the cursor, as in normal mode) of line `row`, and its definition.
---@param lines string[]
---@param row integer 1-based
---@param col integer 0-based byte under the cursor
---@return string[]? lines, integer|string row of the definition, or the reason it cannot be done
---@return string? label
---@param opts? { label?: string, inline?: boolean } a label other than the next number; the text in the reference itself
function M.with_new(lines, row, col, opts)
  opts = opts or {}
  local line = lines[row] or ''
  if vim.trim(line) == '' then
    return nil, 'A footnote needs text to stand after.'
  end
  if line:match('^%[fn:[^%]]+%]') and col < (line:find(']', 1, true) or 0) then
    return nil, 'A footnote cannot be put inside the label of a definition.'
  end
  -- after the whole character under the cursor
  local after = col + 1
  while after < #line and line:byte(after + 1) >= 0x80 and line:byte(after + 1) < 0xC0 do
    after = after + 1
  end
  local label = opts.label or M.next_label(lines)
  if not label:match('^[%w_%-]+$') then
    return nil, 'A footnote label is made of letters, digits, "-" and "_".'
  end
  if opts.label then
    for _, other in ipairs(lines) do
      if other:find('[fn:' .. label .. ']', 1, true) or other:find('[fn:' .. label .. ':', 1, true) then
        return nil, ('There is a footnote "%s" already.'):format(label)
      end
    end
  end
  local with_reference = vim.deepcopy(lines)
  if opts.inline then
    -- the text is typed inside the reference; no definition
    with_reference[row] = line:sub(1, after) .. ('[fn:%s:]'):format(label) .. line:sub(after + 1)
    return with_reference, row, label, after + #label + 5
  end
  with_reference[row] = line:sub(1, after) .. ('[fn:%s]'):format(label) .. line:sub(after + 1)
  local result, definition_row = M.with_definition(with_reference, label, row)
  return result, definition_row, label
end

--- Asks for a label; replaced in tests.
M._ask = function(default)
  local ok, answer = pcall(vim.fn.input, 'Footnote label: ', default or '')
  return ok and answer or nil
end

--- The label of a new footnote by `org_footnote_auto_label`: true the next
--- number, 'confirm' asks with the number offered, 'plain' asks, 'random'
--- four hex digits. Nil when the question is cancelled.
function M.choose_label(lines)
  local mode = require('orgmode.config').org_footnote_auto_label
  if mode == 'confirm' or mode == 'plain' then
    local answer = M._ask(mode == 'confirm' and M.next_label(lines) or '')
    if answer == nil then
      return nil, true
    end
    answer = vim.trim(answer)
    return answer ~= '' and answer or nil
  elseif mode == 'random' then
    local used = table.concat(lines, '\n')
    for _ = 1, 100 do
      local label = ('%04x'):format(math.random(0, 0xffff))
      if not used:find('[fn:' .. label, 1, true) then
        return label
      end
    end
  end
  return nil
end

local function go_to_definition(row)
  vim.cmd("normal! m'")
  vim.api.nvim_win_set_cursor(0, { row, 0 })
  vim.cmd('normal! zv')
  vim.cmd('startinsert!')
end

---Add an empty definition for `label` to the buffer and start typing it.
---@param label string
function M.create_definition(label)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local result, row = M.with_definition(lines, label, vim.fn.line('.'))
  vim.api.nvim_buf_set_lines(0, 0, -1, false, result)
  go_to_definition(row)
end

---A new footnote at the cursor. `` or <C-o> in normal mode goes back to the reference.
function M.new()
  local cursor = vim.api.nvim_win_get_cursor(0)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local label, cancelled = M.choose_label(lines)
  if cancelled then
    return
  end
  local inline = require('orgmode.config').org_footnote_define_inline == true
  local result, row, _, text_col = M.with_new(lines, cursor[1], cursor[2], { label = label, inline = inline })
  if not result then
    return require('orgmode.utils').echo_warning(row)
  end
  -- only the changed lines are written, so marks and folds elsewhere stay
  local first = 0
  while first < #lines and first < #result and lines[first + 1] == result[first + 1] do
    first = first + 1
  end
  local same_end = 0
  while
    same_end < #lines - first
    and same_end < #result - first
    and lines[#lines - same_end] == result[#result - same_end]
  do
    same_end = same_end + 1
  end
  vim.api.nvim_buf_set_lines(0, first, #lines - same_end, false, vim.list_slice(result, first + 1, #result - same_end))
  if inline then
    -- type the text before the closing bracket
    vim.api.nvim_win_set_cursor(0, { row, text_col })
    vim.cmd('startinsert')
    return
  end
  go_to_definition(row --[[@as integer]])
end

return M
