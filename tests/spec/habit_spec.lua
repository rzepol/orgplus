-- Habits: the graph and its colours against org-habit, and the agenda rules.
local H = require('tests.helpers')
local Habit = require('orgmode.agenda.habit')
local config = require('orgmode.config')

local letters = {
  clear = 'c', clear_future = 'C', ready = 'r', ready_future = 'R',
  alert = 'a', alert_future = 'A', overdue = 'o', overdue_future = 'O',
}

local function stamp(day)
  return os.date('!%Y-%m-%d %a', day * 86400)
end

--- A habit entry. `done` are day numbers.
local function entry(title, scheduled, repeater, done)
  local lines = {
    '* TODO ' .. title,
    ('  SCHEDULED: <%s %s>'):format(stamp(scheduled), repeater),
    '  :PROPERTIES:',
    '  :STYLE:    habit',
    '  :END:',
  }
  local sorted = vim.deepcopy(done or {})
  table.sort(sorted, function(a, b) return a > b end)
  for _, day in ipairs(sorted) do
    table.insert(lines, ('  - State "DONE"       from "TODO"       [%s 09:00]'):format(stamp(day)))
  end
  return lines
end

local function ours(scheduled, repeater, done, today)
  local habit = assert(Habit.new(scheduled, repeater, done))
  local graph, faces = {}, {}
  for _, cell in ipairs(Habit.graph_for(habit, today)) do
    table.insert(graph, cell.char)
    table.insert(faces, letters[cell.face])
  end
  return ('%s|%s|%d'):format(table.concat(graph), table.concat(faces), Habit.urgency(habit, today))
end

local function theirs(cases, today)
  local lines = {}
  for _, case in ipairs(cases) do
    vim.list_extend(lines, entry(case.title, case.scheduled, case.repeater, case.done))
  end
  local path = H.tmp_org(table.concat(lines, '\n') .. '\n')
  local out = H.emacs({ path, '--eval', ('(oracle-habit-graphs "%s 12:00")'):format(stamp(today):sub(1, 10)) })
  local result = {}
  for line in out:gmatch('[^\n]+') do
    local title, rest = line:match('^([^|]*)|(.*)$')
    if title then
      result[title] = rest
    end
  end
  return result
end

describe('habit: day numbers and periods', function()
  it('days since 1970', function()
    H.eq(0, Habit.days(1970, 1, 1))
    H.eq(11016, Habit.days(2000, 2, 29))
    H.eq(11017, Habit.days(2000, 3, 1))
    H.eq(21988, Habit.days(2030, 3, 15))
    H.eq(-1, Habit.days(1969, 12, 31))
  end)

  it('periods in days, as Emacs counts months and years', function()
    H.eq(2, Habit.duration_to_days('2d'))
    H.eq(14, Habit.duration_to_days('2w'))
    H.eq(30, Habit.duration_to_days('1m'))
    H.eq(60, Habit.duration_to_days('2m'))
    H.eq(365, Habit.duration_to_days('1y'))
    H.eq(nil, Habit.duration_to_days('8h'))
  end)

  it('what makes a habit, and what does not', function()
    local habit = Habit.new(100, '.+2d/4d', { 90, 80, 95 })
    H.eq({ scheduled = 100, s_repeat = 2, d_repeat = 4, deadline = 102, type = '.+', done = { 80, 90, 95 } }, habit)
    H.eq('++', Habit.new(100, '++1w', {}).type)
    H.eq('+', Habit.new(100, '+3d', {}).type)
    H.eq(nil, (Habit.new(100, nil, {})))
    H.eq(nil, (Habit.new(100, '+8h', {})))
    H.eq(nil, (Habit.new(100, '.+4d/2d', {})))
    H.eq(nil, (Habit.new(100, '.+2d/2d', {})))
  end)
end)

describe('habit: the graph against Emacs', function()
  local today = Habit.days(2030, 3, 15)

  local function check(cases)
    local expected = theirs(cases, today)
    for _, case in ipairs(cases) do
      H.ok(expected[case.title], 'Emacs printed nothing for ' .. case.title)
      H.eq(
        case.title .. '|' .. expected[case.title],
        case.title .. '|' .. ours(case.scheduled, case.repeater, case.done, today)
      )
    end
  end

  it('each kind of repeater, with and without a second period', function()
    local t = today
    check({
      { title = 'dot plain', scheduled = t, repeater = '.+2d', done = { t - 2, t - 4, t - 9, t - 10, t - 15 } },
      { title = 'dot range', scheduled = t, repeater = '.+2d/4d', done = { t - 2, t - 4, t - 9, t - 10, t - 15 } },
      { title = 'dot late', scheduled = t - 5, repeater = '.+2d/4d', done = { t - 7, t - 12 } },
      { title = 'plus plain', scheduled = t + 1, repeater = '+3d', done = { t - 2, t - 6, t - 8, t - 14 } },
      { title = 'plus range', scheduled = t - 1, repeater = '+3d/5d', done = { t - 4, t - 6, t - 8, t - 14 } },
      { title = 'catch up', scheduled = t - 3, repeater = '++1w', done = { t - 12 } },
      { title = 'catch up range', scheduled = t + 2, repeater = '++1w/10d', done = { t - 5, t - 13, t - 19 } },
      { title = 'catch up daily', scheduled = t, repeater = '++1d', done = { t - 1, t - 2, t - 3, t - 5, t - 8 } },
    })
  end)

  it('no history, a first time, and history older than the graph', function()
    local t = today
    check({
      { title = 'new today', scheduled = t, repeater = '.+1d', done = {} },
      { title = 'new past', scheduled = t - 4, repeater = '.+1d', done = {} },
      { title = 'new future', scheduled = t + 3, repeater = '+2d', done = {} },
      { title = 'first done', scheduled = t + 1, repeater = '.+3d', done = { t - 2 } },
      { title = 'first done today sched', scheduled = t, repeater = '++2d', done = { t - 6 } },
      { title = 'only old', scheduled = t - 1, repeater = '.+1w', done = { t - 30, t - 40 } },
      { title = 'old and new', scheduled = t + 1, repeater = '++3d/6d', done = { t - 2, t - 30, t - 33, t - 60 } },
      { title = 'edge of graph', scheduled = t, repeater = '+2d', done = { t - 21, t - 22 } },
    })
  end)

  it('twice on one day, done today, months and years', function()
    local t = today
    check({
      { title = 'twice', scheduled = t + 1, repeater = '.+2d', done = { t - 1, t - 1, t - 5 } },
      { title = 'twice catch up', scheduled = t + 1, repeater = '++2d', done = { t - 1, t - 1, t - 5, t - 5, t - 9 } },
      { title = 'today', scheduled = t + 2, repeater = '.+2d', done = { t, t - 3 } },
      { title = 'today plus', scheduled = t + 3, repeater = '+3d/4d', done = { t, t - 3, t - 7 } },
      { title = 'monthly', scheduled = t + 9, repeater = '.+1m', done = { t - 21, t - 51 } },
      { title = 'monthly range', scheduled = t - 2, repeater = '++1m/2m', done = { t - 20 } },
      { title = 'yearly', scheduled = t - 10, repeater = '+1y', done = { t - 3 } },
      { title = 'long overdue', scheduled = t - 40, repeater = '.+2d/3d', done = { t - 42, t - 44, t - 50 } },
    })
  end)

  it('eighty habits made up at random', function()
    local seed = 20301
    local function random(n)
      seed = (seed * 1103515245 + 12345) % 2147483648
      return seed % n
    end
    local kinds = { '.+', '+', '++' }
    local cases = {}
    for i = 1, 80 do
      local period = 1 + random(9)
      local repeater = kinds[1 + random(3)] .. period .. 'd'
      if random(2) == 0 then
        repeater = repeater .. '/' .. (period + 1 + random(6)) .. 'd'
      end
      local done = {}
      for _ = 1, random(12) do
        table.insert(done, today - random(45))
      end
      table.insert(cases, { title = 'random ' .. i, scheduled = today - 12 + random(20), repeater = repeater, done = done })
    end
    check(cases)
  end)

  it('other lengths of graph and other marks', function()
    local saved = { config.org_habit_preceding_days, config.org_habit_following_days, config.org_habit_today_glyph, config.org_habit_completed_glyph }
    config.org_habit_preceding_days, config.org_habit_following_days = 5, 2
    config.org_habit_today_glyph, config.org_habit_completed_glyph = '|', 'x'
    local habit = Habit.new(today, '.+2d', { today - 2, today - 4 })
    local text = {}
    for _, cell in ipairs(Habit.graph_for(habit, today)) do
      table.insert(text, cell.char)
    end
    config.org_habit_preceding_days, config.org_habit_following_days = saved[1], saved[2]
    config.org_habit_today_glyph, config.org_habit_completed_glyph = saved[3], saved[4]
    H.eq(' x x | ', table.concat(text))
  end)

  it('a day done late is red, or green when so configured', function()
    local habit = Habit.new(today + 2, '.+2d', { today - 1, today - 10 })
    local function face_of_done()
      return Habit.graph_for(habit, today)[21].face
    end
    H.eq('overdue', face_of_done())
    config.org_habit_show_done_always_green = true
    local green = face_of_done()
    config.org_habit_show_done_always_green = false
    H.eq('ready', green)
  end)

  it('cells of one colour make one chunk', function()
    H.eq({ { ' *', '@org.habit.clear' }, { '!', '@org.habit.alert' }, { ' ', '@org.habit.overdue_future' } }, Habit.chunks({
      { char = ' ', face = 'clear' }, { char = '*', face = 'clear' }, { char = '!', face = 'alert' },
      { char = ' ', face = 'overdue_future' },
    }))
  end)

  it('the colours are defined, and follow the background', function()
    Habit.define_highlights()
    local hl = vim.api.nvim_get_hl(0, { name = '@org.habit.ready' })
    H.ok(hl.bg ~= nil)
    H.ok(vim.api.nvim_get_hl(0, { name = '@org.habit.overdue_future' }).bg ~= nil)
  end)
end)

describe('habit: in the agenda', function()
  local now = os.date('*t')
  local today = Habit.days(now.year, now.month, now.day)
  local monday = today - ((tonumber(os.date('%u')) - 1))

  local function doc(for_emacs)
    local lines = { '#+CATEGORY: life' }
    vim.list_extend(lines, entry('Shave', today, '.+2d/4d', { today - 2, today - 4, today - 9 }))
    vim.list_extend(lines, entry('Run', today - 3, '++1w', { today - 12 }))
    vim.list_extend(lines, entry('Read', today + 2, '+3d', {}))
    vim.list_extend(lines, entry('Fresh', today, '.+1d', {}))
    vim.list_extend(lines, { '* TODO Ordinary', ('  SCHEDULED: <%s>'):format(stamp(today)) })
    local timed = entry('Timed', today, '.+1d', { today - 1 })
    timed[2] = ('  SCHEDULED: <%s 07:30 .+1d>'):format(stamp(today))
    vim.list_extend(lines, timed)
    local done = entry('Finished', today, '.+1d', {})
    done[1] = '* DONE Finished'
    vim.list_extend(lines, done)
    -- a style on the parent does not make the child a habit
    vim.list_extend(lines, { '** TODO Child of a habit', ('   SCHEDULED: <%s>'):format(stamp(today)) })
    -- no repeater: an ordinary scheduled entry here. Emacs stops with an error.
    vim.list_extend(lines, for_emacs and {} or {
      '* TODO Not repeating', ('  SCHEDULED: <%s>'):format(stamp(today)), '  :PROPERTIES:', '  :STYLE:    habit', '  :END:',
    })
    return table.concat(lines, '\n') .. '\n'
  end

  local function agenda(opts)
    local path = H.tmp_org(doc())
    local org = require('orgmode')
    org.files:load(true):wait(20000)
    H.close_agenda()
    require('orgmode.api.agenda').agenda(vim.tbl_extend('force', {
      span = 'week', from = stamp(monday):sub(1, 10), org_agenda_files = { path },
    }, opts or {}))
    vim.wait(5000, function() return vim.bo.filetype == 'orgagenda' end, 20)
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    local graphs = {}
    for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true })) do
      if mark[4].virt_text_win_col then
        local text = {}
        for _, chunk in ipairs(mark[4].virt_text) do
          table.insert(text, chunk[1])
        end
        graphs[mark[2] + 1] = { text = table.concat(text), col = mark[4].virt_text_win_col, chunks = mark[4].virt_text }
      end
    end
    return lines, graphs, path
  end

  local function titles(lines)
    local found = {}
    for _, line in ipairs(lines) do
      local title = line:match('TODO (.-)%s*$')
      if title then
        table.insert(found, title)
      end
    end
    return found
  end

  it('habits come last, the most pressing first; they have no label', function()
    local lines, graphs = agenda()
    H.eq({ 'Ordinary', 'Child of a habit', 'Not repeating', 'Timed', 'Run', 'Fresh', 'Shave' }, titles(lines))
    local row
    for i, line in ipairs(lines) do
      if line:match('TODO Run$') then
        row = i
      end
    end
    H.eq('  life:       TODO Run', lines[row])
    H.ok(graphs[row], 'no graph on the line of a habit')
    H.eq(40, graphs[row].col)
    H.eq(28, #graphs[row].text)
    H.eq('!', graphs[row].text:sub(22, 22))
    H.eq('*', graphs[row].text:sub(10, 10))
    H.eq(4, vim.tbl_count(graphs))
    -- the same order as Emacs
    local emacs = H.emacs({ '--eval', ('(oracle-agenda-week-habits "%s" (list "%s"))'):format(stamp(monday):sub(1, 10), H.tmp_org(doc(true))) })
    local theirs_order = {}
    for line in emacs:gmatch('[^\n]+') do
      local word = line:match('TODO (%a+)')
      if word then
        table.insert(theirs_order, word)
      end
    end
    local ours_order = {}
    for _, title in ipairs(titles(lines)) do
      table.insert(ours_order, (title:match('^%a+')))
    end
    local function habits_only(list)
      return vim.tbl_filter(function(word)
        return word == 'Timed' or word == 'Run' or word == 'Fresh' or word == 'Shave' or word == 'Read'
      end, list)
    end
    H.eq(habits_only(theirs_order), habits_only(ours_order))
    vim.cmd('bwipeout!')
  end)

  it('a timed habit shows its time and no label', function()
    local lines = agenda()
    local found
    for _, line in ipairs(lines) do
      if line:match('TODO Timed$') then
        found = line
      end
    end
    H.ok(found and found:match('^  life:%s+0?7:30'), found)
    H.ok(not found:find('Scheduled', 1, true), found)
    vim.cmd('bwipeout!')
  end)

  it('habits scheduled later are listed with show_all_today', function()
    config.org_habit_show_all_today = true
    local ok, lines = pcall(agenda)
    config.org_habit_show_all_today = false
    H.ok(ok, lines)
    H.ok(vim.tbl_contains(titles(lines), 'Read'), vim.inspect(titles(lines)))
    vim.cmd('bwipeout!')
  end)

  it('on every day when not only for today', function()
    config.org_habit_show_habits_only_for_today = false
    local ok, lines = pcall(agenda)
    config.org_habit_show_habits_only_for_today = true
    H.ok(ok, lines)
    local count = 0
    for _, title in ipairs(titles(lines)) do
      if title == 'Fresh' then
        count = count + 1
      end
    end
    -- today and each later day of the week it repeats on
    H.eq(monday + 6 - today + 1, count)
    vim.cmd('bwipeout!')
  end)

  it('the key hides and shows them', function()
    agenda()
    local org = require('orgmode')
    org.agenda:toggle_habits()
    vim.wait(2000, function() return not vim.tbl_contains(titles(vim.api.nvim_buf_get_lines(0, 0, -1, false)), 'Run') end, 20)
    local hidden = titles(vim.api.nvim_buf_get_lines(0, 0, -1, false))
    H.eq(false, config.org_habit_show_habits)
    org.agenda:toggle_habits()
    vim.wait(2000, function() return vim.tbl_contains(titles(vim.api.nvim_buf_get_lines(0, 0, -1, false)), 'Run') end, 20)
    local shown = titles(vim.api.nvim_buf_get_lines(0, 0, -1, false))
    config.org_habit_show_habits = true
    H.eq({ 'Ordinary', 'Child of a habit', 'Not repeating' }, hidden)
    H.ok(vim.tbl_contains(shown, 'Run'))
    H.eq('vh', require('orgmode.config.defaults').mappings.agenda.org_agenda_toggle_habits)
    vim.cmd('bwipeout!')
  end)

  it('sorting: habits first with habit-up', function()
    local lines = agenda({ org_agenda_sorting_strategy = { 'habit-up', 'time-up', 'priority-down', 'category-keep' } })
    local found = titles(lines)
    H.eq('Timed', found[1])
    H.eq('Ordinary', found[5])
    vim.cmd('bwipeout!')
  end)
end)
