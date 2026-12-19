-- Startup visibility, sparse trees, narrowing, heading numbers, inline tasks.
local H = require('helpers')
local visibility = require('orgmode.org.structure.visibility')
local sparse = require('orgmode.org.structure.sparse')
local narrow = require('orgmode.org.structure.narrow')
local num = require('orgmode.org.structure.num')
local inlinetask = require('orgmode.org.structure.inlinetask')
local structure = require('orgmode.org.structure')

local function lines_of(text)
  local lines = vim.split(text, '\n', { plain = true })
  if lines[#lines] == '' then
    table.remove(lines)
  end
  return lines
end

local function open(text)
  vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
  return vim.api.nvim_get_current_buf()
end

local function close()
  vim.cmd('silent! lclose')
  vim.cmd('bwipeout!')
end

--- Lines of the current window that are not inside a closed fold, plus the
--- first line of each closed fold.
local function visible()
  local out = {}
  for l = 1, vim.fn.line('$') do
    local start = vim.fn.foldclosed(l)
    if start == -1 or start == l then
      table.insert(out, l)
    end
  end
  return out
end

local tree = table.concat({
  '* One',            -- 1
  '  body one',       -- 2
  '** One A',         -- 3
  '   body a',        -- 4
  '*** Deep',         -- 5
  '    deep body',    -- 6
  '** One B',         -- 7
  '   body b',        -- 8
  '* Two',            -- 9
  '  body two',       -- 10
  '** Two A',         -- 11
  '   body 2a',       -- 12
  '* Three',          -- 13
  '',                 -- (the file ends here)
}, '\n')

describe('structure: #+STARTUP', function()
  it('reads fold, numbering and indent keywords, the last one winning', function()
    H.eq({ foldlevel = 0, everything = false }, visibility.startup({ '#+STARTUP: overview' }))
    H.eq({ foldlevel = 99, everything = false, content = true }, visibility.startup({ '#+startup: content' }))
    H.eq({ foldlevel = 99, everything = false, num = true, indent = true },
      visibility.startup({ '#+TITLE: x', '#+STARTUP: showall num indent' }))
    H.eq({ foldlevel = 99, everything = true }, visibility.startup({ '#+STARTUP: overview', '#+STARTUP: showeverything' }))
    H.eq({ foldlevel = 2, everything = false, num = false, indent = false },
      visibility.startup({ '#+STARTUP: show3levels nonum noindent' }))
    H.eq({}, visibility.startup({ '* heading', 'text #+STARTUP: showall' }))
  end)

  it('without a keyword the file opens folded (the configured default)', function()
    open(tree)
    H.eq({ 1, 9, 13 }, visible())
    close()
  end)

  it('showall opens everything', function()
    open('#+STARTUP: showall\n' .. tree)
    H.eq(14, #visible())
    close()
  end)

  it('content shows all headings without bodies, show3levels shows three levels', function()
    open('#+STARTUP: content\n' .. tree)
    vim.cmd.redraw()
    H.eq(8, vim.fn.screenpos(0, 14, 1).row)
    H.eq(4, vim.fn.screenpos(0, 6, 1).row)
    close()
    open('#+STARTUP: show3levels\n' .. tree)
    H.eq({ 1, 2, 3, 4, 5, 6, 8, 9, 10, 11, 12, 13, 14 }, visible())
    close()
  end)

  it('num turns heading numbers on for the file', function()
    local buf = open('#+STARTUP: num\n' .. tree)
    H.eq(true, num.is_enabled(buf))
    H.eq('1.1 ', num.shown(buf)[4])
    close()
    buf = open(tree)
    H.eq(false, num.is_enabled(buf))
    close()
  end)
end)

describe('structure: :VISIBILITY:', function()
  local function with(value, at)
    local lines = lines_of(tree)
    table.insert(lines, at + 1, '  :END:')
    table.insert(lines, at + 1, '  :VISIBILITY: ' .. value)
    table.insert(lines, at + 1, '  :PROPERTIES:')
    return table.concat(lines, '\n') .. '\n'
  end

  it('finds the entries, in a drawer only', function()
    H.eq({ { lnum = 1, value = 'children' }, { lnum = 12, value = 'all' } },
      visibility.properties(lines_of(with('children', 1):gsub('%* Two\n', '* Two\n  :PROPERTIES:\n  :visibility: showall\n  :END:\n'))))
    H.eq({}, visibility.properties({ '* A', '  :VISIBILITY: all' }))
    H.eq({}, visibility.properties({ '* A', '  :PROPERTIES:', '  :VISIBILITY: sometimes', '  :END:' }))
  end)

  it('children: the entry is open, its children are closed', function()
    open(with('children', 1))
    -- One (1) with its drawer (2) folded and body 5, One A (6) closed, One B (10) closed
    H.eq({ 1, 2, 5, 6, 10, 12, 16 }, visible())
    close()
  end)

  it('all: the whole subtree is open', function()
    open(with('all', 1))
    H.eq({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 16 }, visible())
    close()
  end)

  it('content: every heading of the subtree shows, leaf entries are closed', function()
    open(with('content', 1))
    -- Open folds can show their children while their bodies are concealed.
    local ns = vim.api.nvim_get_namespaces().orgplus_hidden_bodies
    local marks = vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })
    H.eq(2, #marks)
    H.eq(4, marks[1][4].end_row)
    H.eq(6, marks[2][2])
    H.eq({ 1, 2, 5, 6, 7, 8, 10, 12, 16 }, visible())
    close()
  end)

  it('folded overrides showall for that entry', function()
    open('#+STARTUP: showall\n' .. with('folded', 9))
    H.eq({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 17 }, visible())
    close()
  end)

  it('applies visibility on first open even when the outline takes multiple parser time slices', function()
    local body = string.rep('  An ordinary paragraph.\n', 10000)
    open('#+STARTUP: showall\n* Parent\n  :PROPERTIES:\n  :VISIBILITY: folded\n  :END:\n** Child\n' .. body .. '* Last\n')
    H.eq(2, vim.fn.foldclosed(6))
    H.eq(-1, vim.fn.foldclosed(vim.fn.line('$')))
    close()
  end)

  it('an entry inside a closed parent keeps its setting for when the parent opens', function()
    open(with('all', 3)) -- One A, inside One which stays closed
    H.eq({ 1, 12, 16 }, visible())
    vim.cmd('1foldopen')
    H.eq({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 16 }, visible())
    close()
  end)

  it('showeverything ignores the properties', function()
    open('#+STARTUP: showeverything\n' .. with('folded', 1))
    H.eq(17, #visible())
    close()
  end)

  it('the cursor stays where it was', function()
    open(with('children', 9))
    H.eq(1, vim.fn.line('.'))
    close()
  end)
end)

describe('structure: sparse tree matches', function()
  local lines = lines_of(table.concat({
    '* TODO Buy milk :shop:',
    '  SCHEDULED: <2030-01-10 Thu>',
    '  The milk must be fresh; milk again.',
    '* DONE Pay rent',
    '  DEADLINE: <2030-01-05 Sat>',
    '* WAITING Answer',
    '  DEADLINE: <2030-02-01 Fri>',
    '** NEXT Sub task',
    '* Plain',
  }, '\n'))

  it('a regular expression: every match, with its columns', function()
    H.eq({
      { lnum = 1, col = 11, end_col = 15, heading = true },
      { lnum = 3, col = 6, end_col = 10, heading = false },
      { lnum = 3, col = 26, end_col = 30, heading = false },
    }, sparse.regexp(lines, 'milk'))
    H.eq(2, #sparse.regexp(lines, [[\cDEADLINE]]))
    H.eq({}, sparse.regexp(lines, 'nothing'))
    H.eq(false, (pcall(sparse.regexp, lines, [[\(]])))
  end)

  it('TODO keywords', function()
    H.eq({ 1, 6, 8 }, vim.tbl_map(function(m) return m.lnum end,
      sparse.todo(lines, { TODO = true, WAITING = true, NEXT = true })))
    H.eq({ { lnum = 4, col = 2, end_col = 6, heading = true } }, sparse.todo(lines, { DONE = true }))
  end)

  it('planning dates, leaving out done entries when asked', function()
    local function before(day) return function(d) return d < day end end
    H.eq({ 2, 5 }, vim.tbl_map(function(m) return m.lnum end, sparse.planned(lines, 'both', before('2030-01-15'))))
    H.eq({ 7 }, vim.tbl_map(function(m) return m.lnum end,
      sparse.planned(lines, 'DEADLINE', before('2031-01-01'), { DONE = true })))
    H.eq({ lnum = 5, col = 2, end_col = 28 }, sparse.planned(lines, 'DEADLINE', before('2030-01-15'))[1])
  end)
end)

describe('structure: sparse tree in a buffer', function()
  local text = table.concat({
    '* One',                    -- 1
    '  body one',               -- 2
    '** TODO One A :x:',        -- 3
    '   needle in the text',    -- 4
    '*** Deep',                 -- 5
    '    deep body',            -- 6
    '** One B',                 -- 7
    '   body b',                -- 8
    '* Two',                    -- 9
    '  body two',               -- 10
    '** DONE Two A',            -- 11
    '   body 2a',               -- 12
    '** NEXT needle heading',   -- 13
    '   body',                  -- 14
    '* Three',                  -- 15
    '',
  }, '\n')

  it('a match in the text opens its entry; other entries stay closed', function()
    local buf = open('#+STARTUP: showall\n' .. text)
    sparse.sparse_tree('r', 'needle')
    -- Check the folded rows separately from body concealment.
    vim.cmd.redraw()
    H.eq(4, vim.fn.screenpos(0, 5, 1).row)
    H.eq({ 1, 2, 3, 4, 5, 6, 8, 10, 11, 12, 14, 16 }, visible())
    H.eq({ { 5, 3, 9 }, { 14, 8, 14 } }, sparse.shown(buf))
    H.eq({ 5, 14 }, vim.tbl_map(function(item) return item.lnum end, vim.fn.getloclist(0)))
    close()
  end)

  it('the highlights go with the next change', function()
    local buf = open(text)
    sparse.sparse_tree('/', 'needle')
    H.eq(2, #sparse.shown(buf))
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { '* One changed' })
    vim.api.nvim_exec_autocmds('TextChanged', { buffer = buf })
    H.eq({}, sparse.shown(buf))
    close()
  end)

  it('t: entries with an open TODO state', function()
    local buf = open(text)
    sparse.sparse_tree('t')
    H.eq({ 1, 2, 3, 7, 9, 10, 11, 13, 15 }, visible())
    H.eq({ { 3, 3, 7 }, { 13, 3, 7 } }, sparse.shown(buf))
    close()
  end)

  it('T: one keyword', function()
    open(text)
    sparse.sparse_tree('T', 'DONE')
    H.eq({ 1, 9, 10, 11, 13, 15 }, visible())
    close()
  end)

  it('m: a tag match', function()
    open(text)
    sparse.sparse_tree('m', 'x')
    -- Deep (5) inherits the tag, so One A (3) is opened to show it.
    H.eq({ 1, 2, 3, 4, 5, 7, 9, 15 }, visible())
    close()
  end)

  it('no match folds everything', function()
    open('#+STARTUP: showall\n' .. text)
    sparse.sparse_tree('r', 'absent')
    H.eq({ 1, 2, 10, 16 }, visible())
    close()
  end)

  it('the prompt is used when no type is given; Escape leaves the buffer alone', function()
    open('#+STARTUP: showall\n' .. text)
    local key, read = sparse._read_key, sparse._read_text
    sparse._read_key = function() return '\27' end
    structure.sparse_tree()
    H.eq(16, #visible())
    sparse._read_key = function() return 'r' end
    sparse._read_text = function() return 'needle' end
    structure.sparse_tree()
    H.eq(12, #visible())
    sparse._read_key, sparse._read_text = key, read
    close()
  end)
end)

describe('structure: narrow to subtree', function()
  it('the range is the subtree of the entry; the cursor cannot leave it', function()
    local buf = open(tree)
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    narrow.narrow()
    H.eq({ 3, 6 }, { narrow.range(buf) })
    H.eq(true, vim.b[buf].org_narrowed)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.api.nvim_exec_autocmds('CursorMoved', { buffer = buf })
    H.eq(3, vim.fn.line('.'))
    vim.api.nvim_win_set_cursor(0, { 13, 0 })
    vim.api.nvim_exec_autocmds('CursorMoved', { buffer = buf })
    H.eq(6, vim.fn.line('.'))
    narrow.widen()
    close()
  end)

  it('gg and G go to the ends of the subtree, also for an operator', function()
    local buf = open('#+STARTUP: showall\n' .. tree)
    vim.api.nvim_win_set_cursor(0, { 10, 0 }) -- * Two
    narrow.narrow()
    vim.api.nvim_feedkeys('G', 'x', false)
    H.eq(13, vim.fn.line('.'))
    vim.api.nvim_feedkeys('gg', 'x', false)
    H.eq(10, vim.fn.line('.'))
    vim.api.nvim_feedkeys('jdG', 'x', false)
    H.eq({ '** One B', '   body b', '* Two', '* Three' }, vim.api.nvim_buf_get_lines(buf, 7, 11, false))
    narrow.widen()
    close()
  end)

  it('text added at the end stays inside; lines added above move the range', function()
    local buf = open(tree)
    vim.api.nvim_win_set_cursor(0, { 9, 0 })
    narrow.narrow()
    H.eq({ 9, 12 }, { narrow.range(buf) })
    vim.api.nvim_buf_set_lines(buf, 12, 12, false, { '   added at the end' })
    H.eq({ 9, 13 }, { narrow.range(buf) })
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { '#+TITLE: above' })
    H.eq({ 10, 14 }, { narrow.range(buf) })
    narrow.widen()
    close()
  end)

  it('widen restores the window options and the keys', function()
    local buf = open(tree)
    vim.wo.conceallevel = 1
    vim.wo.concealcursor = 'n'
    narrow.toggle()
    H.eq({ 2, 'nvic' }, { vim.wo.conceallevel, vim.wo.concealcursor })
    narrow.toggle()
    H.eq({ 1, 'n' }, { vim.wo.conceallevel, vim.wo.concealcursor })
    H.eq(false, narrow.is_narrowed(buf))
    H.eq(nil, vim.b[buf].org_narrowed)
    H.eq('', vim.fn.maparg('G', 'n'))
    close()
  end)

  it('the last subtree of the file, and nothing before the first heading', function()
    local buf = open('intro\n' .. tree)
    narrow.narrow()
    H.eq(false, narrow.is_narrowed(buf))
    vim.api.nvim_win_set_cursor(0, { 14, 0 })
    narrow.narrow()
    H.eq({ 14, 14 }, { narrow.range(buf) })
    narrow.widen()
    close()
  end)
end)

describe('structure: heading numbers compared with Emacs', function()
  local function compare(text, opts, eval)
    local numbers = num.numbering(lines_of(text), opts)
    local out = {}
    for _, lnum in ipairs(vim.fn.sort(vim.tbl_keys(numbers), 'n')) do
      table.insert(out, ('%d %s'):format(lnum, num.config.format(numbers[lnum])))
    end
    local emacs = H.emacs({ H.tmp_org(text), '--eval', eval or '(oracle-num)' })
    H.eq(emacs, table.concat(out, '\n') .. (#out > 0 and '\n' or ''))
    return numbers
  end

  local text = table.concat({
    'Intro.',
    '* One',
    '** One A',
    '*** Deep',
    '** One B',
    '* COMMENT Two :noexport:',
    '** Two A',
    '* Three',
    '  :PROPERTIES:',
    '  :UNNUMBERED: t',
    '  :END:',
    '** Three A',
    '* Footnotes',
    '* Four',
    '*** Skips a level',
    '**** Below',
    '** Back',
    '*************** TODO inline',
    '*************** END',
    '* Five',
    '  DEADLINE: <2030-01-01 Tue>',
    '  :PROPERTIES:',
    '  :UNNUMBERED: nil',
    '  :END:',
    '',
  }, '\n')

  it('every heading, with 0 for a level that was skipped', function()
    local numbers = compare(text)
    H.eq({ 1, 1, 1 }, numbers[4])
    H.eq({ 5, 0, 1 }, numbers[15])
    H.eq({ 5, 1 }, numbers[17])
    H.eq(nil, numbers[18])
  end)

  it('a file that starts below level 1', function()
    compare('*** Deep first\n*** Second\n* Top\n** Child\n')
  end)

  it('max level', function()
    compare(text, { max_level = 2 }, '(oracle-num 2)')
  end)

  it('skipping tags, with their subtrees', function()
    compare(text, { skip_tags = { 'noexport' } }, [[(oracle-num nil '("noexport"))]])
  end)

  it('skipping COMMENT, UNNUMBERED and Footnotes', function()
    compare(text, { skip_commented = true }, '(oracle-num nil nil t)')
    compare(text, { skip_unnumbered = true }, '(oracle-num nil nil nil t)')
    compare(text, { skip_footnotes = true }, '(oracle-num nil nil nil nil t)')
    compare(text, { skip_commented = true, skip_unnumbered = true, skip_footnotes = true, skip_tags = { 'noexport' } },
      [[(oracle-num nil '("noexport") t t t)]])
  end)
end)

describe('structure: heading numbers in a buffer', function()
  it('are shown before the title and follow edits', function()
    local buf = open('* One\n** TODO One A\n* Two\n')
    num.enable(buf)
    H.eq({ [1] = '1 ', [2] = '1.1 ', [3] = '2 ' }, num.shown(buf))
    local mark = vim.api.nvim_buf_get_extmarks(buf, vim.api.nvim_get_namespaces().orgplus_num, 0, -1, {})[2]
    H.eq({ 1, 3 }, { mark[2], mark[3] })
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { '* Zero' })
    vim.wait(200, function() return num.shown(buf)[4] == '3 ' end)
    H.eq({ [1] = '1 ', [2] = '2 ', [3] = '2.1 ', [4] = '3 ' }, num.shown(buf))
    H.eq({ '* Zero', '* One', '** TODO One A', '* Two' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    close()
  end)

  it('toggle turns them off and on', function()
    local buf = open('* One\n')
    structure.toggle_numbering()
    H.eq({ [1] = '1 ' }, num.shown(buf))
    structure.toggle_numbering()
    H.eq({}, num.shown(buf))
    H.eq(false, num.is_enabled(buf))
    close()
  end)
end)

describe('structure: inline tasks', function()
  local text = table.concat({
    '* Entry',                          -- 1
    '  before',                         -- 2
    '*************** TODO Call',        -- 3
    '  DEADLINE: <2030-03-05 Tue>',     -- 4
    '*************** END',              -- 5
    '  after the task',                 -- 6
    '*************** DONE Lone task',   -- 7
    '  after the lone task',            -- 8
    '** Child',                         -- 9
    '   child text',                    -- 10
    '* Next',                           -- 11
    '',
  }, '\n')

  it('regions: the task with its END, and the text after it', function()
    H.eq({ [3] = 'open', [4] = 'task', [5] = 'end', [6] = 'after', [7] = 'lone', [8] = 'after' },
      inlinetask.regions(lines_of(text)))
  end)

  it('at: the task of a line', function()
    local lines = lines_of(text)
    H.eq({ 3, 5 }, { inlinetask.at(lines, 3) })
    H.eq({ 3, 5 }, { inlinetask.at(lines, 4) })
    H.eq({ 3, 5 }, { inlinetask.at(lines, 5) })
    H.eq({}, { inlinetask.at(lines, 6) })
    H.eq({ 7, 7 }, { inlinetask.at(lines, 7) })
    H.eq({}, { inlinetask.at(lines, 8) })
    H.eq({}, { inlinetask.at(lines, 2) })
  end)

  it('folds: the task is one fold inside the entry; the text after it belongs to the entry', function()
    open('#+STARTUP: showall\n' .. text)
    local function levels()
      local out = {}
      for l = 2, 12 do
        table.insert(out, vim.fn.foldlevel(l))
      end
      return out
    end
    -- Entry, before, task (3 lines), after, lone, after, Child, child text, Next
    H.eq({ 1, 1, 2, 2, 2, 1, 1, 1, 2, 2, 0 }, levels())
    vim.cmd('4foldclose')
    H.eq({ 4, 6 }, { vim.fn.foldclosed(5), vim.fn.foldclosedend(5) })
    H.eq(-1, vim.fn.foldclosed(7))
    close()
  end)

  it('a file without inline tasks folds as before', function()
    open('#+STARTUP: showall\n* A\n  text\n** B\n   text\n* C\n')
    H.eq({ 0, 1, 1, 2, 2, 0 }, vim.tbl_map(vim.fn.foldlevel, { 1, 2, 3, 4, 5, 6 }))
    close()
  end)

  it('insert: a task and its END below the cursor line, ready for the title', function()
    local buf = open('* Entry\n  text\n  more\n')
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    inlinetask.insert()
    H.eq({ '* Entry', '  text', '*************** ', '*************** END', '  more' },
      vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    H.eq({ 3, 16 }, vim.api.nvim_win_get_cursor(0))
    vim.cmd('stopinsert')
    close()
  end)

  it('inserts the configured default state', function()
    open('* Entry\n')
    local config = require('orgmode.config')
    config.org_inlinetask_default_state = 'TODO'
    inlinetask.insert()
    config.org_inlinetask_default_state = false
    H.eq('*************** TODO ', vim.fn.getline(2))
    vim.cmd('stopinsert')
    close()
  end)

  it('insert inside a task goes after its END', function()
    local buf = open(text)
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    inlinetask.insert()
    H.eq({ '*************** END', '*************** ', '*************** END', '  after the task' },
      vim.api.nvim_buf_get_lines(buf, 4, 8, false))
    vim.cmd('stopinsert')
    close()
  end)

  it('commands in the text after a task act on the entry, not on END', function()
    open(text)
    local file = require('orgmode').files:get_current_file()
    H.eq('Entry', file:get_closest_headline({ 6, 0 }):get_title())
    H.eq('Entry', file:get_closest_headline({ 8, 0 }):get_title())
    H.eq('Call', file:get_closest_headline({ 4, 0 }):get_title())
    H.eq('Call', file:get_closest_headline({ 5, 0 }):get_title())
    H.eq('Lone task', file:get_closest_headline({ 7, 0 }):get_title())
    H.eq('Child', file:get_closest_headline({ 10, 0 }):get_title())
    close()
  end)

  it('the tree side agrees: not children, not entries, skipped by heading motion', function()
    open(text)
    local file = require('orgmode').files:get_current_file()
    local entry = file:get_closest_headline({ 1, 0 })
    H.eq({ 'Child' }, vim.tbl_map(function(h) return h:get_title() end, entry:get_child_headlines()))
    H.eq(true, file:get_closest_headline({ 3, 0 }):is_inline_task())
    H.eq(false, entry:is_inline_task())
    -- END is not an entry; the tasks themselves are (they have TODO states and dates)
    H.eq({ 'Entry', 'Call', 'Lone task', 'Child', 'Next' },
      vim.tbl_map(function(h) return h:get_title() end, file:get_headlines()))
    vim.cmd('normal! zR')
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    require('orgmode').action('org_mappings.next_visible_heading')
    H.eq(9, vim.fn.line('.'))
    require('orgmode').action('org_mappings.previous_visible_heading')
    H.eq(1, vim.fn.line('.'))
    close()
  end)

  it('an entry whose only sub-headings are inline tasks has no children', function()
    open('* Entry\n*************** TODO Call\n*************** END\n* Next\n')
    local file = require('orgmode').files:get_current_file()
    H.eq(false, file:get_closest_headline({ 1, 0 }):has_child_headlines())
    close()
  end)

  it('promote and demote move both task delimiters, respecting the minimum level', function()
    local buf = open(text)
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    require('orgmode').action('org_mappings.do_demote')
    H.eq('**************** TODO Call', vim.fn.getline(3))
    H.eq('**************** END', vim.fn.getline(5))
    require('orgmode').action('org_mappings.do_promote')
    require('orgmode').action('org_mappings.do_promote')
    H.eq('*************** END', vim.fn.getline(5))
    H.eq('*************** TODO Call', vim.api.nvim_buf_get_lines(buf, 2, 3, false)[1])
    close()
  end)

  it('with inline tasks off they are ordinary headings', function()
    local outline = require('orgmode.files.outline')
    structure.setup({ inline_tasks = false })
    H.eq(15, outline.level('*************** TODO x'))
    H.eq({}, inlinetask.regions(lines_of(text)))
    structure.setup({ inline_tasks = true })
    H.eq(nil, outline.level('*************** TODO x'))
  end)
end)

describe('heading bullets', function()
  local bullets = require('orgmode.org.structure.bullets')

  it('draws the last star as the bullet of its level and the others as spaces', function()
    H.eq({ [1] = '◉', [3] = ' ○', [4] = '  ✸', [5] = '   ✿', [6] = '    ◉' },
      bullets.bullets({ '* One', 'text', '** Two', '*** Three', '**** Four', '***** Five', '*not a heading', ' * list item' }))
    H.eq({ [1] = '-', [2] = ' +', [3] = '  -' }, bullets.bullets({ '* A', '** B', '*** C' }, { '-', '+' }))
    H.eq({}, bullets.bullets({ '* A' }, {}))
  end)

  it('leaves inline tasks as they are', function()
    H.eq({ [1] = '◉' }, bullets.bullets({ '* One', '*************** Task', '*************** END' }))
  end)

  it('is shown in org buffers, follows edits and can be switched off', function()
    local buf = open(tree)
    H.eq(true, bullets.is_enabled(buf))
    H.eq('◉', bullets.shown(buf)[1])
    H.eq(' ○', bullets.shown(buf)[3])
    H.eq(nil, bullets.shown(buf)[2])
    local before = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    vim.api.nvim_buf_set_lines(buf, 1, 1, false, { '*** New' })
    vim.wait(200, function() return bullets.shown(buf)[2] ~= nil end, 10)
    H.eq('  ✸', bullets.shown(buf)[2])
    H.eq(' ○', bullets.shown(buf)[4])
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, {})
    H.eq(before, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    require('orgmode.org.structure').toggle_bullets()
    H.eq({}, bullets.shown(buf))
    require('orgmode.org.structure').toggle_bullets()
    H.eq('◉', bullets.shown(buf)[1])
    vim.cmd('silent! undo | silent! undo')
    close()
  end)

  it('coalesces same-size replacements without displacing adjacent bullets', function()
    local buf = open('* A\n** B\n*** C\n* D\n')
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { 'text' })
    vim.api.nvim_buf_set_lines(buf, 2, 3, false, { '** Changed' })
    vim.wait(200, function() return bullets.shown(buf)[3] == ' ○' end, 10)
    H.eq({ [2] = ' ○', [3] = ' ○', [4] = '◉' }, bullets.shown(buf))
    local ns = vim.api.nvim_get_namespaces().orgplus_bullets
    H.eq(3, #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}))
    close()
  end)

  it('setup turns them off or sets the characters', function()
    local structure = require('orgmode.org.structure')
    local saved = vim.deepcopy(bullets.config)
    structure.setup({ bullets = false })
    local buf = open(tree)
    H.eq(false, bullets.is_enabled(buf))
    close()
    structure.setup({ bullets = { '>' } })
    buf = open(tree)
    H.eq(' >', bullets.shown(buf)[3])
    close()
    bullets.config = saved
  end)
end)

describe('line breaking', function()
  it('breaks between words with the continuation indented, when asked', function()
    local structure = require('orgmode.org.structure')
    local saved = structure.linebreak
    structure.setup({ linebreak = true })
    open(tree)
    H.eq({ true, true }, { vim.wo.linebreak, vim.wo.breakindent })
    close()
    structure.linebreak = saved
  end)
end)

describe('jumping from the agenda', function()
  it('opens the folds of the entry', function()
    local path = H.tmp_org('* Before\n* Trip\n  SCHEDULED: <2030-03-05 Tue 09:00>\n  body\n** Flight\n   details\n*** Seat\n    12A\n* After\n')
    local org = require('orgmode')
    org.files:load(true):wait(20000)
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    vim.cmd('normal! zM')
    H.eq(3, vim.fn.foldclosedend(2) - 1 > 0 and 3 or 0)
    require('orgmode.api.agenda').agenda({ span = 'week', from = '2030-03-04', org_agenda_files = { path } })
    vim.wait(5000, function() return vim.bo.filetype == 'orgagenda' end, 20)
    H.ok(vim.fn.search('Trip', 'w') > 0, 'entry not in the agenda')
    org.agenda:switch_to_item()
    H.eq('org', vim.bo.filetype)
    H.eq(2, vim.fn.line('.'))
    for line = 2, 8 do
      H.eq(-1, vim.fn.foldclosed(line), 'line ' .. line .. ' is still folded')
    end
    vim.cmd('silent! %bwipeout!')
    org.files:load(true):wait(20000)
  end)
end)

describe('structure: narrow to block or element', function()
  local doc = table.concat({
    '* Entry',                         -- 1
    'First paragraph, line one.',      -- 2
    'First paragraph, line two.',      -- 3
    '',                                -- 4
    '#+begin_src lua',                 -- 5
    'local x = 1',                     -- 6
    '',                                -- 7
    'print(x)',                        -- 8
    '#+end_src',                       -- 9
    'Text right after the block.',     -- 10
    '',                                -- 11
    '| a | b |',                       -- 12
    '| 1 | 2 |',                       -- 13
    '#+TBLFM: $2=$1*2',                -- 14
    '',                                -- 15
    '- item one',                      -- 16
    '  continued',                     -- 17
    '  - nested',                      -- 18
    '',                                -- 19
    '  still item one',                -- 20
    '- item two',                      -- 21
    '',                                -- 22
    ':LOGBOOK:',                       -- 23
    '- note',                          -- 24
    ':END:',                           -- 25
    '* Next entry',                    -- 26
    'Its paragraph.',                  -- 27
  }, '\n')
  local lines = vim.split(doc, '\n')

  local function range(row)
    return { narrow.element_range(lines, row) }
  end

  it('a block with its marker lines, from any line in it', function()
    for _, row in ipairs({ 5, 6, 7, 8, 9 }) do
      H.eq({ 5, 9, 'block' }, range(row))
    end
  end)

  it('a paragraph ends at an empty line, a block or a heading', function()
    H.eq({ 2, 3, 'paragraph' }, range(2))
    H.eq({ 2, 3, 'paragraph' }, range(3))
    H.eq({ 10, 10, 'paragraph' }, range(10))
    H.eq({ 27, 27, 'paragraph' }, range(27))
  end)

  it('a table with its formulas', function()
    H.eq({ 12, 14, 'table' }, range(12))
    H.eq({ 12, 14, 'table' }, range(13))
  end)

  it('a whole list, with nested items and text after an empty line', function()
    for _, row in ipairs({ 16, 17, 18, 20, 21 }) do
      H.eq({ 16, 21, 'list' }, range(row))
    end
  end)

  it('a drawer', function()
    H.eq({ 23, 25, 'drawer' }, range(23))
    H.eq({ 23, 25, 'drawer' }, range(24))
    H.eq({ 23, 25, 'drawer' }, range(25))
  end)

  it('nothing on a heading or an empty line between elements', function()
    H.eq({}, range(1))
    H.eq({}, range(4))
    H.eq({}, range(11))
    H.eq({}, range(99))
  end)

  it('narrows the buffer, and the same key widens', function()
    local buf = open(doc)
    vim.api.nvim_win_set_cursor(0, { 6, 0 })
    narrow.toggle_element()
    H.eq({ 5, 9 }, { narrow.range(buf) })
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    vim.api.nvim_exec_autocmds('CursorMoved', { buffer = buf })
    H.eq(5, vim.fn.line('.'))
    narrow.toggle_element()
    H.eq(false, narrow.is_narrowed(buf))
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    narrow.toggle_element()
    H.eq(false, narrow.is_narrowed(buf))
    H.ok(vim.fn.maparg('<Leader>osN', 'n') ~= '')
    close()
  end)
end)
