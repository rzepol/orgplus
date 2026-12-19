-- remote() references in table formulas, compared with Emacs.
local H = require('helpers')
local F = require('orgmode.org.structure.formula')

local prices = '#+NAME: prices\n| item | price |\n|------+-------|\n| a    |    10 |\n| b    |    32 |\n| c    |   0.5 |\n\n'

local function emacs(text)
  local path = H.tmp_org(text)
  H.emacs({ path, '--eval', '(progn (goto-char (point-max)) (re-search-backward "^| ") (org-table-recalculate t) (save-buffer))' })
  return H.read(path)
end

local function ours(text)
  local path = H.tmp_org(text)
  vim.cmd('edit ' .. vim.fn.fnameescape(path))
  vim.api.nvim_win_set_cursor(0, { vim.api.nvim_buf_line_count(0), 0 })
  local notify, said = vim.notify, nil
  vim.notify = function(message)
    said = message
  end
  F.recalculate()
  vim.notify = notify
  vim.cmd('silent write')
  vim.cmd('silent! %bwipeout!')
  return H.read(path), said
end

describe('table formulas: remote()', function()
  for _, case in ipairs({
    { 'a field', '| first |   |\n#+TBLFM: @1$2=remote(prices, @2$2)\n' },
    { 'a range summed', '| sum |   |\n#+TBLFM: @1$2=vsum(remote(prices, @I$2..@>$2))\n' },
    { 'a mean, in an expression', '| mean |   |\n#+TBLFM: @1$2=vmean(remote(prices,@2$2..@3$2))*2+1\n' },
    { 'the last field', '| last |   |\n#+TBLFM: @1$2=remote(prices, @>$>)\n' },
    { 'several fields of one formula line', '| x |   |   |\n#+TBLFM: @1$2=remote(prices, @2$2)::@1$3=remote(prices, @3$2)+$2\n' },
  }) do
    it(case[1], function()
      local text = prices .. case[2]
      H.eq(emacs(text), (ours(text)))
    end)
  end

  it('a table found by the ID of its entry', function()
    local text = '* Data\n:PROPERTIES:\n:ID: data-entry\n:END:\nSome text.\n\n| 7 | 8 |\n\n* Use\n| got |   |\n#+TBLFM: @1$2=remote(data-entry, @1$2)\n'
    H.ok(ours(text):find('| got | 8 |', 1, true))
  end)

  it('a table that is not there is reported and the field shows the error', function()
    local text, said = ours('| x |   |\n#+TBLFM: @1$2=remote(nosuch, @1$1)\n')
    H.ok(said:find('the table "nosuch" was not found', 1, true), said)
    H.ok(text:find('#ERROR', 1, true), text)
  end)

  it('named_table reads the rows after #+NAME:, past other keywords', function()
    local lines = vim.split('#+NAME: t\n#+CAPTION: c\n| 1 | 2 |\n|---+---|\n| 3 | 4 |\ntext\n#+NAME: other\nno table', '\n')
    H.eq({ { '1', '2' }, 'hr', { '3', '4' } }, F.named_table(lines, 't'))
    H.eq(nil, F.named_table(lines, 'other'))
    H.eq(nil, F.named_table(lines, 'missing'))
  end)
end)
