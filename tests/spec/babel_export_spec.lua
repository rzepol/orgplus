local H = require('tests.helpers')
local Babel = require('orgmode.babel')
local config = require('orgmode.config')
local Export = require('orgmode.export')

local function has(text, part)
  H.ok(text:find(part, 1, true), ('Missing %s in %s'):format(part, text))
end

local function lacks(text, part)
  H.ok(not text:find(part, 1, true), ('Unexpected %s in %s'):format(part, text))
end

local function render(text, opts)
  local lines = vim.split(text, '\n')
  local copy = vim.list_slice(lines)
  local output =
    Export.to_string('html', lines, vim.tbl_extend('keep', opts or {}, { evaluate = true, body_only = true }))
  H.eq(copy, lines)
  return output
end

local function test(name, fn)
  it(name, function()
    local ask, confirm, use = Babel._confirm, config.org_confirm_babel_evaluate, config.org_export_use_babel
    local questions = {}
    Babel._confirm = function(message)
      table.insert(questions, message)
      return 'yes'
    end
    local ok, err = pcall(fn, questions)
    require('orgmode.babel.session').kill_all()
    Babel._confirm, config.org_confirm_babel_evaluate, config.org_export_use_babel = ask, confirm, use
    if not ok then
      error(err, 0)
    end
  end)
end

local block = '#+begin_src sh :exports results\necho fresh\n#+end_src'
local stored = block .. '\n\n#+RESULTS:\n: saved'
describe('opt-in evaluation during native export', function()
  test('defaults to existing results even with document settings and confirmation disabled', function(questions)
    H.eq(false, config.org_export_use_babel)
    local text = '#+BIND: org-export-use-babel t\n#+OPTIONS: evaluate:t\n' .. stored
    config.org_confirm_babel_evaluate = false
    local html = Export.to_string('html', vim.split(text, '\n'), { body_only = true })
    has(html, 'saved')
    lacks(html, 'fresh')
    H.eq(0, #questions)
    config.org_export_use_babel = true
    has(Export.to_string('html', vim.split(stored, '\n')), 'fresh')
    has(render(stored, { evaluate = false }), 'saved')
  end)

  test('refreshes results in the export copy only and honors all four export modes', function(questions)
    local html = render(stored .. '\n\n' .. [[#+begin_src sh :exports both :async yes
echo second
#+end_src
#+begin_src sh :exports code
echo literal
#+end_src
#+begin_src sh :exports none
echo absent
#+end_src]])
    has(html, 'fresh')
    lacks(html, 'echo fresh')
    lacks(html, 'saved')
    has(html, 'echo second')
    has(html, 'echo literal')
    lacks(html, 'absent')
    H.eq(2, #questions)
  end)

  test('denied and disabled blocks retain stored results and query-export always asks', function(questions)
    config.org_confirm_babel_evaluate = false
    for _, eval in ipairs({ 'no', 'never', 'no-export', 'never-export' }) do
      has(render((stored:gsub('sh ', 'sh :eval ' .. eval .. ' '))), 'saved')
    end
    H.eq(0, #questions)
    has(render((stored:gsub('sh ', 'sh :eval query-export '))), 'fresh')
    H.eq(1, #questions)
    Babel._confirm = function()
      return 'no'
    end
    has(render((stored:gsub('sh ', 'sh :eval query '))), 'saved')
  end)

  test('skips hidden headings, archive bodies, nested comments and stored result blocks', function(questions)
    local text = table.concat({
      '#+begin_comment',
      block,
      '#+end_comment',
      '#+begin_example',
      block,
      '#+end_example',
      '#+RESULTS:',
      block,
      '* COMMENT Secret',
      block,
      '* Private :noexport:',
      block,
      '** Child',
      block,
      '* Archive :ARCHIVE:',
      block,
      '* Visible',
      block,
    }, '\n')
    has(render(text), 'fresh')
    H.eq(1, #questions)
  end)

  test('honors selection tags, task filters and parent properties when exporting an entry', function(questions)
    local text = table.concat({
      '#+OPTIONS: tasks:nil',
      block,
      '* Parent',
      block,
      '** Chosen :export:',
      block,
      '** TODO Task :export:',
      block,
      '* Other',
      block,
    }, '\n')
    has(render(text), 'fresh')
    H.eq(1, #questions)
    local sub = '* Parent\n:PROPERTIES:\n:header-args: :eval never-export\n:END:\n** Entry\n' .. stored
    has(render(sub, { subtree = 5 }), 'saved')
    H.eq(1, #questions)
    has(render('* A\n' .. block .. '\n* B\n' .. block, { subtree = 5 }), 'fresh')
    H.eq(2, #questions)
  end)

  test('limits partial views and included files to stored results', function(questions)
    has(render(stored, { region = { 1, 6 } }), 'saved')
    has(render('#+INCLUDE: "' .. H.tmp_org(stored) .. '"'), 'saved')
    H.eq(0, #questions)
  end)

  test('evaluates calls and inline prose, preserving code spans and inline order', function(questions)
    local text = [[#+name: n
#+begin_src sh :var x=0
echo $((x+1))
#+end_src

#+call: n(41)

Text src_sh{echo abc} {{{results(=old=)}}} and call_n(20). =src_sh{echo bad}=]]
    local html = render(text)
    has(html, '42')
    has(html, '<code>abc</code>')
    has(html, '<code>21</code>')
    lacks(html, '<code>old</code>')
    H.eq(3, #questions)
  end)

  test('does not allow a call to override a forbidden target or run hidden code', function(questions)
    local text = [[#+name: forbidden
#+begin_src sh :eval never-export
echo nope
#+end_src

#+call: forbidden[:eval yes]()
#+call: hidden()
* COMMENT Hidden
#+name: hidden
#+begin_src sh
echo secret
#+end_src]]
    render(text)
    H.eq(0, #questions)
  end)

  test('a skipped dependency aborts the calculation before running the consumer', function()
    local text = [[#+name: x
#+begin_src sh :eval never-export
echo 4
#+end_src
#+begin_src sh :var n=x() :exports results
echo $n
#+end_src]]
    local ok, message = pcall(render, text)
    H.eq(false, ok)
    has(message, 'disabled')
  end)

  test('uses document order in sessions and does not execute generated code', function(questions)
    local text = [[#+PROPERTY: header-args:sh :session one :exports results
#+begin_src sh
v=40
#+end_src

#+begin_src sh
echo $((v+2))
#+end_src

#+begin_src sh :results raw output
printf '#+begin_src sh :exports results\necho bad\n#+end_src\n'
#+end_src]]
    has(render(text), '42')
    H.eq(3, #questions)
  end)

  test('propagates a failed interpreter instead of publishing an empty result', function()
    local ok, message = pcall(render, block:gsub('echo fresh', 'exit 3'), {})
    H.eq(false, ok)
    has(message, 'exited with code 3')
  end)
end)

describe('export evaluation boundaries', function()
  test('rejects noweb snippets from hidden or disabled blocks', function(questions)
    for _, source in ipairs({
      '* COMMENT Hidden\n#+name: snippet\n' .. block,
      '#+name: snippet\n#+begin_src sh :eval no-export\necho hidden\n#+end_src',
    }) do
      local doc = '#+begin_src sh :exports results :noweb yes\n<<snippet>>\n#+end_src\n\n' .. source
      local ok, message = pcall(render, doc)
      H.eq(false, ok)
      has(message, 'excluded from export')
    end
    H.eq(0, #questions)
  end)

  test('uses the Org file directory for a noncurrent source and preserves the on-disk file', function()
    local file = H.tmp_org('')
    local doc = '#+begin_src sh :exports results\npwd\n#+end_src'
    H.write(file, doc)
    has(render(doc, { filename = file }), vim.fs.dirname(file))
    H.eq(doc, H.read(file))
  end)

  test('publishing requires its own opt-in and invalidates cached exports on a change', function(questions)
    local publish = require('orgmode.export.publish')
    local file = H.tmp_org(stored)
    local project = { base_directory = vim.fs.dirname(file), publishing_directory = vim.fn.tempname() }
    local opts = { cache = {} }
    config.org_export_use_babel = true
    local first = publish.publish_file(project, file, opts)
    has(H.read(first[1]), 'saved')
    H.eq(0, #questions)
    project.evaluate = true
    local second = publish.publish_file(project, file, opts)
    has(H.read(second[1]), 'fresh')
    H.eq(nil, publish.publish_file(project, file, opts))
    project.evaluate = false
    has(H.read(publish.publish_file(project, file, opts)[1]), 'saved')
    H.eq(1, #questions)
  end)

  test('respects global header defaults consistently when selecting and rendering blocks', function(questions)
    local original = config.org_babel_default_header_args
    config.org_babel_default_header_args = { [':exports'] = 'results' }
    local ok, html = pcall(render, '#+begin_src sh\necho global\n#+end_src')
    config.org_babel_default_header_args = original
    H.ok(ok, html)
    has(html, 'global')
    lacks(html, 'echo global')
    H.eq(1, #questions)
  end)
end)

test('a subtree retains its inherited export mode after the root heading is removed', function(questions)
  local text = [[* Parent
:PROPERTIES:
:header-args:sh: :exports results
:END:
** Entry
#+begin_src sh
echo inherited
#+end_src]]
  local html = render(text, { subtree = 5 })
  has(html, 'inherited')
  lacks(html, 'echo inherited')
  H.eq(1, #questions)
end)
