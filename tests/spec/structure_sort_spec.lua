-- Sorting entries and list items, and cycling list bullets, against Emacs.
local H = require('helpers')
local sort = require('orgmode.org.structure.sort')
local list = require('orgmode.org.structure.list')

local function lines_of(text)
  local lines = vim.split(text, '\n', { plain = true })
  if lines[#lines] == '' then
    table.remove(lines)
  end
  return lines
end

local function text_of(lines)
  return table.concat(lines, '\n') .. '\n'
end

-- The keywords of the oracle configuration (and of orgmode.config.preset).
local ctx = {
  keywords = { 'NEXT', 'TODO', 'WAITING', 'SOMEDAY', 'WORKING', 'DELEGATED', 'DONE', 'CANCELLED' },
  done = { DONE = true, CANCELLED = true },
  priority_default = 'B',
}

local function entries(text, line, type, property)
  local c = vim.tbl_extend('force', {}, ctx, { property = property })
  local result, err = sort.entries(lines_of(text), line, type, c)
  H.ok(result, err)
  local eval = ('(oracle-sort-entries %d ?%s%s)'):format(line, type, property and (' "%s"'):format(property) or '')
  -- A buffer always ends its last line; Emacs only when the sort reaches it.
  local emacs = H.emacs({ H.tmp_org(text), '--eval', eval }):gsub('\n$', '')
  H.eq(emacs, table.concat(result, '\n'), 'sort entries ' .. type .. ' at ' .. line)
  return result
end

local function items(text, line, type)
  local result, err = sort.items(lines_of(text), line, type)
  H.ok(result, err)
  H.eq(H.emacs({ H.tmp_org(text), '--eval', ('(oracle-sort-list %d ?%s)'):format(line, type) }), text_of(result), 'sort list ' .. type .. ' at ' .. line)
  return result
end

local tree = table.concat({
  'Preamble.',
  '* Fruit',
  '  Text of the parent stays first.',
  '** TODO [#C] pear',
  '   SCHEDULED: <2031-03-05 Wed>',
  '   :PROPERTIES:',
  '   :ORIGIN: spain',
  '   :END:',
  '*** pear child',
  '** DONE 10 apples                                                  :red:',
  '   DEADLINE: <2031-01-02 Thu>',
  '   [2020-01-05 Sun]',
  '** [#A] Banana',
  '   :PROPERTIES:',
  '   :ORIGIN: ecuador',
  '   :END:',
  '   Seen <2030-06-01 Sat 10:00>.',
  '** WAITING 9 cherries',
  '   SCHEDULED: <2030-12-24 Tue> DEADLINE: <2030-12-01 Sun>',
  '   [2021-07-01 Thu 08:00]',
  '** NEXT fig',
  '** CANCELLED 2.5 dates',
  '* Vegetables',
  '** leek',
  '** Carrot',
  '',
}, '\n')

describe('structure: sort entries compared with Emacs', function()
  it('alphabetically, by title without keyword, priority and tags', function()
    local result = entries(tree, 2, 'a')
    H.eq('** DONE 10 apples                                                  :red:', result[4])
    H.eq('** CANCELLED 2.5 dates', result[7])
    entries(tree, 2, 'A')
  end)

  it('numerically: the number a title starts with, else 0', function()
    entries(tree, 2, 'n')
    entries(tree, 2, 'N')
  end)

  it('by priority, entries without one at the default', function()
    entries(tree, 2, 'p')
    entries(tree, 2, 'P')
  end)

  it('by TODO state: open states in order, no state, done states', function()
    entries(tree, 2, 'o')
    entries(tree, 2, 'O')
  end)

  it('by time, scheduled, deadline and creation date', function()
    for _, type in ipairs({ 't', 'T', 's', 'S', 'd', 'D', 'c', 'C' }) do
      entries(tree, 2, type)
    end
  end)

  it('by a property', function()
    entries(tree, 2, 'r', 'ORIGIN')
    entries(tree, 2, 'R', 'ORIGIN')
  end)

  it('from a line inside the entry; children travel with their parent', function()
    local result = entries(tree, 3, 'a')
    H.eq(entries(tree, 2, 'a'), result)
  end)

  it('top-level entries when the cursor is before the first heading', function()
    local result = entries(tree, 1, 'A')
    H.eq('* Vegetables', result[2])
  end)

  it('the last child of the file, and of a parent followed by blank lines', function()
    entries('* A\n** z\n** y\n\n\n\n* B\n** d\n** c', 1, 'a')
    entries('* A\n** z\n** y\n\n\n\n* B\n** d\n** c', 7, 'a')
    entries('* A\n** z\n\n** y\n\n** x\n\n* B\n', 1, 'a')
    entries('* A\n** z\n   text\n\n** y\n* B\n', 1, 'a')
  end)

  it('equal keys keep their order, also in reverse', function()
    local text = '* A\n** [#B] one\n** [#A] two\n** [#B] three\n** four\n** [#A] five\n'
    entries(text, 1, 'p')
    entries(text, 1, 'P')
  end)

  it('links are sorted by their description', function()
    entries('* A\n** [[https://example.com/zzz][beta]]\n** alpha\n** [[file:c.org]]\n', 1, 'a')
  end)

  it('deeper children under a first child of another level', function()
    entries('* A\n*** c\n*** a\n**** a child\n*** b\n', 1, 'a')
  end)
end)

describe('structure: sort entries', function()
  it('nothing to sort, unknown type, shallower heading among the children', function()
    H.eq({ nil, 'Nothing to sort' }, { sort.entries({ '* A', 'text', '* B' }, 1, 'a', ctx) })
    H.eq({ nil, 'Invalid sorting type: z' }, { sort.entries({ '* A', '** b' }, 1, 'z', ctx) })
    H.eq({ nil, 'Region to sort contains a level above the first entry' },
      { sort.entries({ '* A', '*** c', '** b' }, 1, 'a', ctx) })
  end)

  it('inline tasks are part of the entry they are in', function()
    local result = sort.entries({
      '* A', '** b', '*************** TODO inline', '*************** END', '   more b', '** a',
    }, 1, 'a', ctx)
    H.eq({ '* A', '** a', '** b', '*************** TODO inline', '*************** END', '   more b' }, result)
  end)
end)

local shopping = table.concat({
  '* Shopping',
  '  Intro line.',
  '  - [X] pears <2030-05-02 Thu>',
  '    with a second line',
  '  - [ ] 12 Apples [2030-01-01 Tue]',
  '    - red',
  '    - green',
  '  - 3 bananas',
  '  - [-] cherries <2029-12-31 Mon>',
  '  After the list.',
  '',
}, '\n')

describe('structure: sort list compared with Emacs', function()
  it('alphabetically, numerically, by time and by checkbox', function()
    for _, type in ipairs({ 'a', 'A', 'n', 'N', 't', 'T', 'x', 'X' }) do
      items(shopping, 3, type)
    end
  end)

  it('sub-items and continuation lines move with their item', function()
    local result = items(shopping, 5, 'a')
    H.eq({ '  - [ ] 12 Apples [2030-01-01 Tue]', '    - red', '    - green', '  - 3 bananas' }, { unpack(result, 3, 6) })
  end)

  it('only the inner list when the cursor is on a sub-item', function()
    local result = items(shopping, 6, 'a')
    H.eq({ '    - green', '    - red' }, { unpack(result, 6, 7) })
  end)

  it('a numbered list is renumbered', function()
    local result = items('1. pear\n2. apple\n   more\n3. fig\n', 1, 'a')
    H.eq({ '1. apple', '   more', '2. fig', '3. pear' }, result)
    items('  1) pear\n  2) apple\n  3) fig\n', 2, 'A')
  end)

  it('blank lines between items stay between items', function()
    items('- pear\n\n- apple\n  text\n\n- fig\n', 1, 'a')
  end)

  it('more than nine numbered items: the text follows the wider bullet', function()
    local text = {}
    for n = 1, 11 do
      table.insert(text, ('%d. item %02d'):format(n, 12 - n))
      table.insert(text, (n < 10 and '   ' or '    ') .. 'second line')
    end
    items(table.concat(text, '\n') .. '\n', 1, 'a')
  end)
end)

describe('structure: list bullets compared with Emacs', function()
  local function cycle(text, line, times)
    local lines = lines_of(text)
    for _ = 1, times do
      local found = list.at(lines, line)
      local body = list.with_bullet(lines, found, list.next_bullet(lines, found))
      local out = {}
      vim.list_extend(out, lines, 1, found.first - 1)
      vim.list_extend(out, body)
      vim.list_extend(out, lines, found.last + 1)
      lines = out
    end
    H.eq(H.emacs({ H.tmp_org(text), '--eval', ('(oracle-cycle-bullet %d %d)'):format(line, times) }), text_of(lines),
      ('cycle x%d at %d'):format(times, line))
    return lines
  end

  it('an indented list goes through  -  +  *  1.  1)  and back', function()
    for times = 1, 5 do
      cycle(shopping, 3, times)
    end
  end)

  it('a list at the left margin skips *', function()
    local text = '- one\n  more\n- two\n  - sub\n- three\n'
    H.eq({ '+ one', '  more', '+ two', '  - sub', '+ three' }, cycle(text, 1, 1))
    H.eq({ '1. one', '   more', '2. two', '   - sub', '3. three' }, cycle(text, 1, 2))
    cycle(text, 1, 3)
    cycle(text, 1, 4)
  end)

  it('only the list the cursor is in', function()
    cycle(shopping, 6, 1)
    cycle(shopping, 6, 3)
  end)

  it('a description list has no numbered bullets', function()
    cycle('- term :: meaning\n- other :: thing\n', 1, 2)
    cycle('  - term :: meaning\n  - other :: thing\n', 1, 3)
  end)

  it('from a numbered list with ten items back to dashes', function()
    local text = {}
    for n = 1, 10 do
      table.insert(text, ('%d. item'):format(n))
      table.insert(text, (n < 10 and '   ' or '    ') .. 'second line')
    end
    cycle(table.concat(text, '\n') .. '\n', 1, 1)
    cycle(table.concat(text, '\n') .. '\n', 1, 2)
  end)

  it('a counter sets the number', function()
    cycle('- [@5] five\n- six\n', 1, 2)
  end)
end)

describe('structure: list at', function()
  it('finds the items from any line of an item', function()
    local lines = lines_of(shopping)
    local found = list.at(lines, 4)
    H.eq({ 3, 9, 4, 1 }, { found.first, found.last, #found.items, found.index })
    H.eq({ first = 5, last = 7, text_last = 7 }, found.items[2])
    H.eq(2, list.at(lines, 7).index)
    H.eq({ 6, 7 }, { list.at(lines, 6).first, list.at(lines, 6).last })
  end)

  it('no list on plain text, headings or blank lines', function()
    local lines = lines_of(shopping)
    H.eq(nil, list.at(lines, 1))
    H.eq(nil, list.at(lines, 2))
    H.eq(nil, list.at(lines, 11))
  end)

  it('two blank lines end a list', function()
    local found = list.at({ '- a', '', '- b', '', '', '- c' }, 1)
    H.eq({ 1, 3, 2 }, { found.first, found.last, #found.items })
  end)
end)

describe('structure: sort and bullet commands in a buffer', function()
  local structure = require('orgmode.org.structure')

  local function open(text)
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
    return vim.api.nvim_get_current_buf()
  end
  local function buffer()
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
  end

  it('on a heading: the children, with the keywords of the file', function()
    open('#+TODO: OPEN | CLOSED\n* A\n** CLOSED z\n** y\n** OPEN x\n* B\n')
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    structure.sort('o')
    H.eq({ '#+TODO: OPEN | CLOSED', '* A', '** OPEN x', '** y', '** CLOSED z', '* B' }, buffer())
    structure.sort('a')
    H.eq({ '** OPEN x', '** y', '** CLOSED z' }, { unpack(buffer(), 3, 5) })
    vim.cmd('bwipeout!')
  end)

  it('on a list item: the list', function()
    open('* A\n  - pear\n  - apple\n** z\n** b\n')
    vim.api.nvim_win_set_cursor(0, { 2, 4 })
    structure.sort('a')
    H.eq({ '* A', '  - apple', '  - pear', '** z', '** b' }, buffer())
    H.eq({ 2, 4 }, vim.api.nvim_win_get_cursor(0))
    vim.cmd('bwipeout!')
  end)

  it('asks for the type; Escape and a wrong letter change nothing', function()
    open('* A\n** z\n** b\n')
    local read = sort._read_key
    sort._read_key = function() return '\27' end
    structure.sort()
    H.eq({ '* A', '** z', '** b' }, buffer())
    sort._read_key = function() return 'q' end
    structure.sort()
    H.eq({ '* A', '** z', '** b' }, buffer())
    H.eq(false, vim.bo.modified)
    sort._read_key = function() return 'a' end
    structure.sort()
    H.eq({ '* A', '** b', '** z' }, buffer())
    sort._read_key = read
    vim.cmd('bwipeout!')
  end)

  it('by property asks for its name', function()
    open('* A\n** one\n   :PROPERTIES:\n   :RANK: 2\n   :END:\n** two\n   :PROPERTIES:\n   :RANK: 1\n   :END:\n')
    local read = sort._read_text
    sort._read_text = function() return 'rank' end
    structure.sort('r')
    H.eq('** two', buffer()[2])
    sort._read_text = read
    vim.cmd('bwipeout!')
  end)

  it('only the lines that moved are replaced', function()
    local buf = open('* A\n** c\n** b\n** a\n* B\n** keep\n')
    local changed = {}
    vim.api.nvim_buf_attach(buf, false, {
      on_lines = function(_, _, _, first, last)
        table.insert(changed, { first, last })
      end,
    })
    structure.sort('a')
    H.eq({ { 1, 4 } }, changed)
    vim.cmd('bwipeout!')
  end)

  it('cycle the bullet of the list at the cursor', function()
    open('* A\n  - one\n    more\n  - two\n')
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    structure.cycle_list_bullet()
    H.eq({ '* A', '  + one', '    more', '  + two' }, buffer())
    structure.cycle_list_bullet()
    structure.cycle_list_bullet()
    H.eq({ '* A', '  1. one', '     more', '  2. two' }, buffer())
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    structure.cycle_list_bullet() -- not on an item
    H.eq('  1. one', buffer()[2])
    vim.cmd('bwipeout!')
  end)

  it('every structure command has a key under the prefix', function()
    open('* A\n')
    local prefix = require('orgmode.config').mappings.prefix:gsub('<[Ll]eader>', vim.g.mapleader or '\\')
    for _, suffix in ipairs({ 'sy', 'sd', 'sp', 'sP', 'sc', '^', 'sb', 'ii', 'sn', '/', 's#' }) do
      H.ok(vim.fn.maparg(prefix .. suffix, 'n') ~= '', 'no mapping for ' .. suffix)
    end
    vim.cmd('bwipeout!')
  end)
end)

describe('sort entries by clocked time', function()
  local clocks = table.concat({
    '* Work',
    '** much',
    '   :LOGBOOK:',
    '   CLOCK: [2030-03-04 Mon 09:00]--[2030-03-04 Mon 12:30] =>  3:30',
    '   :END:',
    '** none',
    '** child counts',
    '*** below',
    '    CLOCK: [2030-03-05 Tue 23:00]--[2030-03-06 Wed 01:15] =>  2:15',
    '** little',
    '   CLOCK: [2030-03-04 Mon 09:00]--[2030-03-04 Mon 09:10] =>  0:10',
    '   CLOCK: [2030-03-04 Mon 10:00]--[2030-03-04 Mon 10:05] =>  0:05',
    '** running only',
    '   CLOCK: [2030-03-04 Mon 09:00]',
    '',
  }, '\n')

  it('least first, and most first', function()
    local result = entries(clocks, 1, 'k')
    local order = {}
    for _, line in ipairs(result) do
      local title = line:match('^%*%* (.*)$')
      if title then
        table.insert(order, title)
      end
    end
    H.eq({ 'none', 'running only', 'little', 'child counts', 'much' }, order)
    entries(clocks, 1, 'K')
  end)

  it('is offered among the sorting types', function()
    H.ok(sort.entry_types:find('k', 1, true))
  end)
end)
