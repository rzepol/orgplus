-- Copy, cut and paste of subtrees: the pasted tree takes the level of the
-- place it lands in, as in Emacs.
local H = require('helpers')
local outline = require('orgmode.files.outline')
local subtree = require('orgmode.org.structure.subtree')

local function lines_of(text)
  local lines = vim.split(text, '\n', { plain = true })
  if lines[#lines] == '' then
    table.remove(lines)
  end
  return lines
end

local doc = table.concat({
  '#+TITLE: Paste',
  'Text before the first heading.',
  '* Projects                                                          :work:',
  '  Intro.',
  '** TODO Alpha                                                    :a:b:',
  '   Alpha body.',
  '*** Alpha one',
  '    Deep text.',
  '*** Alpha two',
  '',
  '** Beta',
  '   Beta body.',
  '',
  '* Home',
  '** Garden                                                         :out:',
  '   - a list',
  '* Last',
  '',
}, '\n')

local modes = { before = 'nil', after = "'(4)", child = "'(16)" }

--- Copy COUNT subtrees at FROM and paste at TO in both editors.
local function compare(text, from, count, to, mode)
  local lines = lines_of(text)
  local first, last = subtree.range(lines, from, count)
  local tree = {}
  vim.list_extend(tree, lines, first, last)
  local result = subtree.paste(lines, to, tree, mode)
  local emacs = H.emacs({ H.tmp_org(text), '--eval', ('(oracle-paste %d %d %d %s)'):format(from, count, to, modes[mode]) })
  H.eq(emacs, table.concat(result, '\n') .. '\n', ('copy %d x%d, paste %s at %d'):format(from, count, mode, to))
  return result
end

describe('structure: subtree range', function()
  local lines = lines_of(doc)

  it('from any line of the entry, with its children and trailing blank lines', function()
    H.eq({ 5, 10 }, { subtree.range(lines, 5, 1) })
    H.eq({ 5, 10 }, { subtree.range(lines, 6, 1) })
    H.eq({ 7, 8 }, { subtree.range(lines, 8, 1) })
    H.eq({ 3, 13 }, { subtree.range(lines, 4, 1) })
  end)

  it('a count takes the following entries of the same level', function()
    H.eq({ 5, 13 }, { subtree.range(lines, 5, 2) })
    H.eq({ 7, 10 }, { subtree.range(lines, 7, 2) })
  end)

  it('a count stops at the end of the parent', function()
    H.eq({ 5, 13 }, { subtree.range(lines, 5, 5) })
    H.eq({ 15, 16 }, { subtree.range(lines, 15, 3) })
  end)

  it('nothing before the first heading', function()
    H.eq({}, { subtree.range(lines, 2, 1) })
  end)
end)

describe('structure: is_subtree', function()
  it('one tree, several trees of one level, leading blank lines', function()
    H.eq(true, subtree.is_subtree({ '** A', 'text', '*** B' }))
    H.eq(true, subtree.is_subtree({ '** A', '** B' }))
    H.eq(true, subtree.is_subtree({ '', '** A' }))
  end)

  it('not when it starts with text or holds a shallower heading', function()
    H.eq(false, subtree.is_subtree({ 'text', '* A' }))
    H.eq(false, subtree.is_subtree({ '** A', '* B' }))
    H.eq(false, subtree.is_subtree({ 'just text' }))
    H.eq(false, subtree.is_subtree({}))
  end)
end)

describe('structure: paste compared with Emacs', function()
  it('before a heading: the level of that heading', function()
    local result = compare(doc, 15, 1, 5, 'before') -- Garden (2) before Alpha (2)
    H.eq('** Garden                                                         :out:', result[5])
    compare(doc, 15, 1, 7, 'before') -- level 2 to level 3: demoted, tags realigned
    compare(doc, 7, 1, 3, 'before') -- level 3 to level 1: promoted
    compare(doc, 5, 1, 17, 'before') -- a tree with children, to level 1
  end)

  it('after the subtree of the entry, as its sibling', function()
    compare(doc, 15, 1, 5, 'after')
    compare(doc, 15, 1, 6, 'after') -- from the body of the entry
    compare(doc, 7, 1, 3, 'after') -- behind a level 1 tree
    compare(doc, 5, 1, 17, 'after') -- at the end of the file
    compare(doc, 3, 1, 9, 'after') -- a whole level 1 tree, to level 3
  end)

  it('as a child of the entry', function()
    compare(doc, 15, 1, 14, 'child') -- Home has a child already
    compare(doc, 15, 1, 17, 'child') -- Last has none, end of file
    compare(doc, 14, 1, 11, 'child') -- a tree with children under Beta
    compare(doc, 9, 1, 5, 'child') -- Alpha: before its first child
  end)

  it('several subtrees at once', function()
    compare(doc, 7, 2, 14, 'after')
    compare(doc, 5, 2, 17, 'child')
  end)

  it('tags are realigned when the level changes, a long title pushes them out', function()
    local text = table.concat({
      '* A',
      '** A heading that is long enough to reach the tags column by itself, nearly :tag:',
      '*** Short :x:y:',
      '* B',
      '',
    }, '\n')
    compare(text, 2, 1, 4, 'before')
    compare(text, 2, 1, 4, 'child')
  end)

  it('inline tasks inside the tree keep their stars', function()
    local text = table.concat({
      '* A',
      '** Child',
      '*************** TODO Inline',
      '*************** END',
      '   after the task',
      '* B',
      '** B child',
      '*** B grandchild',
      '',
    }, '\n')
    local result = subtree.paste(lines_of(text), 8, { '** Child', '*************** TODO Inline', '*************** END' }, 'child')
    H.eq('**** Child', result[9])
    H.eq('*************** TODO Inline', result[10])
  end)

  it('a file without a final newline', function()
    compare('* A\n** B\n* C', 2, 1, 3, 'after')
  end)
end)

describe('structure: paste target', function()
  local lines = lines_of(doc)

  it('before the first heading: in front of it, at its level', function()
    H.eq({ 3, 1 }, { subtree.target(lines, 1, 'before') })
    H.eq({ 3, 1 }, { subtree.target(lines, 2, 'after') })
  end)

  it('in a file without headings: at the end, level 1', function()
    H.eq({ 3, 1 }, { subtree.target({ 'a', 'b' }, 1, 'after') })
  end)

  it('body text follows the level with org_adapt_indentation', function()
    H.eq({ '*** A', '    body', '', '**** B' }, subtree.at_level({ '* A', '  body', '', '** B' }, 3, { indent = true }))
    H.eq({ '* A', 'body', '** B' }, subtree.at_level({ '*** A', '  body', '**** B' }, 1, { indent = true }))
    H.eq({ '*** A', '  body' }, subtree.at_level({ '* A', '  body' }, 3))
  end)
end)

describe('structure: subtree commands in a buffer', function()
  local function open(text)
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
  end
  local function buffer()
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
  end

  it('copy then paste after: a sibling at the level of the entry', function()
    open('* A\n** A1\n   text\n* B\n** B1\n')
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    subtree.copy()
    H.eq({ '** A1', '   text' }, vim.fn.getreg('"', 1, true))
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    subtree.put('after')
    H.eq({ '* A', '** A1', '   text', '* B', '** B1', '* A1', '   text' }, buffer())
    H.eq(6, vim.fn.line('.'))
    vim.cmd('bwipeout!')
  end)

  it('cut removes the tree; paste as child puts it back one level down', function()
    open('* A\n** A1\n   text\n* B\n')
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    subtree.cut()
    H.eq({ '* A', '* B' }, buffer())
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    subtree.put('child')
    H.eq({ '* A', '* B', '** A1', '   text' }, buffer())
    vim.cmd('bwipeout!')
  end)

  it('paste before', function()
    open('* A\n** A1\n* B\n')
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    subtree.copy()
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    subtree.put('before')
    H.eq({ '* A', '** B', '** A1', '* B' }, buffer())
    H.eq(2, vim.fn.line('.'))
    vim.cmd('bwipeout!')
  end)

  it('a register that holds no subtree is refused', function()
    open('* A\n* B\n')
    vim.fn.setreg('"', { 'some text' }, 'l')
    subtree.put('after')
    H.eq({ '* A', '* B' }, buffer())
    vim.cmd('bwipeout!')
  end)

  it('the keys are mapped', function()
    open('* A\n** A1\n* B\n')
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    local prefix = vim.g.mapleader or '\\'
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(prefix .. 'osd', true, false, true), 'x', false)
    H.eq({ '* A', '* B' }, buffer())
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(prefix .. 'osp', true, false, true), 'x', false)
    H.eq({ '* A', '* B', '* A1' }, buffer())
    vim.cmd('bwipeout!')
  end)
end)

describe('structure: outline', function()
  it('headings need a space after the stars; inline tasks are not outline headings', function()
    H.eq(2, outline.level('** A'))
    H.eq(nil, outline.level('**bold**'))
    H.eq(nil, outline.level(' * item'))
    H.eq(nil, outline.level('*************** TODO inline'))
    H.eq(true, outline.is_inline('*************** TODO inline'))
    H.eq(14, outline.level('************** deep'))
  end)

  it('parts of a heading', function()
    local set = { TODO = true, DONE = true }
    H.eq({ 'Write report', 'TODO', 'A', ':work:' }, { outline.parts('** TODO [#A] Write report   :work:', set) })
    H.eq({ 'Plain' }, { outline.parts('* Plain', set) })
    H.eq({ 'TODO list of things' }, { outline.parts('* TODO list of things', {}) })
  end)
end)
