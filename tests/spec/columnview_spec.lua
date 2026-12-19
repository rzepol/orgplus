-- Column view: the columnview dynamic block, compared with Emacs.
local H = require('helpers')
local Dblock = require('orgmode.org.dblock')
local Columnview = require('orgmode.org.dblock.columnview')

local base = table.concat({
  '#+COLUMNS: %25ITEM %TODO %3PRIORITY %TAGS %Effort(Est){:} %Cost{+;%.2f} %Done{X/}',
  '* Project A :proj:',
  '  :PROPERTIES:',
  '  :ID: proj-a',
  '  :Cost: 10',
  '  :END:',
  '** TODO [#A] Task one [1/2] :urgent:',
  '   :PROPERTIES:',
  '   :Effort: 2:00',
  '   :Cost: 2.5',
  '   :Done: [X]',
  '   :Owner: ann',
  '   :END:',
  '*** Deep item <<target>> with a note[fn:1]',
  '    :PROPERTIES:',
  '    :Effort: 0:30',
  '    :Done: [ ]',
  '    :Size: 3',
  '    :END:',
  '*** Second deep item',
  '    :PROPERTIES:',
  '    :Effort: 1d 2h',
  '    :Done: [X]',
  '    :Size: 4.5',
  '    :Range: 2-6',
  '    :END:',
  '** DONE Task two',
  '   CLOSED: [2030-03-08 Fri 12:00] SCHEDULED: <2030-03-07 Thu> DEADLINE: <2030-03-09 Sat>',
  '   :PROPERTIES:',
  '   :Effort: 1:15',
  '   :Cost: 4',
  '   :Done: [X]',
  '   :Size: 10',
  '   :Range: 1-3',
  '   :END:',
  '   CLOCK: [2030-03-08 Fri 10:00]--[2030-03-08 Fri 12:00] =>  2:00',
  '** COMMENT Hidden task',
  '   :PROPERTIES:',
  '   :Cost: 100',
  '   :END:',
  '** Old task :ARCHIVE:',
  '   :PROPERTIES:',
  '   :Cost: 1000',
  '   :END:',
  '* Project B',
  '  :PROPERTIES:',
  '  :COLUMNS: %ITEM %Owner %Size{+}',
  '  :END:',
  '** Loose note with a [[https://example.com][link]]',
  '   :PROPERTIES:',
  '   :Owner: bob',
  '   :Size: 2',
  '   :END:',
  '   <2030-03-10 Sun> and [2030-03-11 Mon]',
  '   A drawer that is not the first thing of the entry is text:',
  '   :PROPERTIES:',
  '   :Owner: nobody',
  '   :END:',
  '*** Below the note',
  '    :PROPERTIES:',
  '    :Size: 5',
  '    :END:',
  '',
}, '\n')

local function emacs_update(text, path)
  path = path or H.tmp_org(text)
  H.write(path, text)
  return H.emacs({ path, '--eval', '(oracle-dblocks)' }), path
end

local function nvim_update(text, path)
  local lines = vim.split(text, '\n', { plain = true })
  if lines[#lines] == '' then
    table.remove(lines)
  end
  local blocks = Dblock.all(lines)
  for i = #blocks, 1, -1 do
    local result, problem = Dblock.updated(lines, blocks[i].first, path)
    if not result then
      error(problem, 0)
    end
    lines = result
  end
  return table.concat(lines, '\n') .. '\n'
end

local function compare(params, after_text, doc)
  local lines = vim.split(doc or base, '\n', { plain = true })
  if lines[#lines] == '' then
    table.remove(lines)
  end
  local at = #lines
  if after_text then
    -- after the property drawer of the entry with that heading
    for i, line in ipairs(lines) do
      if line:find(after_text, 1, true) then
        at = i
        while not lines[at]:match(':END:') do
          at = at + 1
        end
        break
      end
    end
  end
  table.insert(lines, at + 1, '#+BEGIN: columnview ' .. params)
  table.insert(lines, at + 2, '#+END:')
  local text = table.concat(lines, '\n') .. '\n'
  local emacs, path = emacs_update(text)
  H.eq(emacs, nvim_update(text, path))
end

describe('column view: the format', function()
  it('property, title, width, summary type and number format', function()
    local specs = Columnview.compile_format('%25ITEM %TODO %3PRIORITY %Effort(Est){:} %Cost{+;%.2f} %Done{X/} %my-prop_1(My title)')
    H.eq({ name = 'ITEM', property = 'ITEM', title = 'ITEM', width = 25 }, specs[1])
    H.eq({ name = 'TODO', property = 'TODO', title = 'TODO' }, specs[2])
    H.eq({ name = 'PRIORITY', property = 'PRIORITY', title = 'PRIORITY', width = 3 }, specs[3])
    H.eq({ name = 'Effort', property = 'EFFORT', title = 'Est', operator = ':' }, specs[4])
    H.eq({ name = 'Cost', property = 'COST', title = 'Cost', operator = '+', format = '%.2f' }, specs[5])
    H.eq({ name = 'Done', property = 'DONE', title = 'Done', operator = 'X/' }, specs[6])
    H.eq({ name = 'my-prop_1', property = 'MY-PROP_1', title = 'My title' }, specs[7])
  end)
end)

describe('column view block: whole file (vs Emacs)', function()
  local cases = {
    'the format of the file', ':id global',
    'hlines before every entry', ':id global :hlines t',
    'hlines down to level 1', ':id global :hlines 1',
    'hlines down to level 2, with vlines', ':id global :hlines 2 :vlines t',
    'maxlevel and indent', ':id global :maxlevel 2 :indent t',
    'indent, all levels', ':id global :indent t',
    'skip empty rows', ':id global :skip-empty-rows t :format "%ITEM %Effort{:} %Cost{+}"',
    'skip empty rows without an ITEM column', ':id global :skip-empty-rows t :format "%Owner %Size"',
    'special properties', ':id global :format "%ITEM(Task) %TODO %PRIORITY %TAGS %ALLTAGS %SCHEDULED %DEADLINE %CLOSED %TIMESTAMP %TIMESTAMP_IA %CATEGORY"',
    'a match on a tag', ':id global :match "urgent" :format "%ITEM %TAGS"',
    'a match on a keyword', ':id global :match "/DONE" :format "%ITEM %TODO"',
    'excluded tags', ':id global :exclude-tags ("urgent") :format "%ITEM %TAGS %Cost{+}"',
    'number summaries', ':id global :format "%ITEM %Size{+} %Size{max} %Size{min} %Size{mean} %Cost{$}"',
    'number summaries with a format', ':id global :format "%ITEM %Size{+;%.1f} %Size{mean;%.3f} %Size{max;%d}"',
    'time summaries', ':id global :format "%ITEM %Effort{:} %Effort{:max} %Effort{:min} %Effort{:mean}"',
    'checkbox summaries', ':id global :format "%ITEM %Done{X} %Done{X/} %Done{X%}"',
    'estimates', ':id global :format "%ITEM %Range{est+}"',
    'a summary type on a special property is ignored', ':id global :format "%ITEM %TODO{+} %Size{+}"',
    'links', ':id global :link t :maxlevel 1 :format "%ITEM %Size{+}"',
    'a column with only a width', ':id global :format "%10ITEM %5Owner"',
    'the same property twice', ':id global :format "%ITEM %Size %Size{+} %Size(Again)"',
    'clock sum', ':id global :format "%ITEM %CLOCKSUM"',
    'the default format', ':id global',
  }
  for i = 1, #cases, 2 do
    it(cases[i], function()
      local doc = cases[i] == 'the default format' and base:gsub('^#%+COLUMNS:[^\n]*\n', '') or nil
      compare(cases[i + 1], nil, doc)
    end)
  end
end)

describe('column view block: part of a file (vs Emacs)', function()
  it('local: the entry the block is in', function()
    compare(':id local', 'Task one')
  end)
  it('no id is local', function()
    compare('', 'Task one')
  end)
  it('local in an entry below one with a COLUMNS property: the view starts there', function()
    compare(':id local', 'Below the note')
  end)
  it('local with a format of its own', function()
    compare(':id local :format "%ITEM %Size{+}"', 'Below the note')
  end)
  it('an entry by its ID', function()
    compare(':id "proj-a" :format "%ITEM %Cost{+} %Effort{:}"')
  end)
  it('an entry by its ID, without quotes', function()
    compare(':id proj-a :maxlevel 2')
  end)
  it('another file', function()
    local other = H.tmp_org('#+COLUMNS: %ITEM %Price{+}\n* Shop\n** Milk\n   :PROPERTIES:\n   :Price: 2\n   :END:\n** Bread\n   :PROPERTIES:\n   :Price: 3\n   :END:\n')
    compare((':id "file:%s"'):format(other))
  end)
  it('lines before the table and a formula after it are kept', function()
    local lines = vim.split(base, '\n', { plain = true })
    table.remove(lines)
    vim.list_extend(lines, {
      '#+BEGIN: columnview :id global :format "%ITEM %Size{+}" :maxlevel 1',
      '#+NAME: sizes',
      '#+CAPTION: Sizes per project',
      '| old |',
      '#+TBLFM: $3=$2*2',
      '#+END:',
    })
    local text = table.concat(lines, '\n') .. '\n'
    local emacs, path = emacs_update(text)
    H.eq(emacs, nvim_update(text, path))
  end)
end)

describe('column view: problems', function()
  it('an unknown ID', function()
    local result, problem = Dblock.updated({ '* A', '#+BEGIN: columnview :id "nope"', '#+END:' }, 2)
    H.eq(nil, result)
    H.ok(problem:find('Cannot find entry'), problem)
  end)
  it('an unknown summary type', function()
    local result, problem = Dblock.updated({ '* A', '#+BEGIN: columnview :id global :format "%ITEM %X{nope}"', '#+END:' }, 2)
    H.eq(nil, result)
    H.ok(problem:find('operator'), problem)
  end)
  it('a file that does not exist', function()
    local result, problem = Dblock.updated({ '* A', '#+BEGIN: columnview :id "file:/no/such.org"', '#+END:' }, 2)
    H.eq(nil, result)
    H.ok(problem:find('No such file'), problem)
  end)
end)

describe('column view window', function()
  local Columns = require('orgmode.org.structure.columns')
  local doc = table.concat({
    '#+COLUMNS: %20ITEM %TODO %Status %Effort(Est){:} %Done{X/}',
    '#+PROPERTY: Status_ALL open "on hold" closed',
    '* Project',
    '  :PROPERTIES:',
    '  :Effort: 9:00',
    '  :END:',
    '** TODO Task one with a very long heading text',
    '   :PROPERTIES:',
    '   :Effort: 2:00',
    '   :Status: open',
    '   :Done: [ ]',
    '   :END:',
    '** Task two',
    '   :PROPERTIES:',
    '   :Effort: 1:15',
    '   :Done: [X]',
    '   :END:',
    '* Other',
    '',
  }, '\n')

  local function open(row, global)
    vim.cmd('silent! %bwipeout!')
    local path = H.tmp_org(doc)
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    vim.api.nvim_win_set_cursor(0, { row, 0 })
    require('orgmode.org.structure').columns(global)
    return path, vim.fn.bufnr(path)
  end
  local function view_lines()
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
  end
  local function source(bufnr)
    return vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  end
  local function at(line, text)
    local col = view_lines()[line]:find(text, 1, true)
    vim.api.nvim_win_set_cursor(0, { line, col - 1 })
  end

  it('shows the entry and those below it, with summaries; long text is cut to the width', function()
    local _, bufnr = open(3)
    H.eq({
      'ITEM                 | TODO | Status | Est  | Done',
      '* Project            |      |        | 3:15 | [1/2]',
      '** Task one with a.. | TODO | open   | 2:00 | [ ]',
      '** Task two          |      |        | 1:15 | [X]',
    }, view_lines())
    H.eq('orgcolumns', vim.bo.filetype)
    H.eq(false, vim.bo.modifiable)
    -- the summary is stored in the drawer that had the property
    H.eq('  :EFFORT:   3:15', source(bufnr)[5])
  end)

  it('from an entry inside: only that entry', function()
    open(13)
    H.eq({ 'ITEM                 | TODO | Status | Est  | Done', '** Task two          |      |        | 1:15 | [X]' }, view_lines())
  end)

  it('the whole file', function()
    open(13, true)
    H.eq(5, #view_lines())
    H.eq('* Other', vim.trim(view_lines()[5]:match('^[^|]*')))
  end)

  it('Enter goes to the entry in the file', function()
    local path = open(3)
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    Columns.goto_entry()
    H.eq(path, vim.api.nvim_buf_get_name(0))
    H.eq(13, vim.api.nvim_win_get_cursor(0)[1])
  end)

  it('e changes a property; the summary above follows', function()
    local _, bufnr = open(3)
    at(4, '1:15')
    local input = Columns._input
    Columns._input = function() return '4:00' end
    local ok, err = pcall(Columns.edit)
    Columns._input = input
    H.ok(ok, err)
    H.ok(table.concat(source(bufnr), '\n'):find(':Effort:%s+4:00'), table.concat(source(bufnr), '\n'))
    H.eq('* Project            |      |        | 6:00 | [1/2]', view_lines()[2])
    H.eq('** Task two          |      |        | 4:00 | [X]', view_lines()[4])
    H.eq(4, vim.api.nvim_win_get_cursor(0)[1])
  end)

  it('e on an empty cell adds the property', function()
    local _, bufnr = open(3)
    at(4, '|      |        |')
    vim.api.nvim_win_set_cursor(0, { 4, view_lines()[4]:find('|        |', 1, true) + 2 })
    local input = Columns._input
    local offered
    Columns._input = function(_, _, completion)
      offered = completion
      return 'closed'
    end
    local ok, err = pcall(Columns.edit)
    Columns._input = input
    H.ok(ok, err)
    H.eq({ 'open', 'on hold', 'closed' }, offered)
    H.ok(table.concat(source(bufnr), '\n'):find(':Status:%s+closed'), table.concat(source(bufnr), '\n'))
    H.ok(view_lines()[4]:find('| closed |', 1, true), view_lines()[4])
  end)

  it('n and p step through the allowed values, around the ends', function()
    local _, bufnr = open(3)
    at(3, 'open')
    Columns.cycle(1)
    H.ok(table.concat(source(bufnr), '\n'):find(':Status:%s+on hold'))
    Columns.cycle(1)
    H.ok(view_lines()[3]:find('| closed ', 1, true), view_lines()[3])
    Columns.cycle(1)
    H.ok(view_lines()[3]:find('| open ', 1, true), view_lines()[3])
    Columns.cycle(-1)
    H.ok(view_lines()[3]:find('| closed ', 1, true), view_lines()[3])
  end)

  it('a checkbox column steps between [ ] and [X], and the count above follows', function()
    open(3)
    at(3, '[ ]')
    Columns.cycle(1)
    H.ok(view_lines()[3]:find('[X]', 1, true), view_lines()[3])
    H.ok(view_lines()[2]:find('[2/2]', 1, true), view_lines()[2])
  end)

  it('the TODO column sets the state', function()
    local _, bufnr = open(3)
    at(4, '|      |')
    vim.api.nvim_win_set_cursor(0, { 4, view_lines()[4]:find('|', 1, true) + 1 })
    local input = Columns._input
    Columns._input = function() return 'TODO' end
    local ok, err = pcall(Columns.edit)
    Columns._input = input
    H.ok(ok, err)
    H.eq('** TODO Task two', source(bufnr)[13])
  end)

  it('the ITEM column and a column without allowed values', function()
    local _, bufnr = open(3)
    local before = source(bufnr)
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    Columns.edit()
    at(3, '2:00')
    Columns.cycle(1)
    H.eq(before, source(bufnr))
  end)

  it('Escape at the prompt changes nothing', function()
    local _, bufnr = open(3)
    local before = source(bufnr)
    at(3, '2:00')
    local input = Columns._input
    Columns._input = function() return nil end
    Columns.edit()
    Columns._input = input
    H.eq(before, source(bufnr))
  end)

  it('r reads the file again; q closes the view', function()
    local path, bufnr = open(3)
    vim.api.nvim_buf_set_lines(bufnr, 12, 13, false, { '** Task two renamed' })
    Columns.refresh()
    H.ok(view_lines()[4]:find('Task two renamed', 1, true), view_lines()[4])
    Columns.close()
    H.eq(path, vim.api.nvim_buf_get_name(0))
    H.eq({}, vim.tbl_keys(Columns.views))
  end)

  it('the column under the cursor is found in lines with text of several bytes', function()
    H.eq(1, Columns.column_at('* Café      | TODO | x', 3))
    H.eq(2, Columns.column_at('* Café      | TODO | x', 16))
    H.eq(3, Columns.column_at('* Café      | TODO | x', 22))
  end)

  it('a block of the view is inserted for the entry or the file', function()
    vim.cmd('silent! %bwipeout!')
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(doc)))
    vim.api.nvim_win_set_cursor(0, { 17, 0 })
    require('orgmode.org.structure').columns_insert_dblock()
    local lines = vim.api.nvim_buf_get_lines(0, 17, -1, false)
    H.eq('#+BEGIN: columnview :hlines 1 :id local', lines[1])
    H.ok(lines[3]:find('ITEM', 1, true), lines[3])
    H.ok(table.concat(lines, '\n'):find('| Task two', 1, true))
    vim.cmd('silent! %bwipeout!')
  end)

  it('the keys', function()
    local defaults = require('orgmode.config.defaults').mappings.org
    H.eq('<prefix>xc', defaults.org_columns)
    H.eq('<prefix>xC', defaults.org_columns_global)
    H.eq('<prefix>xv', defaults.org_columns_insert_dblock)
  end)
end)
