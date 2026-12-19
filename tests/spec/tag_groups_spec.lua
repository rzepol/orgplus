-- Group tags: a tag that stands for others in a search (Emacs: tag hierarchy).
local H = require('helpers')
local menu = require('orgmode.org.tag_menu')
local Search = require('orgmode.files.elements.search')

local doc = [[
#+TAGS: [ GTD : Control Persp ]
#+TAGS: [ Control : Context Task ]
#+TAGS: { Context : @Home @Work }
#+TAGS: [ Project : {P@.+} ]
#+TAGS: plain(p)
* a gtd                                                                :GTD:
* b control                                                        :Control:
* c persp                                                            :Persp:
* d context                                                        :Context:
* e home                                                             :@Home:
* f task                                                              :Task:
* g plain                                                            :plain:
* h project tag                                                    :Project:
* i p-at                                                           :P@2030:
* j other                                                            :Other:
* k two                                                        :plain:@Work:
** l inherits
]]

local queries = { 'GTD', 'Control', 'Context', 'Project', 'plain', '-GTD', 'GTD-Context', 'Context|Project', '+Control+plain', '{Con.*}', '-Project', '+GTD+{.*ome}', 'Other', '-{P.*}' }

local function emacs(path, query, extra)
  return H.emacs({ path, '--eval', ([[(progn (require 'org-agenda) (setq org-agenda-files (list "%s")) %s (org-tags-view nil "%s") (princ (mapconcat (lambda (l) (if (string-match "^  [^ ]+: +\\(\\S-+\\)" l) (match-string 1 l) "")) (split-string (buffer-string) "\n") "")))]]):format(path, extra or '', query) })
end

local function ours(path, query)
  local file = require('orgmode.files'):new({ paths = { path }, cache = false }):load_sync(true):all()[1]
  local out = {}
  for _, headline in ipairs(file:apply_search(Search:new(query), false)) do
    table.insert(out, (headline:get_title():match('^%S+')))
  end
  return table.concat(out)
end

describe('group tags in searches (compared with Emacs)', function()
  local path = H.tmp_org(doc)
  for _, query in ipairs(queries) do
    it(query, function()
      H.eq(vim.trim(emacs(path, query)), ours(path, query))
    end)
  end

  it('switched off, a group tag is a tag like any other', function()
    local config = require('orgmode.config')
    local saved = config.opts.org_group_tags
    config.opts.org_group_tags = false
    local found = ours(path, 'GTD')
    config.opts.org_group_tags = saved
    H.eq(vim.trim(emacs(path, 'GTD', '(setq org-group-tags nil)')), found)
    H.eq('a', found)
  end)
end)

describe('group tags: reading them', function()
  it('brackets and braces with a colon make groups; keys are left off', function()
    local groups = menu.groups({ '[ GTD(g) : Control(c) Persp ]', '{ Context : @Home @Work }  { a b }  [ P : {P@.+} x ]', 'plain' })
    H.eq({ tags = { 'Control', 'Persp' }, patterns = {} }, groups.GTD)
    H.eq({ tags = { '@Home', '@Work' }, patterns = {} }, groups.Context)
    H.eq({ tags = { 'x' }, patterns = { 'P@.+' } }, groups.P)
    H.eq(nil, groups.a)
    H.eq(nil, groups.plain)
  end)

  it('a group written twice gathers its members', function()
    local groups = menu.groups({ '[ G : a ]', '[ G : b ]' })
    H.eq({ 'a', 'b' }, groups.G.tags)
  end)

  it('members of members count, and a circle ends', function()
    local groups = menu.groups({ '[ A : B ]', '[ B : C A ]' })
    local tags = menu.expand(groups, 'A')
    H.eq({ A = true, B = true, C = true }, tags)
    H.eq({ Z = true }, (menu.expand(groups, 'Z')))
  end)

  it('the tag menu still offers every tag of a group', function()
    local items = menu.parse({ '[ GTD : Control Persp ]' })
    local tags = {}
    for _, item in ipairs(items) do
      table.insert(tags, item.tag)
    end
    H.eq({ 'GTD', 'Control', 'Persp' }, tags)
  end)

  it('a pattern in a search matches whole tags', function()
    local search = Search:new('{wor.*}')
    H.eq(true, search:check({ tags = { 'work' }, props = {}, todo = '' }))
    H.eq(false, search:check({ tags = { 'homework' }, props = {}, todo = '' }))
  end)
end)
