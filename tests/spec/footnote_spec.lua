-- New footnotes: the reference at the cursor and the definition under "Footnotes".
local H = require('helpers')
local Footnote = require('orgmode.org.structure.footnote')

local function trimmed(text)
  return (text:gsub('%s+$', ''))
end

local function new_in(text, row, col)
  local lines = vim.split(text, '\n', { plain = true })
  if lines[#lines] == '' then
    table.remove(lines)
  end
  local result, def_row, label = Footnote.with_new(lines, row, col)
  return result and table.concat(result, '\n') or nil, def_row, label
end

describe('footnote: the label', function()
  it('is 1 in a text without footnotes', function()
    H.eq('1', Footnote.next_label({ '* One', 'text' }))
  end)
  it('is the lowest number not in use', function()
    H.eq('2', Footnote.next_label({ 'a[fn:1] b', '[fn:1] def' }))
    H.eq('1', Footnote.next_label({ 'a[fn:2] b[fn:note]', '[fn:2] def' }))
    H.eq('4', Footnote.next_label({ 'a[fn:1] b[fn:2] c[fn:3] d[fn:5]' }))
  end)
  it('counts inline footnotes with a number and ignores named ones', function()
    H.eq('2', Footnote.next_label({ 'a[fn:1:inline text] b[fn:x:other]' }))
  end)
end)

describe('footnote: new, without a Footnotes section (vs Emacs)', function()
  local cases = {
    { 'in a paragraph under a heading', '* One\nSome text here.\n', 2, 8 },
    { 'before the first heading', 'Text before any heading.\n', 1, 3 },
    { 'in a heading', '* One\n', 1, 2 },
    { 'at the end of a line', '* One\nSome text\n** Two\nmore\n', 2, 8 },
    { 'with empty lines at the end of the file', '* One\nSome text here.\n\n\n', 2, 3 },
    { 'after a character of several bytes', '* One\nCafé au lait.\n', 2, 3 },
  }
  for _, case in ipairs(cases) do
    it(case[1], function()
      local path = H.tmp_org(case[2])
      -- the reference goes after the character under the cursor: point is one character further in Emacs
      local chars = vim.fn.charidx(vim.split(case[2], '\n')[case[3]], case[4]) + 1
      local emacs = H.emacs({ path, '--eval', ('(oracle-footnote-new %d %d)'):format(case[3], chars) })
      local got = new_in(case[2], case[3], case[4])
      H.eq(trimmed(emacs), trimmed(got))
    end)
  end
end)

describe('footnote: new, with a Footnotes section', function()
  it('goes first in the section', function()
    local got, row, label = new_in('* One\nSome text[fn:1] here.\n\n* Footnotes\n\n[fn:1] First.\n', 2, 3)
    H.eq('* One\nSome[fn:2] text[fn:1] here.\n\n* Footnotes\n[fn:2] \n\n[fn:1] First.', got)
    H.eq(5, row)
    H.eq('2', label)
  end)
  it('an empty section', function()
    local got, row = new_in('* One\nText.\n* Footnotes\n', 2, 3)
    H.eq('* One\nText[fn:1].\n* Footnotes\n[fn:1] ', got)
    H.eq(4, row)
  end)
  it('a section that is not the last one: what follows stays', function()
    local got, row = new_in('* One\nbody\n* Footnotes\n[fn:2] Two.\n\n* After\ntext\n', 2, 3)
    H.eq('* One\nbody[fn:1]\n* Footnotes\n[fn:1] \n[fn:2] Two.\n\n* After\ntext', got)
    H.eq(4, row)
  end)
  it('a section at a deeper level', function()
    local got = new_in('* One\nbody\n** Footnotes\n[fn:1] x\n', 2, 0)
    H.eq('* One\nb[fn:2]ody\n** Footnotes\n[fn:2] \n[fn:1] x', got)
  end)
  it('a heading that only starts with the word is not the section', function()
    local got = new_in('* Footnotes and more\nbody\n', 2, 3)
    H.eq('* Footnotes and more\nbody[fn:1]\n\n* Footnotes\n\n[fn:1] ', got)
  end)
end)

describe('footnote: places that are refused', function()
  it('an empty line', function()
    local got, reason = new_in('* One\n\ntext\n', 2, 0)
    H.eq(nil, got)
    H.ok(reason:find('needs text'))
  end)
  it('inside the label of a definition', function()
    local got = new_in('* Footnotes\n[fn:1] Text.\n', 2, 2)
    H.eq(nil, got)
  end)
  it('the text of a definition is allowed', function()
    local got = new_in('* Footnotes\n[fn:1] Text.\n', 2, 10)
    H.eq('* Footnotes\n[fn:2] \n[fn:1] Text[fn:2].', got)
  end)
end)

describe('footnote: in a buffer', function()
  local function buffer(text)
    vim.cmd('stopinsert')
    vim.cmd('silent! %bwipeout!')
    local path = H.tmp_org(text)
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    return path
  end

  it('writes the reference and the definition and puts the cursor on the definition', function()
    buffer('* One\nSome text here.\n* Two\nMore.\n')
    vim.api.nvim_win_set_cursor(0, { 2, 8 })
    require('orgmode.org.structure').footnote_new()
    H.eq(
      { '* One', 'Some text[fn:1] here.', '* Two', 'More.', '', '* Footnotes', '', '[fn:1] ' },
      vim.api.nvim_buf_get_lines(0, 0, -1, false)
    )
    H.eq(8, vim.api.nvim_win_get_cursor(0)[1])
    -- the place of the reference is in the jump list
    vim.cmd('stopinsert')
    vim.cmd("normal! ''")
    H.eq(2, vim.api.nvim_win_get_cursor(0)[1])
  end)

  it('a second footnote takes the next number; undo takes one footnote away', function()
    buffer('* One\nSome text here.\n')
    vim.api.nvim_win_set_cursor(0, { 2, 3 })
    require('orgmode.org.structure').footnote_new()
    vim.cmd('stopinsert')
    vim.api.nvim_win_set_cursor(0, { 2, 14 })
    require('orgmode.org.structure').footnote_new()
    vim.cmd('stopinsert')
    H.eq(
      { '* One', 'Some[fn:1] text[fn:2] here.', '', '* Footnotes', '[fn:2] ', '', '[fn:1] ' },
      vim.api.nvim_buf_get_lines(0, 0, -1, false)
    )
  end)

  it('a footnote in the text of a definition: the definition above it moves the line down', function()
    buffer('* One\ntext[fn:1]\n* Footnotes\n[fn:1] Defined here.\n* After\nend\n')
    vim.api.nvim_win_set_cursor(0, { 4, 13 })
    require('orgmode.org.structure').footnote_new()
    vim.cmd('stopinsert')
    H.eq(
      { '* One', 'text[fn:1]', '* Footnotes', '[fn:2] ', '[fn:1] Defined[fn:2] here.', '* After', 'end' },
      vim.api.nvim_buf_get_lines(0, 0, -1, false)
    )
    H.eq(4, vim.api.nvim_win_get_cursor(0)[1])
  end)

  it('an empty line: a warning and no change', function()
    buffer('* One\n\n')
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    require('orgmode.org.structure').footnote_new()
    H.eq({ '* One', '' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
  end)

  it('following a reference without a definition makes the definition', function()
    buffer('* One\nText[fn:7] here.\n')
    vim.api.nvim_win_set_cursor(0, { 2, 6 })
    local confirm = vim.fn.confirm
    vim.fn.confirm = function() return 1 end
    local ok, err = pcall(function() require('orgmode').org_mappings:open_at_point() end)
    vim.fn.confirm = confirm
    H.ok(ok, err)
    H.eq({ '* One', 'Text[fn:7] here.', '', '* Footnotes', '', '[fn:7] ' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
  end)

  it('has a key, listed in the help', function()
    H.eq('<prefix>if', require('orgmode.config.defaults').mappings.org.org_footnote_new)
    vim.cmd('stopinsert')
    vim.cmd('silent! %bwipeout!')
  end)
end)

describe('footnote: named and inline on creation', function()
  local Footnote = require('orgmode.org.structure.footnote')
  local config = require('orgmode.config')

  local function with(settings, run)
    local saved = {}
    for option, value in pairs(settings) do
      saved[option] = config[option]
      config[option] = value
    end
    local ask = Footnote._ask
    local ok, err = pcall(run)
    Footnote._ask = ask
    for option in pairs(settings) do
      config[option] = saved[option]
    end
    vim.cmd('stopinsert')
    vim.cmd('silent! %bwipeout!')
    if not ok then
      error(err, 0)
    end
  end

  local function new_in(text, col)
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
    vim.api.nvim_win_set_cursor(0, { 1, col })
    Footnote.new()
    return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  end

  it('a given label, as Emacs writes it', function()
    local lines = Footnote.with_new({ 'Text here.' }, 1, 3, { label = 'mine' })
    H.eq({ 'Text[fn:mine] here.', '', '* Footnotes', '', '[fn:mine] ' }, lines)
  end)

  it('an inline footnote has no definition; the text goes before the bracket', function()
    local lines, row, label, col = Footnote.with_new({ 'Text here.' }, 1, 3, { inline = true })
    H.eq({ 'Text[fn:1:] here.' }, lines)
    H.eq({ 1, '1', 10 }, { row, label, col })
    H.eq(']', lines[1]:sub(col + 1, col + 1))
  end)

  it('a label in use or with other characters is refused', function()
    local lines, reason = Footnote.with_new({ 'Text[fn:mine] here.', '[fn:mine] x' }, 1, 0, { label = 'mine' })
    H.eq(nil, lines)
    H.ok(reason:find('already', 1, true))
    lines, reason = Footnote.with_new({ 'Text here.' }, 1, 0, { label = 'two words' })
    H.eq(nil, lines)
    H.ok(reason:find('letters', 1, true))
  end)

  it("'confirm' offers the number and takes what is typed", function()
    with({ org_footnote_auto_label = 'confirm' }, function()
      local offered
      Footnote._ask = function(default)
        offered = default
        return 'mine'
      end
      H.eq('Text[fn:mine] here.\n\n* Footnotes\n\n[fn:mine] ', new_in('Text here.\n', 3))
      H.eq('1', offered)
    end)
  end)

  it("'plain' asks with nothing offered; an empty answer is the next number; cancelling does nothing", function()
    with({ org_footnote_auto_label = 'plain' }, function()
      local offered
      Footnote._ask = function(default)
        offered = default
        return ''
      end
      H.ok(new_in('Text here.\n', 3):find('Text[fn:1] here.', 1, true))
      H.eq('', offered)
      vim.cmd('stopinsert')
      Footnote._ask = function()
        return nil
      end
      H.eq('Text here.', new_in('Text here.\n', 3))
    end)
  end)

  it("'random' writes four hex digits", function()
    with({ org_footnote_auto_label = 'random' }, function()
      local text = new_in('Text here.\n', 3)
      local label = text:match('^Text%[fn:(%x%x%x%x)%] here%.')
      H.ok(label, text)
      H.ok(text:find('[fn:' .. label .. '] ', 1, true), text)
    end)
  end)

  it('org_footnote_define_inline writes the footnote in the text', function()
    with({ org_footnote_define_inline = true }, function()
      H.eq('Text[fn:1:] here.', new_in('Text here.\n', 3))
      H.eq({ 1, 10 }, vim.api.nvim_win_get_cursor(0))
    end)
  end)
end)
