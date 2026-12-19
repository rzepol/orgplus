-- Shrunk table columns.
local H = require('tests.helpers')
local Shrink = require('orgmode.org.structure.table_shrink')

---The line as it is shown with column COLUMN at WIDTH.
local function shown(line, column, width)
  local field = Shrink.fields(line)[column]
  return Shrink.shown(line, Shrink.conceal_ranges(line, field, width))
end

---What the conceal marks of a buffer line make of it.
local function displayed(buf, row)
  local ns = vim.api.nvim_get_namespaces().orgplus_table_shrink
  local ranges = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, { row - 1, 0 }, { row - 1, -1 }, { details = true })) do
    table.insert(ranges, { from = mark[3], to = mark[4].end_col, char = mark[4].conceal })
  end
  return Shrink.shown(vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1], ranges)
end

local function open(text)
  vim.cmd.edit(H.tmp_org(text))
  return vim.api.nvim_get_current_buf()
end

describe('table shrink: one field', function()
  it('a long text is cut after the width', function()
    H.eq('| abcde…| x |', shown('| abcdefghij | x |', 1, 5))
  end)

  it('a short text keeps blanks up to the width', function()
    H.eq('| ab   …| x |', shown('| ab         | x |', 1, 5))
  end)

  it('a number at the right keeps its place at the right', function()
    H.eq('|    12…| x |', shown('|         12 | x |', 1, 5))
    H.eq('| 12345…| x |', shown('|   12345678 | x |', 1, 5))
  end)

  it('an empty field and a rule', function()
    H.eq('|      …| x |', shown('|            | x |', 1, 5))
    H.eq('|------…+---|', shown('|------------+---|', 1, 5))
  end)

  it('width 0 leaves the indicator alone', function()
    H.eq('| …| x |', shown('| abcdefghij | x |', 1, 0))
    H.eq('|-…+---|', shown('|------------+---|', 1, 0))
  end)

  it('a field that fits is left alone', function()
    H.eq('| abc | x |', shown('| abc | x |', 1, 5))
    H.eq('| abcde | x |', shown('| abcde | x |', 1, 5))
  end)

  it('counts characters, not bytes', function()
    H.eq('| äöüäö…| x |', shown('| äöüäöüäöüä | x |', 1, 5))
  end)

  it('the last column', function()
    H.eq('| x | abc…|', shown('| x | abcdefghij |', 2, 3))
  end)
end)

describe('table shrink: in a buffer', function()
  local text = table.concat({
    'Before.',
    '',
    '| Name         | Note                       |  N |',
    '|--------------+----------------------------+----|',
    '| <6>          | <10>                       |    |',
    '| Alexander    | A long note about this one | 12 |',
    '| Bo           | short                      |  3 |',
    '',
    '| other | table |',
    '',
  }, '\n')

  it('shrinks every column with a cookie and expands again', function()
    local buf = open(text)
    H.eq(2, Shrink.shrink_table(buf, 3))
    H.eq('| Name  …| Note      …|  N |', displayed(buf, 3))
    H.eq('|-------…+-----------…+----|', displayed(buf, 4))
    H.eq('| Alexan…| A long not…| 12 |', displayed(buf, 6))
    H.eq('| Bo    …| short     …|  3 |', displayed(buf, 7))
    H.eq('| other | table |', displayed(buf, 9))
    H.ok(vim.wo.conceallevel > 0)
    H.eq(true, Shrink.expand_table(buf, 5))
    H.eq('| Alexander    | A long note about this one | 12 |', displayed(buf, 6))
    H.eq(false, Shrink.expand_table(buf, 5))
  end)

  it('one column at a time; a column without a cookie becomes the indicator', function()
    local buf = open(text)
    H.eq(true, Shrink.toggle_column(buf, 6, 3))
    H.eq('| Alexander    | A long note about this one | …|', displayed(buf, 6))
    H.eq(true, Shrink.is_shrunk(buf, 3, 3))
    H.eq(false, Shrink.is_shrunk(buf, 3, 1))
    H.eq(true, Shrink.toggle_column(buf, 6, 1))
    H.eq('| Alexan…| A long note about this one | …|', displayed(buf, 6))
    H.eq(false, Shrink.toggle_column(buf, 6, 3))
    H.eq('| Alexan…| A long note about this one | 12 |', displayed(buf, 6))
    H.eq(nil, Shrink.toggle_column(buf, 1, 1))
  end)

  it('follows the table when lines are added above and when it is edited', function()
    local buf = open(text)
    Shrink.shrink_table(buf, 3)
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { 'New first line.', '' })
    Shrink.refresh(buf)
    H.eq('| Alexan…| A long not…| 12 |', displayed(buf, 8))
    vim.api.nvim_buf_set_lines(buf, 8, 8, false, { '| Christopher  | another                    |  1 |' })
    Shrink.refresh(buf)
    H.eq('| Christ…| another   …|  1 |', displayed(buf, 9))
  end)

  it('a table that is deleted is forgotten', function()
    local buf = open(text)
    Shrink.shrink_table(buf, 3)
    vim.api.nvim_buf_set_lines(buf, 2, 7, false, {})
    Shrink.refresh(buf)
    H.eq('| other | table |', displayed(buf, 4))
    H.eq(false, Shrink.is_shrunk(buf, 4, 1))
  end)

  it('the keys', function()
    local buf = open(text)
    vim.api.nvim_win_set_cursor(0, { 6, 20 })
    Shrink.toggle_at_cursor()
    H.eq('| Alexander    | A long not…| 12 |', displayed(buf, 6))
    Shrink.toggle_table_at_cursor()
    H.eq('| Alexander    | A long note about this one | 12 |', displayed(buf, 6))
    Shrink.toggle_table_at_cursor()
    H.eq('| Alexan…| A long not…| 12 |', displayed(buf, 6))
    vim.api.nvim_win_set_cursor(0, { 9, 3 })
    Shrink.toggle_table_at_cursor()
    H.eq('| other | table |', displayed(buf, 9))
    local maps = vim.api.nvim_buf_get_keymap(buf, 'n')
    local found = 0
    for _, map in ipairs(maps) do
      if (map.rhs or ''):find('table_shrink', 1, true) then
        found = found + 1
      end
    end
    H.eq(2, found)
  end)

  it('#+STARTUP: shrink shrinks the tables of a file when it is opened', function()
    local buf = open('#+STARTUP: shrink\n\n| <3>     | b |\n| abcdefg | c |\n')
    H.eq('| abc…| c |', displayed(buf, 4))
    buf = open('#+STARTUP: noshrink\n\n| <3>     | b |\n| abcdefg | c |\n')
    H.eq('| abcdefg | c |', displayed(buf, 4))
  end)
end)
