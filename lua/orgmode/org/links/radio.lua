-- Radio targets: `<<<words>>>` makes every occurrence of the words in the
-- buffer a link to it (Emacs: org-update-radio-target-regexp). The words
-- are shown as links, and following one goes to the target.
local M = {}

local ns = vim.api.nvim_create_namespace('orgplus_radio')
local attached = {}
local pending = {}

---The targets of a list of lines.
---@param lines string[]
---@return { key: string, pattern: string, lnum: integer, col: integer }[] longest first
function M.targets(lines)
  local out, known = {}, {}
  for lnum, line in ipairs(lines) do
    local from = 1
    while true do
      local start, stop, words = line:find('<<<([^<>\n]+)>>>', from)
      if not start then
        break
      end
      local key = vim.trim(words):lower():gsub('%s+', ' ')
      if key ~= '' and not known[key] then
        known[key] = true
        table.insert(out, { key = key, pattern = vim.pesc(key):gsub(' ', '%%s+'), lnum = lnum, col = start - 1 })
      end
      from = stop + 1
    end
  end
  table.sort(out, function(a, b)
    return #a.key > #b.key
  end)
  return out
end

---Where the words of the targets stand in one line: whole words, any case.
---@param line string
---@param targets table[] from M.targets
---@return { from: integer, to: integer, target: table }[] byte columns, 0-based, end exclusive
function M.matches(line, targets)
  local out = {}
  local lower = line:lower()
  local taken = {}
  for _, target in ipairs(targets) do
    local from = 1
    while true do
      local start, stop = lower:find(target.pattern, from)
      if not start then
        break
      end
      local before, after = lower:sub(start - 1, start - 1), lower:sub(stop + 1, stop + 1)
      local free = not before:match('[%w_]') and not after:match('[%w_]')
      -- not the target itself, and not inside a longer match
      if free and not (lower:sub(start - 3, start - 1) == '<<<' and lower:sub(stop + 1, stop + 3) == '>>>') then
        local clash = false
        for column = start, stop do
          if taken[column] then
            clash = true
            break
          end
        end
        if not clash then
          for column = start, stop do
            taken[column] = true
          end
          table.insert(out, { from = start - 1, to = stop, target = target })
        end
      end
      from = start + 1
    end
  end
  table.sort(out, function(a, b)
    return a.from < b.from
  end)
  return out
end

---The radio link under the cursor, if any.
---@return table|nil target { key, lnum, col }
function M.at_cursor()
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local targets = M.targets(lines)
  if #targets == 0 then
    return nil
  end
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  for _, match in ipairs(M.matches(lines[row], targets)) do
    if col >= match.from and col < match.to then
      return match.target
    end
  end
  return nil
end

---Go to the target of the radio link under the cursor.
---@return boolean followed
function M.follow()
  local target = M.at_cursor()
  if not target then
    return false
  end
  vim.cmd([[normal! m']])
  vim.api.nvim_win_set_cursor(0, { target.lnum, target.col })
  vim.cmd([[normal! zv]])
  return true
end

---Show the words of the targets as links.
function M.render(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local targets = M.targets(lines)
  if #targets == 0 then
    return
  end
  for lnum, line in ipairs(lines) do
    for _, match in ipairs(M.matches(line, targets)) do
      vim.api.nvim_buf_set_extmark(buf, ns, lnum - 1, match.from, { end_col = match.to, hl_group = '@org.hyperlink', priority = 110 })
    end
  end
end

local function schedule(buf)
  if pending[buf] then
    return
  end
  pending[buf] = true
  vim.defer_fn(function()
    pending[buf] = nil
    if attached[buf] then
      M.render(buf)
    end
  end, 150)
end

---The links shown in a buffer, for tests: { row, from, to } 0-based.
function M.shown(buf)
  local out = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
    table.insert(out, { mark[2], mark[3], mark[4].end_col })
  end
  return out
end

function M.attach(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  if attached[buf] then
    return
  end
  attached[buf] = true
  vim.api.nvim_buf_attach(buf, false, {
    on_lines = function()
      if not attached[buf] then
        return true
      end
      schedule(buf)
    end,
    on_reload = function()
      schedule(buf)
    end,
    on_detach = function()
      attached[buf] = nil
    end,
  })
  M.render(buf)
end

return M
