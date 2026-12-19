-- Column view of the agenda.
local H = require('helpers')
local config = require('orgmode.config')
local columns = require('orgmode.agenda.columns')

local one = table.concat({
  '#+COLUMNS: %20ITEM %TODO %Effort',
  '* TODO Write report',
  '  SCHEDULED: <2031-05-06 Tue 09:00>',
  '  :PROPERTIES:',
  '  :Effort:   1:30',
  '  :END:',
  '* Unlisted',
  '* NEXT Call Sam                                                        :phone:',
  '  SCHEDULED: <2031-05-06 Tue 11:00>',
  '',
}, '\n')

local two = table.concat({
  '* TODO Buy paper',
  '  SCHEDULED: <2031-05-06 Tue 10:00>',
  '  :PROPERTIES:',
  '  :Effort:   0:15',
  '  :END:',
  '',
}, '\n')

local function open_agenda(paths)
  require('orgmode.api.agenda').agenda({ span = 'day', from = '2031-05-06', org_agenda_files = paths })
  vim.wait(2000, function()
    return vim.bo.filetype == 'orgagenda'
  end)
end

local function finish()
  for buf in pairs(columns.views) do
    pcall(vim.cmd, 'bwipeout! ' .. buf)
  end
  H.close_agenda()
end

describe('agenda column view', function()
  it('lists the entries of the agenda in its order, across files', function()
    local a, b = H.tmp_org(one), H.tmp_org(two)
    open_agenda({ a, b })
    local entries = columns.entries_of(require('orgmode').agenda)
    H.eq(3, #entries)
    local view = columns.view(entries)
    local titles = {}
    for _, row in ipairs(view.rows) do
      table.insert(titles, row.cells[1])
    end
    H.eq('Write report|Buy paper|Call Sam', table.concat(titles, '|'))
    finish()
  end)

  it("takes the format of the first entry's file", function()
    local a, b = H.tmp_org(one), H.tmp_org(two)
    open_agenda({ a, b })
    local view = columns.view(columns.entries_of(require('orgmode').agenda))
    local names = {}
    for _, spec in ipairs(view.specs) do
      table.insert(names, spec.property)
    end
    H.eq('ITEM TODO EFFORT', table.concat(names, ' '))
    H.eq('TODO', view.rows[1].cells[2])
    H.eq('1:30', view.rows[1].cells[3])
    H.eq('0:15', view.rows[2].cells[3])
    H.eq('NEXT', view.rows[3].cells[2])
    finish()
  end)

  it('org_agenda_overriding_columns_format wins', function()
    local a = H.tmp_org(one)
    open_agenda({ a })
    local before = config.org_agenda_overriding_columns_format
    config.org_agenda_overriding_columns_format = '%ITEM %TAGS'
    local view = columns.view(columns.entries_of(require('orgmode').agenda))
    config.org_agenda_overriding_columns_format = before
    H.eq(2, #view.specs)
    H.eq(':phone:', view.rows[2].cells[2])
    finish()
  end)

  it('without #+COLUMNS the default format is used', function()
    local b = H.tmp_org(two)
    open_agenda({ b })
    local format = columns.format_for(columns.entries_of(require('orgmode').agenda))
    H.eq(config.org_columns_default_format or require('orgmode.org.dblock.columnview').default_format, format)
    finish()
  end)

  it('opens a window with a title line and one line per entry; <CR> goes to the entry', function()
    local a, b = H.tmp_org(one), H.tmp_org(two)
    open_agenda({ a, b })
    local buf = require('orgmode').agenda:columns()
    H.eq('orgcolumns', vim.bo[buf].filetype)
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    H.eq(4, #lines)
    H.ok(lines[1]:find('ITEM', 1, true) and lines[1]:find('Effort', 1, true), lines[1])
    H.ok(lines[3]:find('Buy paper', 1, true), lines[3])
    H.ok(not vim.bo[buf].modifiable)
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    columns.goto_entry()
    H.eq(vim.fn.resolve(b), vim.fn.resolve(vim.api.nvim_buf_get_name(0)))
    H.eq(1, vim.api.nvim_win_get_cursor(0)[1])
    finish()
  end)

  it('refresh reads the files again', function()
    local a = H.tmp_org(one)
    open_agenda({ a })
    local buf = require('orgmode').agenda:columns()
    H.write(a, (one:gsub('1:30', '2:45')))
    columns.refresh()
    H.ok(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n'):find('2:45', 1, true))
    columns.close()
    H.eq(nil, columns.views[buf])
    finish()
  end)

  it('an agenda without entries opens nothing; the key is mapped', function()
    local a = H.tmp_org('* Nothing dated\n')
    open_agenda({ a })
    local found = false
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, 'n')) do
      if (map.desc or '') == 'org agenda columns' then
        found = true
      end
    end
    H.ok(found)
    H.eq(nil, require('orgmode').agenda:columns())
    H.eq('orgagenda', vim.bo.filetype)
    finish()
  end)
end)

describe('editing agenda columns', function()
  it('changes the window format and writes to the correct file after rows move', function()
    local a, b = H.tmp_org(one), H.tmp_org(two)
    open_agenda({ a, b })
    local buf = columns.open()
    local state = columns.views[buf]
    local editor = require('orgmode.org.structure.columns')
    local prompt = editor._input
    local ok, err = pcall(function()
      editor._input = function()
        return '%20ITEM %Effort %TODO'
      end
      editor.edit_format(state)
      H.eq('EFFORT', state.view.specs[2].property)
      editor._input = function()
        return '2:00'
      end
      vim.api.nvim_win_set_cursor(0, { 3, 24 })
      editor.edit(state)
      H.ok(H.read(b):find('2:00', 1, true))
      H.eq(one, H.read(a))
      H.eq('2:00', state.view.rows[2].cells[2])
      H.write(b, '* Other\n' .. H.read(b))
      editor._input = function()
        return '3:00'
      end
      editor.edit(state)
      H.ok(not H.read(b):find('3:00', 1, true))
    end)
    editor._input = prompt
    finish()
    if not ok then
      error(err)
    end
  end)

  it('summarizes timestamps and canonical durations at a fixed instant', function()
    local view = require('orgmode.org.dblock.columnview').view({
      '* Parent',
      '** A',
      ':PROPERTIES:',
      ':AGE: <2030-03-04 Mon 09:00>',
      ':END:',
      '** B',
      ':PROPERTIES:',
      ':AGE: 1h 30min',
      ':END:',
    }, {
      now = os.time({ year = 2030, month = 3, day = 5, hour = 11 }),
      format = '%AGE{@min} %AGE{@max} %AGE{@mean}',
    })
    H.eq({ '1h 30min', '1d 2h', '13h 45min' }, view.rows[1].cells)
  end)
end)

describe('editing the last agenda column', function()
  it('edits an empty final field and respects blocked TODO transitions', function()
    local config = require('orgmode.config')
    local path =
      H.tmp_org('#+COLUMNS: %ITEM %TODO %Owner\n* TODO Parent | 子\nSCHEDULED: <2031-05-06 Tue>\n** TODO Child\n')
    open_agenda({ path })
    local state = columns.views[columns.open()]
    local editor = require('orgmode.org.structure.columns')
    local prompt, enforce = editor._input, config.org_enforce_todo_dependencies
    local ok, err = pcall(function()
      config.org_enforce_todo_dependencies = true
      editor._input = function()
        return 'DONE'
      end
      local line = vim.api.nvim_buf_get_lines(state.buf, 1, 2, false)[1]
      vim.api.nvim_win_set_cursor(0, { 2, line:find('TODO') - 1 })
      editor.edit(state)
      H.ok(H.read(path):find('* TODO Parent', 1, true))
      editor._input = function()
        return 'Alex'
      end
      vim.api.nvim_win_set_cursor(0, { 2, #line - 1 })
      editor.edit(state)
      H.ok(H.read(path):find('Alex', 1, true), H.read(path))
    end)
    editor._input, config.org_enforce_todo_dependencies = prompt, enforce
    finish()
    if not ok then
      error(err)
    end
  end)
end)
