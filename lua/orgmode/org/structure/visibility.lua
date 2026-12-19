-- What an org file looks like when it is opened: `#+STARTUP:` keywords for
-- the whole file and `:VISIBILITY:` properties for single entries.
local outline = require('orgmode.files.outline')
local folds = require('orgmode.org.structure.folds')

local M = {}
local conceal = require('orgmode.org.structure.conceal_win')
local ns = vim.api.nvim_create_namespace('orgplus_hidden_bodies')
local active = {}

function M.clear(buf)
  buf = (not buf or buf == 0) and vim.api.nvim_get_current_buf() or buf
  if active[buf] then
    vim.api.nvim_del_augroup_by_id(active[buf])
    active[buf] = nil
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    conceal.release(buf, 'bodies')
  end
end

-- A fold cannot hide the body of an entry while showing its children.
-- Conceal only the intervening lines. Restore ordinary editing on change.
function M.hide(first, last)
  if first > last then
    return
  end
  local buf = vim.api.nvim_get_current_buf()
  if not active[buf] then
    conceal.acquire(buf, 'bodies')
    active[buf] = vim.api.nvim_create_augroup('orgplus_bodies_' .. buf, { clear = true })
    vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI', 'InsertEnter', 'BufWinLeave' }, {
      group = active[buf],
      buffer = buf,
      callback = function()
        M.clear(buf)
      end,
    })
    vim.api.nvim_create_autocmd('CursorMoved', {
      group = active[buf],
      buffer = buf,
      callback = function()
        local row = vim.fn.line('.') - 1
        if #vim.api.nvim_buf_get_extmarks(buf, ns, { row, 0 }, { row, -1 }, { overlap = true, limit = 1 }) > 0 then
          M.clear(buf)
        end
      end,
    })
  end
  vim.api.nvim_buf_set_extmark(buf, ns, first - 1, 0, { end_row = last - 1, end_col = 0, conceal_lines = '' })
end

local fold_keywords = {
  overview = 0,
  fold = 0,
  content = 99,
  show2levels = 1,
  show3levels = 2,
  show4levels = 3,
  show5levels = 4,
  showall = 99,
  nofold = 99,
  showeverything = 99,
}

--- Settings named by the `#+STARTUP:` lines of a file.
---@param lines string[]
---@return { foldlevel?: integer, content?: boolean, everything?: boolean, num?: boolean, indent?: boolean }
function M.startup(lines)
  local out = {}
  for _, line in ipairs(lines) do
    local words = line:match('^#%+[Ss][Tt][Aa][Rr][Tt][Uu][Pp]:%s*(.*)$')
    if words then
      for word in words:gmatch('%S+') do
        word = word:lower()
        if fold_keywords[word] then
          out.foldlevel = fold_keywords[word]
          out.everything = word == 'showeverything'
          out.content = word == 'content' or nil
        elseif word == 'num' or word == 'nonum' then
          out.num = word == 'num'
        elseif word == 'indent' or word == 'noindent' then
          out.indent = word == 'indent'
        end
      end
    end
  end
  return out
end

local values = { folded = 'folded', children = 'children', content = 'content', all = 'all', showall = 'all' }

--- Entries with a `:VISIBILITY:` property, in file order.
---@param lines string[]
---@return { lnum: integer, value: 'folded' | 'children' | 'content' | 'all' }[]
function M.properties(lines)
  local out = {}
  for i, line in ipairs(lines) do
    if outline.level(line) then
      local value = outline.properties(lines, i).VISIBILITY
      if value and values[value:lower()] then
        table.insert(out, { lnum = i, value = values[value:lower()] })
      end
    end
  end
  return out
end

--- Set the folds of the subtree on line HEAD of the current window.
---@param value 'folded' | 'children' | 'content' | 'all'
function M.set(lines, head, value)
  local last = outline.subtree_end(lines, head)
  -- The folds of an entry cannot be reached while an entry around it is
  -- closed: open those, and close them again afterwards.
  local outer = folds.reveal(head)
  if active[vim.api.nvim_get_current_buf()] then
    vim.api.nvim_buf_clear_namespace(0, ns, head - 1, last)
  end
  if value == 'folded' then
    folds.close(head)
  elseif value == 'all' then
    vim.cmd(('silent! %d,%dfoldopen!'):format(head, last))
  elseif value == 'children' then
    folds.open(head)
    local level
    for i = head + 1, last do
      local other = outline.level(lines[i])
      if other and (not level or other <= level) then
        level = other
        folds.close(i)
      end
    end
  elseif value == 'content' then
    -- Every heading of the subtree shows: entries with children are open,
    -- the others closed.
    for i = head, last do
      if outline.level(lines[i]) then
        local next_line, next_level = outline.next_heading(lines, i)
        if next_line and next_line <= last and next_level > outline.level(lines[i]) then
          folds.open(i)
          M.hide(i + 1, next_line - 1)
        else
          folds.close(i)
        end
      end
    end
  end
  for n = #outer, 1, -1 do
    folds.close(outer[n])
  end
end

-- Show the preamble and the full outline, including deeper descendants.
-- One pass avoids opening and closing folds for every leaf of a large file.
function M.contents(lines)
  M.clear()
  vim.cmd('silent! normal! zR')
  local head
  for row, line in ipairs(lines) do
    if outline.level(line) then
      if head then
        M.hide(head + 1, row - 1)
      end
      head = row
    end
  end
  if head then
    M.hide(head + 1, #lines)
  end
end

--- Apply the startup settings of the buffer in the current window.
---@return table the `#+STARTUP:` settings found
function M.apply(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  local lines = outline.buf_lines(buf)
  local startup = M.startup(lines)
  if vim.api.nvim_get_current_buf() ~= buf then
    return startup
  end
  M.clear(buf)
  if startup.foldlevel then
    vim.opt_local.foldlevel = startup.foldlevel
  end
  if startup.content or (not startup.foldlevel and require('orgmode.config').org_startup_folded == 'content') then
    M.contents(lines)
  end
  if not startup.everything then
    local properties = M.properties(lines)
    if #properties > 0 then
      local view = vim.fn.winsaveview()
      for _, entry in ipairs(properties) do
        M.set(lines, entry.lnum, entry.value)
      end
      vim.fn.winrestview(view)
    end
  end
  return startup
end

return M
