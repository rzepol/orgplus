-- Entities, sub/superscripts and rules shown as characters.
local H = require('helpers')
local pretty = require('orgmode.org.structure.pretty')
local config = require('orgmode.config')

local function texts(line, opts)
  local out = {}
  for _, span in ipairs(pretty.spans(line, opts)) do
    table.insert(out, ('%d-%d %s'):format(span.from, span.to, span.text))
  end
  return table.concat(out, ' | ')
end

describe('pretty entities', function()
  local doc = table.concat({
    'Greek \\alpha and \\beta{}x, arrows \\to \\rarr, \\nbsp{}space.',
    'Not one: \\alphabet \\nosuchthing \\\\alpha and a path C:\\temp.',
    'Accents caf\\eacute and \\Agrave, ends with \\pi',
    '\\alpha',
    'Sums \\sum and \\infin, \\copy 2031 \\euro{}5',
    '',
  }, '\n')

  --- What Emacs shows for each entity: "line col |char|"
  local function emacs(path)
    local out = H.emacs({ path, '--eval', [[(progn (setq org-pretty-entities t org-pretty-entities-include-sub-superscripts nil) (org-mode) (font-lock-ensure) (let ((p (point-min))) (while (< p (point-max)) (let ((c (get-text-property p 'composition)) (n (next-single-property-change p 'composition nil (point-max)))) (when c (princ (format "@@%d %d-%d |%s|\n" (line-number-at-pos p) (- p (save-excursion (goto-char p) (line-beginning-position))) (- n (save-excursion (goto-char p) (line-beginning-position))) (let ((comp (nth 2 (find-composition p nil nil t)))) (if (vectorp comp) (concat (list (aref comp 0))) (format "%s" comp)))))) (setq p n)))))]] })
    local lines = {}
    for l in out:gmatch('@@([^\n]+)') do
      table.insert(lines, l)
    end
    return table.concat(lines, '\n')
  end

  local function ours()
    local out = {}
    for lnum, line in ipairs(vim.split(doc, '\n')) do
      for _, span in ipairs(pretty.spans(line, { scripts = false })) do
        table.insert(out, ('%d %d-%d |%s|'):format(lnum, span.from, span.to, span.text))
      end
    end
    return table.concat(out, '\n')
  end

  it('the same entities become the same characters as in Emacs', function()
    local e = emacs(H.tmp_org(doc))
    H.ok(#e > 40, 'the oracle displayed nothing: ' .. e)
    H.eq(e, ours())
  end)

  it('an entity inside code or verbatim is left alone', function()
    H.eq('', texts('Use ~\\alpha~ or =\\beta= here', { scripts = false }))
    H.eq('16-22 α', texts('Use ~code~ then \\alpha', { scripts = false }))
  end)
end)

describe('pretty sub and superscripts', function()
  it('digits and signs', function()
    H.eq('1-3 ²', texts('x^2 + 1'))
    H.eq('1-6 ⁻¹', texts('x^{-1}'))
    H.eq('1-3 ₂', texts('H_2O'))
    H.eq('1-6 ᵢⱼ | 8-10 ²', texts('a_{ij} b^2'))
  end)

  it('a script whose characters have no Unicode form stays as written', function()
    H.eq('', texts('snake_case and x^{q}'))
    H.eq('', texts('file_name.org'))
    H.eq('', texts('x_ab and y^nd'))
    H.eq('1-3 ᵢ | 9-11 ⁿ', texts('x_i and y^n'))
  end)

  it('needs something directly before it', function()
    H.eq('', texts('^2 and _1 and a ^2'))
  end)

  it("'{}' asks for braces", function()
    H.eq('', texts('x^2', { scripts = '{}' }))
    H.eq('1-5 ²', texts('x^{2}', { scripts = '{}' }))
  end)

  it('can be switched off', function()
    H.eq('', texts('x^2', { scripts = false }))
  end)

  it('entities and scripts on one line do not overlap', function()
    H.eq('0-6 α | 6-8 ²', texts('\\alpha^2'))
  end)
end)

describe('pretty display in a buffer', function()
  local doc = table.concat({
    'Energy E = mc^2 and \\alpha.',
    '-----',
    '#+begin_src python',
    'x = a_1 ** 2  # \\alpha',
    '-----',
    '#+end_src',
    '#+TITLE: a_1 \\alpha',
    '  ----------  ',
    '----',
    '',
  }, '\n')

  local function open()
    vim.cmd('silent! %bwipeout!')
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(doc)))
    return vim.api.nvim_get_current_buf()
  end

  it('rules are five or more dashes alone on a line', function()
    H.ok(pretty.is_rule('-----'))
    H.ok(pretty.is_rule('  ---------- '))
    H.ok(not pretty.is_rule('----'))
    H.ok(not pretty.is_rule('----- x'))
    H.ok(not pretty.is_rule('- - - - -'))
  end)

  it('shows scripts, entities and rules, but nothing inside a source block or keyword line', function()
    local buf = open()
    pretty.enable(buf)
    local by_line = {}
    for _, s in ipairs(pretty.shown(buf)) do
      by_line[s.line] = (by_line[s.line] or '') .. (s.pos == 'overlay' and 'RULE' or s.text)
    end
    H.eq('²α', by_line[1])
    H.eq('RULE', by_line[2])
    H.eq(nil, by_line[4])
    H.eq(nil, by_line[5])
    H.eq(nil, by_line[7])
    H.eq('RULE', by_line[8])
    H.eq(nil, by_line[9])
    H.eq(doc, table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n') .. '\n')
    H.ok(not vim.bo[buf].modified)
    pretty.disable(buf)
    H.eq(0, #pretty.shown(buf))
  end)

  it('follows edits', function()
    local buf = open()
    pretty.enable(buf)
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { 'Now \\beta' })
    vim.wait(300, function()
      local s = pretty.shown(buf)[1]
      return s and s.text == 'β'
    end)
    H.eq('β', pretty.shown(buf)[1].text)
    pretty.disable(buf)
    vim.cmd('silent! bwipeout!')
  end)

  it('the key is mapped and toggles; the option turns it on', function()
    local buf = open()
    local found = false
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, 'n')) do
      if (map.desc or '') == 'org toggle pretty entities' then
        found = true
      end
    end
    H.ok(found)
    require('orgmode.org.structure').toggle_pretty_entities()
    H.ok(pretty.is_enabled(buf))
    require('orgmode.org.structure').toggle_pretty_entities()
    H.ok(not pretty.is_enabled(buf))
    local before = config.org_pretty_entities
    config.org_pretty_entities = true
    buf = open()
    local on = pretty.is_enabled(buf)
    config.org_pretty_entities = before
    pretty.disable(buf)
    H.ok(on)
  end)

  it('shares the window settings with custom timestamps', function()
    local buf = open()
    local custom = require('orgmode.org.structure.custom_time')
    vim.wo.conceallevel = 0
    vim.wo.concealcursor = ''
    pretty.enable(buf)
    custom.enable(buf)
    pretty.disable(buf)
    H.eq('nc', vim.wo.concealcursor)
    custom.disable(buf)
    H.eq('', vim.wo.concealcursor)
    H.eq(0, vim.wo.conceallevel)
  end)
end)
