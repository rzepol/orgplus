-- In-buffer settings: #+PRIORITIES:, #+SETUPFILE:, and the date-range
-- sparse tree.
local H = require('helpers')

local function emacs_priority(text, line, command, times)
  local path = H.tmp_org(text)
  H.emacs({
    path,
    '--eval',
    ('(progn (goto-char (point-min)) (forward-line %d) (dotimes (i %d) (%s)) (save-buffer))'):format(line - 1, times, command),
  })
  return vim.fn.readfile(path)[line]
end

local function nvim_priority(text, line, action, times)
  local path = H.tmp_org(text)
  vim.cmd('edit ' .. vim.fn.fnameescape(path))
  for _ = 1, times do
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    require('orgmode').action('org_mappings.' .. action)
    vim.wait(50)
  end
  local out = vim.api.nvim_buf_get_lines(0, line - 1, line, false)[1]
  vim.cmd('silent! write')
  vim.cmd('silent! %bwipeout!')
  return out
end

describe('#+PRIORITIES: compared with Emacs', function()
  local numbers = '#+PRIORITIES: 1 5 3\n* TODO One\n* TODO [#2] Two\n* TODO [#5] Three\n'
  local letters = '#+PRIORITIES: A E C\n* TODO One\n* TODO [#D] Two\n* TODO [#E] Three\n'

  for _, case in ipairs({
    { 'numbers, up from a set priority', numbers, 3, 1 },
    { 'numbers, up twice from the lowest', numbers, 4, 2 },
    { 'numbers, down', numbers, 3, -1 },
    { 'numbers, down to the lowest', numbers, 3, -3 },
    { 'letters beyond C, up', letters, 3, 1 },
    { 'letters beyond C, down', letters, 3, -1 },
    { 'letters, up from the lowest', letters, 4, 2 },
  }) do
    it(case[1], function()
      local up = case[4] > 0
      H.eq(
        emacs_priority(case[2], case[3], up and 'org-priority-up' or 'org-priority-down', math.abs(case[4])),
        nvim_priority(case[2], case[3], up and 'priority_up' or 'priority_down', math.abs(case[4]))
      )
    end)
  end

  it('a cookie outside the range is not a priority; without the line the configuration holds', function()
    local org = require('orgmode')
    local file = org.files:get(H.tmp_org('#+PRIORITIES: A E C\n* [#D] In\n* [#F] Out\n'))
    H.eq('D', file:get_closest_headline({ 2, 0 }):get_priority())
    H.eq('', file:get_closest_headline({ 3, 0 }):get_priority())
    local plain = org.files:get(H.tmp_org('* [#D] Out\n* [#B] In\n'))
    H.eq('', plain:get_closest_headline({ 1, 0 }):get_priority())
    H.eq('B', plain:get_closest_headline({ 2, 0 }):get_priority())
    local _, own = plain:get_priority_range()
    H.eq(false, own)
    H.eq({ highest = 1, lowest = 5, default = 3 }, (org.files:get(H.tmp_org('#+PRIORITIES: 1 5 3\n* A\n')):get_priority_range()))
  end)
end)

describe('#+SETUPFILE:', function()
  local function files()
    local setup = H.tmp_org('#+TODO: OPEN | CLOSED\n#+CATEGORY: fromsetup\n#+TAGS: alpha(a) beta(b)\n#+PRIORITIES: A E C\n#+FILETAGS: :setuptag:\n')
    local name = vim.fn.fnamemodify(setup, ':t')
    return setup, name
  end

  it('keywords of the setup file hold for the file; its own come first', function()
    local _, name = files()
    local org = require('orgmode')
    local file = org.files:get(H.tmp_org('#+SETUPFILE: ' .. name .. '\n#+CATEGORY: own\n* OPEN One :x:\n* TODO Two\n* [#E] Three\n'))
    local one = file:get_closest_headline({ 3, 0 })
    H.eq('OPEN', one:get_todo())
    H.eq(nil, (file:get_closest_headline({ 4, 0 }):get_todo()))
    H.eq('own', one:get_category())
    H.eq({ 'setuptag', 'x' }, one:get_tags())
    H.eq('E', file:get_closest_headline({ 5, 0 }):get_priority())
  end)

  it('without a category of its own the setup file gives it; a setup file may name another', function()
    local _, name = files()
    local middle = H.tmp_org('#+SETUPFILE: ' .. name .. '\n')
    local org = require('orgmode')
    local file = org.files:get(H.tmp_org('#+SETUPFILE: "' .. vim.fn.fnamemodify(middle, ':t') .. '"\n* OPEN One\n'))
    local one = file:get_closest_headline({ 2, 0 })
    H.eq('fromsetup', one:get_category())
    H.eq('OPEN', one:get_todo())
  end)

  it('a missing setup file, a web address and a file naming itself change nothing', function()
    local org = require('orgmode')
    local path = H.tmp_org('')
    H.write(path, '#+SETUPFILE: no-such-file.org\n#+SETUPFILE: https://example.com/x.org\n#+SETUPFILE: ' .. vim.fn.fnamemodify(path, ':t') .. '\n* TODO One\n')
    local file = org.files:get(path)
    H.eq('TODO', file:get_closest_headline({ 4, 0 }):get_todo())
  end)
end)

describe('sparse tree: between two dates', function()
  it('shows the entries planned in the range, both ends included', function()
    local sparse = require('orgmode.org.structure.sparse')
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(table.concat({
      '* TODO Before',
      'SCHEDULED: <2030-03-01 Fri>',
      '* TODO First day',
      'SCHEDULED: <2030-03-04 Mon>',
      '* TODO Inside',
      'DEADLINE: <2030-03-06 Wed>',
      '* TODO Last day',
      'DEADLINE: <2030-03-08 Fri>',
      '* TODO After',
      'SCHEDULED: <2030-03-09 Sat>',
      '',
    }, '\n'))))
    sparse.sparse_tree('D', '2030-03-04 2030-03-08')
    local rows = vim.tbl_map(function(mark)
      return mark[1]
    end, sparse.shown(0))
    vim.cmd('silent! %bwipeout!')
    H.eq({ 4, 6, 8 }, rows)
  end)
end)
