-- Beamer export, compared with Emacs's ox-beamer.
local H = require('helpers')
local Beamer = require('orgmode.export.beamer')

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

local function tidy(text)
  return (number_ids(text):gsub('^%% Created[^\n]*\n', ''):gsub('%s+$', ''))
end

local function body(text)
  local path = H.tmp_org(text)
  local expected = H.emacs({ path, '--eval', [[(progn (require 'ox-beamer) (oracle-export "beamer"))]] })
  local ours = Beamer.export(vim.fn.readfile(path), { filename = path, body_only = true })
  H.eq(tidy(expected), tidy(ours))
end

local function document(text)
  local path = H.tmp_org(text)
  local expected = H.emacs({ path, '--eval', [[(progn (require 'ox-beamer) (oracle-export-document "beamer"))]] })
  local ours = Beamer.export(vim.fn.readfile(path), { filename = path })
  H.eq(tidy(expected), tidy(ours))
end

describe('beamer export: frames, sections and blocks', function()
  it('top entries are frames, those below are blocks', function()
    body([==[
* First frame
Some text.
- one
- two
** A block
Inside the block.
** Another
More.
* Second frame
Text.
]==])
  end)

  it('H:2 makes sections of the top entries', function()
    body([==[
#+OPTIONS: H:2
* Section one
Text of the section.
** Frame
Body.
*** Block
In it.
**** Deeper
Deep.
* Section two
** Other frame
]==])
  end)

  it('H:3 gives sections and subsections', function()
    body([==[
#+OPTIONS: H:3
* Section
** Subsection
*** Frame
Body.
**** Block
In.
]==])
  end)

  it('a BEAMER_env of frame sets the level in its subtree', function()
    body([==[
* Section here
** A frame lower down
:PROPERTIES:
:BEAMER_env: frame
:END:
Body.
*** Its block
In.
* Plain top frame
Text.
]==])
  end)

  it('a full frame has no title; a frame can have a subtitle', function()
    body([==[
* Hidden title
:PROPERTIES:
:BEAMER_env: fullframe
:END:
Only the body.
* With subtitle
:PROPERTIES:
:BEAMER_subtitle: The /sub/ title
:END:
Body.
]==])
  end)

  it('options, actions and a label of the frame', function()
    body([==[
* One
:PROPERTIES:
:BEAMER_opt: shrink=5,t
:BEAMER_act: <2->
:END:
Body.
* Two
:PROPERTIES:
:BEAMER_opt: allowframebreaks
:BEAMER_act: [<+->]
:END:
Body.
* Three
:PROPERTIES:
:BEAMER_opt: label=mine,plain
:END:
Body.
* Four
:PROPERTIES:
:BEAMER_opt: label={with:colon}
:END:
Body.
]==])
  end)

  it('options written between brackets lose them', function()
    -- Emacs leaves the closing bracket in, which LaTeX cannot read
    local out = Beamer.export({ '* Two', ':PROPERTIES:', ':BEAMER_opt: [allowframebreaks,t]', ':END:', 'Body.' }, { body_only = true })
    H.ok(out:find('\\begin{frame}[allowframebreaks,t]{Two}', 1, true), out)
  end)

  it('verbatim text makes a frame fragile', function()
    body([==[
* Source
#+begin_src python
print(1)
#+end_src
* Inline ~code~ in the title
Text.
* Verbatim in a block
** Block
With =verbatim= text.
* Example

#+begin_example
shown
#+end_example
* Fixed
: fixed width
* Already fragile
:PROPERTIES:
:BEAMER_opt: fragile
:END:
~x~
* Not fragile
Just text.
]==])
  end)

  it('a fragile frame that shows \\end{frame} uses another environment', function()
    document([==[
#+OPTIONS: toc:nil
* Frame
#+begin_example
\begin{frame} and \end{frame}
#+end_example
]==])
  end)
end)

describe('beamer export: environments', function()
  it('every block environment', function()
    body([==[
* Frame
** Block
b
** Alert                                                    :B_alertblock:
:PROPERTIES:
:BEAMER_env: alertblock
:END:
a
** Verse
:PROPERTIES:
:BEAMER_env: verse
:END:
v
** Quotation
:PROPERTIES:
:BEAMER_env: quotation
:END:
q
** Quote
:PROPERTIES:
:BEAMER_env: quote
:END:
Q
** Structure
:PROPERTIES:
:BEAMER_env: structureenv
:END:
s
** Theorem
:PROPERTIES:
:BEAMER_env: theorem
:END:
t
** Definition
:PROPERTIES:
:BEAMER_env: definition
:END:
d
** Example
:PROPERTIES:
:BEAMER_env: example
:END:
e
** Example block
:PROPERTIES:
:BEAMER_env: exampleblock
:END:
E
** Proof
:PROPERTIES:
:BEAMER_env: proof
:END:
p
** Only
:PROPERTIES:
:BEAMER_env: onlyenv
:BEAMER_act: <2>
:END:
O
** Box
:PROPERTIES:
:BEAMER_env: beamercolorbox
:BEAMER_opt: rounded=true
:END:
o
]==])
  end)

  it('actions and options of blocks', function()
    body([==[
* Frame
** Block
:PROPERTIES:
:BEAMER_act: <2->
:END:
b
** Default action
:PROPERTIES:
:BEAMER_act: [<+->]
:BEAMER_env: theorem
:END:
t
** With *bold* title
:PROPERTIES:
:BEAMER_env: definition
:BEAMER_act: 3
:END:
d
]==])
  end)

  it('columns', function()
    body([==[
* Frame
Before.
** Left                                                           :BMCOL:
:PROPERTIES:
:BEAMER_col: 0.4
:END:
left
** Right                                                          :BMCOL:
:PROPERTIES:
:BEAMER_col: 0.6
:BEAMER_act: <2->
:END:
right
** A block between
plain
** Column with a block
:PROPERTIES:
:BEAMER_col: 0.5
:BEAMER_env: block
:BEAMER_opt: t
:END:
boxed
* Explicit columns
** Columns                                                    :B_columns:
:PROPERTIES:
:BEAMER_env: columns
:BEAMER_opt: T
:END:
*** One
:PROPERTIES:
:BEAMER_col: 0.5
:END:
1
*** Two
:PROPERTIES:
:BEAMER_col: 0.5
:END:
2
* Columns first
** Only
:PROPERTIES:
:BEAMER_col: 0.3
:END:
x
]==])
  end)

  it('notes, an appendix, ignored headings and a frame shown again', function()
    body([==[
* First
:PROPERTIES:
:CUSTOM_ID: first
:END:
Body.
** A note                                                        :B_note:
:PROPERTIES:
:BEAMER_env: note
:END:
Speaker note.
** No heading                                                  :B_noteNH:
:PROPERTIES:
:BEAMER_env: noteNH
:BEAMER_act: <2>
:END:
Only this.
* Ignored
:PROPERTIES:
:BEAMER_env: ignoreheading
:END:
Text outside frames.
* Again
:PROPERTIES:
:BEAMER_env: againframe
:BEAMER_ref: #first
:BEAMER_act: <2>
:BEAMER_opt: shrink
:END:
* Again by title
:PROPERTIES:
:BEAMER_env: againframe
:BEAMER_ref: *First
:END:
* Appendix
:PROPERTIES:
:BEAMER_env: appendix
:END:
* After the appendix
Text.
]==])
  end)

  it('an unknown environment is an error', function()
    local ok, err = pcall(Beamer.export, { '* Frame', '** Bad', ':PROPERTIES:', ':BEAMER_env: nosuch', ':END:', 'x' }, { body_only = true })
    H.ok(not ok)
    H.ok(tostring(err):find('Wrong block type', 1, true), tostring(err))
  end)
end)

describe('beamer export: text', function()
  it('bold is an alert; overlays on bold, items and lists', function()
    body([==[
* Frame
Some *bold* and *@@beamer:<2->@@later* text, /italic/ too.
- @@beamer:<1->@@ first
- @@beamer:<2->@@ second
- plain
#+ATTR_BEAMER: :overlay <+->
- stepwise
- items
#+ATTR_BEAMER: :environment enumerate :options [a)] :overlay +-
- with
- options
1. numbered
2. @@beamer:<3>@@ three
- term :: @@beamer:<2>@@ described
]==])
  end)

  it('snippets, keywords and export blocks for beamer', function()
    body([==[
* Frame
Text @@beamer:\pause@@ after, @@latex:\LaTeX@@ and @@html:<b>no</b>@@ end.
#+BEAMER: \pause
#+LATEX: \bigskip
#+begin_export beamer
\only<2>{Seen}
#+end_export
#+begin_export latex
\vfill
#+end_export
#+begin_export html
<p>no</p>
#+end_export
]==])
  end)

  it('links to entries and radio targets', function()
    body([==[
#+OPTIONS: H:2
* Section
:PROPERTIES:
:CUSTOM_ID: sec
:END:
** Frame one
:PROPERTIES:
:CUSTOM_ID: one
:END:
See [[#two][the second]] and [[*Frame two]] and [[#sec]].
A <<<radio word>>> is here.
** Frame two
:PROPERTIES:
:CUSTOM_ID: two
:END:
Back to [[#one][@@beamer:<2>@@one]] and the radio word.
]==])
  end)

  it('markup in a section title', function()
    body([==[
#+OPTIONS: H:2
* A *bold* and /italic/ section
:PROPERTIES:
:BEAMER_act: 2-
:END:
** Frame with *bold* title
Text.
]==])
  end)

  it('a table of contents by keyword', function()
    body([==[
* Contents
#+TOC: headlines
* More
#+TOC: headlines 2
#+TOC: headlines [currentsection]
]==])
  end)

  it('tables, quotes and pictures as in LaTeX', function()
    body([==[
* Frame
| a | b |
|---+---|
| 1 | 2 |

#+begin_quote
Quoted.
#+end_quote

#+ATTR_BEAMER: :overlay <2>
[[file:pic.png]]
]==])
  end)
end)

describe('beamer export: the document', function()
  it('the default document', function()
    document([==[
#+TITLE: A Talk
#+DATE: 2031-05-06
* Frame
Text.
]==])
  end)

  it('themes, a subtitle, a header and class options', function()
    document([==[
#+TITLE: A Talk
#+SUBTITLE: About things
#+DATE: 2031-05-06
#+LATEX_CLASS_OPTIONS: [aspectratio=169]
#+BEAMER_THEME: Madrid [height=20pt]
#+BEAMER_COLOR_THEME: beaver
#+BEAMER_FONT_THEME: serif
#+BEAMER_INNER_THEME: rounded
#+BEAMER_OUTER_THEME: [footline=authortitle]miniframes
#+BEAMER_HEADER: \setbeamertemplate{navigation symbols}{}
#+LATEX_HEADER: \usepackage{tikz}
#+OPTIONS: H:2 toc:2 num:1
* Section
** Frame
Text.
]==])
  end)

  it('without a title page or an outline', function()
    document([==[
#+OPTIONS: toc:nil title:nil
* Frame
Text.
]==])
  end)

  it('the sample talk', function()
    document([==[
#+TITLE: A Talk
#+DATE: 2031-05-06
#+BEAMER_THEME: Madrid
#+OPTIONS: H:2 toc:t
* Section one
** First frame
Some text.
- one
- two
*** A block
Inside the block.
*** Theorem                                                       :B_theorem:
:PROPERTIES:
:BEAMER_env: theorem
:END:
It holds.
** Second frame
:PROPERTIES:
:BEAMER_opt: fragile
:BEAMER_act: <2->
:END:
#+begin_src python
print(1)
#+end_src
*** Left                                                          :BMCOL:
:PROPERTIES:
:BEAMER_col: 0.4
:END:
left text
*** Right                                                         :BMCOL:
:PROPERTIES:
:BEAMER_col: 0.6
:END:
right text
* Section two
** Notes frame
Body.
*** A note                                                        :B_note:
:PROPERTIES:
:BEAMER_env: note
:END:
Speaker note.
** Last *bold* frame
Text with @@beamer:\pause@@ pause and *bold*.
]==])
  end)
end)

describe('beamer export: the command', function()
  it('writes the .tex file of a presentation', function()
    local Export = require('orgmode.export')
    vim.cmd('silent! %bwipeout!')
    local path = H.tmp_org('#+TITLE: Talk\n* Frame\nText.\n')
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    local target = Export.native_beamer({ quiet = true })
    H.eq((path:gsub('%.org$', '.tex')), target)
    local text = H.read(target)
    H.ok(text:find('\\documentclass[presentation]{beamer}', 1, true), text)
    H.ok(text:find('{Frame}', 1, true))
    os.remove(target)
  end)
end)
