-- Markdown export, compared with Emacs's (ox-md).
local H = require('tests.helpers')
local Md = require('orgmode.export.md')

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
  local expected = H.emacs({ path, '--eval', line and ('(oracle-export "md" %d)'):format(line) or '(oracle-export "md")' })
  local ours = Md.export(vim.fn.readfile(path), { filename = path, body_only = true, subtree = line })
  H.eq(number_ids(expected), number_ids(ours))
end

local function compare(text)
  same_as_emacs(H.tmp_org(text))
end

local function body(text)
  return (Md.export(vim.split(text, '\n', { plain = true }), { body_only = true }))
end

describe('export to Markdown: compared with Emacs', function()
  for index = 1, 8 do
    it(('sample %d'):format(index), function()
      same_as_emacs(fixtures .. ('sample%d.org'):format(index))
    end)
  end

  it('characters that mean something in Markdown are escaped', function()
    compare('#+OPTIONS: toc:nil\nA * star, an _ underscore, a ` tick, a \\ backslash and ![not an image].\n# not a comment? no: this line is one\n#hash at the start of a paragraph\n\nLine one\n#hash on a second line\n')
  end)

  it('code spans with backticks inside', function()
    compare('#+OPTIONS: toc:nil\nA =plain= and =with ` tick= and =`starts= and =ends`= and ~code~ and ~a `` b~.\n')
  end)

  it('headings: keyword, priority, tags, deep levels, levels past six', function()
    compare('#+OPTIONS: toc:nil pri:t H:8\n* TODO [#A] One :a:b:\n** Two\n*** Three\n**** Four\n***** Five\n****** Six\n******* Seven\ntext seven\n******** Eight\n')
  end)

  it('headings below the level of the option become list items', function()
    compare('#+OPTIONS: toc:nil H:1 num:nil\n* One\ntext\n** Two\ntext two\n\nmore two\n*** Three\n- item\n** Two B\n')
    compare('#+OPTIONS: toc:nil H:1\n* One\n** Two\ntext\n*** Three\ndeep\n** Two B\n')
  end)

  it('table of contents: numbers, depth, tags, unnumbered entries, a local one', function()
    compare('#+OPTIONS: toc:2\n* One :tag:\n** One A\n*** deep\n* Two\n:PROPERTIES:\n:UNNUMBERED: t\n:END:\n#+TOC: headlines 1 local\n** Two A\n** Two B\n* Three\n')
    compare('#+OPTIONS: toc:t num:nil\n* One\n** One A\n* Two\n')
  end)

  it('anchors only on headings something points to', function()
    compare('#+OPTIONS: toc:nil\n* One\n:PROPERTIES:\n:CUSTOM_ID: one\n:END:\n* Two\n:PROPERTIES:\n:ID: two-id\n:END:\n* Three\n:PROPERTIES:\n:CUSTOM_ID: three\n:END:\nSee [[#one]], [[id:two-id][two]], [[Three]] and [[*One][star]].\n')
  end)

  it('lists: numbers, counters, boxes, terms, text and code inside items', function()
    compare('#+OPTIONS: toc:nil\n1. one\n2. [@5] five\n3. six\n   - [ ] box\n   - [X] done\n     more text\n\n     second paragraph\n\n     #+begin_src sh\n     echo x\n     #+end_src\n   - term :: desc\n10. ten\n\n- loose\n\n- items\n')
  end)

  it('quotes with several elements, rules, raw Markdown and HTML', function()
    compare('#+OPTIONS: toc:nil\n#+begin_quote\nFirst.\n\nSecond.\n\n- item\n#+end_quote\n\n-----\n\n#+MD: <kbd>raw md</kbd>\n#+HTML: <hr>\n\n#+begin_export markdown\n**raw**\n#+end_export\n\n#+begin_export html\n<b>h</b>\n#+end_export\n\n#+begin_export latex\nnope\n#+end_export\n')
  end)

  it('links: files, pictures with captions, mail, numbered targets', function()
    compare('#+OPTIONS: toc:nil\n[[file:a.org][a]] [[file:b.org]] [[file:/abs/c.txt][c]] [[mailto:x@y.z]] [[https://e.com/a b][spaced]] https://e.com/plain\n\n#+CAPTION: A caption\n[[file:pic.png]]\n\n[[https://e.com/p.jpg]]\n\n#+NAME: tab\n| x |\n\n| y <<in table>> |\n\nSee [[tab]] and [[in table]] and [[tab][described]].\n')
  end)

  it('mathematics', function()
    compare('#+OPTIONS: toc:nil\nInline \\(a_1\\) and $b^2$, display \\[c\\] and $$d$$, a command \\frac{1}{2}.\n\n\\begin{equation}\nx_1 = y\n\\end{equation}\n')
  end)

  it('footnotes: named, numbered, inline, with several paragraphs', function()
    compare('#+OPTIONS: toc:nil\nA[fn:1] b[fn:name] c[fn::inline *note*] d[fn:1].\n\n[fn:1] First.\n\n[fn:name] Named with\ntwo lines.\n\n  And a second paragraph.\n')
  end)

  it('one entry', function()
    local path = H.tmp_org('#+OPTIONS: toc:nil\n* One\n* Two\ntwo text\n** Two A\na text\n* Three\n')
    same_as_emacs(path, 3)
  end)

  it('options that switch markup off', function()
    compare('#+OPTIONS: toc:nil *:nil ^:nil e:nil -:nil\nA *b* /i/ _u_ x^2 y_2 \\alpha a--b.\n')
  end)
  it('what an option leaves out keeps the blank after it', function()
    compare('#+OPTIONS: toc:nil f:nil stat:nil\nA n[fn:1] [50%] x. B [1/2] y [fn:1] z. [2/2] start.\n\n[fn:1] Note.\n')
  end)
end)

describe('export to Markdown: without Emacs', function()
  it('the whole file starts with the title as a heading', function()
    local text = Md.export({ '#+TITLE: The *title*', '#+OPTIONS: toc:nil', 'Text.', '* Head' })
    H.eq('# The **title**\n\nText.\n\n\n# Head\n', text)
    text = Md.export({ '#+TITLE: T', '#+OPTIONS: toc:nil title:nil', 'Text.' })
    H.eq('Text.\n', text)
  end)

  it('a link that points nowhere keeps its text and is reported', function()
    local text, info = Md.export({ '#+OPTIONS: toc:nil', 'See [[nowhere][the place]] and [[gone]].' }, { body_only = true })
    H.ok(text:find('See the place and gone.', 1, true), text)
    H.eq({ 'nowhere', 'gone' }, info.broken)
  end)

  it('inline code with a stored result shows the result', function()
    H.ok(body('#+OPTIONS: toc:nil\nsrc_sh{echo 1} {{{results(=1=)}}} x'):find('`1` x', 1, true))
  end)
end)
