-- Stuck projects: which projects say nothing about what to do next.
local H = require('helpers')
local Stuck = require('orgmode.agenda.types.stuck')

local doc = [[
* Area
** Project one
*** TODO a task
** Project two
*** DONE finished task
*** just notes
** TODO Project three itself a todo
*** notes
** DONE Project four done
*** TODO leftover
** Project five                                                      :tagged:
*** sub                                                               :wait:
** Project six
text mentioning NEXT in the body
*** NEXT deep
**** deeper
** Project seven
has body WAITINGFOR text
* Area two
** Lonely
]]

local settings = {
  { nil, "nil" },
  { { '+LEVEL=2/-DONE', { 'NEXT' }, { 'wait' }, 'WAITINGFOR' }, [['("+LEVEL=2/-DONE" ("NEXT") ("wait") "WAITINGFOR")]] },
  { { '+LEVEL=2', { '*' }, {}, '' }, [['("+LEVEL=2" ("*") nil "")]] },
  { { 'tagged', {}, { '*' }, '' }, [['("tagged" nil ("*") "")]] },
  { { '+LEVEL=2', {}, { 'tagged' }, '' }, [['("+LEVEL=2" nil ("tagged") "")]] },
}

---The titles listed, without category and tags.
local function titles(text)
  local out = {}
  for _, line in ipairs(vim.split(text, '\n')) do
    local title = line:match('^%s+%S+:%s+(.-)%s*$')
    if title then
      table.insert(out, (title:gsub('%s+:[%w_@:]+:$', '')))
    end
  end
  return out
end

local function emacs(path, setting)
  return H.emacs({ '--eval', ([[(progn (require 'org-agenda) (setq org-agenda-files (list "%s")) (let ((s %s)) (when s (setq org-stuck-projects s))) (org-agenda-list-stuck-projects) (princ (buffer-string)))]]):format(path, setting) })
end

local function ours(path, setting)
  local org = require('orgmode')
  org.files:load(true):wait(20000)
  H.close_agenda()
  org.agenda:stuck({ agenda_files = { path }, stuck_projects = setting })
  vim.wait(5000, function()
    return vim.bo.filetype == 'orgagenda'
  end, 20)
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  H.close_agenda()
  return text
end

describe('agenda: stuck projects (compared with Emacs)', function()
  local path = H.tmp_org(doc)
  for index, setting in ipairs(settings) do
    it('setting ' .. index .. ': ' .. setting[2], function()
      local expected = titles(emacs(path, setting[2]))
      H.eq(expected, titles(ours(path, setting[1])))
    end)
  end

  it('the default lists what has no TODO or NEXT anywhere in it', function()
    H.eq({ 'Project two', 'Project five', 'Project seven', 'Lonely' }, titles(ours(path, nil)))
  end)

  it('has a header of its own', function()
    H.ok(ours(path, nil):find('List of stuck projects', 1, true))
  end)
end)

describe('agenda: stuck projects, the rule', function()
  local function next_action(lines, setting, open)
    return Stuck.has_next_action(lines, Stuck.setting(setting), open or { 'TODO' })
  end

  it('a keyword counts only at the start of a heading', function()
    H.eq(true, next_action({ '** P', '*** NEXT x' }, { 'm', { 'NEXT' } }))
    H.eq(false, next_action({ '** P', 'NEXT in text', '*** about NEXT' }, { 'm', { 'NEXT' } }))
    H.eq(false, next_action({ '** P', '*** NEXTACTION x' }, { 'm', { 'NEXT' } }))
    H.eq(true, next_action({ '** NEXT' }, { 'm', { 'NEXT' } }))
  end)

  it('`*` is any keyword of the file that is not done', function()
    H.eq(true, next_action({ '** P', '*** WAIT x' }, { 'm', { '*' } }, { 'TODO', 'WAIT' }))
    H.eq(false, next_action({ '** P', '*** DONE x' }, { 'm', { '*' } }, { 'TODO', 'WAIT' }))
  end)

  it('a tag counts among others, on headings only', function()
    H.eq(true, next_action({ '** P', '*** x  :a:wait:b:' }, { 'm', {}, { 'wait' } }))
    H.eq(false, next_action({ '** P', '*** x  :waiting:' }, { 'm', {}, { 'wait' } }))
    H.eq(false, next_action({ '** P', 'text :wait:' }, { 'm', {}, { 'wait' } }))
    H.eq(true, next_action({ '** P', '*** x :any:' }, { 'm', {}, { '*' } }))
  end)

  it('the pattern is looked for in all the text, case kept', function()
    H.eq(true, next_action({ '** P', 'call back by FRIDAY' }, { 'm', {}, {}, 'FRI\\w\\+' }))
    H.eq(false, next_action({ '** P', 'call back by friday' }, { 'm', {}, {}, 'FRIDAY' }))
  end)

  it('a setting that names nothing is refused', function()
    H.eq(nil, Stuck:new({ stuck_projects = { '+LEVEL=2', {}, {}, '' } }))
  end)

  it('the setting may be given by name', function()
    H.eq({ match = 'x', todo = { 'NEXT' }, tags = {}, pattern = '' }, Stuck.setting({ match = 'x', todo = { 'NEXT' } }))
    H.eq('+LEVEL=2/-DONE', Stuck.setting({}).match)
  end)

  it('the agenda menu offers it on #', function()
    local menu = require('orgmode').agenda:_build_menu()
    local found = false
    for _, item in ipairs(menu.items or {}) do
      if item.key == '#' then
        found = item.label
      end
    end
    H.eq('List stuck projects', found)
  end)
end)
