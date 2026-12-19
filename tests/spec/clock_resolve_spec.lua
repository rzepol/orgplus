-- Clocks left running.
local H = require('helpers')
local Resolve = require('orgmode.clock.resolve')

local doc = table.concat({
  '* TODO First',
  ':LOGBOOK:',
  'CLOCK: [2031-05-06 Tue 10:00]',
  'CLOCK: [2031-05-05 Mon 09:00]--[2031-05-05 Mon 10:00] =>  1:00',
  ':END:',
  '* Second',
  '  :LOGBOOK:',
  '  CLOCK: [2031-05-06 Tue 23:50]',
  '  :END:',
  'text',
  '',
}, '\n')

local function run(answers, minutes)
  local path = H.tmp_org(doc)
  local saved = { Resolve._ask, Resolve._ask_minutes, Resolve._now, vim.notify }
  local asked, said = {}, nil
  Resolve._ask = function(message)
    table.insert(asked, message)
    return table.remove(answers, 1) or 'q'
  end
  Resolve._ask_minutes = function()
    return minutes
  end
  Resolve._now = function()
    return os.time({ year = 2031, month = 5, day = 7, hour = 12, min = 5 })
  end
  vim.notify = function(message)
    said = message
  end
  local ok, counts = pcall(Resolve.resolve, { path })
  Resolve._ask, Resolve._ask_minutes, Resolve._now, vim.notify = saved[1], saved[2], saved[3], saved[4]
  vim.cmd('silent! %bwipeout!')
  if not ok then
    error(counts, 0)
  end
  return H.read(path), counts, asked, said
end

describe('resolve clocks', function()
  it('finds the open clocks and leaves closed ones alone', function()
    local clocks = Resolve.open_clocks(vim.split(doc, '\n'))
    H.eq(2, #clocks)
    H.eq({ 3, 'TODO First' }, { clocks[1].row, clocks[1].heading })
    H.eq({ 8, 'Second' }, { clocks[2].row, clocks[2].heading })
  end)

  it('clocking out writes the line as Emacs does', function()
    local lines = Resolve.close({ 'CLOCK: [2031-05-06 Tue 10:00]' }, 1, os.time({ year = 2031, month = 5, day = 6, hour = 11, min = 35 }))
    H.eq('CLOCK: [2031-05-06 Tue 10:00]--[2031-05-06 Tue 11:35] =>  1:35', lines[1])
    lines = Resolve.close({ '  CLOCK: [2031-05-06 Tue 10:00]' }, 1, os.time({ year = 2031, month = 5, day = 7, hour = 22, min = 0 }))
    H.eq('  CLOCK: [2031-05-06 Tue 10:00]--[2031-05-07 Wed 22:00] => 36:00', lines[1])
  end)

  it('out now for one, some minutes for the other', function()
    -- the last clock of the file is asked about first
    local text, counts, asked = run({ 'K', 'o' }, 20)
    H.ok(text:find('  CLOCK: [2031-05-06 Tue 23:50]--[2031-05-07 Wed 00:10] =>  0:20', 1, true), text)
    H.ok(text:find('CLOCK: [2031-05-06 Tue 10:00]--[2031-05-07 Wed 12:05] => 26:05', 1, true), text)
    H.eq({ kept = 0, closed = 2, cancelled = 0, skipped = 0 }, counts)
    H.ok(asked[1]:find('"Second" has been clocked since [2031-05-06 Tue 23:50] (12:15)', 1, true), asked[1])
    H.ok(asked[2]:find('(1d 2:05)', 1, true), asked[2])
  end)

  it('cancel removes the line, and a drawer left empty', function()
    local text, counts = run({ 'c', 'c' })
    H.eq('* TODO First\n:LOGBOOK:\nCLOCK: [2031-05-05 Mon 09:00]--[2031-05-05 Mon 10:00] =>  1:00\n:END:\n* Second\ntext\n', text)
    H.eq(2, counts.cancelled)
  end)

  it('keep, skip and quit change nothing', function()
    local text, counts, _, said = run({ 'k', 's' })
    H.eq(doc, text)
    H.eq({ kept = 1, closed = 0, cancelled = 0, skipped = 1 }, counts)
    H.ok(said:find('1 kept, 0 clocked out, 0 cancelled, 1 left', 1, true), said)
    text = run({ 'q' })
    H.eq(doc, text)
  end)

  it('a file open in a buffer is changed there and saved', function()
    local path = H.tmp_org(doc)
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    local ask, now = Resolve._ask, Resolve._now
    Resolve._ask = function()
      return 'c'
    end
    Resolve._now = function()
      return os.time({ year = 2031, month = 5, day = 7, hour = 12, min = 5 })
    end
    Resolve.resolve({ path })
    Resolve._ask, Resolve._now = ask, now
    local buffer = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n') .. '\n'
    local modified = vim.bo.modified
    vim.cmd('silent! %bwipeout!')
    H.eq(H.read(path), buffer)
    H.eq(false, modified)
    H.ok(not buffer:find('CLOCK: [2031-05-06', 1, true))
  end)

  it('says so when no clock is running; has a key', function()
    local path = H.tmp_org('* Nothing\n')
    local notify, said = vim.notify, nil
    vim.notify = function(message)
      said = message
    end
    Resolve.resolve({ path })
    vim.notify = notify
    H.ok(said:find('no clock is running', 1, true))
    H.eq('<prefix>xz', require('orgmode.config.defaults').mappings.org.org_clock_resolve)
  end)
end)
