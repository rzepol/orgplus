-- LaTeX export, compiled with the LaTeX on the machine. The other specs
-- compare the text with Emacs; this one checks that a real compiler takes it.
local H = require('tests.helpers')
local Latex = require('orgmode.export.latex')
local Beamer = require('orgmode.export.beamer')
local Export = require('orgmode.export')
local config = require('orgmode.config')

local function installed(...)
  for _, name in ipairs({ ... }) do
    if vim.fn.executable(name) ~= 1 then
      return false
    end
  end
  return true
end

local function has_package(file)
  return vim.trim(vim.fn.system({ 'kpsewhich', file })) ~= ''
end

local ready = installed('latexmk', 'pdflatex', 'kpsewhich') and has_package('wrapfig.sty') and has_package('ulem.sty') and has_package('capt-of.sty')

local bib = [==[
@book{knuth84, author = {Donald E. Knuth}, title = {The TeXbook}, year = {1984}, publisher = {Addison-Wesley}}
@article{lamport86, author = {Leslie Lamport}, title = {LaTeX}, journal = {J}, year = {1986}}
]==]

---Compile LaTeX text; the pages of the PDF, or nil and the errors.
---@param text string
---@param opts? { files?: table<string, string>, flags?: string[] }
local function compile(text, opts)
  opts = opts or {}
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  H.write(dir .. '/doc.tex', text)
  for name, contents in pairs(opts.files or {}) do
    H.write(dir .. '/' .. name, contents)
  end
  local command = { 'latexmk', '-pdf', '-interaction=nonstopmode', '-halt-on-error' }
  vim.list_extend(command, opts.flags or {})
  table.insert(command, 'doc.tex')
  local result = vim.system(command, { cwd = dir, text = true }):wait(180000)
  local log = vim.fn.filereadable(dir .. '/doc.log') == 1 and table.concat(vim.fn.readfile(dir .. '/doc.log'), '\n') or ''
  if result.code ~= 0 or vim.fn.filereadable(dir .. '/doc.pdf') ~= 1 then
    local errors = {}
    for line in log:gmatch('[^\n]+') do
      if line:match('^!') or line:match('^l%.%d+') then
        table.insert(errors, line)
      end
    end
    return nil, table.concat(errors, '\n') .. '\n' .. (result.stderr or ''):sub(-400), log
  end
  -- With -xelatex, latexmk converts the logged XDV output to the PDF checked above.
  local pages = log:match('Output written on doc%.pdf %((%d+) page')
    or log:match('Output written on doc%.xdv %((%d+) page')
  return tonumber(pages) or 0, nil, log
end

local function compiles(text, opts)
  local pages, errors, log = compile(text, opts)
  H.ok(pages and pages > 0, tostring(errors))
  return pages, log
end

local function guarded(fn, ...)
  local needs = { ... }
  return function()
    if not ready then
      return pending('needs latexmk, pdflatex and the packages an export loads')
    end
    for _, need in ipairs(needs) do
      if not (need:match('%.') and has_package(need) or installed(need)) then
        return pending('needs ' .. need)
      end
    end
    local saved = { config.org_latex_tables_booktabs, config.org_latex_src_block_backend }
    local ok, err = pcall(fn)
    config.org_latex_tables_booktabs, config.org_latex_src_block_backend = saved[1], saved[2]
    if not ok then
      error(err, 0)
    end
  end
end

local article = [==[
#+TITLE: A document with *markup* & signs_
#+SUBTITLE: Compiled for real
#+AUTHOR: A. Writer
#+DATE: 2030-01-01
#+OPTIONS: toc:2 pri:t p:t ':t

Intro with *bold*, /italic/, _underline_, +strike+, =verbatim #$%&_{}~^\=, ~code~, a_{sub}, b^{sup}, \alpha and 50% of #1 & more_ {x} ~ ^ \ here.
A link [[https://example.com/a_b?c=1#d][with *desc*]], bare https://example.com/a%20b, and a footnote[fn:1] used twice[fn:1], inline[fn:: Inline /note/ & more.].
Math $x^2 + \alpha$ and \(a/b\) and $$\sum_{i=1}^n i$$ Dashes -- and --- and dots... "Quotes" and 'single' and it's. Line\\
break. A target <<here>> and [[here][link to it]] and [[*Second][the second]] and [[#custom]] and [[tab-one]] and [[code-one]].

\begin{align}
a &= b \\
c &= d
\end{align}

- item one
  continued
  - nested /x/
    #+begin_src sh
    echo $HOME & exit
    #+end_src
- [X] done
- [ ] open
- [-] partly

Ordered:
1. first
2. second
5. [@5] fifth

Terms:
- Term :: description
- Other [x] :: more

#+NAME: tab-one
#+CAPTION: A table with a /caption/ & a sign
| Name | N | % |
|------+---+---|
| / | < | > |
| a_b | 1 | 10% |
| c&d | 2 | #3 |

#+ATTR_LATEX: :environment longtable :align l|r
| long | table |
|------+-------|
| a    | 1     |

#+begin_quote
Quoted *words* & more.
#+end_quote

#+begin_center
Centred.
#+end_center

#+begin_verse
Line one
   indented two

new stanza
#+end_verse

#+NAME: code-one
#+CAPTION: Some code
#+begin_src python -n
print("{}%".format(1))  # comment \ backslash
#+end_src

#+begin_example
plain *text* \end{nothing} % $ # & _ { } ~ ^
#+end_example

: fixed width

-----

#+LATEX: \textsc{raw latex line}

#+begin_export latex
\fbox{export block}
#+end_export

* TODO [#A] First heading with $math$ & signs_                      :tag:other_tag:
SCHEDULED: <2030-01-02 Wed>
Text under first[fn:2].
** Sub heading
:PROPERTIES:
:CUSTOM_ID: custom
:END:
Sub text.
*** Third
**** Fourth, below the headings
Deep text.
**** Another deep one
* Second
:PROPERTIES:
:UNNUMBERED: t
:END:
Unnumbered text.
* DONE Third heading with ~code~ and #hash

[fn:1] The /note/ text with 100% & more.

[fn:2] A second note with a table of its own words.
]==]

describe('latex compile: documents', function()
  it('an article with every common construct', guarded(function()
    local pages = compiles((Latex.export(vim.split(article, '\n', { plain = true }), { todo_keywords = { TODO = false, DONE = true } })))
    H.ok(pages >= 2)
  end))

  it('the classes report and book', guarded(function()
    for _, class in ipairs({ 'report', 'book' }) do
      compiles((Latex.export({ '#+TITLE: T', '#+LATEX_CLASS: ' .. class, '* Part', '** Chapter', '*** Section', 'Text.', '**** Sub', 'More.' }, {})))
    end
  end))

  it('xelatex and lualatex, as #+LATEX_COMPILER: names them', guarded(function()
    local tried = 0
    for _, compiler in ipairs({ 'xelatex', 'lualatex' }) do
      -- the program is often there without its format or its font loader
      local flag = compiler == 'xelatex' and '-xelatex' or '-lualatex'
      local works = installed(compiler) and compile('\\documentclass{article}\\usepackage{fontspec}\\begin{document}Hi\\end{document}\n', { flags = { flag } }) ~= nil
      if works then
        tried = tried + 1
        local text = Latex.export({ '#+TITLE: Ünïcödé', '#+LATEX_COMPILER: ' .. compiler, '* One', 'Text with \\alpha and “quotes”.' }, {})
        compiles(text, { flags = { flag } })
      end
    end
    if tried == 0 then
      return pending('needs a working xelatex or lualatex')
    end
  end))

  it('a local table of contents loads titletoc', guarded(function()
    local text = Latex.export({ '* One', '#+TOC: headlines 1 local', '** A', 'a', '** B', 'b', '* Two' }, {})
    H.ok(text:find('\\usepackage{titletoc}', 1, true), text)
    compiles(text)
  end, 'titletoc.sty'))

  it('pictures: alone, with a caption, wrapped and sideways', guarded(function()
    -- a picture LaTeX can read without another program
    local picture = '%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 20 10]>>endobj\ntrailer<</Root 1 0 R>>\n'
    local text = Latex.export({
      '[[file:pic.pdf]]', '',
      '#+CAPTION: A picture', '#+NAME: fig-a', '#+ATTR_LATEX: :width 3cm', '[[file:pic.pdf]]', '',
      '#+CAPTION: Wrapped', '#+ATTR_LATEX: :float wrap :width 2cm', '[[file:pic.pdf]]', '',
      'Text beside it, see [[fig-a]].', '',
      '#+CAPTION: Sideways', '#+ATTR_LATEX: :float sideways', '[[file:pic.pdf]]',
    }, {})
    compiles(text, { files = { ['pic.pdf'] = picture } })
  end))

  it('special blocks compile once their environment is defined', guarded(function()
    local text = Latex.export({ '#+LATEX_HEADER: \\newenvironment{note}{\\begin{quote}\\textbf{Note.} }{\\end{quote}}', '#+begin_note', 'Mind this.', '#+end_note' }, {})
    compiles(text)
  end))
end)

describe('latex compile: tables and code', function()
  local lines = vim.fn.readfile(vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h') .. '/fixtures/export/latex_packages.org')

  it('booktabs', guarded(function()
    config.org_latex_tables_booktabs = true
    local text = Latex.export(lines, {})
    H.ok(text:find('\\usepackage{booktabs}', 1, true))
    compiles(text)
  end, 'booktabs.sty'))

  it('listings', guarded(function()
    config.org_latex_src_block_backend = 'listings'
    -- listings has no language of the name nolang
    local kept = {}
    local skip = false
    for _, line in ipairs(lines) do
      if line:match('^#%+begin_src nolang') then
        skip = true
      end
      if not skip then
        table.insert(kept, line)
      end
      if skip and line:match('^#%+end_src') then
        skip = false
      end
    end
    compiles((Latex.export(kept, {})))
  end, 'listings.sty'))

  it('minted, which runs a program to colour the code', guarded(function()
    config.org_latex_src_block_backend = 'minted'
    local kept = {}
    local skip = false
    for _, line in ipairs(lines) do
      if line:match('^#%+begin_src nolang') then
        skip = true
      end
      if not skip then
        table.insert(kept, line)
      end
      if skip and line:match('^#%+end_src') then
        skip = false
      end
    end
    compiles((Latex.export(kept, {})), { flags = { '-shell-escape' } })
  end, 'minted.sty', 'pygmentize'))
end)

describe('latex compile: citations', function()
  local function document(processor)
    return vim.split(('#+TITLE: T\n#+OPTIONS: toc:nil\n#+BIBLIOGRAPHY: refs.bib\n#+CITE_EXPORT: %s\n\nPlain [cite:@knuth84]. Text [cite/t:@lamport86 p. 3]. Several [cite:see @knuth84; @lamport86]. Author [cite/a:@knuth84]. Year [cite/na:@knuth84]. Nocite [cite/n:@lamport86].\n\n#+PRINT_BIBLIOGRAPHY:\n'):format(processor), '\n', { plain = true })
  end

  it('natbib, with BibTeX', guarded(function()
    local text = Latex.export(document('natbib plainnat'), {})
    local _, log = compiles(text, { files = { ['refs.bib'] = bib } })
    H.ok(not log:find('Citation `knuth84\' on page %d+ undefined'), 'a citation stayed undefined')
  end, 'natbib.sty', 'bibtex'))

  it('biblatex, with biber', guarded(function()
    local text = Latex.export(document('biblatex'), {})
    local _, log = compiles(text, { files = { ['refs.bib'] = bib } })
    H.ok(not log:find('Citation \'knuth84\' on page %d+ undefined'), 'a citation stayed undefined')
  end, 'biblatex.sty', 'biber'))
end)

describe('latex compile: Beamer', function()
  local talk = {
    '#+TITLE: A talk', '#+AUTHOR: A. Writer', '#+OPTIONS: H:2 toc:t', '#+BEAMER_THEME: Madrid',
    '* Part one',
    '** First frame', '- point *one*', '- point two', '',
    '*** A block', 'Inside the block with $x^2$.',
    '*** An alert                                               :B_alertblock:', ':PROPERTIES:', ':BEAMER_env: alertblock', ':END:', 'Careful.',
    '** Columns', '*** Left', ':PROPERTIES:', ':BEAMER_col: 0.5', ':END:', 'Left text.',
    '*** Right', ':PROPERTIES:', ':BEAMER_col: 0.5', ':END:', 'Right text.',
    '** Code, which makes the frame fragile', '#+begin_src python', 'print(1)', '#+end_src',
    '** Overlays', '#+ATTR_BEAMER: :overlay <+->', '- one', '- two',
    '* Part two', '** Last frame', 'Text[fn:: a note].',
  }

  it('a talk with blocks, columns, code and overlays', guarded(function()
    local pages = compiles((Beamer.export(talk, {})))
    H.ok(pages >= 6, tostring(pages))
  end, 'beamer.cls'))
end)

describe('latex compile: from the menu', function()
  it('a PDF is made beside the org file', guarded(function()
    local path = H.tmp_org('#+TITLE: T\n* One\nText with \\alpha.\n')
    vim.cmd.edit(path)
    local done
    Export.native_pdf({
      on_done = function(target)
        done = target or false
      end,
    })
    vim.wait(120000, function()
      return done ~= nil
    end)
    H.eq(path:gsub('%.org$', '.pdf'), done)
    H.eq('%PDF', vim.fn.readfile(done, 'b', 1)[1]:sub(1, 4))
  end))
end)
