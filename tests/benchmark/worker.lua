-- Run via tests/benchmark/run.lua. Any assertion or asynchronous error fails the sample.
local dir = assert(vim.env.ORGPLUS_DOCS)
local files, headings = tonumber(vim.env.ORGPLUS_FILES), tonumber(vim.env.ORGPLUS_HEADINGS)
local result = { samples = {} }
local phase
local profiler = vim.env.ORGPLUS_PROFILE == '1' and require('jit.profile')

local function measure(label, fn)
  phase = label
  local before = vim.uv.hrtime()
  fn()
  result[label] = (vim.uv.hrtime() - before) / 1e6
  phase = nil
end

local function run()
  vim.opt.rtp:prepend(vim.fn.getcwd())
  vim.cmd('filetype plugin indent on')
  vim.o.columns = 160
  if profiler then
    profiler.start('fi1', function(thread, n)
      if phase then
        local stack = profiler.dumpstack(thread, 'pFZ;', 20)
        local name = stack:match('lua/orgmode/([^;]+)') or stack:match('lua/(orgplus/[^;]+)') or '(other)'
        local counts = result.samples[phase] or {}
        counts[name] = (counts[name] or 0) + n
        result.samples[phase] = counts
      end
    end)
  end
  -- Run the normal annotation callback explicitly. Its 150 ms timer would
  -- otherwise fire in the middle of unrelated phases on a slower machine.
  measure('setup', function()
    require('orgplus').setup({
      org_dir = dir, preset = 'extended', annotate = false, parser = { path = vim.env.ORGPLUS_TEST_PARSER },
    })
  end)
  measure('open', function()
    vim.cmd.edit(vim.fn.fnameescape(dir .. '/1.org'))
    vim.cmd.redraw()
  end)
  assert(vim.bo.filetype == 'org' and vim.b.did_ftplugin, 'Org filetype plugin did not run')
  local org = require('orgmode')
  local source = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_get_current_buf()
  measure('load', function()
    org.files:load():wait(120000, 1)
  end)
  assert(#org.files:all() == files, 'Incomplete collection')
  local zones = require('orgmode.ui.zone_times')
  local function annotate(label)
    measure(label, function()
      zones.refresh(buf)
    end)
    local marks = vim.api.nvim_buf_get_extmarks(buf, zones.namespace, 0, -1, {})
    assert(#marks == headings / 10, 'Missing zoned meetings')
  end
  annotate('zones')

  local start = require('orgmode.objects.date').from_string('2030-03-04')
  measure('week', function()
    org.agenda:agenda({ span = 'week', from = start }):wait(120000, 1)
    vim.cmd.redraw()
  end)
  local agenda = vim.api.nvim_get_current_win()
  local function check_agenda()
    assert(vim.bo.filetype == 'orgagenda')
    local count = 0
    for _, line in ipairs(org.agenda.views[1]:get_lines()) do
      if line.metadata.agenda_item then
        count = count + 1
      end
    end
    assert(count == files * headings * 3 / 10, 'Unexpected agenda size ' .. count)
    result.entries = count
  end
  local function redo()
    org.agenda:redo('mapping'):wait(120000, 1)
    vim.cmd.redraw()
  end
  check_agenda()
  measure('redo', redo)
  check_agenda()

  vim.api.nvim_set_current_win(source)
  local row = vim.fn.search('^\\*\\* TODO Review ', 'cw')
  assert(row > 0)
  vim.cmd('normal! zv')
  local function redraw()
    vim.api.nvim_exec_autocmds('TextChanged', { buffer = buf })
    local done = false
    vim.schedule(function()
      done = true
    end)
    assert(vim.wait(10000, function()
      return done
    end, 1))
    vim.cmd.redraw()
  end
  measure('text', function()
    local col = #'** TODO Review'
    vim.api.nvim_buf_set_text(buf, row - 1, col, row - 1, col, { ' edited' })
    redraw()
  end)
  measure('tags', function()
    org.org_mappings:set_tags({ 'team', 'checked' }):wait(120000, 1)
    redraw()
  end)
  assert(vim.api.nvim_get_current_line():find(':team:checked:', 1, true), 'Tag edit failed')
  annotate('rezones')
  vim.api.nvim_set_current_win(agenda)
  measure('changed', redo)
  check_agenda()
  assert(vim.fn.search('Review edited', 'nw') > 0, 'Stale agenda after edit')
  assert(vim.v.errmsg == '', vim.v.errmsg)
  if profiler then
    profiler.stop()
  end
  result.rss = vim.uv.resident_set_memory() / 1024 ^ 2
end

local ok, err = xpcall(run, debug.traceback)
if not ok then
  io.stderr:write(err .. '\n')
  vim.cmd('cquit 1')
end
io.stdout:write(vim.json.encode(result) .. '\n')
vim.cmd('qa!')
