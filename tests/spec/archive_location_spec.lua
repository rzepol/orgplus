-- Archive locations other than "the archive file": a heading, this file,
-- a date tree, the ARCHIVE property. Compared with Emacs.
local H = require('helpers')
local Location = require('orgmode.org.archive_location')

local body = table.concat({
  '#+CATEGORY: work',
  '* Projects                                                              :proj:',
  '** TODO Target entry                                                  :mine:',
  '   SCHEDULED: <2031-05-06 Tue>',
  '   body text',
  '*** Child',
  '* Archive',
  '** Old one',
  '* Last',
  '',
}, '\n')

local function mask(text, path)
  text = H.mask_archive_time(text)
  text = text:gsub(vim.pesc(path), 'FILE'):gsub(vim.pesc(vim.fn.fnamemodify(path, ':t')), 'NAME')
  return (text:gsub('(:ARCHIVE_CATEGORY: )' .. vim.pesc(vim.fn.fnamemodify(path, ':t:r')) .. '\n', '%1BASE\n'))
end

--- Archive LINE of TEXT in both editors; OTHER is { name, text } of a second
--- file beside it. Returns emacs and nvim results as { source, other }.
local function both(text, line, other)
  local out = {}
  for index, run in ipairs({ H.emacs_archive, H.nvim_archive }) do
    local path = H.tmp_org(text)
    local other_path
    if other then
      other_path = vim.fn.fnamemodify(path, ':h') .. '/' .. other[1]
      if other[2] then
        H.write(other_path, other[2])
      else
        vim.fn.delete(other_path)
      end
    end
    pcall(run, path, line)
    local archive = path .. '_archive'
    out[index] = {
      source = mask(H.read(path), path),
      other = other_path and vim.uv.fs_stat(other_path) and mask(H.read(other_path), path) or nil,
      archive = vim.uv.fs_stat(archive) and mask(H.read(archive), path) or nil,
    }
    if other_path then
      vim.fn.delete(other_path)
    end
  end
  return out[1], out[2]
end

local function same(text, line, other)
  local emacs, nvim = both(text, line, other)
  H.eq(emacs.source, nvim.source, 'source differs')
  H.eq(emacs.other, nvim.other, 'other file differs')
  H.eq(emacs.archive, nvim.archive, 'archive file differs')
  return nvim
end

describe('archive location: compared with Emacs', function()
  it('under a heading of the same file', function()
    local result = same('#+ARCHIVE: ::* Archive\n' .. body, 4)
    H.ok(result.source:find('** Old one\n\n** TODO Target entry', 1, true), result.source)
    H.ok(result.source:find(':proj:mine:', 1, true), result.source)
  end)

  it('under a heading that is made at the end', function()
    local result = same('#+ARCHIVE: ::* Missing heading\n' .. body, 4)
    H.ok(result.source:find('* Last\n\n* Missing heading\n\n** TODO Target entry', 1, true), result.source)
  end)

  it('a top-level entry under a heading of the same file', function()
    -- (not the entry right after the heading's subtree: Emacs then
    -- removes its own copy and archives nothing)
    local result = same('#+ARCHIVE: ::* Archive\n* A\ntext\n\n* Mid\n* Archive\n** Old one\n* Last\n', 2)
    H.ok(result.source:find('** Old one\n\n** A\n', 1, true), result.source)
    H.ok(result.source:find('#+ARCHIVE: ::* Archive\n* Mid\n', 1, true), result.source)
  end)

  it('under a deeper heading', function()
    same('#+ARCHIVE: ::** Old one\n' .. body, 4)
  end)

  it('under a heading of another file, with the file name in it', function()
    local name = 'orgplus-archive-other.org'
    local result = same('#+ARCHIVE: ' .. name .. '::* Done %s\n' .. body, 4, { name, '* Done here\n** Earlier\n* Tail\n' })
    H.ok(result.other:find('* Done NAME\n\n** TODO Target entry', 1, true), result.other)
  end)

  it('into a file that is not an org file by its name', function()
    local name = 'orgplus-archive-other.txt'
    local result = same('#+ARCHIVE: ' .. name .. '::\n' .. body, 4, { name })
    H.ok(result.other:find('* TODO Target entry', 1, true), result.other)
  end)

  it('into such a file that has entries, under a heading', function()
    local name = 'orgplus-archive-other.txt'
    same('#+ARCHIVE: ' .. name .. '::* Kept\n' .. body, 4, { name, '* Kept\n** Earlier\n\n\n* Tail\n' })
  end)

  it('into a date tree, by today and by the day an entry was closed', function()
    local text = '#+ARCHIVE: %s_archive::datetree/\n* TODO One\n* DONE Two\n  CLOSED: [2031-05-06 Tue 10:00]\n* Three\n** Four\ntext\n\n* Five\n'
    local emacs, nvim = {}, {}
    for index, run in ipairs({ H.emacs_archive, H.nvim_archive }) do
      local path = H.tmp_org(text)
      local out = index == 1 and emacs or nvim
      for _, heading in ipairs({ '* TODO One', '** Four', '* DONE Two', '* Five' }) do
        for row, line in ipairs(vim.fn.readfile(path)) do
          if line == heading then
            run(path, row)
            break
          end
        end
      end
      out.source = mask(H.read(path), path)
      out.archive = mask(H.read(path .. '_archive'), path)
    end
    H.eq(emacs.source, nvim.source)
    H.eq(emacs.archive, nvim.archive)
    H.ok(nvim.archive:find('*** 2031-05-06 Tuesday\n**** DONE Two', 1, true), nvim.archive)
  end)

  it('by the ARCHIVE property of the entry or of one above it', function()
    local text = table.concat({
      '* Projects',
      ':PROPERTIES:',
      ':ARCHIVE:  ::* Shelf',
      ':END:',
      '** TODO Target entry',
      '* Shelf',
      '* Own',
      ':PROPERTIES:',
      ':ARCHIVE: ::* Elsewhere',
      ':END:',
      '',
    }, '\n')
    same(text, 5)
    local result = same(text, 7)
    H.ok(result.source:find('* Elsewhere\n\n** Own', 1, true), result.source)
  end)

  it('by the first #+ARCHIVE: line of the file', function()
    local text = '#+ARCHIVE: ::* First shelf\n* One\n#+ARCHIVE: ::* Second shelf\n* Two\n'
    local result = same(text, 4)
    H.ok(result.source:find('* First shelf\n\n** Two', 1, true), result.source)
    result = same(text, 2)
    H.ok(result.source:find('* First shelf\n\n** One', 1, true), result.source)
  end)

  it('our own: the entry right after the heading is archived too', function()
    local path = H.tmp_org('#+ARCHIVE: ::* Archive\n* A\n* Archive\n** Old one\n* Last\ntext\n* More\n')
    local source = H.nvim_archive(path, 5)
    H.ok(source:find('* Archive\n** Old one\n\n** Last\n', 1, true), source)
    H.ok(source:find('\ntext\n* More\n', 1, true), source)
    H.ok(not source:find('\n* Last', 1, true), source)
  end)
end)

describe('archive sibling: compared with Emacs', function()
  local text = '#+CATEGORY: work\n* Projects :proj:\n** TODO Target entry :mine:\n   body text\n\n*** Child\n** Other\n* Last\n'

  local function ours(doc, headings)
    local path = H.tmp_org(doc)
    require('orgmode').files:load(true):wait(20000)
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    for _, heading in ipairs(headings) do
      vim.api.nvim_win_set_cursor(0, { vim.fn.search('^\\*\\+ \\(TODO \\)\\?' .. heading, 'w'), 0 })
      Location.archive_sibling_at_cursor()
      vim.wait(100)
    end
    vim.cmd('silent write')
    vim.cmd('silent! %bwipeout!')
    return H.mask_archive_time(H.read(path))
  end

  local function theirs(doc, headings)
    local path = H.tmp_org(doc)
    local steps = {}
    for _, heading in ipairs(headings) do
      table.insert(steps, ('(goto-char (point-min)) (re-search-forward "%s") (org-archive-to-archive-sibling)'):format(heading))
    end
    H.emacs({ path, '--eval', ('(progn %s (save-buffer))'):format(table.concat(steps, ' ')) })
    return H.mask_archive_time(H.read(path))
  end

  it('one entry: the sibling is made, tagged, after the others', function()
    local result = ours(text, { 'Target entry' })
    H.eq(theirs(text, { 'Target entry' }), result)
    H.ok(result:find('** Other\n** Archive', 1, true), result)
    H.ok(result:find(':ARCHIVE:\n*** TODO Target entry', 1, true), result)
  end)

  it('a second entry goes below the same sibling; a top-level one gets its own', function()
    local headings = { 'Target entry', 'Other', 'Last' }
    H.eq(theirs(text, headings), ours(text, headings))
  end)

  it('the key is mapped', function()
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
    local found = false
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, 'n')) do
      found = found or (map.desc or '') == 'org archive to sibling'
    end
    vim.cmd('silent! %bwipeout!')
    H.ok(found)
  end)
end)

describe('archive location: reading', function()
  it('splits file and heading; %s is the file name', function()
    local target = Location.parse('%s_archive::', '/tmp/dir/notes.org')
    H.eq('/tmp/dir/notes.org_archive', target.file)
    H.eq(false, target.same_file)
    H.eq(nil, target.heading)
    target = Location.parse('::* Archived Tasks', '/tmp/dir/notes.org')
    H.eq(true, target.same_file)
    H.eq('* Archived Tasks', target.heading)
    H.eq(2, Location.target_level(target))
    target = Location.parse('archive/all.org::* From %s', '/tmp/dir/notes.org')
    H.eq('/tmp/dir/archive/all.org', target.file)
    H.eq('* From notes.org', target.heading)
    target = Location.parse('/abs/place.org::datetree/* Sub', '/tmp/dir/notes.org')
    H.eq('/abs/place.org', target.file)
    H.eq(true, target.datetree)
    H.eq('* Sub', target.heading)
    H.eq(5, Location.target_level(target))
    H.eq(4, Location.target_level(Location.parse('x.org::datetree/', '/tmp/a.org')))
    H.eq(1, Location.target_level(Location.parse('x.txt::', '/tmp/a.org')))
  end)

  it('the date tree is kept in order and a heading below the day is used', function()
    local lines = { '* 2030', '** 2030-03 March', '*** 2030-03-04 Monday', '**** Old', '* 2032', '** 2032-01 January', '*** 2032-01-01 Thursday' }
    local target = Location.parse('x.org::datetree/* Sub', '/tmp/a.org')
    local out = Location.insert(lines, { '***** New', 'text', '' }, target, { source = '/tmp/a.org', date = { year = 2031, month = 5, day = 6 } })
    H.eq({
      '* 2030', '** 2030-03 March', '*** 2030-03-04 Monday', '**** Old',
      '* 2031', '** 2031-05 May', '*** 2031-05-06 Tuesday', '**** Sub', '***** New', 'text', '',
      '* 2032', '** 2032-01 January', '*** 2032-01-01 Thursday',
    }, out)
    out = Location.insert(out, { '***** Second' }, target, { source = '/tmp/a.org', date = { year = 2031, month = 5, day = 6 } })
    H.eq({ 'text', '***** Second', '', '* 2032' }, vim.list_slice(out, 10, 13))
    out = Location.insert(out, { '**** Earlier day' }, Location.parse('x.org::datetree/', '/tmp/a.org'), { source = '/tmp/a.org', date = { year = 2031, month = 5, day = 2 } })
    H.eq({ '*** 2031-05-02 Friday', '**** Earlier day', '*** 2031-05-06 Tuesday' }, vim.list_slice(out, 7, 9))
  end)
end)
