-- SPDX-License-Identifier: GPL-3.0-or-later
-- Each case gets an empty package, no inherited parser, and private data.
-- The one binary reused by these cases was loaded by the test harness.
local H = require('helpers')
local prelude = [[
local package_dir = vim.env.HOME .. '/read only plugin'
local binary = vim.env.TEST_LIBRARY
local function copy(path)
  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  assert(vim.uv.fs_copyfile(binary, path))
end
vim.fn.mkdir(package_dir, 'p')
for _, name in ipairs({ 'lua', 'queries', 'doc', 'ftplugin' }) do
  assert(vim.uv.fs_symlink(vim.fn.getcwd() .. '/' .. name, package_dir .. '/' .. name, { dir = true }))
end
vim.opt.rtp:prepend(package_dir)
local plus = require('orgplus')
local parser = require('orgplus.parser')
local managed = parser.get_parser_path()
local legacy = package_dir .. '/parser/org.so'
local lock = package_dir .. '/.org-ts-lock.json'
local function fails(pattern, fn)
  local ok, err = pcall(fn)
  assert(not ok and tostring(err):find(pattern, 1, true), tostring(err))
end
local function health()
  vim.cmd('checkhealth orgplus')
  assert(vim.wait(2000, function()
    return vim.api.nvim_buf_line_count(0) > 4
  end))
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  assert(not text:find('Failed to run healthcheck', 1, true), text)
  return text
end
local function offline()
  vim.system = function()
    error('unexpected external command')
  end
end
]]

local function fresh(name, code)
  it(name, function()
    local home = vim.fn.tempname()
    vim.fn.mkdir(home, 'p')
    local child = vim.system({ vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', '-' }, {
      cwd = vim.g.orgplus_root,
      env = {
        HOME = home,
        TEST_LIBRARY = assert(require('orgplus.parser').status().path),
        NVIM_LOG_FILE = home .. '/nvim.log',
        XDG_CONFIG_HOME = home .. '/config',
        XDG_DATA_HOME = home .. '/data',
        XDG_CACHE_HOME = home .. '/cache',
        XDG_STATE_HOME = home .. '/state',
      },
      text = true,
      stdin = prelude .. code .. "\nprint('case complete')",
    })
    local result = child:wait(10000)
    vim.fn.delete(home, 'rf')
    H.ok(result.code == 0 and result.stdout:find('case complete', 1, true), result.stdout .. result.stderr)
  end)
end

describe('portable installation', function()
  fresh(
    'invalid options are rejected before the installer runs',
    [[
    offline()
    for _, case in ipairs({
      { { parser = false }, 'orgplus.parser' },
      { { parser = { auto_install = 'no' } }, 'parser.auto_install' },
      { { parser = { path = '' } }, 'parser.path' },
      { { parser = { source = true } }, 'parser.source' },
      { { parser = { path = 'lib', source = 'src' } }, 'mutually exclusive' },
      { { zoneinfo_dir = false }, 'zoneinfo_dir' },
    }) do
      fails(case[2], function()
        plus.setup(case[1])
      end)
    end
    assert(not package.loaded.orgmode and not vim.uv.fs_stat(managed))
  ]]
  )

  fresh(
    'a build must pass the real parser probe before publication',
    [[
    local system, valid = vim.system, false
    -- A simultaneous startup wins mkdir between our directory checks.
    local mkdir, raced = vim.uv.fs_mkdir, false
    vim.uv.fs_mkdir = function(path, mode)
      if not raced and path == vim.fs.dirname(managed) then
        raced = true
        vim.fn.mkdir(path, 'p')
      end
      return mkdir(path, mode)
    end
    parser.compilers = { 'git' }
    vim.system = function(cmd, opts)
      if cmd[1] == vim.v.progpath then
        return system(cmd, opts)
      end
      if cmd[2] == '-o' then
        local path = opts.cwd .. '/org.so'
        if valid then
          copy(path)
        else
          vim.fn.writefile({ 'bad library' }, path)
        end
      end
      return {
        wait = function()
          return { code = 0, signal = 0 }
        end,
      }
    end
    fails('Testing tree-sitter-org failed', plus.setup)
    assert(raced)
    assert(not vim.uv.fs_stat(managed))
    valid = true
    plus.setup()
    assert(parser.status().kind == 'managed')
    assert(vim.treesitter.get_string_parser('* Hello\n', 'org'):parse()[1])
    assert(not vim.uv.fs_stat(lock) and not vim.uv.fs_stat(legacy))
  ]]
  )

  fresh(
    'setup blocks the other orgmode plugin before requiring any of its code',
    [[
    local other = vim.env.HOME .. '/second'
    vim.fn.mkdir(other .. '/lua/orgmode', 'p')
    vim.fn.writefile({ "error('wrong module')" }, other .. '/lua/orgmode/init.lua')
    vim.opt.rtp:prepend(other)
    fails('Conflicting orgmode module', plus.setup)
    assert(not package.loaded.orgmode)
    assert(health():find(other, 1, true))
  ]]
  )

  fresh(
    'older Neovim versions get an actionable error before initialization',
    [[
    local has = vim.fn.has
    vim.fn.has = function(feature)
      if feature == 'nvim-0.13' then
        return 0
      end
      return has(feature)
    end
    fails('requires Neovim 0.13', plus.setup)
    assert(not package.loaded.orgmode)
  ]]
  )

  fresh(
    'disabled installation makes no network calls and leaves setup retryable',
    [[
    offline()
    fails('install_parser()', function()
      plus.setup({ parser = { auto_install = false } })
    end)
    assert(not require('orgmode').is_setup_called())
    assert(not vim.uv.fs_stat(managed))
    copy(managed)
    plus.setup({ parser = { auto_install = false } })
    assert(parser.status().kind == 'managed')
    assert(not vim.uv.fs_stat(legacy) and not vim.uv.fs_stat(lock))
  ]]
  )

  fresh(
    'an explicit binary wins over the cache and never invokes a compiler',
    [[
    offline()
    local custom = vim.env.HOME .. '/offline parser/org.so'
    copy(custom)
    vim.fn.mkdir(vim.fs.dirname(managed), 'p')
    vim.fn.writefile({ 'broken' }, managed)
    plus.setup({ parser = { path = custom }, zoneinfo_dir = '~/tzdata' })
    assert(parser.status().path == custom)
    assert(require('orgmode.objects.tz').zoneinfo_dir == vim.env.HOME .. '/tzdata')
    fails('managed externally', plus.install_parser)
    assert(vim.fn.readfile(managed)[1] == 'broken')
  ]]
  )

  fresh(
    'a missing explicit library never falls back to an unrelated parser',
    [[
    offline()
    copy(managed)
    fails('missing.so', function()
      plus.setup({ parser = { path = '~/missing.so' } })
    end)
    assert(not require('orgmode').is_setup_called())
  ]]
  )

  fresh(
    'the old checkout parser is reused only with its matching version',
    [[
    offline()
    copy(legacy)
    assert(not parser.status().kind and not vim.uv.fs_stat(lock))
    for _, data in ipairs({ 'not json', '{}', '{"version":"1.3.4"}' }) do
      vim.fn.writefile({ data }, lock)
      assert(not parser.status().kind)
      assert(vim.fn.readfile(lock)[1] == data)
    end
    vim.fn.writefile({ vim.json.encode({ version = parser.version }) }, lock)
    plus.setup()
    assert(parser.status().kind == 'legacy')
  ]]
  )

  fresh(
    'external runtime parsers work offline and duplicates are visible in health',
    [[
    for _, dir in ipairs({ 'one', 'two' }) do
      local rtp = vim.env.HOME .. '/' .. dir
      copy(rtp .. '/parser/org.so')
      vim.opt.rtp:prepend(rtp)
    end
    plus.setup({ parser = { auto_install = false }, agenda_files = {} })
    assert(parser.status().kind == 'external')
    local report = health()
    assert(report:find('orgplus ' .. plus.version, 1, true), report)
    assert(report:find('Multiple Org parsers', 1, true), report)
    assert(report:find('Empty agenda file list', 1, true), report)
    assert(report:find('Google Calendar disabled', 1, true), report)
    assert(not vim.uv.fs_stat(managed))
  ]]
  )

  fresh(
    'health reports missing dependencies without installing or creating notes',
    [[
    parser.compilers = {}
    local report = health()
    assert(report:find('No usable Org parser', 1, true), report)
    assert(not vim._ts_has_language('org'))
    assert(not vim.uv.fs_stat(managed))
    assert(not vim.uv.fs_stat(vim.env.HOME .. '/org'))
    fails('No C compiler', plus.setup)
  ]]
  )

  fresh(
    'a failed build keeps the last good binary and removes only its own worktree',
    [[
    copy(managed)
    local original = vim.uv.fs_stat(managed)
    local neighbor = vim.fs.dirname(managed) .. '/.build-sibling'
    vim.fn.mkdir(neighbor)
    local seen, work = {}, nil
    parser.compilers = { vim.v.progpath }
    vim.system = function(cmd, opts)
      assert(opts.cwd ~= neighbor)
      work = opts.cwd
      table.insert(seen, table.concat(cmd, ' '))
      return {
        wait = function()
          return { code = cmd[1] == 'git' and 0 or 1, signal = 0, stderr = 'compiler failed', stdout = '' }
        end,
      }
    end
    fails('compiler failed', plus.install_parser)
    assert(seen[2]:find(parser.revision, 1, true) and seen[3]:find(parser.revision, 1, true))
    assert(not vim.uv.fs_stat(work))
    assert(vim.uv.fs_stat(neighbor))
    assert(vim.uv.fs_stat(managed).ino == original.ino)
    plus.setup()
  ]]
  )
end)
