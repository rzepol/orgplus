local H = require('helpers')
local Tables = require('orgmode.org.structure.table')
local F = require('orgmode.org.structure.formula')
local Editor = require('orgmode.org.structure.formula_editor')
local config = require('orgmode.config')

local function open(text, row, col)
  vim.cmd('silent edit! ' .. vim.fn.fnameescape(H.tmp_org(text)))
  vim.bo.filetype = 'org'
  vim.cmd('normal! zR')
  vim.api.nvim_win_set_cursor(0, { row or 1, col or 2 })
  return vim.api.nvim_get_current_buf()
end

local function cells(buf)
  local lines = vim.api.nvim_buf_get_lines(buf or 0, 0, -1, false)
  return (Tables.parse(vim.tbl_filter(Tables.is_table_line, lines)))
end

local marked = [[
| ! | qty | cost | amount |
| $ | tax=2 | | |
| # | 2 | 3 | |
| * | 3 | 4 | |
| | | | 10 |
| ^ | | | total |
#+TBLFM: $4=$qty*$cost*$tax::$total=vsum(@3$amount..@4$amount)
]]

describe('spreadsheet names', function()
  for label, text in pairs({
    ['columns and fields above'] = marked,
    ['fields below and local constants'] = [[
#+CONSTANTS: vat=7 units=3
| $ | vat=2 | |
| _ | base | result |
|   | 15 | |
#+TBLFM: $result=$base*$vat+$units
]],
    ['a named field takes priority over a column'] = [[
| # | 4 | |
| * | 5 | |
| ^ | | fixed |
#+TBLFM: $3=$2+1::$fixed=42
]],
    ['marked rows around rules'] = [[
| ! | units | price | cost |
|---+-------+-------+------|
| # | 1 | 2 | |
|   | 5 | 6 | keep |
| * | 6 | 8 | |
#+TBLFM: $4=$price*$units
]],
  }) do
    it('matches Emacs for ' .. label, function()
      local buf = open(text, text:sub(1, 1) == '|' and 1 or 2)
      F.recalculate()
      local emacs = H.emacs({ H.tmp_org(text), '--eval', '(oracle-table-recalc)' })
      H.eq(Tables.parse(vim.tbl_filter(Tables.is_table_line, vim.split(emacs, '\n'))), cells(buf))
      vim.cmd('bwipeout!')
    end)
  end

  it('uses inherited properties and configured values, preferring file constants', function()
    local old = config.org_table_formula_constants
    config.org_table_formula_constants = { factor = 4, rate = 99 }
    open(
      '* Parent\n:PROPERTIES:\n:TAX: 2\n:END:\n** Child\n#+CONSTANTS: rate=3\n| 7 | |\n#+TBLFM: $2=$1*$rate+$factor+$PROP_TAX\n',
      7
    )
    F.recalculate()
    config.org_table_formula_constants = old
    H.eq('27', cells()[1][2])
    vim.cmd('bwipeout!')
  end)

  it('reports unknown names without evaluating code', function()
    local rows, errors = F.calculate({ { '1', '' } }, F.parse_tblfm({ '#+TBLFM: $2=$missing' }))
    H.eq('#ERROR', rows[1][2])
    H.ok(errors[1]:find('missing'))
  end)
end)

describe('table navigation', function()
  it('updates only the marked automatic row on Tab and skips the rule on backtab', function()
    open(marked, 3, 6)
    local mappings = require('orgmode').org_mappings
    mappings:cycle()
    H.eq('12', cells()[3][4])
    H.eq('', cells()[4][4])
    H.eq('10', cells()[5][4])
    H.eq(3, Tables.column_at(vim.api.nvim_get_current_line(), vim.api.nvim_win_get_cursor(0)[2]))
    vim.cmd('bwipeout!')
    open('| A | B |\n|---+---|\n| 1 | 2 |\n', 3)
    mappings:global_cycle()
    H.eq(1, vim.fn.line('.'))
    mappings:cycle()
    H.eq(3, vim.fn.line('.'))
    mappings:cycle()
    mappings:cycle()
    H.eq(4, vim.fn.line('.'))
    H.eq({ '', '' }, cells()[4])
    vim.cmd('bwipeout!')
  end)

  it('can disable automatic evaluation and still run manually', function()
    open(marked, 3)
    config.org_table_allow_automatic_line_recalculation = false
    Tables.navigate(1)
    config.org_table_allow_automatic_line_recalculation = true
    H.eq('', cells()[3][4])
    F.recalculate()
    H.eq('36', cells()[5][4])
    vim.cmd('bwipeout!')
  end)
end)

describe('formula editor', function()
  it('updates and removes formulas without writing the source file', function()
    local buf = open(marked, 7)
    local editor = Editor.open()
    H.eq(2, vim.api.nvim_buf_line_count(editor))
    vim.api.nvim_buf_set_lines(editor, 0, 1, false, { '$4=$qty+$cost' })
    vim.cmd.write()
    H.eq('12', cells(buf)[5][4])
    H.eq(marked, H.read(vim.api.nvim_buf_get_name(buf)))
    vim.api.nvim_buf_set_lines(editor, 0, -1, false, { '' })
    vim.cmd.write()
    H.eq(6, vim.api.nvim_buf_line_count(buf))
    vim.cmd.close()
    vim.cmd('bwipeout!')
  end)

  it('rejects malformed formulas and stale edits without changing the source', function()
    local buf = open(marked)
    local editor = Editor.open()
    local tick = vim.api.nvim_buf_get_changedtick(buf)
    for _, line in ipairs({ 'not a formula', '$3=', '$3=1/0', '$3=$missing' }) do
      vim.api.nvim_buf_set_lines(editor, 0, -1, false, { line })
      H.eq(false, (pcall(vim.cmd.write)))
      H.eq(tick, vim.api.nvim_buf_get_changedtick(buf))
      H.ok(vim.bo[editor].modified)
    end
    vim.api.nvim_buf_set_lines(editor, 0, -1, false, { '$4=7' })
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { 'new text' })
    H.eq(false, (pcall(vim.cmd.write)))
    H.eq('new text', vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1])
    vim.cmd('close!')
    vim.cmd('bwipeout!')
  end)
end)

describe('spreadsheet edge cases', function()
  it('keeps the previous value on an automatic error', function()
    open('| # | 0 | 42 |\n#+TBLFM: $3=1/$2\n')
    Tables.navigate(1)
    H.eq('42', cells()[1][3])
    vim.cmd('bwipeout!')
  end)

  it('does not treat source block lines as a table or constants', function()
    open(
      '#+CONSTANTS: price=4\n#+begin_src text\n#+CONSTANTS: price=8\n| # | 3 | |\n#+TBLFM: $3=$price*$2\n#+end_src\n| 3 | |\n#+TBLFM: $2=$price*$1\n',
      4
    )
    H.eq(false, Tables.navigate(1))
    vim.api.nvim_win_set_cursor(0, { 7, 2 })
    F.recalculate()
    H.eq('12', cells()[2][2])
    vim.cmd('bwipeout!')
  end)

  it('resolves remote column names using the remote table layout', function()
    local text = '#+NAME: prices\n| ! | item | price |\n| # | a | 25 |\n\n| 0 |\n#+TBLFM: $1=remote(prices,@2$price)\n'
    open(text, 5)
    F.recalculate()
    H.eq('25', cells()[3][1])
    vim.cmd('bwipeout!')
  end)

  it('detects invalid numeric operations and incompatible vectors', function()
    for _, expr in ipairs({
      '1/0',
      'fact(-1)',
      'choose(-2,1)',
      'log(1,1)',
      'vsdev([1])',
      '[1,2]+[3]',
      'arcsin(2)',
      '171!',
    }) do
      local rows, errors = F.calculate({ { '' } }, F.parse_tblfm({ '#+TBLFM: $1=' .. expr }))
      H.eq('#ERROR', rows[1][1], expr)
      H.eq(1, #errors, expr)
    end
  end)
end)
