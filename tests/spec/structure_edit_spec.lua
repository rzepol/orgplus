-- Lines to list items and back; block templates. Compared with Emacs.
local H = require('helpers')
local lists = require('orgmode.org.structure.list')
local blocks = require('orgmode.org.structure.block')

local keywords = { todo = { 'TODO', 'NEXT', 'WAITING' }, done = { 'DONE', 'CANCELLED' } }

local function lines_of(text)
  local out = vim.split(text, '\n')
  if out[#out] == '' then
    table.remove(out)
  end
  return out
end

--- Toggle lines FIRST to LAST of TEXT here and in Emacs.
local function toggle_both(text, first, last)
  local lines = lines_of(text)
  local toggled = lists.toggled(vim.list_slice(lines, first, last), keywords)
  local ours = vim.list_extend(vim.list_extend(vim.list_slice(lines, 1, first - 1), toggled), vim.list_slice(lines, last + 1))
  local emacs = H.emacs({ H.tmp_org(text), '--eval', ("(oracle-lines %d %d '(org-toggle-item nil))"):format(first, last) })
  H.eq(lines_of(emacs), ours)
  return ours
end

describe('lines to list items and back (vs Emacs)', function()
  it('a line of text', function()
    toggle_both('intro\n  some text\nmore\n', 2, 2)
  end)
  it('an item, with a checkbox', function()
    local out = toggle_both('- one\n  - [ ] sub item\n    cont\n- two\n', 2, 2)
    H.eq('  [ ] sub item', out[2])
  end)
  it('a numbered item', function()
    toggle_both('1. one\n2. two\n', 1, 1)
  end)
  it('a + item and a 1) item', function()
    toggle_both('+ one\n', 1, 1)
    toggle_both('  3) three\n', 1, 1)
  end)
  it('a heading with a TODO keyword and tags', function()
    local out = toggle_both('* Top\n** TODO Sub thing :tag:\nbody\n', 2, 2)
    H.eq('- [ ] Sub thing', out[2])
  end)
  it('a done heading and a plain heading', function()
    toggle_both('* DONE Finished\n', 1, 1)
    toggle_both('* Just a title\n', 1, 1)
  end)
  it('several lines of text; blank lines stay', function()
    toggle_both('a\nb\n  c\n\nd\n', 1, 5)
  end)
  it('several items', function()
    toggle_both('- a\n- [X] b\n  more\n- c\n', 1, 4)
  end)
  it('the first line decides: among text, a line that is an item already is left', function()
    toggle_both('text\n- item\n', 1, 2)
  end)
  it('twice gives the lines back', function()
    local lines = { '  one', '', '  two' }
    H.eq(lines, lists.toggled(lists.toggled(lines)))
  end)
  it('blank lines only: nothing changes', function()
    H.eq({ '', '  ' }, lists.toggled({ '', '  ' }))
  end)
end)

describe('lines to list items: at the cursor', function()
  local function run(text, first, last)
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
    vim.api.nvim_win_set_cursor(0, { first, 0 })
    if last then
      vim.cmd(('normal! V%dG'):format(last))
    end
    lists.toggle_item()
    local out = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    local cursor = vim.api.nvim_win_get_cursor(0)
    vim.cmd('bwipeout!')
    return out, cursor
  end

  it('the line of the cursor', function()
    H.eq({ 'a', '- b', 'c' }, (run('a\nb\nc\n', 2)))
  end)
  it('the selected lines, and visual mode is left', function()
    local out = run('a\nb\nc\n', 1, 2)
    H.eq({ '- a', '- b', 'c' }, out)
    H.eq('n', vim.fn.mode())
  end)
  it('a heading uses the keywords of the configuration', function()
    H.eq({ '- [X] Done thing', '- [ ] Waiting thing' }, (run('* CANCELLED Done thing\n* WAITING Waiting thing\n', 1, 2)))
  end)
  it('the key is mapped in normal and visual mode', function()
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org('a\n')))
    local found = {}
    for _, mode in ipairs({ 'n', 'x' }) do
      for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, mode)) do
        if map.desc == 'org toggle item' or map.desc == 'org insert block' or map.desc == 'org add or remove checkbox' then
          found[mode .. map.desc] = true
        end
      end
    end
    vim.cmd('bwipeout!')
    H.eq(6, vim.tbl_count(found))
  end)
end)

describe('checkboxes on list items: adding and removing (vs Emacs)', function()
  --- Run the command on lines FIRST to LAST of TEXT in a buffer and in Emacs.
  local function both(text, first, last)
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
    vim.wait(100)
    vim.api.nvim_win_set_cursor(0, { first, 0 })
    if last > first then
      vim.cmd(('normal! V%dG'):format(last))
    end
    lists.toggle_checkbox_presence()
    local ours = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.cmd('bwipeout!')
    local emacs = H.emacs({ H.tmp_org(text), '--eval', ("(oracle-lines %d %d '(org-toggle-checkbox '(4)))"):format(first, last) })
    H.eq(lines_of(emacs), ours)
    return ours
  end

  it('an item without one gets it', function()
    both('- one\n- two\n', 1, 1)
  end)
  it('an item with one loses it, checked or not', function()
    both('- [X] one\n- two\n', 1, 1)
    both('- [ ] one\n', 1, 1)
    both('- [-] one\n', 1, 1)
  end)
  it('a numbered item and a description item', function()
    both('1. one\n', 1, 1)
    both('- term :: meaning\n', 1, 1)
  end)
  it('several items: the first decides, to add', function()
    local out = both('- one\n- [ ] two\n  - sub\n- three\n', 1, 4)
    H.eq('  - [ ] sub', out[3])
  end)
  it('several items: the first decides, to remove', function()
    both('- [ ] one\n- two\n- [X] three\n', 1, 3)
  end)
  it('the count on the item above follows', function()
    local out = both('- parent [1/2]\n  - [X] a\n  - [ ] b\n', 2, 2)
    H.eq('- parent [0/1]', out[1])
  end)
  it('the count on the heading follows', function()
    both('* Shopping [1/2]\n- [X] milk\n- [ ] eggs\n', 2, 2)
  end)
  it('ticking a box: items without a checkbox are not counted (vs Emacs)', function()
    local text = '* Shopping [0/0]\n- [ ] milk\n- plain item with [1] in it\n- [ ] eggs\n  - [ ] a box below\n  - no box\n'
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
    vim.wait(100)
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    require('orgmode').action('org_mappings.toggle_checkbox')
    local ours = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.cmd('bwipeout!')
    local emacs = H.emacs({ H.tmp_org(text), '--eval', "(oracle-lines 2 2 '(org-toggle-checkbox))" })
    H.eq(lines_of(emacs), ours)
    H.eq('* Shopping [1/2]', ours[1])
  end)
  local function tick(text, line)
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
    vim.wait(100)
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    require('orgmode').action('org_mappings.toggle_checkbox')
    local out = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.cmd('bwipeout!')
    return out
  end
  it('a heading without boxes of its own sums those of the headings below it', function()
    local out = tick('* Top [0/4]\ntext\n** A [0/2]\n- [ ] a\n  - [ ] nested\n- [ ] b\n** B [1/1]\n- [X] c\n*** Deep [0/1]\n- [ ] d\n* Other [0/0]\n', 4)
    H.eq('* Top [2/4]', out[1])
    H.eq('** A [1/2]', out[3])
    H.eq('** B [1/1]', out[7])
    H.eq('* Other [0/0]', out[11])
    out = tick('* Top [50%]\n** Mid [/]\n*** A [/]\n- [ ] a\n- [X] b\n', 4)
    H.eq({ '* Top [100%]', '** Mid [2/2]', '*** A [2/2]' }, { out[1], out[2], out[3] })
  end)
  it('counting again for the whole buffer, without ticking anything', function()
    local text = '* Top [0/9]\n** A [0/9]\n- [X] a\n- [ ] b\n** B [9%]\n- [X] c\n** No boxes [0/0]\n** Right [1/1]\n- [X] d\n* TODO Tasks [5/5]\n** DONE one\n** TODO two\n'
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
    vim.wait(100)
    vim.api.nvim_win_set_cursor(0, { 9, 0 })
    local changed = require('orgmode.org.structure').update_cookies()
    local out = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.cmd('bwipeout!')
    H.eq({ '* Top [3/4]', '** A [1/2]', '** B [100%]', '** No boxes [0/0]', '** Right [1/1]', '* TODO Tasks [1/2]' }, { out[1], out[2], out[5], out[7], out[8], out[10] })
    H.eq(4, changed)
    H.eq(#vim.split(text, '\n') - 1, #out)
  end)
  it('a heading with boxes of its own counts only those, unless told to count the tree', function()
    local out = tick('* Top [/]\n- [X] own\n** A [/]\n- [ ] a\n', 4)
    H.eq({ '* Top [1/1]', '** A [1/1]' }, { out[1], out[3] })
    out = tick('* Top [/]\n:PROPERTIES:\n:COOKIE_DATA: recursive\n:END:\n- [X] own\n  - [ ] inner\n** A [/]\n- [ ] a\n', 8)
    H.eq({ '* Top [2/3]', '** A [1/1]' }, { out[1], out[7] })
    local config = require('orgmode.config')
    config.org_checkbox_hierarchical_statistics = false
    out = tick('* Top [/]\n- [X] own\n** A [/]\n- [ ] a\n  - [ ] inner\n', 4)
    config.org_checkbox_hierarchical_statistics = true
    H.eq({ '* Top [2/3]', '** A [1/2]' }, { out[1], out[3] })
  end)
  it('a heading that counts its TODO entries is left alone', function()
    local out = tick('* Project [1/2]\n** DONE one\n** TODO two [/]\n- [ ] a\n', 4)
    H.eq({ '* Project [1/2]', '** TODO two [1/1]' }, { out[1], out[3] })
    out = tick('* Project [1/2]\n:PROPERTIES:\n:COOKIE_DATA: todo\n:END:\n** Plain [/]\n- [ ] a\n', 6)
    H.eq({ '* Project [1/2]', '** Plain [1/1]' }, { out[1], out[5] })
  end)
  it('lines of text among the items are left', function()
    H.eq({ '- [ ] a', '  more', '', '- [ ] b' }, lists.with_checkbox({ '- a', '  more', '', '- b' }))
  end)
  it('no item: nothing', function()
    H.eq(nil, lists.with_checkbox({ 'text', '' }))
  end)
  it('an item with no text', function()
    H.eq({ '- [ ]' }, lists.with_checkbox({ '-' }))
  end)
end)

describe('block templates', function()
  it('around lines, as Emacs writes it', function()
    local text = 'before\n  one\n  two\nafter\n'
    for _, kind in ipairs({ 'src', 'quote', 'example', 'export html', 'verse', 'center', 'comment' }) do
      local emacs = H.emacs({ H.tmp_org(text), '--eval', ('(oracle-lines 2 3 \'(org-insert-structure-template "%s"))'):format(kind) })
      local ours = { 'before' }
      vim.list_extend(ours, blocks.wrap(kind, { '  one', '  two' }, '  '))
      table.insert(ours, 'after')
      H.eq(lines_of(emacs), ours, kind)
    end
  end)

  it('empty: one line to write in', function()
    H.eq({ '#+begin_quote', '', '#+end_quote' }, blocks.wrap('quote', {}, ''))
    H.eq({ '  #+begin_src ', '  ', '  #+end_src' }, blocks.wrap('src', {}, '  '))
    H.eq({ '#+begin_export latex', '', '#+end_export' }, blocks.wrap('export latex', {}, ''))
  end)

  it('the keys of the prompt are those of Emacs', function()
    local emacs = H.emacs({ '--eval', "(progn (require 'org) (dolist (e org-structure-template-alist) (princ (format \"%s=%s\\n\" (car e) (cdr e)))))" })
    local expected = {}
    for line in emacs:gmatch('[^\n]+') do
      table.insert(expected, line)
    end
    table.sort(expected)
    local ours = vim.tbl_map(function(t) return t[1] .. '=' .. t[2] end, blocks.templates)
    table.sort(ours)
    H.eq(expected, ours)
  end)

  local function run(text, line, kind, last)
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    if last then
      vim.cmd(('normal! V%dG'):format(last))
    end
    blocks.insert(kind)
    local out = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    local cursor = vim.api.nvim_win_get_cursor(0)
    vim.cmd('stopinsert')
    vim.cmd('bwipeout!')
    return out, cursor
  end

  it('on an empty line the block takes its place; the cursor is inside', function()
    local out, cursor = run('before\n\nafter\n', 2, 'quote')
    H.eq({ 'before', '#+begin_quote', '', '#+end_quote', 'after' }, out)
    H.eq(3, cursor[1])
  end)

  it('a source block: the cursor goes to where the language is typed', function()
    local out, cursor = run('\n', 1, 'src')
    H.eq({ '#+begin_src ', '', '#+end_src' }, out)
    H.eq(1, cursor[1])
  end)

  it('on a line of text the block goes above it, indented alike', function()
    local out = run('before\n  text here\nafter\n', 2, 'example')
    H.eq({ 'before', '  #+begin_example', '  ', '  #+end_example', '  text here', 'after' }, out)
  end)

  it('around the selected lines', function()
    local out, cursor = run('a\nb\nc\nd\n', 2, 'quote', 3)
    H.eq({ 'a', '#+begin_quote', 'b', 'c', '#+end_quote', 'd' }, out)
    H.eq(2, cursor[1])
  end)

  it('the prompt: a key picks the block, another key does nothing', function()
    local saved = blocks._read_key
    blocks._read_key = function() return 'v' end
    local out = run('\n', 1, nil)
    H.eq({ '#+begin_verse', '', '#+end_verse' }, out)
    blocks._read_key = function() return 'z' end
    out = run('x\n', 1, nil)
    blocks._read_key = saved
    H.eq({ 'x' }, out)
  end)
end)

describe('new TODO heading (<prefix>iT) keeps the entry whole', function()
  local function run(lines, row)
    local path = H.tmp_org(table.concat(lines, '\n') .. '\n')
    vim.cmd('edit! ' .. path)
    vim.api.nvim_win_set_cursor(0, { row, 0 })
    require('orgmode').action('org_mappings.insert_todo_heading')
    vim.cmd('stopinsert')
    local out = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.cmd('bwipeout!')
    return out
  end
  local entry = {
    '* TODO Old task',
    'SCHEDULED: <2026-12-12 Sat>',
    ':PROPERTIES:',
    ':ID: abc',
    ':END:',
    'Body text',
    '',
    '** Child',
    '* TODO Following',
    'SCHEDULED: <2026-12-20 Sun>',
  }
  for _, row in ipairs({ 1, 2, 4, 6 }) do
    it('from line ' .. row .. ': planning, drawer and text stay with the old entry', function()
      local out = run(entry, row)
      H.eq({ unpack(entry, 1, 6) }, { unpack(out, 1, 6) })
      local new
      for i, line in ipairs(out) do
        if line:match('^%* %u+ $') then new = i end
      end
      H.ok(new and new > 6 and new < 10, 'new heading after the text, before the child: ' .. tostring(new))
      H.eq('** Child', out[new + 1] ~= '' and out[new + 1] or out[new + 2])
      H.eq('SCHEDULED: <2026-12-20 Sun>', out[#out])
    end)
  end
  it('an entry of one line gets the new heading right below', function()
    local out = run({ '* TODO One', '* TODO Two', 'SCHEDULED: <2026-12-20 Sun>' }, 1)
    H.eq('* TODO One', out[1])
    H.ok(out[#out - 2]:match('^%* %u+ $'), vim.inspect(out))
    H.eq({ '* TODO Two', 'SCHEDULED: <2026-12-20 Sun>' }, { out[#out - 1], out[#out] })
  end)
  it('the last entry of a file', function()
    local out = run({ '* TODO One', 'SCHEDULED: <2026-12-12 Sat>' }, 1)
    H.eq('SCHEDULED: <2026-12-12 Sat>', out[2])
    H.ok(out[#out]:match('^%* %u+ $'), vim.inspect(out))
  end)
end)
