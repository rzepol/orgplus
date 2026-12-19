-- The relative timer and the countdown (Emacs: org-timer).
local H = require('tests.helpers')
local timer = require('orgmode.clock.timer')

local now = 1000
local real_now, real_notify, real_read = timer._now, timer._notify, timer._read
local notes = {}

local function setup()
  now = 1000
  notes = {}
  timer._reset()
  timer._now = function()
    return now
  end
  timer._notify = function(message)
    table.insert(notes, message)
  end
end

local function restore()
  timer._reset()
  timer._now, timer._notify, timer._read = real_now, real_notify, real_read
  vim.cmd('stopinsert')
end

local function open(text, row, col)
  vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
  vim.wait(50)
  vim.api.nvim_win_set_cursor(0, { row, col or 0 })
end

local function buffer()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

describe('timer: times as text', function()
  it('writes and reads H:MM:SS as Emacs does', function()
    local emacs = H.emacs({ '--eval', "(progn (require 'org-timer) (dolist (s '(0 59 3725 360000 -75)) (princ (org-timer-secs-to-hms s)) (princ \" \")) (dolist (h '(\"0:10:00\" \"1:02:05\" \"-0:01:15\")) (princ (org-timer-hms-to-secs h)) (princ \" \")))" })
    local ours = {}
    for _, seconds in ipairs({ 0, 59, 3725, 360000, -75 }) do
      table.insert(ours, timer.secs_to_hms(seconds))
    end
    for _, text in ipairs({ '0:10:00', '1:02:05', '-0:01:15' }) do
      table.insert(ours, tostring(timer.hms_to_secs(text)))
    end
    H.eq(vim.trim(emacs), table.concat(ours, ' '))
  end)

  it('reads what is typed: minutes, M:SS, H:MM:SS; nothing else', function()
    H.eq(600, timer.read_time('10', true))
    H.eq(10, timer.read_time('10'))
    H.eq(303, timer.read_time('5:03'))
    H.eq(3725, timer.read_time(' 1:02:05 '))
    H.eq(nil, timer.read_time('soon'))
    H.eq(nil, timer.read_time(''))
    H.eq(nil, timer.hms_to_secs('1:2'))
  end)
end)

describe('timer: the relative timer', function()
  it('counts from its start, and from an offset', function()
    setup()
    H.eq(nil, timer.value())
    H.eq('', timer.statusline())
    timer.start()
    H.eq('0:00:00', timer.value())
    now = now + 3725.9
    H.eq('1:02:05', timer.value())
    H.eq('<1:02:05>', timer.statusline())
    H.eq({ 'relative', false }, { timer.status() })
    timer.start('0:10:00')
    now = now + 5
    H.eq('0:10:05', timer.value())
    H.eq(false, timer.start('nonsense'))
    H.eq('0:10:05', timer.value())
    restore()
  end)

  it('stands still while paused and goes on from there', function()
    setup()
    timer.start()
    now = now + 60
    timer.pause_or_continue()
    now = now + 500
    H.eq('0:01:00', timer.value())
    H.eq('<0:01:00 paused>', timer.statusline())
    timer.pause_or_continue()
    now = now + 30
    H.eq('0:01:30', timer.value())
    H.eq(true, timer.stop())
    H.eq(nil, timer.value())
    H.eq(false, timer.stop())
    H.eq(false, timer.pause_or_continue())
    restore()
  end)

  it('asks for the offset and offers the time under the cursor', function()
    setup()
    open('* H\nnote at 0:42:10 here\n', 2, 10)
    local offered
    timer._read = function(_, default)
      offered = default
      return default
    end
    timer.start_with_offset()
    H.eq('0:42:10', offered)
    H.eq('0:42:10', timer.value())
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    timer.start_with_offset()
    H.eq('0:00:00', offered)
    timer._read = function()
      return ''
    end
    H.eq(false, timer.start_with_offset())
    vim.cmd('bwipeout!')
    restore()
  end)
end)

describe('timer: in the text (compared with Emacs)', function()
  local function emacs(text, line, form)
    return H.emacs({ H.tmp_org(text), '--eval', ("(progn (require 'org-timer) (goto-char (point-min)) (forward-line %d) %s (princ (buffer-string)))"):format(line - 1, form) })
  end

  it('writes the value at the cursor and starts the timer when none runs', function()
    setup()
    local text = '* H\nab cd\n'
    open(text, 2, 3)
    timer.insert()
    H.eq(emacs(text, 2, '(forward-char 3) (org-timer)'), table.concat(buffer(), '\n') .. '\n')
    H.eq({ 2, 11 }, vim.api.nvim_win_get_cursor(0))
    now = now + 75
    timer.insert()
    H.eq('ab 0:00:00 0:01:15 cd', buffer()[2])
    vim.cmd('bwipeout!')
    restore()
  end)

  it('a timer item in front of a line of text, and on an empty line', function()
    setup()
    local text = '* H\nsome text\nmore\n\n'
    open(text, 2, 4)
    timer.item()
    H.eq(emacs(text, 2, '(end-of-line) (org-timer-item)'), table.concat(buffer(), '\n') .. '\n')
    vim.cmd('bwipeout!')
    open(text, 4, 0)
    timer.item()
    H.eq(emacs(text, 4, '(org-timer-item)'), table.concat(buffer(), '\n') .. '\n')
    H.eq({ 4, 13 }, vim.api.nvim_win_get_cursor(0))
    vim.cmd('bwipeout!')
    restore()
  end)

  it('a new item after the timer item of the cursor', function()
    setup()
    local text = '* H\n- 0:00:05 :: one\n- 0:01:00 :: two\nafter\n'
    open(text, 2, 3)
    timer.start('0:02:00')
    timer.item()
    local expected = emacs(text, 2, '(end-of-line) (org-timer-start "0:02:00") (org-timer-item)')
    H.eq(expected, table.concat(buffer(), '\n') .. '\n')
    vim.cmd('bwipeout!')
    restore()
  end)

  it('goes after the whole item, indented as it is, from any of its lines', function()
    setup()
    open('* H\n  + 0:00:05 :: one\n    continued\n\n    still one\n  + 0:01:00 :: two\n', 3, 6)
    timer.start(90)
    timer.item()
    H.eq({ '* H', '  + 0:00:05 :: one', '    continued', '', '    still one', '  + 0:01:30 :: ', '  + 0:01:00 :: two' }, buffer())
    vim.cmd('bwipeout!')
    restore()
  end)

  it('refuses a list that is not a timer list, and a heading', function()
    setup()
    open('* H\n- plain item\n', 2, 0)
    H.eq(false, timer.item())
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    H.eq(false, timer.item())
    H.eq({ '* H', '- plain item' }, buffer())
    vim.cmd('bwipeout!')
    restore()
  end)
end)

describe('timer: countdown', function()
  it('counts down and says when it is over', function()
    setup()
    open('* Write the report\ntext\n', 2, 0)
    H.eq(true, timer.set_timer('0:00:02'))
    H.eq({ 'countdown', false }, { timer.status() })
    H.eq('0:00:02', timer.value())
    now = now + 1
    H.eq('0:00:01', timer.value())
    now = now + 1.5
    timer._finish()
    H.eq({ 'Write the report: time out' }, notes)
    H.eq(nil, timer.value())
    vim.cmd('bwipeout!')
    restore()
  end)

  it('fires by itself when the time has passed', function()
    setup()
    timer._now = real_now
    timer.set_timer('0:00:01')
    vim.wait(3000, function()
      return #notes > 0
    end)
    H.eq({ 'Org timer: time out' }, notes)
    restore()
  end)

  it('takes the Effort of the entry, else asks; a bare number is minutes', function()
    setup()
    open('* Task\n:PROPERTIES:\n:Effort: 1:30\n:END:\n* Other\n', 1, 0)
    timer._read = function()
      error('must not ask')
    end
    H.eq(true, timer.set_timer())
    H.eq('1:30:00', timer.value())
    vim.api.nvim_win_set_cursor(0, { 5, 0 })
    timer._read = function()
      return '25'
    end
    H.eq(true, timer.set_timer())
    H.eq('0:25:00', timer.value())
    timer._read = function()
      return ''
    end
    H.eq(false, timer.set_timer())
    H.eq(false, timer.set_timer('never'))
    H.eq('0:25:00', timer.value())
    H.eq(true, timer.set_timer(2))
    H.eq('0:02:00', timer.value())
    vim.cmd('bwipeout!')
    restore()
  end)

  it('a paused countdown does not fire and keeps its time', function()
    setup()
    timer.set_timer('0:10:00')
    now = now + 60
    timer.pause_or_continue()
    now = now + 3600
    H.eq('0:09:00', timer.value())
    H.eq({}, notes)
    timer.pause_or_continue()
    now = now + 60
    H.eq('0:08:00', timer.value())
    restore()
  end)
end)

describe('timer: keys and status line', function()
  it('the keys are mapped in an org buffer', function()
    setup()
    open('* H\ntext\n', 2, 0)
    local found = {}
    for _, key in ipairs({ 'x0', 'x.', 'x-', 'x,', 'x_', 'x;' }) do
      local map = vim.fn.maparg('<Leader>o' .. key, 'n', false, true)
      table.insert(found, (map.rhs or ''):match('timer') and key or ('missing ' .. key))
    end
    H.eq({ 'x0', 'x.', 'x-', 'x,', 'x_', 'x;' }, found)
    vim.cmd('bwipeout!')
    restore()
  end)

  it('the status line shows the timer after the clock', function()
    setup()
    timer.start('0:00:07')
    H.eq(true, _G.orgmode.statusline():find('<0:00:07>', 1, true) ~= nil)
    timer.stop()
    H.eq(nil, _G.orgmode.statusline():find('<', 1, true))
    restore()
  end)
end)

describe('shifting timer values', function()
  it('shifts the visual selection including negative times and leaves neighbouring values intact', function()
    vim.cmd.enew()
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { '0:00:01 keep', '-0:00:04 to 0:59:59', '0:01:20 keep' })
    vim.cmd('normal! 2GV')
    timer._read = function()
      return '+0:00:03'
    end
    local n = timer.start_command()
    timer._read = real_read
    H.eq(2, n)
    H.eq({ '0:00:01 keep', '-0:00:01 to 1:00:02', '0:01:20 keep' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    vim.cmd('bwipeout!')
  end)
end)
