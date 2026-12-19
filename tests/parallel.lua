-- Run the spec files side by side: one headless Neovim per file, several
-- at a time. Usage: nvim --headless -u NONE -l tests/parallel.lua
--
--   ORGPLUS_JOBS  how many at a time (default: the number of processors)
--   ORGPLUS_SPEC  only these files (names separated by commas)
--   ORGPLUS_TEST  only tests whose full name matches this Lua pattern
--   ORGPLUS_STRICT=1 rejects pending tests and specs without tests
--   ORGPLUS_XDG   where the processes keep their state (default .xdg-test)
--
-- Each process has state, cache and data directories of its own, so two
-- tests never write the same file. The output ends with the same lines as
-- tests/run.lua: the failures, then "N passed, M failed, P pending".
local uv = vim.uv
local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
local xdg = (vim.env.ORGPLUS_XDG and vim.env.ORGPLUS_XDG ~= '') and vim.env.ORGPLUS_XDG or (root .. '/.xdg-test')
local jobs = tonumber(vim.env.ORGPLUS_JOBS) or uv.available_parallelism()
local out = function(text)
  io.stdout:write(text .. '\n')
end

local specs = vim.fn.sort(vim.fn.glob(root .. '/tests/spec/*_spec.lua', false, true))
if vim.env.ORGPLUS_SPEC and vim.env.ORGPLUS_SPEC ~= '' then
  local wanted = {}
  for name in vim.env.ORGPLUS_SPEC:gmatch('[^,]+') do
    wanted[vim.fn.fnamemodify(name, ':t')] = true
  end
  specs = vim.tbl_filter(function(spec)
    return wanted[vim.fn.fnamemodify(spec, ':t')] == true
  end, specs)
  if #specs ~= vim.tbl_count(wanted) then
    for _, spec in ipairs(specs) do
      wanted[vim.fn.fnamemodify(spec, ':t')] = nil
    end
    error('Unknown spec: ' .. table.concat(vim.tbl_keys(wanted), ', '))
  end
end
if #specs == 0 then
  out('No spec file matches')
  os.exit(1)
end
jobs = math.max(1, math.min(jobs, #specs))

-- Build once before spawning isolated workers. Only the parser is shared.
dofile(root .. '/tests/prepare_parser.lua')

local totals = { pass = 0, fail = 0, pending = 0 }
local strict = vim.env.ORGPLUS_STRICT == '1'
local failures, timings = {}, {}
local next_spec, running, finished = 1, 0, 0

local function start(slot)
  local spec = specs[next_spec]
  if not spec then
    return
  end
  next_spec = next_spec + 1
  running = running + 1
  local name = vim.fn.fnamemodify(spec, ':t')
  local home = ('%s/parallel/%d'):format(xdg, slot)
  local began = uv.hrtime()
  vim.system({ vim.v.progpath, '--headless', '-u', root .. '/tests/init.lua', '-c', 'luafile tests/run.lua' }, {
    cwd = root,
    text = true,
    env = {
      ORGPLUS_SPEC = name,
      XDG_CONFIG_HOME = home .. '/config',
      XDG_DATA_HOME = home .. '/data',
      XDG_STATE_HOME = home .. '/state',
      XDG_CACHE_HOME = home .. '/cache',
    },
  }, function(result)
    local seconds = (uv.hrtime() - began) / 1e9
    local text = result.stdout or ''
    local pass, fail, pending = text:match('(%d+) passed, (%d+) failed, (%d+) pending%s*$')
    if pass and (tonumber(fail) > 0 or (result.code == 0 and result.signal == 0)) then
      totals.pass = totals.pass + tonumber(pass)
      totals.fail = totals.fail + tonumber(fail)
      totals.pending = totals.pending + tonumber(pending)
      if strict and tonumber(pass) + tonumber(fail) + tonumber(pending) == 0 then
        table.insert(failures, 'FAILED: ' .. name .. ' ran no tests')
      end
      if tonumber(pending) > 0 then
        for line in text:gmatch('\n  (pending [^\n]+)') do
          out(name .. ': ' .. line)
        end
      end
      -- the failures of the file: what stands between the list of tests
      -- and the line of totals
      local report = text:match('\n\n(FAILED: .-)\n%d+ passed, %d+ failed, %d+ pending%s*$')
      if report then
        table.insert(failures, vim.trim(report))
      end
    else
      -- A crash on exit can occur even after the summary was printed.
      totals.fail = totals.fail + 1
      table.insert(
        failures,
        ('FAILED: %s\ninvalid test exit (code %s, signal %s)\n%s\n%s'):format(
          name,
          result.code,
          result.signal,
          text:sub(-2000),
          (result.stderr or ''):sub(-2000)
        )
      )
    end
    table.insert(timings, { name = name, seconds = seconds })
    finished = finished + 1
    running = running - 1
    vim.schedule(function()
      out(('%-36s %5s passed %3s failed %7.1fs'):format(name, pass or '?', fail or '?', seconds))
      start(slot)
    end)
  end)
end

local began = uv.hrtime()
for slot = 1, jobs do
  start(slot)
end
local complete = vim.wait(2 ^ 30, function()
  return finished == #specs
end, 50)
assert(complete, 'Interrupted before all test workers finished')
-- let the last line be written
vim.wait(100, function()
  return false
end, 10)

table.sort(timings, function(a, b)
  return a.seconds > b.seconds
end)
out('')
out(('%d files in %.0f seconds, %d at a time. Slowest:'):format(#specs, (uv.hrtime() - began) / 1e9, jobs))
for index = 1, math.min(5, #timings) do
  out(('  %-36s %6.1fs'):format(timings[index].name, timings[index].seconds))
end
out('')
for _, failure in ipairs(failures) do
  out(failure)
  out('')
end
out(('%d passed, %d failed, %d pending'):format(totals.pass, totals.fail, totals.pending))
if strict and totals.pending > 0 then
  out('Strict mode requires all tests to run')
  os.exit(1)
end
os.exit((totals.fail > 0 or #failures > 0) and 1 or 0)
