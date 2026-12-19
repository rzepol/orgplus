-- Edit a table's formulas in a scratch window. A write replaces the
-- calculated rows and formula lines together, in one source-buffer edit.
local Formula = require('orgmode.org.structure.formula')
local M = {}

local function read(lines)
  local formulas, seen = {}, {}
  for i, line in ipairs(lines) do
    if vim.trim(line) ~= '' then
      local parsed = Formula.parse_tblfm({ '#+TBLFM: ' .. line })
      local f = parsed[1]
      if not f or line:find('::', 1, true) or f.rhs == '' then
        error(('Line %d needs one assignment, e.g. $3=$1*$2'):format(i), 0)
      end
      if seen[f.lhs] then
        error('Duplicate target ' .. f.lhs, 0)
      end
      seen[f.lhs] = true
      table.insert(formulas, f)
    end
  end
  return formulas
end

function M.open()
  local source = vim.api.nvim_get_current_buf()
  local tick = vim.api.nvim_buf_get_changedtick(source)
  local lines = vim.api.nvim_buf_get_lines(source, 0, -1, false)
  local first, last, finish = Formula.find(lines, vim.fn.line('.'))
  if not first then
    vim.notify('[orgplus] No table at the cursor', vim.log.levels.WARN)
    return
  end
  local assignments = {}
  for i = last + 1, finish do
    local body = lines[i]:gsub('^%s*#%+%a+:%s*', '')
    vim.list_extend(assignments, vim.split(body, '::', { plain = true }))
  end
  vim.cmd('botright new')
  local editor = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_name(editor, 'org-formulas://' .. source .. '/' .. editor)
  vim.bo[editor].buftype = 'acwrite'
  vim.bo[editor].bufhidden = 'wipe'
  vim.bo[editor].swapfile = false
  vim.bo[editor].buflisted = false
  vim.api.nvim_buf_set_lines(editor, 0, -1, false, assignments)
  vim.bo[editor].modified = false
  local function check_source()
    if not vim.api.nvim_buf_is_loaded(source) or vim.api.nvim_buf_get_changedtick(source) ~= tick then
      error('Source changed. Reopen the formula editor before saving.', 0)
    end
  end
  local function save()
    check_source()
    local formulas = read(vim.api.nvim_buf_get_lines(editor, 0, -1, false))
    vim.api.nvim_buf_call(source, function()
      check_source()
      local current = vim.api.nvim_buf_get_lines(source, 0, -1, false)
      local output, problems = Formula.render(current, first, last, formulas)
      if #problems > 0 then
        error(table.concat(problems, '\n'), 0)
      end
      if #formulas > 0 then
        local parts = vim.tbl_map(function(f)
          return f.text
        end, formulas)
        table.insert(output, current[first]:match('^%s*') .. '#+TBLFM: ' .. table.concat(parts, '::'))
      end
      check_source()
      vim.api.nvim_buf_set_lines(source, first - 1, finish, false, output)
      tick = vim.api.nvim_buf_get_changedtick(source)
      finish = first + #output - 1
    end)
    vim.bo[editor].modified = false
  end
  vim.api.nvim_create_autocmd('BufWriteCmd', { buffer = editor, callback = save })
  vim.keymap.set('n', 'q', '<Cmd>close<CR>', { buffer = editor, desc = 'Close formula editor' })
  vim.api.nvim_echo({ { 'One formula per line. :w updates the source buffer. :q! discards edits.' } }, false, {})
  return editor
end

return M
