-- Copy, cut and paste whole subtrees. A pasted tree is moved to the level of
-- the place it lands in (Emacs: org-copy-subtree, org-cut-subtree,
-- org-paste-subtree).
local outline = require('orgmode.files.outline')

local M = {}

--- Lines of COUNT subtrees starting with the entry line I is in: that entry
--- and the following ones of its level under the same parent.
---@return integer | nil first, integer | nil last
function M.range(lines, i, count)
  local first, level = outline.heading_above(lines, i)
  if not first then
    return nil, nil
  end
  local last = outline.subtree_end(lines, first)
  for _ = 2, count or 1 do
    local next_line = last + 1
    if not lines[next_line] or outline.level(lines[next_line]) ~= level then
      break
    end
    last = outline.subtree_end(lines, next_line)
  end
  return first, last
end

--- Whether TREE is a subtree or a run of them: it starts with a heading and
--- no later heading is above that one's level.
---@param tree string[]
---@return boolean
function M.is_subtree(tree)
  local first
  for _, line in ipairs(tree) do
    local level = outline.level(line)
    if not first then
      if level then
        first = level
      elseif line:find('%S') then
        return false
      end
    elseif level and level < first then
      return false
    end
  end
  return first ~= nil
end

--- Where and at what level TREE goes when pasted with the cursor on line I.
---   before  in front of the entry the cursor is in, at its level
---   after   behind that entry's subtree, at its level
---   child   as the first child of that entry
--- Before the first heading of the file every mode pastes in front of that
--- heading, at its level.
---@param mode 'before' | 'after' | 'child'
---@return integer at the pasted lines are inserted before this line (may be #lines + 1)
---@return integer level
function M.target(lines, i, mode)
  local head, level = outline.heading_above(lines, i)
  if not head then
    local next_line, next_level = outline.next_heading(lines, 0)
    return next_line or #lines + 1, next_level or 1
  end
  if mode == 'before' then
    return head, level
  end
  if mode == 'after' then
    return outline.subtree_end(lines, head) + 1, level
  end
  local next_line, next_level = outline.next_heading(lines, i)
  return next_line or #lines + 1, math.max(level + 1, next_level or 1)
end

--- TREE moved to LEVEL.
---@param tree string[]
---@param level integer
---@param opts? { indent?: boolean }
---@return string[]
function M.at_level(tree, level, opts)
  local old
  for _, line in ipairs(tree) do
    old = outline.level(line)
    if old then
      break
    end
  end
  if not old or old == level then
    return vim.deepcopy(tree)
  end
  return outline.shift(tree, level - old, opts)
end

--- The buffer after pasting TREE.
---@return string[] lines, integer first line of the pasted tree, integer level
function M.paste(lines, i, tree, mode, opts)
  local at, level = M.target(lines, i, mode)
  local pasted = M.at_level(tree, level, opts)
  local out = {}
  vim.list_extend(out, lines, 1, at - 1)
  vim.list_extend(out, pasted)
  vim.list_extend(out, lines, at)
  return out, at, level
end

local function warn(msg)
  vim.notify('[org] ' .. msg, vim.log.levels.WARN)
end

---@param cut boolean
local function take(cut)
  local lines = outline.buf_lines()
  local first, last = M.range(lines, vim.fn.line('.'), vim.v.count1)
  if not first then
    return warn('Before the first heading')
  end
  local tree = {}
  vim.list_extend(tree, lines, first, last)
  -- Through the API, not :yank or :delete: an Ex range is widened to the
  -- closed folds it touches.
  vim.fn.setreg(vim.v.register, tree, 'l')
  if cut then
    vim.api.nvim_buf_set_lines(0, first - 1, last, false, {})
  end
  vim.api.nvim_win_set_cursor(0, { math.min(first, vim.api.nvim_buf_line_count(0)), 0 })
  local chars = #table.concat(tree, '\n') + 1
  vim.api.nvim_echo({ { ('%s: Subtree(s) with %d characters'):format(cut and 'Cut' or 'Copied', chars) } }, false, {})
end

function M.copy()
  take(false)
end

function M.cut()
  take(true)
end

---@param mode 'before' | 'after' | 'child'
function M.put(mode)
  local name = vim.v.register
  local tree = vim.fn.getreg(name, 1, true)
  if type(tree) ~= 'table' or #tree == 0 or not M.is_subtree(tree) then
    return warn('The register does not hold a subtree; use p to put it as it is')
  end
  local lines = outline.buf_lines()
  local config = require('orgmode.config')
  local at, level = M.target(lines, vim.fn.line('.'), mode)
  local pasted = M.at_level(tree, level, { indent = config:should_indent(vim.api.nvim_get_current_buf()) })
  vim.api.nvim_buf_set_lines(0, at - 1, at - 1, false, pasted)
  local first = at
  while pasted[first - at + 1] and not outline.level(pasted[first - at + 1]) do
    first = first + 1
  end
  vim.api.nvim_win_set_cursor(0, { first, 0 })
  vim.cmd('silent! normal! zv')
  vim.api.nvim_echo({ { ('Pasted as level %d subtree'):format(level) } }, false, {})
end

return M
