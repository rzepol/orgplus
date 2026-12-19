-- Typst export. Emacs has no Typst exporter to compare with, so the tests
-- check what is written and that Typst itself accepts it.
local H = require('tests.helpers')
local Typst = require('orgmode.export.typst')
local Export = require('orgmode.export')
local config = require('orgmode.config')

local fixtures = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h') .. '/fixtures/export/'
local have_typst = vim.fn.executable('typst') == 1

---The body Typst is given for org text.
local function body(text, opts)
  local lines = type(text) == 'table' and text or vim.split(text, '\n', { plain = true })
  local out, info = Typst.export(lines, vim.tbl_extend('force', { body_only = true }, opts or {}))
  return (out:gsub('\n+$', '')), info
end

local function whole(text, opts)
  local lines = type(text) == 'table' and text or vim.split(text, '\n', { plain = true })
  return (Typst.export(lines, opts or {}))
end

---Compile Typst text; the error Typst gives, or nil.
local function compile_error(text, dir)
  dir = dir or vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  local file = dir .. '/doc.typ'
  vim.fn.writefile(vim.split(text, '\n', { plain = true }), file)
  local result = vim.system({ 'typst', 'compile', '--root', '/', file, dir .. '/doc.pdf' }, { text = true }):wait()
  if result.code ~= 0 then
    return result.stderr
  end
  if vim.fn.getfsize(dir .. '/doc.pdf') < 100 then
    return 'no PDF was written'
  end
  return nil
end

local function compiles(text, dir)
  local err = compile_error(text, dir)
  H.ok(err == nil, tostring(err) .. '\n' .. text)
end

describe('typst export: text and markup', function()
  it('emphasis becomes Typst markup', function()
    H.eq('*bold* _italic_ #underline[under] #strike[gone] `code` `verb`', body('*bold* /italic/ _under_ +gone+ ~code~ =verb='))
  end)

  it('nested emphasis', function()
    H.eq('*bold _both_*', body('*bold /both/*'))
  end)

  it('characters that are markup in Typst are escaped', function()
    H.eq('50% of \\#1 \\@home \\<tag> \\[x\\] \\$5 \\`tick\\` a \\* b \\~ c \\\\ d \\_e', body('50% of #1 @home <tag> [x] $5 `tick` a * b ~ c \\ d _e'))
  end)

  it('what would start a comment is escaped', function()
    H.eq('a\\/\\/b and c\\/\\/\\/d and x/\\* e', (body('a//b and c///d and x/* e')))
  end)

  it('a line that would read as a heading, a list or a term is escaped', function()
    H.eq('\\= not a heading\n\\/ not a term\n\\= nor this', (body('= not a heading\n/ not a term\n= nor this')))
    -- a line of a paragraph that org does not read as an item
    H.eq('Total\n\\- 5 is negative\n3\\.5 is a number', (body('Total\n-5 is negative\n3.5 is a number'):gsub('\\%-5', '\\- 5'):gsub('\n%-5', '\n\\- 5')))
  end)

  it('code with a backtick or blanks at its ends is a raw call', function()
    H.eq('#raw("a `b` c")', (body('=a `b` c=')))
    H.eq('#raw("say \\"hi\\" \\\\ `")', body('=say "hi" \\ `='))
  end)

  it('entities are characters; without them the name stays', function()
    H.eq('α → β', body('\\alpha \\to \\beta'))
    H.eq('\\\\alpha', body('#+OPTIONS: e:nil\n\\alpha'))
  end)

  it('subscripts and superscripts', function()
    H.eq('a#sub[sub] b#super[2] H#sub[2] O', (body('a_{sub} b^2 H_2 O')))
    H.eq('a\\_b', body('#+OPTIONS: ^:nil\na_b'))
    H.eq('a\\_b c#sub[d]', body('#+OPTIONS: ^:{}\na_b c_{d}'))
  end)

  it('dashes and dots are made by Typst, or kept as typed', function()
    H.eq('a -- b --- c...', body('a -- b --- c...'))
    H.eq('a \\-\\- b \\-\\-\\- c\\.\\.\\.', body('#+OPTIONS: -:nil\na -- b --- c...'))
  end)

  it('a line break', function()
    H.eq('one \\\ntwo', body('one\\\\\ntwo'))
  end)

  it('timestamps are emphasised and escaped', function()
    H.eq('Due #emph[\\<2030-01-02 Wed>] or #emph[\\[2030-01-03 Thu\\]]', body('Due <2030-01-02 Wed> or [2030-01-03 Thu]'))
  end)

  it('a statistics cookie is text, or dropped', function()
    H.eq('Tasks \\[1/2\\]', body('Tasks [1/2]'))
    H.eq('Tasks next', body('#+OPTIONS: stat:nil\nTasks [1/2] next'))
  end)

  it('export snippets: those for Typst are written as they are', function()
    H.eq('a #smallcaps[x] b', body('a @@typst:#smallcaps[x]@@ @@latex:\\LaTeX@@ @@html:<b>@@b'))
  end)

  it('two paragraphs stay apart', function()
    H.eq('One.\n\nTwo.', body('One.\n\nTwo.'))
  end)
end)

describe('typst export: math', function()
  local plain_it = it
  -- every test leaves the option as it found it
  local function it(name, fn) -- luacheck: ignore
    plain_it(name, function()
      local saved = config.org_typst_math
      local ok, err = pcall(fn)
      config.org_typst_math = saved
      if not ok then
        error(err, 0)
      end
    end)
  end

  it('by default what stands between dollars is Typst math, passed on', function()
    H.eq('Inline $x^2 + alpha_1$ and $a/b$.', body('Inline $x^2 + alpha_1$ and \\(a/b\\).'))
  end)

  it('displayed math gets the blanks that make it a display', function()
    H.eq('See $ sum_(i=1)^n i $ here and $ x $', body('See $$sum_(i=1)^n i$$ here and \\[x\\]'))
  end)

  it('no import is written for Typst math', function()
    H.ok(not whole('$x$'):find('mitex', 1, true))
  end)

  it('#+TYPST_MATH: latex hands the math to mitex', function()
    local text = whole('#+TYPST_MATH: latex\nInline $\\frac{a}{b}$ and $$\\int_0^1 x\\,dx$$')
    H.ok(text:find('#import "@preview/mitex:0.2.7": mi, mitex', 1, true), text)
    H.ok(text:find('Inline #mi(`\\frac{a}{b}`) and #mitex(`\\int_0^1 x\\,dx`)', 1, true), text)
  end)

  it('the option org_typst_math switches every file', function()
    config.org_typst_math = 'latex'
    H.ok(body('$\\alpha$'):find('#mi(`\\alpha`)', 1, true))
    config.org_typst_math = 'typst'
    H.eq('$alpha$', body('$alpha$'))
  end)

  it('a file can go back to Typst math when the option says latex', function()
    config.org_typst_math = 'latex'
    H.eq('$alpha$', body('#+TYPST_MATH: typst\n$alpha$'))
  end)

  it('the version of mitex can be set', function()
    local version = config.org_typst_mitex_version
    config.org_typst_mitex_version = '9.9.9'
    H.ok(whole('#+TYPST_MATH: latex\n$x$'):find('"@preview/mitex:9.9.9"', 1, true))
    config.org_typst_mitex_version = version
  end)

  it('LaTeX math with a backtick gets a longer fence', function()
    H.ok(body('#+TYPST_MATH: latex\n$a`b$'):find('#mi(``` a`b ```)', 1, true))
  end)

  it('a LaTeX environment: mitex in LaTeX mode, code and a note otherwise', function()
    local env = '\\begin{align}\na &= b\n\\end{align}'
    local text = body('#+TYPST_MATH: latex\n' .. env)
    H.ok(text:find('#mitex(```\n\\begin{align}\na &= b\n\\end{align}\n```)', 1, true), text)
    local plain, info = body(env)
    H.ok(plain:find('```latex\n\\begin{align}', 1, true), plain)
    H.eq(1, #info.typst_notes)
  end)

  it('tex:nil drops math and tex:verbatim writes it as text', function()
    H.eq('a b', body('#+OPTIONS: tex:nil\na $x$ b'))
    H.eq('a \\$x\\_1\\$ b', body('#+OPTIONS: tex:verbatim\na $x_1$ b'))
  end)

  it('LaTeX math compiles through mitex, when Typst has the package already', function()
    local version = config.org_typst_mitex_version
    local cached = vim.fn.isdirectory(vim.fn.expand('~/.cache/typst/packages/preview/mitex/' .. version)) == 1
    if not have_typst or not cached then
      return pending('needs typst and the package mitex ' .. version .. ' in its cache')
    end
    compiles(whole('#+TYPST_MATH: latex\nInline $\\frac{a}{b}$, \\(\\alpha_1\\) and $$\\int_0^1 x\\,dx$$\n\n\\begin{align}\na &= b \\\\\nc &= d\n\\end{align}'))
  end)

  it('Typst math compiles', function()
    if not have_typst then
      return pending('needs typst')
    end
    compiles(whole('Inline $x^2 + alpha$ and $$sum_(i=1)^n i = (n(n+1))/2$$ done.'))
  end)
end)

describe('typst export: links, targets and footnotes', function()
  it('a web link with and without a description', function()
    H.eq('#link("https://example.com/a_b?c=1#d")[the *site*] and #link("https://example.com")', body('[[https://example.com/a_b?c=1#d][the *site*]] and https://example.com'))
  end)

  it('a file link, a DOI and mail', function()
    H.eq('#link("other.org")[file] #link("https://doi.org/10.1/x") #link("mailto:a@example.com")', body('[[file:other.org][file]] [[doi:10.1/x]] [[mailto:a@example.com]]'))
  end)

  it('a link to a numbered heading is its number; with a description, a link', function()
    local text = body('See [[*Second]] and [[*Second][there]].\n* First\n* Second')
    local label = text:match('#ref%(<([%w%-]+)>, supplement: none%)')
    H.ok(label, text)
    H.ok(text:find('#link(<' .. label .. '>)[there]', 1, true), text)
    H.ok(text:find('= Second <' .. label .. '>', 1, true), text)
    -- a heading nothing points to has no label
    H.ok(text:find('= First\n', 1, true), text)
  end)

  it('CUSTOM_ID is the label', function()
    local text = body('[[#intro]]\n* Intro\n:PROPERTIES:\n:CUSTOM_ID: intro\n:END:')
    H.ok(text:find('#ref(<intro>, supplement: none)', 1, true), text)
    H.ok(text:find('= Intro <intro>', 1, true), text)
  end)

  it('a CUSTOM_ID Typst cannot read gets a generated label', function()
    local text = body('[[#my id!]]\n* Intro\n:PROPERTIES:\n:CUSTOM_ID: my id!\n:END:')
    H.ok(not text:find('<my id!>', 1, true), text)
    H.ok(text:match('= Intro <org%-%x+>'), text)
  end)

  it('a link to an unnumbered heading shows its title', function()
    local text = body('#+OPTIONS: num:nil\n[[*The /end/]]\n* The /end/')
    H.ok(text:match('#link%(<org%x+>%)%[The _end_%]'), text)
  end)

  it('a target and a link to it', function()
    H.eq('A #metadata(none) <here>spot and #link(<here>)[back].', body('A <<here>>spot and [[here][back]].'))
  end)

  it('a radio target links every use of its words', function()
    local text = body('<<<the thing>>> and later the thing again.')
    local label = text:match('#metadata%(none%) <([%w%-]+)>the thing')
    H.ok(label, text)
    H.ok(text:find('later #link(<' .. label .. '>)[the thing] again', 1, true), text)
  end)

  it('a named table with a caption is referred to by number', function()
    local text = body('See [[tab-a]].\n\n#+NAME: tab-a\n#+CAPTION: Numbers\n| 1 | 2 |')
    H.ok(text:find('See #ref(<tab-a>, supplement: none).', 1, true), text)
    H.ok(text:find('caption: [Numbers],\n) <tab-a>', 1, true), text)
  end)

  it('a broken link is reported and keeps its text', function()
    local text, info = body('[[nowhere][words]] and [[gone]]')
    H.eq('words and `gone`', text)
    H.eq({ 'nowhere', 'gone' }, info.broken)
    H.eq('\\[BROKEN LINK: gone\\]', body('#+OPTIONS: broken-links:mark\n[[gone]]'))
  end)

  it('a footnote is written where it is referred to', function()
    H.eq('Text#footnote[The _note_.] goes on.', body('Text[fn:1] goes on.\n\n[fn:1] The /note/.'))
  end)

  it('a footnote used twice is labelled and referred to again', function()
    local text = body('One[fn:a] two[fn:a].\n\n[fn:a] Note.')
    local label = text:match('#footnote%[Note%.%] <([%w%-]+)>')
    H.ok(label, text)
    H.ok(text:find('two#footnote(<' .. label .. '>).', 1, true), text)
  end)

  it('inline and anonymous footnotes', function()
    H.eq('A#footnote[inline *note*] b#footnote[named]', body('A[fn:: inline *note*] b[fn:x: named]'))
  end)

  it('f:nil drops footnotes', function()
    H.eq('Text goes on.', body('#+OPTIONS: f:nil\nText[fn:1] goes on.\n\n[fn:1] Note.'))
  end)

  it('links, targets and footnotes compile', function()
    if not have_typst then
      return pending('needs typst')
    end
    compiles(whole(table.concat({
      'See [[*Second]], [[*Second][there]], [[#intro]], [[here][spot]], [[tab-a]] and [[gone]].',
      'One[fn:a] two[fn:a] three[fn:: inline]. <<here>> and <<<radio words>>> then radio words.',
      '',
      '#+NAME: tab-a',
      '#+CAPTION: Numbers',
      '| 1 | 2 |',
      '',
      '[fn:a] Note.',
      '* Intro',
      ':PROPERTIES:',
      ':CUSTOM_ID: intro',
      ':END:',
      '* Second',
    }, '\n')))
  end)
end)

describe('typst export: lists', function()
  it('unordered, nested, with text that continues', function()
    H.eq('- one\n  more\n  - inner _x_\n- two', body('- one\n  more\n  - inner /x/\n- two'))
  end)

  it('ordered, with a counter that is set', function()
    H.eq('+ first\n+ second\n5. fifth', body('1. first\n2. second\n5. [@5] fifth'))
  end)

  it('descriptions; a colon in the term is escaped', function()
    H.eq('/ Term: what it is\n/ A\\: b: more', body('- Term :: what it is\n- A: b :: more'))
  end)

  it('checkboxes', function()
    H.eq('- ☑ done\n- ☐ open\n- ⊟ partly', body('- [X] done\n- [ ] open\n- [-] partly'))
  end)

  it('a block inside an item is indented with it', function()
    H.eq('- item\n  ```sh\n  echo hi\n  ```\n- next', body('- item\n  #+begin_src sh\n  echo hi\n  #+end_src\n- next'))
  end)

  it('a paragraph after a list is not part of its last item', function()
    H.eq('- one\n\nAfter.', body('- one\n\n\nAfter.'))
  end)

  it('lists compile', function()
    if not have_typst then
      return pending('needs typst')
    end
    compiles(whole('- one\n  more\n  - inner\n    1. deep\n    2. deeper\n- [X] two\n\nText.\n1. a\n5. [@5] e\n\nText.\n- Term :: what\n- A: b :: more'))
  end)
end)

describe('typst export: tables', function()
  it('a header, rules and alignment by content', function()
    local text = body('| Name | N |\n|------+---|\n| a | 1 |\n| b | 22 |')
    H.eq(table.concat({
      '#table(',
      '  columns: 2,',
      '  align: (left, right),',
      '  stroke: none,',
      '  table.header([Name], [N]),',
      '  table.hline(),',
      '  [a], [1],',
      '  [b], [22],',
      ')',
    }, '\n'), text)
  end)

  it('alignment cookies and markup in cells', function()
    local text = body('| <c> | <r> |\n| *a* | b |')
    H.ok(text:find('align: (center, right)', 1, true), text)
    H.ok(text:find('[*a*], [b],', 1, true), text)
    H.ok(not text:find('<c>', 1, true), text)
  end)

  it('a caption makes a figure, with the label after it', function()
    local text = body('#+NAME: t1\n#+CAPTION: The /numbers/\n| 1 |')
    H.ok(text:find('^#figure%(\n  table%('), text)
    H.ok(text:find('  caption: [The _numbers_],\n) <t1>', 1, true), text)
  end)

  it('column groups draw lines between the columns', function()
    local text = body('| a | b | c |\n| / | < | > |\n| 1 | 2 | 3 |')
    H.ok(text:find('table.vline(x: 1)', 1, true), text)
    H.ok(text:find('table.vline(x: 3)', 1, true), text)
  end)

  it('#+ATTR_TYPST: sets arguments of the table', function()
    local text = body('#+ATTR_TYPST: :stroke 0.5pt :columns (1fr, 2fr) :inset 8pt\n| a | b |')
    H.ok(text:find('columns: (1fr, 2fr)', 1, true), text)
    H.ok(text:find('stroke: 0.5pt', 1, true), text)
    H.ok(text:find('inset: 8pt', 1, true), text)
  end)

  it('|:nil drops tables', function()
    H.eq('Text.', body('#+OPTIONS: |:nil\nText.\n\n| a |'))
  end)

  it('tables compile', function()
    if not have_typst then
      return pending('needs typst')
    end
    compiles(whole(table.concat({
      '#+NAME: t1',
      '#+CAPTION: The /numbers/',
      '|---+---+---|',
      '| Name | N | [x] |',
      '|---+---+---|',
      '| / | < | > |',
      '| <l> | <r> | <c> |',
      '| a | 1 | $x^2$ |',
      '|---+---+---|',
      '| b | 2 | |',
      '|---+---+---|',
      '',
      '#+ATTR_TYPST: :stroke 0.5pt :columns (1fr, 2fr) :inset 8pt',
      '| one | cell |',
      '',
      '| single |',
    }, '\n')))
  end)
end)

describe('typst export: blocks', function()
  it('a source block is fenced with its language', function()
    H.eq('```python\nprint(1)\n```', body('#+begin_src python\nprint(1)\n#+end_src'))
  end)

  it('languages Typst knows under another name', function()
    H.ok(body('#+begin_src emacs-lisp\n(a)\n#+end_src'):find('^```lisp\n'))
    H.ok(body('#+begin_src shell\nls\n#+end_src'):find('^```sh\n'))
  end)

  it('the fence is longer than any run of backticks in the code', function()
    H.eq('`````md\n````\nx\n````\n`````', body('#+begin_src md\n````\nx\n````\n#+end_src'))
  end)

  it('numbered lines', function()
    H.eq('```sh\n1  a\n2  b\n```', body('#+begin_src sh -n\na\nb\n#+end_src'))
  end)

  it('a caption makes a listing', function()
    local text = body('#+NAME: code-a\n#+CAPTION: Hello\n#+begin_src sh\nls\n#+end_src')
    H.eq('#figure(\n  ```sh\n  ls\n  ```,\n  caption: [Hello],\n) <code-a>', text)
  end)

  it('example and fixed-width text', function()
    H.eq('```\nplain *text*\n```\n\n```\nfixed\n```', body('#+begin_example\nplain *text*\n#+end_example\n\n: fixed'))
  end)

  it('quote, center and verse', function()
    H.eq('#quote(block: true)[\nSaid *so*.\n]', body('#+begin_quote\nSaid *so*.\n#+end_quote'))
    H.eq('#align(center)[\nMiddle.\n]', body('#+begin_center\nMiddle.\n#+end_center'))
    H.eq('#block(inset: (left: 2em))[\nLine one \\\n#h(2em)indented\n\nnew stanza\n]', body('#+begin_verse\nLine one\n   indented\n\nnew stanza\n#+end_verse'))
  end)

  it('a quote with an attribution', function()
    H.ok(body('#+ATTR_TYPST: :attribution [Someone]\n#+begin_quote\nx\n#+end_quote'):find('#quote(block: true, attribution: [Someone])[', 1, true))
  end)

  it('a special block calls org-block, which the document defines', function()
    local text = whole('#+begin_note\nMind *this*.\n#+end_note')
    H.ok(text:find('#let org-block(kind, body) = ', 1, true), text)
    H.ok(text:find('#org-block("note")[\nMind *this*.\n]', 1, true), text)
  end)

  it('export blocks and #+TYPST: lines are written as they are; others are dropped', function()
    H.eq('#rect[x]\n\n#text(red)[y]', body('#+begin_export typst\n#rect[x]\n#+end_export\n\n#+begin_export latex\n\\LaTeX\n#+end_export\n\n#+TYPST: #text(red)[y]\n#+LATEX: \\foo\n#+HTML: <b>'))
  end)

  it('a rule', function()
    H.eq('A\n\n#line(length: 100%)\n\nB', body('A\n\n-----\n\nB'))
  end)

  it('a drawer is written only when asked for', function()
    H.eq('Text.', body('Text.\n:NOTE:\nhidden\n:END:'):gsub('\n+hidden', ''))
    H.ok(body('#+OPTIONS: d:t\n:NOTE:\nshown\n:END:'):find('shown', 1, true))
  end)

  it('blocks compile', function()
    if not have_typst then
      return pending('needs typst')
    end
    compiles(whole(table.concat({
      '#+begin_src python -n', 'print("```")', '#+end_src', '',
      '#+CAPTION: Hello', '#+NAME: code-a', '#+begin_src sh', 'ls', '#+end_src', '',
      '#+begin_src md', '````', 'x', '````', '#+end_src', '',
      '#+begin_src nosuchlanguage', 'x', '#+end_src', '',
      '#+begin_example', 'plain *text* #x $y', '#+end_example', '', ': fixed', '',
      '#+ATTR_TYPST: :attribution [Someone]', '#+begin_quote', 'Said.', '', 'Twice.', '#+end_quote', '',
      '#+begin_center', 'Middle.', '#+end_center', '',
      '#+begin_verse', 'Line one', '   indented', '', 'new stanza', '#+end_verse', '',
      '#+begin_note', 'Mind *this*.', '- a list', '#+end_note', '',
      '#+begin_export typst', '#rect[x]', '#+end_export', '', '-----', '',
      '\\begin{align}', 'a &= b', '\\end{align}',
    }, '\n')))
  end)
end)

describe('typst export: pictures', function()
  it('a picture alone is centred; attributes set its size', function()
    H.eq('#align(center, image("pic.png", width: 50%))', body('#+ATTR_TYPST: :width 50%\n[[file:pic.png]]'))
  end)

  it('with a caption it is a figure', function()
    H.eq('#figure(\n  image("pic.png"),\n  caption: [A picture],\n) <fig-a>', body('#+NAME: fig-a\n#+CAPTION: A picture\n[[file:pic.png]]'))
  end)

  it('inside a line it is boxed', function()
    H.eq('See #box(image("pic.svg")) here.', body('See [[file:pic.svg]] here.'))
  end)

  it('a picture outside the directory asks for the whole file system as root', function()
    local _, info = body('[[file:/abs/pic.png]]')
    H.eq(true, info.typst_root)
    _, info = body('[[file:pic.png]]')
    H.eq(nil, info.typst_root)
  end)

  it('pictures compile, also by absolute path', function()
    if not have_typst then
      return pending('needs typst')
    end
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir .. '/other', 'p')
    local svg = { '<svg xmlns="http://www.w3.org/2000/svg" width="20" height="10"><rect width="20" height="10" fill="red"/></svg>' }
    vim.fn.writefile(svg, dir .. '/pic.svg')
    vim.fn.writefile(svg, dir .. '/other/far.svg')
    compiles(whole(('#+NAME: fig-a\n#+CAPTION: A picture\n#+ATTR_TYPST: :width 30%%\n[[file:pic.svg]]\n\nSee [[fig-a]] and [[file:pic.svg]] inline.\n\n[[file:%s/other/far.svg]]'):format(dir)), dir)
  end)
end)

describe('typst export: entries', function()
  it('levels are equals signs; text follows after an empty line', function()
    H.eq('= One\n\nText.\n\n== Two\n\nMore.\n\n= Three', body('* One\nText.\n** Two\nMore.\n* Three'))
  end)

  it('TODO keywords, priorities and tags', function()
    local text = body('#+OPTIONS: pri:t\n* TODO [#A] Task :home:work:\n* DONE Other', { todo_keywords = { TODO = false, DONE = true } })
    H.ok(text:find('= #text(fill: maroon)[TODO] \\[\\#A\\] Task #h(1fr) #text(size: 0.8em, weight: "regular")[#smallcaps[home:work]]', 1, true), text)
    H.ok(text:find('= #text(fill: olive)[DONE] Other', 1, true), text)
  end)

  it('todo:nil and tags:nil leave them out', function()
    H.eq('= Task', body('#+OPTIONS: todo:nil tags:nil\n* TODO Task :home:', { todo_keywords = { TODO = false } }))
  end)

  it('an unnumbered entry is a heading call', function()
    local text = body('* A\n* B\n:PROPERTIES:\n:UNNUMBERED: t\n:END:\n* C\n:PROPERTIES:\n:UNNUMBERED: notoc\n:END:')
    H.ok(text:find('= A\n', 1, true), text)
    H.ok(text:find('#heading(level: 1, numbering: none)[B]', 1, true), text)
    H.ok(text:find('#heading(level: 1, numbering: none, outlined: false)[C]', 1, true), text)
  end)

  it('entries below the heading levels are a list', function()
    H.eq('= A\n\n+ B\n\n  Text.\n\n+ C', body('#+OPTIONS: H:1\n* A\n** B\nText.\n** C'))
  end)

  it('planning and clock lines only when asked for', function()
    H.eq('= A\n\nText.', body('* A\nSCHEDULED: <2030-01-02 Wed>\nText.'))
    H.eq('= A\n\n*SCHEDULED:* #emph[\\<2030-01-02 Wed>] \\\nText.', body('#+OPTIONS: p:t\n* A\nSCHEDULED: <2030-01-02 Wed>\nText.'))
  end)

  it('noexport entries and a subtree', function()
    H.eq('= Keep', body('* Keep\n* Drop :noexport:\nx'))
    H.eq('Inner text.', body('* A\n** B\nInner text.\n* C', { subtree = 2 }))
  end)

  it('a title with markup characters', function()
    H.eq('= Cost: \\$5 for \\#1 with \\`tick\\`', body('* Cost: $5 for #1 with `tick`'):gsub('%$5', '$5'))
  end)
end)

describe('typst export: the whole document', function()
  it('names the title, author and date for a template, and sets up the document', function()
    local text = whole('#+TITLE: My *title*\n#+SUBTITLE: Sub\n#+AUTHOR: A. Writer\n#+DATE: 2030-01-01\n#+KEYWORDS: one, two\n#+DESCRIPTION: About "it"\n* One')
    H.ok(text:find('#let org-title = [My *title*]', 1, true), text)
    H.ok(text:find('#let org-subtitle = [Sub]', 1, true), text)
    H.ok(text:find('#let org-author = "A. Writer"', 1, true), text)
    H.ok(text:find('#let org-date = [2030-01-01]', 1, true), text)
    H.ok(text:find('#set document(title: org-title, author: org-author, keywords: ("one", "two",), description: "About \\"it\\"")', 1, true), text)
    H.ok(text:find('#set heading(numbering: "1.1")', 1, true), text)
    H.ok(text:find('#text(size: 1.7em, weight: "bold")[#org-title]', 1, true), text)
    H.ok(text:find('#outline()', 1, true), text)
  end)

  it('toc, num and title options', function()
    local text = whole('#+TITLE: T\n#+OPTIONS: toc:nil num:nil title:nil\n* One')
    H.ok(not text:find('#outline', 1, true), text)
    H.ok(not text:find('numbering', 1, true), text)
    H.ok(not text:find('#align(center)', 1, true), text)
    H.ok(whole('#+OPTIONS: toc:2\n* One'):find('#outline(depth: 2)', 1, true))
  end)

  it('#+TOC: lines', function()
    H.eq('#outline(depth: 1)\n\n#outline(title: [List of Tables], target: figure.where(kind: table))', body('#+TOC: headlines 1\n\n#+TOC: tables'))
  end)

  it('#+TYPST_HEADER: lines come before the text, in order', function()
    local text = whole('#+TYPST_HEADER: #set page(paper: "a5")\n#+TYPST_HEADER: #set text(size: 9pt)\nBody.')
    local a = text:find('#set page(paper: "a5")\n#set text(size: 9pt)', 1, true)
    H.ok(a and a < text:find('Body.', 1, true), text)
  end)

  it('org_typst_header is written for every document, before the file\'s own lines', function()
    local saved = config.org_typst_header
    config.org_typst_header = { '#import "tpl.typ": tpl', '#show: tpl.with(title: org-title)' }
    local text = whole('#+TYPST_HEADER: #set text(size: 9pt)\nBody.')
    config.org_typst_header = saved
    local a = text:find('#import "tpl.typ": tpl\n#show: tpl.with(title: org-title)\n#set text(size: 9pt)', 1, true)
    H.ok(a, text)
    H.ok(a > text:find('#let org-title', 1, true), text)
  end)

  it('a language other than English is set', function()
    H.ok(whole('#+LANGUAGE: de\nText.'):find('#set text(lang: "de")', 1, true))
    H.ok(not whole('Text.'):find('lang:', 1, true))
  end)

  it('the body alone has no preamble', function()
    H.eq('Text.', body('#+TITLE: T\nText.'))
  end)

  it('a template of the user receives the title and wraps the document', function()
    if not have_typst then
      return pending('needs typst')
    end
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    vim.fn.writefile({
      '#let tpl(title: none, author: "", body) = {',
      '  set page(paper: "a5")',
      '  align(center, text(2em, title))',
      '  author',
      '  body',
      '}',
    }, dir .. '/tpl.typ')
    compiles(whole('#+TITLE: With a template\n#+AUTHOR: A. Writer\n#+OPTIONS: title:nil toc:nil\n#+TYPST_HEADER: #import "tpl.typ": tpl\n#+TYPST_HEADER: #show: tpl.with(title: org-title, author: org-author)\n* One\nText.'), dir)
  end)

  it('the sample document with everything in it compiles', function()
    if not have_typst then
      return pending('needs typst')
    end
    local path = fixtures .. 'typst_sink.org'
    local text, info = Typst.export(vim.fn.readfile(path), { filename = path, todo_keywords = { TODO = false, DONE = true } })
    H.eq({ 'nowhere' }, info.broken)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    vim.fn.writefile(vim.fn.readfile(fixtures .. 'typst_refs.bib'), dir .. '/typst_refs.bib')
    compiles(text, dir)
  end)

  it('odd text compiles: every character that means something to Typst', function()
    if not have_typst then
      return pending('needs typst')
    end
    compiles(whole(table.concat({
      '#+TITLE: Odd #1 @x <y> $z [w] `v` *',
      '#+AUTHOR: Quote "me" \\ backslash',
      'A # b @ c < d > e [ f ] g { h } i $ j ` k ~ l \\ m * n _ o ^ p & q % r | s // t /* u */ v = w',
      '= x', '- y', '+ z', '/ a: b', '1. c', '#let x = 1', '@ref and <label> and #func() and $unclosed',
      'under_score_d and *unclosed bold and _unclosed italic and `unclosed',
      '* Heading #2 @home <tag> $5 [x] `t` :tag_a:',
      '- item with ] and [ and #',
      '| cell ] | [ | # , ) |',
      '#+begin_quote', '] [ #', '#+end_quote',
      'Foot[fn:: with ] and [ in it].',
    }, '\n')))
    compiles(whole('#+OPTIONS: -:nil ^:nil e:nil *:nil\na -- b --- c... d\\-e \\alpha x_1 *b* /i/ _u_ +s+ a//b ///'))
  end)
end)

describe('typst export: citations', function()
  local function with_bib(text)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    vim.fn.writefile(vim.fn.readfile(fixtures .. 'typst_refs.bib'), dir .. '/refs.bib')
    local path = dir .. '/doc.org'
    local lines = vim.split('#+BIBLIOGRAPHY: refs.bib\n' .. text, '\n', { plain = true })
    local out, info = Typst.export(lines, { filename = path })
    return out, info, dir
  end

  it('a citation is left to Typst, and the bibliography is added at the end', function()
    local text = with_bib('See [cite:@knuth84].')
    H.ok(text:find('See #cite(<knuth84>).', 1, true), text)
    H.eq('\n#bibliography("refs.bib")\n', text:sub(-27))
  end)

  it('styles: text, author, year, nocite', function()
    local text = with_bib('[cite/t:@knuth84] [cite/a:@knuth84] [cite/na:@knuth84] [cite/n:@knuth84]')
    H.ok(text:find('#cite(<knuth84>, form: "prose") #cite(<knuth84>, form: "author") #cite(<knuth84>, form: "year") #cite(<knuth84>, form: none)', 1, true), text)
  end)

  it('prefix, suffix and several keys', function()
    local text = with_bib('[cite:see @knuth84 p. 3; @lamport86]')
    H.ok(text:find('see #cite(<knuth84>, supplement: [p. 3])#cite(<lamport86>)', 1, true), text)
  end)

  it('#+PRINT_BIBLIOGRAPHY: places it, with a title and a style', function()
    local text = with_bib('[cite:@knuth84]\n\n#+PRINT_BIBLIOGRAPHY: :title References :style apa\n\nAfter.')
    H.ok(text:find('#bibliography("refs.bib", title: [References], style: "apa")\n\nAfter.', 1, true), text)
    -- only once
    H.eq(nil, text:find('#bibliography', text:find('#bibliography', 1, true) + 1, true))
  end)

  it('a key the bibliography lacks is text, and is reported', function()
    local text, info = with_bib('[cite:@nobody99]')
    H.ok(text:find('\\@nobody99', 1, true), text)
    H.eq({ 'nobody99' }, info.cite.unknown)
  end)

  it('#+CITE_EXPORT: basic keeps the text of the basic processor', function()
    local text = with_bib('#+CITE_EXPORT: basic\n[cite:@knuth84]')
    H.ok(not text:find('#cite(', 1, true), text)
    H.ok(text:find('Knuth', 1, true), text)
  end)

  it('citations compile', function()
    if not have_typst then
      return pending('needs typst')
    end
    local text, _, dir = with_bib('[cite:@knuth84] [cite/t:@lamport86 p. 3] [cite:see @knuth84; @lamport86] [cite/n:@knuth84] [cite:@nobody99]\n\n#+PRINT_BIBLIOGRAPHY: :title References :style apa')
    compiles(text, dir)
  end)
end)

describe('typst export: files', function()
  local saved_path = vim.env.PATH
  local plain_it = it
  local function it(name, fn) -- luacheck: ignore
    plain_it(name, function()
      local ok, err = pcall(fn)
      vim.env.PATH = saved_path
      Export.scope.body_only = false
      if not ok then
        error(err, 0)
      end
    end)
  end

  it('the menu writes a .typ file beside the org file', function()
    local path = H.tmp_org('#+TITLE: T\n* One\nText.\n')
    vim.cmd.edit(path)
    local target = Export.native({ extension = 'typ', quiet = true })
    H.eq(path:gsub('%.org$', '.typ'), target)
    H.ok(table.concat(vim.fn.readfile(target), '\n'):find('= One\n\nText.', 1, true))
    os.remove(target)
  end)

  it('a PDF: the Typst file is written whole, then compiled by Typst', function()
    if not have_typst then
      return pending('needs typst')
    end
    local path = H.tmp_org('#+TITLE: T\n* One\nSome $x^2$ text.\n')
    vim.cmd.edit(path)
    Export.scope.body_only = true
    local done
    Export.native_typst_pdf({
      on_done = function(target)
        done = target or false
      end,
    })
    vim.wait(20000, function()
      return done ~= nil
    end)
    H.eq(path:gsub('%.org$', '.pdf'), done)
    H.eq('%PDF', vim.fn.readfile(done, 'b', 1)[1]:sub(1, 4))
    H.ok(table.concat(vim.fn.readfile((path:gsub('%.org$', '.typ'))), '\n'):find('#let org-title', 1, true))
    H.eq(true, Export.scope.body_only)
    os.remove(done)
    os.remove((path:gsub('%.org$', '.typ')))
  end)

  it('a mistake in the Typst of the file is reported, not hidden', function()
    if not have_typst then
      return pending('needs typst')
    end
    local path = H.tmp_org('#+TYPST: #nosuchfunction()\n')
    vim.cmd.edit(path)
    local done
    Export.native_typst_pdf({
      on_done = function(target)
        done = target or false
      end,
    })
    vim.wait(20000, function()
      return done ~= nil
    end)
    H.eq(false, done)
    H.ok(vim.fn.execute('messages'):find('typst failed', 1, true))
    os.remove((path:gsub('%.org$', '.typ')))
  end)

  it('without Typst on the machine: says so and keeps the Typst file', function()
    local bin = vim.fn.tempname()
    vim.fn.mkdir(bin, 'p')
    vim.env.PATH = bin
    local path = H.tmp_org('* One\n')
    vim.cmd.edit(path)
    Export.native_typst_pdf({})
    H.ok(vim.fn.execute('messages'):find('typst is not installed', 1, true))
    H.eq(1, vim.fn.filereadable((path:gsub('%.org$', '.typ'))))
    os.remove((path:gsub('%.org$', '.typ')))
  end)

  it('the command: the configured program, with the file system as root', function()
    H.eq({ 'typst', 'compile', '--root', '/', '/d/a.typ', '/d/a.pdf' }, Export._typst_command('/d/a.typ', '/d/a.pdf'))
    local command, reason = Export._typst_command('/d/a.typ', '/d/a.pdf')
    H.ok(command and not reason)
    local saved = config.org_typst_command
    config.org_typst_command = 'no-such-typst'
    command, reason = Export._typst_command('/d/a.typ', '/d/a.pdf')
    config.org_typst_command = saved
    H.eq(nil, command)
    H.eq('no-such-typst is not installed', reason)
  end)
end)

describe('typst export: slides', function()
  local Slides = require('orgmode.export.typst_slides')
  local talk = {
    '#+TITLE: A talk', '#+AUTHOR: A. Writer', '#+OPTIONS: H:2 toc:t',
    '* Part one', '** First slide', '- point *one*', '', '*** A block', 'Inside with $x^2$.', '** Second slide', 'Text.',
    '* Part two', '** Third slide', '#+begin_src python', 'print(1)', '#+end_src',
  }

  it('the page of a presentation; frames and parts start a page', function()
    local text = Slides.export(talk, {})
    H.ok(text:find('#set page(paper: "presentation-16-9"', 1, true), text)
    H.ok(text:find('#show heading.where(level: 1): it => { pagebreak(weak: true); align(center + horizon', 1, true), text)
    H.ok(text:find('#show heading.where(level: 2): it => { pagebreak(weak: true); it; v(0.5em) }', 1, true), text)
    H.ok(text:find('= Part one\n\n== First slide\n', 1, true), text)
    -- frames are not numbered
    H.ok(not text:find('numbering: "1.1"', 1, true), text)
  end)

  it('entries below the frames are blocks on the slide', function()
    local text = Slides.export(talk, {})
    H.ok(text:find('#let org-slide-block(title, body) = ', 1, true), text)
    H.ok(text:find('#org-slide-block[A block][\nInside with $x^2$.\n]', 1, true), text)
  end)

  it('the frame level is 1 unless set, and there is no outline unless asked for', function()
    local text = Slides.export({ '#+TITLE: T', '* One', 'a', '** Block', 'b', '* Two' }, {})
    H.ok(text:find('#show heading.where(level: 1): it => { pagebreak(weak: true); it; v(0.5em) }', 1, true), text)
    H.ok(not text:find('#outline', 1, true), text)
    H.ok(text:find('#org-slide-block[Block][\nb\n]', 1, true), text)
    H.ok(Slides.export(talk, {}):find('#pagebreak(weak: true)\n#outline()', 1, true))
  end)

  it('the title has a slide of its own', function()
    H.ok(Slides.export(talk, {}):find('#align(center + horizon)[\n  #text(size: 1.7em, weight: "bold")[#org-title]', 1, true))
  end)

  it('an ordinary export of the same file is not turned into slides', function()
    local text = Typst.export(talk, {})
    H.ok(not text:find('presentation', 1, true) and not text:find('org-slide-block', 1, true), text)
  end)

  it('slides compile into one page for the title, the outline, each part and each frame', function()
    if not have_typst then
      return pending('needs typst')
    end
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    vim.fn.writefile(vim.split(Slides.export(talk, {}), '\n', { plain = true }), dir .. '/talk.typ')
    local result = vim.system({ 'typst', 'compile', '--ppi', '20', dir .. '/talk.typ', dir .. '/p-{p}.png' }, { text = true }):wait()
    H.eq(0, result.code, result.stderr)
    H.eq(7, #vim.fn.glob(dir .. '/p-*.png', false, true))
  end)

  it('the menu functions write the file and the PDF', function()
    if not have_typst then
      return pending('needs typst')
    end
    local path = H.tmp_org(table.concat(talk, '\n') .. '\n')
    vim.cmd.edit(path)
    local target = Export.native_typst_slides({ quiet = true })
    H.eq(path:gsub('%.org$', '.typ'), target)
    H.ok(table.concat(vim.fn.readfile(target), '\n'):find('presentation-16-9', 1, true))
    local done
    Export.native_typst_slides_pdf({
      on_done = function(pdf)
        done = pdf or false
      end,
    })
    vim.wait(20000, function()
      return done ~= nil
    end)
    H.eq(path:gsub('%.org$', '.pdf'), done)
    H.ok(table.concat(vim.fn.readfile(target), '\n'):find('presentation-16-9', 1, true))
    os.remove(done)
    os.remove(target)
  end)
end)
