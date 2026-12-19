-- Plain text export, compared with Emacs's (ox-ascii).
local H = require('tests.helpers')
local Ascii = require('orgmode.export.ascii')
local Export = require('orgmode.export')

local fixtures = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h') .. '/fixtures/export/'

local function same_as_emacs(path, line)
  local expected = H.emacs({ path, '--eval', line and ('(oracle-export "ascii" %d)'):format(line) or '(oracle-export "ascii")' })
  local ours = Ascii.export(vim.fn.readfile(path), { filename = path, body_only = true, subtree = line })
  H.eq(expected, ours)
end

local function compare(text)
  same_as_emacs(H.tmp_org(text))
end

local function same_document(text)
  local path = H.tmp_org(text)
  local expected = H.emacs({ path, '--eval', '(oracle-export-document "ascii")' })
  local ours = Ascii.export(vim.fn.readfile(path), { filename = path })
  H.eq(expected, ours)
end

local function body(text)
  return (Ascii.export(vim.split(text, '\n', { plain = true }), { body_only = true }))
end

describe('export to plain text: compared with Emacs', function()
  for index = 1, 8 do
    it(('sample %d'):format(index), function()
      same_as_emacs(fixtures .. ('sample%d.org'):format(index))
    end)
  end

  it('filling: sentence ends, long words, lists, quotes, centred text, low-level headings', function()
    compare([==[
#+OPTIONS: toc:nil
This is a long paragraph that needs to be filled by the exporter because it is much wider than seventy-two characters. It has sentences. Short ones. And one that ends at a line end.
The next line starts here and goes on for a while so that it wraps again somewhere in the middle of things, e.g. after an abbreviation or a question?  Two spaces follow that.   Three here.
Averyveryveryveryveryveryveryveryveryveryveryveryveryveryveryveryveryveryverylongwordthatcannotbebroken at all.

* Heading with a [[https://example.com][link]] and a very long title that goes past the end of the line width :tag:
A paragraph under a heading is two columns narrower, so the wrapping differs from that of the first section. See [[https://example.com/a][first]] and [[https://example.com/a][first]] again and [[https://example.com/with/a/very/long/path/that/goes/on/and/on/for/more/than/the/width][a second link with a long description that wraps]].

- A list item with enough text to be wrapped inside the item, where the following lines are indented under the text.
  - A nested item, also long enough to need wrapping at the width that remains for it here.
    1. Deeper and numbered, still with a long line of words that will be wrapped once more.
    10. [X] Tenth with a box and more words to fill the line until it has to break somewhere.
- term :: Not descriptive here because the first item has no term in this list of things.

- Term one :: A description that is long enough to be wrapped under the term with the margin of six.
- [ ] Term two :: Short.

  Second paragraph of the description.

#+begin_quote
A quote with a long line of text that will be wrapped at the narrower width of a quote block, which loses twelve columns.

- and a list inside the quote with a long line that wraps as well at some point here
#+end_quote

#+begin_center
A centred paragraph that is long enough to take two lines when it is filled at the width.

| a | b |
| 1 | 2 |
#+end_center

#+begin_justifyright
Right.
#+end_justifyright

** Sub
Text.
*** Three
Three text with a long line that should wrap at seventy characters because the margin is two columns.
**** Four low with a long title
Low text that is long enough to wrap, to see which width a low-level heading gives to its text.
***** Five lower
Lower text.
]==])
  end)

  it('headings: levels, alternative title, footnote in a title, links to them', function()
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

  it('tables, pictures, lists with counters, boxes and terms', function()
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

  it('planning, clocks, kept line breaks, raw text of other formats', function()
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

  it('targets in list items and paragraphs', function()
    compare([==[
* H
1. one
2. two <<tt>> here
   - sub <<uu>> x

Para <<pp>> text.

See [[tt]] and [[tt][d1]] and [[uu]] and [[uu][d2]] and [[pp]] and [[pp][d3]].
]==])
  end)

  it('a line is not broken after a period with one blank', function()
    compare('#+OPTIONS: toc:nil\nWords words words words words words words words words words words wo e.g. something more here.\n')
    compare('#+OPTIONS: toc:nil\nWords words words words words words words words words words words word. Something more here.\n')
    compare('#+OPTIONS: toc:nil\nWords words words words words words words words words words words word!  Something more here.\n')
  end)

  it('lines of exactly the width, one more and one less', function()
    for _, count in ipairs({ 71, 72, 73 }) do
      compare('#+OPTIONS: toc:nil\n' .. ('x'):rep(count - 4) .. ' abc def\n\n' .. ('y'):rep(count) .. ' z\n')
    end
  end)

  it('links: with and without description, repeated, to files, mail, inside footnotes', function()
    compare('#+OPTIONS: toc:nil\nA [[https://e.com][one]] b [[https://e.com][one]] c [[https://e.com][two]] d [[https://e.com]] e [[file:a.org][file]] f [[mailto:x@y.z][mail]] g <https://angle.example> h doi:10.1/x i [[doi:10.1/y][paper]] j[fn:1].\n* Head [[https://h.example][in title]]\n:PROPERTIES:\n:CUSTOM_ID: h\n:END:\nText [[#h][to head]] and [[https://t.example][t]].\n\n[fn:1] Note with [[https://n.example][a link]] and [[#h][head]].\n')
  end)

  it('footnotes: several paragraphs, inline, numbered in the order of the text', function()
    compare('#+OPTIONS: toc:nil\nA[fn:b] b[fn:a] c[fn::inline one that is long enough to be wrapped at the full width of the text, which is seventy-two] d[fn:b].\n\n[fn:a] Alpha.\n\n  Second paragraph.\n\n[fn:b] Beta on\n  two lines.\n')
  end)

  it('tables: alignment by content and by cookie, rules at the top and bottom, a wide cell', function()
    compare('#+OPTIONS: toc:nil\n|---+---+---|\n| name | n | c |\n|---+---+---|\n| <l> | <r> | <c> |\n| a | 1 | x |\n| long cell here | 22 | yyy |\n|---+---+---|\n\n| *b* | [[https://e.com][l]] |\n\n| 1 | a |\n| 2 | b |\n| x | c |\n')
  end)

  it('code: boxes, numbered lines, empty lines, captions', function()
    compare('#+OPTIONS: toc:nil\n#+begin_src sh -n\na\n\nb\n#+end_src\n\n#+CAPTION: Listing one with a caption long enough to be wrapped at the width of the text for sure\n#+begin_src sh\nc\n#+end_src\n\n#+begin_example\n  indented\nnot\n#+end_example\n\n: fixed\n\n#+CAPTION: Tab\n| a |\n')
  end)

  it('verse, rules of a given width, raw text, mathematics, entities', function()
    compare('#+OPTIONS: toc:nil\n#+begin_verse\nOne\n  two *b*\n\nthree\n#+end_verse\n\n-----\n\n#+ATTR_ASCII: :width 10\n-----\n\n#+ASCII: raw line\n#+begin_export ascii\nraw block\n#+end_export\n@@ascii:snip@@ and @@html:no@@ x.\n\n\\alpha \\to \\copy $x^2$ a_b c^{d} e_{f} \\(y\\) shy\\-phen.\n\n\\begin{equation}\n  x\n\\end{equation}\n')
  end)

  it('a footnote is filled as wide as the text of the entry that defines it', function()
    local words = ('word '):rep(20)
    compare('#+OPTIONS: toc:nil\nA[fn:1] b[fn:2] c[fn:3].\n\n[fn:1] Top ' .. words .. '\n* One\n[fn:2] One ' .. words .. '\n** Two\n*** Three\n**** Four\n[fn:3] Four ' .. words .. '\n')
  end)

  it('one entry', function()
    local path = H.tmp_org('#+OPTIONS: toc:nil\n* One\n* Two\ntwo text\n** Two A\na text\n* Three\n')
    same_as_emacs(path, 3)
  end)

  it('options that switch things off', function()
    compare('#+OPTIONS: toc:nil e:nil f:nil |:nil todo:nil tags:nil stat:nil pri:nil -:nil num:nil\n* TODO [#A] Head [1/2] :tag:\nA \\alpha n[fn:1] [50%] a\\-b.\n\n| t |\n\n[fn:1] Note.\n')
    compare('#+OPTIONS: toc:nil H:1 \\n:t\n* One\nline one\nline two\n** Low\nlow text\n*** Lower\n')
  end)
end)

describe('export to plain text: the whole document, compared with Emacs', function()
  it('title block with subtitle, author, e-mail and date; contents with tags', function()
    same_document([==[
#+TITLE: A title that is rather long and will need to be filled over two lines because of its width
#+SUBTITLE: Sub
#+AUTHOR: Ann Lee
#+EMAIL: a@b.c
#+DATE: 2030-01-01
#+OPTIONS: author:t email:t
Text.
* TODO [#A] One :tag:
** Two
*** Three
* Four
:PROPERTIES:
:ALT_TITLE: Alt four
:END:
]==])
  end)

  it('no title: the date at the right; contents one level deep, no numbers', function()
    same_document([==[
#+DATE: 2030-01-01
#+OPTIONS: toc:1 num:nil author:nil
Text.
* One :tag:
** Two
]==])
  end)

  it('right-justified block, local contents, lists of listings and tables', function()
    same_document([==[
#+TITLE: Short
#+OPTIONS: toc:nil author:nil date:nil
#+begin_JUSTIFYRIGHT
Right.
#+end_JUSTIFYRIGHT
* One
#+TOC: headlines 1 local
** Two
#+CAPTION: A listing
#+begin_src sh
x
#+end_src
#+TOC: listings
#+TOC: tables
]==])
  end)

  it('no title: the author alone', function()
    same_document([==[
#+AUTHOR: Ann
#+OPTIONS: author:t toc:nil
Text.
]==])
  end)

end)

describe('export to plain text: without Emacs', function()
  it('filling', function()
    local info = { options = {} }
    H.eq('aaa bbb\nccc', Ascii.fill('aaa bbb ccc', 8, info))
    H.eq('aaa bbb\nccc\n', Ascii.fill('aaa\nbbb   ccc\n', 8, info))
    -- a sentence that ended a line keeps two blanks
    H.eq('One.  Two', Ascii.fill('One.\nTwo', 20, info))
    -- no break after a period with one blank
    H.eq('aa\nb. ccc', Ascii.fill('aa b. ccc', 6, info))
    H.eq('toolongword\nx', Ascii.fill('toolongword x', 5, info))
    H.eq('\t  ab', Ascii.fill('ab', 22, info, 'center'))
  end)

  it('a link that points nowhere keeps its text and is reported', function()
    local text, info = Ascii.export({ '#+OPTIONS: toc:nil', 'See [[nowhere][the place]] and [[gone]].' }, { body_only = true })
    H.eq('See [the place] and gone.\n', text)
    H.eq({ 'nowhere', 'gone' }, info.broken)
  end)

  it('wide characters count as two columns', function()
    local text = body('#+OPTIONS: toc:nil\n* 日本語\n')
    H.eq('1 日本語\n========\n', text)
  end)
end)

describe('export to plain text: the command', function()
  it('writes name.txt next to the file', function()
    local path = H.tmp_org('#+TITLE: T\n#+OPTIONS: toc:nil\n* One\ntext\n')
    vim.cmd.edit(path)
    local target = Export.native({ extension = 'txt', quiet = true })
    H.eq(path:gsub('%.org$', '.txt'), target)
    local text = table.concat(vim.fn.readfile(target), '\n')
    H.ok(text:find('1 One\n=====\n\n  text', 1, true), text)
    H.ok(text:find('T\n', 1, true), text)
  end)
end)

describe('export to plain text: UTF-8 and Latin-1, compared with Emacs', function()
  local function same(text, charset, whole)
    local path = H.tmp_org(text)
    local form = whole and '(oracle-export-document "ascii")' or '(oracle-export "ascii")'
    local expected = H.emacs({ path, '--eval', ("(progn (require 'ox-ascii) (setq org-ascii-charset '%s) %s)"):format(charset, form) })
    local ours = Ascii.export(vim.fn.readfile(path), { filename = path, charset = charset, body_only = not whole })
    H.eq(expected, ours)
  end

  local document = [==[
#+TITLE: Sample doc
#+SUBTITLE: With a subtitle
#+DATE: 2030-01-01
#+OPTIONS: toc:t H:4

* First heading
Some /text/ with \alpha, \Agrave{} and \euro{}, a footnote[fn:1], dots... a dash -- and a long one --- and [[https://example.com][a link]].

- item one
  + sub item
    * sub sub
- [X] done box
- [ ] open box
- [-] partial

1. first
2. second

| a | b |
|---+---|
| 1 | 2 |

-----

#+BEGIN_QUOTE
Quoted words.
#+END_QUOTE

#+BEGIN_SRC sh
echo hi
#+END_SRC

: fixed

** TODO Sub heading                                                    :tag:
term :: description

*** Third
**** Fourth
Deep text.
***** Fifth
Deeper.
****** Sixth
Deepest.

[fn:1] The note.
]==]

  for _, charset in ipairs({ 'utf-8', 'latin1' }) do
    it('a whole document in ' .. charset, function()
      same(document, charset, true)
    end)
    it('the body of the document in ' .. charset, function()
      same(document, charset, false)
    end)
  end

  it('tables in UTF-8: with and without rules, one row, a caption', function()
    same([==[
| a | b |
| c | d |

Next.

|---+---|
| a | b |
|---+---|
| 1 | 2 |
|---+---|
| 3 | 4 |
|---+---|

Next.

#+CAPTION: One row
| only | row |
]==], 'utf-8')
  end)

  it('a list of tables and special strings switched off in UTF-8', function()
    same([==[
#+OPTIONS: -:nil
#+TOC: tables

Dots... and -- dashes stay.

#+CAPTION: A table
| a |
]==], 'utf-8')
  end)

  it('the charset comes from org_ascii_charset when none is given', function()
    local config = require('orgmode.config')
    local before = config.org_ascii_charset
    config.org_ascii_charset = 'utf-8'
    local text = Ascii.export({ '- [X] done' }, { body_only = true })
    config.org_ascii_charset = before
    H.eq('• ☑ done\n', text)
    H.eq('- [X] done\n', (Ascii.export({ '- [X] done' }, { body_only = true })))
  end)

  it('the menu entry writes UTF-8 characters to name.txt', function()
    local path = H.tmp_org('#+OPTIONS: toc:nil\n* One\n- item\n')
    vim.cmd.edit(path)
    local target = Export.native_utf8({ extension = 'txt', quiet = true })
    local text = table.concat(vim.fn.readfile(target), '\n')
    H.ok(text:find('═════', 1, true), text)
    H.ok(text:find('• item', 1, true), text)
  end)
end)

describe('export: column groups and special columns in tables, compared with Emacs', function()
  local tables = [==[
| N | N^2 | N^3 | N^4 | sqrt(n) |
|---+-----+-----+-----+---------|
| / |   < |     |   > |       < |
| 1 |   1 |   1 |   1 |       1 |
| 2 |   4 |   8 |  16 |  1.4142 |

Second, special column:

|   | Name | Val |
|---+------+-----|
| / | <    | >   |
| # | a    | 1   |
|   | b    | 2   |
| ^ | n1   | v1  |

Third:

| / | <> | < | > |
| x | a  | b | c |
|---+----+---+---|
| y | d  | e | f |

Fourth, cookies beside a special column:

|   | <r>  | <c> |
| ! | name | val |
| # | a    | b   |
| * | long | cc  |
]==]

  for _, backend in ipairs({ 'ascii', 'html', 'latex', 'md' }) do
    it('in ' .. backend, function()
      local path = H.tmp_org(tables)
      local expected = H.emacs({ path, '--eval', ('(oracle-export "%s")'):format(backend) })
      local ours = require('orgmode.export.' .. backend).export(vim.fn.readfile(path), { filename = path, body_only = true })
      H.eq(expected, ours)
    end)
  end

  it('in plain text with UTF-8 characters', function()
    local path = H.tmp_org(tables)
    local expected = H.emacs({ path, '--eval', "(progn (require 'ox-ascii) (setq org-ascii-charset 'utf-8) (oracle-export \"ascii\"))" })
    H.eq(expected, (Ascii.export(vim.fn.readfile(path), { filename = path, charset = 'utf-8', body_only = true })))
  end)
end)

describe('export: star bullets in nested lists, compared with Emacs', function()
  it('a nested star list is a list; a star right after a bullet is text', function()
    compare([==[
- one
  * nested star
  * another
    * deeper
- * not a list
- last
]==])
  end)
end)
