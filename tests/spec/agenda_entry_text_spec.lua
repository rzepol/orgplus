-- Agenda entry text mode: the first lines of each entry below its line.
local H = require('helpers')
local EntryText = require('orgmode.agenda.entry_text')

local doc = [=[
* TODO Task one                                                       :tag:
  SCHEDULED: <2030-03-04 Mon>
  :PROPERTIES:
  :ID: abc
  :END:
  :LOGBOOK:
  - Note taken on [2030-03-01 Fri 10:00] \\
    a note
  :END:
  First line of text with a [[https://example.com][link]] and *bold*.

  Second paragraph line.
  - item one
  - [ ] item two
  line five
  line six
** Child
   child text
* TODO Task two
  SCHEDULED: <2030-03-04 Mon>
* Event <2030-03-05 Tue 10:00>
  Only one line. <2030-03-09 Sat>
  #+begin_src sh
  echo hi
  #+end_src
* TODO Deep
  SCHEDULED: <2030-03-05 Tue>
      indented more
    and less

]=]

local function emacs(path, max)
  return H.emacs({ '--eval', ([[(progn (require 'org-agenda) (setq org-agenda-files (list "%s") org-agenda-start-day "2030-03-04" org-agenda-span 2) (org-agenda-list) (org-agenda-entry-text-mode %s) (princ (mapconcat (lambda (o) (overlay-get o 'after-string)) (seq-filter (lambda (o) (overlay-get o 'after-string)) (sort (overlays-in (point-min) (point-max)) (lambda (a b) (< (overlay-start a) (overlay-start b))))) "")))]]):format(path, max or '') })
end

local function ours(path, max)
  local config = require('orgmode.config').opts
  H.close_agenda()
  local saved = config.org_agenda_entry_text_maxlines
  config.org_agenda_entry_text_maxlines = max or 5
  require('orgmode').files:load(true):wait(20000)
  require('orgmode.api.agenda').agenda({ span = 2, from = '2030-03-04', org_agenda_files = { path } })
  vim.wait(5000, function() return vim.bo.filetype == 'orgagenda' end, 20)
  local agenda = require('orgmode').agenda
  agenda:toggle_entry_text()
  vim.wait(2000, function()
    return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n'):find('    > ', 1, true) ~= nil
  end, 20)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  config.org_agenda_entry_text_maxlines = saved
  return lines, agenda
end

local function only_text(lines)
  local out = {}
  for _, line in ipairs(lines) do
    if line:match('^    > ') or line == '    >' then
      table.insert(out, (line:gsub('%s+$', '')))
    end
  end
  return out
end

describe('agenda entry text mode (compared with Emacs)', function()
  for _, max in ipairs({ 5, 1, 3, 20 }) do
    it(max .. ' lines', function()
      local path = H.tmp_org(doc)
      local theirs = only_text(vim.split(emacs(path, max), '\n'))
      local lines = ours(path, max)
      H.eq(theirs, only_text(lines))
      H.close_agenda()
    end)
  end
end)

describe('agenda entry text mode', function()
  it('the text sits below its entry; again takes it away', function()
    local path = H.tmp_org(doc)
    local lines, agenda = ours(path, 2)
    local at
    for i, line in ipairs(lines) do
      if line:find('Task one', 1, true) then
        at = i
      end
    end
    H.ok(lines[at + 1]:find('    > First line of text', 1, true))
    H.ok(lines[at + 2] == '    > ' or lines[at + 2] == '    >' or lines[at + 2]:find('Task two', 1, true), lines[at + 2])
    -- the line of an entry still finds it; a text line belongs to none
    vim.api.nvim_win_set_cursor(0, { at, 0 })
    H.eq('Task one', agenda:get_headline_at_cursor():get_title())
    vim.api.nvim_win_set_cursor(0, { at + 1, 0 })
    H.eq(nil, agenda:get_headline_at_cursor())
    agenda:toggle_entry_text()
    vim.wait(2000, function()
      return not table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n'):find('    > ', 1, true)
    end, 20)
    H.eq({}, only_text(vim.api.nvim_buf_get_lines(0, 0, -1, false)))
    H.ok(vim.fn.maparg('ve', 'n') ~= '')
    H.close_agenda()
  end)

  it('the text of an entry: no planning, no drawers, no children', function()
    H.eq({ 'text', '', 'more' }, EntryText.of_lines({ '* H', 'SCHEDULED: <2030-03-04 Mon>', ':PROPERTIES:', ':A: b', ':END:', '', 'text', '', 'more', '', '** Child', 'x' }, 5))
    H.eq({}, EntryText.of_lines({ '* H' }, 5))
    H.eq({}, EntryText.of_lines({ '* H', '  DEADLINE: <2030-03-04 Mon>', '', '* Next' }, 5))
    H.eq({ 'a' }, EntryText.of_lines({ '* H', 'a', 'b' }, 1))
    H.eq({ '  deep', 'shallow' }, EntryText.of_lines({ '* H', '    deep', '  shallow' }, 5))
    H.eq({ 'Note: not a planning line' }, EntryText.of_lines({ '* H', 'Note: not a planning line' }, 5))
  end)
end)

describe('agenda: writing the view to a file', function()
  it('text as shown, or a page for a name ending in .html', function()
    local path = H.tmp_org('* TODO Task <one> & two\n  SCHEDULED: <2030-03-04 Mon>\n')
    H.close_agenda()
    require('orgmode').files:load(true):wait(20000)
    require('orgmode.api.agenda').agenda({ span = 2, from = '2030-03-04', org_agenda_files = { path } })
    vim.wait(5000, function() return vim.bo.filetype == 'orgagenda' end, 20)
    local agenda = require('orgmode').agenda
    local shown = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    local written
    agenda:write(dir .. '/agenda.txt'):next(function(name)
      written = name
    end)
    vim.wait(2000, function() return written ~= nil end, 10)
    H.eq(dir .. '/agenda.txt', written)
    H.eq(shown, vim.fn.readfile(written))
    written = nil
    agenda:write(dir .. '/agenda.html'):next(function(name)
      written = name
    end)
    vim.wait(2000, function() return written ~= nil end, 10)
    local html = table.concat(vim.fn.readfile(dir .. '/agenda.html'), '\n')
    H.ok(html:find('<pre>', 1, true) and html:find('</html>', 1, true))
    H.ok(html:find('Task &lt;one&gt; &amp; two', 1, true), html)
    H.eq(nil, html:find('<one>', 1, true))
    H.ok(vim.fn.maparg('<Leader>ow', 'n') ~= '')
    H.close_agenda()
  end)

  it('a name that is not .html is written as is', function()
    local Agenda = require('orgmode.agenda')
    H.eq({ 'a <b>' }, Agenda.as_file_lines({ 'a <b>' }, '/x/agenda.txt'))
    H.eq('a &lt;b&gt;', Agenda.as_file_lines({ 'a <b>' }, '/x/AGENDA.HTM')[9])
  end)
end)
