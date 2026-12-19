-- Plain lists read from lines: the items of the list the cursor is in, and
-- the two commands built on that (cycling the bullet type and sorting).
local M = {}

--- Parts of an item line: indentation, bullet and the text after it.
--- A `*` bullet needs indentation (at column 0 it is a heading).
---@param line string
---@return string | nil indent, string | nil bullet, string | nil rest
function M.item(line)
  local indent, bullet, rest = line:match('^(%s*)([-+*])(%s.*)$')
  if not indent then
    indent, bullet, rest = line:match('^(%s*)([-+*])()$')
    rest = indent and '' or nil
  end
  if indent and not (bullet == '*' and indent == '') then
    return indent, bullet, rest
  end
  indent, bullet, rest = line:match('^(%s*)(%d+[.)])(%s.*)$')
  if not indent then
    indent, bullet, rest = line:match('^(%s*)(%a[.)])(%s.*)$')
  end
  return indent, bullet, rest
end

local function indent_of(line)
  return #line:match('^%s*')
end

local function blank(line)
  return not line:find('%S')
end

--- The list that the item on line I belongs to. I may be any line of an item.
--- Each item runs from its bullet line to the line before the next item of
--- the list; `text_last` is its last line that is not blank.
---@param lines string[]
---@param i integer
---@return { indent: integer, first: integer, last: integer, items: { first: integer, last: integer, text_last: integer }[], index: integer } | nil
function M.at(lines, i)
  -- The item line I is in: the nearest item line above with less
  -- indentation than a text line, or line I itself.
  local own = i
  if blank(lines[i] or '') then
    return nil
  end
  if not M.item(lines[own]) then
    local limit = indent_of(lines[i])
    own = nil
    local blanks = 0
    for j = i - 1, 1, -1 do
      if blank(lines[j]) then
        blanks = blanks + 1
        if blanks >= 2 then
          break
        end
      else
        blanks = 0
        if lines[j]:match('^%*+ ') then
          break
        end
        local indent = indent_of(lines[j])
        if indent < limit then
          if M.item(lines[j]) then
            own = j
            break
          end
          limit = indent
        end
      end
    end
    if not own then
      return nil
    end
  end
  local width = indent_of(lines[own])

  -- Up to the first item of this list.
  local first = own
  local blanks = 0
  for j = own - 1, 1, -1 do
    local line = lines[j]
    if blank(line) then
      blanks = blanks + 1
      if blanks >= 2 then
        break
      end
    else
      blanks = 0
      local indent = indent_of(line)
      if line:match('^%*+ ') or indent < width or (indent == width and not M.item(line)) then
        break
      end
      if indent == width then
        first = j
      end
    end
  end

  -- Down over the items.
  local items = { { first = first, last = first, text_last = first } }
  local last = first
  blanks = 0
  for j = first + 1, #lines do
    local line = lines[j]
    if blank(line) then
      blanks = blanks + 1
      if blanks >= 2 then
        break
      end
    else
      blanks = 0
      local indent = indent_of(line)
      if line:match('^%*+ ') or indent < width or (indent == width and not M.item(line)) then
        break
      end
      if indent == width then
        items[#items].last = j - 1
        table.insert(items, { first = j, last = j, text_last = j })
      else
        items[#items].text_last = j
      end
      last = j
    end
  end
  items[#items].last = last
  local index = 1
  for n, item in ipairs(items) do
    if own >= item.first then
      index = n
    end
  end
  return { indent = width, first = first, last = last, items = items, index = index }
end

--- Move the lines below a bullet whose width changed by WIDTH columns.
local function shift(lines, width)
  local out = {}
  for n, line in ipairs(lines) do
    if width > 0 and line:find('%S') then
      out[n] = (' '):rep(width) .. line
    elseif width < 0 then
      out[n] = line:gsub('^' .. (' ?'):rep(-width), '', 1)
    else
      out[n] = line
    end
  end
  return out
end

local function number_of(value)
  if value:match('^%a$') then
    return value:lower():byte() - ('a'):byte() + 1
  end
  return tonumber(value)
end

--- Lines of LIST with every item given the bullet KIND ('-', '+', '*', '1.'
--- or '1)'). A numbered list counts from 1 and follows `[@N]` counters; the
--- lines of an item move with the width of its bullet.
---@return string[] the lines list.first .. list.last
function M.with_bullet(lines, list, kind)
  local out = {}
  local number = 0
  for _, item in ipairs(list.items) do
    local indent, bullet, rest = M.item(lines[item.first])
    local new = kind
    if kind:match('^1') then
      local counter = rest:match('^%s+%[@(%w+)%]')
      number = counter and number_of(counter) or number + 1
      new = tostring(number) .. kind:sub(2)
    end
    table.insert(out, indent .. new .. rest)
    local below = {}
    for j = item.first + 1, item.last do
      table.insert(below, lines[j])
    end
    vim.list_extend(out, shift(below, #new - #bullet))
  end
  return out
end

--- The bullet after the current one in the cycle  -  +  *  1.  1)
--- `*` is left out for a list at the left margin, the numbered ones for a
--- description list.
---@return string
function M.next_bullet(lines, list, backwards)
  local _, bullet, rest = M.item(lines[list.items[1].first])
  local current = bullet
  if bullet:find('%.') then
    current = '1.'
  elseif bullet:find('%)') then
    current = '1)'
  end
  local cycle = { '-', '+' }
  if list.indent > 0 then
    table.insert(cycle, '*')
  end
  -- Emacs looks at the item the cursor is on to tell a description list.
  local _, _, own_rest = M.item(lines[list.items[list.index].first])
  if not (own_rest or rest):find(' :: ') and not (own_rest or rest):find(' ::$') then
    table.insert(cycle, '1.')
    table.insert(cycle, '1)')
  end
  local index = 0
  for n, value in ipairs(cycle) do
    if value == current then
      index = n
    end
  end
  local step = backwards and -1 or 1
  return cycle[(index - 1 + step) % #cycle + 1]
end

--- Renumber LIST if it is a numbered one. Returns its lines.
function M.renumbered(lines, list)
  local _, bullet = M.item(lines[list.items[1].first])
  local kind = bullet:match('^%w+([.)])$')
  if not kind or not bullet:match('^%d') then
    local out = {}
    vim.list_extend(out, lines, list.first, list.last)
    return out
  end
  return M.with_bullet(lines, list, '1' .. kind)
end

--- Turn lines into list items and back (Emacs: org-toggle-item). The first
--- line that is not blank decides for all of them: items lose their bullet
--- (a checkbox stays), headings become items (a TODO keyword becomes a
--- checkbox and the tags go), other lines get a `- `. Blank lines are left,
--- and so is a line that is an item already among lines of text.
---@param lines string[]
---@param todo_keywords? { todo: string[], done: string[] } for headings
---@return string[]
function M.toggled(lines, todo_keywords)
  local first
  for _, line in ipairs(lines) do
    if line:find('%S') then
      first = line
      break
    end
  end
  if not first then
    return vim.deepcopy(lines)
  end
  local kind = first:match('^%*+%s') and 'heading' or (M.item(first) and 'item' or 'text')
  local out = {}
  for i, line in ipairs(lines) do
    out[i] = line
    if kind == 'item' then
      local indent, _, rest = M.item(line)
      if indent then
        out[i] = indent .. (rest:gsub('^%s+', ''))
      end
    elseif kind == 'heading' then
      local title = line:match('^%*+%s+(.*)$')
      if title then
        title = title:gsub('%s+:[%w_@#%%:]+:%s*$', '')
        local keyword, after = title:match('^(%S+)%s+(.*)$')
        local box = ''
        if keyword and todo_keywords then
          if vim.tbl_contains(todo_keywords.done or {}, keyword) then
            box, title = '[X] ', after
          elseif vim.tbl_contains(todo_keywords.todo or {}, keyword) then
            box, title = '[ ] ', after
          end
        end
        out[i] = '- ' .. box .. title
      end
    elseif line:find('%S') and not M.item(line) then
      out[i] = line:gsub('^(%s*)', '%1- ', 1)
    end
  end
  return out
end

--- Toggle the line of the cursor, or the selected lines, between text and
--- list items.
function M.toggle_item()
  local first, last = vim.fn.line('.'), vim.fn.line('.')
  local mode = vim.fn.mode()
  if mode == 'v' or mode == 'V' or mode == '\22' then
    first, last = vim.fn.line('v'), vim.fn.line('.')
    if first > last then
      first, last = last, first
    end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
  end
  local lines = vim.api.nvim_buf_get_lines(0, first - 1, last, false)
  local keywords
  local ok, config = pcall(require, 'orgmode.config')
  if ok then
    local todo = config:get_todo_keywords()
    keywords = { todo = {}, done = {} }
    for _, keyword in ipairs(todo:all()) do
      table.insert(keyword.type == 'DONE' and keywords.done or keywords.todo, keyword.value)
    end
  end
  local view = vim.fn.winsaveview()
  vim.api.nvim_buf_set_lines(0, first - 1, last, false, M.toggled(lines, keywords))
  vim.fn.winrestview(view)
end

--- Give the items among LINES a checkbox, or take it from them (Emacs:
--- org-toggle-checkbox with a prefix argument). The first item decides:
--- when it has none, every item without one gets `[ ]`; when it has one,
--- every item loses its own. Lines that are no items are left.
---@param lines string[]
---@return string[] | nil new_lines nil when there is no item
function M.with_checkbox(lines)
  local function parts(line)
    local indent, bullet, rest = M.item(line)
    if not indent then
      return nil
    end
    local gap, box, after = rest:match('^(%s+)(%[[ xX-]%])(.*)$')
    return indent, bullet, rest, gap, box, after
  end
  local add
  for _, line in ipairs(lines) do
    local indent, _, _, _, box = parts(line)
    if indent then
      add = box == nil
      break
    end
  end
  if add == nil then
    return nil
  end
  local out = {}
  for i, line in ipairs(lines) do
    out[i] = line
    local indent, bullet, rest, gap, box, after = parts(line)
    if indent then
      if add and not box then
        out[i] = indent .. bullet .. ' [ ]' .. (rest == '' and '' or (' ' .. rest:gsub('^%s+', '')))
      elseif not add and box then
        out[i] = indent .. bullet .. gap .. (after:gsub('^%s+', ''))
      end
    end
  end
  return out
end

--- Add or remove the checkbox of the item at the cursor, or of the items
--- among the selected lines, and bring the counts above them up to date.
function M.toggle_checkbox_presence()
  local first, last = vim.fn.line('.'), vim.fn.line('.')
  local mode = vim.fn.mode()
  if mode == 'v' or mode == 'V' or mode == '\22' then
    first, last = vim.fn.line('v'), vim.fn.line('.')
    if first > last then
      first, last = last, first
    end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
  end
  local lines = vim.api.nvim_buf_get_lines(0, first - 1, last, false)
  local new_lines = M.with_checkbox(lines)
  if not new_lines then
    return vim.notify('[org] Not at a list item', vim.log.levels.WARN)
  end
  local view = vim.fn.winsaveview()
  vim.api.nvim_buf_set_lines(0, first - 1, last, false, new_lines)
  -- the counts ([1/2]) of the items and headings above
  local ok, org = pcall(require, 'orgmode')
  if ok and org.files then
    for i, line in ipairs(new_lines) do
      if line ~= lines[i] then
        vim.api.nvim_win_set_cursor(0, { first + i - 1, 0 })
        vim.cmd('normal! _')
        local found, item = pcall(function()
          return org.files:get_closest_listitem()
        end)
        if found and item then
          item:update_parent()
        end
      end
    end
  end
  vim.fn.winrestview(view)
end

function M.cycle_bullet(backwards)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local lnum = vim.fn.line('.')
  local list = M.item(lines[lnum] or '') and M.at(lines, lnum)
  if not list then
    return vim.notify('[org] Not at a list item', vim.log.levels.WARN)
  end
  local view = vim.fn.winsaveview()
  local kind = M.next_bullet(lines, list, backwards)
  vim.api.nvim_buf_set_lines(0, list.first - 1, list.last, false, M.with_bullet(lines, list, kind))
  vim.fn.winrestview(view)
end

return M
