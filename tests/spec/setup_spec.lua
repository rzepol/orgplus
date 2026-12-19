-- SPDX-License-Identifier: GPL-3.0-or-later
-- The normal harness has already set up the core. Exercise the public
-- entry point from scratch, with no user configuration, files or state.
local H = require('helpers')

local prelude = [[
vim.opt.rtp:prepend(vim.fn.getcwd())
if vim.env.ORGPLUS_TEST_PARSER then
  assert(vim.treesitter.language.add('org', { path = vim.env.ORGPLUS_TEST_PARSER }))
end
vim.g.mapleader = ' '
vim.cmd('filetype plugin indent on')
local plus = require('orgplus')
local dir = vim.env.HOME .. '/org'
local function edit(file)
  vim.cmd.edit(vim.fn.fnameescape(file))
  assert(vim.bo.filetype == 'org' and vim.b.did_ftplugin)
  assert(vim.v.errmsg == '', vim.v.errmsg)
end
local function eq(expected, actual)
  assert(vim.deep_equal(expected, actual), vim.inspect(expected) .. ' expected, got ' .. vim.inspect(actual))
end
local function map(key, mode)
  return vim.fn.maparg(key, mode or 'n', false, true)
end
local function help(kind)
  return table.concat(require('orgmode.objects.help').prepare_content(kind), '\n')
end
]]

local function fresh(name, script)
  it(name, function()
    local home = vim.fn.tempname()
    vim.fn.mkdir(home, 'p')
    local process = vim.system({ vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', '-' }, {
      cwd = vim.g.orgplus_root,
      env = {
        HOME = home,
        XDG_CONFIG_HOME = home .. '/config',
        XDG_DATA_HOME = home .. '/data',
        XDG_CACHE_HOME = home .. '/cache',
        XDG_STATE_HOME = home .. '/state',
        NVIM_LOG_FILE = home .. '/nvim.log',
      },
      text = true,
      stdin = prelude .. script .. [[
          assert(vim.v.errmsg == '', vim.v.errmsg)
          print('setup complete')
        ]],
    })
    local result = process:wait(15000)
    vim.fn.delete(home, 'rf')
    H.ok(result.code == 0 and result.stdout:find('setup complete', 1, true), result.stdout .. result.stderr)
  end)
end

describe('orgplus public setup', function()
  fresh(
    'empty setup opens a standalone file and leaves the default directory untouched',
    [[
    plus.setup()
    edit(vim.env.HOME .. '/standalone.org')
    local config = require('orgmode.config')
    eq({ dir .. '/*.org' }, config.org_agenda_files)
    eq(dir .. '/refile.org', config.org_default_notes_file)
    eq(0, vim.fn.isdirectory(dir))
    eq({ 'TODO', '|', 'DONE' }, config.org_todo_keywords)
    eq(false, config.org_enforce_todo_dependencies)
    eq(false, config.org_log_reschedule)
    eq('horizontal', config.win_split_mode)
    eq(false, config.org_agenda_include_holidays)
    eq(nil, config.org_agenda_skip_function)
    eq(false, plus.config.headline_colors)
    eq(false, plus.config.bullets)
    eq(1, map(' oT').buffer)
    eq(0, vim.fn.exists(':OrgplusGcalPush'))
    eq(0, vim.fn.exists(':OrgplusConflicts'))
    eq({}, map(' ogp'))
    eq({}, map(' oC'))
    for _, kind in ipairs({ 'org', 'agenda' }) do
      assert(not help(kind):find('Google Calendar', 1, true))
      assert(not help(kind):find('Syncthing', 1, true))
    end
  ]]
  )

  fresh(
    'the default task, note and event templates resolve to the notes file',
    [[
    plus.setup({})
    local org = require('orgmode')
    local templates = org.capture.templates:get_list()
    eq(3, vim.tbl_count(templates))
    for key, label in pairs({ t = 'Task', n = 'Note', e = 'Event' }) do
      eq(label, templates[key].description)
      eq(dir .. '/refile.org', templates[key]:get_target())
    end
    local task = templates.t:compile():wait(2000)
    assert(task[1]:match('^%* TODO'))
    templates.n.initial_content = 'Selection'
    local note = templates.n:compile():wait(2000)
    assert(note[2]:match('%[%d%d%d%d%-'))
    eq('  Selection', note[3])
    local date = require('orgmode.objects.date').from_string('2031-05-06 Tue 14:30')
    require('orgmode.objects.calendar').open = function()
      return require('orgmode.utils.promise').resolve(date)
    end
    local event = templates.e:compile():wait(2000)
    eq('  ' .. date:to_wrapped_string(true), event[2])
  ]]
  )

  fresh(
    'the first task capture asks to create the file and appears in the next agenda',
    [[
    plus.setup()
    local files = require('orgmode').files
    eq({}, files:filenames())
    vim.cmd('Org capture t')
    assert(vim.wait(2000, function()
      return vim.b.org_capture
    end))
    eq(0, vim.fn.isdirectory(dir))
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { '* TODO Read' })
    local confirmed = false
    vim.fn.confirm = function(prompt)
      assert(prompt:find(dir .. '/refile.org', 1, true), prompt)
      confirmed = true
      return 1
    end
    vim.api.nvim_feedkeys(vim.keycode('<C-c>'), 'mx', false)
    assert(confirmed)
    eq('* TODO Read', vim.fn.readfile(dir .. '/refile.org')[1])
    vim.cmd('Org agenda n')
    assert(vim.wait(2000, function()
      return vim.bo.filetype == 'orgagenda' and vim.fn.search('TODO Read', 'nw') > 0
    end), 'the first captured task is missing from the combined agenda')
    eq({ dir .. '/refile.org' }, files:filenames())
  ]]
  )

  fresh(
    'a whole-file capture adds its new file to a matching agenda glob',
    [[
    vim.fn.mkdir(dir, 'p')
    local target = dir .. '/project.org'
    plus.setup({ orgmode = { org_capture_templates = {
      p = { description = 'Project', template = '* TODO %?', target = target, whole_file = true },
    } } })
    local org = require('orgmode')
    eq({}, org.files:filenames())
    vim.cmd('Org capture p')
    assert(vim.wait(2000, function() return vim.b.org_capture end))
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { '* TODO Plan' })
    org.capture:refile()
    eq('* TODO Plan', vim.fn.readfile(target)[1])
    eq({ target }, org.files:filenames())
  ]]
  )

  fresh(
    'a new capture file outside the configured agenda stays out of it',
    [[
    vim.fn.mkdir(dir, 'p')
    local inbox = dir .. '/inbox.org'
    vim.fn.writefile({ '* TODO Inbox' }, inbox)
    plus.setup({ agenda_files = { 'inbox.org' }, notes_file = 'private.org' })
    local org = require('orgmode')
    eq({ inbox }, org.files:filenames())
    vim.cmd('Org capture t')
    assert(vim.wait(2000, function() return vim.b.org_capture end))
    vim.api.nvim_buf_set_lines(0, 0, 1, false, { '* TODO Private' })
    vim.fn.confirm = function() return 1 end
    org.capture:refile()
    eq('* TODO Private', vim.fn.readfile(dir .. '/private.org')[1])
    eq({ inbox }, org.files:filenames())
  ]]
  )

  fresh(
    'the shipped help index and Org tutorial work without generating tags',
    [[
    plus.setup()
    vim.cmd('help org-quickstart')
    eq('orgplus.txt', vim.fn.expand('%:t'))
    vim.cmd.helpclose()
    vim.cmd('Org help')
    eq('index.org', vim.fn.expand('%:t'))
    assert(vim.fn.search('tutorial.org') > 0)
    vim.api.nvim_feedkeys(vim.keycode('<Leader>oo'), 'mx', false)
    assert(vim.wait(2000, function() return vim.fn.expand('%:t') == 'tutorial.org' end))
    eq('org', vim.bo.filetype)
  ]]
  )

  fresh(
    'dot repeat still autoloads an installed repeat handler and replays its argument',
    [[
    plus.setup()
    local runtime = vim.env.HOME .. '/repeat'
    vim.fn.mkdir(runtime .. '/autoload', 'p')
    vim.fn.writefile({
      'function! repeat#set(keys)',
      '  let g:repeat_keys = a:keys',
      'endfunction',
    }, runtime .. '/autoload/repeat.vim')
    vim.opt.rtp:prepend(runtime)
    local org = require('orgmode')
    local received
    org.action = function(cmd, arg) received = { cmd, arg } end
    org._set_dot_repeat('agenda.change_span', 'week')
    vim.api.nvim_feedkeys(vim.g.repeat_keys, 'nx', false)
    eq({ 'agenda.change_span', 'week' }, received)
  ]]
  )

  fresh(
    'no agenda files still supports capture and opening a file',
    [[
    vim.fn.mkdir(dir, 'p')
    vim.fn.writefile({ '* TODO Inbox' }, dir .. '/inbox.org')
    plus.setup({ org_dir = dir, agenda_files = {} })
    edit(dir .. '/inbox.org')
    local files = require('orgmode').files
    files:load(true):wait(3000)
    eq({}, files:filenames())
    eq(dir .. '/refile.org', require('orgmode.config').org_default_notes_file)
    eq('* TODO Inbox', files:get_closest_headline():get_lines()[1])
    require('orgmode.api.agenda').agenda({ span = 'week', from = '2030-03-04' })
    assert(vim.wait(2000, function()
      return vim.bo.filetype == 'orgagenda'
    end))
    eq(1, map('s').buffer)
    eq({}, map(' ogp'))
    eq({}, map(' oC'))
  ]]
  )

  fresh(
    'globs keep all matches and relative paths work with spaces and Unicode',
    [[
    dir = dir .. ' notes é'
    vim.fn.mkdir(dir, 'p')
    vim.fn.writefile({ '* A' }, dir .. '/a.org')
    vim.fn.writefile({ '* B' }, dir .. '/b.org')
    local opts = { org_dir = dir, agenda_files = { dir .. '/*.org' }, notes_file = 'notes here.org' }
    plus.setup(opts)
    local org = require('orgmode')
    org.files:load(true):wait(3000)
    eq({ dir .. '/a.org', dir .. '/b.org' }, vim.fn.sort(org.files:filenames()))
    eq(dir .. '/notes here.org', org.capture.templates:get_list().n:get_target())
  ]]
  )

  fresh(
    'extended restores the original workflow and both integrations',
    [[
    plus.setup({ org_dir = dir, preset = 'extended', agenda_files = { 'inbox.org' }, calendar_id = 'you@example.com' })
    edit(dir .. '/inbox.org')
    local c = require('orgmode.config')
    eq('NEXT(n/!)', c.org_todo_keywords[1])
    eq('note', c.org_log_reschedule)
    eq('LOGBOOK', c.org_log_into_drawer)
    eq(true, c.org_enforce_todo_dependencies)
    eq('vertical', c.win_split_mode)
    eq(true, c.org_agenda_include_holidays)
    eq('function', type(c.org_agenda_skip_function))
    eq('Flight - departure and arrival zones', c.org_capture_templates.F.description)
    eq(dir .. '/inbox.org', c.org_capture_templates.t.target)
    eq(true, plus.config.headline_colors)
    eq(true, plus.config.linebreak)
    eq('you@example.com', require('orgmode.gcal').config.calendar_id)
    eq(2, vim.fn.exists(':OrgplusGcalFetch'))
    eq(2, vim.fn.exists(':OrgplusConflicts'))
    eq(1, map(' ogp').buffer)
    eq(1, map(' oC').buffer)
    assert(help('agenda'):find('Google Calendar', 1, true))
  ]]
  )

  fresh(
    'explicit false and core overrides take precedence over extended defaults',
    [[
    plus.setup({
      preset = 'extended',
      disk = false,
      gcal = false,
      holidays = false,
      headline_colors = false,
      bullets = false,
      linebreak = false,
      orgmode = {
        org_log_reschedule = false,
        org_default_notes_file = dir .. '/custom.org',
        org_todo_keywords = { 'OPEN', '|', 'CLOSED' },
        mappings = { prefix = '<Leader>x' },
      },
    })
    edit(dir .. '/custom.org')
    local c = require('orgmode.config')
    eq(false, c.org_agenda_include_holidays)
    eq(false, c.org_log_reschedule)
    eq({ 'OPEN', '|', 'CLOSED' }, c.org_todo_keywords)
    eq(dir .. '/custom.org', c.org_capture_templates.F.target)
    eq(false, plus.config.headline_colors)
    eq(1, map(' xT').buffer)
    eq({}, map(' xgp'))
    eq({}, map(' xC'))
    eq(0, vim.fn.exists(':OrgplusGcalLogin'))
    eq(0, vim.fn.exists(':OrgplusConflicts'))
    assert(not help('agenda'):find('Google Calendar', 1, true))
  ]]
  )

  fresh(
    'opt-in features work independently without changing the supplied settings',
    [[
    local opts = { gcal = { files = { cal = 'meetings.org' } }, holidays = { categories = { 'dst' } } }
    plus.setup(opts)
    edit(dir .. '/meetings.org')
    eq('meetings.org', opts.gcal.files.cal)
    eq(dir .. '/meetings.org', require('orgmode.gcal').config.files.cal)
    eq({ 'dst' }, require('orgmode.agenda.holidays').config.categories)
    eq(true, require('orgmode.config').org_agenda_include_holidays)
    eq(1, map(' ogf').buffer)
    eq({}, map(' oC'))
    assert(not help('org'):find('Syncthing', 1, true))
  ]]
  )

  fresh(
    'disabled mappings also disable markup text objects and date abbreviations',
    [[
    plus.setup({ orgmode = { mappings = { disable_all = true } } })
    edit(dir .. '/inbox.org')
    vim.wait(25)
    eq({}, map(' oa'))
    eq({}, map(' oT'))
    eq({}, map('i*', 'x'))
    eq({}, map('a/', 'o'))
    eq('', vim.fn.maparg(':today:', 'i', true))
  ]]
  )

  fresh(
    'keeps existing shortcuts and removes only owned bindings on filetype change',
    [[
    vim.keymap.set('n', '<Leader>oa', 'user-agenda')
    vim.keymap.set('x', '<Leader>oc', 'user-visual')
    plus.setup({ linebreak = true })
    edit(dir .. '/inbox.org')
    assert(vim.wait(1000, function()
      return map(' oc').desc == 'org capture'
    end, 5))
    eq('user-agenda', map(' oa').rhs)
    assert(not help('org'):find('Open the agenda menu', 1, true))
    assert(help('org'):find('Capture a new entry', 1, true))
    vim.b.undo_ftplugin = vim.b.undo_ftplugin .. ' | let b:undo_ran = 1'
    eq('user-visual', map(' oc', 'x').rhs)
    eq(1, map('i*', 'x').buffer)
    assert(vim.fn.maparg(':today:', 'i', true) ~= '')
    vim.keymap.set('n', '<Leader>oT', 'my-replacement', { buffer = true })
    vim.bo.filetype = 'text'
    eq('my-replacement', map(' oT').rhs)
    eq(1, vim.b.undo_ran)
    eq({}, map('i*', 'x'))
    eq({}, map('a/', 'o'))
    eq({}, map(' oP'))
    eq('', vim.fn.maparg(':today:', 'i', true))
    eq(false, vim.wo.linebreak)
    eq(false, vim.wo.breakindent)
  ]]
  )

  fresh(
    'pre-existing local maps only take precedence in their own buffer',
    [[
    vim.keymap.set('n', '<Leader>oa', 'local-agenda', { buffer = true })
    vim.keymap.set('n', '<Leader>oT', 'local-todo', { buffer = true })
    plus.setup()
    vim.bo.filetype = 'org'
    assert(vim.wait(1000, function()
      return map(' oc').desc == 'org capture'
    end, 5))
    eq('local-agenda', map(' oa').rhs)
    eq('local-todo', map(' oT').rhs)
    vim.bo.filetype = 'text'
    eq('local-todo', map(' oT').rhs)
    vim.cmd.enew()
    eq('org agenda', map(' oa').desc)
  ]]
  )

  fresh(
    'invalid options identify the field before installing commands',
    [[
    for _, case in ipairs({
      { { preset = 'wrong' }, 'preset' },
      { { org_dir = '' }, 'org_dir' },
      { { agenda_files = 'x.org' }, 'agenda_files' },
      { { agenda_files = { 1 } }, 'agenda_files[1]' },
      { { notes_file = false }, 'notes_file' },
      { { gcal = { files = { 'x' } } }, 'gcal.files' },
      { { disk = { interval = '10' } }, 'disk.interval' },
      { { holidays = 'on' }, 'holidays' },
      { { orgmode = 3 }, 'orgmode' },
      { { gcal = { recurring = 'wrong' } }, 'gcal.recurring' },
      { { inline_tasks = 0 }, 'inline_tasks' },
      { { orgmode = { mappings = { prefix = 42 } } }, 'mappings.prefix' },
      { { orgmode = { mappings = { disable_all = 'yes' } } }, 'mappings.disable_all' },
      { { gcal = { incremental = 1 } }, 'gcal.incremental' },
      { { disk = { conflict_dirs = 'no' } }, 'disk.conflict_dirs' },
      { { headline_colors = { 'blue' } }, 'headline_colors[1]' },
      { { bullets = { 7 } }, 'bullets[1]' },
    }) do
      local ok, err = pcall(plus.setup, case[1])
      assert(not ok and tostring(err):find(case[2], 1, true), vim.inspect({ case, err }))
      eq(0, vim.fn.exists(':OrgplusProtocol'))
    end
    plus.setup({ gcal = true, holidays = true, disk = true })
    eq(2, vim.fn.exists(':OrgplusGcalPush'))
    eq(2, vim.fn.exists(':OrgplusConflicts'))
  ]]
  )
end)
