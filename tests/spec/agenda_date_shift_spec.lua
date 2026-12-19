-- Moving the date of an entry from the agenda (Emacs: S-right, S-left).
local H = require('helpers')

local doc = table.concat({
  '* TODO Scheduled task',
  'SCHEDULED: <2030-03-05 Tue>',
  '* TODO Timed with repeater',
  'SCHEDULED: <2030-03-06 Wed 09:30 +1w>',
  '* TODO Due',
  'DEADLINE: <2030-03-07 Thu>',
  '* Meeting <2030-03-04 Mon 14:00-15:00>',
  '* Both',
  'DEADLINE: <2030-03-08 Fri> SCHEDULED: <2030-03-04 Mon>',
  '* Note in the text',
  'Seen on <2030-03-06 Wed> at the office.',
  '',
}, '\n')

local function shift(title, days, count)
  local path = H.tmp_org(doc)
  local agenda = require('orgmode').agenda
  local config = require('orgmode.config').opts
  local saved = { config.org_agenda_skip_function, config.org_use_timezone_property, config.org_agenda_include_holidays }
  config.org_agenda_skip_function, config.org_use_timezone_property, config.org_agenda_include_holidays = nil, false, false
  H.close_agenda()
  require('orgmode').files:load(true):wait(20000)
  require('orgmode.api.agenda').agenda({ span = 'week', from = '2030-03-04', org_agenda_files = { path } })
  vim.wait(3000, function()
    return vim.bo.filetype == 'orgagenda'
  end, 20)
  local found = vim.fn.search('\\V' .. title, 'w')
  assert(found > 0, 'no agenda line for ' .. title)
  local promise
  if count then
    vim.cmd(('normal %d%s'):format(count, vim.keycode(days > 0 and ']d' or '[d')))
    vim.wait(1500)
  else
    promise = agenda:date_shift(days)
    if promise and promise.wait then
      promise:wait(5000)
    end
  end
  vim.wait(300)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local buf = vim.fn.bufnr(path)
  if buf > 0 then
    vim.api.nvim_buf_call(buf, function()
      vim.cmd('silent write')
    end)
  end
  H.close_agenda()
  config.org_agenda_skip_function, config.org_use_timezone_property, config.org_agenda_include_holidays = unpack(saved, 1, 3)
  return H.read(path), lines
end

local function emacs_shift(title, days)
  local path = H.tmp_org(doc)
  H.emacs({ '--eval', ('(oracle-agenda-date-shift "2030-03-04" (list "%s") "%s" %d)'):format(path, title, days) })
  return H.read(path)
end

describe('agenda: moving the date of an entry (vs Emacs)', function()
  local cases = {
    { 'Scheduled task', 1 }, { 'Scheduled task', -1 }, { 'Scheduled task', 3 }, { 'Timed with repeater', 1 },
    { 'Timed with repeater', -2 }, { 'Due', 1 }, { 'Due', -1 }, { 'Meeting', 1 }, { 'Meeting', -1 },
    { 'Note in the text', 2 },
  }
  for _, case in ipairs(cases) do
    it(('%s by %d'):format(case[1], case[2]), function()
      H.eq(emacs_shift(case[1], case[2]), (shift(case[1], case[2])))
    end)
  end

  it('an entry on two lines: the date of the line under the cursor moves', function()
    -- the first line found is the scheduled one, on Monday
    local emacs, ours = emacs_shift('Both', 1), (shift('Both', 1))
    H.eq(emacs, ours)
    H.ok(ours:find('DEADLINE: <2030-03-08 Fri> SCHEDULED: <2030-03-05 Tue>', 1, true), ours)
  end)
end)

describe('agenda: moving the date of an entry', function()
  it('the agenda shows the entry on its new day', function()
    local _, lines = shift('Scheduled task', 2)
    local day
    for _, line in ipairs(lines) do
      day = line:match('^(%a+day)%s') or day
      if line:find('Scheduled task', 1, true) then
        break
      end
    end
    H.eq('Thursday', day)
  end)

  it('the keys take a count', function()
    local text = shift('Due', 1, 3)
    H.ok(text:find('DEADLINE: <2030-03-10 Sun>', 1, true), text)
    text = shift('Due', -1, 2)
    H.ok(text:find('DEADLINE: <2030-03-05 Tue>', 1, true), text)
  end)

  it('across the end of a month, with the day name', function()
    local text = shift('Scheduled task', -5)
    H.ok(text:find('SCHEDULED: <2030-02-28 Thu>', 1, true), text)
  end)

  it('other entries are not touched', function()
    local text = shift('Due', 1)
    H.eq(doc:gsub('DEADLINE: <2030%-03%-07 Thu>', 'DEADLINE: <2030-03-08 Fri>'), text)
  end)

  it('the keys are listed in the help', function()
    local help = require('orgmode.objects.help')
    local _ = help
    local defaults = require('orgmode.config.defaults').mappings.agenda
    H.eq({ '<S-Right>', ']d' }, defaults.org_agenda_date_later)
    H.eq({ '<S-Left>', '[d' }, defaults.org_agenda_date_earlier)
  end)
end)
