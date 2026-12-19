-- The built-in exporter: the parser of documents, what is prepared for
-- every format, and HTML. The HTML body is compared with Emacs's.
local H = require('tests.helpers')
local Parse = require('orgmode.export.parse')
local Ox = require('orgmode.export.ox')
local Html = require('orgmode.export.html')

local fixtures = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h') .. '/fixtures/export/'

-- Emacs makes up the ids of headings and blocks; number them in the order
-- they appear so that two exports can be compared.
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

local function body(text, opts)
  local lines = type(text) == 'table' and text or vim.split(text, '\n', { plain = true })
  return (Html.export(lines, vim.tbl_extend('force', { body_only = true }, opts or {})))
end

local function same_as_emacs(path, line)
  local expected = H.emacs({ path, '--eval', line and ('(oracle-export "html" %d)'):format(line) or '(oracle-export "html")' })
  local ours = Html.export(vim.fn.readfile(path), { filename = path, body_only = true, subtree = line })
  H.eq(number_ids(expected), number_ids(ours))
end

local function compare(text)
  same_as_emacs(H.tmp_org(text))
end

describe('export parser: inline markup', function()
  local function kinds(text)
    local out = {}
    for _, node in ipairs(Parse.inline(text)) do
      table.insert(out, node.type == 'text' and ('"' .. node.value .. '"') or node.type)
    end
    return table.concat(out, ' ')
  end

  it('emphasis needs a border before and after', function()
    H.eq('"a " bold " b"', kinds('a *bold* b'))
    H.eq('"a*b*c"', kinds('a*b*c'))
    H.eq('"* not*"', kinds('* not*'))
    H.eq('"(" italic ")"', kinds('(/it/)'))
    H.eq('bold', kinds('*over\nlines\nmore*'))
    H.eq('"*b*c"', kinds('*b*c'))
  end)

  it('verbatim and code keep their text', function()
    local nodes = Parse.inline('=a *b* c= and ~x/y/~')
    H.eq('a *b* c', nodes[1].value)
    H.eq('code', nodes[3].type)
    H.eq('x/y/', nodes[3].value)
  end)

  it('links: bracket, angle, plain; kinds', function()
    local nodes = Parse.inline('[[https://e.com/x][text *b*]] <https://a.b/c> https://c.d/e. [[#cid]] [[*Head]] [[file:a.org::*Sec][s]] [[./p.png]]')
    H.eq({ 'https', '//e.com/x' }, { nodes[1].kind, nodes[1].path })
    H.eq('bold', nodes[1].children[2].type)
    H.eq('angle', nodes[3].format)
    H.eq('//c.d/e', nodes[5].path)
    H.eq({ 'custom-id', 'cid' }, { nodes[7].kind, nodes[7].path })
    H.eq({ 'fuzzy', '*Head' }, { nodes[9].kind, nodes[9].path })
    H.eq({ 'file', 'a.org', '*Sec' }, { nodes[11].kind, nodes[11].path, nodes[11].search })
    H.eq('file', nodes[13].kind)
  end)

  it('two links in one line stay two links', function()
    local nodes = Parse.inline('[[a]] and [[b][c]]')
    H.eq(3, #nodes)
    H.eq('a', nodes[1].path)
    H.eq('b', nodes[3].path)
  end)

  it('footnotes, timestamps, cookies, targets, entities, scripts', function()
    H.eq('"a" footnote_reference " " footnote_reference', kinds('a[fn:1] [fn:x:inline [b] text]'))
    H.eq('timestamp " " timestamp', kinds('<2030-01-01 Tue> [2030-01-02 Wed 10:00]'))
    H.eq('<2030-01-01 Tue>', Parse.inline('<2030-01-01>')[1].value)
    H.eq('statistics_cookie " " statistics_cookie', kinds('[1/2] [50%]'))
    H.eq('target " " radio_target', kinds('<<t>> <<<r>>>'))
    -- a command that is not an entity is LaTeX
    H.eq('entity "x " entity "{}y " latex_fragment " " latex_fragment', kinds('\\alpha{}x \\beta{}{}y \\nope \\frac{1}{2}'))
    H.eq('"x" superscript " y" subscript " z_ w"', kinds('x^2 y_{a b} z_ w'))
    H.eq('"a " latex_fragment " b " latex_fragment " c " latex_fragment', kinds('a \\(x\\) b $y$ c $$z$$'))
    H.eq('"5 $ and 6 $"', kinds('5 $ and 6 $'))
    H.eq('"a " line_break "b"', kinds('a \\\\\nb'))
    H.eq('export_snippet', kinds('@@html:<b>@@'))
  end)

  it('inline code takes the result written after it', function()
    local nodes = Parse.inline('src_sh[:results output]{echo 7} {{{results(=7=)}}} done')
    H.eq('inline_src_block', nodes[1].type)
    H.eq('verbatim', nodes[1].result[1].type)
    H.eq(' done', nodes[2].value)
  end)

  it('macros: arguments, the built-in ones, counters', function()
    Parse.context = { macros = { hi = 'Hello $1, $2 ($0)', esc = '<$1>' }, keywords = { TITLE = 'T', AUTHOR = 'A' }, counters = {} }
    H.eq('Hello a, b (a,b)', Parse.expand_macro('hi', 'a,b'))
    H.eq('<x,y>', Parse.expand_macro('esc', 'x\\,y'))
    H.eq('T', Parse.expand_macro('title', ''))
    H.eq('A', Parse.expand_macro('keyword', 'AUTHOR'))
    H.eq('1', Parse.expand_macro('n', ''))
    H.eq('2', Parse.expand_macro('n', ''))
    H.eq('1', Parse.expand_macro('n', 'fig'))
    H.eq('2', Parse.expand_macro('n', ',-'))
    H.eq('10', Parse.expand_macro('n', 'fig,10'))
    H.eq(nil, Parse.expand_macro('unknown', ''))
    H.eq(os.date('%Y'), Parse.expand_macro('time', '%Y'))
  end)
end)

describe('export parser: elements', function()
  local function types(lines)
    local out = {}
    for _, node in ipairs(Parse.elements(lines)) do
      table.insert(out, node.type .. ':' .. node.post_blank)
    end
    return table.concat(out, ' ')
  end

  it('empty lines belong to the element before; the last has none', function()
    H.eq('paragraph:2 paragraph:1 table:0', types({ 'a', '', '', 'b', 'c', '', '| x |', '', '' }))
  end)

  it('a comment leaves at least one empty line behind', function()
    H.eq('paragraph:1 paragraph:0', types({ 'a', '# comment', 'b' }))
    H.eq('paragraph:1 paragraph:0', types({ 'a', '', '#+begin_comment', 'x', '#+end_comment', '', 'b' }))
    H.eq('paragraph:3 paragraph:0', types({ 'a', '', '', '', '# c', 'b' }))
  end)

  it('blocks, drawers, rules, fixed width, keywords, LaTeX', function()
    H.eq(
      'src_block:0 example_block:0 quote_block:0 center_block:0 verse_block:0 special_block:0 export_block:0 drawer:0 horizontal_rule:0 fixed_width:0 keyword:0 latex_environment:0',
      types({
        '#+begin_src lua', 'x', '#+end_src',
        '#+BEGIN_EXAMPLE', 'x', '#+END_EXAMPLE',
        '#+begin_quote', 'x', '#+end_quote',
        '#+begin_center', 'x', '#+end_center',
        '#+begin_verse', 'x', '#+end_verse',
        '#+begin_note', 'x', '#+end_note',
        '#+begin_export html', 'x', '#+end_export',
        ':NOTE:', 'x', ':END:',
        '-----',
        ': x',
        '#+HTML: <br>',
        '\\begin{align}', 'x', '\\end{align}',
      })
    )
  end)

  it('a block without its end is text', function()
    H.eq('paragraph:0', types({ '#+begin_src lua', 'x' }))
  end)

  it('code: common indentation and the protecting commas go', function()
    local block = Parse.elements({ '  #+begin_src org', '    ,* not a heading', '      ,#+keyword', '    x', '  #+end_src' })[1]
    H.eq({ '* not a heading', '  #+keyword', 'x' }, block.value)
    H.eq('org', block.lang)
  end)

  it('keywords above an element: name, caption, attributes', function()
    local tbl = Parse.elements({ '#+NAME: t1', '#+CAPTION: Cap *b*', '#+ATTR_HTML: :class a', '#+ATTR_HTML: :width 3', '| x |', '#+TBLFM: $1=1' })[1]
    H.eq('table', tbl.type)
    H.eq('t1', tbl.name)
    H.eq('bold', tbl.caption[2].type)
    H.eq(':class a :width 3', tbl.attr.html)
  end)

  it('lists: kinds, nesting, boxes, counters, terms', function()
    local list = Parse.elements({
      '- one',
      '  continued',
      '  - sub [X] not a box',
      '- [X] done',
      '- [-] part',
      '- term :: desc',
      '',
      '- after one empty line',
      '',
      '',
      '- a new list',
      '3. [@3] three',
    })
    -- the kind of a list is that of its first item, whatever follows
    H.eq(2, #list)
    H.eq({ 'unordered', 5 }, { list[1].kind, #list[1].items })
    H.eq('plain_list', list[1].items[1].children[2].type)
    H.eq({ 'on', 'trans' }, { list[1].items[2].checkbox, list[1].items[3].checkbox })
    H.eq('term', list[1].items[4].tag[1].value)
    H.eq(1, list[1].items[4].post_blank)
    H.eq(2, list[1].post_blank)
    H.eq({ 'unordered', 2, 3 }, { list[2].kind, #list[2].items, list[2].items[2].counter })
  end)

  it('a footnote definition ends at the next one or after two empty lines', function()
    local list = Parse.elements({ '[fn:1] one', 'more', '', 'still one', '[fn:2] two', '', '', 'text' })
    H.eq({ 'footnote_definition', 'footnote_definition', 'paragraph' }, { list[1].type, list[2].type, list[3].type })
    H.eq(2, #list[1].children)
  end)
end)

describe('export parser: the document', function()
  it('headings: keyword, priority, tags, COMMENT, properties, planning', function()
    local doc = Parse.document({
      '#+TITLE: T',
      '#+TODO: OPEN WAIT | CLOSED',
      'intro',
      '* OPEN [#A] Title here :a:b:',
      'SCHEDULED: <2030-01-01 Tue>',
      ':PROPERTIES:',
      ':CUSTOM_ID: c1',
      ':END:',
      'text',
      '** CLOSED Child',
      '* COMMENT Hidden',
      '* TODO not a keyword here',
    })
    H.eq('T', doc.keywords.TITLE)
    H.eq('paragraph', doc.section[#doc.section].type)
    local first = doc.children[1]
    H.eq({ 'OPEN', false, 'A', 'Title here' }, { first.todo, first.done, first.priority, first.raw_title })
    H.eq({ 'a', 'b' }, first.tags)
    H.eq('c1', first.properties.CUSTOM_ID)
    H.eq({ 'planning', 'paragraph' }, { first.section[1].type, first.section[2].type })
    H.eq({ 'CLOSED', true }, { first.children[1].todo, first.children[1].done })
    H.eq(true, doc.children[2].commented)
    H.eq({ nil, 'TODO not a keyword here' }, { doc.children[3].todo, doc.children[3].raw_title })
  end)

  it('footnote definitions are taken out of the text', function()
    local doc = Parse.document({ 'a[fn:1]', '', '[fn:1] note' })
    H.eq(1, #doc.section)
    H.eq('footnote_definition', doc.footnotes['1'].type)
  end)
end)

describe('export: what is prepared', function()
  local function prepare(text, opts)
    return Ox.prepare(vim.split(text, '\n', { plain = true }), opts)
  end

  it('reads #+OPTIONS', function()
    local options = Ox.read_options('toc:2 num:nil H:4 ^:{} d:(not "LOGBOOK" "X") tasks:("TODO") broken-links:mark \\n:t', {})
    H.eq(2, options.toc)
    H.eq(false, options.num)
    H.eq(4, options.H)
    H.eq('{}', options['^'])
    H.eq({ 'not', 'LOGBOOK', 'X' }, options.d)
    H.eq({ 'TODO' }, options.tasks)
    H.eq('mark', options['broken-links'])
    H.eq(true, options['\\n'])
  end)

  it('numbers headings, skips the unnumbered, marks the deep ones', function()
    local doc = prepare('#+OPTIONS: H:2\n* A\n** B\n** C\n:PROPERTIES:\n:UNNUMBERED: t\n:END:\n*** D\n** E\n* F\n** G\n*** H')
    local a, f = doc.children[1], doc.children[2]
    H.eq({ 1 }, a.numbers)
    H.eq({ 1, 1 }, a.children[1].numbers)
    H.eq(nil, a.children[2].numbers)
    H.eq(nil, a.children[2].children[1].numbers)
    H.eq({ 1, 2 }, a.children[3].numbers)
    H.eq({ 2, 1, 1 }, f.children[1].children[1].numbers)
    H.eq({ false, true }, { f.children[1].low_level, f.children[1].children[1].low_level })
  end)

  it('levels are counted from the highest heading present', function()
    local doc = prepare('** Deep start\n*** Below')
    H.eq(1, doc.children[1].rel_level)
    H.eq(2, doc.children[1].children[1].rel_level)
  end)

  it('leaves out noexport, COMMENT and, when asked, tasks', function()
    local doc = prepare('#+OPTIONS: tasks:nil\n* A :noexport:\n** child\n* COMMENT B\n* TODO C\n* D\n** DONE E\n** F')
    H.eq(1, #doc.children)
    H.eq('D', doc.children[1].raw_title)
    H.eq(1, #doc.children[1].children)
  end)

  it('with a select tag only those trees and the way to them stay', function()
    local doc = prepare('intro\n* A\ntext of a\n** B :export:\n*** B child\n** C\n* D')
    H.eq(0, #doc.section)
    H.eq(1, #doc.children)
    H.eq(0, #doc.children[1].section)
    H.eq({ 'B' }, vim.tbl_map(function(h) return h.raw_title end, doc.children[1].children))
    H.eq(1, #doc.children[1].children[1].children)
  end)

  it('an archived tree keeps only its heading', function()
    local doc = prepare('* A :ARCHIVE:\ntext\n** child')
    H.eq({ 0, 0 }, { #doc.children[1].section, #doc.children[1].children })
    doc = prepare('#+OPTIONS: arch:nil\n* A :ARCHIVE:\n* B')
    H.eq(1, #doc.children)
    doc = prepare('#+OPTIONS: arch:t\n* A :ARCHIVE:\ntext')
    H.eq(1, #doc.children[1].section)
  end)

  it('resolves links to ids, custom ids, targets, names and headings', function()
    local doc, info = prepare('#+NAME: tab\n| x |\n\n<<here>>\n* Head one\n:PROPERTIES:\n:CUSTOM_ID: c\n:ID: i\n:END:\n* Other')
    H.eq('Head one', info.resolve(Parse.link('#c')).raw_title)
    H.eq('Head one', info.resolve(Parse.link('id:i')).raw_title)
    H.eq('Head one', info.resolve(Parse.link('*head ONE')).raw_title)
    H.eq('Other', info.resolve(Parse.link('other')).raw_title)
    H.eq('table', info.resolve(Parse.link('tab')).type)
    H.eq('target', info.resolve(Parse.link('here')).type)
    H.eq(nil, info.resolve(Parse.link('nothing')))
    H.eq('c', info.ref(doc.children[1]))
    H.ok(info.ref(doc.children[2]):match('^org%x%x%x%x%x%x%x$'))
  end)

  it('ids are the same from one export to the next and differ between entries', function()
    local text = '* Same\n* Same\n* Other'
    local doc1, info1 = prepare(text)
    local doc2, info2 = prepare(text)
    local ids = vim.tbl_map(info1.ref, doc1.children)
    H.eq(ids, vim.tbl_map(info2.ref, doc2.children))
    H.ok(ids[1] ~= ids[2] and ids[2] ~= ids[3])
  end)

  it('footnotes are numbered in the order they are first used', function()
    local _, info = prepare('[fn:b] B\n[fn:a] A')
    local second = info.footnote({ label = 'a' })
    local first_again, is_first, nth = info.footnote({ label = 'a' })
    local third = info.footnote({ label = 'b' })
    H.eq({ 1, 1, false, 2, 2 }, { second.n, first_again.n, is_first, nth, third.n })
    H.eq('paragraph', third.definition[1].type)
  end)

  it('#+INCLUDE: files, blocks, lines, levels, entries', function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    H.write(dir .. '/a.org', '* Top\ntext\n** Sub\n:PROPERTIES:\n:CUSTOM_ID: s\n:END:\nsub text\n* Other\n')
    H.write(dir .. '/b.txt', 'one\n* two\nthree\n')
    H.write(dir .. '/c.org', '#+INCLUDE: "b.txt" example\n')
    local function expand(line)
      return Ox.expand_includes({ line }, dir)
    end
    H.eq({ '** Top', 'text', '*** Sub', ':PROPERTIES:', ':CUSTOM_ID: s', ':END:', 'sub text', '** Other' }, expand('#+INCLUDE: "a.org" :minlevel 2'))
    H.eq({ '#+begin_src sh', 'one', ',* two', 'three', '#+end_src' }, expand('#+INCLUDE: "b.txt" src sh'))
    H.eq({ '#+begin_example', ',* two', '#+end_example' }, expand('#+include: b.txt example :lines "2-3"'))
    H.eq({ 'one', '* two' }, expand('#+INCLUDE: "b.txt" :lines "-3"'))
    H.eq({ '** Sub', ':PROPERTIES:', ':CUSTOM_ID: s', ':END:', 'sub text' }, expand('#+INCLUDE: "a.org::*Sub"'))
    H.eq({ 'sub text' }, expand('#+INCLUDE: "a.org::#s" :only-contents t'))
    H.eq({ '#+begin_example', 'one', ',* two', 'three', '#+end_example' }, expand('#+INCLUDE: "c.org"'))
    H.eq({ '#+begin_example', '#+INCLUDE: "b.txt"', '#+end_example' }, Ox.expand_includes({ '#+begin_example', '#+INCLUDE: "b.txt"', '#+end_example' }, dir))
    local ok, err = pcall(expand, '#+INCLUDE: "missing.org"')
    H.eq(false, ok)
    H.ok(tostring(err):find('Cannot include', 1, true))
    H.write(dir .. '/loop.org', '#+INCLUDE: "loop.org"\n')
    ok, err = pcall(expand, '#+INCLUDE: "loop.org"')
    H.eq(false, ok)
    H.ok(tostring(err):find('include each other', 1, true))
  end)

  it(':exports decides between code and results, without running anything', function()
    local lines = Ox.apply_exports(vim.split(table.concat({
      '#+begin_src sh :exports none', 'echo a', '#+end_src', '', '#+RESULTS:', ': a', '',
      '#+begin_src sh :exports results', 'echo b', '#+end_src', '', '#+RESULTS:', ': b', '',
      '#+begin_src sh', 'echo c', '#+end_src', '', '#+RESULTS:', ': c', '',
      '#+begin_src sh :exports both', 'echo d', '#+end_src', '', '#+RESULTS:', ': d', '',
      '#+CALL: f()', '', '#+RESULTS:', ': e',
    }, '\n'), '\n', { plain = true }))
    H.eq({
      '#+RESULTS:', ': b', '',
      '#+begin_src sh', 'echo c', '#+end_src', '',
      '#+begin_src sh :exports both', 'echo d', '#+end_src', '', '#+RESULTS:', ': d', '',
      '#+RESULTS:', ': e',
    }, lines)
  end)
end)

describe('export to HTML: compared with Emacs', function()
  for index = 1, 8 do
    it(('sample %d'):format(index), function()
      same_as_emacs(fixtures .. ('sample%d.org'):format(index))
    end)
  end

  it('one entry: its text and the entries below, numbered from one', function()
    local path = H.tmp_org('#+TITLE: Whole\n#+OPTIONS: toc:nil\nintro\n* One\none text\n* Two\ntwo text\n** Two A\na text[fn:1]\n*** Deep\n** Two B\n* Three\n\n[fn:1] Note.\n')
    same_as_emacs(path, 6)
    same_as_emacs(path, 8)
  end)

  it('an entry with export properties', function()
    local path = H.tmp_org('* Top\n** Chosen\n:PROPERTIES:\n:EXPORT_OPTIONS: toc:nil num:nil\n:EXPORT_TITLE: Mine\n:END:\nBody of {{{title}}}.\n*** Below\ntext\n')
    same_as_emacs(path, 2)
  end)

  it('tables: header, groups, empty cells, alignment by content and by cookie', function()
    compare('#+OPTIONS: toc:nil\n| n | text | mixed |\n|---+------+-------|\n| 1 | a | 1 |\n| 2 |  | x |\n| 3 | c |  |\n|---+------+-------|\n| 6 | *b* | [[https://e.com][l]] |\n\n| <r> | <c> |\n| a | b |\n\n| 1.5 | -2 | 3e4 | 50% | 0x1f | nan | abc | 1,5 |\n')
  end)

  it('headings: priority, numbering depth, table of contents depth, tags off', function()
    compare('#+OPTIONS: pri:t num:1 toc:1 tags:nil\n* TODO [#A] One :x:\n** Sub\n*** Deep\n* Two <2030-01-01 Tue> =v= [[https://e.com][link]] and[fn:1]\n\n[fn:1] N.\n')
  end)

  it('table of contents: levels that jump, a local one, unnumbered and left-out entries', function()
    compare('#+OPTIONS: H:5\n* A\n*** A deep\n** A two\n* B\n:PROPERTIES:\n:UNNUMBERED: t\n:END:\n#+TOC: headlines 2 local\n** B one\n*** B deep\n** B two\n:PROPERTIES:\n:UNNUMBERED: notoc\n:END:\n* C :tag:\n')
  end)

  it('drawers, planning, clocks and properties as the options say', function()
    compare('#+OPTIONS: toc:nil d:nil p:t c:t\n* DONE Task\nCLOSED: [2030-01-02 Wed 10:00] DEADLINE: <2030-01-03 Thu> SCHEDULED: <2030-01-01 Tue>\n:LOGBOOK:\nCLOCK: [2030-01-01 Tue 10:00]--[2030-01-01 Tue 11:30] =>  1:30\n:END:\n:NOTE:\nhidden\n:END:\ntext\n')
    compare('#+OPTIONS: toc:nil d:("NOTE")\n* Task\n:LOGBOOK:\n- x\n:END:\n:NOTE:\nshown\n:END:\n:OTHER:\nhidden\n:END:\n')
  end)

  it('markup switched off', function()
    compare('#+OPTIONS: toc:nil *:nil ^:nil -:nil e:nil f:nil |:nil ::nil stat:nil\nA *b* /i/ x^2 y_2 a--b... \\alpha[fn:1] [1/2] end.\n\n| t |\n\n: fixed\n\n[fn:1] N.\n')
  end)

  it('timestamps alone in a paragraph follow the option', function()
    compare('#+OPTIONS: toc:nil <:nil\n<2030-01-01 Tue>\n\nIn text <2030-01-01 Tue> stays.\n\n[2030-01-01 Tue] <2030-01-02 Wed>\n')
    compare('#+OPTIONS: toc:nil <:active\n<2030-01-01 Tue> [2030-01-02 Wed]\n')
  end)

  it('broken links: marked or dropped', function()
    compare('#+OPTIONS: toc:nil broken-links:mark\nA [[nowhere]] b [[#noid][desc]] c.\n')
    compare('#+OPTIONS: toc:nil broken-links:t\nA [[nowhere]] b [[#noid][desc]] c.\n')
  end)

  it('captions and numbers of tables, figures and listings; links to them', function()
    compare('#+OPTIONS: toc:nil\n#+CAPTION: First\n#+NAME: t1\n| a |\n\n| no caption |\n\n#+CAPTION: Second\n#+NAME: t2\n| b |\n\n#+CAPTION: Fig\n#+NAME: f1\n[[file:a.png]]\n\n#+CAPTION: Code\n#+NAME: c1\n#+begin_src sh\nx\n#+end_src\n\nSee [[t1]], [[t2]], [[f1]], [[c1]] and [[t2][the table]].\n')
  end)

  it('line numbers of code continue with +n', function()
    compare('#+OPTIONS: toc:nil\n#+begin_src sh -n\na\nb\n#+end_src\n\n#+begin_src sh +n\nc\n#+end_src\n\n#+begin_example -n 98\nd\ne\nf\n#+end_example\n\n#+begin_src sh +n 10\ng\n#+end_src\n')
  end)

  it('empty lines at the end of a block or a section', function()
    compare('#+OPTIONS: toc:nil\n#+begin_quote\nquoted\n\n\n#+end_quote\n\n#+begin_center\ncentered\n\n#+end_center\n#+begin_note\nnote\n\n#+end_note\n\n\n* H\ntext\n\n\n** Sub\n\n- item\n\n\n')
  end)

  it('lists inside lists, text and blocks inside items', function()
    compare('#+OPTIONS: toc:nil\n- one\n\n  para in one\n\n  #+begin_quote\n  quoted\n  #+end_quote\n- two\n  1. a\n  2. b\n     - deep :: term\n- [ ] three\n\n\n1. new list\n   | t |\n2. end\n')
  end)

  it('special characters are escaped everywhere but in raw HTML', function()
    compare('#+OPTIONS: toc:nil\n* A <b> & "c"\nText <i> & =<v>= ~&c~ [[https://e.com/?a=1&b=2][x & y]].\n\n#+begin_src html\n<p>&amp;</p>\n#+end_src\n\n#+HTML: <hr class="x">\n\n| <a> | & |\n\n- <li> :: &\n')
  end)

  it('macros in headings, text and tables', function()
    compare('#+TITLE: Macro doc\n#+AUTHOR: Ann\n#+MACRO: twice $1 and $1\n#+MACRO: wrap *$1* ($2)\n#+OPTIONS: toc:nil\n* {{{twice(x)}}}\n{{{wrap(a\\, b,c)}}} by {{{author}}} in {{{title}}}; {{{n}}} {{{n}}} {{{n(f)}}}.\n\n| {{{twice(y)}}} |\n')
  end)
  it('what an option leaves out keeps the blank after it', function()
    compare('#+OPTIONS: toc:nil f:nil stat:nil\nA n[fn:1] [50%] x. B [1/2] y [fn:1] z. [2/2] start.\n\n[fn:1] Note.\n')
  end)
end)

describe('export to HTML: without Emacs', function()
  it('a link that points nowhere is kept as text and reported', function()
    local html, info = Html.export({ '#+OPTIONS: toc:nil', 'See [[nowhere][the place]] and [[gone]].' }, { body_only = true })
    H.ok(html:find('<i>the place</i> and <i>gone</i>', 1, true), html)
    H.eq({ 'nowhere', 'gone' }, info.broken)
  end)

  it('every reference to a footnote gets an id of its own', function()
    local html = body('#+OPTIONS: toc:nil\na[fn:1] b[fn:1] c[fn:1]\n\n[fn:1] N.')
    H.ok(html:find('id="fnr.1"', 1, true) and html:find('id="fnr.1.1"', 1, true) and html:find('id="fnr.1.2"', 1, true), html)
  end)

  it('a footnote inside a footnote is listed too', function()
    local html = body('#+OPTIONS: toc:nil\na[fn:1]\n\n[fn:1] One[fn:2].\n\n[fn:2] Two.')
    H.ok(html:find('id="fn.2"', 1, true), html)
  end)

  it('inline code: the result stands for the code unless :exports says otherwise', function()
    H.ok(body('#+OPTIONS: toc:nil\nsrc_sh{echo 1} {{{results(=1=)}}} x'):find('\n<code>1</code> x', 1, true))
    H.ok(body('#+OPTIONS: toc:nil\nsrc_sh{echo 1} x'):find('<code class="src src-sh">echo 1</code> x', 1, true))
    H.ok(body('#+OPTIONS: toc:nil\nsrc_sh[:exports both]{echo 1} {{{results(=1=)}}} x'):find('<code class="src src-sh">echo 1</code> <code>1</code> x', 1, true))
    H.ok(body('#+OPTIONS: toc:nil\na src_sh[:exports none]{echo 1} {{{results(=1=)}}} x'):find('\na x', 1, true))
    H.ok(body('#+OPTIONS: toc:nil\na call_f(x=1) {{{results(=2=)}}} x'):find('a <code>2</code> x', 1, true))
  end)

  it('attributes: on paragraphs, lists, blocks, tables and pictures', function()
    local html = body('#+OPTIONS: toc:nil\n#+ATTR_HTML: :class c1 :title A "quoted" title\npara\n\n#+ATTR_HTML: :class c2\n- x\n\n#+ATTR_HTML: :class c3 :id own\n#+begin_example\ne\n#+end_example\n\n#+ATTR_HTML: :border 0 :class c4\n| t |\n\n#+ATTR_HTML: :width 100 :alt Alt text\n[[file:p.svg]]\n')
    H.ok(html:find('<p class="c1" title="A &quot;quoted&quot; title">', 1, true), html)
    H.ok(html:find('<ul class="org-ul c2">', 1, true), html)
    H.ok(html:find('<pre class="example c3" id="own">', 1, true), html)
    H.ok(html:find('<table border="0" cellspacing="0" cellpadding="6" rules="groups" frame="hsides" class="c4">', 1, true), html)
    H.ok(html:find('<img src="p.svg" alt="Alt text" class="org-svg" width="100" />', 1, true), html)
  end)

  it('links to files: other org files become pages, absolute paths get a scheme', function()
    local html = body('#+OPTIONS: toc:nil\n[[file:a.org][a]] [[file:sub/b.ORG::#sec][b]] [[file:/abs/c.txt][c]] [[file:d.pdf]] [[./e.org]]')
    H.ok(html:find('<a href="a.html">a</a> <a href="sub/b.html#sec">b</a> <a href="file:///abs/c.txt">c</a> <a href="d.pdf">d.pdf</a> <a href="./e.html">./e.html</a>', 1, true), html)
  end)

  it('the whole page: title, author, style, MathJax only when there is mathematics', function()
    local page = Html.export({ '#+TITLE: A <b> *page*', '#+SUBTITLE: Sub', '#+AUTHOR: Ann & Bo', '#+DATE: 2030-01-01', '#+LANGUAGE: de', '#+DESCRIPTION: About "it"', '#+HTML_HEAD: <link rel="x">', 'Text.' })
    H.ok(page:match('^<!DOCTYPE html>\n<html lang="de">'), page)
    H.ok(page:find('<title>A &lt;b&gt; page</title>', 1, true), page)
    H.ok(page:find('<meta name="author" content="Ann &amp; Bo" />', 1, true), page)
    H.ok(page:find('<meta name="description" content="About &quot;it&quot;" />', 1, true), page)
    H.ok(page:find('<link rel="x">', 1, true), page)
    H.ok(page:find('<h1 class="title">A &lt;b&gt; <b>page</b>\n<br />\n<span class="subtitle">Sub</span>\n</h1>', 1, true), page)
    H.ok(page:find('<p class="author">Author: Ann &amp; Bo</p>', 1, true), page)
    H.ok(page:find('<p class="date">Date: 2030-01-01</p>', 1, true), page)
    H.ok(not page:find('MathJax', 1, true), page)
    H.ok(page:match('</body>\n</html>\n$'), page)
    page = Html.export({ '#+OPTIONS: title:nil author:nil date:nil timestamp:nil', '#+TITLE: T', '#+AUTHOR: A', 'Math \\(x\\).' })
    H.ok(page:find('MathJax', 1, true), page)
    H.ok(not page:find('<h1', 1, true) and not page:find('id="postamble"', 1, true), page)
  end)

  it('headings use the TODO keywords they are given when the file declares none', function()
    local html = Html.export({ '* WAIT one', '* TODO two' }, { body_only = true, todo_keywords = { WAIT = false, FIN = true } })
    H.ok(html:find('<span class="todo WAIT">WAIT</span> one', 1, true), html)
    H.ok(html:find('</span> TODO two', 1, true), html)
  end)
end)

describe('export: the command', function()
  local Export = require('orgmode.export')

  local function open(text, name)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    local path = dir .. '/' .. (name or 'doc.org')
    H.write(path, text)
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    return dir
  end

  it('writes the page next to the file', function()
    local dir = open('#+TITLE: Doc\n* One\ntext\n')
    local target = Export.native({ extension = 'html', quiet = true })
    vim.cmd('bwipeout!')
    H.eq(dir .. '/doc.html', target)
    local page = H.read(target)
    H.ok(page:find('<h1 class="title">Doc</h1>', 1, true), page)
    H.ok(page:find('One</h2>', 1, true), page)
  end)

  it('uses what is in the buffer, saved or not, and EXPORT_FILE_NAME', function()
    local dir = open('#+EXPORT_FILE_NAME: other\nold\n')
    vim.api.nvim_buf_set_lines(0, 1, 2, false, { 'new text' })
    local target = Export.native({ extension = 'html', quiet = true })
    vim.cmd('bwipeout!')
    H.eq(dir .. '/other.html', target)
    H.ok(H.read(target):find('new text', 1, true))
  end)

  it('the entry at the cursor, and the body only', function()
    local dir = open('* One\n* Two\n:PROPERTIES:\n:EXPORT_FILE_NAME: two.html\n:END:\ntwo text\n** Below\n* Three\n')
    vim.api.nvim_win_set_cursor(0, { 6, 0 })
    Export.scope.subtree, Export.scope.body_only = true, true
    local target = Export.native({ extension = 'html', quiet = true })
    Export.scope.subtree, Export.scope.body_only = false, false
    vim.cmd('bwipeout!')
    H.eq(dir .. '/two.html', target)
    local page = H.read(target)
    H.ok(page:find('two text', 1, true) and page:find('Below</h2>', 1, true), page)
    H.ok(not page:find('Three', 1, true) and not page:find('<html', 1, true) and not page:find('One', 1, true), page)
  end)

  it('to_string uses the TODO keywords of the configuration', function()
    local html = Export.to_string('html', { '* TODO a', '* DONE b' }, { body_only = true })
    H.ok(html:find('<span class="todo TODO">TODO</span> a', 1, true), html)
    H.ok(html:find('<span class="done DONE">DONE</span> b', 1, true), html)
  end)
end)
