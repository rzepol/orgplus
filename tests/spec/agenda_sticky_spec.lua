-- Sticky agendas: a command opened again comes back as it was left.
local H = require('helpers')
local config = require('orgmode.config')

local doc = table.concat({
  '#+CATEGORY: w',
  '* TODO First',
  '  SCHEDULED: <2031-05-06 Tue>',
  '* TODO Later',
  '  SCHEDULED: <2031-05-20 Tue>',
  '* DONE Finished                                                       :home:',
  '  CLOSED: [2031-05-06 Tue 10:00]',
  '',
}, '\n')

local function wait_agenda()
  vim.wait(2000, function()
    return vim.bo.filetype == 'orgagenda'
  end)
  vim.wait(100)
end

local function text()
  return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
end

local function settle(promise)
  if type(promise) == 'table' and promise.wait then
    pcall(promise.wait, promise, 3000)
  end
  wait_agenda()
end

--- Run BODY with sticky agendas set to ON and one agenda file.
local function with(on, body)
  local agenda = require('orgmode').agenda
  local path = H.tmp_org(doc)
  local saved = { config.org_agenda_sticky, config.org_agenda_files, config.org_agenda_start_day, config.org_agenda_span }
  config.org_agenda_sticky = on
  agenda:forget()
  local files = require('orgmode').files
  local old_paths = files.paths
  local ok, err = pcall(body, agenda, path)
  config.org_agenda_sticky = saved[1]
  agenda:forget()
  H.close_agenda()
  files.paths = old_paths
  if not ok then
    error(err, 0)
  end
end

--- The view of the menu key, opened on the test file's day.
local function open(agenda, key, path)
  local menu = agenda:_build_menu()
  local item = menu:get_entry_by_key(key)
  local first = not (agenda.sticky and agenda.sticky[key])
  local promise = item.action()
  settle(promise)
  if first and key == 'a' then
    -- point the fresh view at the test file and day
    local view = agenda.views[1]
    view.agenda_files = { path }
    view:_setup_agenda_files()
    view:goto_date(require('orgmode.objects.date').from_string('2031-05-06'))
    settle(agenda:redo())
  end
end

describe('sticky agenda', function()
  it('a command opened again keeps the date it was moved to', function()
    with(true, function(agenda, path)
      open(agenda, 'a', path)
      H.ok(text():find('First', 1, true), text())
      settle(agenda:advance_span(1))
      settle(agenda:advance_span(1))
      H.ok(text():find('Later', 1, true), text())
      agenda:quit()
      open(agenda, 'a', path)
      H.ok(text():find('Later', 1, true), text())
      H.ok(not text():find('First', 1, true), text())
    end)
  end)

  it('without the option the command starts afresh', function()
    with(false, function(agenda, path)
      open(agenda, 'a', path)
      settle(agenda:advance_span(1))
      settle(agenda:advance_span(1))
      agenda:quit()
      local menu = agenda:_build_menu()
      settle(menu:get_entry_by_key('a').action())
      -- a new view: not the one that was moved two weeks on
      H.ok(not text():find('Later', 1, true), text())
      H.eq(nil, agenda.sticky and agenda.sticky['a'] and config.org_agenda_sticky or nil)
    end)
  end)

  it('each command keeps its own view while another is shown', function()
    with(true, function(agenda, path)
      open(agenda, 'a', path)
      settle(agenda:advance_span(1))
      settle(agenda:advance_span(1))
      local kept = agenda.views[1]
      open(agenda, 't', path)
      H.ok(agenda.views[1] ~= kept)
      H.eq('t', agenda.command_key)
      open(agenda, 'a', path)
      H.ok(agenda.views[1] == kept)
      H.ok(text():find('Later', 1, true), text())
    end)
  end)

  it('log mode is kept with the view', function()
    with(true, function(agenda, path)
      open(agenda, 'a', path)
      H.ok(not text():find('Closed:', 1, true))
      settle(agenda:toggle_log_mode())
      H.ok(text():find('Closed:', 1, true), text())
      agenda:quit()
      open(agenda, 'a', path)
      H.ok(text():find('Closed:', 1, true), text())
    end)
  end)

  it('the entries are read again from the file', function()
    with(true, function(agenda, path)
      open(agenda, 'a', path)
      agenda:quit()
      H.write(path, (doc:gsub('TODO First', 'TODO Renamed')))
      open(agenda, 'a', path)
      H.ok(text():find('Renamed', 1, true), text())
    end)
  end)

  it('marks are kept with the view', function()
    with(true, function(agenda, path)
      open(agenda, 'a', path)
      for row, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
        if line:find('First', 1, true) then
          vim.api.nvim_win_set_cursor(0, { row, 0 })
        end
      end
      agenda:bulk_mark()
      local marked = vim.tbl_count(agenda.marks)
      H.eq(1, marked)
      open(agenda, 't', path)
      H.eq(0, vim.tbl_count(agenda.marks))
      open(agenda, 'a', path)
      H.eq(1, vim.tbl_count(agenda.marks))
    end)
  end)

  it('forget drops the kept view; toggling off drops all', function()
    with(true, function(agenda, path)
      open(agenda, 'a', path)
      agenda:quit()
      H.ok(agenda.sticky['a'])
      agenda:forget('a')
      H.eq(nil, agenda.sticky['a'])
      open(agenda, 'a', path)
      agenda:quit()
      agenda:toggle_sticky()
      H.eq(false, config.org_agenda_sticky)
      H.eq(0, vim.tbl_count(agenda.sticky))
      agenda:toggle_sticky()
      H.eq(true, config.org_agenda_sticky)
    end)
  end)

  it('a view opened directly is not taken for the last command', function()
    with(true, function(agenda, path)
      open(agenda, 'a', path)
      local kept = agenda.views[1]
      require('orgmode.api.agenda').todos({ org_agenda_files = { path } })
      wait_agenda()
      H.eq(nil, agenda.command_key)
      H.ok(agenda.sticky['a'].views[1] == kept)
    end)
  end)
end)
