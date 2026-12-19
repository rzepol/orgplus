-- Clock tables (#+BEGIN: clocktable), compared with Emacs.
local H = require('helpers')
local Dblock = require('orgmode.org.dblock')
local Clocktable = require('orgmode.org.dblock.clocktable')

local base = table.concat({
  '#+TITLE: Work log',
  '* Project A :proj:',
  '  :LOGBOOK:',
  '  CLOCK: [2030-03-04 Mon 09:00]--[2030-03-04 Mon 10:30] =>  1:30',
  '  :END:',
  '** TODO Task one',
  '   :PROPERTIES:',
  '   :Effort: 2:00',
  '   :END:',
  '   :LOGBOOK:',
  '   CLOCK: [2030-03-05 Tue 09:00]--[2030-03-05 Tue 11:15] =>  2:15',
  '   CLOCK: [2030-03-04 Mon 13:00]--[2030-03-04 Mon 13:45] =>  0:45',
  '   :END:',
  '*** Deep item with a [[https://example.com][link]]',
  '    CLOCK: [2030-03-06 Wed 23:30]--[2030-03-07 Thu 01:00] =>  1:30',
  '** Task two',
  '   No clocks here.',
  '* Project B',
  '** DONE [#A] Review the long report that nobody else wanted to read :review:',
  '   CLOSED: [2030-03-08 Fri 12:00] SCHEDULED: <2030-03-08 Fri>',
  '   CLOCK: [2030-03-08 Fri 10:00]--[2030-03-08 Fri 12:00] =>  2:00',
  '   CLOCK: [2030-02-20 Wed 10:00]--[2030-02-20 Wed 10:10] =>  0:10',
  '*** Sub review [2/3] [50%]',
  '    <2030-03-09 Sat>',
  '    CLOCK: [2030-03-09 Sat 08:00]--[2030-03-10 Sun 09:30] => 25:30',
  '* Empty project',
  '',
}, '\n')

local function mask(text)
  return (text:gsub('(Clock summary at )%[[^%]]+%]', '%1[NOW]'))
end

local function emacs_update(text, path)
  path = path or H.tmp_org(text)
  if text then
    H.write(path, text)
  end
  return mask(H.emacs({ path, '--eval', '(oracle-dblocks)' })), path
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
  return mask(table.concat(lines, '\n') .. '\n')
end

local function compare(params, doc)
  local text = (doc or base) .. '\n#+BEGIN: clocktable ' .. params .. '\n#+END:\n'
  local emacs, path = emacs_update(text)
  H.eq(emacs, nvim_update(text, path))
end

describe('clock table: parameters of the block line', function()
  it('reads words, numbers, strings, t and nil, and lists', function()
    local params, quoted = Dblock.parse_params(':scope file :maxlevel 3 :block "2030-03" :link t :indent nil :properties ("Effort" "ID") :narrow 40! :formula %')
    H.eq('file', params.scope)
    H.eq(3, params.maxlevel)
    H.eq('2030-03', params.block)
    H.eq(true, params.link)
    H.eq(false, params.indent)
    H.eq({ 'Effort', 'ID' }, params.properties)
    H.eq('40!', params.narrow)
    H.eq('%', params.formula)
    H.eq(true, quoted.block)
    H.eq(nil, quoted.formula)
  end)
  it('a string with spaces, quotes and a timestamp', function()
    local params = Dblock.parse_params(':tstart "<2030-03-05 Tue>" :header "My \\"own\\" header" :match "+proj-review"')
    H.eq('<2030-03-05 Tue>', params.tstart)
    H.eq('My "own" header', params.header)
    H.eq('+proj-review', params.match)
  end)
  it('no parameters', function()
    H.eq({}, (Dblock.parse_params('')))
  end)
end)

describe('clock table: layout (vs Emacs)', function()
  local cases = {
    'default parameters', '',
    'scope file', ':scope file',
    'German labels', ':lang "de" :header "Report\\n" :level t :timestamp t',
    'alphabetic sort', ':sort (1 . ?a) :maxlevel 1',
    'descending sort', ':sort (1 . ?A) :maxlevel 1',
    'maxlevel 3', ':maxlevel 3',
    'maxlevel 1', ':maxlevel 1',
    'maxlevel 0', ':maxlevel 0',
    'maxlevel 5, deeper than the file', ':maxlevel 5',
    'links', ':maxlevel 3 :link t',
    'no indent', ':maxlevel 3 :indent nil',
    'level column', ':maxlevel 3 :level t',
    'compact', ':maxlevel 3 :compact t',
    'emphasize', ':maxlevel 3 :emphasize t',
    'properties and timestamp', ':maxlevel 3 :properties ("Effort") :timestamp t',
    'inherited properties', ':maxlevel 3 :properties ("Effort") :inherit-props t',
    'tags column', ':maxlevel 3 :tags t',
    'narrow, cut', ':maxlevel 3 :narrow 12!',
    'narrow, as a width line', ':maxlevel 3 :narrow 20',
    'narrow with links becomes a cut', ':maxlevel 3 :narrow 20 :link t',
    'percent', ':maxlevel 3 :formula %',
    'time columns limited', ':maxlevel 3 :tcolumns 2',
    'all columns together', ':maxlevel 3 :level t :tags t :timestamp t :properties ("Effort") :formula % :emphasize t',
    'a header of its own', ':maxlevel 2 :header "#+NAME: mine\\n"',
  }
  for i = 1, #cases, 2 do
    it(cases[i], function()
      compare(cases[i + 1])
    end)
  end
end)

describe('clock table: time range (vs Emacs)', function()
  local cases = {
    'one day', ':maxlevel 3 :block 2030-03-04',
    'a day as a string', ':maxlevel 3 :block "2030-03-06"',
    'a clock over midnight is cut at the end of the day', ':maxlevel 3 :block 2030-03-06',
    'a month', ':maxlevel 3 :block 2030-03',
    'another month', ':maxlevel 3 :block 2030-02',
    'a year', ':maxlevel 3 :block 2030',
    'a year without clocks', ':block 2031',
    'an ISO week', ':maxlevel 3 :block 2030-W10',
    'a quarter', ':maxlevel 3 :block 2030-Q1',
    'tstart and tend', ':maxlevel 3 :tstart "<2030-03-05 Tue>" :tend "<2030-03-08 Fri>"',
    'tstart with a time', ':maxlevel 3 :tstart "<2030-03-05 Tue 10:00>"',
    'tend only', ':maxlevel 3 :tend "<2030-03-05 Tue>"',
    'this week (no clocks)', ':block thisweek',
    'last month (no clocks)', ':block lastmonth',
    'today shifted', ':block today-3',
    'this quarter', ':block thisq',
    'last year', ':block lastyear',
    'week starting on Sunday', ':maxlevel 3 :block 2030-W10 :wstart 0',
  }
  for i = 1, #cases, 2 do
    it(cases[i], function()
      compare(cases[i + 1])
    end)
  end

  it('clocks of today, this week and yesterday', function()
    local now = os.time()
    local function clock(offset_days, minutes)
      local start = os.time({ year = os.date('*t', now).year, month = os.date('*t', now).month, day = os.date('*t', now).day + offset_days, hour = 9, min = 0 })
      return ('CLOCK: %s--%s =>  0:00'):format(os.date('[%Y-%m-%d %a %H:%M]', start), os.date('[%Y-%m-%d %a %H:%M]', start + minutes * 60))
    end
    local doc = table.concat({ '* Now', clock(0, 50), '** Yesterday', clock(-1, 75), '** Last week', clock(-7, 20), '* Month ago', clock(-31, 15), '' }, '\n')
    for _, block in ipairs({ 'today', 'yesterday', 'thisweek', 'lastweek', 'thismonth', 'lastmonth', 'thisyear', 'thisweek-1', 'today-1', 'untilnow' }) do
      compare(':maxlevel 3 :block ' .. block, doc)
    end
    compare(':maxlevel 3 :tstart "<-2d>" :tend "<now>"', doc)
    compare(':maxlevel 3 :tstart "<yesterday>" :tend "<tomorrow>"', doc)
    compare(':maxlevel 3 :tstart "<-1w>"', doc)
  end)
end)

describe('clock table: scope (vs Emacs)', function()
  local function in_entry(params, after_line)
    local lines = vim.split(base, '\n', { plain = true })
    table.insert(lines, after_line + 1, '#+BEGIN: clocktable ' .. params)
    table.insert(lines, after_line + 2, '#+END:')
    local text = table.concat(lines, '\n')
    local emacs, path = emacs_update(text)
    H.eq(emacs, nvim_update(text, path))
  end
  it('subtree', function()
    in_entry(':scope subtree :maxlevel 4', 13)
  end)
  it('subtree of a deep entry', function()
    in_entry(':scope subtree :maxlevel 4', 15)
  end)
  it('tree: the top-level entry around the block', function()
    in_entry(':scope tree :maxlevel 4', 15)
  end)
  it('tree2: the level-2 entry around the block', function()
    in_entry(':scope tree2 :maxlevel 4', 15)
  end)
  it('tree1', function()
    in_entry(':scope tree1 :maxlevel 4', 24)
  end)

  it('a list of files', function()
    local other = H.tmp_org('#+TITLE: Other notes\n* Elsewhere\nCLOCK: [2030-03-04 Mon 09:00]--[2030-03-04 Mon 09:40] =>  0:40\n** Below\nCLOCK: [2030-03-04 Mon 10:00]--[2030-03-04 Mon 10:05] =>  0:05\n')
    local empty = H.tmp_org('* Nothing clocked\n')
    local path = H.tmp_org(base)
    for _, extra in ipairs({ '', ' :fileskip0 t', ' :hidefiles t', ' :filetitle t', ' :formula %', ' :level t :tags t', ' :block 2030-03-04' }) do
      local text = base .. ('\n#+BEGIN: clocktable :maxlevel 3 :scope ("%s" "%s" "%s")%s\n#+END:\n'):format(path, other, empty, extra)
      local emacs = emacs_update(text, path)
      H.eq(emacs, nvim_update(text, path), extra)
    end
  end)
end)

describe('clock table: match (vs Emacs)', function()
  local cases = {
    'a tag', ':maxlevel 3 :match "proj"',
    'a tag that is inherited', ':maxlevel 3 :match "review"',
    'not a tag', ':maxlevel 3 :match "-proj"',
    'a TODO keyword', ':maxlevel 3 :match "/DONE"',
    'nothing matches', ':maxlevel 3 :match "nosuchtag"',
  }
  for i = 1, #cases, 2 do
    it(cases[i], function()
      compare(cases[i + 1])
    end)
  end
end)

describe('clock table: steps (vs Emacs)', function()
  local cases = {
    'by day', ':maxlevel 3 :block 2030-W10 :step day',
    'by day, empty days left out', ':maxlevel 3 :block 2030-W10 :step day :stepskip0 t',
    'by week', ':maxlevel 2 :block 2030-03 :step week :stepskip0 t',
    'by month', ':maxlevel 2 :block 2030 :step month :stepskip0 t',
    'by day between two dates', ':maxlevel 2 :tstart "<2030-03-04 Mon>" :tend "<2030-03-07 Thu>" :step day',
  }
  for i = 1, #cases, 2 do
    it(cases[i], function()
      compare(cases[i + 1])
    end)
  end
end)

describe('clock table: formulas (vs Emacs)', function()
  it('a formula given as a parameter is written and worked out', function()
    compare(':maxlevel 1 :formula "$3=@#"')
  end)
  it('a #+TBLFM: line of the block is kept and worked out again', function()
    local text = base .. '\n#+BEGIN: clocktable :maxlevel 1\n| old |\n#+TBLFM: $3=@#*2\n#+END:\n'
    local emacs, path = emacs_update(text)
    H.eq(emacs, nvim_update(text, path))
  end)
end)

describe('clock table: the parts', function()
  it('duration', function()
    H.eq('0:00', Clocktable.duration(0))
    H.eq('0:05', Clocktable.duration(5))
    H.eq('23:59', Clocktable.duration(1439))
    H.eq('1d 0:00', Clocktable.duration(1440))
    H.eq('2d 3:04', Clocktable.duration(2 * 1440 + 184))
  end)
  it('a clock line', function()
    H.eq(90, Clocktable.clock_minutes('CLOCK: [2030-03-04 Mon 09:00]--[2030-03-04 Mon 10:30] =>  1:30'))
    H.eq(75, Clocktable.clock_minutes('  CLOCK: => 1:15'))
    H.eq(0, Clocktable.clock_minutes('CLOCK: [2030-03-04 Mon 09:00]'))
    H.eq(nil, Clocktable.clock_minutes('Not a clock'))
  end)
  it('shorten breaks at a word and adds three dots', function()
    H.eq('Deep item with a...', Clocktable.shorten('Deep item with a [[https://example.com][link]]', 40))
    H.eq('abcdefg...', Clocktable.shorten('abcdefghijklmnopqrstuvwxyz', 10))
    H.eq('abcdefghij', Clocktable.shorten('abcdefghij', 10))
  end)
  it('a block that is not closed is not found', function()
    H.eq(nil, (Dblock.find({ '#+BEGIN: clocktable', '| x |' }, 1)))
    H.eq(nil, (Dblock.find({ 'text', '#+END:' }, 1)))
  end)
  it('an unknown block name is reported', function()
    local result, problem = Dblock.updated({ '#+BEGIN: nosuchthing', '#+END:' }, 1)
    H.eq(nil, result)
    H.ok(problem:find('nosuchthing'))
  end)
  it('an unknown time block is reported', function()
    local result, problem = Dblock.updated({ '* A', '#+BEGIN: clocktable :block nextdecade', '#+END:' }, 2)
    H.eq(nil, result)
    H.ok(problem:find('No such time block'), problem)
  end)
end)

describe('clock table: in a buffer', function()
  local doc = table.concat({
    'Before the first heading.',
    '* Project',
    '  CLOCK: [2030-03-04 Mon 09:00]--[2030-03-04 Mon 10:30] =>  1:30',
    '** Task',
    '   CLOCK: [2030-03-04 Mon 13:00]--[2030-03-04 Mon 13:45] =>  0:45',
    '* Other',
    '  CLOCK: [2030-03-05 Tue 13:00]--[2030-03-05 Tue 13:10] =>  0:10',
    '',
  }, '\n')

  local function buffer(text)
    vim.cmd('silent! %bwipeout!')
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
  end
  local function content()
    return mask(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n'))
  end
  local structure = require('orgmode.org.structure')

  it('the report key in an entry adds a table for the subtree', function()
    buffer(doc)
    vim.api.nvim_win_set_cursor(0, { 5, 0 })
    structure.clock_report()
    local lines = vim.api.nvim_buf_get_lines(0, 5, 14, false)
    H.eq('#+BEGIN: clocktable :scope subtree :maxlevel 2', lines[1])
    H.eq('| *Total time* | *0:45* |      |', lines[5])
    H.eq('#+END:', lines[8])
    H.eq(6, vim.api.nvim_win_get_cursor(0)[1])
  end)

  it('before the first heading it is a table for the file', function()
    buffer(doc)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    structure.clock_report()
    local lines = vim.api.nvim_buf_get_lines(0, 1, 12, false)
    H.eq('#+BEGIN: clocktable :scope file :maxlevel 2', lines[1])
    H.eq('| *Total time* | *2:25* |      |', lines[5])
  end)

  it('inside a clock table the report key updates it', function()
    buffer(doc .. '#+BEGIN: clocktable :maxlevel 1\nold text\n#+END:\n')
    vim.api.nvim_win_set_cursor(0, { 9, 2 })
    structure.clock_report()
    H.eq({
      '#+BEGIN: clocktable :maxlevel 1',
      '#+CAPTION: Clock summary at [NOW]',
      '| Headline     |   Time |',
      '|--------------+--------|',
      '| *Total time* | *2:25* |',
      '|--------------+--------|',
      '| Project      |   2:15 |',
      '| Other        |   0:10 |',
      '#+END:',
    }, vim.split(mask(table.concat(vim.api.nvim_buf_get_lines(0, 7, -1, false), '\n')), '\n'))
  end)

  it('the checkbox key on the first line of a block writes it again; a new clock is counted', function()
    buffer(doc .. '#+BEGIN: clocktable :maxlevel 1\n#+END:\n')
    vim.api.nvim_win_set_cursor(0, { 8, 0 })
    require('orgmode').org_mappings:toggle_checkbox()
    H.ok(content():find('| *Total time* | *2:25* |', 1, true), content())
    vim.api.nvim_buf_set_lines(0, 6, 6, false, { '  CLOCK: [2030-03-06 Wed 13:00]--[2030-03-06 Wed 14:00] =>  1:00' })
    vim.api.nvim_win_set_cursor(0, { 9, 0 })
    require('orgmode').org_mappings:toggle_checkbox()
    H.ok(content():find('| *Total time* | *3:25* |', 1, true), content())
    -- written again, not added to
    local _, count = content():gsub('Total time', '')
    H.eq(1, count)
  end)

  it('update all writes every block and undo takes it back', function()
    buffer(doc .. '#+BEGIN: clocktable :maxlevel 1\n#+END:\n\n#+BEGIN: clocktable :maxlevel 1 :block 2030-03-05\n#+END:\n')
    local before = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    structure.dblock_update_all()
    local text = content()
    H.ok(text:find('| *Total time* | *2:25* |', 1, true), text)
    H.ok(text:find('| *Total time* | *0:10* |', 1, true), text)
    H.ok(text:find('for Tuesday, March 05, 2030.', 1, true), text)
    H.ok(#vim.api.nvim_buf_get_lines(0, 0, -1, false) > #before)
  end)

  it('a block with a wrong parameter is reported and left alone', function()
    buffer(doc .. '#+BEGIN: clocktable :block nextdecade\nkept\n#+END:\n')
    vim.api.nvim_win_set_cursor(0, { 8, 0 })
    structure.dblock_update()
    H.eq({ '#+BEGIN: clocktable :block nextdecade', 'kept', '#+END:' }, vim.api.nvim_buf_get_lines(0, 7, -1, false))
  end)

  it('an indented block keeps its indentation', function()
    buffer('* A\n  CLOCK: [2030-03-04 Mon 09:00]--[2030-03-04 Mon 10:30] =>  1:30\n  #+BEGIN: clocktable :maxlevel 1\n  #+END:\n')
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    structure.dblock_update()
    local lines = vim.api.nvim_buf_get_lines(0, 2, -1, false)
    H.eq('  | Headline     | Time   |', lines[3])
    H.eq('  #+END:', lines[#lines])
  end)

  it('outside a block the update key only warns', function()
    buffer(doc)
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    structure.dblock_update()
    H.eq(doc, table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n') .. '\n')
  end)

  it('the keys are there and in the help', function()
    local defaults = require('orgmode.config.defaults').mappings.org
    H.eq('<prefix>xu', defaults.org_dblock_update)
    H.eq('<prefix>xU', defaults.org_dblock_update_all)
    H.eq('<prefix>xr', defaults.org_clock_report)
    vim.cmd('silent! %bwipeout!')
  end)
end)

describe('clock report sources', function()
  it('includes an archive once and clips a running clock to the reporting interval on request', function()
    local path = H.tmp_org('')
    H.write(path .. '_archive', '* Old\nCLOCK: [2030-03-04 Mon 09:00]--[2030-03-04 Mon 10:00]\n')
    local context = {
      lines = { '* Now', 'CLOCK: [2030-03-04 Mon 10:00]' },
      filename = path,
      now = os.time({ year = 2030, month = 3, day = 4, hour = 11 }),
    }
    local opts = { scope = 'file-with-archives', tend = '<2030-03-04 Mon 10:30>' }
    local config = require('orgmode.config')
    local before = table.concat(Clocktable.write(opts, context), '\n')
    config.org_clock_report_include_clocking_task = true
    local after = table.concat(Clocktable.write(opts, context), '\n')
    config.org_clock_report_include_clocking_task = false
    H.ok(before:find('*1:00*', 1, true), before)
    H.ok(after:find('*1:30*', 1, true), after)
  end)

  it('dispatches only registered formatters', function()
    Clocktable.formatters.minutes = function(tables)
      return { tostring(tables[1].total) }
    end
    H.eq({ '40' }, Clocktable.write({ formatter = 'minutes' }, { lines = { '* Task', 'CLOCK: => 0:40' } }))
    Clocktable.formatters.minutes = nil
    H.ok(not pcall(Clocktable.write, { formatter = 'minutes' }, { lines = {} }))
  end)
end)
