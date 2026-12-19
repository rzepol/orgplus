-- SPDX-License-Identifier: GPL-3.0-or-later
-- Each run sees only the synthetic spec, never the real suite or its parser.
local H = require('helpers')
local root = vim.fn.tempname()
vim.fn.mkdir(root .. '/tests/spec', 'p')
for _, script in ipairs({ 'parallel.lua', 'run.lua' }) do
  assert(vim.uv.fs_copyfile(H.root .. '/tests/' .. script, root .. '/tests/' .. script))
end
H.write(root .. '/tests/prepare_parser.lua', '')
H.write(root .. '/tests/init.lua', 'vim.g.orgplus_root = vim.fn.getcwd()')

local function run(source, strict, specs)
  H.write(root .. '/tests/spec/sample_spec.lua', source)
  local result = vim
    .system({ vim.v.progpath, '--headless', '-u', 'NONE', '-l', 'tests/parallel.lua' }, {
      cwd = root,
      env = {
        ORGPLUS_XDG = root .. '/xdg',
        ORGPLUS_TEST = '',
        ORGPLUS_SPEC = specs or 'sample_spec.lua',
        ORGPLUS_STRICT = strict and '1' or '0',
      },
      text = true,
    })
    :wait(10000)
  H.eq(0, result.signal)
  return result.code, result.stdout .. result.stderr
end

describe('test runner', function()
  local skipped = [[
    it('available', function() end)
    it('optional', function() return pending('needs a tool') end)
  ]]

  it('reports a skipped test once and identifies the missing dependency', function()
    local code, output = run(skipped)
    H.eq(0, code, output)
    H.ok(output:find('1 passed, 0 failed, 1 pending', 1, true), output)
    H.ok(output:find('optional -- needs a tool', 1, true), output)
  end)

  it('rejects a skipped test in strict mode', function()
    local code, output = run(skipped, true)
    H.eq(1, code, output)
    H.ok(output:find('Strict mode', 1, true), output)
  end)

  it('rejects an empty spec in strict mode', function()
    local code, output = run('', true)
    H.eq(1, code, output)
    H.ok(output:find('sample_spec.lua ran no tests', 1, true), output)
  end)

  it('rejects missing specs even when another name matched', function()
    local code, output = run('', false, 'sample_spec.lua,missing_spec.lua')
    H.ok(code ~= 0 and output:find('Unknown spec: missing_spec.lua', 1, true), output)
  end)

  it('does not accept a passing summary from a failed worker', function()
    local code, output = run([[io.stdout:write('1 passed, 0 failed, 0 pending\n'); os.exit(42)]])
    H.eq(1, code, output)
    H.ok(output:find('code 42', 1, true), output)
  end)
end)
