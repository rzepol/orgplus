-- LaTeX export, compared with Emacs's (ox-latex).
local H = require('tests.helpers')
local Latex = require('orgmode.export.latex')
local Export = require('orgmode.export')

local fixtures = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h') .. '/fixtures/export/'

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

local function same_as_emacs(path, line)
  local expected = H.emacs({ path, '--eval', line and ('(oracle-export "latex" %d)'):format(line) or '(oracle-export "latex")' })
  local ours = Latex.export(vim.fn.readfile(path), { filename = path, body_only = true, subtree = line })
  H.eq(number_ids(expected), number_ids(ours))
end

local function compare(text)
  same_as_emacs(H.tmp_org(text))
end

local function without_date(text)
  -- the plugin ends the file with a newline, which Emacs adds when it saves
  return (text:gsub('^%% Created[^\n]*\n', ''):gsub('\n*$', ''))
end

local function same_document(text)
  local path = H.tmp_org(text)
  local expected = H.emacs({ path, '--eval', '(oracle-export-document "latex")' })
  local ours = Latex.export(vim.fn.readfile(path), { filename = path })
  H.eq(number_ids(without_date(expected)), number_ids(without_date(ours)))
end

local function body(text)
  return (Latex.export(vim.split(text, '\n', { plain = true }), { body_only = true }))
end

describe('export to LaTeX: compared with Emacs', function()
  for _, index in ipairs({ 1, 2, 3, 5, 6, 7, 8 }) do
    it(('sample %d'):format(index), function()
      same_as_emacs(fixtures .. ('sample%d.org'):format(index))
    end)
  end

  it('sample 4, without its picture on the web (Emacs would fetch it)', function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    for _, name in ipairs({ 'inc.org', 'inc.txt' }) do
      vim.fn.writefile(vim.fn.readfile(fixtures .. name), dir .. '/' .. name)
    end
    local lines = vim.fn.readfile(fixtures .. 'sample4.org')
    for index, line in ipairs(lines) do
      lines[index] = line:gsub('%[%[https://example%.com/pic%.png%]%]', '[[https://example.com/pic.txt]]')
    end
    vim.fn.writefile(lines, dir .. '/sample4.org')
    same_as_emacs(dir .. '/sample4.org')
  end)

  it('headings: class, levels, alternative title, footnote in a title, unnumbered', function()
    compare([==[
#+OPTIONS: toc:nil H:2 num:2 pri:t
#+LATEX_CLASS: report
* TODO [#A] One [fn:1] :a_b:
:PROPERTIES:
:CUSTOM_ID: one
:ALT_TITLE: Short
:END:

Text after blank. 100% & more # x ~ y ^ z {braces} \ back LaTeX and TeX.
[bracket] start. =verb -- a_b ~ \x ^= ~code {}~

** Two
*** Three low
text
*** [X] bracket low
* Unnumbered
:PROPERTIES:
:UNNUMBERED: t
:END:
* Toc one
:PROPERTIES:
:UNNUMBERED: toc
:END:
See [[#one]] and [[#one][desc]] and [[Two]] and [[*Unnumbered]].

[fn:1] Note in title.
]==])
  end)

  it('tables, pictures, quotes and lists with their attributes', function()
    compare([==[
#+OPTIONS: toc:nil
#+CAPTION: Cap *b*
#+NAME: t1
#+ATTR_LATEX: :environment longtable :align l|r
| a | b |
|---+---|
| 1 | 2 |

| <l> | <c> | <r> |
| x[fn:1] | 1 | y |
| 3 | 4 | 5 |

#+ATTR_LATEX: :float t :placement [H]
| q |

#+ATTR_LATEX: :width 5cm
[[file:a.png]]

#+CAPTION: Fig
#+NAME: f1
#+ATTR_LATEX: :float wrap
[[file:b.jpg]]

#+ATTR_LATEX: :scale 0.5 :center nil
[[file:c.pdf]]

[[file:d.svg]] [[file:e.tikz]] [[file:/abs/f.png][described]] [[file:g.png][file:h.png]]

#+ATTR_LATEX: :options [x]
#+begin_quote
Q
#+end_quote

#+ATTR_LATEX: :environment lstlisting
#+begin_example
ex
#+end_example

1. one
   a. not
2. [@7] seven
   1. [@3] three
      - [X] box :: tag
- [ ] un
- [bracket] item
- tag[fn:2] :: desc

[fn:1] In table.

[fn:2] In tag.
]==])
  end)

  it('planning, clocks, line breaks, raw LaTeX, contents lists', function()
    compare([==[
#+OPTIONS: toc:nil \n:t p:t c:t d:t <:t
* DONE Head
CLOSED: [2030-01-02 Wed 10:00] SCHEDULED: <2030-01-01 Tue>
:PROPERTIES:
:X: 1
:END:
:LOGBOOK:
CLOCK: [2030-01-01 Tue 09:00]--[2030-01-01 Tue 10:30] =>  1:30
:END:
Line one
line two [2/3] [50%]

#+LATEX: \newpage
#+begin_export latex
\raw
#+end_export
#+begin_export html
<no>
#+end_export
@@latex:\x@@ and <<<radio>>> other.

#+TOC: tables
#+TOC: listings
#+TOC: headlines 2

#+begin_center
C *b*
#+end_center

#+begin_note
Special
#+end_note

\begin{equation}
x
\end{equation}
]==])
  end)

  it('characters that mean something in LaTeX', function()
    compare('#+OPTIONS: toc:nil\n100% & more # x ~ y ^ z {braces} \\ back $ dollar _ under. LaTeX and TeX and aTeX.\n\n=verb -- << >> a_b ~ \\x ^= ~code {} % $ & #~\n\n[starts with a bracket] and [another].\n')
  end)

  it('special strings can be switched off', function()
    compare('#+OPTIONS: toc:nil -:nil\nDots... dash -- and --- and a\\-b and \\ alone.\n')
  end)

  it('footnotes: repeated, nested, in a table, in a list tag, two in a row', function()
    compare('#+OPTIONS: toc:nil\nA[fn:1] b[fn:1] c[fn:2][fn:3] d[fn::inline].\n\n| cell[fn:4] |\n\n- tag[fn:5] :: desc\n\n[fn:1] One.\n\n[fn:2] Two with nested[fn:6].\n\n[fn:3] Three.\n\n  More three.\n\n[fn:4] Four.\n\n[fn:5] Five.\n\n[fn:6] Six.\n')
  end)

  it('links: files, mail, the web, headings by number or title, targets', function()
    compare('#+OPTIONS: toc:nil\n* One\n:PROPERTIES:\n:CUSTOM_ID: c1\n:ID: id-1\n:END:\n[[file:a.org][a]] [[file:b.txt]] [[file:/abs/c.txt]] [[mailto:x@y.z]] [[https://e.com/a_b%20c#d][web]] https://e.com/x_y\n* Two\n:PROPERTIES:\n:UNNUMBERED: t\n:END:\n<<here>> See [[#c1]] [[id:id-1]] [[Two]] [[*Two][two]] [[here]] [[here][there]].\n')
  end)

  it('broken links marked or dropped', function()
    compare('#+OPTIONS: toc:nil broken-links:mark\nA [[gone]] b.\n')
    compare('#+OPTIONS: toc:nil broken-links:t\nA [[gone]] b.\n')
  end)

  it('verse: line ends, empty lines, indentation', function()
    compare('#+OPTIONS: toc:nil\n#+begin_verse\nOne\n  two *bold* more\n\n\n    three\nfour\n#+end_verse\n')
  end)

  it('mathematics', function()
    compare('#+OPTIONS: toc:nil\nInline \\(a_1\\) and $b^2$, display \\[c\\] and $$d$$, \\frac{1}{2}[x] and \\alpha \\to \\pi{}r.\n\n\\begin{align}\nx &= y\n\\end{align}\n')
  end)

  it('code: numbered lines, captions, names, results', function()
    compare('#+OPTIONS: toc:nil\n#+begin_src sh -n 5\na\nb\n#+end_src\n\n#+begin_src sh +n\nc\n#+end_src\n\n#+CAPTION: Listing\n#+NAME: l1\n#+begin_src sh :exports code\nd\n#+end_src\n\n#+NAME: e1\n#+begin_example\ne & f\n#+end_example\n\n: fixed\n: width\n\nSee [[l1]] and [[e1]].\n')
  end)

  it('one entry', function()
    local path = H.tmp_org('#+OPTIONS: toc:nil\n* One\n* Two\ntwo text\n** Two A\na text\n*** Deep\n* Three\n')
    same_as_emacs(path, 3)
  end)

  it('options that switch things off', function()
    compare('#+OPTIONS: toc:nil *:nil ^:nil e:nil f:nil |:nil todo:nil tags:nil stat:nil\n* TODO Head [1/2] :tag:\nA *b* x^2 y_2 \\alpha n[fn:1] [50%].\n\n| t |\n\n[fn:1] Note.\n')
    compare('#+OPTIONS: toc:nil ^:{}\nA x^2 y_{2} z^{3}.\n')
  end)
  it('what an option leaves out keeps the blank after it', function()
    compare('#+OPTIONS: toc:nil f:nil stat:nil\nA n[fn:1] [50%] x. B [1/2] y [fn:1] z. [2/2] start.\n\n[fn:1] Note.\n')
  end)
end)

describe('export to LaTeX: the whole document, compared with Emacs', function()
  it('title, author, date, class options, extra headers, keywords', function()
    same_document('#+TITLE: T *b* & co\n#+OPTIONS: author:t\n#+AUTHOR: Ann _Lee_\n#+DATE: 2030-01-01\n#+LATEX_CLASS_OPTIONS: [a4paper]\n#+LATEX_HEADER: \\usepackage{x}\n#+LATEX_HEADER: \\usepackage{y}\n#+LATEX_HEADER_EXTRA: \\usepackage{z}\n#+DESCRIPTION: D 50%\n#+KEYWORDS: k1, k2\nText.\n* H\n')
  end)

  it('no title, no author: no title command', function()
    same_document('Only text.\n* H\n')
  end)

  it('subtitle, language, depth of the numbers and of the contents', function()
    same_document('#+TITLE: T\n#+SUBTITLE: Sub /i/\n#+LANGUAGE: de\n#+OPTIONS: toc:2 num:1 date:nil\nText.\n* H\n** I\n*** J\n')
  end)

  it('another class and compiler; title and contents switched off', function()
    same_document('#+TITLE: T\n#+DATE: <2030-01-01 Tue>\n#+OPTIONS: toc:nil title:nil\n#+LATEX_CLASS: report\n#+LATEX_COMPILER: xelatex\n* Part\n** Chapter\n*** Section\n')
    same_document('#+TITLE: T\n#+LATEX_CLASS: book\n#+LATEX_COMPILER: lualatex\n* Part\n')
  end)
end)

describe('export to LaTeX: without Emacs', function()
  it('a link that points nowhere keeps its text and is reported', function()
    local text, info = Latex.export({ '#+OPTIONS: toc:nil', 'See [[nowhere][the place]] and [[gone]].' }, { body_only = true })
    H.eq('See \\texttt{the place} and \\texttt{gone}.\n', text)
    H.eq({ 'nowhere', 'gone' }, info.broken)
  end)

  it('a picture on the web is a link, not a picture', function()
    H.eq('\\url{https://example.com/p.png}\n', body('#+OPTIONS: toc:nil\n[[https://example.com/p.png]]'))
  end)

  it('the document names its compiler and ends', function()
    local text = Latex.export({ '#+TITLE: T', 'x' })
    H.ok(text:match('^%% Created %d%d%d%d%-%d%d%-%d%d %a+ %d%d:%d%d\n%% Intended LaTeX compiler: pdflatex\n\\documentclass%[11pt%]{article}\n'), text)
    H.ok(text:match('\\maketitle\n\\tableofcontents\n\nx\n\\end{document}\n$'), text)
  end)
end)

describe('export to LaTeX: the commands', function()
  local saved_path = vim.env.PATH

  local function restore()
    vim.env.PATH = saved_path
    Export.scope.subtree = false
    Export.scope.body_only = false
  end

  it('writes name.tex next to the file', function()
    local path = H.tmp_org('#+TITLE: T\n* One\ntext & more\n')
    vim.cmd.edit(path)
    local target = Export.native({ extension = 'tex', quiet = true })
    H.eq(path:gsub('%.org$', '.tex'), target)
    local text = table.concat(vim.fn.readfile(target), '\n')
    H.ok(text:find('\\section{One}', 1, true), text)
    H.ok(text:find('text \\& more', 1, true), text)
  end)

  it('the command for a PDF: latexmk when there is one, or the compiler twice', function()
    local bin = vim.fn.tempname()
    vim.fn.mkdir(bin, 'p')
    vim.env.PATH = bin
    local command, reason = Export._pdf_command('/tmp/dir/a.tex', 'xelatex')
    H.eq(nil, command)
    H.eq('Neither latexmk nor xelatex is installed', reason)
    vim.fn.writefile({ '#!/bin/sh' }, bin .. '/xelatex')
    vim.fn.setfperm(bin .. '/xelatex', 'rwxr-xr-x')
    command = Export._pdf_command('/tmp/dir/a.tex', 'xelatex')
    H.eq('sh', command[1])
    H.eq(2, select(2, command[3]:gsub('xelatex %-interaction=nonstopmode', '')))
    vim.fn.writefile({ '#!/bin/sh' }, bin .. '/latexmk')
    vim.fn.setfperm(bin .. '/latexmk', 'rwxr-xr-x')
    H.eq({ 'latexmk', '-xelatex', '-f', '-interaction=nonstopmode', '-output-directory=/tmp/dir', '/tmp/dir/a.tex' }, Export._pdf_command('/tmp/dir/a.tex', 'xelatex'))
    H.eq('-pdf', Export._pdf_command('/tmp/dir/a.tex', 'pdflatex')[2])
    restore()
  end)

  it('a PDF: the LaTeX file is written whole, then compiled', function()
    local bin = vim.fn.tempname()
    vim.fn.mkdir(bin, 'p')
    -- a stand-in that records its arguments and writes the PDF
    vim.fn.writefile({
      '#!/bin/sh',
      'for last; do :; done',
      'echo "$@" > "${last%.tex}.args"',
      'echo pdf > "${last%.tex}.pdf"',
    }, bin .. '/latexmk')
    vim.fn.setfperm(bin .. '/latexmk', 'rwxr-xr-x')
    vim.env.PATH = bin .. ':' .. saved_path
    local path = H.tmp_org('#+TITLE: T\n#+LATEX_COMPILER: lualatex\n* One\n')
    vim.cmd.edit(path)
    Export.scope.body_only = true
    local done
    Export.native_pdf({
      on_done = function(target)
        done = target or false
      end,
    })
    vim.wait(5000, function()
      return done ~= nil
    end)
    H.eq(path:gsub('%.org$', '.pdf'), done)
    H.eq({ 'pdf' }, vim.fn.readfile(done))
    H.ok(vim.fn.readfile((path:gsub('%.org$', '.args')))[1]:match('^%-lualatex %-f '))
    -- the whole document, though only the body was asked for
    H.ok(table.concat(vim.fn.readfile((path:gsub('%.org$', '.tex'))), '\n'):find('\\begin{document}', 1, true))
    H.eq(true, Export.scope.body_only)
    restore()
  end)

  it('a PDF without LaTeX on the machine: says so and keeps the LaTeX file', function()
    local bin = vim.fn.tempname()
    vim.fn.mkdir(bin, 'p')
    vim.env.PATH = bin
    local path = H.tmp_org('* One\n')
    vim.cmd.edit(path)
    local messages = H.capture_messages and H.capture_messages(function()
      Export.native_pdf({})
    end)
    if not messages then
      Export.native_pdf({})
      messages = vim.fn.execute('messages')
    end
    H.ok(tostring(type(messages) == 'table' and table.concat(messages, '\n') or messages):find('Neither latexmk nor pdflatex is installed', 1, true))
    H.eq(1, vim.fn.filereadable((path:gsub('%.org$', '.tex'))))
    restore()
  end)
end)

describe('latex export: booktabs, listings and minted (vs Emacs)', function()
  local config = require('orgmode.config')
  local path = fixtures .. 'latex_packages.org'

  local function compare(setup, apply)
    local saved = { config.org_latex_tables_booktabs, config.org_latex_src_block_backend }
    apply()
    local ok, ours = pcall(Latex.export, vim.fn.readfile(path), { filename = path, body_only = true })
    config.org_latex_tables_booktabs, config.org_latex_src_block_backend = saved[1], saved[2]
    assert(ok, ours)
    local expected = H.emacs({ path, '--eval', ('(progn (require (quote ox-latex)) %s (oracle-export "latex"))'):format(setup) })
    H.eq(number_ids(expected), number_ids(ours))
  end

  it('booktabs rules', function()
    compare('(setq org-latex-tables-booktabs t)', function()
      config.org_latex_tables_booktabs = true
    end)
  end)

  it('listings', function()
    compare("(setq org-latex-src-block-backend 'listings)", function()
      config.org_latex_src_block_backend = 'listings'
    end)
  end)

  it('minted', function()
    compare("(setq org-latex-src-block-backend 'minted)", function()
      config.org_latex_src_block_backend = 'minted'
    end)
  end)

  it('booktabs and minted together', function()
    compare("(setq org-latex-tables-booktabs t org-latex-src-block-backend 'minted)", function()
      config.org_latex_tables_booktabs = true
      config.org_latex_src_block_backend = 'minted'
    end)
  end)

  it('the defaults: plain rules and verbatim', function()
    compare('', function() end)
  end)

  it('a whole document loads the packages it uses, once', function()
    local saved = { config.org_latex_tables_booktabs, config.org_latex_src_block_backend }
    config.org_latex_tables_booktabs, config.org_latex_src_block_backend = true, 'minted'
    local text = Latex.export({ '| a |', '', '#+begin_src sh', 'ls', '#+end_src' }, {})
    local with_header = Latex.export({ '#+LATEX_HEADER: \\usepackage[newfloat]{minted}', '#+begin_src sh', 'ls', '#+end_src' }, {})
    local plain = Latex.export({ 'Text.' }, {})
    config.org_latex_tables_booktabs, config.org_latex_src_block_backend = saved[1], saved[2]
    H.ok(text:find('\\usepackage{booktabs}\n\\usepackage{minted}', 1, true), text)
    H.ok(not with_header:find('\\usepackage{minted}', 1, true), with_header)
    H.ok(not plain:find('booktabs', 1, true) and not plain:find('minted', 1, true))
  end)
end)
