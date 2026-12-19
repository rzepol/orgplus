-- Capture types other than an entry: item, checkitem, table-line, plain.
local H = require('helpers')
local Template = require('orgmode.capture.template')
local Place = require('orgmode.capture.place')

local base = [[
* Inbox
Some text.
- first
- second
  continued

| a | b |
|---+---|
| 1 | 2 |
| 3 | 4 |
After table.
** Child
child text
* Empty
* Other
]]

local boxes = [[
* Inbox
- [ ] a
- [X] b

- plain list

* Next
]]

local function emacs(doc, kind, headline, template, prepend)
  local path = H.tmp_org(doc)
  local out = H.emacs({ '--eval', ([[(progn (require 'org-capture) (setq org-capture-templates '(("x" "x" %s (file+headline "%s" "%s") "%s" :immediate-finish t %s))) (org-capture nil "x") (with-current-buffer (find-file-noselect "%s") (princ (buffer-string))))]]):format(kind, path, headline, template:gsub('\n', '\\n'), prepend and ':prepend t' or '', path) })
  -- messages of the capture come first
  local at = out:find('* Inbox', 1, true)
  return out:sub(at)
end

local function ours(doc, kind, headline, template, prepend)
  local path = H.tmp_org(doc)
  local org = require('orgmode')
  vim.cmd('silent! %bwipeout!')
  org.capture:open_template(Template:new({
    template = template,
    type = kind,
    target = path,
    headline = headline,
    prepend = prepend or nil,
    properties = { immediate_finish = true },
  }))
  local marker = vim.split(template, '\n')[1]
  vim.wait(3000, function()
    return H.read(path):find(marker, 1, true) ~= nil
  end, 20)
  local text = H.read(path)
  vim.cmd('silent! %bwipeout!')
  return text
end

describe('capture types (compared with Emacs)', function()
  local cases = {
    { base, 'item', 'Inbox', '- new item' },
    { base, 'item', 'Inbox', '- new item', true },
    { base, 'item', 'Empty', '- new item' },
    { base, 'checkitem', 'Inbox', '- [ ] box' },
    { base, 'table-line', 'Inbox', '| 5 | 6 |' },
    { base, 'table-line', 'Inbox', '| 5 | 6 |', true },
    { base, 'plain', 'Inbox', 'plain text' },
    { base, 'plain', 'Inbox', 'plain text', true },
    { base, 'plain', 'Empty', 'plain text' },
    { boxes, 'checkitem', 'Inbox', '- [ ] box' },
    { boxes, 'checkitem', 'Inbox', '- [ ] box', true },
    { boxes, 'item', 'Inbox', '- it' },
    { boxes, 'item', 'Inbox', '- it\n  more' },
  }
  for index, case in ipairs(cases) do
    it(('%d: %s under %s%s'):format(index, case[2], case[3], case[5] and ', prepended' or ''), function()
      H.eq(emacs(unpack(case, 1, 5)), ours(unpack(case, 1, 5)))
    end)
  end
end)

describe('capture types: where the text goes', function()
  local function place(doc, heading, kind, text, prepend)
    local lines = vim.split(doc, '\n')
    local after, new = Place.place(lines, heading, kind, text, prepend)
    for i, line in ipairs(new) do
      table.insert(lines, after + i, line)
    end
    return lines
  end

  it('an item takes the indentation of its list', function()
    H.eq({ '* H', '  - a', '    more', '  - new', '    its text', 'after' },
      place('* H\n  - a\n    more\nafter', 1, 'item', { '- new', '  its text' }))
  end)

  it('a list in a drawer or a block is not the list of the entry', function()
    H.eq({ '* H', ':LOGBOOK:', '- note', ':END:', '#+begin_example', '- in block', '#+end_example', 'text', '- new' },
      place('* H\n:LOGBOOK:\n- note\n:END:\n#+begin_example\n- in block\n#+end_example\ntext', 1, 'item', { '- new' }))
  end)

  it('without a list or table the text goes after the text of the entry, empty lines kept', function()
    H.eq({ '* H', 'text', '- new', '', '* Next' }, place('* H\ntext\n\n* Next', 1, 'item', { '- new' }))
    H.eq({ '* H', 'text', '| x |', '', '* Next' }, place('* H\ntext\n\n* Next', 1, 'table-line', { '| x |' }))
    H.eq({ '* H', 'text', 'pl', '', '* Next' }, place('* H\ntext\n\n* Next', 1, 'plain', { '', 'pl', '' }))
  end)

  it('prepended text goes below the planning line and the drawers', function()
    H.eq({ '* H', 'SCHEDULED: <2030-03-04 Mon>', ':PROPERTIES:', ':A: b', ':END:', 'pl', 'text' },
      place('* H\nSCHEDULED: <2030-03-04 Mon>\n:PROPERTIES:\n:A: b\n:END:\ntext', 1, 'plain', { 'pl' }, true))
    H.eq({ '* H', ':PROPERTIES:', ':A: b', ':END:', 'pl' },
      place('* H\n:PROPERTIES:\n:A: b\n:END:', 1, 'plain', { 'pl' }))
  end)

  it('a table without a rule: a prepended line goes on top', function()
    H.eq({ '* H', '| 0 |', '| 1 |', '| 2 |' }, place('* H\n| 1 |\n| 2 |', 1, 'table-line', { '| 0 |' }, true))
  end)

  it('two empty lines end a list', function()
    H.eq({ '* H', '- a', '- new', '', '', '- other list' }, place('* H\n- a\n\n\n- other list', 1, 'item', { '- new' }))
  end)

  it('without a heading the text of the file before its first entry is the target', function()
    H.eq({ '#+TITLE: t', '- a', '- new', '* H', '- b' }, place('#+TITLE: t\n- a\n* H\n- b', nil, 'item', { '- new' }))
  end)

  it('a new table line takes the widths of the table', function()
    local text = ours('* Inbox\n| name  | qty |\n|-------+-----|\n| apple |   3 |\n', 'table-line', 'Inbox', '| a much longer name | 12 |')
    H.eq('* Inbox\n| name               | qty |\n|--------------------+-----|\n| apple              |   3 |\n| a much longer name |  12 |\n', text)
  end)

  it('each type has a template of its own when none is given', function()
    H.eq('- [ ] %?', Template:new({ type = 'checkitem' }).template)
    H.eq('- %?', Template:new({ type = 'item' }).template)
    H.eq('table-line', Template:new({ type = 'table_line' }).type)
    H.eq('entry', Template:new({}).type)
    H.eq('entry', Template:new({ type = 'nonsense' }).type)
  end)
end)
