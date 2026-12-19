-- Tiny test runner: describe/it/pending + assertions, run inside headless nvim.
-- Usage: nvim --headless -u tests/init.lua -c "luafile tests/run.lua"
-- Optional filter: ORGPLUS_TEST=<lua pattern matched against the full test name>
local root = vim.g.orgplus_root
local out = function(s)
  io.stdout:write(s .. '\n')
end

local results = { pass = 0, fail = 0, pending = 0, failures = {} }
local stack = {}
local filter = vim.env.ORGPLUS_TEST
local current_test

function _G.describe(name, fn)
  table.insert(stack, name)
  fn()
  table.remove(stack)
end

local function full_name(name)
  if #stack == 0 then
    return name
  end
  return table.concat(stack, ' > ') .. ' > ' .. name
end

function _G.it(name, fn)
  local full = full_name(name)
  if filter and not full:find(filter) then
    return
  end
  current_test = full
  local before = results.pending
  local ok, err = xpcall(fn, function(e)
    -- Assertion failures carry their own location; only unexpected errors get a traceback.
    return type(e) == 'string' and e:find('_spec.lua:%d+:') and e or debug.traceback(tostring(e), 2)
  end)
  current_test = nil
  if ok and results.pending > before then
    return
  elseif ok then
    results.pass = results.pass + 1
    out('  ok      ' .. full)
  else
    results.fail = results.fail + 1
    table.insert(results.failures, { name = full, err = err })
    out('  FAIL    ' .. full)
  end
end

--- Inside a test, pending(reason) skips just that test. At suite level
--- pending(name, reason, fn) reports an unexpected pass as a failure.
function _G.pending(name, reason, fn)
  local full = current_test or full_name(name)
  if current_test then
    reason = name
  end
  if filter and not full:find(filter) then
    return
  end
  local ok = fn and pcall(fn)
  if fn and ok then
    results.fail = results.fail + 1
    table.insert(results.failures, { name = full, err = 'pending test now passes; promote it to `it`' })
    out('  FAIL    ' .. full .. ' (unexpected pass)')
  else
    results.pending = results.pending + 1
    out('  pending ' .. full .. (reason and (' -- ' .. reason) or ''))
  end
end

local specs = vim.fn.sort(vim.fn.glob(root .. '/tests/spec/*_spec.lua', false, true))
-- ORGPLUS_SPEC=<file names, separated by commas>: only those files (this is
-- how tests/parallel.lua gives each of its processes one file).
if vim.env.ORGPLUS_SPEC and vim.env.ORGPLUS_SPEC ~= '' then
  local wanted = {}
  for name in vim.env.ORGPLUS_SPEC:gmatch('[^,]+') do
    wanted[vim.fn.fnamemodify(name, ':t')] = true
  end
  specs = vim.tbl_filter(function(spec)
    return wanted[vim.fn.fnamemodify(spec, ':t')] == true
  end, specs)
end
for _, spec in ipairs(specs) do
  out(vim.fn.fnamemodify(spec, ':t'))
  local chunk, err = loadfile(spec)
  if not chunk then
    results.fail = results.fail + 1
    table.insert(results.failures, { name = spec, err = err })
  else
    local ok, e = xpcall(chunk, debug.traceback)
    if not ok then
      results.fail = results.fail + 1
      table.insert(results.failures, { name = spec, err = e })
    end
  end
end

out('')
for _, f in ipairs(results.failures) do
  out('FAILED: ' .. f.name)
  out(f.err)
  out('')
end
out(('%d passed, %d failed, %d pending'):format(results.pass, results.fail, results.pending))
vim.cmd(results.fail > 0 and 'cquit 1' or 'qall!')
