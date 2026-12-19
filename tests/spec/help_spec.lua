-- The `g?` window: grouped, complete, and showing the prefix keys.
local H = require('helpers')
local Help = require('orgmode.objects.help')

-- Exercise the complete help layout with both optional command sets.
require('orgmode.gcal').create_commands()
require('orgmode.files.disk').enable({ interval = 0, warn_conflicts = false })

local function titles(kind)
  return vim.tbl_map(function(section) return section.title end, Help.sections(kind))
end

local function row(kind, description)
  for _, section in ipairs(Help.sections(kind)) do
    for _, r in ipairs(section.rows) do
      if r.description == description then
        return r.keys, section.title
      end
    end
  end
end

describe('key help (g?)', function()
  it('org buffer: sections in a fixed order', function()
    H.eq({
      'Anywhere', 'Entry', 'Dates', 'Headings and lists', 'Subtrees', 'Moving and folding', 'Tables', 'Links, source blocks, export',
      'Clock', 'Timer', 'Source blocks', 'Columns and dynamic blocks', 'Google Calendar and files', 'Help', 'Text objects', 'Commands without a key',
    }, titles('org'))
  end)

  it('agenda: sections in a fixed order', function()
    H.eq({
      'Anywhere', 'View', 'Entry at the cursor', 'Several entries at once', 'Clock', 'Google Calendar and files', 'Help',
      'Commands without a key',
    }, titles('agenda'))
  end)

  -- A new mapping must be given a section; "Other" only keeps it from being lost.
  it('every mapping has a section', function()
    for _, kind in ipairs({ 'org', 'agenda' }) do
      H.ok(not vim.tbl_contains(titles(kind), 'Other'), kind .. ' help has unplaced mappings')
    end
  end)

  it('every mapping with a key and a description is listed once', function()
    local config = require('orgmode.config')
    for _, kind in ipairs({ 'org', 'agenda' }) do
      local listed = {}
      for _, section in ipairs(Help.sections(kind)) do
        for _, r in ipairs(section.rows) do
          listed[r.description] = (listed[r.description] or 0) + 1
        end
      end
      for name, mapping in pairs(require('orgmode.config.mappings')[kind]) do
        if mapping.help_desc and config.mappings[kind][name] then
          H.eq(1, listed[mapping.help_desc], name)
        end
      end
    end
  end)

  it('entry actions have the same prefix key in a buffer and in the agenda', function()
    local prefix = require('orgmode.config').mappings.prefix
    H.eq(prefix .. 'T, cit', (row('org', 'Forward change TODO state of current headline')))
    H.eq(prefix .. 'T, t', (row('agenda', 'Change TODO state of an item')))
    H.eq(prefix .. 'dd, cid', (row('org', 'Change date under cursor via calendar popup')))
    for _, kind in ipairs({ 'org', 'agenda' }) do
      H.eq(prefix .. 'gp', (row(kind, 'Google Calendar: create or update the event of this entry')))
      H.eq(prefix .. 'gd', (row(kind, 'Google Calendar: show what a push would send')))
      H.eq(prefix .. 'gx', (row(kind, 'Google Calendar: delete the event of this entry')))
      H.eq(prefix .. 'C', (row(kind, 'List Syncthing conflict copies of org files')))
      H.eq(prefix .. 'a', (row(kind, 'Open the agenda menu')))
    end
    H.eq({ 's', 'Google Calendar and files' }, { row('agenda', 'Save all org files') })
  end)

  it('the keys are mapped in an org buffer', function()
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org('* TODO A\n')))
    local leader = vim.g.mapleader or '\\'
    local mapped = {}
    for _, key in ipairs({ 'oT', 'oP', 'odd', 'o+', 'o-', 'ogp', 'ogd', 'ogx', 'ogl', 'oC' }) do
      local map = vim.fn.maparg(leader .. key, 'n', false, true)
      mapped[key] = map.buffer == 1
    end
    local old = vim.fn.maparg('cit', 'n', false, true).buffer == 1
    vim.cmd('silent! %bwipeout!')
    for key, ok in pairs(mapped) do
      H.ok(ok, key .. ' is not mapped')
    end
    H.ok(old, 'cit is no longer mapped')
  end)

  it('the window opens with the content', function()
    Help.show('org')
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    vim.cmd('close')
    H.ok(lines[1]:find('Keys - Org', 1, true), lines[1])
    H.eq('  __Anywhere__', lines[3])
  end)
end)
