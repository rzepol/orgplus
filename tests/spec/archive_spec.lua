-- Archiving a subtree to FILE_archive: same bytes as Emacs in both files.
local H = require('helpers')

-- The file name appears in the header, in ARCHIVE_FILE and (as the default
-- category) in ARCHIVE_CATEGORY.
local function neutral(s, path)
  s = s:gsub(vim.pesc(path), 'FILE')
  return (s:gsub('(:ARCHIVE_CATEGORY: )' .. vim.pesc(vim.fn.fnamemodify(path, ':t:r')) .. '\n', '%1NAME\n'))
end

--- Archive LINE of a document in both editors and compare source and archive.
--- opts.archive: text the archive file starts with.
local function compare(text, line, opts)
  opts = opts or {}
  local emacs_path, nvim_path = H.tmp_org(text), H.tmp_org(text)
  if opts.archive then
    H.write(emacs_path .. '_archive', opts.archive)
    H.write(nvim_path .. '_archive', opts.archive)
  end
  local emacs_source, emacs_archive = H.emacs_archive(emacs_path, line)
  local nvim_source, nvim_archive = H.nvim_archive(nvim_path, line)
  H.eq(emacs_source, nvim_source, 'source file differs')
  H.eq(neutral(emacs_archive, emacs_path), neutral(nvim_archive, nvim_path), 'archive file differs')
  return nvim_source, neutral(nvim_archive, nvim_path)
end

describe('archive compared with Emacs', function()
  it('top-level TODO with a property drawer, new archive file', function()
    local source, archive = compare(table.concat({
      '* First',
      '  Body of first.',
      '* TODO Second :home:',
      '  SCHEDULED: <2027-01-05 Tue>',
      '  :PROPERTIES:',
      '  :TIMEZONE: US/Eastern',
      '  :END:',
      '  Some text.',
      '* Third',
      '',
    }, '\n'), 3)
    H.eq('* First\n  Body of first.\n* Third\n', source)
    -- Fixed expectations, so the test means something without Emacs too.
    H.ok(archive:find('^#    %-%*%- mode: org %-%*%-\n\n\nArchived entries from file FILE\n\n\n%* TODO Second :home:\n'), archive)
    H.ok(archive:find('  :TIMEZONE: US/Eastern\n  :ARCHIVE_TIME: NOW\n  :ARCHIVE_FILE: FILE\n  :ARCHIVE_CATEGORY: NAME\n  :ARCHIVE_TODO: TODO\n  :END:\n  Some text.\n$'), archive)
  end)

  it('nested entry with children: promoted, outline path and inherited tags recorded', function()
    local _, archive = compare(table.concat({
      '#+CATEGORY: trips',
      '* Trip to Paris :travel:',
      '** Flight out :flight:',
      '   SCHEDULED: <2027-01-05 Tue 21:50-10:15>',
      '*** TODO Check in',
      '** Hotel',
      '* Other',
      '',
    }, '\n'), 3)
    H.ok(archive:find('\n%* Flight out%s+:flight:\n   SCHEDULED: <2027%-01%-05 Tue 21:50%-10:15>\n   :PROPERTIES:\n'), archive)
    H.ok(archive:find('   :ARCHIVE_OLPATH: Trip to Paris\n   :ARCHIVE_CATEGORY: trips\n   :ARCHIVE_ITAGS: travel\n   :END:\n%*%* TODO Check in\n$'), archive)
  end)

  it('entry without a TODO keyword gets no ARCHIVE_TODO', function()
    local _, archive = compare('* A\n* B\n  text\n', 2)
    H.ok(not archive:find('ARCHIVE_TODO'), archive)
    H.ok(archive:find('\n%* B\n:PROPERTIES:\n:ARCHIVE_TIME: NOW\n'), archive)
  end)

  it('appends to an existing archive after one empty line', function()
    local existing = '#    -*- mode: org -*-\n\n\nArchived entries from file /x.org\n\n\n* Old\n  :PROPERTIES:\n  :ARCHIVE_TIME: 2022-09-26 Mon 17:00\n  :END:\n'
    local _, archive = compare(table.concat({
      '* DONE Thing',
      '  :LOGBOOK:',
      '  - State "DONE"       from "TODO"       [2026-11-01 Sun 10:00]',
      '  :END:',
      '* Keep',
      '',
    }, '\n'), 1, { archive = existing })
    H.eq(existing, archive:sub(1, #existing))
    H.ok(archive:find(':END:\n\n%* DONE Thing\n:PROPERTIES:\n', 1), archive)
  end)

  it('an archive that ends in empty lines keeps them', function()
    local _, archive = compare('* TODO X\n  DEADLINE: <2027-01-05 Tue>\n* Y\n', 1, { archive = '* Old\n\n\n' })
    H.ok(archive:find('^%* Old\n\n\n\n%* TODO X\n'), archive)
  end)

  it('third-level entry with its own subtree and body indentation', function()
    local source, archive = compare(table.concat({
      '* A :a:',
      '** B :b:',
      '*** NEXT C :c:',
      '    DEADLINE: <2027-01-05 Tue>',
      '    text',
      '**** D',
      '     deep',
      '',
    }, '\n'), 3, { archive = '* Old\n  body\n' })
    H.eq('* A :a:\n** B :b:\n', source)
    H.ok(archive:find('    :ARCHIVE_OLPATH: A/B\n'), archive)
    H.ok(archive:find('    :ARCHIVE_ITAGS: a b\n'), archive)
    H.ok(archive:find('    text\n%*%* D\n     deep\n$'), archive)
  end)

  it('the first entry of the file', function()
    compare('* TODO One\n  SCHEDULED: <2027-01-05 Tue>\n* Two\n', 1)
  end)

  it('the last entry of the file', function()
    compare('* One\n* TODO Two\n  SCHEDULED: <2027-01-05 Tue>\n  notes\n', 2)
  end)

  it('the only entry of the file', function()
    compare('* TODO Only\n', 1)
  end)

  it('cursor inside the body archives the enclosing entry', function()
    compare('* One\n* Two\n  line a\n  line b\n* Three\n', 4)
  end)

  it('entry pushed to Google Calendar keeps its properties and drawer', function()
    local _, archive = compare(table.concat({
      '* Dentist',
      '  SCHEDULED: <2027-01-05 Tue 09:00-10:00>',
      '  :PROPERTIES:',
      '  :TIMEZONE: US/Central',
      '  :calendar-id: someone@example.com',
      '  :org-gcal-managed: org',
      '  :ETag:     "3525252525252000"',
      '  :entry-id: abc123/someone@example.com',
      '  :END:',
      '  :org-gcal:',
      '  Bring the forms.',
      '  :END:',
      '* Next',
      '',
    }, '\n'), 1)
    H.ok(archive:find('  :entry%-id: abc123/someone@example.com\n  :ARCHIVE_TIME: NOW\n'), archive)
    H.ok(archive:find('  :END:\n  :org%-gcal:\n  Bring the forms.\n  :END:\n$'), archive)
  end)

  it('two entries archived one after the other', function()
    local text = '* TODO One\n* Two\n  body\n* Three\n'
    local emacs_path, nvim_path = H.tmp_org(text), H.tmp_org(text)
    H.emacs_archive(emacs_path, 1)
    local emacs_source, emacs_archive = H.emacs_archive(emacs_path, 1)
    H.nvim_archive(nvim_path, 1)
    local nvim_source, nvim_archive = H.nvim_archive(nvim_path, 1)
    H.eq('* Three\n', nvim_source)
    H.eq(emacs_source, nvim_source)
    H.eq(neutral(emacs_archive, emacs_path), neutral(nvim_archive, nvim_path))
  end)
end)

describe('archive behaviour', function()
  it('a file under the home directory is recorded with ~', function()
    local dir = vim.fn.expand('~') .. '/.orgplus-archive-test-' .. vim.fn.getpid()
    vim.fn.mkdir(dir, 'p')
    local path = dir .. '/notes.org'
    H.write(path, '* TODO Home entry\n* Other\n')
    local ok, source, archive = pcall(H.nvim_archive, path, 1)
    vim.fn.delete(dir, 'rf')
    H.ok(ok, tostring(source))
    H.eq('* Other\n', source)
    H.ok(archive:find(':ARCHIVE_FILE: ~/.orgplus%-archive%-test%-%d+/notes.org\n'), archive)
    H.ok(archive:find('Archived entries from file ' .. vim.pesc(path) .. '\n'), archive)
  end)

  it('archiving inside an archive file is refused and changes nothing', function()
    local path = H.tmp_org('* Live\n')
    local archive_path = path .. '_archive'
    local text = '* Old one\n* Old two\n'
    H.write(archive_path, text)
    require('orgmode').files:load(true):wait(20000)
    vim.cmd('edit ' .. vim.fn.fnameescape(archive_path))
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    pcall(function()
      require('orgmode').action('org_mappings.archive')
    end)
    vim.wait(200)
    local buffer = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n') .. '\n'
    vim.cmd('silent! %bwipeout!')
    H.eq(text, buffer)
    H.eq(text, H.read(archive_path))
    H.ok(not vim.uv.fs_stat(archive_path .. '_archive'), 'an archive of the archive was created')
  end)

  it('the archive file open in another buffer receives the entry', function()
    local path = H.tmp_org('* TODO Move me\n* Stay\n')
    H.write(path .. '_archive', '* Old\n')
    vim.cmd('edit ' .. vim.fn.fnameescape(path .. '_archive'))
    local source, archive = H.nvim_archive(path, 1)
    H.eq('* Stay\n', source)
    H.ok(archive:find('^%* Old\n\n%* TODO Move me\n:PROPERTIES:\n:ARCHIVE_TIME: NOW\n'), archive)
  end)

  it('an archived entry leaves the agenda', function()
    local path = H.tmp_org('* Dentist\n  SCHEDULED: <2027-01-05 Tue 09:00>\n* Lunch\n  SCHEDULED: <2027-01-06 Wed 12:00>\n')
    local before = H.agenda_list((H.nvim_agenda_week('2027-01-04', { path }, { skip = false })))
    H.ok(before:find('Dentist') and before:find('Lunch'), before)
    H.nvim_archive(path, 1)
    local after = H.agenda_list((H.nvim_agenda_week('2027-01-04', { path }, { skip = false })))
    H.ok(not after:find('Dentist'), after)
    H.ok(after:find('Lunch'), after)
  end)
end)
