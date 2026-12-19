local H = require('helpers')
local File = require('orgmode.files.file')
local Disk = require('orgmode.files.disk')
local org = require('orgmode')

local function write_at(path, text, time)
  H.write(path, text)
  assert(vim.uv.fs_utime(path, time, time))
end

local function fixture()
  vim.cmd('silent! %bwipeout!')
  local path = vim.fn.tempname() .. '.org'
  write_at(path, '* First\n', 1700000000.5)
  return path, org.files:get(path)
end

local function title(file)
  return file:get_headlines()[1]:get_title()
end

describe('file cache and disk changes', function()
  for _, case in ipairs({
    { 'same fraction in another second', 1700000010.5, 'Other' },
    { 'fraction going to zero', 1700000000, 'Other' },
    { 'size changed with the same timestamp', 1700000000.5, 'Longer' },
    { 'replacement with the same size and timestamp', 1700000000.5, 'Other', true },
  }) do
    it('refreshes cached headings after a change with ' .. case[1], function()
      local path, file = fixture()
      H.eq('First', title(file))
      local replacement = case[4] and path .. '.new' or path
      write_at(replacement, '* ' .. case[3] .. '\n', case[2])
      if case[4] then
        assert(vim.uv.fs_rename(replacement, path))
      end
      H.eq(true, file:is_modified())
      H.eq(case[3], title(org.files:get(path)))
      H.eq(false, file:is_modified())
    end)
  end

  it('refreshes a cached parent after an unsaved edit changes the outline', function()
    local path = H.tmp_org('* First\n** Second\n*** Child\n')
    vim.cmd.edit(path)
    local child = org.files:get(path):get_headlines()[3]
    H.eq('Second', child:get_parent_headline():get_title())
    vim.api.nvim_buf_set_lines(0, 1, 2, false, { 'plain text' })
    H.eq('First', child:get_parent_headline():get_title())
    vim.cmd('bwipeout!')
  end)

  it('refreshes a loaded buffer even if a replacement kept its timestamp', function()
    local path = fixture()
    vim.cmd.edit(path)
    local file = org.files:get(path)
    H.eq('First', title(file))
    write_at(path .. '.new', '* Other\n', 1700000000.5)
    assert(vim.uv.fs_rename(path .. '.new', path))
    H.eq('Other', title(file:reload_sync()))
    H.eq('* Other', vim.api.nvim_get_current_line())
    H.eq(false, Disk.stale(0))
  end)

  it('drops deleted files from lookup and reads a recreated file', function()
    local path, file = fixture()
    assert(vim.uv.fs_unlink(path))
    H.eq(true, file:is_modified())
    H.eq(false, org.files:load_file_sync(path))
    write_at(path, '* Other\n', 1700000000.5)
    H.eq('Other', title(org.files:get(path)))
  end)

  it('a file change notification alone never acknowledges an external edit', function()
    local path = fixture()
    vim.cmd.edit(path)
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { '* Unsaved' })
    write_at(path, '* Theirs\n', 1700000010.5)
    vim.api.nvim_exec_autocmds('FileChangedShellPost', { buffer = 0 })
    H.eq('Unsaved', title(org.files:get(path)))
    H.eq(true, Disk.stale(0))
    local saved, errors = Disk.save_all()
    H.eq(0, saved)
    H.eq(1, #errors)
    H.eq('* Theirs\n', H.read(path))
    H.eq('* Unsaved', vim.api.nvim_get_current_line())
  end)
end)

describe('concurrent edits', function()
  for _, loaded in ipairs({ false, true }) do
    it('rejects an external replacement during ' .. (loaded and 'a current' or 'a temporary') .. ' edit', function()
      local path, file = fixture()
      if loaded then
        vim.cmd.edit(path)
      end
      local win = vim.api.nvim_get_current_win()
      local ok, err = pcall(function()
        file:update_sync(function()
          vim.api.nvim_buf_set_lines(0, 0, -1, false, { '* Mine' })
          write_at(path .. '.new', '* Other\n', 1700000000.5)
          assert(vim.uv.fs_rename(path .. '.new', path))
        end)
      end)
      H.ok(not ok and tostring(err):find('changed on disk', 1, true), tostring(err))
      H.eq('* Other\n', H.read(path))
      H.eq(win, vim.api.nvim_get_current_win())
      H.eq(loaded and 1 or 0, vim.fn.bufloaded(path))
      H.eq('Other', title(file:reload_sync()))
    end)
  end

  it('refuses a stale refile plan before touching either file', function()
    local path, target = fixture()
    local source = H.tmp_org('* Move\n')
    vim.cmd.edit(source)
    local opts = {
      source_headline = org.files:get_closest_headline({ 1, 0 }),
      destination_file = target,
      destination_headline = target:get_headlines()[1],
    }
    write_at(path, '* Other\n', 1700000020.5)
    local ok = pcall(function()
      org.capture:_refile_from_org_file(opts):wait()
    end)
    H.eq(false, ok)
    H.eq('* Move', vim.api.nvim_get_current_line())
    H.eq('* Other\n', H.read(path))
  end)

  it('keeps a change made while the clock prompt is open', function()
    local resolve = require('orgmode.clock.resolve')
    local path = H.tmp_org('* Work\nCLOCK: [2031-05-06 Tue 10:00]\n')
    local ask = resolve._ask
    resolve._ask = function()
      H.write(path, '* Elsewhere\n')
      return 'c'
    end
    local ok = pcall(resolve.resolve, { path })
    resolve._ask = ask
    H.eq('* Elsewhere\n', H.read(path))
    H.eq(false, ok)
  end)
end)

describe('recovery and concurrent access', function()
  it('retries when the file changes before an async read completes', function()
    local path = fixture()
    local utils = require('orgmode.utils')
    local read = utils.readfile
    local reads = 0
    utils.readfile = function(name, opts)
      if name ~= path then
        return read(name, opts)
      end
      reads = reads + 1
      return read(path, opts):next(function(lines)
        if reads == 1 then
          write_at(path, '* Newer\n', 1700000010.5)
        end
        return lines
      end)
    end
    local ok, file = pcall(function()
      return File.load(path):wait()
    end)
    utils.readfile = read
    H.ok(ok, tostring(file))
    H.eq('Newer', title(file))
    H.eq(false, file:is_modified())
  end)

  it('does not mark a failed buffer reload as current', function()
    local path = fixture()
    vim.cmd.edit(path)
    write_at(path, '* Newer\n', 1700000010.5)
    vim.api.nvim_create_autocmd('BufReadPost', { buffer = 0, once = true, command = 'throw "read failed"' })
    local ok, reason = Disk.guard(0)
    H.eq(nil, ok)
    H.ok(reason:find('read failed', 1, true), reason)
    H.eq(true, Disk.stale(0))
    H.eq(nil, (Disk.guard(0)))
    H.eq('* Newer', vim.api.nvim_get_current_line())
    H.eq(false, Disk.stale(0))
  end)

  it('rejects a stale calendar plan while preserving unsaved edits', function()
    local path = fixture()
    vim.cmd.edit(path)
    vim.api.nvim_buf_set_lines(0, -1, -1, false, { 'mine' })
    local ok, err = require('orgmode.gcal.fetch').apply(
      path,
      { { from = 1, count = 1, lines = { '* New' } } },
      { '* First' }
    )
    H.eq(nil, ok)
    H.ok(err:find('changed in the editor', 1, true), err)
    H.eq({ '* First', 'mine' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    H.eq('* First\n', H.read(path))
  end)

  it('does not save earlier edits when resolving a clock', function()
    local resolve = require('orgmode.clock.resolve')
    local text = '* Work\nCLOCK: [2031-05-06 Tue 10:00]\n'
    local path = H.tmp_org(text)
    vim.cmd.edit(path)
    vim.api.nvim_buf_set_lines(0, -1, -1, false, { 'my note' })
    local ask = resolve._ask
    resolve._ask = function()
      return 'c'
    end
    local ok, err = pcall(resolve.resolve, { path })
    resolve._ask = ask
    H.ok(ok, tostring(err))
    H.eq({ '* Work', 'my note' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    H.eq(true, vim.bo.modified)
    H.eq(text, H.read(path))
  end)

  for _, current in ipairs({ true, false }) do
    it('keeps later typing unsaved during a pending ' .. (current and 'current' or 'temporary') .. ' edit', function()
      local path, file = fixture()
      if current then
        vim.cmd.edit(path)
      end
      local buf, finish
      local result = file:update(function()
        buf = vim.api.nvim_get_current_buf()
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, { '* Action' })
        return require('orgmode.utils.promise').new(function(resolve)
          finish = resolve
        end)
      end)
      vim.api.nvim_buf_set_lines(buf, -1, -1, false, { 'later typing' })
      finish()
      local ok = pcall(result.wait, result)
      H.eq(false, ok)
      H.eq('* First\n', H.read(path))
      H.eq(true, vim.bo[buf].modified)
      H.eq({ '* Action', 'later typing' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    end)
  end

  it('recovers after a failed agenda load without serving a partial result', function()
    local path = fixture()
    local files = require('orgmode.files'):new({ paths = { path } })
    local load = files.load_file
    files.load_file = function()
      return require('orgmode.utils.promise').reject('read failed')
    end
    local ok, err = pcall(files.load_sync, files)
    H.ok(not ok and tostring(err):find('read failed', 1, true), tostring(err))
    files.load_file = load
    H.eq(nil, files.load_state)
    H.eq('First', title(files:all()[1]))
  end)
end)

describe('cross-file transfers', function()
  for _, archive in ipairs({ false, true }) do
    it('retains the source changed on disk while ' .. (archive and 'archiving' or 'refiling'), function()
      local path = fixture()
      vim.cmd.edit(path)
      local target = archive and path .. '_archive' or H.tmp_org('* Old\n')
      vim.api.nvim_create_autocmd('BufWritePost', {
        pattern = target,
        once = true,
        callback = function()
          write_at(path, '* Other\n', 1700000010.5)
        end,
      })
      local headline = org.files:get_closest_headline({ 1, 0 })
      local ok, err = pcall(function()
        if archive then
          org.capture:refile_file_headline_to_archive(headline):wait()
        else
          org.capture
            :_refile_from_org_file({ source_headline = headline, destination_file = org.files:get(target) })
            :wait()
        end
      end)
      H.ok(not ok and tostring(err):find('Saved a copy', 1, true), tostring(err))
      H.eq('* Other\n', H.read(path))
      H.ok(H.read(target):find('* First', 1, true))
      H.eq(false, vim.bo.modified)
    end)
  end
end)

describe('last write check', function()
  it('refuses a replacement made by another save hook', function()
    local path, file = fixture()
    vim.cmd.edit(path)
    vim.api.nvim_create_autocmd('BufWritePre', {
      buffer = 0,
      once = true,
      callback = function()
        write_at(path .. '.new', '* Other\n', 1700000000.5)
        assert(vim.uv.fs_rename(path .. '.new', path))
      end,
    })
    local ok, err = pcall(function()
      file:update_sync(function()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { '* Local' })
      end)
    end)
    H.ok(not ok and tostring(err):find('changed on disk', 1, true), tostring(err))
    H.eq('* Other\n', H.read(path))
    H.eq('Other', title(file:reload_sync()))
  end)
end)
