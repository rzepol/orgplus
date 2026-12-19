-- Agenda follow mode: the other window shows the entry of the cursor line.
local H = require('helpers')

local doc = [[
* TODO First task
  SCHEDULED: <2030-03-04 Mon>
* Second heading
** TODO Nested task
   SCHEDULED: <2030-03-05 Tue>
   Text of the nested task.
* TODO Third task
  SCHEDULED: <2030-03-06 Wed>
]]

local function agenda_lines()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

local function row(pattern)
  for i, line in ipairs(agenda_lines()) do
    if line:find(pattern) then
      return i
    end
  end
end

local function open(path)
  local config = require('orgmode.config').opts
  H.close_agenda()
  vim.cmd('silent! only')
  local saved = config.org_agenda_skip_function
  config.org_agenda_skip_function = nil
  require('orgmode').files:load(true):wait(20000)
  require('orgmode.api.agenda').agenda({ span = 'week', from = '2030-03-04', org_agenda_files = { path } })
  vim.wait(5000, function() return vim.bo.filetype == 'orgagenda' end, 20)
  config.org_agenda_skip_function = saved
  H.eq('orgagenda', vim.bo.filetype)
  return require('orgmode').agenda
end

---What the window that is not the agenda shows: file and line under its cursor.
local function other()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local buf = vim.api.nvim_win_get_buf(win)
    if vim.bo[buf].filetype == 'org' then
      local line = vim.api.nvim_win_get_cursor(win)[1]
      return vim.api.nvim_buf_get_lines(buf, line - 1, line, false)[1], vim.api.nvim_buf_get_name(buf)
    end
  end
end

local function move_to(pattern)
  vim.api.nvim_win_set_cursor(0, { row(pattern), 0 })
  vim.api.nvim_exec_autocmds('CursorMoved', {})
end

local function finish(agenda)
  if agenda.follow_mode then
    agenda:toggle_follow_mode()
  end
  agenda.follow_mode = nil
  H.close_agenda()
  vim.cmd('silent! only')
end

describe('agenda: showing an entry and follow mode', function()
  it('shows the entry in the other window and stays in the agenda', function()
    local path = H.tmp_org(doc)
    local agenda = open(path)
    vim.api.nvim_win_set_cursor(0, { row('Nested task'), 0 })
    H.eq(true, agenda:show_item())
    H.eq('orgagenda', vim.bo.filetype)
    local line, file = other()
    H.eq('** TODO Nested task', line)
    H.eq(vim.uv.fs_realpath(path), vim.uv.fs_realpath(file))
    -- a line without an entry shows nothing
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    H.eq(false, agenda:show_item())
    finish(agenda)
  end)

  it('in follow mode the other window follows the cursor', function()
    local agenda = open(H.tmp_org(doc))
    vim.api.nvim_win_set_cursor(0, { row('First task'), 0 })
    H.eq(true, agenda:toggle_follow_mode())
    H.eq('* TODO First task', (other()))
    move_to('Third task')
    H.eq('orgagenda', vim.bo.filetype)
    H.eq('* TODO Third task', (other()))
    move_to('Nested task')
    H.eq('** TODO Nested task', (other()))
    -- on a line without an entry the window keeps what it shows
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.api.nvim_exec_autocmds('CursorMoved', {})
    H.eq('** TODO Nested task', (other()))
    H.eq(2, #vim.api.nvim_tabpage_list_wins(0))
    finish(agenda)
  end)

  it('switched off, moving shows nothing new', function()
    local agenda = open(H.tmp_org(doc))
    vim.api.nvim_win_set_cursor(0, { row('First task'), 0 })
    agenda:toggle_follow_mode()
    H.eq(false, agenda:toggle_follow_mode())
    move_to('Third task')
    H.eq('* TODO First task', (other()))
    finish(agenda)
  end)

  it('can start with the agenda', function()
    local config = require('orgmode.config').opts
    config.org_agenda_start_with_follow_mode = true
    local agenda = require('orgmode').agenda
    agenda.follow_mode = nil
    local ok, err = pcall(function()
      open(H.tmp_org(doc))
      H.eq(true, agenda.follow_mode)
      move_to('Third task')
      H.eq('* TODO Third task', (other()))
    end)
    config.org_agenda_start_with_follow_mode = false
    finish(agenda)
    if not ok then
      error(err, 0)
    end
  end)

  it('the keys are mapped in the agenda', function()
    local agenda = open(H.tmp_org(doc))
    H.ok(vim.fn.maparg('vf', 'n') ~= '')
    H.ok(vim.fn.maparg('go', 'n') ~= '')
    finish(agenda)
  end)
end)
