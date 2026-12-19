-- Table structure: rows, columns, rules, sorting, conversion. The results
-- are compared with Emacs cell by cell (the two align numbers differently).
local H = require('helpers')
local tables = require('orgmode.org.structure.table')

local function lines_of(text)
  local out = vim.split(text, '\n')
  if out[#out] == '' then
    table.remove(out)
  end
  return out
end

local doc = table.concat({
  '| Name  | Qty | When             |',
  '|-------+-----+------------------|',
  '| pears |  12 | <2030-03-05 Tue> |',
  '| Apple |   3 | <2030-03-04 Mon> |',
  '| fig   | 100 | <2030-03-06 Wed> |',
  '|-------+-----+------------------|',
  '| Total | 115 |                  |',
  '',
}, '\n')

--- Run OPERATION with the cursor on line R, in column C of the table, here
--- and in Emacs; both must give the same cells and the same cursor cell.
local function both(text, r, c, operation, args, form)
  local lines = lines_of(text)
  local rows = tables.parse(lines)
  local new_rows, new_r, new_c = tables[operation](rows, r, c, unpack(args or {}))
  H.ok(new_rows, tostring(new_r))
  local col = tables.cell_col(lines[r], c)
  local emacs = H.emacs({ H.tmp_org(text), '--eval', ("(oracle-table %d %d '%s)"):format(r, col, form) })
  local body, er, ec = emacs:match('^(.*)POINT (%d+) (%d+)\n$')
  H.ok(body, emacs)
  H.eq(tables.parse(lines_of(body)), tables.parse(tables.render(new_rows)), operation .. ' cells')
  H.eq(tonumber(er), new_r, operation .. ' row of the cursor')
  -- After deleting a column Emacs counts the cell from the old columns
  if tonumber(ec) > 0 and operation ~= 'delete_column' then
    H.eq(tonumber(ec), new_c, operation .. ' column of the cursor')
  end
  return new_rows
end

describe('tables: reading and writing', function()
  it('reads rows, rules and the indentation', function()
    local rows, indent = tables.parse({ '  | a | b |', '  |---+---|', '  | 1 |   | x' , '  |c' })
    H.eq({ { 'a', 'b' }, 'hr', { '1', '', 'x' }, { 'c' } }, rows)
    H.eq('  ', indent)
  end)

  it('writes aligned lines with every row filled up', function()
    H.eq({ '  | a   | b |   |', '  |-----+---+---|', '  | 1   |   | x |', '  | ccc |   |   |' },
      tables.render({ { 'a', 'b' }, 'hr', { '1', '', 'x' }, { 'ccc' } }, '  '))
  end)

  it('aligns numbers to the right and follows the cookies, as Emacs does', function()
    local text = '| name | qty | c |\n|---+---+---|\n| <l> | <r> | <c> |\n| apples | 3 | x |\n| a | 12.5 | yyyyy |\n| long name here | n/a | z |\n\n| a | 1 |\n| b | 22 |\n| ccc | x |\n| d | |\n\n| <c8> | 0x1F | -3e5 |\n| ab | text | 50% |\n| abcd | more | words |\n'
    local emacs = H.emacs({ H.tmp_org(text), '--eval', "(progn (goto-char (point-min)) (while (re-search-forward \"^|\" nil t) (org-table-align) (goto-char (org-table-end))) (princ (buffer-string)))" })
    local ours = {}
    local block = {}
    for _, line in ipairs(vim.split(text, '\n')) do
      if line:match('^|') then
        table.insert(block, line)
      else
        if #block > 0 then
          vim.list_extend(ours, tables.render(tables.parse(block)))
          block = {}
        end
        table.insert(ours, line)
      end
    end
    H.eq(emacs, table.concat(ours, '\n'))
  end)

  it('gives the same lines as realigning does', function()
    local lines = lines_of(doc)
    H.eq(lines, tables.render(tables.parse(lines)))
  end)

  it('finds the table around a line', function()
    local lines = { 'text', '| a |', '|---|', '| b |', '', '| other |' }
    H.eq({ 2, 4 }, { tables.bounds(lines, 3) })
    H.eq({ 6, 6 }, { tables.bounds(lines, 6) })
    H.eq({}, { tables.bounds(lines, 1) })
  end)

  it('knows the column of a cursor position', function()
    local line = '| pears |  12 | <2030-03-05 Tue> |'
    H.eq({ 1, 1, 1, 2, 2, 3, 3 }, {
      tables.column_at(line, 0), tables.column_at(line, 2), tables.column_at(line, 7),
      tables.column_at(line, 8), tables.column_at(line, 12), tables.column_at(line, 14), tables.column_at(line, 20),
    })
    H.eq(2, tables.column_at('|-------+-----+----|', 9))
    H.eq({ 2, 10, 16 }, { tables.cell_col(line, 1), tables.cell_col(line, 2), tables.cell_col(line, 3) })
  end)
end)

describe('tables: columns (vs Emacs)', function()
  it('moves a column right and left', function()
    local rows = both(doc, 3, 1, 'move_column', { 1 }, '(org-table-move-column nil)')
    H.eq({ '12', 'pears', '<2030-03-05 Tue>' }, rows[3])
    both(doc, 3, 3, 'move_column', { -1 }, "(org-table-move-column 'left)")
    both(doc, 1, 2, 'move_column', { 1 }, '(org-table-move-column nil)')
  end)

  it('refuses to move a column past the edge', function()
    local rows = tables.parse(lines_of(doc))
    H.eq(nil, (tables.move_column(rows, 3, 1, -1)))
    H.eq(nil, (tables.move_column(rows, 3, 3, 1)))
  end)

  it('deletes a column', function()
    local rows = both(doc, 4, 2, 'delete_column', {}, '(org-table-delete-column)')
    H.eq({ 'Apple', '<2030-03-04 Mon>' }, rows[4])
    both(doc, 4, 3, 'delete_column', {}, '(org-table-delete-column)')
    both(doc, 4, 1, 'delete_column', {}, '(org-table-delete-column)')
  end)

  it('keeps the last column', function()
    local _, err = tables.delete_column({ { 'a' }, { 'b' } }, 1, 1)
    H.ok(err:find('only column', 1, true), err)
  end)

  it('inserts a column to the left', function()
    local rows = both(doc, 4, 2, 'insert_column', {}, '(org-table-insert-column)')
    H.eq({ 'Apple', '', '3', '<2030-03-04 Mon>' }, rows[4])
    both(doc, 1, 1, 'insert_column', {}, '(org-table-insert-column)')
  end)
end)

describe('tables: rows (vs Emacs)', function()
  it('moves a row up and down, also across a rule', function()
    local rows = both(doc, 4, 1, 'move_row', { -1 }, "(org-table-move-row 'up)")
    H.eq({ 'Apple', '3', '<2030-03-04 Mon>' }, rows[3])
    both(doc, 4, 2, 'move_row', { 1 }, '(org-table-move-row nil)')
    both(doc, 5, 1, 'move_row', { 1 }, '(org-table-move-row nil)')
    both(doc, 3, 1, 'move_row', { -1 }, "(org-table-move-row 'up)")
  end)

  it('refuses to move a row out of the table', function()
    local rows = tables.parse(lines_of(doc))
    H.eq(nil, (tables.move_row(rows, 1, 1, -1)))
    H.eq(nil, (tables.move_row(rows, 7, 1, 1)))
  end)

  it('deletes a row or a rule', function()
    local rows = both(doc, 4, 2, 'delete_row', {}, '(org-table-kill-row)')
    H.eq({ 'fig', '100', '<2030-03-06 Wed>' }, rows[4])
    both(doc, 2, 0, 'delete_row', {}, '(org-table-kill-row)')
    both(doc, 1, 1, 'delete_row', {}, '(org-table-kill-row)')
  end)

  it('inserts an empty row above', function()
    local rows = both(doc, 4, 2, 'insert_row', {}, '(org-table-insert-row)')
    H.eq({ '', '', '' }, rows[4])
    H.eq({ 'Apple', '3', '<2030-03-04 Mon>' }, rows[5])
    both(doc, 1, 1, 'insert_row', {}, '(org-table-insert-row)')
  end)

  it('inserts a rule below', function()
    local rows = both(doc, 4, 2, 'insert_hline', {}, '(org-table-insert-hline)')
    H.eq('hr', rows[5])
    both(doc, 7, 1, 'insert_hline', {}, '(org-table-insert-hline)')
  end)
end)

describe('tables: sorting (vs Emacs)', function()
  it('sorts the rows between the rules by the column of the cursor', function()
    local rows = both(doc, 3, 1, 'sort', { 'a' }, '(org-table-sort-lines nil ?a)')
    H.eq({ 'Apple', 'fig', 'pears' }, { rows[3][1], rows[4][1], rows[5][1] })
    H.eq({ 'Name', 'Qty', 'When' }, rows[1])
    H.eq({ 'Total', '115', '' }, rows[7])
    rows = both(doc, 4, 2, 'sort', { 'n' }, '(org-table-sort-lines nil ?n)')
    H.eq({ '3', '12', '100' }, { rows[3][2], rows[4][2], rows[5][2] })
    rows = both(doc, 5, 3, 'sort', { 't' }, '(org-table-sort-lines nil ?t)')
    H.eq({ 'Apple', 'pears', 'fig' }, { rows[3][1], rows[4][1], rows[5][1] })
  end)

  it('a capital letter reverses', function()
    both(doc, 3, 1, 'sort', { 'A' }, '(org-table-sort-lines nil ?A)')
    local rows = both(doc, 3, 2, 'sort', { 'N' }, '(org-table-sort-lines nil ?N)')
    H.eq({ '100', '12', '3' }, { rows[3][2], rows[4][2], rows[5][2] })
    both(doc, 3, 3, 'sort', { 'T' }, '(org-table-sort-lines nil ?T)')
  end)

  it('sorts a table without rules as a whole, numbers with signs and decimals', function()
    local plain = '| b | 2.5  |\n| a | -10  |\n| c | 1e2  |\n| d | 0.25 |\n'
    local rows = both(plain, 1, 2, 'sort', { 'n' }, '(org-table-sort-lines nil ?n)')
    H.eq({ 'a', 'd', 'b', 'c' }, { rows[1][1], rows[2][1], rows[3][1], rows[4][1] })
    both(plain, 2, 1, 'sort', { 'a' }, '(org-table-sort-lines nil ?a)')
  end)

  it('sorts clock times and durations', function()
    local plain = '| run  | 1:10:05 |\n| walk | 0:45    |\n| swim | 12:00   |\n'
    local rows = both(plain, 1, 2, 'sort', { 't' }, '(org-table-sort-lines nil ?t)')
    H.eq({ 'walk', 'run', 'swim' }, { rows[1][1], rows[2][1], rows[3][1] })
  end)

  it('refuses a rule and an unknown type', function()
    local rows = tables.parse(lines_of(doc))
    H.eq(nil, (tables.sort(rows, 2, 1, 'a')))
    H.eq(nil, (tables.sort(rows, 3, 1, 'q')))
  end)
end)

describe('tables: making one', function()
  local function convert(text)
    local emacs = H.emacs({ H.tmp_org(text), '--eval', "(progn (require 'org-table) (org-table-convert-region (point-min) (point-max)) (princ (buffer-string)))" })
    local ours = tables.from_text(lines_of(text))
    H.eq(tables.parse(lines_of(emacs)), tables.parse(tables.render(ours)), 'convert')
    return ours
  end

  it('from tabs, commas or blanks, as Emacs chooses (vs Emacs)', function()
    H.eq({ { 'a', 'b c', 'd' }, { '1', '2', '3' } }, convert('a\tb c\td\n1\t2\t3\n'))
    H.eq({ { 'a', 'b c', 'd' }, { '1', '2', '3' } }, convert('a, b c, d\n1, 2, 3\n'))
    H.eq({ { 'a', 'b', 'c' }, { '1', '2', '3' } }, convert('a b   c\n1 2 3\n'))
  end)

  it('an empty one has a rule below its first row', function()
    H.eq({ '|   |   |   |', '|---+---+---|', '|   |   |   |' }, tables.render(tables.empty(3, 2)))
  end)
end)

describe('tables: in the buffer', function()
  local function open(text, lnum, col)
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
    vim.api.nvim_win_set_cursor(0, { lnum, col })
  end
  local function buffer()
    return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n') .. '\n'
  end
  local structure = require('orgmode.org.structure')

  it('edits the table at the cursor, keeps the rest and follows the cell', function()
    open('* Heading\n  text\n  | a | b |\n  | 1 | 2 |\n  after\n', 4, 8)
    structure.table('move_column', -1)
    H.eq('* Heading\n  text\n  | b | a |\n  | 2 | 1 |\n  after\n', buffer())
    H.eq({ 4, 4 }, vim.api.nvim_win_get_cursor(0))
    structure.table('insert_row')
    H.eq('* Heading\n  text\n  | b | a |\n  |   |   |\n  | 2 | 1 |\n  after\n', buffer())
    H.eq({ 4, 4 }, vim.api.nvim_win_get_cursor(0))
    structure.table('move_row', 1)
    H.eq({ 5, 4 }, vim.api.nvim_win_get_cursor(0))
    structure.table('delete_row')
    structure.table('insert_hline')
    H.eq('* Heading\n  text\n  | b | a |\n  | 2 | 1 |\n  |---+---|\n  after\n', buffer())
    vim.cmd('bwipeout!')
  end)

  it('does nothing outside a table', function()
    local text = '* Heading\n  text\n  | a | b |\n'
    open(text, 2, 0)
    structure.table('delete_row')
    structure.table('move_column', 1)
    H.eq(text, buffer())
    H.eq(false, vim.bo.modified)
    vim.cmd('bwipeout!')
  end)

  it('the sort key sorts rows in a table and still sorts entries elsewhere', function()
    open('* P\n** Z\n| b | 2 |\n| a | 1 |\n** A\n', 3, 2)
    structure.sort('a')
    H.eq('* P\n** Z\n| a | 1 |\n| b | 2 |\n** A\n', buffer())
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    structure.sort('a')
    H.eq('* P\n** A\n** Z\n| a | 1 |\n| b | 2 |\n', buffer())
    vim.cmd('bwipeout!')
  end)

  it('makes a table from the selected lines', function()
    open('before\nname, qty\npears, 12\nafter\n', 2, 0)
    vim.cmd('normal! Vj')
    structure.create_table()
    H.eq('before\n| name  | qty |\n| pears |  12 |\nafter\n', buffer())
    vim.cmd('bwipeout!')
  end)

  it('makes an empty table of the size given, on an empty line or below text', function()
    open('before\n\nafter\n', 2, 0)
    structure.create_table('2x3')
    H.eq('before\n|   |   |\n|---+---|\n|   |   |\n|   |   |\nafter\n', buffer())
    H.eq({ 2, 2 }, vim.api.nvim_win_get_cursor(0))
    vim.cmd('bwipeout!')
    open('  some text\nafter\n', 1, 0)
    structure.create_table('1x1')
    H.eq('  some text\n  |   |\n  |---|\nafter\n', buffer())
    vim.cmd('bwipeout!')
  end)

  it('the keys are mapped in org buffers', function()
    open('| a | b |\n', 1, 2)
    for _, lhs in ipairs({ '<M-Left>', '<M-Right>', '<M-Up>', '<M-Down>', '<M-S-Left>', '<M-S-Right>', '<M-S-Up>', '<M-S-Down>' }) do
      H.ok(vim.fn.maparg(lhs, 'n') ~= '', lhs .. ' is not mapped')
    end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<M-Right>', true, false, true), 'mx', false)
    H.eq('| b | a |\n', buffer())
    vim.cmd('bwipeout!')
  end)
end)
