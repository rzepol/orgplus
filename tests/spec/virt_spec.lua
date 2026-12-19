-- In-buffer display of machine-local times for zoned entries.
local H = require('helpers')
local virt = require('orgmode.ui.zone_times')

local doc = table.concat({
  '* Lisbon dinner',                                   -- 1
  '  SCHEDULED: <2030-03-05 Tue 20:00-22:30>',         -- 2
  '  :PROPERTIES:',
  '  :TIMEZONE: Europe/Lisbon',
  '  :END:',
  '* Chicago lunch',                                   -- 6
  '  SCHEDULED: <2030-03-05 Tue 12:00-13:00>',         -- 7
  '  :PROPERTIES:',
  '  :TIMEZONE: US/Central',
  '  :END:',
  '* JFK=>LIS',                                        -- 11
  '  SCHEDULED: <2030-03-06 Wed 21:50-10:15>',         -- 12
  '  :PROPERTIES:',
  '  :TIMEZONE: America/New_York',
  '  :TIMEZONE_END: Europe/Lisbon',
  '  :END:',
  '* Tokyo call',                                      -- 17
  '  SCHEDULED: <2030-03-06 Wed 08:00>',               -- 18
  '  :PROPERTIES:',
  '  :TIMEZONE: Asia/Tokyo',
  '  :END:',
  '* No zone',                                         -- 22
  '  SCHEDULED: <2030-03-06 Wed 08:00>',               -- 23
  '* All day <2030-03-07 Thu>',                        -- 24
  '  :PROPERTIES:',
  '  :TIMEZONE: Europe/Lisbon',
  '  :END:',
  '* Overnight in one zone',                           -- 28
  '  SCHEDULED: <2030-03-06 Wed 22:00-06:00>',         -- 29
  '  :PROPERTIES:',
  '  :TIMEZONE: US/Central',
  '  :END:',
  '* Bad zone',                                        -- 33
  '  SCHEDULED: <2030-03-06 Wed 08:00>',               -- 34
  '  :PROPERTIES:',
  '  :TIMEZONE: Mars/Olympus',
  '  :END:',
  '* Logged',                                          -- 38
  '  SCHEDULED: <2030-03-08 Fri 20:00>',               -- 39
  '  :PROPERTIES:',
  '  :TIMEZONE: Europe/Lisbon',
  '  :END:',
  '  :LOGBOOK:',
  '  - Rescheduled from "[2030-03-07 Thu 20:00]" on [2030-03-01 Fri 10:00] \\\\',
  '    see <2030-03-07 Thu 09:00>',                    -- 45
  '  :END:',
  '',
}, '\n')

local function marks(bufnr)
  local out = {}
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(bufnr, virt.namespace, 0, -1, { details = true })) do
    out[m[2] + 1] = m[4].virt_text[1][1]
  end
  return out
end

describe('buffer annotations for zoned entries (machine in America/Chicago)', function()
  local path = H.tmp_org(doc)
  vim.cmd('edit ' .. vim.fn.fnameescape(path))
  local bufnr = vim.api.nvim_get_current_buf()
  virt.refresh(bufnr)
  local m = marks(bufnr)

  it('shows the machine-local time for an entry in another zone', function()
    H.eq('→ 14:00-16:30 CST', m[2])
  end)

  it('shows nothing when the written time already is the local time', function()
    H.eq(nil, m[7])
  end)

  it('shows +1 for an overnight flight', function()
    H.eq('→ 20:50-04:15+1 CST', m[12])
  end)

  it('names the day when the local start falls on another day', function()
    H.eq('→ Tue 05 17:00 CST', m[18])
  end)

  it('ignores entries without a zone, untimed dates and unknown zones', function()
    H.eq(nil, m[23])
    H.eq(nil, m[24])
    H.eq(nil, m[34])
  end)

  it('marks an overnight range in the local zone with +1', function()
    H.eq('→ 22:00-06:00+1 CST', m[29])
  end)

  it('does not annotate timestamps inside log notes', function()
    H.eq('→ 14:00 CST', m[39])
    H.eq(nil, m[45])
  end)

  it('uses the daylight-saving abbreviation in force on the event date', function()
    vim.api.nvim_buf_set_lines(bufnr, 1, 2, false, { '  SCHEDULED: <2030-07-05 Fri 20:00-22:30>' })
    vim.cmd('silent write')
    virt.refresh(bufnr)
    H.eq('→ 14:00-16:30 CDT', marks(bufnr)[2])
  end)

  it('does not change the buffer text or mark it modified', function()
    H.eq(false, vim.bo[bufnr].modified)
    H.eq('* Lisbon dinner', vim.api.nvim_buf_get_lines(bufnr, 0, 1, false)[1])
  end)

  it('refresh replaces, not accumulates, annotations', function()
    virt.refresh(bufnr)
    virt.refresh(bufnr)
    H.eq(1, #vim.api.nvim_buf_get_extmarks(bufnr, virt.namespace, { 1, 0 }, { 1, -1 }, {}))
  end)

  it('reuses unchanged entries after a move and recalculates only edited entries', function()
    local describe_date, calls = virt.describe, 0
    virt.describe = function(date)
      calls = calls + 1
      return describe_date(date)
    end
    local ok, err = pcall(function()
      vim.api.nvim_buf_set_lines(bufnr, 0, 0, false, { '* Notes', 'An unrelated edit' })
      virt.refresh(bufnr)
      H.eq(0, calls)
      H.eq('→ 14:00-16:30 CDT', marks(bufnr)[4])
      vim.api.nvim_buf_set_lines(bufnr, 7, 7, false, { 'Also <2030-03-05 Tue 18:00>' })
      virt.refresh(bufnr)
      H.eq(2, calls)
      H.eq('→ 12:00 CST', marks(bufnr)[8])
      H.eq('→ 20:50-04:15+1 CST', marks(bufnr)[15])
      vim.api.nvim_buf_set_lines(bufnr, 7, 8, false, {})
      vim.api.nvim_buf_set_lines(bufnr, 0, 2, false, {})
    end)
    virt.describe = describe_date
    if not ok then
      error(err)
    end
  end)

  it('removes the annotation when the TIMEZONE property is removed', function()
    vim.api.nvim_buf_set_lines(bufnr, 3, 4, false, { '  :NOTE: none' })
    vim.cmd('silent write')
    virt.refresh(bufnr)
    H.eq(nil, marks(bufnr)[2])
    vim.cmd('bwipeout!')
  end)

  it('refresh on a buffer without a file is harmless', function()
    vim.cmd('enew')
    virt.refresh()
    vim.cmd('bwipeout!')
  end)
end)

describe('TODO keyword colours can be read', function()
  local colors = require('orgmode.colors')
  local saved = {}
  local groups = { 'Normal', 'Error', 'ErrorMsg', 'WarningMsg', 'diffAdded', 'DiffAdd' }

  local function with_scheme(background, setup, fn)
    for _, name in ipairs(groups) do
      saved[name] = vim.api.nvim_get_hl(0, { name = name })
    end
    local saved_background = vim.o.background
    vim.o.background = background
    for _, name in ipairs(groups) do
      vim.api.nvim_set_hl(0, name, {})
    end
    for name, value in pairs(setup) do
      vim.api.nvim_set_hl(0, name, value)
    end
    local ok, err = pcall(fn)
    vim.o.background = saved_background
    for _, name in ipairs(groups) do
      vim.api.nvim_set_hl(0, name, saved[name])
    end
    if not ok then error(err, 0) end
  end

  it('contrast: black on white is 21, a colour on itself is 1', function()
    H.eq(21, math.floor(colors.contrast('#000000', '#ffffff') + 0.5))
    H.eq(1, colors.contrast('#273923', '#273923'))
    H.ok(colors.contrast('#273923', '#000000') < 2)
  end)

  it('a scheme whose DiffAdd is only a dark background (lunaperche): DONE is not that dark green', function()
    with_scheme('dark', { Normal = { fg = '#c6c6c6', bg = '#000000' }, DiffAdd = { bg = '#273923' } }, function()
      local done = colors.get_todo_keywords_colors().DONE.gui
      H.eq('#5fd75f', done)
      H.ok(colors.contrast(done, '#000000') >= 3)
    end)
  end)

  it('a readable colour of the scheme is kept', function()
    with_scheme('dark', { Normal = { fg = '#c6c6c6', bg = '#000000' }, diffAdded = { fg = '#87d787' } }, function()
      H.eq('#87d787', colors.get_todo_keywords_colors().DONE.gui)
    end)
  end)

  it('on a light background the replacement is dark', function()
    with_scheme('light', { Normal = { fg = '#000000', bg = '#ffffff' }, DiffAdd = { bg = '#e4ffe4' } }, function()
      local done = colors.get_todo_keywords_colors().DONE.gui
      H.eq('#008700', done)
      H.ok(colors.contrast(done, '#ffffff') >= 3)
    end)
  end)

  it('a scheme that leaves the background to the terminal: the background option decides', function()
    with_scheme('dark', { DiffAdd = { bg = '#273923' } }, function()
      H.eq('#000000', colors.background())
      H.eq('#5fd75f', colors.get_todo_keywords_colors().DONE.gui)
    end)
    with_scheme('light', { DiffAdd = { bg = '#e4ffe4' } }, function()
      H.eq('#ffffff', colors.background())
      H.eq('#008700', colors.get_todo_keywords_colors().DONE.gui)
    end)
  end)

  it('TODO and the warning colour are checked the same way', function()
    with_scheme('dark', { Normal = { bg = '#000000' }, Error = { bg = '#300000' }, WarningMsg = { bg = '#302000' } }, function()
      local c = colors.get_todo_keywords_colors()
      H.eq('#ff5f5f', c.TODO.gui)
      H.ok(colors.contrast(c.warning.gui, '#000000') >= 3)
      H.ok(colors.contrast(c.deadline.gui, '#000000') >= 3)
    end)
  end)
end)
