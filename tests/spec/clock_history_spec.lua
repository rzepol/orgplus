-- Clock history, clock in last, continuous clocking, idle time, %k and %K.
local H = require('helpers')
local Date = require('orgmode.objects.date')

local doc = [[
* Alpha
:LOGBOOK:
CLOCK: [2030-03-04 Mon 09:00]--[2030-03-04 Mon 10:00] =>  1:00
:END:
* Beta
:LOGBOOK:
CLOCK: [2030-03-05 Tue 09:00]--[2030-03-05 Tue 09:30] =>  0:30
CLOCK: [2030-03-01 Fri 09:00]--[2030-03-01 Fri 09:30] =>  0:30
:END:
* Gamma
No clock here.
* Delta
:LOGBOOK:
CLOCK: [2030-03-03 Sun 09:00]--[2030-03-03 Sun 09:10] =>  0:10
:END:
]]

local function setup(text, other)
  vim.cmd('silent! %bwipeout!')
  local path = H.tmp_org(text or doc)
  local paths = { path }
  if other then
    table.insert(paths, H.tmp_org(other))
  end
  local Files = require('orgmode.files')
  local files = Files:new({ paths = paths, cache = false }):load_sync(true)
  local clock = require('orgmode.clock'):new({ files = files })
  clock.clocked_headline = nil
  vim.cmd('silent edit ' .. vim.fn.fnameescape(path))
  vim.bo.filetype = 'org'
  return clock, path, paths[2], files
end

local function titles(history)
  local out = {}
  for _, entry in ipairs(history) do
    table.insert(out, entry.headline:get_title() .. (entry.running and '*' or ''))
  end
  return out
end

local function buffer()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

describe('clock history', function()
  it('lists the entries clocked most recently, the latest first', function()
    local clock = setup()
    H.eq({ 'Beta', 'Alpha', 'Delta' }, titles(clock:history()))
    H.eq({ 'Beta', 'Alpha' }, titles(clock:history(2)))
  end)

  it('a running clock comes first, and entries of other files count', function()
    local clock = setup(doc, '* Elsewhere\n:LOGBOOK:\nCLOCK: [2030-03-06 Wed 08:00]\n:END:\n* Old\n:LOGBOOK:\nCLOCK: [2029-01-01 Mon 08:00]--[2029-01-01 Mon 09:00] =>  1:00\n:END:\n')
    H.eq({ 'Elsewhere*', 'Beta', 'Alpha', 'Delta', 'Old' }, titles(clock:history()))
  end)

  it('a file without clocks has no history', function()
    local clock = setup('* A\n* B\n')
    H.eq({}, titles(clock:history()))
    clock:org_clock_in_last()
    H.eq({ '* A', '* B' }, buffer())
  end)

  it('clock in last starts a clock in the latest entry', function()
    local clock = setup()
    clock:org_clock_in_last()
    vim.wait(2000, function() return table.concat(buffer(), '\n'):match('CLOCK: %[[^%]]+%]\n') ~= nil end, 20)
    local lines = buffer()
    H.eq('* Beta', lines[5])
    H.ok(lines[7]:match('^CLOCK: %[%d%d%d%d%-%d%d%-%d%d %a+ %d%d:%d%d%]$'), lines[7])
    H.eq({ 'Beta*', 'Alpha', 'Delta' }, titles(clock:history()))
    -- again: it runs already, nothing is added
    local before = buffer()
    clock:org_clock_in_last()
    H.eq(before, buffer())
  end)

  it('choosing an entry clocks in to it and stops the running clock', function()
    local clock = setup()
    local select = vim.ui.select
    local offered
    vim.ui.select = function(items, _, on_choice)
      offered = items
      on_choice(items[3], 3)
    end
    local ok, err = pcall(function()
      clock:org_clock_in_last()
      vim.wait(2000, function() return clock.clocked_headline ~= nil end, 20)
      clock:org_clock_select()
      vim.wait(2000, function()
        return clock.clocked_headline ~= nil and clock.clocked_headline:get_title() == 'Delta'
      end, 20)
      H.eq(3, #offered)
      H.ok(offered[1]:find('[running] Beta', 1, true), offered[1])
      H.eq({ 'Delta*', 'Beta', 'Alpha' }, titles(clock:history()))
      -- going to an entry does not clock
      local before = buffer()
      vim.ui.select = function(items, _, on_choice)
        on_choice(items[3], 3)
      end
      clock:org_clock_select('goto')
      vim.wait(500, function() return vim.fn.getline('.') == '* Alpha' end, 20)
      H.eq('* Alpha', vim.fn.getline('.'))
      H.eq(before, buffer())
    end)
    vim.ui.select = select
    if not ok then
      error(err, 0)
    end
  end)
end)

describe('clocking options', function()
  local config = require('orgmode.config').opts

  it('continuous clocking starts where the last clock stopped', function()
    local clock = setup('* One\n* Two\n')
    config.org_clock_continuously = true
    local ok, err = pcall(function()
      clock.last_out = Date.from_string('2030-03-04 Mon 10:15', { active = false })
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      clock:org_clock_in()
      vim.wait(2000, function() return #buffer() > 2 end, 20)
      H.ok(table.concat(buffer(), '\n'):find('CLOCK: [2030-03-04 Mon 10:15]', 1, true), table.concat(buffer(), '\n'))
    end)
    config.org_clock_continuously = false
    if not ok then
      error(err, 0)
    end
  end)

  it('a clock of under a minute is removed when the option is set', function()
    local clock = setup('* One\n* Two\n')
    config.org_clock_out_remove_zero_time_clocks = true
    local ok, err = pcall(function()
      vim.api.nvim_win_set_cursor(0, { 1, 0 })
      clock:org_clock_in()
      vim.wait(2000, function() return #buffer() > 2 end, 20)
      clock:org_clock_out()
      H.eq({ '* One', '* Two' }, buffer())
    end)
    config.org_clock_out_remove_zero_time_clocks = false
    if not ok then
      error(err, 0)
    end
  end)

  it('without the option a short clock stays', function()
    local clock = setup('* One\n* Two\n')
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    clock:org_clock_in()
    vim.wait(2000, function() return #buffer() > 2 end, 20)
    clock:org_clock_out()
    H.ok(table.concat(buffer(), '\n'):find('=> 0:00', 1, true), table.concat(buffer(), '\n'))
  end)

  it('a clock can be stopped at an earlier time, but not before it started', function()
    local clock = setup('* One\n:LOGBOOK:\nCLOCK: [2030-03-04 Mon 09:00]\n:END:\n')
    clock:update_clocked_headline()
    clock:org_clock_out(Date.from_string('2030-03-04 Mon 09:45', { active = false }))
    H.eq('CLOCK: [2030-03-04 Mon 09:00]--[2030-03-04 Mon 09:45] => 0:45', buffer()[3])
    clock = setup('* One\n:LOGBOOK:\nCLOCK: [2030-03-04 Mon 09:00]\n:END:\n')
    clock:update_clocked_headline()
    clock:org_clock_out(Date.from_string('2030-03-04 Mon 08:00', { active = false }))
    H.eq('CLOCK: [2030-03-04 Mon 09:00]--[2030-03-04 Mon 09:00] => 0:00', buffer()[3])
  end)
end)

describe('clock idle time', function()
  local config = require('orgmode.config').opts
  local Clock = require('orgmode.clock')
  local saved_ask, saved_now = Clock._ask_idle, Clock._now

  local function run(choice, fn)
    local base = Date.from_string('2030-03-04 Mon 09:00', { active = false }).timestamp
    local now = base
    local asked = {}
    Clock._now = function() return now end
    Clock._ask_idle = function(minutes, title)
      table.insert(asked, { minutes, title })
      return choice
    end
    config.org_clock_idle_time = 10
    local clock = setup('* One\n:LOGBOOK:\nCLOCK: [2030-03-04 Mon 09:00]\n:END:\n* Two\n')
    clock:update_clocked_headline()
    local ok, err = pcall(fn, clock, function(minutes) now = base + minutes * 60 end, asked)
    config.org_clock_idle_time = nil
    Clock._ask_idle, Clock._now = saved_ask, saved_now
    if not ok then
      error(err, 0)
    end
  end

  it('a short pause asks nothing', function()
    run('keep', function(clock, at, asked)
      at(1)
      H.eq(nil, clock:check_idle())
      at(9)
      H.eq(nil, clock:check_idle())
      H.eq({}, asked)
    end)
  end)

  it('after the limit it asks; keeping changes nothing', function()
    run('keep', function(clock, at, asked)
      at(5)
      clock:check_idle()
      at(35)
      local before = buffer()
      H.eq('keep', clock:check_idle())
      H.eq({ { 30, 'One' } }, asked)
      H.eq(before, buffer())
      -- asked once, not again on the next key
      H.eq(nil, clock:check_idle())
    end)
  end)

  it('clocking out takes the time away off', function()
    run('out', function(clock, at)
      at(5)
      clock:check_idle()
      at(80)
      H.eq('out', clock:check_idle())
      H.eq('CLOCK: [2030-03-04 Mon 09:00]--[2030-03-04 Mon 09:05] => 0:05', buffer()[3])
      H.eq(nil, clock.clocked_headline)
    end)
  end)

  it('subtracting stops the clock where the pause began and starts a new one', function()
    run('subtract', function(clock, at)
      at(5)
      clock:check_idle()
      at(80)
      H.eq('subtract', clock:check_idle())
      vim.wait(2000, function() return #buffer() > 5 end, 20)
      local text = table.concat(buffer(), '\n')
      H.ok(text:find('CLOCK: [2030-03-04 Mon 09:00]--[2030-03-04 Mon 09:05] => 0:05', 1, true), text)
      H.ok(text:match('CLOCK: %[[^%]]+%]\n'), text)
    end)
  end)

  it('cancelling removes the clock', function()
    run('cancel', function(clock, at)
      at(5)
      clock:check_idle()
      at(80)
      H.eq('cancel', clock:check_idle())
      H.eq({ '* One', '* Two' }, buffer())
    end)
  end)

  it('nothing is asked without a running clock or without the option', function()
    run('keep', function(clock, at, asked)
      clock:org_clock_out()
      at(5)
      clock:check_idle()
      at(60)
      H.eq(nil, clock:check_idle())
      H.eq({}, asked)
    end)
  end)
end)

describe('capture: the running clock', function()
  it('%k is its title and %K a link to it; empty without one', function()
    local Template = require('orgmode.capture.template')
    local org = require('orgmode')
    local function compiled(template)
      local result
      Template:new({ template = template }):compile():next(function(lines)
        result = lines
      end)
      vim.wait(2000, function() return result ~= nil end, 10)
      return type(result) == 'table' and table.concat(result, '\n') or result
    end
    local saved = org.clock.clocked_headline
    org.clock.clocked_headline = nil
    local none = compiled('* a %k b %K c')
    local clock = setup('* Running task\n:LOGBOOK:\nCLOCK: [2030-03-04 Mon 09:00]\n:END:\n')
    clock:update_clocked_headline()
    org.clock.clocked_headline = clock.clocked_headline
    local ok, got = pcall(compiled, '* %k / %K')
    org.clock.clocked_headline = saved
    H.eq('* a  b  c', none)
    H.ok(ok, got)
    H.ok(got:find('* Running task / [[', 1, true), got)
    H.ok(got:find('][Running task]]', 1, true), got)
  end)

  it('the keys are mapped', function()
    setup()
    for _, key in ipairs({ 'xx', 'xI', 'xJ' }) do
      H.ok(vim.fn.maparg('<Leader>o' .. key, 'n') ~= '', key)
    end
  end)
end)

describe('opt-in clock persistence', function()
  it('rediscovers clocked files outside the agenda without storing heading text', function()
    local config = require('orgmode.config')
    local history = require('orgmode.clock.history')
    local clock = setup('* Current\n')
    local path = H.tmp_org(doc)
    config.org_clock_persist = true
    history.remember(path)
    history.remember(path)
    local names = titles(clock:history())
    config.org_clock_persist = false
    H.eq({ 'Beta', 'Alpha', 'Delta' }, names)
    H.eq({}, clock:history())
  end)

  it('recovers a saved running clock during startup outside the agenda', function()
    local config = require('orgmode.config')
    local _, _, _, files = setup('* Current\n')
    local path = H.tmp_org('* Offsite\n:LOGBOOK:\nCLOCK: [2020-03-05 Thu 09:00]\n:END:\n')
    config.org_clock_persist = true
    require('orgmode.clock.history').remember(path)
    local clock = require('orgmode.clock'):new({ files = files })
    vim.wait(2000, function()
      return clock.clocked_headline ~= nil
    end)
    config.org_clock_persist = false
    H.eq('Offsite', clock.clocked_headline and clock.clocked_headline:get_title())
  end)
end)
