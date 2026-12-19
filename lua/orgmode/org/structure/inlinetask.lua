-- Inline tasks: a heading with 15 or more stars is a task inside the text of
-- an entry, closed by a line of the same stars and "END". It does not start a
-- new section of the outline (Emacs: org-inlinetask).
--
--   *************** TODO Call the venue
--   DEADLINE: <2030-03-05 Tue>
--   *************** END
local outline = require('orgmode.files.outline')

local M = {}

M.is_end = outline.is_inline_end
M.at = outline.inline_task_at
M.regions = outline.inline_regions


local cache = {} -- bufnr -> { tick, regions | false }

local function regions_of(buf)
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local entry = cache[buf]
  if not entry or entry.tick ~= tick then
    local lines = outline.buf_lines(buf)
    local found = false
    if outline.config.inline_min_level then
      local stars = ('*'):rep(outline.config.inline_min_level)
      for _, line in ipairs(lines) do
        if line:sub(1, #stars) == stars then
          found = true
          break
        end
      end
    end
    entry = { tick = tick, regions = found and M.regions(lines) or false }
    cache[buf] = entry
  end
  return entry.regions
end

local function lower(value)
  local mark, level = tostring(value):match('^([<>]?)(%d+)$')
  if not level then
    return value
  end
  return mark .. math.max(tonumber(level) - 1, 0)
end

--- 'foldexpr' for org buffers: treesitter's folds, except that an inline
--- task folds as one block inside its entry and the text after it is not
--- folded under its END line.
function M.foldexpr()
  local value = vim.treesitter.foldexpr()
  local regions = regions_of(vim.api.nvim_get_current_buf())
  if not regions then
    return value
  end
  local kind = regions[vim.v.lnum]
  if kind == 'end' then
    -- Continues the fold of the task instead of starting one.
    return (tostring(value):gsub('^>', ''))
  elseif kind == 'lone' then
    return lower((tostring(value):gsub('^>', '')))
  elseif kind == 'after' then
    return lower(value)
  end
  return value
end

-- Move both delimiters in a single undoable edit. Never turn a task
-- into a heading of the surrounding outline.
function M.shift(delta)
  if not outline.is_inline(vim.api.nvim_get_current_line()) then
    return false
  end
  local lines = outline.buf_lines()
  local first, last = M.at(lines, vim.fn.line('.'))
  if not first then
    return true
  end
  local level = outline.stars(lines[first]) + delta
  if level < outline.config.inline_min_level then
    return true
  end
  local task = vim.list_slice(lines, first, last)
  local stars = ('*'):rep(level)
  task[1] = task[1]:gsub('^%*+', stars)
  task[#task] = task[#task]:gsub('^%*+', stars)
  vim.api.nvim_buf_set_lines(0, first - 1, last, false, task)
  return true
end

--- Insert an inline task below the cursor line and start typing its title.
function M.insert()
  if not outline.config.inline_min_level then
    return vim.notify('[org] Inline tasks are disabled', vim.log.levels.WARN)
  end
  local stars = ('*'):rep(outline.config.inline_min_level)
  local state = require('orgmode.config').org_inlinetask_default_state
  local title = stars .. ' ' .. (state and state .. ' ' or '')
  local lnum = vim.fn.line('.')
  local lines = outline.buf_lines()
  local first, last = M.at(lines, lnum)
  if first then
    lnum = last
  end
  vim.api.nvim_buf_set_lines(0, lnum, lnum, false, { title, stars .. ' END' })
  vim.api.nvim_win_set_cursor(0, { lnum + 1, #title })
  vim.cmd('startinsert!')
end

return M
