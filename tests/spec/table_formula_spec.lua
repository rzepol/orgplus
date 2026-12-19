-- Table formulas (#+TBLFM:). Results are compared with Emacs cell by cell.
local H = require('helpers')
local tables = require('orgmode.org.structure.table')
local F = require('orgmode.org.structure.formula')

local function lines_of(text)
  local out = vim.split(text, '\n')
  if out[#out] == '' then
    table.remove(out)
  end
  return out
end

--- The table lines and the formula lines of TEXT.
local function split(text)
  local body, fm = {}, {}
  for _, line in ipairs(lines_of(text)) do
    table.insert(F.is_tblfm_line(line) and fm or body, line)
  end
  return body, fm
end

local function ours(text)
  local body, fm = split(text)
  local rows, problems = F.calculate(tables.parse(body), F.parse_tblfm(fm))
  return rows, problems
end

--- Recalculate TEXT here and in Emacs; the cells must be the same.
local function both(text)
  local rows = ours(text)
  local emacs = H.emacs({ H.tmp_org(text), '--eval', '(oracle-table-recalc)' })
  local body = split(emacs)
  H.eq(tables.parse(body), tables.parse(tables.render(rows)))
  return rows
end

local function value(expression, format)
  local flags = {}
  local rows = F.calculate({ { 'x' } }, F.parse_tblfm({ '#+TBLFM: @1$1=' .. expression .. (format and (';' .. format) or '') }))
  local _ = flags
  return rows[1][1]
end

local shop = table.concat({
  '| Item  | Qty | Price | Sum | Share |',
  '|-------+-----+-------+-----+-------|',
  '| pears |  12 |   1.5 |     |       |',
  '| apple |   3 |  0.25 |     |       |',
  '| fig   | 100 |     7 |     |       |',
  '| none  |     |     2 |     |       |',
  '|-------+-----+-------+-----+-------|',
  '| Total |     |       |     |       |',
}, '\n') .. '\n'

describe('table formulas: numbers as Calc writes them (vs Emacs)', function()
  local expressions = {
    'sin(30)', 'cos(60)', 'tan(45)', 'sin(180)', 'arcsin(1)', 'arccos(0)', 'arctan(1)', 'sin(1);R', 'arctan(1);R',
    'sinh(1)', 'cosh(1)', 'tanh(1)', 'rad(90)', 'deg(1)', 'log(8,2)', 'log(8)', 'log(2,10)', 'sign(-5)', 'sqr(4)',
    'hypot(3,4)', '5!', 'fact(5)', 'mod(8,3)', 'gcd(8,12)', 'lcm(8,12)', 'choose(5,2)', 'choose(3,4)',
    'vvar([1,2,3,4])', 'vsdev([1,2,3])', 'vpsdev([1,2,3])', 'vpvar([1,2,3])', 'vlen([1,2,3])',
    '[1,2]+[3,4]', '[1,2]*[3,4]', '2*[1,2]', '[1,2]/2', '[1,2]^2', '[1,2]+3', 'vsum([1,2,3]^2)',
    '1/3;p1', '10/3;p1', '100.0;f0', '1/3;p4', '2/3;f2', '1/3;s4', '4.1;f3', '2.0;s3', '1;f2',
    '2/3*4', '2*3/4', '-2^2', '2^-1', '2^0.5', '2^3^2', '7%3', '-7%3', '7.5%2', '1e10*1.5', '123456789.123+0',
    '12345678.9*1', '0.0001*1', '0.001*1', '0.01*1', '0.00001234*1', '1e20+0', '1/3e5', '0.1+0.2', '10/4', '10/5',
    '1.0*2', '2.50+0', '1e3', '1.5e-7*2', '123456789012*1.5', '99999999.5*1', '0.5-0.5', '3-3', 'round(2.5)',
    'round(-2.5)', 'round(3.14159, 2)', 'floor(-2.5)', 'ceil(2.1)', 'trunc(-2.7)', 'abs(-3)', 'abs(-3.5)',
    'max(1, 2.5)', 'min(3,2)', 'exp(1)', 'ln(10)', 'log10(1000)', 'log10(50)', 'sqrt(2.25)', 'sqrt(16)', 'sqrt(2)',
    '2 > 1', '1 == 2', '2 != 3', '2 >= 2 && 1 < 0', '0 || 3 > 2', 'if(1, 2, 3)', 'if(0, 2, 3.5)', '5 - -3',
    'vsum([1,2,3])', 'vmean([1,2])', 'vmean([2,4])', 'vmedian([3,1,2])', 'vmedian([4,1,2,3])', 'vcount([1,2,3])',
    'vprod([2,3])', 'vmax([1,5,2])', 'vmin([1.5,5,2])', '+3', '0.1*3', '1e6*1e7', '123456.789*1000',
    '0.000123456789*1', '4.0/2', '(1+2)*(3+4)', '2*(3+4)/7', '100/3', '1-2-3', '2*-3', '1/4/2', '8/2*2', '6%4*2',
    '10-2*3^2', '1/8', '-1/3', '1000000*1000000', '(1/3)*3', 'ln(2)*1000000', '2/3*100000000', '1/3*3',
    '99999999.99*1', '0.1*0.1', '1.23456789*1', '12345.6789012*1', '5e-324*0+0.00099999999999',
  }
  local text = {}
  for i, expression in ipairs(expressions) do
    text[i] = '| x |'
  end
  local formulas = {}
  for i, expression in ipairs(expressions) do
    formulas[i] = ('@%d$1=%s'):format(i, expression)
  end
  local document = table.concat(text, '\n') .. '\n#+TBLFM: ' .. table.concat(formulas, '::') .. '\n'
  local emacs
  local function emacs_rows()
    emacs = emacs or tables.parse((split(H.emacs({ H.tmp_org(document), '--eval', '(oracle-table-recalc)' }))))
    return emacs
  end
  local rows = ours(document)
  for i, expression in ipairs(expressions) do
    it(expression, function()
      H.eq(emacs_rows()[i][1], rows[i][1])
    end)
  end
end)

describe('table formulas: printf formats (vs Emacs)', function()
  it('%.2f, %.3f, %d, %s, %5.1f, %e', function()
    both('| 1 | 7 |   |   |   |   |   |   |\n#+TBLFM: $3=$1/$2;%.2f::$4=$1/$2;%.3f::$5=$2/2;%d::$6=$1/$2;%s::$7=$2/3;%5.1f::$8=$2*1000;%.2e\n')
  end)
end)

describe('table formulas: column formulas (vs Emacs)', function()
  it('a product per row; the header is left alone, empty counts as 0', function()
    local rows = both(shop .. '#+TBLFM: $4=$2*$3\n')
    H.eq('Sum', rows[1][4])
    H.eq('18.', rows[3][4])
    H.eq('0', rows[6][4])
  end)

  it('several columns, a later one using an earlier one', function()
    both(shop .. '#+TBLFM: $4=$2*$3::$5=$4/7;%.2f\n')
  end)

  it('the formulas run in the order of their left sides, not as written', function()
    both(shop .. '#+TBLFM: $5=$4*2::$4=$2+1\n')
  end)

  it('without a rule every row is computed', function()
    both('| 1 | 2 |   |\n| 3 | 4 |   |\n#+TBLFM: $3=$1+$2\n')
  end)

  it('$< $> and relative columns', function()
    both('| 1 | 2 | 3 |   |   |\n| 4 | 5 | 6 |   |   |\n#+TBLFM: $>=$<+$-1::$4=$-1*$-2+$>>>\n')
  end)

  it('@# and $#', function()
    both('| a |   |   |\n| b |   |   |\n| c |   |   |\n#+TBLFM: $2=@#*10::$3=$#+@#\n')
  end)

  it('the row above', function()
    both('| n | 0 |\n|---+-----|\n| 1 | 1 |\n| 2 |   |\n| 3 |   |\n| 4 |   |\n#+TBLFM: $2=@-1+$1\n')
  end)

  it('a range along the row', function()
    both('| 1 | 2 | 3 |   |   |\n| 4 |   | 6 |   |   |\n#+TBLFM: $4=vsum($1..$3)::$5=vmean($1..$3)\n')
  end)

  it('the N flag takes text as 0', function()
    both('| a | 2 |   |\n| 3x | 4 |   |\n| 5 | q |   |\n#+TBLFM: $3=$1+$2;N\n')
  end)
end)

describe('table formulas: field formulas (vs Emacs)', function()
  it('sums and means between the rules', function()
    local rows = both(shop .. '#+TBLFM: $4=$2*$3::@>$2=vsum(@I..@II)::@>$3=vmean(@I..@II);%.3f::@>$4=vsum(@I..@II)\n')
    H.eq('115', rows[8][2])
    H.eq('718.75', rows[8][4])
  end)

  it('a field formula wins over the column formula', function()
    both(shop .. '#+TBLFM: $4=$2*$3::@3$4=99\n')
  end)

  it('column formulas run before field formulas', function()
    both(shop .. '#+TBLFM: @>$4=vsum(@I..@II)::$4=$2*$3::$5=$4+@>$4;%.2f\n')
  end)

  it('fixed fields and a rectangle', function()
    both('| 1 | 2 |   |\n| 3 | 4 |   |\n| 5 | 6 |   |\n#+TBLFM: @1$3=@2$1+@3$2::@2$3=vsum(@1$1..@3$2)::@3$3=vmax(@1$1..@2$2)-vmin(@1..@3)\n')
  end)

  it('@< @> @>> and $> on the left', function()
    both('| 1 | 2 |   |\n| 3 | 4 |   |\n| 5 | 6 |   |\n#+TBLFM: @<$>=@>$1::@>>$>=@<$1+@>$2::@>$>=vcount(@<$1..@>$2)\n')
  end)

  it('a whole row', function()
    both('| 1 | 2 | 3 |\n| 4 | 5 | 6 |\n|   |   |   |\n#+TBLFM: @3=vsum(@1..@2)\n')
  end)

  it('a range on the left', function()
    both('| 1 | 2 |   |   |\n| 3 | 4 |   |   |\n| 5 | 6 |   |   |\n#+TBLFM: @1$3..@2$4=$1*$2+@#\n')
  end)

  it('three rules', function()
    both(table.concat({
      '| h |   |', '|---+---|', '| 1 |   |', '| 2 |   |', '|---+---|', '| 10 |   |', '| 20 |   |', '|---+---|', '| s |   |',
      '#+TBLFM: @>$2=vsum(@II$1..@III$1)::@2$2=vsum(@I$1..@II$1)::@4$2=vsum(@I$1..@III$1)', '',
    }, '\n'))
  end)

  it('empty fields are left out of a range', function()
    both('| 1 |\n|   |\n| 3 |\n|   |\n#+TBLFM: @>$1=vcount(@1..@3)+vmean(@1..@3)\n')
  end)
end)

describe('table formulas: durations (vs Emacs)', function()
  it('T, U and t', function()
    both(table.concat({
      '| Task | Time    | b | c | d |',
      '|------+---------+---+---+---|',
      '| a    | 1:30    |   |   |   |',
      '| b    | 0:45:30 |   |   |   |',
      '| c    | 2:00    |   |   |   |',
      '|------+---------+---+---+---|',
      '|      |         |   |   |   |',
      '#+TBLFM: @>$2=vsum(@I..@II);T::@>$3=vsum(@I$2..@II$2);U::@>$4=vsum(@I$2..@II$2);t::@>$5=vmean(@I$2..@II$2);T::$5=$2*2;T::@3$3=$2;U::@4$4=@-1$2+@+1$2;t',
      '',
    }, '\n'))
  end)
end)

describe('table formulas: what cannot be worked out', function()
  it('text in a field gives #ERROR and a message that names the field', function()
    local rows, problems = ours('| abc | 2 |   |\n#+TBLFM: $3=$1+$2\n')
    H.eq('#ERROR', rows[1][3])
    H.eq(1, #problems)
    H.ok(problems[1]:find('@1$3', 1, true) and problems[1]:find('abc', 1, true), problems[1])
  end)

  it('division by zero, an unknown function, a broken formula', function()
    H.eq('#ERROR', value('1/0'))
    H.eq('#ERROR', value('frobnicate(2)'))
    H.eq('#ERROR', value('2+'))
    H.eq('#ERROR', value('(2+3'))
    H.eq('#ERROR', value('2 3'))
  end)

  it('a reference outside the table', function()
    local rows, problems = ours('| 1 |   |\n#+TBLFM: $2=$7+@9$1\n')
    H.eq('#ERROR', rows[1][2])
    H.ok(problems[1]:find('out of range', 1, true), problems[1])
  end)

  it('a left side that cannot be read is reported and the rest still runs', function()
    local rows, problems = ours('| 1 |   |\n#+TBLFM: bogus=1::$2=$1+1\n')
    H.eq('2', rows[1][2])
    H.eq(1, #problems)
  end)

  it('one failing field does not stop the others', function()
    local rows = ours('| 1 |   |\n| x |   |\n| 3 |   |\n#+TBLFM: $2=$1*2\n')
    H.eq({ '2', '#ERROR', '6' }, { rows[1][2], rows[2][2], rows[3][2] })
  end)

  it('the table given is not changed', function()
    local rows = tables.parse({ '| 1 |   |' })
    F.calculate(rows, F.parse_tblfm({ '#+TBLFM: $2=$1+1' }))
    H.eq({ { '1', '' } }, rows)
  end)
end)

describe('table formulas: the #+TBLFM: line', function()
  it('formulas, formats, several lines, case', function()
    local formulas = F.parse_tblfm({ '#+TBLFM: $3=$1+$2;%.2f::@2$1 = 5', '  #+tblfm: $4=vsum($1..$3);N' })
    H.eq({ '$3', '@2$1', '$4' }, vim.tbl_map(function(f) return f.lhs end, formulas))
    H.eq({ '$1+$2', '5', 'vsum($1..$3)' }, vim.tbl_map(function(f) return f.rhs end, formulas))
    H.eq({ '%.2f', 'N' }, { formulas[1].format, formulas[3].format })
    H.eq(nil, formulas[2].format)
  end)

  it('other lines give nothing', function()
    H.eq({}, F.parse_tblfm({ '| a |', '#+TBLFMX: $1=1', 'text' }))
  end)

  it('a comparison with == is not taken for the left side', function()
    local formulas = F.parse_tblfm({ '#+TBLFM: $2=if($1==1, 5, 6)' })
    H.eq('$2', formulas[1].lhs)
    H.eq('if($1==1, 5, 6)', formulas[1].rhs)
  end)
end)

describe('table formulas: references follow rows and columns (vs Emacs)', function()
  local doc = table.concat({
    '| a | b | c | d |',
    '|---+---+---+---|',
    '| 1 | 2 | 3 | 4 |',
    '| 5 | 6 | 7 | 8 |',
    '| 9 | 1 | 2 | 3 |',
    '#+TBLFM: $4=$1+$2*$3::@2$3=@3$2+@4$1::@4$2=vsum(@2$1..@3$1)::$3=$-1+@-1$1',
    '',
  }, '\n')

  local function fm(text)
    for _, line in ipairs(lines_of(text)) do
      if F.is_tblfm_line(line) then
        return line
      end
    end
    return nil
  end

  --- Run the table command with the cursor on LINE, in column C, here and
  --- in Emacs; the formula lines must be the same.
  local function check(line, c, operation, args, form)
    local lines = lines_of(doc)
    local col = tables.cell_col(lines[line], c)
    local emacs = H.emacs({ H.tmp_org(doc), '--eval', ("(oracle-table %d %d '%s)"):format(line, col, form) })
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(doc)))
    vim.api.nvim_win_set_cursor(0, { line, col })
    tables.edit(operation, unpack(args or {}))
    local result = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
    vim.cmd('bwipeout!')
    H.eq(fm(emacs), fm(result), operation)
    return fm(result)
  end

  it('deleting a column: its references are marked and its own formula goes', function()
    local line = check(3, 2, 'delete_column', nil, '(org-table-delete-column)')
    H.ok(line:find('$INVALID', 1, true), line)
    H.ok(not line:find('vsum', 1, true), line)
  end)
  it('inserting a column', function()
    check(3, 2, 'insert_column', nil, '(org-table-insert-column)')
  end)
  it('moving a column right', function()
    check(3, 2, 'move_column', { 1 }, '(org-table-move-column nil)')
  end)
  it('moving a column left', function()
    check(3, 2, 'move_column', { -1 }, "(org-table-move-column 'left)")
  end)
  it('deleting a row', function()
    check(4, 1, 'delete_row', nil, '(org-table-kill-row)')
  end)
  it('inserting a row', function()
    check(4, 1, 'insert_row', nil, '(org-table-insert-row)')
  end)
  it('moving a row down', function()
    check(3, 1, 'move_row', { 1 }, '(org-table-move-row nil)')
  end)
  it('moving a row up', function()
    check(4, 1, 'move_row', { -1 }, "(org-table-move-row 'up)")
  end)
  it('a rule and sorting leave the formulas alone', function()
    check(3, 1, 'insert_hline', nil, '(org-table-insert-hline)')
    check(3, 1, 'sort', { 'n' }, '(org-table-sort-lines nil ?n)')
  end)

  it('when every formula goes the line goes too', function()
    H.eq(nil, F.fix_references('#+TBLFM: $2=$1', '$', function(n) return n == 2 and 'INVALID' or n end))
  end)
  it('relative references are not touched', function()
    H.eq('#+TBLFM: $4=$-1+$+1+@-2$3', F.fix_references('#+TBLFM: $3=$-1+$+1+@-2$2', '$', function(n) return n + 1 end))
  end)
end)

describe('table formulas: at the cursor', function()
  local function open(text, line, col)
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
    vim.api.nvim_win_set_cursor(0, { line, col or 0 })
  end
  local function buffer()
    local out = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.cmd('bwipeout!')
    return out
  end

  it('recalculates from inside the table and keeps the cursor in its field', function()
    open('before\n| 1 | 2 |   |\n| 3 | 40 |   |\n#+TBLFM: $3=$1+$2\nafter\n', 3, 7)
    H.eq(true, F.recalculate())
    local cursor = vim.api.nvim_win_get_cursor(0)
    H.eq(3, cursor[1])
    H.eq(2, tables.column_at(vim.api.nvim_get_current_line(), cursor[2]))
    H.eq({ 'before', '| 1 |  2 |  3 |', '| 3 | 40 | 43 |', '#+TBLFM: $3=$1+$2', 'after' }, buffer())
  end)

  it('recalculates from the formula line, with the key of C-c C-c', function()
    open('| 1 | 2 |   |\n#+TBLFM: $3=$1+$2\n', 2)
    require('orgmode').action('org_mappings.toggle_checkbox')
    H.eq({ '| 1 | 2 | 3 |', '#+TBLFM: $3=$1+$2' }, buffer())
  end)

  it('an indented table keeps its indentation', function()
    open('  | 1 | 2 |   |\n  #+TBLFM: $3=$1*$2\n', 1)
    F.recalculate()
    H.eq({ '  | 1 | 2 | 2 |', '  #+TBLFM: $3=$1*$2' }, buffer())
  end)

  it('outside a table nothing happens', function()
    open('text\n| 1 |\n#+TBLFM: $1=5\n', 1)
    H.eq(false, F.recalculate())
    H.eq({ 'text', '| 1 |', '#+TBLFM: $1=5' }, buffer())
  end)

  it('a table whose values are right is not written again', function()
    open('| 1 | 2 | 3 |\n#+TBLFM: $3=$1+$2\n', 1)
    vim.cmd('silent write')
    F.recalculate()
    H.eq(false, vim.bo.modified)
    buffer()
  end)

  it('a column formula is added below the table and worked out', function()
    open('| a | b |   |\n|---+---+---|\n| 1 | 2 |   |\n', 3, 11)
    F.set_formula('column', '$1+$2')
    H.eq({ '| a | b |   |', '|---+---+---|', '| 1 | 2 | 3 |', '#+TBLFM: $3=$1+$2' }, buffer())
  end)

  it('a field formula names the row without counting rules', function()
    open('| a | b |\n|---+---|\n| 1 |   |\n| 2 |   |\n', 4, 6)
    F.set_formula('field', '=@-1$1*10')
    H.eq({ '| a |  b |', '|---+----|', '| 1 |    |', '| 2 | 10 |', '#+TBLFM: @3$2=@-1$1*10' }, buffer())
  end)

  it('a second formula joins the line, the same left side is replaced', function()
    open('| 1 | 2 |   |   |\n#+TBLFM: $3=$1+$2\n', 1, 14)
    F.set_formula('column', '$3*2')
    vim.api.nvim_win_set_cursor(0, { 1, tables.cell_col(vim.api.nvim_get_current_line(), 3) })
    F.set_formula('column', '$1-$2')
    H.eq({ '| 1 | 2 | -1 | -2 |', '#+TBLFM: $3=$1-$2::$4=$3*2' }, buffer())
  end)

  it('an empty answer removes the formula, and the line with the last one', function()
    open('| 1 | 2 | 3 |\n#+TBLFM: $3=$1+$2\n', 1, 10)
    F.set_formula('column', '')
    H.eq({ '| 1 | 2 | 3 |' }, buffer())
  end)

  it('the prompt shows the formula there is; cancelling changes nothing', function()
    open('| 1 | 2 | 3 |\n#+TBLFM: $3=$1+$2;%.1f\n', 1, 10)
    local saved, seen = F._read_text, nil
    F._read_text = function(prompt, default)
      seen = prompt .. (default or '')
      return nil
    end
    F.set_formula('column')
    F._read_text = saved
    H.eq('$3=$1+$2;%.1f', seen)
    H.eq({ '| 1 | 2 | 3 |', '#+TBLFM: $3=$1+$2;%.1f' }, buffer())
  end)

  it('the keys are mapped and listed in the help', function()
    open('| 1 |\n', 1)
    local found = {}
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, 'n')) do
      found[map.desc or ''] = true
    end
    H.ok(found['org table recalculate'])
    H.ok(found['org table column formula'])
    H.ok(found['org table field formula'])
    buffer()
  end)
end)
