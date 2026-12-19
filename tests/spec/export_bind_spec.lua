-- #+BIND: lines in export, compared with Emacs.
local H = require('tests.helpers')
local config = require('orgmode.config')

local function emacs(path, backend, allow)
  return H.emacs({ path, '--eval', ("(progn (setq org-export-allow-bind-keywords %s) (oracle-export-document \"%s\"))"):format(allow and 't' or 'nil', backend) })
end

local function ours(path, backend, allow)
  local before = config.org_export_allow_bind_keywords
  config.org_export_allow_bind_keywords = allow
  local ok, text = pcall(function()
    return (require('orgmode.export.' .. backend).export(vim.fn.readfile(path), { filename = path }))
  end)
  config.org_export_allow_bind_keywords = before
  assert(ok, text)
  return text
end

local body = [==[
#+TITLE: Bound
#+DATE: 2030-01-01
* TODO [#A] One                                                        :tag:
Text with a_{sub} and b_sub and \alpha and a note[fn:1], dots...
** Two
*** Three
**** Four

| a | b |

[fn:1] The note.
]==]

describe('#+BIND: in export, compared with Emacs', function()
  local cases = {
    { 'org-export-with-toc nil', 'org-export-with-section-numbers nil' },
    { 'org-export-with-toc 1', 'org-export-headline-levels 2' },
    { 'org-export-with-todo-keywords nil', 'org-export-with-tags nil', 'org-export-with-priority t' },
    { 'org-export-with-sub-superscripts nil', 'org-export-with-entities nil', 'org-export-with-special-strings nil' },
    { 'org-export-with-sub-superscripts {}', 'org-export-with-footnotes nil', 'org-export-with-tables nil' },
    { 'org-export-with-title nil', 'org-export-with-date nil' },
    { 'org-ascii-charset utf-8' },
    { 'org-ascii-charset latin1', 'org-export-with-toc nil' },
    { 'org-no-such-variable 3' },
  }
  for _, binds in ipairs(cases) do
    it(table.concat(binds, '; '), function()
      local head = {}
      for _, bind in ipairs(binds) do
        table.insert(head, '#+BIND: ' .. bind)
      end
      local path = H.tmp_org(table.concat(head, '\n') .. '\n' .. body)
      H.eq(emacs(path, 'ascii', true), ours(path, 'ascii', true))
    end)
  end

  it('an #+OPTIONS: line wins over a bound variable', function()
    local path = H.tmp_org('#+BIND: org-export-with-toc nil\n#+OPTIONS: toc:t\n' .. body)
    H.eq(emacs(path, 'ascii', true), ours(path, 'ascii', true))
  end)

  it('does nothing unless allowed', function()
    local path = H.tmp_org("#+BIND: org-export-with-toc nil\n#+BIND: org-ascii-charset utf-8\n" .. body)
    H.eq(emacs(path, 'ascii', false), ours(path, 'ascii', false))
    H.ok(ours(path, 'ascii', false):find('Table of Contents', 1, true))
  end)
end)
