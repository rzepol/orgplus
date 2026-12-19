-- Footnotes as a whole: sort, renumber, normalize and delete, compared
-- with Emacs.
local H = require('helpers')
local Tools = require('orgmode.org.structure.footnote_tools')

local function lines_of(text)
  return vim.split(text, '\n', { plain = true })
end

local sample = [[
* One
Text with a second[fn:2] note and a first[fn:1] one, a named[fn:name] one,
an inline[fn::Inline text] one and a named inline[fn:nin:Named inline] one. Again[fn:2].

* Two
More[fn:5] text.

* Footnotes

[fn:1] First definition.

[fn:name] Named definition
continues here.

[fn:2] Second definition.

[fn:5] Fifth definition.

[fn:9] Unused definition.
]]

local documents = {
  { 'the sample', sample },
  { 'definitions in the text, no section yet', [[
* Only
A[fn:b] and B[fn:a] and C[fn:3].

[fn:a] Definition a.

[fn:b] Definition b.

[fn:3] Definition three.
]] },
  { 'already in order', [[
Text[fn:1] and[fn:2].

* Footnotes

[fn:1] One.

[fn:2] Two.
]] },
  { 'text after the section', [[
Text[fn:2] and[fn:1].

* Footnotes

[fn:1] One.

[fn:2] Two.

* After
More text.
]] },
  { 'a reference inside a definition', [[
Text[fn:1].

* Footnotes

[fn:2] Two.

[fn:1] One, see also[fn:2].
]] },
}

local function emacs(text, command)
  local path = H.tmp_org(text)
  return H.emacs({ path, '--eval', ('(progn (%s) (princ (buffer-string)))'):format(command) })
end

local function ours(text, fn)
  local lines = lines_of(text)
  if lines[#lines] == '' then
    table.remove(lines)
  end
  return table.concat(fn(lines), '\n') .. '\n'
end

local function tidy(text)
  return (text:gsub('%s+$', ''))
end

describe('footnote tools: compared with Emacs', function()
  for _, document in ipairs(documents) do
    it('sort: ' .. document[1], function()
      H.eq(tidy(emacs(document[2], 'org-footnote-sort')), tidy(ours(document[2], Tools.sort)))
    end)
    it('renumber: ' .. document[1], function()
      H.eq(tidy(emacs(document[2], 'org-footnote-renumber-fn:N')), tidy(ours(document[2], Tools.renumber)))
    end)
    it('normalize: ' .. document[1], function()
      H.eq(tidy(emacs(document[2], 'org-footnote-normalize')), tidy(ours(document[2], Tools.normalize)))
    end)
  end
end)

describe('footnote tools: reading', function()
  local lines = lines_of(sample)

  it('references, in order, with inline ones', function()
    local labels = {}
    for _, ref in ipairs(Tools.references(lines)) do
      table.insert(labels, ref.label .. (ref.inline and ('=' .. ref.inline) or ''))
    end
    H.eq('2 1 name =Inline text nin=Named inline 2 5', table.concat(labels, ' '))
  end)

  it('definitions, with the lines of each', function()
    local definitions = Tools.definitions(lines)
    H.eq(5, #definitions)
    H.eq('name', definitions[2].label)
    H.eq({ '[fn:name] Named definition', 'continues here.' }, definitions[2].lines)
    H.eq('9', definitions[5].label)
  end)

  it('a definition ends at two empty lines or a heading', function()
    local definitions = Tools.definitions(lines_of('[fn:1] One\n\nstill one\n\n\nnot one\n[fn:2] Two\n* Heading\ntext'))
    H.eq({ '[fn:1] One', '', 'still one' }, definitions[1].lines)
    H.eq({ '[fn:2] Two' }, definitions[2].lines)
  end)

  it('links and other brackets are not footnotes', function()
    H.eq(0, #Tools.references(lines_of('A [[link][text]] and [fn] and [fn:] and [1] and [fn:open')))
    local refs = Tools.references(lines_of('Inline[fn::with [[a][link]] inside] end'))
    H.eq(1, #refs)
    H.eq('with [[a][link]] inside', refs[1].inline)
  end)

  it('the footnote at the cursor', function()
    H.eq('2', Tools.label_at(lines, 2, 20))
    H.eq('name', Tools.label_at(lines, 12, 3))
    H.eq('name', Tools.label_at(lines, 13, 1))
    H.eq(nil, Tools.label_at(lines, 1, 1))
  end)
end)

describe('footnote tools: a section with other text', function()
  it('stays where it is, with its text', function()
    local lines = Tools.sort(lines_of('Text[fn:2] and[fn:1].\n\n* Footnotes\nkept text\n\n[fn:1] One.\n\n[fn:2] Two.\n* After\nMore text.'))
    H.eq({
      'Text[fn:2] and[fn:1].',
      '',
      '* Footnotes',
      '',
      '[fn:2] Two.',
      '',
      '[fn:1] One.',
      '',
      'kept text',
      '',
      '* After',
      'More text.',
    }, lines)
  end)
end)

describe('footnote tools: delete and the command', function()
  it('removes the references and the definition', function()
    local new, removed = Tools.delete(lines_of(sample), '2')
    local text = table.concat(new, '\n')
    H.eq(3, removed)
    H.ok(not text:find('[fn:2]', 1, true))
    H.ok(text:find('a second note and a first[fn:1] one', 1, true), text)
    H.ok(text:find('continues here.\n\n[fn:5] Fifth definition.', 1, true), text)
    local same, none = Tools.delete(lines_of(sample), 'nosuch')
    H.eq(0, none)
    H.eq(sample, table.concat(same, '\n'))
  end)

  local function open(text)
    vim.cmd('silent! %bwipeout!')
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
    vim.cmd('normal! zR')
  end

  it('acts on the buffer by a key of the menu', function()
    open(sample)
    Tools.action('s')
    H.eq(tidy(emacs(sample, 'org-footnote-sort')), tidy(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')))
    open(sample)
    Tools.action('S')
    local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
    H.ok(text:find('* Footnotes\n\n[fn:1] Second definition.\n\n[fn:2] First definition.', 1, true), text)
    open(sample)
    Tools.action('n')
    H.ok(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n'):find('[fn:4] Inline text', 1, true))
  end)

  it('deletes the footnote under the cursor; one undo brings it back', function()
    open(sample)
    vim.api.nvim_win_set_cursor(0, { 2, 20 })
    local notify = vim.notify
    local said
    vim.notify = function(message)
      said = message
    end
    Tools.action('d')
    local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
    H.ok(not text:find('[fn:2]', 1, true))
    H.ok(said:find('footnote 2 deleted (3 places)', 1, true), said)
    vim.cmd('silent undo')
    H.eq(tidy(sample), tidy(table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')))
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    Tools.action('d')
    vim.notify = notify
    H.ok(said:find('not on a footnote', 1, true))
  end)

  it('the menu asks for a key; the key is mapped', function()
    open(sample)
    local ask = Tools._ask
    Tools._ask = function()
      return 'r'
    end
    Tools.action()
    Tools._ask = ask
    H.ok(vim.api.nvim_buf_get_lines(0, 1, 2, false)[1]:find('a second[fn:1] note and a first[fn:2] one', 1, true))
    local found = false
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, 'n')) do
      if (map.desc or '') == 'org footnote action' then
        found = true
      end
    end
    H.ok(found)
  end)
end)
