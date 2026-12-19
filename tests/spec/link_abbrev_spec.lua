-- Link abbreviations: #+LINK: lines and org_link_abbrev_alist.
local H = require('helpers')
local Abbrev = require('orgmode.org.links.abbrev')

local header = {
  '#+LINK: gh https://github.com/',
  '#+LINK: wp https://en.wikipedia.org/wiki/%s',
  '#+LINK: enc https://example.com/?q=%h&x=1',
  '#+LINK: loc file:~/notes/',
  '#+link: lower https://lower.example/',
  '#+LINK: gh https://second.example/',
  '#+LINK: broken',
}

describe('link abbreviations: expansion (vs Emacs)', function()
  local links = {
    'gh:neovim/neovim', 'wp:Org Mode', 'enc:a b&c', 'enc:é/ü', 'loc:x.org::*Head', 'gh', 'gh:', 'GH:x', 'nope:x',
    'lower:page', 'wp:100%25', 'enc:50%', 'gh::double', 'https://example.com/a:b', 'file:x.org', '*Heading', 'broken:x',
  }
  local path = H.tmp_org(table.concat(header, '\n') .. '\n* H\n')
  local quoted = {}
  for _, link in ipairs(links) do
    table.insert(quoted, ('"%s"'):format(link))
  end
  local emacs = H.emacs({
    path,
    '--eval',
    ('(dolist (l (list %s)) (princ (org-link-expand-abbrev l)) (princ "\\n"))'):format(table.concat(quoted, ' ')),
  })
  local expected = vim.split(vim.trim(emacs), '\n', { plain = true })
  local abbrevs = Abbrev.from_lines(header)
  for i, link in ipairs(links) do
    it(link, function()
      H.eq(expected[i], (Abbrev.expand(link, abbrevs)))
    end)
  end
end)

describe('link abbreviations: where they come from', function()
  it('reads #+LINK: lines anywhere in the text, the last one for a word winning', function()
    local abbrevs = Abbrev.from_lines({ '* H', '#+LINK: a https://a.example/', 'text', '  #+LINK: b https://b.example/  ', '#+LINK: a https://last.example/' })
    H.eq({ a = 'https://last.example/', b = 'https://b.example/' }, abbrevs)
  end)

  it('a line of the file comes before the configuration', function()
    local config = require('orgmode.config')
    local before = config.org_link_abbrev_alist
    config.org_link_abbrev_alist = { gh = 'https://config.example/', bug = 'https://bugs.example/%s' }
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org('#+LINK: gh https://github.com/\n* H\n')))
    local abbrevs = Abbrev.for_buffer(0)
    config.org_link_abbrev_alist = before
    vim.cmd('silent! %bwipeout!')
    H.eq('https://github.com/', abbrevs.gh)
    H.eq('https://bugs.example/%s', abbrevs.bug)
  end)

  it('says whether a link was expanded', function()
    local _, yes = Abbrev.expand('gh:x', { gh = 'https://github.com/' })
    local _, no = Abbrev.expand('other:x', { gh = 'https://github.com/' })
    H.eq(true, yes)
    H.eq(false, no)
  end)
end)

describe('link abbreviations: following a link', function()
  local function follow(text, row, col)
    vim.cmd('silent! %bwipeout!')
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
    vim.api.nvim_win_set_cursor(0, { row, col })
    local opened = {}
    local open = vim.ui.open
    vim.ui.open = function(url)
      table.insert(opened, url)
    end
    local ok, err = pcall(function()
      require('orgmode').org_mappings:open_at_point()
    end)
    vim.ui.open = open
    H.ok(ok, err)
    return opened
  end

  it('opens the address the abbreviation stands for', function()
    local text = '#+LINK: gh https://github.com/\n#+LINK: wp https://en.wikipedia.org/wiki/%s\n* H\nSee [[gh:neovim/neovim][the repo]] and [[wp:Org_Mode]].\n'
    H.eq({ 'https://github.com/neovim/neovim' }, follow(text, 4, 8))
    H.eq({ 'https://en.wikipedia.org/wiki/Org_Mode' }, follow(text, 4, 40))
  end)

  it('an abbreviation for a file goes to that file and heading', function()
    local target = H.tmp_org('* First\n* Wanted\ntext\n')
    local dir, name = vim.fn.fnamemodify(target, ':h'), vim.fn.fnamemodify(target, ':t')
    local opened = follow(('#+LINK: notes file:%s/\n* H\n[[notes:%s::*Wanted]]\n'):format(dir, name), 3, 4)
    H.eq({}, opened)
    H.eq(target, vim.api.nvim_buf_get_name(0))
    H.eq(2, vim.api.nvim_win_get_cursor(0)[1])
    vim.cmd('silent! %bwipeout!')
  end)

  it('a link without an abbreviation is followed as before', function()
    H.eq({ 'https://example.com/x' }, follow('#+LINK: gh https://github.com/\n* H\n[[https://example.com/x]]\n', 3, 4))
    vim.cmd('silent! %bwipeout!')
  end)
end)
