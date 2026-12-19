-- Opening and closing the fold of one heading. Vim's fold commands act on
-- the innermost open fold around a line, which is the parent's when the line
-- has no fold of its own (a heading without text below it); these helpers
-- only ever touch the fold that starts on the line given.
local M = {}

--- Close the fold starting on LNUM. Returns false when no fold starts there.
---@return boolean
function M.close(lnum)
  local closed = vim.fn.foldclosed(lnum)
  if closed ~= -1 then
    return closed == lnum
  end
  if vim.fn.foldlevel(lnum) == 0 then
    return false
  end
  vim.cmd(('silent! %dfoldclose'):format(lnum))
  local start = vim.fn.foldclosed(lnum)
  if start == -1 then
    return false
  end
  if start ~= lnum then
    -- That was the fold of an enclosing entry: undo.
    vim.cmd(('silent! %dfoldopen'):format(start))
    return false
  end
  return true
end

--- Open the fold starting on LNUM, leaving the folds inside it as they are.
function M.open(lnum)
  if vim.fn.foldclosed(lnum) == lnum then
    vim.cmd(('silent! %dfoldopen'):format(lnum))
  end
end

--- Open the closed folds around LNUM, outermost first, until the line shows.
--- A fold starting on LNUM itself stays closed unless INSIDE is set.
---@return integer[] opened start lines of the folds that were opened
function M.reveal(lnum, inside)
  local opened = {}
  for _ = 1, 100 do
    local start = vim.fn.foldclosed(lnum)
    if start == -1 or (start == lnum and not inside) then
      break
    end
    vim.cmd(('silent! %dfoldopen'):format(start))
    if vim.fn.foldclosed(lnum) == start then
      break
    end
    table.insert(opened, start)
  end
  return opened
end

--- Close every fold of the window.
function M.close_all()
  vim.wo.foldenable = true
  vim.wo.foldlevel = 0
  vim.cmd('silent! normal! zX')
end

return M
