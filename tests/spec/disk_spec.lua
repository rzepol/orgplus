-- Files that change on disk under an open buffer, and Syncthing conflict copies.
local H = require('helpers')
local disk = require('orgmode.files.disk')

local function buffer_text(bufnr)
  return table.concat(vim.api.nvim_buf_get_lines(bufnr or 0, 0, -1, false), '\n') .. '\n'
end

--- Rewrite PATH as another program would, making sure the timestamp moves.
local function change_on_disk(path, text)
  local before = vim.uv.fs_stat(path)
  H.write(path, text)
  local after = vim.uv.fs_stat(path)
  if before and after.mtime.sec == before.mtime.sec and after.mtime.nsec == before.mtime.nsec and after.size == before.size then
    vim.uv.fs_utime(path, after.atime.sec, after.mtime.sec + 2)
  end
end

local function with_disk(opts, fn)
  disk.enable(vim.tbl_extend('force', { interval = 0, notify = false, warn_conflicts = false }, opts or {}))
  local ok, err = pcall(fn)
  disk.disable()
  vim.cmd('silent! %bwipeout!')
  if not ok then
    error(err, 0)
  end
end

describe('disk changes under an open buffer', function()
  it('a freshly read buffer is not stale', function()
    with_disk(nil, function()
      vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org('* One\n')))
      H.eq(false, disk.stale(0))
      H.eq(true, (disk.guard(0)))
    end)
  end)

  it('an external change makes the buffer stale; check re-reads it', function()
    with_disk(nil, function()
      local path = H.tmp_org('* One\n* Two\n')
      vim.cmd('edit ' .. vim.fn.fnameescape(path))
      local buf = vim.api.nvim_get_current_buf()
      change_on_disk(path, '* One\n* Two\n* Three\n')
      H.eq(true, disk.stale(buf))
      H.eq({ buf }, disk.check())
      H.eq('* One\n* Two\n* Three\n', buffer_text(buf))
      H.eq(false, vim.bo[buf].modified)
      H.eq(false, disk.stale(buf))
      H.eq({}, disk.check())
    end)
  end)

  it('a change of the same length within the same second is still noticed', function()
    with_disk(nil, function()
      local path = H.tmp_org('* One\n')
      vim.cmd('edit ' .. vim.fn.fnameescape(path))
      change_on_disk(path, '* Two\n')
      H.eq(true, disk.stale(0))
    end)
  end)

  it('saving from the editor does not make the buffer stale', function()
    with_disk(nil, function()
      local path = H.tmp_org('* One\n')
      vim.cmd('edit ' .. vim.fn.fnameescape(path))
      vim.api.nvim_buf_set_lines(0, 1, 1, false, { '* Mine' })
      vim.cmd('silent write')
      H.eq(false, disk.stale(0))
      H.eq({}, disk.check())
      H.eq('* One\n* Mine\n', H.read(path))
    end)
  end)

  it('unsaved edits are never overwritten by a re-read', function()
    with_disk(nil, function()
      local path = H.tmp_org('* One\n')
      vim.cmd('edit ' .. vim.fn.fnameescape(path))
      local buf = vim.api.nvim_get_current_buf()
      vim.api.nvim_buf_set_lines(buf, 1, 1, false, { '* Unsaved' })
      change_on_disk(path, '* One\n* Theirs\n')
      H.eq(true, disk.stale(buf))
      H.eq({}, disk.check())
      H.eq('* One\n* Unsaved\n', buffer_text(buf))
      H.eq(true, vim.bo[buf].modified)
      H.eq('* One\n* Theirs\n', H.read(path))
    end)
  end)

  it('guard: unsaved edits plus a disk change is refused and nothing is touched', function()
    with_disk(nil, function()
      local path = H.tmp_org('* One\n')
      vim.cmd('edit ' .. vim.fn.fnameescape(path))
      vim.api.nvim_buf_set_lines(0, 1, 1, false, { '* Unsaved' })
      change_on_disk(path, '* One\n* Theirs\n')
      local ok, err = disk.guard(0)
      H.eq(nil, ok)
      H.ok(err:find('changed on disk and has unsaved changes', 1, true), err)
      H.eq('* One\n* Unsaved\n', buffer_text())
    end)
  end)

  it('guard: a clean stale buffer is re-read and the caller told to repeat', function()
    with_disk(nil, function()
      local path = H.tmp_org('* One\n')
      vim.cmd('edit ' .. vim.fn.fnameescape(path))
      change_on_disk(path, '* One\n* Theirs\n')
      local ok, err = disk.guard(0)
      H.eq(nil, ok)
      H.ok(err:find('was re-read', 1, true), err)
      H.eq('* One\n* Theirs\n', buffer_text())
      H.eq(true, (disk.guard(0)))
    end)
  end)

  it('guard: a file deleted on disk is refused', function()
    with_disk(nil, function()
      local path = H.tmp_org('* One\n')
      vim.cmd('edit ' .. vim.fn.fnameescape(path))
      os.remove(path)
      H.eq(true, disk.stale(0))
      local ok, err = disk.guard(0)
      H.eq(nil, ok)
      H.ok(err:find('no longer exists', 1, true), err)
      H.eq('* One\n', buffer_text())
      H.eq({}, disk.check()) -- and the buffer is kept as the only copy
    end)
  end)

  it('check keeps the cursor position of the current buffer', function()
    with_disk(nil, function()
      local path = H.tmp_org('* One\n* Two\n* Three\n')
      vim.cmd('edit ' .. vim.fn.fnameescape(path))
      vim.api.nvim_win_set_cursor(0, { 3, 2 })
      change_on_disk(path, '* One\n* Two\n* Three\n* Four\n')
      disk.check()
      H.eq({ 3, 2 }, vim.api.nvim_win_get_cursor(0))
    end)
  end)

  it('check re-reads hidden buffers and ignores other file types', function()
    with_disk(nil, function()
      local org = H.tmp_org('* One\n')
      local txt = vim.fn.tempname() .. '.txt'
      H.write(txt, 'plain\n')
      vim.cmd('edit ' .. vim.fn.fnameescape(org))
      local org_buf = vim.api.nvim_get_current_buf()
      vim.cmd('edit ' .. vim.fn.fnameescape(txt))
      local txt_buf = vim.api.nvim_get_current_buf()
      change_on_disk(org, '* Changed\n')
      change_on_disk(txt, 'changed\n')
      H.eq({ org_buf }, disk.check())
      H.eq('* Changed\n', buffer_text(org_buf))
      H.eq('plain\n', buffer_text(txt_buf))
    end)
  end)

  it('entering a buffer picks up the change without an explicit check', function()
    with_disk(nil, function()
      local a, b = H.tmp_org('* A\n'), H.tmp_org('* B\n')
      vim.cmd('edit ' .. vim.fn.fnameescape(a))
      vim.cmd('edit ' .. vim.fn.fnameescape(b))
      change_on_disk(a, '* A changed\n')
      vim.cmd('buffer ' .. vim.fn.bufnr(a))
      H.eq('* A changed\n', buffer_text())
    end)
  end)

  it('a buffer opened before the module was enabled is judged by its content', function()
    local path = H.tmp_org('* One\n')
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    local buf = vim.api.nvim_get_current_buf()
    vim.b[buf].orgplus_disk_stamp = nil -- simulate a buffer opened before setup
    H.eq(false, disk.stale(buf))
    H.write(path, '* Other\n')
    H.eq(true, disk.stale(buf))
    vim.cmd('silent! %bwipeout!')
  end)

  it('buffers without a file are never stale', function()
    vim.cmd('enew')
    H.eq(false, disk.stale(0))
    H.eq(true, (disk.guard(0)))
    vim.cmd('silent! %bwipeout!')
  end)

  it('the agenda shows a change made on disk to an open, unmodified file', function()
    with_disk(nil, function()
      local path = H.tmp_org('* Dentist\n  SCHEDULED: <2027-01-05 Tue 09:00>\n')
      vim.cmd('edit ' .. vim.fn.fnameescape(path))
      local before = H.agenda_list((H.nvim_agenda_week('2027-01-04', { path }, { skip = false })))
      H.ok(before:find('Dentist'), before)
      vim.cmd('edit ' .. vim.fn.fnameescape(path))
      change_on_disk(path, '* Dentist\n  SCHEDULED: <2027-01-05 Tue 09:00>\n* Added elsewhere\n  SCHEDULED: <2027-01-06 Wed 12:00>\n')
      local after = H.agenda_list((H.nvim_agenda_week('2027-01-04', { path }, { skip = false })))
      H.ok(after:find('Added elsewhere'), after)
    end)
  end)
end)

describe('disk guard on Google Calendar push', function()
  local gcal = require('orgmode.gcal')
  local oauth = require('orgmode.gcal.oauth')
  local entry = table.concat({
    '* Dinner',
    '  SCHEDULED: <2030-03-07 Thu 17:00-19:00>',
    '  :PROPERTIES:',
    '  :TIMEZONE: US/Eastern',
    '  :calendar-id: someone@example.com',
    '  :org-gcal-managed: org',
    '  :END:',
    '',
  }, '\n')
  local pushed = entry:gsub('  :END:\n', '  :ETag:     "1"\n  :entry-id: ev1/someone@example.com\n  :END:\n')

  local function session(doc)
    local creds, token = vim.fn.tempname() .. '.json', vim.fn.tempname() .. '.json'
    H.write(creds, '{"client_id":"cid","client_secret":"sec"}')
    oauth.write_token(token, { refresh_token = 'r', access_token = 'tok', expires_at = os.time() + 3600 })
    local calls = {}
    local saved = gcal.config
    gcal.config = vim.tbl_extend('force', saved, {
      credentials_file = creds, token_file = token,
      transport = function(req)
        table.insert(calls, req)
        return { status = 200, body = vim.json.encode({ id = 'ev1', etag = '"2"' }) }
      end,
    })
    local path = H.tmp_org(doc)
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    return path, calls, function()
      gcal.config = saved
    end
  end

  local function headline()
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    return require('orgmode').files:get_closest_headline()
  end

  it('nothing is sent when the file changed on disk; the next push works', function()
    with_disk(nil, function()
      local path, calls, restore = session(entry)
      local changed = entry:gsub('17:00%-19:00', '18:00-20:00')
      change_on_disk(path, changed)
      local result, err = gcal.push(headline())
      H.eq(nil, result)
      H.ok(err:find('changed on disk and was re-read', 1, true), err)
      H.eq(0, #calls)
      H.eq(changed, buffer_text())
      -- The repeat sends the time that is now in the file.
      result, err = gcal.push(headline())
      restore()
      H.ok(result, tostring(err))
      H.eq(1, #calls)
      H.eq('2030-03-07T18:00:00-05:00', vim.json.decode(calls[1].body).start.dateTime)
    end)
  end)

  it('nothing is sent with unsaved edits and a disk change', function()
    with_disk(nil, function()
      local path, calls, restore = session(entry)
      vim.api.nvim_buf_set_lines(0, 0, 1, false, { '* Dinner (edited)' })
      change_on_disk(path, entry .. '* Added elsewhere\n')
      local result, err = gcal.push(headline())
      restore()
      H.eq(nil, result)
      H.ok(err:find('unsaved changes', 1, true), err)
      H.eq(0, #calls)
      H.eq('* Dinner (edited)', vim.api.nvim_buf_get_lines(0, 0, 1, false)[1])
      H.eq(entry .. '* Added elsewhere\n', H.read(path))
    end)
  end)

  it('delete is refused the same way and keeps the ids', function()
    with_disk(nil, function()
      local path, calls, restore = session(pushed)
      change_on_disk(path, pushed .. '* Added elsewhere\n')
      local ok, err = gcal.delete(headline())
      restore()
      H.eq(nil, ok)
      H.ok(err:find('changed on disk', 1, true), err)
      H.eq(0, #calls)
      H.ok(buffer_text():find(':entry%-id: ev1/someone@example.com'), buffer_text())
    end)
  end)

  it('a dry run is allowed on a stale buffer (it writes nothing)', function()
    with_disk(nil, function()
      local path, calls, restore = session(entry)
      change_on_disk(path, entry .. '* Added elsewhere\n')
      local result, err = gcal.push(headline(), { dry_run = true })
      restore()
      H.ok(result, tostring(err))
      H.eq('create', result.action)
      H.eq(0, #calls)
    end)
  end)

  it('an unchanged file is pushed as before', function()
    with_disk(nil, function()
      local _, calls, restore = session(entry)
      local result, err = gcal.push(headline())
      restore()
      H.ok(result, tostring(err))
      H.eq(1, #calls)
      H.ok(buffer_text():find(':entry%-id: ev1/someone@example.com'), buffer_text())
    end)
  end)
end)

describe('Syncthing conflict copies', function()
  it('parses conflict file names', function()
    H.eq({ original = 'notes.org', date = '2026-09-08', time = '20:37:45', device = 'DMU25XQ' },
      disk.parse_conflict_name('notes.sync-conflict-20260908-203745-DMU25XQ.org'))
    H.eq({ original = 'personal.org_archive', date = '2026-09-08', time = '20:37:50', device = 'ANFQ55R' },
      disk.parse_conflict_name('personal.sync-conflict-20260908-203750-ANFQ55R.org_archive'))
    H.eq({ original = 'my.notes.org', date = '2026-10-31', time = '12:54:30', device = 'ZL7JQPV' },
      disk.parse_conflict_name('my.notes.sync-conflict-20261031-125430-ZL7JQPV.org'))
    H.eq({ original = 'README', date = '2026-10-31', time = '12:54:30', device = 'ZL7JQPV' },
      disk.parse_conflict_name('README.sync-conflict-20261031-125430-ZL7JQPV'))
    H.eq(nil, disk.parse_conflict_name('notes.org'))
    H.eq(nil, disk.parse_conflict_name('notes.sync-conflict-2026-ZL7JQPV.org'))
    H.eq(nil, disk.parse_conflict_name('sync-conflict.org'))
  end)

  local function make_dir(names)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    for _, name in ipairs(names) do
      H.write(dir .. '/' .. name, '* x\n')
    end
    return dir
  end

  it('lists conflict copies of org files, oldest first, without backups or other files', function()
    local dir = make_dir({
      'notes.org',
      'personal.org',
      'notes.sync-conflict-20260929-203621-NGNE6XI.org',
      'notes.sync-conflict-20260908-203745-DMU25XQ.org',
      'notes.sync-conflict-20260908-203750-DMU25XQ.org~',
      'personal.sync-conflict-20260908-203750-ANFQ55R.org_archive',
      'photo.sync-conflict-20260908-203750-ANFQ55R.jpg',
      'gone.sync-conflict-20260101-000000-AAAAAAA.org',
    })
    vim.fn.mkdir(dir .. '/sub.sync-conflict-20260101-000000-AAAAAAA.org')
    local out = {}
    for _, c in ipairs(disk.conflicts({ dir })) do
      table.insert(out, ('%s %s %s %s'):format(c.date, vim.fn.fnamemodify(c.path, ':t'), c.original, tostring(c.original_exists)))
    end
    H.eq(table.concat({
      '2026-01-01 gone.sync-conflict-20260101-000000-AAAAAAA.org gone.org false',
      '2026-09-08 notes.sync-conflict-20260908-203745-DMU25XQ.org notes.org true',
      '2026-09-08 personal.sync-conflict-20260908-203750-ANFQ55R.org_archive personal.org_archive false',
      '2026-09-29 notes.sync-conflict-20260929-203621-NGNE6XI.org notes.org true',
    }, '\n'), table.concat(out, '\n'))
  end)

  it('a directory without conflicts, or a missing one, lists nothing', function()
    H.eq({}, disk.conflicts({ make_dir({ 'notes.org' }) }))
    H.eq({}, disk.conflicts({ '/nonexistent/orgplus/dir' }))
    H.eq({}, disk.conflicts({}))
  end)

  it('defaults to the directories of the open org buffers', function()
    local dir = make_dir({ 'notes.org', 'notes.sync-conflict-20260908-203745-DMU25XQ.org' })
    vim.cmd('edit ' .. vim.fn.fnameescape(dir .. '/notes.org'))
    local saved = disk.config.conflict_dirs
    disk.config.conflict_dirs = nil
    local list = disk.conflicts()
    disk.config.conflict_dirs = saved
    vim.cmd('silent! %bwipeout!')
    H.eq(1, #list)
    H.eq('notes.org', list[1].original)
  end)

  it(':OrgplusConflicts fills the quickfix list', function()
    local dir = make_dir({ 'notes.org', 'notes.sync-conflict-20260908-203745-DMU25XQ.org' })
    with_disk({ conflict_dirs = { dir } }, function()
      vim.cmd('OrgplusConflicts')
      local qf = vim.fn.getqflist({ title = 1, items = 1 })
      vim.cmd('cclose')
      H.eq('Syncthing conflict copies', qf.title)
      H.eq(1, #qf.items)
      H.eq('conflict copy of notes.org from 2026-09-08 20:37:45 (device DMU25XQ)', qf.items[1].text)
    end)
    vim.fn.setqflist({}, 'r')
  end)

  it('warns once when the first org file is opened', function()
    local dir = make_dir({ 'notes.org', 'other.org', 'notes.sync-conflict-20260908-203745-DMU25XQ.org' })
    local messages = {}
    local notify = vim.notify
    vim.notify = function(msg)
      table.insert(messages, msg)
    end
    local ok, err = pcall(with_disk, { warn_conflicts = true }, function()
      vim.cmd('edit ' .. vim.fn.fnameescape(dir .. '/notes.org'))
      vim.wait(200, function() return #messages > 0 end, 10)
      vim.cmd('edit ' .. vim.fn.fnameescape(dir .. '/other.org'))
      vim.wait(100)
    end)
    vim.notify = notify
    H.ok(ok, tostring(err))
    H.eq(1, #messages)
    H.ok(messages[1]:find('1 Syncthing conflict copy of org files', 1, true), messages[1])
  end)
end)
