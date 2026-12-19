-- Agenda bulk actions: mark entries, then do one thing to all of them.
local H = require('helpers')
local Bulk = require('orgmode.agenda.bulk')
local Date = require('orgmode.objects.date')

local doc = table.concat({
  '#+CATEGORY: work',                                        -- 1
  '* TODO Alpha',                                            -- 2
  '  SCHEDULED: <2030-03-04 Mon>',                           -- 3
  '* TODO Beta :old:',                                       -- 4
  '  SCHEDULED: <2030-03-05 Tue 10:00>',                     -- 5
  '* NEXT Gamma',                                            -- 6
  '  DEADLINE: <2030-03-06 Wed> SCHEDULED: <2030-03-05 Tue>', -- 7
  '  Body of gamma.',                                        -- 8
  '** TODO Gamma child',                                     -- 9
  '   SCHEDULED: <2030-03-06 Wed>',                          -- 10
  '* Meeting notes',                                         -- 11
  '  <2030-03-07 Thu 14:00>',                                -- 12
  '* TODO Delta',                                            -- 13
  '  SCHEDULED: <2030-03-08 Fri>',                           -- 14
  '* TODO Weekly review',                                    -- 15
  '  SCHEDULED: <2030-03-08 Fri +1w>',                       -- 16
  '* Projects',                                              -- 17
  '** TODO Existing child',                                  -- 18
  '',
}, '\n')

local other = table.concat({
  '#+CATEGORY: home',
  '* TODO Epsilon',
  '  SCHEDULED: <2030-03-04 Mon>',
  '* Someday',
  '** Old idea',
  '',
}, '\n')

local week = '2030-03-04'

local function agenda_lines()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

--- Row of the first agenda line matching PATTERN (the Nth with `nth`).
local function row(pattern, nth)
  local seen = 0
  for i, line in ipairs(agenda_lines()) do
    if line:find(pattern) then
      seen = seen + 1
      if seen == (nth or 1) then
        return i
      end
    end
  end
end

local function open(files)
  local config = require('orgmode.config').opts
  H.close_agenda()
  local saved = config.org_agenda_skip_function
  config.org_agenda_skip_function = nil
  require('orgmode').files:load(true):wait(20000)
  require('orgmode.api.agenda').agenda({ span = 'week', from = week, org_agenda_files = files })
  vim.wait(5000, function() return vim.bo.filetype == 'orgagenda' end, 20)
  config.org_agenda_skip_function = saved
  H.eq('orgagenda', vim.bo.filetype)
  return require('orgmode').agenda
end

--- Mark the lines matching PATTERNS, in that order.
local function mark(agenda, patterns)
  for _, pattern in ipairs(patterns) do
    local r = row(pattern)
    H.ok(r, 'no agenda line matches ' .. pattern .. '\n' .. table.concat(agenda_lines(), '\n'))
    agenda:bulk_mark(r, r)
  end
end

local function act(agenda, key, arg)
  local report = agenda:bulk_action(key, arg):wait(20000)
  vim.wait(100)
  return report
end

local function finish()
  vim.cmd('silent! wall')
  H.close_agenda()
  vim.cmd('silent! %bwipeout!')
end

local function ref(filename, title, start_line, id)
  return { filename = filename, title = title, start_line = start_line, id = id }
end

describe('agenda bulk: the list of marks', function()
  it('an entry is marked once', function()
    local marks = {}
    H.eq(true, Bulk.mark(marks, ref('a.org', 'One', 3)))
    H.eq(false, Bulk.mark(marks, ref('a.org', 'One', 3)))
    H.eq(1, #marks)
  end)

  it('entries with the same title are told apart by their line', function()
    local marks = {}
    Bulk.mark(marks, ref('a.org', 'One', 3))
    H.eq(true, Bulk.mark(marks, ref('a.org', 'One', 9)))
    H.eq(2, Bulk.index_of(marks, ref('a.org', 'One', 9)))
    H.eq(nil, Bulk.index_of(marks, ref('b.org', 'One', 9)))
  end)

  it('an entry with an ID is the same entry on any line and under any title', function()
    local marks = {}
    Bulk.mark(marks, ref('a.org', 'One', 3, 'abc'))
    H.eq(1, Bulk.index_of(marks, ref('a.org', 'Renamed', 30, 'abc')))
    H.eq(nil, Bulk.index_of(marks, ref('a.org', 'One', 3)))
    H.eq(nil, Bulk.index_of(marks, ref('a.org', 'One', 3, 'xyz')))
  end)

  it('a mark is a copy: changing the reference later does not change it', function()
    local marks, r = {}, ref('a.org', 'One', 3)
    Bulk.mark(marks, r)
    r.title = 'Changed'
    H.eq('One', marks[1].title)
  end)

  it('unmark removes only the entry given', function()
    local marks = {}
    Bulk.mark(marks, ref('a.org', 'One', 3))
    Bulk.mark(marks, ref('a.org', 'Two', 5))
    H.eq(true, Bulk.unmark(marks, ref('a.org', 'One', 3)))
    H.eq(false, Bulk.unmark(marks, ref('a.org', 'One', 3)))
    H.eq({ ref('a.org', 'Two', 5) }, marks)
  end)
end)

describe('agenda bulk: finding the entry of a mark again', function()
  local function entries(list)
    return vim.tbl_map(function(item)
      return { ref = ref('a.org', item[1], item[2], item[3]), headline = item[1] .. '@' .. item[2] }
    end, list)
  end

  it('same title on the same line', function()
    H.eq('One@3', (Bulk.resolve(ref('a.org', 'One', 3), entries({ { 'One', 3 }, { 'One', 9 } }))))
  end)

  it('moved, and the title is unique', function()
    H.eq('One@7', (Bulk.resolve(ref('a.org', 'One', 3), entries({ { 'Zero', 3 }, { 'One', 7 } }))))
  end)

  it('moved, and two entries have the title: neither is chosen', function()
    local headline, reason = Bulk.resolve(ref('a.org', 'One', 3), entries({ { 'One', 5 }, { 'One', 9 } }))
    H.eq(nil, headline)
    H.ok(reason:find('same title'))
  end)

  it('gone', function()
    local headline, reason = Bulk.resolve(ref('a.org', 'One', 3), entries({ { 'Two', 3 } }))
    H.eq(nil, headline)
    H.eq('not found', reason)
  end)

  it('by ID, whatever the title and line', function()
    H.eq('New name@40', (Bulk.resolve(ref('a.org', 'One', 3, 'abc'),
      entries({ { 'One', 3, 'other' }, { 'New name', 40, 'abc' } }))))
  end)

  it('by ID, and the ID is gone: not the entry that now has the title', function()
    H.eq(nil, (Bulk.resolve(ref('a.org', 'One', 3, 'abc'), entries({ { 'One', 3 } }))))
  end)
end)

describe('agenda bulk: the report', function()
  it('counts and singular', function()
    H.eq({ 'Bulk todo: 1 entry changed' }, Bulk.describe({ action = 'todo', done = { 'a' }, unchanged = {}, failed = {} }))
    H.eq({ 'Bulk todo: 2 entries changed, 1 entry already so' },
      Bulk.describe({ action = 'todo', done = { 'a', 'b' }, unchanged = { 'c' }, failed = {} }))
  end)

  it('lists what was not done, with the reason', function()
    H.eq({ 'Bulk archive: 0 entries changed', '  not done: Old (not found)' },
      Bulk.describe({ action = 'archive', done = {}, unchanged = {}, failed = { { title = 'Old', reason = 'not found' } } }))
  end)
end)

describe('agenda bulk: the keyword typed at the prompt', function()
  local keywords = { 'NEXT', 'TODO', 'WAITING', 'SOMEDAY', 'WORKING', 'DONE', 'CANCELLED' }

  it('itself, in any case', function()
    H.eq('DONE', (Bulk.match_keyword('DONE', keywords)))
    H.eq('DONE', (Bulk.match_keyword(' done ', keywords)))
  end)

  it('the only keyword that starts with it', function()
    H.eq('WAITING', (Bulk.match_keyword('wai', keywords)))
    H.eq('CANCELLED', (Bulk.match_keyword('c', keywords)))
  end)

  it('a whole keyword wins over a longer one that starts with it', function()
    H.eq('DO', (Bulk.match_keyword('do', { 'DO', 'DONE' })))
  end)

  it('a beginning that fits two is refused, naming both', function()
    local keyword, message = Bulk.match_keyword('w', keywords)
    H.eq(nil, keyword)
    H.eq('"w" can be WAITING or WORKING', message)
  end)

  it('anything else is refused', function()
    local keyword, message = Bulk.match_keyword('finished', keywords)
    H.eq(nil, keyword)
    H.eq('"finished" is not a TODO keyword', message)
  end)

  it('empty means no keyword', function()
    H.eq('', (Bulk.match_keyword('  ', keywords)))
  end)

  it('completion offers the keywords that start with what was typed', function()
    H.eq({ 'WAITING', 'WORKING' }, Bulk.complete_todo('w'))
    H.eq({}, Bulk.complete_todo('zz'))
  end)
end)

describe('agenda bulk: marking', function()
  local path = H.tmp_org(doc)

  it('m marks the entry at the cursor, shows > and goes to the next line', function()
    local agenda = open({ path })
    local r = row('Alpha')
    vim.api.nvim_win_set_cursor(0, { r, 0 })
    vim.cmd('normal m')
    H.eq(1, #agenda.marks)
    H.eq('Alpha', agenda.marks[1].title)
    H.eq({ r }, Bulk.shown(0))
    H.eq(r + 1, vim.fn.line('.'))
    local mark = vim.api.nvim_buf_get_extmarks(0, -1, { r - 1, 0 }, { r - 1, -1 }, { details = true })
    local found = false
    for _, m in ipairs(mark) do
      found = found or (m[4].virt_text and m[4].virt_text[1][1] == '>' and m[4].virt_text_pos == 'overlay')
    end
    H.ok(found, vim.inspect(mark))
  end)

  it('the text of the line is not changed', function()
    open({ path })
    local before = agenda_lines()
    vim.api.nvim_win_set_cursor(0, { row('Alpha'), 0 })
    vim.cmd('normal m')
    H.eq(before, agenda_lines())
    H.eq(false, vim.bo.modifiable)
  end)

  it('marking twice keeps one mark', function()
    local agenda = open({ path })
    local r = row('Alpha')
    agenda:bulk_mark(r, r)
    agenda:bulk_mark(r, r)
    H.eq(1, #agenda.marks)
  end)

  it('an entry on two agenda lines is marked on both', function()
    local agenda = open({ path })
    local scheduled, deadline = row('Scheduled:.*Gamma$'), row('Deadline:.*Gamma$')
    H.ok(scheduled and deadline, table.concat(agenda_lines(), '\n'))
    agenda:bulk_mark(deadline, deadline)
    H.eq(1, #agenda.marks)
    local shown = Bulk.shown(0)
    H.ok(vim.tbl_contains(shown, scheduled) and vim.tbl_contains(shown, deadline), vim.inspect(shown))
  end)

  it('a day line has nothing to mark, and the cursor still moves on', function()
    local agenda = open({ path })
    local r = row('^Monday')
    vim.api.nvim_win_set_cursor(0, { r, 0 })
    vim.cmd('normal m')
    H.eq(0, #agenda.marks)
    H.eq(r + 1, vim.fn.line('.'))
  end)

  it('a count marks that many lines', function()
    local agenda = open({ path })
    local r = row('^Tuesday')
    vim.api.nvim_win_set_cursor(0, { r, 0 })
    vim.cmd('normal 3m')
    local titles = vim.tbl_map(function(m) return m.title end, agenda.marks)
    table.sort(titles)
    H.eq({ 'Beta', 'Gamma' }, titles)
    H.eq(r + 3, vim.fn.line('.'))
  end)

  it('a selection marks its lines and the cursor stays', function()
    local agenda = open({ path })
    local first, last = row('^Monday'), row('^Wednesday')
    vim.api.nvim_win_set_cursor(0, { first, 0 })
    vim.cmd(('normal V%dGm'):format(last))
    local titles = vim.tbl_map(function(m) return m.title end, agenda.marks)
    table.sort(titles)
    H.eq({ 'Alpha', 'Beta', 'Gamma' }, titles)
    H.eq('n', vim.fn.mode())
    H.eq(last, vim.fn.line('.'))
  end)

  it('u removes the mark of the entry, U all of them', function()
    local agenda = open({ path })
    mark(agenda, { 'Alpha', 'Beta', 'Delta' })
    H.eq(3, #agenda.marks)
    vim.api.nvim_win_set_cursor(0, { row('Beta'), 0 })
    vim.cmd('normal u')
    H.eq({ 'Alpha', 'Delta' }, vim.tbl_map(function(m) return m.title end, agenda.marks))
    H.eq(2, #Bulk.shown(0))
    vim.cmd('normal U')
    H.eq({}, agenda.marks)
    H.eq({}, Bulk.shown(0))
  end)

  it('u on an entry that is not marked does nothing', function()
    local agenda = open({ path })
    mark(agenda, { 'Alpha' })
    vim.api.nvim_win_set_cursor(0, { row('Delta'), 0 })
    vim.cmd('normal u')
    H.eq(1, #agenda.marks)
  end)

  it('marks stay through a reload and through another week and back', function()
    local agenda = open({ path })
    mark(agenda, { 'Alpha', 'Delta' })
    agenda:redo('mapping', true):wait(20000)
    H.eq({ row('Alpha'), row('Delta') }, Bulk.shown(0))
    agenda:advance_span(1)
    vim.wait(5000, function() return row('Weekly review') ~= nil and row('Alpha') == nil end, 20)
    H.eq({}, Bulk.shown(0))
    H.eq(2, #agenda.marks)
    agenda:advance_span(-1)
    vim.wait(5000, function() return row('Alpha') ~= nil end, 20)
    H.eq({ row('Alpha'), row('Delta') }, Bulk.shown(0))
  end)

  it('a mark stays when its entry is changed from the agenda (the line is redrawn)', function()
    local copy = H.tmp_org(doc)
    local agenda = open({ copy })
    mark(agenda, { 'Delta' })
    vim.api.nvim_win_set_cursor(0, { row('Delta'), 0 })
    agenda:priority_up()
    -- (the entry is edited in a window of its own, which is current for a moment)
    H.ok(vim.wait(5000, function()
      return vim.bo.filetype == 'orgagenda' and row('Scheduled:.*%[#%u%] Delta') ~= nil
    end, 20), table.concat(agenda_lines(), '\n'))
    H.eq({ row('Delta') }, Bulk.shown(0))
    finish()
  end)

  it('a new agenda starts without marks', function()
    local agenda = open({ path })
    mark(agenda, { 'Alpha' })
    agenda = open({ path })
    H.eq({}, agenda.marks)
    H.eq({}, Bulk.shown(0))
  end)

  it('B without marks says so and changes nothing', function()
    local agenda = open({ path })
    H.eq(nil, agenda:bulk_action('t', 'DONE'):wait(5000))
    H.eq(doc, H.read(path))
  end)

  it('an unknown action key cancels', function()
    local agenda = open({ path })
    mark(agenda, { 'Alpha' })
    H.eq(nil, agenda:bulk_action('?'):wait(5000))
    H.eq(1, #agenda.marks)
    H.eq(doc, H.read(path))
  end)

  it('the keys are mapped in the agenda and listed in its help', function()
    open({ path })
    for _, key in ipairs({ 'm', 'u', 'U', 'B' }) do
      H.ok(vim.fn.maparg(key, 'n') ~= '', key .. ' is not mapped')
    end
    H.ok(vim.fn.maparg('m', 'x') ~= '' and vim.fn.maparg('u', 'x') ~= '')
    local content = table.concat(require('orgmode.objects.help').prepare_content('agenda'), '\n')
    H.ok(content:find('__Several entries at once__', 1, true), content)
    H.ok(content:find('`B%s*` %- Act on all marked entries'), content)
    finish()
  end)
end)

describe('agenda bulk: todo state (vs Emacs)', function()
  it('three entries become DONE, with the same log lines', function()
    local emacs_path, nvim_path = H.tmp_org(doc), H.tmp_org(doc)
    H.emacs({ emacs_path, '--eval', '(oracle-todo-many (list 2 4 13) "DONE")' })
    local agenda = open({ nvim_path })
    mark(agenda, { 'Alpha', 'Beta', 'Delta' })
    local report = act(agenda, 't', 'DONE')
    finish()
    H.eq({ 'Alpha', 'Beta', 'Delta' }, report.done)
    H.eq({}, report.failed)
    H.eq(H.mask_now(H.read(emacs_path)), H.mask_now(H.read(nvim_path)))
    H.ok(H.read(nvim_path):find('* DONE Alpha', 1, true))
  end)

  it('marked from the bottom up gives the same file', function()
    local emacs_path, nvim_path = H.tmp_org(doc), H.tmp_org(doc)
    H.emacs({ emacs_path, '--eval', '(oracle-todo-many (list 13 4 2) "WAITING")' })
    local agenda = open({ nvim_path })
    mark(agenda, { 'Delta', 'Beta', 'Alpha' })
    act(agenda, 't', 'WAITING')
    finish()
    H.eq(H.mask_now(H.read(emacs_path)), H.mask_now(H.read(nvim_path)))
  end)

  it('a blocked parent stays as it was, its child is done, as in Emacs', function()
    local emacs_path, nvim_path = H.tmp_org(doc), H.tmp_org(doc)
    H.emacs({ emacs_path, '--eval', '(oracle-todo-many (list 6 9) "DONE")' })
    local agenda = open({ nvim_path })
    mark(agenda, { 'Scheduled:.*Gamma$', 'Gamma child' })
    local report = act(agenda, 't', 'DONE')
    finish()
    H.eq(H.mask_now(H.read(emacs_path)), H.mask_now(H.read(nvim_path)))
    H.ok(H.read(nvim_path):find('* NEXT Gamma', 1, true))
    H.eq({ 'Gamma child' }, report.done)
    H.eq({ 'Gamma' }, report.unchanged)
  end)

  it('a repeating entry moves to its next date', function()
    local emacs_path, nvim_path = H.tmp_org(doc), H.tmp_org(doc)
    H.emacs({ emacs_path, '--eval', '(oracle-todo-many (list 15 13) "DONE")' })
    local agenda = open({ nvim_path })
    mark(agenda, { 'Weekly review', 'Delta' })
    local report = act(agenda, 't', 'DONE')
    finish()
    H.eq(H.mask_now(H.read(emacs_path)), H.mask_now(H.read(nvim_path)))
    H.eq({ 'Weekly review', 'Delta' }, report.done)
  end)

  it('an entry already in the state is counted as unchanged and not logged again', function()
    local nvim_path = H.tmp_org(doc)
    local agenda = open({ nvim_path })
    mark(agenda, { 'Alpha', 'Scheduled:.*Gamma$' })
    local report = act(agenda, 't', 'NEXT')
    finish()
    H.eq({ 'Alpha' }, report.done)
    H.eq({ 'Gamma' }, report.unchanged)
    local text = H.read(nvim_path)
    H.ok(text:find('* NEXT Alpha', 1, true))
    H.ok(text:find('* NEXT Gamma\n  DEADLINE: <2030-03-06 Wed> SCHEDULED: <2030-03-05 Tue>\n  Body of gamma.', 1, true), text)
  end)

  it('an empty state removes the keyword', function()
    local emacs_path, nvim_path = H.tmp_org(doc), H.tmp_org(doc)
    H.emacs({ emacs_path, '--eval', '(oracle-todo-many (list 2 13) "")' })
    local agenda = open({ nvim_path })
    mark(agenda, { 'Alpha', 'Delta' })
    act(agenda, 't', '')
    finish()
    H.eq(H.mask_now(H.read(emacs_path)), H.mask_now(H.read(nvim_path)))
    H.ok(H.read(nvim_path):find('\n* Delta\n', 1, true))
  end)

  it('a word that is not a keyword changes nothing', function()
    local nvim_path = H.tmp_org(doc)
    local agenda = open({ nvim_path })
    mark(agenda, { 'Alpha' })
    local report = act(agenda, 't', 'FINISHED')
    finish()
    H.eq(doc, H.read(nvim_path))
    H.eq({}, report.done)
  end)

  it('the marks are gone afterwards and the agenda shows the new states', function()
    local nvim_path = H.tmp_org(doc)
    local agenda = open({ nvim_path })
    mark(agenda, { 'Alpha', 'Delta' })
    act(agenda, 't', 'WAITING')
    H.eq({}, agenda.marks)
    H.eq({}, Bulk.shown(0))
    H.ok(row('WAITING Alpha') and row('WAITING Delta'), table.concat(agenda_lines(), '\n'))
    H.eq('orgagenda', vim.bo.filetype)
    finish()
  end)

  it('entries of two files', function()
    local a, b = H.tmp_org(doc), H.tmp_org(other)
    local agenda = open({ a, b })
    mark(agenda, { 'Epsilon', 'Alpha' })
    local report = act(agenda, 't', 'NEXT')
    finish()
    H.eq({ 'Epsilon', 'Alpha' }, report.done)
    H.ok(H.read(a):find('* NEXT Alpha', 1, true))
    H.ok(H.read(b):find('* NEXT Epsilon', 1, true))
  end)
end)

describe('agenda bulk: tags (vs Emacs)', function()
  it('adds a tag to every marked entry, once', function()
    local emacs_path, nvim_path = H.tmp_org(doc), H.tmp_org(doc)
    H.emacs({ emacs_path, '--eval', '(oracle-tag-many (list 2 4 11) "old" t)' })
    local agenda = open({ nvim_path })
    mark(agenda, { 'Alpha', 'Beta', 'Meeting notes' })
    local report = act(agenda, '+', 'old')
    finish()
    local function tags(text)
      local out = {}
      for line in text:gmatch('[^\n]+') do
        if line:match('^%*') then
          table.insert(out, (line:gsub('%s+', ' ')))
        end
      end
      return out
    end
    H.eq(tags(H.read(emacs_path)), tags(H.read(nvim_path)))
    H.eq({ 'Alpha', 'Meeting notes' }, report.done)
    H.eq({ 'Beta' }, report.unchanged)
  end)

  it('removes a tag where it is, and leaves other tags', function()
    local text = doc:gsub('%* TODO Alpha', '* TODO Alpha :old:keep:', 1)
    local nvim_path = H.tmp_org(text)
    local agenda = open({ nvim_path })
    mark(agenda, { 'Alpha', 'Beta', 'Delta' })
    local report = act(agenda, '-', 'old')
    finish()
    local result = H.read(nvim_path)
    H.ok(result:find('%* TODO Alpha%s+:keep:\n'), result)
    H.ok(result:find('\n* TODO Beta\n', 1, true), result)
    H.eq({ 'Alpha', 'Beta' }, report.done)
    H.eq({ 'Delta' }, report.unchanged)
  end)
end)

describe('agenda bulk: schedule and deadline (vs Emacs)', function()
  -- Logging of date changes is tested in plan_spec; here it is off, as it is
  -- in Emacs by default, so that nothing asks for a note.
  local config = require('orgmode.config').opts
  local saved = { config.org_log_reschedule, config.org_log_redeadline }
  config.org_log_reschedule, config.org_log_redeadline = false, false

  it('the same new scheduled date for all', function()
    local emacs_path, nvim_path = H.tmp_org(doc), H.tmp_org(doc)
    H.emacs({ emacs_path, '--eval', '(oracle-schedule-many (list 2 4 11) "2030-04-01")' })
    local agenda = open({ nvim_path })
    mark(agenda, { 'Alpha', 'Beta', 'Meeting notes' })
    local report = act(agenda, 's', { date = Date.from_string('2030-04-01') })
    finish()
    H.eq(H.mask_now(H.read(emacs_path)), H.mask_now(H.read(nvim_path)))
    H.eq(3, #report.done)
  end)

  it('a deadline for entries with and without one', function()
    local emacs_path, nvim_path = H.tmp_org(doc), H.tmp_org(doc)
    H.emacs({ emacs_path, '--eval', '(oracle-deadline-many (list 6 13) "2030-05-02")' })
    local agenda = open({ nvim_path })
    mark(agenda, { 'Deadline:.*Gamma$', 'Delta' })
    act(agenda, 'd', { date = Date.from_string('2030-05-02') })
    finish()
    H.eq(H.mask_now(H.read(emacs_path)), H.mask_now(H.read(nvim_path)))
  end)

  it('removing the scheduled date', function()
    local emacs_path, nvim_path = H.tmp_org(doc), H.tmp_org(doc)
    H.emacs({ emacs_path, '--eval', '(oracle-schedule-many (list 2 13) nil)' })
    local agenda = open({ nvim_path })
    mark(agenda, { 'Alpha', 'Delta', 'Meeting notes' })
    local report = act(agenda, 's', { cleared = true })
    finish()
    H.eq(H.mask_now(H.read(emacs_path)), H.mask_now(H.read(nvim_path)))
    H.eq({ 'Alpha', 'Delta' }, report.done)
    H.eq({ 'Meeting notes' }, report.unchanged)
  end)

  it('a change of date is logged as configured, once per entry', function()
    config.org_log_reschedule = 'time'
    local emacs_path, nvim_path = H.tmp_org(doc), H.tmp_org(doc)
    H.emacs({ emacs_path, '--eval',
      "(progn (setq org-log-reschedule 'time) (oracle-schedule-many (list 2 13) \"2030-04-01\"))" })
    local agenda = open({ nvim_path })
    mark(agenda, { 'Alpha', 'Delta' })
    act(agenda, 's', { date = Date.from_string('2030-04-01') })
    finish()
    config.org_log_reschedule = false
    H.eq(H.mask_now(H.read(emacs_path)), H.mask_now(H.read(nvim_path)))
    local _, count = H.read(nvim_path):gsub('Rescheduled from', '')
    H.eq(2, count)
  end)

  it('(the logging settings are put back)', function()
    config.org_log_reschedule, config.org_log_redeadline = saved[1], saved[2]
  end)
end)

describe('agenda bulk: archive (vs Emacs)', function()
  local function neutral(s, path)
    s = s:gsub(vim.pesc(path), 'FILE')
    return (s:gsub('(:ARCHIVE_CATEGORY: )' .. vim.pesc(vim.fn.fnamemodify(path, ':t:r')) .. '\n', '%1NAME\n'))
  end

  local function compare(lines, patterns)
    local emacs_path, nvim_path = H.tmp_org(doc), H.tmp_org(doc)
    H.emacs({ emacs_path, '--eval', ('(oracle-archive-many (list %s))'):format(table.concat(lines, ' ')) })
    local agenda = open({ nvim_path })
    mark(agenda, patterns)
    local report = act(agenda, '$', true)
    finish()
    H.eq(H.read(emacs_path), H.read(nvim_path), 'source file differs')
    H.eq(neutral(H.mask_archive_time(H.read(emacs_path .. '_archive')), emacs_path),
      neutral(H.mask_archive_time(H.read(nvim_path .. '_archive')), nvim_path), 'archive file differs')
    return report, H.read(nvim_path), H.read(nvim_path .. '_archive')
  end

  it('two entries, in the order they were marked', function()
    local report, source, archive = compare({ 2, 13 }, { 'Alpha', 'Delta' })
    H.eq({ 'Alpha', 'Delta' }, report.done)
    H.ok(not source:find('Alpha') and not source:find('Delta'))
    H.ok(archive:find('Alpha') < archive:find('Delta'))
  end)

  it('marked from the bottom up: the later entry is archived first', function()
    local _, _, archive = compare({ 13, 4, 2 }, { 'Delta', 'Beta', 'Alpha' })
    H.ok(archive:find('Delta') < archive:find('Beta') and archive:find('Beta') < archive:find('Alpha'))
  end)

  it('an entry with a subtree takes it along', function()
    local _, source, archive = compare({ 6, 2 }, { 'Scheduled:.*Gamma$', 'Alpha' })
    H.ok(not source:find('Gamma child'))
    H.ok(archive:find('Gamma child'))
  end)

  it('a parent and its child, parent first: the child went with it and is reported', function()
    local nvim_path = H.tmp_org(doc)
    local agenda = open({ nvim_path })
    mark(agenda, { 'Scheduled:.*Gamma$', 'Gamma child', 'Alpha' })
    local report = act(agenda, '$', true)
    finish()
    H.eq({ 'Gamma', 'Alpha' }, report.done)
    H.eq({ { title = 'Gamma child', reason = 'removed by an earlier step' } }, report.failed)
    local source = H.read(nvim_path)
    H.ok(not source:find('Gamma') and not source:find('Alpha'))
    -- the entry that took the place of the child is still there
    H.ok(source:find('* Meeting notes', 1, true), source)
    H.ok(source:find('* TODO Beta', 1, true) and source:find('* TODO Delta', 1, true))
  end)
end)

describe('agenda bulk: the entry that takes the place of a removed one', function()
  it('two entries with the same title, one after the other: archiving the first twice does not take the second', function()
    local text = '* TODO Twin\n  SCHEDULED: <2030-03-04 Mon>\n* TODO Twin\n  SCHEDULED: <2030-03-05 Tue>\n* TODO Last\n'
    local nvim_path = H.tmp_org(text)
    local agenda = open({ nvim_path })
    local first = row('Twin')
    agenda:bulk_mark(first, first)
    -- the same entry a second time, as a mark of its own (an agenda that listed it under another line)
    table.insert(agenda.marks, { filename = nvim_path, title = 'Twin', start_line = 1, id = 'same-entry' })
    agenda.marks[2].id = nil
    local report = act(agenda, '$', true)
    finish()
    H.eq({ 'Twin' }, report.done)
    H.eq(1, #report.failed)
    H.eq('* TODO Twin\n  SCHEDULED: <2030-03-05 Tue>\n* TODO Last\n', H.read(nvim_path))
  end)
end)

describe('agenda bulk: refile (vs Emacs)', function()
  it('under a heading of the same file', function()
    local emacs_path, nvim_path = H.tmp_org(doc), H.tmp_org(doc)
    H.emacs({ emacs_path, '--eval', ('(oracle-refile-many (list 2 13) "%s" "Projects")'):format(emacs_path) })
    local agenda = open({ nvim_path })
    mark(agenda, { 'Alpha', 'Delta' })
    local report = act(agenda, 'r', { filename = nvim_path, title = 'Projects' })
    finish()
    H.eq(H.read(emacs_path), H.read(nvim_path))
    H.eq({ 'Alpha', 'Delta' }, report.done)
  end)

  it('under a heading of another file', function()
    local emacs_path, nvim_path = H.tmp_org(doc), H.tmp_org(doc)
    local emacs_other, nvim_other = H.tmp_org(other), H.tmp_org(other)
    -- (entries without tags: Emacs aligns the tags of an entry whose level changes, which is not done here)
    H.emacs({ emacs_path, '--eval', ('(oracle-refile-many (list 13 2) "%s" "Someday")'):format(emacs_other) })
    local agenda = open({ nvim_path, nvim_other })
    mark(agenda, { 'Delta', 'Alpha' })
    act(agenda, 'r', { filename = nvim_other, title = 'Someday' })
    finish()
    H.eq(H.read(emacs_path), H.read(nvim_path), 'source file differs')
    H.eq(H.read(emacs_other), H.read(nvim_other), 'target file differs')
  end)

  it('an entry cannot go under itself; the others still go', function()
    local nvim_path = H.tmp_org(doc)
    local agenda = open({ nvim_path })
    mark(agenda, { 'Scheduled:.*Gamma$', 'Alpha' })
    local report = act(agenda, 'r', { filename = nvim_path, title = 'Gamma' })
    finish()
    H.eq({ 'Alpha' }, report.done)
    H.eq('Gamma', report.failed[1].title)
    H.ok(report.failed[1].reason:find('into itself'))
    local text = H.read(nvim_path)
    H.ok(text:find('** TODO Alpha', 1, true), text)
    H.ok(text:find('* NEXT Gamma', 1, true))
  end)

  it('a target heading that does not exist: nothing moves', function()
    local nvim_path = H.tmp_org(doc)
    local agenda = open({ nvim_path })
    mark(agenda, { 'Alpha', 'Delta' })
    local report = act(agenda, 'r', { filename = nvim_path, title = 'Nowhere' })
    finish()
    H.eq(doc, H.read(nvim_path))
    H.eq(2, #report.failed)
  end)
end)

describe('agenda bulk: files that changed after marking', function()
  it('lines added above a marked entry: the entry is still the one acted on', function()
    local nvim_path = H.tmp_org(doc)
    local agenda = open({ nvim_path })
    mark(agenda, { 'Delta' })
    H.write(nvim_path, '* New first entry\n  With a body.\n' .. doc)
    local report = act(agenda, 't', 'DONE')
    finish()
    H.eq({ 'Delta' }, report.done)
    local text = H.read(nvim_path)
    H.ok(text:find('* DONE Delta', 1, true), text)
    H.ok(text:find('* TODO Alpha', 1, true))
  end)

  it('the entry was deleted: reported, nothing else touched', function()
    local nvim_path = H.tmp_org(doc)
    local agenda = open({ nvim_path })
    mark(agenda, { 'Delta', 'Alpha' })
    local without = doc:gsub('%* TODO Delta\n  SCHEDULED: <2030%-03%-08 Fri>\n', '')
    H.write(nvim_path, without)
    local report = act(agenda, 't', 'DONE')
    finish()
    H.eq({ 'Alpha' }, report.done)
    H.eq({ { title = 'Delta', reason = 'not found' } }, report.failed)
    H.ok(H.read(nvim_path):find('* DONE Alpha', 1, true))
  end)

  it('an unsaved buffer of the file is changed but not saved', function()
    local nvim_path = H.tmp_org(doc)
    vim.cmd('edit ' .. vim.fn.fnameescape(nvim_path))
    local buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, { '* Typed and not saved' })
    local agenda = open({ nvim_path })
    mark(agenda, { 'Alpha' })
    local report = act(agenda, 't', 'DONE')
    H.eq({ 'Alpha' }, report.done)
    H.eq(doc, H.read(nvim_path))
    H.eq(true, vim.bo[buf].modified)
    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
    H.ok(text:find('* DONE Alpha', 1, true) and text:find('* Typed and not saved', 1, true))
    H.close_agenda()
    vim.cmd('silent! %bwipeout!')
  end)

  it('a file that was not open is not left open', function()
    local nvim_path = H.tmp_org(doc)
    local agenda = open({ nvim_path })
    mark(agenda, { 'Alpha' })
    act(agenda, 't', 'DONE')
    local bufnr = vim.fn.bufnr(nvim_path)
    H.ok(bufnr == -1 or not vim.api.nvim_buf_is_loaded(bufnr), 'the file stayed loaded')
    finish()
  end)
end)
