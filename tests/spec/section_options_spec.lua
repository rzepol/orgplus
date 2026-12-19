local H = require('helpers')
local config = require('orgmode.config')
local footnote = require('orgmode.org.structure.footnote')
local notes = require('orgmode.org.structure.footnote_tools')
local sparse = require('orgmode.org.structure.sparse')
local Destination = require('orgmode.capture.destination')

local function open(text)
  local path = H.tmp_org(text)
  vim.cmd.edit(vim.fn.fnameescape(path))
  return path
end

local function with(opts, fn)
  local old = {}
  for k, v in pairs(opts) do
    old[k] = config[k]
    config[k] = v
  end
  local ok, err = pcall(fn)
  for k, v in pairs(old) do
    config[k] = v
  end
  vim.cmd('silent! %bwipeout!')
  if not ok then
    error(err, 0)
  end
end

describe('section footnotes', function()
  it('places new definitions above the next child heading', function()
    with({ org_footnote_section = false }, function()
      local lines, row = footnote.with_new({ '* A', 'a', 'tail', '** B' }, 2, 0)
      H.eq({ '* A', 'a[fn:1]', 'tail', '', '[fn:1] ', '** B' }, lines)
      H.eq(5, row)
    end)
  end)

  it('normalizes at the first reference and sorts idempotently across sections', function()
    with({ org_footnote_section = false }, function()
      local lines = notes.normalize({ '* A', 'See[fn:x]', '** B', 'See[fn::two] and[fn:x]', '', '[fn:x] one' })
      H.eq({ '* A', 'See[fn:1]', '', '[fn:1] one', '', '** B', 'See[fn:2] and[fn:1]', '', '[fn:2] two' }, lines)
      H.eq(lines, notes.sort(lines))
    end)
  end)

  it('matches a configured heading literally and preserves unrelated prose', function()
    with({ org_footnote_section = 'Notes (A)' }, function()
      local lines = footnote.with_new({ '* A', 'abc', '* Notes (A)', 'Other' }, 2, 2)
      H.eq('[fn:1] ', lines[4])
      H.eq('Other', notes.sort(lines)[#notes.sort(lines)])
    end)
  end)
end)

describe('visibility and sparse dates', function()
  it('hides body ranges while leaving the matched line and headings available', function()
    open('* A\nhidden\nalso hidden\n** B\nneedle\nlast\n')
    sparse.sparse_tree('r', 'needle')
    local ns = vim.api.nvim_get_namespaces().orgplus_hidden_bodies
    local function ranges()
      return vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, { details = true })
    end
    H.eq(2, #ranges())
    H.eq(1, ranges()[1][2])
    H.eq(2, ranges()[1][4].end_row)
    H.eq(5, ranges()[2][2])
    vim.api.nvim_exec_autocmds('InsertEnter', { buffer = 0 })
    H.eq({}, ranges())
    vim.cmd.bwipeout()
  end)

  it('cycles types for before/after, including closed and inactive timestamps', function()
    open('* A\nCLOSED: [2031-01-01 Wed]\nNote [2031-01-02 Thu]\n')
    local old = sparse._read_key
    local keys = { 'c', 'c', 'c', 'c', 'c', 'b' }
    sparse._read_key = function()
      return table.remove(keys, 1)
    end
    sparse.sparse_tree('c', '2031-01-03')
    sparse._read_key = old
    H.eq(1, #sparse.shown())
    H.eq(2, sparse.shown()[1][1])
    vim.cmd.bwipeout()
  end)

  it('includes both delimiters, repeated dates, UTF-8 byte columns and skips examples', function()
    open('* A <2030-01-01 Tue>\né [2030-01-01] <2030-01-01>\n#+begin_src text\n<2030-01-01>\n#+end_src\n')
    sparse.sparse_tree('D', '2030-01-01 2030-01-01')
    H.eq({ { 1, 4, 20 }, { 2, 3, 15 }, { 2, 16, 28 } }, sparse.shown())
    vim.cmd.bwipeout()
  end)
end)

describe('capture and refile options', function()
  it('shows and opens a context-specific template on the original key', function()
    with(
      { org_capture_templates_contexts = { a = { { in_mode = 'tex', template = 'bj' }, { in_mode = 'org' } } } },
      function()
        local templates = require('orgmode.capture.templates'):new({
          a = { description = 'Default' },
          b = { description = 'Group', subtemplates = { j = { description = 'Journal' } } },
        })
        local c = require('orgmode.capture'):new({ files = require('orgmode').files, templates = templates })
        c.context = { mode = 'tex' }
        c.open_template = function(_, template)
          return template.description
        end
        local item = c:_create_menu_items(templates:get_list())[1]
        H.eq('a', item.key)
        H.eq('Journal', item.label)
        H.eq('Journal', item.action())
        c.context.mode = 'org'
        H.eq('Default', c:_create_menu_items(templates:get_list())[1].label)
      end
    )
  end)

  it('uses the same union of filters for typed and completed targets and invalidates on edit', function()
    with(
      {
        org_refile_use_cache = true,
        org_refile_targets = { { file = 'current', maxlevel = 1, tag = 'b' }, {
          file = 'current',
          level = 2,
          todo = 'TODO',
          regexp = '^Y',
        } },
      },
      function()
        local path = open('* First :b:\n** TODO Yes\n** TODO No\n* Hidden\n')
        local choices = Destination.for_refile(require('orgmode').files)
        local key = vim.fs.basename(path) .. '/'
        H.eq({ key .. 'First', key .. 'Yes' }, Destination.complete(key, choices))
        H.eq(nil, (Destination.resolve(key .. 'No', choices)))
        vim.api.nvim_buf_set_lines(0, 1, 2, false, { '** TODO You' })
        H.eq(nil, (Destination.resolve(key .. 'Yes', choices)))
        H.eq('You', Destination.resolve(key .. 'You', choices).headline:get_title())
      end
    )
  end)

  it('archives before earlier children without disturbing the source or target metadata', function()
    with({ org_archive_reversed_order = true, org_archive_mark_done = 'FIN' }, function()
      local path = H.tmp_org(
        '#+TODO: OPEN | DONE FIN\n#+ARCHIVE: ::* Archive\n* Archive\nintro\n** Old\n* OPEN New\n** OPEN Child\n* Last\n'
      )
      local text = H.nvim_archive(path, 6)
      H.ok(text:find('intro\n\n** FIN New', 1, true), text)
      H.ok(text:find(':ARCHIVE_TODO: OPEN', 1, true), text)
      H.ok(text:find('*** OPEN Child\n** Old\n* Last', 1, true), text)
    end)
  end)

  it('prepends in the default file after its header', function()
    with({ org_archive_reversed_order = true, org_archive_mark_done = true }, function()
      local path = H.tmp_org('* TODO New\n* Last\n')
      H.write(path .. '_archive', '#+TITLE: Past\n* Old\n')
      local source, text = H.nvim_archive(path, 1)
      H.eq('* Last\n', source)
      H.ok(text:find('#+TITLE: Past\n* DONE New', 1, true), text)
      H.ok(text:find('* Old', 1, true), text)
    end)
  end)
end)
