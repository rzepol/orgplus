-- Citations: the BibTeX reader, reading citations, export compared with
-- Emacs's `basic` processor, and the insert and follow commands.
local H = require('helpers')
local Bibtex = require('orgmode.org.cite.bibtex')
local Cite = require('orgmode.org.cite')

local fixtures = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h') .. '/fixtures/cite/'
local bib = fixtures .. 'refs.bib'

describe('bibtex reader', function()
  local entries, order = Bibtex.read(bib)

  it('reads every entry, in file order, and skips comments', function()
    H.eq('knuth84 doe2020 lee19 anon knuth86 editors', table.concat(order, ' '))
    H.eq(nil, entries.fake)
  end)

  it('reads braced, quoted and bare values', function()
    H.eq('Donald E. Knuth', entries.knuth84.author)
    H.eq('The {\\TeX}book', entries.knuth84.title)
    H.eq('1984', entries.knuth84.year)
    H.eq('Jane Doe and John Smith', entries.doe2020.author)
    H.eq('1--10', entries.doe2020.pages)
    H.eq('book', entries.knuth84.type)
    H.eq('article', entries.doe2020.type)
  end)

  it('expands @string and joins with #', function()
    H.eq('Addison-Wesley Inc.', entries.knuth86.publisher)
  end)

  it('makes runs of blanks one space', function()
    H.eq('Smith, Ann and Jones, Bob', entries.editors.editor)
    H.eq('A Report Over Lines', entries.editors.title)
  end)

  it('knows the line of each entry', function()
    H.eq(1, entries.knuth84.line)
    H.ok(entries.doe2020.line > 1)
    H.eq(bib, entries.doe2020.file)
  end)

  it('copes with odd input', function()
    local e, o = Bibtex.parse('junk @ not an entry\n@book{a, title = {Open\n')
    H.eq(1, #o)
    H.eq('a', e.a.id)
    e, o = Bibtex.parse('')
    H.eq(0, #o)
    e = Bibtex.parse('@article(p1, title = "Paren", month = jan)')
    H.eq('Paren', e.p1.title)
    H.eq('January', e.p1.month)
  end)

  it('a missing file gives nothing', function()
    H.eq(nil, (Bibtex.read('/nonexistent/x.bib')))
  end)
end)

describe('reading citations', function()
  it('one key', function()
    local c = Cite.parse('', '@knuth84')
    H.eq(1, #c.references)
    H.eq('knuth84', c.references[1].key)
    H.eq(nil, c.style)
  end)

  it('style, variant, prefixes and suffixes', function()
    local c = Cite.parse('/t/bc', 'Compare ; see @doe2020 p. 5; and @knuth84 ch. 2; for more')
    H.eq('t', c.style)
    H.eq('bc', c.variant)
    H.eq('Compare ', c.prefix)
    H.eq(' for more', c.suffix)
    H.eq(' see ', c.references[1].prefix)
    H.eq(' p. 5', c.references[1].suffix)
    H.eq('knuth84', c.references[2].key)
  end)

  it('no key is no citation', function()
    H.eq(nil, Cite.parse('', 'just text'))
    H.eq(0, #Cite.in_line('[cite:nothing here] and [fn:1] and [[link]]'))
  end)

  it('finds the citations of a line and the keys of a document', function()
    local found = Cite.in_line('A [cite:@a] b [cite/t:@b;@c] c')
    H.eq(2, #found)
    H.eq(3, found[1].from)
    H.eq(11, found[1].to)
    H.eq('a b c', table.concat(Cite.cited_keys({ 'x [cite:@a;@b]', '[cite:@b] [cite/n:@c]' }), ' '))
  end)

  it('bibliography files: the document first, then the global ones', function()
    local config = require('orgmode.config')
    local before = config.org_cite_global_bibliography
    config.org_cite_global_bibliography = { '/g/all.bib' }
    local files = Cite.files({ '#+BIBLIOGRAPHY: refs.bib', '#+bibliography: "/abs/other.bib"' }, '/doc')
    config.org_cite_global_bibliography = before
    H.eq('/doc/refs.bib /abs/other.bib /g/all.bib', table.concat(files, ' '))
  end)
end)

local function number_ids(text)
  local seen, count = {}, 0
  return (text:gsub('org%x%x%x%x%x%x%x', function(id)
    if not seen[id] then
      count = count + 1
      seen[id] = 'orgID' .. count
    end
    return seen[id]
  end))
end

local documents = {
  { 'default style, several keys, affixes, a missing key', [[
* Text
One [cite:@knuth84] and two [cite:@doe2020;@lee19] end.
With affixes [cite:see @doe2020 p. 5; and @knuth84 ch. 2] done.
Global [cite:Compare ; @knuth84 ; for more] ok. Missing [cite:@nokey].

#+PRINT_BIBLIOGRAPHY:
]] },
  { 'the styles', [[
Text [cite/t:@doe2020] and author [cite/a:@lee19] and noauthor [cite/na:@knuth84].
Long names [cite/text:@doe2020] [cite/author:@lee19] [cite/noauthor:@knuth84].
Bare [cite/t/b:@doe2020] and [cite//b:@doe2020] and [cite/na/b:@knuth84].
Caps [cite/t/c:@editors] and [cite//bc:@editors] and [cite/a/c:@editors].
Nocite [cite/n:@anon] here and [cite/nocite:@lee19] there.

#+PRINT_BIBLIOGRAPHY:
]] },
  { 'two entries with one author and year get letters', [[
First [cite:@knuth84] then [cite:@knuth86] and again [cite/t:@knuth84;@knuth86].

#+PRINT_BIBLIOGRAPHY:
]] },
  { 'numeric citations and bibliography', [[
#+CITE_EXPORT: basic numeric numeric
One [cite:@lee19] two [cite:@knuth84;@doe2020;@lee19] three [cite:see @doe2020 p. 3] four [cite:@anon;@knuth84].

#+PRINT_BIBLIOGRAPHY:
]] },
  { 'plain bibliography', [[
#+CITE_EXPORT: basic plain
Cited [cite:@lee19] and [cite:@doe2020] and [cite:@editors] and [cite:@knuth84].

#+PRINT_BIBLIOGRAPHY:
]] },
  { 'the bibliography before the text, markup in an affix, a citation in a heading', [[
#+PRINT_BIBLIOGRAPHY:

* Heading [cite:@doe2020]
Later [cite:see /also/ @lee19 and *more*].
- item [cite/t:@knuth84]
| cell [cite:@editors] |
]] },
  { 'no bibliography keyword: citations only', [[
Only [cite:@knuth84] here, twice [cite:@knuth84].
]] },
}

describe('citation export (compared with Emacs)', function()
  for _, backend in ipairs({ 'html', 'ascii', 'latex', 'md' }) do
    local mod = require('orgmode.export.' .. backend)
    for _, document in ipairs(documents) do
      it(backend .. ': ' .. document[1], function()
        local text = '#+BIBLIOGRAPHY: ' .. bib .. '\n#+OPTIONS: toc:nil\n' .. document[2]
        local path = H.tmp_org(text)
        local expected = H.emacs({ path, '--eval', ([[(progn (require 'oc-basic) (oracle-export "%s"))]]):format(backend) })
        expected = expected:gsub('^.-Buffer is syntactically correct\n', '')
        local ours = mod.export(vim.fn.readfile(path), { filename = path, body_only = true })
        H.eq(number_ids(expected), number_ids(ours))
      end)
    end
  end

  it('a document without citations is not touched', function()
    local out = require('orgmode.export.html').export({ 'Plain [cite:no key] text' }, { body_only = true })
    H.ok(out:find('[cite:no key]', 1, true), out)
  end)
end)

describe('citation commands', function()
  local function open(text)
    vim.cmd('silent! %bwipeout!')
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org('#+BIBLIOGRAPHY: ' .. bib .. '\n' .. text)))
  end

  local function choose(key)
    local before = Cite._select
    Cite._select = function(items, opts, on_choice)
      H.ok(vim.tbl_contains(items, key), 'key not offered: ' .. key)
      H.ok(opts.format_item(key):find(key, 1, true))
      on_choice(key)
    end
    Cite.insert()
    Cite._select = before
  end

  it('inserts a citation at the cursor', function()
    open('Some text\n')
    vim.api.nvim_win_set_cursor(0, { 2, 8 })
    choose('doe2020')
    H.eq('Some text[cite:@doe2020]', vim.api.nvim_get_current_line())
  end)

  it('inserts on an empty line', function()
    open('\n')
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    choose('knuth84')
    H.eq('[cite:@knuth84]', vim.api.nvim_get_current_line())
  end)

  it('inside a citation the key is added to it', function()
    open('See [cite:@doe2020] now\n')
    vim.api.nvim_win_set_cursor(0, { 2, 8 })
    choose('lee19')
    H.eq('See [cite:@doe2020;@lee19] now', vim.api.nvim_get_current_line())
  end)

  it('describes an entry for the list', function()
    local entries = Bibtex.read(bib)
    H.eq('knuth84  Donald E. Knuth (1984) The \\TeXbook', Cite.describe(entries.knuth84))
    H.eq('editors  Smith, Ann and Jones, Bob (1999) A Report Over Lines', Cite.describe(entries.editors))
  end)

  it('knows the key under the cursor', function()
    open('See [cite:@doe2020;@lee19] now\n')
    vim.api.nvim_win_set_cursor(0, { 2, 21 })
    H.eq('lee19', (Cite.at_cursor()))
    vim.api.nvim_win_set_cursor(0, { 2, 5 })
    H.eq('doe2020', (Cite.at_cursor()))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    H.eq(nil, (Cite.at_cursor()))
  end)

  it('open at point goes to the entry in the bibliography', function()
    open('See [cite:@doe2020;@lee19] now\n')
    vim.api.nvim_win_set_cursor(0, { 2, 21 })
    require('orgmode').action('org_mappings.open_at_point')
    H.eq(bib, vim.api.nvim_buf_get_name(0))
    H.ok(vim.api.nvim_get_current_line():find('lee19', 1, true))
  end)

  it('an unknown key is reported and nothing opens', function()
    open('See [cite:@nokey] now\n')
    vim.api.nvim_win_set_cursor(0, { 2, 8 })
    local name = vim.api.nvim_buf_get_name(0)
    H.eq(true, Cite.follow())
    H.eq(name, vim.api.nvim_buf_get_name(0))
  end)

  it('without a bibliography inserting says so; the key is mapped', function()
    vim.cmd('silent! %bwipeout!')
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org('text\n')))
    local called = false
    local before = Cite._select
    Cite._select = function()
      called = true
    end
    Cite.insert()
    Cite._select = before
    H.ok(not called)
    local found = false
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, 'n')) do
      if (map.desc or '') == 'org cite insert' then
        found = true
      end
    end
    H.ok(found)
  end)
end)
