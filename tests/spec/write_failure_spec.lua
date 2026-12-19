local H = require('helpers')
local org = require('orgmode')
local config = require('orgmode.config')
local crypt = require('orgmode.org.crypt')

local function source()
  vim.cmd('silent! %bwipeout!')
  local path = H.tmp_org('* Move me\n* Keep me\n')
  vim.cmd.edit(path)
  return path, org.files:get_closest_headline({ 1, 0 })
end

local function refuse(path)
  vim.api.nvim_create_autocmd('BufWritePre', {
    pattern = path,
    once = true,
    command = 'throw "destination write refused"',
  })
end

local function failed_move(headline, destination)
  local buf = vim.api.nvim_get_current_buf()
  local ok, err = pcall(function()
    org.capture
      :_refile_from_org_file({
        source_headline = headline,
        destination_file = org.files:get(destination),
      })
      :wait()
  end)
  H.eq(false, ok, tostring(err))
  H.eq(buf, vim.api.nvim_get_current_buf())
  H.eq('* Move me', vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1])
  H.eq('* Existing\n', H.read(destination))
end

describe('failed writes', function()
  it('keeps the source when a temporary destination is read-only', function()
    local _, headline = source()
    local path = H.tmp_org('* Existing\n')
    vim.api.nvim_create_autocmd('BufReadPost', {
      pattern = path,
      once = true,
      callback = function(ev)
        vim.bo[ev.buf].readonly = true
      end,
    })
    failed_move(headline, path)
    H.eq(0, vim.fn.bufloaded(path))
  end)

  it('rolls back a failed refile to an open destination', function()
    local _, headline = source()
    local path = H.tmp_org('* Existing\n')
    local buf = vim.fn.bufadd(path)
    vim.fn.bufload(buf)
    refuse(path)
    failed_move(headline, path)
    H.eq({ '* Existing' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    H.eq(false, vim.bo[buf].modified)
  end)

  it('leaves unrelated unsaved destination edits alone', function()
    local _, headline = source()
    local path = H.tmp_org('* Existing\n')
    local buf = vim.fn.bufadd(path)
    vim.fn.bufload(buf)
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, { 'unsaved' })
    failed_move(headline, path)
    H.eq({ '* Existing', 'unsaved' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  end)

  for _, suffix in ipairs({ '::', '::* Saved', '::datetree/' }) do
    it('keeps the source when archiving fails at ' .. suffix, function()
      local path, headline = source()
      local target = path .. '_archive'
      H.write(target, '* Existing\n')
      refuse(target)
      local saved = config.org_archive_location
      config.org_archive_location = '%s_archive' .. suffix
      local ok = pcall(function()
        org.capture:refile_file_headline_to_archive(headline):wait()
      end)
      config.org_archive_location = saved
      H.eq(false, ok)
      H.eq('* Move me', vim.api.nvim_buf_get_lines(0, 0, 1, false)[1])
      H.eq('* Existing\n', H.read(target))
    end)
  end
end)

describe('encryption on save', function()
  for _, cmd in ipairs({ 'write', 'silent! write' }) do
    for _, key in ipairs({ 'missing', '' }) do
      it('blocks ' .. cmd .. (key == '' and ' on cancellation' or ' on GPG failure'), function()
        local path = source()
        vim.api.nvim_buf_set_lines(0, 0, -1, false, { '* Private :crypt:', 'secret' })
        local enabled, old_key = config.org_crypt_use_before_save, config.org_crypt_key
        local gpg, ask, notify = crypt._gpg, crypt._passphrase, vim.notify
        config.org_crypt_use_before_save, config.org_crypt_key = true, key
        crypt._gpg = function()
          return nil, 'missing key'
        end
        crypt._passphrase = function()
          return nil
        end
        vim.notify = function() end
        local ok, err = pcall(vim.cmd, cmd)
        config.org_crypt_use_before_save, config.org_crypt_key = enabled, old_key
        crypt._gpg, crypt._passphrase, vim.notify = gpg, ask, notify
        H.eq('* Move me\n* Keep me\n', H.read(path))
        H.eq(true, vim.bo.modified)
        H.ok(not ok and tostring(err):find(key == '' and 'no passphrase' or 'missing key', 1, true), tostring(err))
      end)
    end
  end
end)

describe('capture recovery', function()
  local function capture(target, whole_file)
    source()
    local session = require('orgmode.capture'):new({ files = org.files })
    session:open_template(require('orgmode.capture.template'):new({
      template = '* Draft\n%?',
      target = target,
      whole_file = whole_file,
    }))
    H.ok(vim.wait(1000, function()
      return vim.b.org_capture == true
    end))
    vim.cmd.stopinsert()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { '* Draft', 'body' })
    return session
  end

  it('keeps the capture open when finalizing fails and lets the user retry', function()
    local path = H.tmp_org('* Existing\n')
    local session = capture(path)
    refuse(path)
    local ok = pcall(session.refile, session)
    H.eq(false, ok)
    H.eq(true, vim.b.org_capture)
    H.eq({ '* Draft', 'body' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    H.eq('* Existing\n', H.read(path))
    session:refile()
    H.eq('* Existing\n* Draft\nbody\n', H.read(path))
  end)

  for _, whole_file in ipairs({ false, true }) do
    it('reopens after a failed close of a ' .. (whole_file and 'whole file' or 'temporary capture'), function()
      local path = whole_file and (vim.fn.tempname() .. '.org') or H.tmp_org('* Existing\n')
      local session = capture(path, whole_file)
      if whole_file then
        vim.bo.readonly = true
      else
        refuse(path)
      end
      local confirm = vim.fn.confirm
      vim.fn.confirm = function()
        return 1
      end
      local ok, err = pcall(vim.cmd, 'quit!')
      vim.fn.confirm = confirm
      H.ok(ok, err)
      H.ok(vim.wait(1000, function()
        return vim.b.org_capture == true
      end))
      H.eq({ '* Draft', 'body' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
      H.eq(true, vim.bo.modified)
      if whole_file then
        H.eq(0, vim.fn.filereadable(path))
      else
        H.eq('* Existing\n', H.read(path))
      end
      session:kill(true)
    end)
  end
end)

describe('writes with encryption enabled', function()
  local function with_encryption(action)
    local enabled, key, gpg = config.org_crypt_use_before_save, config.org_crypt_key, crypt._gpg
    config.org_crypt_use_before_save, config.org_crypt_key = true, 'test'
    crypt._gpg = function()
      return nil, 'missing key'
    end
    local ok, err = pcall(action)
    config.org_crypt_use_before_save, config.org_crypt_key, crypt._gpg = enabled, key, gpg
    H.ok(not ok and err, 'expected the write to be refused')
    return tostring(err)
  end

  it('leaves the original entry in place when an archive cannot be encrypted', function()
    local path = source()
    local target = path .. '_archive'
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { '* Private :crypt:', 'secret' })
    local err = with_encryption(function()
      org.capture:refile_file_headline_to_archive(org.files:get_closest_headline({ 1, 0 })):wait()
    end)
    H.ok(err:find('missing key', 1, true), err)
    H.eq(0, vim.fn.filereadable(target))
    H.eq({ '* Private :crypt:', 'secret' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
  end)

  it('refuses plaintext appended to an already encrypted entry', function()
    local path = source()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, {
      '* Private :crypt:',
      '-----BEGIN PGP MESSAGE-----',
      'abc',
      '-----END PGP MESSAGE-----',
      'secret',
    })
    local err = with_encryption(function()
      vim.cmd.write()
    end)
    H.ok(err:find('text follows', 1, true), err)
    H.eq('* Move me\n* Keep me\n', H.read(path))
  end)
end)
