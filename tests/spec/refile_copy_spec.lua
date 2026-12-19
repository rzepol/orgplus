-- Refile as a copy: the entry is written at the destination and stays where it was.
local H = require('helpers')

local doc = table.concat({
  '* TODO Alpha',                    -- 1
  '  SCHEDULED: <2030-03-04 Mon>',   -- 2
  '* Gamma',                         -- 3
  '  Body of gamma.',                -- 4
  '** TODO Gamma child',             -- 5
  '   Child text.',                  -- 6
  '*** Grandchild',                  -- 7
  '* Projects',                      -- 8
  '** Existing child',               -- 9
  '*** Deep',                        -- 10
  '* Last',                          -- 11
  '',
}, '\n')

local other = '* Epsilon\n* Someday\n** Old idea\n'

local function copy(path, line, target_path, title)
  local org = require('orgmode')
  vim.cmd('edit ' .. vim.fn.fnameescape(path))
  vim.api.nvim_win_set_cursor(0, { line, 0 })
  local file = org.files:get(target_path)
  local result
  org.capture
    :_refile_from_org_file({
      source_headline = org.files:get_closest_headline(),
      destination_file = file,
      destination_headline = title and file:find_headline_by_title(title) or nil,
      copy = true,
    })
    :next(function(r)
      result = r
    end)
  vim.wait(2000, function()
    return result ~= nil
  end, 10)
  vim.cmd('silent! wall')
  vim.cmd('silent! %bwipeout!')
  return result
end

local function emacs_copy(path, line, target_path, title)
  H.emacs({
    path,
    '--eval',
    ('(oracle-refile-copy %d "%s" %s)'):format(line, target_path, title and ('"%s"'):format(title) or 'nil'),
  })
end

describe('refile copy (vs Emacs)', function()
  local cases = {
    { 'a top-level entry under a heading of the same file', 1, 'Projects' },
    { 'a subtree under a heading of the same file', 3, 'Projects' },
    { 'a child under a deeper heading', 5, 'Deep' },
    { 'a child under a top-level heading', 5, 'Last' },
    { 'a deep entry under a heading above it', 10, 'Gamma' },
  }
  for _, case in ipairs(cases) do
    it(case[1], function()
      local emacs_path, nvim_path = H.tmp_org(doc), H.tmp_org(doc)
      emacs_copy(emacs_path, case[2], emacs_path, case[3])
      copy(nvim_path, case[2], nvim_path, case[3])
      H.eq(H.read(emacs_path), H.read(nvim_path))
    end)
  end

  it('to a heading of another file: the source is unchanged', function()
    local emacs_path, nvim_path = H.tmp_org(doc), H.tmp_org(doc)
    local emacs_other, nvim_other = H.tmp_org(other), H.tmp_org(other)
    emacs_copy(emacs_path, 3, emacs_other, 'Someday')
    copy(nvim_path, 3, nvim_other, 'Someday')
    H.eq(doc, H.read(nvim_path))
    H.eq(H.read(emacs_path), H.read(nvim_path))
    H.eq(H.read(emacs_other), H.read(nvim_other))
  end)

  it('to the top level of another file', function()
    local emacs_path, nvim_path = H.tmp_org(doc), H.tmp_org(doc)
    local emacs_other, nvim_other = H.tmp_org(other), H.tmp_org(other)
    emacs_copy(emacs_path, 5, emacs_other, nil)
    copy(nvim_path, 5, nvim_other, nil)
    H.eq(doc, H.read(nvim_path))
    H.eq(H.read(emacs_other), H.read(nvim_other))
  end)
end)

describe('refile copy: keys', function()
  it('has a key in a buffer and in the agenda, and both are in the help', function()
    local defaults = require('orgmode.config.defaults')
    H.eq('<prefix>R', defaults.mappings.org.org_refile_copy)
    H.eq('<prefix>R', defaults.mappings.agenda.org_agenda_refile_copy)
    local maps = require('orgmode.config.mappings')
    H.ok(maps.org.org_refile_copy)
    H.ok(maps.agenda.org_agenda_refile_copy)
  end)
end)
