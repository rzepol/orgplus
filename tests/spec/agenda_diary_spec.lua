-- Diary-style entries (`%%(...) text`) and timestamps (`<%%(...)>`).
local H = require('helpers')
local Diary = require('orgmode.agenda.diary')

local doc = [[
#+CATEGORY: fam
* Birthdays
%%(org-anniversary 1956 3 5) Arthur Dent is %d years old
%%(diary-anniversary 3 6 2000) Wedding, %d%s
%%(org-anniversary 2030 3 7) Same year is not an anniversary
%%(diary-float 3 1 1) First Monday of March
%%(diary-float t 0 -1) Last Sunday of a month
%%(diary-float t 4 2) Second Thursday
%%(org-block 2030 3 4 2030 3 5) Block trip
%%(diary-block 3 9 2030 3 10 2030) Weekend block
%%(diary-cyclic 3 3 1 2030) Every third day, number %d
%%(org-cyclic 2 2030 3 5) Every second day
%%(org-date 2030 3 7) One date
%%(diary-date 3 '(8 9) t) Listed days
%%(org-date 2030 '(3 4) 9) Month list
%%(diary-date t 6 t)
%%(org-class 2030 2 1 2030 6 1 3) Class on Wednesday
%%(org-class 2030 2 1 2030 6 1 5 10) Class on Friday skipping week 10
%%(org-class 2030 2 1 2030 6 1 6 9) Class on Saturday skipping week 9
** Child entry
%%(org-date 2030 3 4) Under child
* TODO Monthly meeting <%%(diary-float t 2 1)>
* Scheduled sexp
  SCHEDULED: <%%(diary-float t 1 1)>
* Deadline sexp
  DEADLINE: <%%(org-date 2030 3 8)>
* DONE Finished sexp <%%(org-date 2030 3 4)>
* Tagged sexp :home:
  Body text <%%(diary-anniversary 3 8 1990)> more
]]

local function emacs(path, start, span)
  return H.emacs({ '--eval', ([[(progn (require 'org-agenda) (setq org-agenda-files (list "%s") org-agenda-start-day "%s" org-agenda-span %s org-agenda-start-on-weekday 1) (org-agenda-list) (princ (buffer-substring-no-properties (point-min) (point-max))))]]):format(path, start, span) })
end

--- The agenda as day lines and the text of each entry line, without the
--- category column and label widths, which differ in padding.
local function shape(text)
  local out = {}
  for _, line in ipairs(vim.split(text, '\n')) do
    if line:match('^%a+%s+%d+ %a+ %d%d%d%d') then
      table.insert(out, (line:gsub('%s+', ' '):gsub(' W%d+$', ''):gsub(' 0(%d) ', ' %1 ')))
    elseif line:match('^  %S+:') then
      line = line:gsub('%s+:[%w_@:]+:%s*$', ''):gsub('^  (%S+:)%s+', '%1 '):gsub('(Scheduled:)%s+', '%1 '):gsub('(Deadline:)%s+', '%1 ')
      table.insert(out, (line:gsub('%s+$', '')))
    end
  end
  return out
end

local function ours(path, start, span)
  local config = require('orgmode.config').opts
  H.close_agenda()
  local saved = config.org_agenda_include_holidays
  config.org_agenda_include_holidays = false
  require('orgmode').files:load(true):wait(20000)
  require('orgmode.api.agenda').agenda({ span = span, from = start, org_agenda_files = { path } })
  vim.wait(5000, function() return vim.bo.filetype == 'orgagenda' end, 20)
  config.org_agenda_include_holidays = saved
  H.eq('orgagenda', vim.bo.filetype)
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  H.close_agenda()
  return text
end

describe('agenda diary entries (compared with Emacs)', function()
  local path = H.tmp_org(doc)
  for _, case in ipairs({ { '2030-03-04', 'week' }, { '2030-03-11', 'week' }, { '2030-03-25', 'week' }, { '2031-03-03', 'week' }, { '2030-02-25', 'week' } }) do
    it('the week of ' .. case[1], function()
      local theirs = shape(emacs(path, case[1], "'" .. case[2]))
      local mine = shape(ours(path, case[1], case[2]))
      -- within a day Emacs sorts otherwise: compare each day as a set
      local function days(list)
        local out, current = {}, nil
        for _, line in ipairs(list) do
          if not line:match('^%s*%S+:') then
            current = { line }
            table.insert(out, current)
          elseif current then
            table.insert(current, line)
          end
        end
        for _, day in ipairs(out) do
          local head = table.remove(day, 1)
          table.sort(day)
          table.insert(day, 1, head)
        end
        return out
      end
      H.eq(days(theirs), days(mine))
    end)
  end
end)

describe('diary expressions', function()
  local function holds(sexp, y, m, d)
    return Diary.match(assert(Diary.read(sexp)), { y = y, m = m, d = d })
  end

  it('reads numbers, t, quoted lists', function()
    H.eq({ 'diary-date', 3, { 8, 9 }, true }, Diary.read("(diary-date 3 '(8 9) t)"))
    H.eq({ 'org-float', true, 4, -1 }, Diary.read('(org-float t 4 -1)'))
    H.eq(nil, Diary.read('(org-date 2030 3'))
    H.eq(nil, Diary.read('(1 2 3)'))
    H.eq(nil, Diary.read('(org-date 2030 3 4) extra'))
  end)

  it('anniversaries count the years; 29 February falls on 1 March', function()
    H.eq({ 74, 'th' }, holds('(org-anniversary 1956 3 5)', 2030, 3, 5))
    H.eq({ 1, 'st' }, holds('(org-anniversary 2029 3 5)', 2030, 3, 5))
    H.eq({ 22, 'nd' }, holds('(diary-anniversary 3 5 2008)', 2030, 3, 5))
    H.eq({ 13, 'th' }, holds('(org-anniversary 2017 3 5)', 2030, 3, 5))
    H.eq(nil, holds('(org-anniversary 1956 3 5)', 2030, 3, 6))
    H.eq(nil, holds('(org-anniversary 2030 3 5)', 2030, 3, 5))
    H.eq({ 30, 'th' }, holds('(org-anniversary 2000 2 29)', 2030, 3, 1))
    H.eq({ 32, 'nd' }, holds('(org-anniversary 2000 2 29)', 2032, 2, 29))
    H.eq(nil, holds('(org-anniversary 2000 2 29)', 2032, 3, 1))
  end)

  it('the order of a diary date follows org_diary_date_style', function()
    local config = require('orgmode.config').opts
    config.org_diary_date_style = 'european'
    local a = holds('(diary-anniversary 5 3 2008)', 2030, 3, 5)
    config.org_diary_date_style = 'iso'
    local b = holds('(diary-anniversary 2008 3 5)', 2030, 3, 5)
    config.org_diary_date_style = 'american'
    H.eq({ 22, 'nd' }, a)
    H.eq({ 22, 'nd' }, b)
    H.eq({ 22, 'nd' }, holds('(org-anniversary 2008 3 5)', 2030, 3, 5))
  end)

  it('floating days: the nth weekday of a month, also from its end', function()
    H.ok(holds('(diary-float t 4 2)', 2030, 3, 14))
    H.eq(nil, holds('(diary-float t 4 2)', 2030, 3, 7))
    H.ok(holds('(org-float 3 1 -1)', 2030, 3, 25))
    H.eq(nil, holds('(org-float 4 1 -1)', 2030, 3, 25))
    H.ok(holds("(diary-float '(3 6) 0 1)", 2030, 6, 2))
    H.ok(holds('(diary-float t 5 5)', 2030, 3, 29))
    H.eq(nil, holds('(diary-float t 5 0)', 2030, 3, 29))
  end)

  it('blocks, cycles and classes', function()
    H.ok(holds('(org-block 2030 3 4 2030 3 5)', 2030, 3, 5))
    H.eq(nil, holds('(org-block 2030 3 4 2030 3 5)', 2030, 3, 6))
    H.ok(holds('(org-block 2029 12 30 2030 1 2)', 2030, 1, 1))
    H.eq({ 2, 'nd' }, holds('(org-cyclic 3 2030 3 1)', 2030, 3, 7))
    H.eq(nil, holds('(org-cyclic 3 2030 3 1)', 2030, 2, 26))
    H.eq(nil, holds('(org-cyclic 0 2030 3 1)', 2030, 3, 1))
    H.ok(holds('(org-class 2030 2 1 2030 6 1 5)', 2030, 3, 8))
    H.eq(nil, holds('(org-class 2030 2 1 2030 6 1 5 10)', 2030, 3, 8))
    H.eq(nil, holds('(org-class 2030 2 1 2030 6 1 5)', 2030, 6, 7))
  end)

  it('a function that is not known never holds', function()
    H.eq(nil, holds('(my-own-function 1 2)', 2030, 3, 5))
    H.eq(false, Diary.known(Diary.read('(my-own-function 1 2)')))
    H.eq(true, Diary.known(Diary.read('(org-date 2030 3 5)')))
  end)

  it('fills in %d and %s, and leaves a text without them alone', function()
    H.eq('is 74 (74th) 100%', Diary.expand('is %d (%d%s) 100%%', { 74, 74, 'th' }))
    H.eq('30th', Diary.expand('%d%s', { 30, 'th' }))
    H.eq('plain', Diary.expand('plain', {}))
    H.eq('none: ', Diary.expand('none: %d', {}))
  end)

  it('entries in a source block or an archived entry are not listed', function()
    local path = H.tmp_org('* A\n#+begin_example\n%%(org-date 2030 3 4) In a block\n#+end_example\n%%(org-date 2030 3 4) Listed\n* Old :ARCHIVE:\n%%(org-date 2030 3 4) Archived\n')
    local file = require('orgmode.files'):new({ paths = { path }, cache = false }):load_sync(true):all()[1]
    local found = Diary.collect(file)
    H.eq(1, #found)
    H.eq('Listed', found[1].text)
    H.eq('A', found[1].headline:get_title())
  end)
end)

describe('external diary files', function()
  it('matches dates, weekly items, continuations and local includes without duplicates', function()
    local path = H.tmp_org('')
    local child = H.tmp_org('#include "' .. path .. '"\nMarch 4 Yearly\n')
    H.write(
      path,
      table.concat({
        '#include "' .. vim.fn.fnamemodify(child, ':t') .. '"',
        '2030-03-04 10:15 One day',
        '  extra words',
        'Monday Every week',
        '3/4 50% discount',
        '%%(and (diary-date 3 4 t) (not (org-date 2029 t t))) Combined',
        '%%(diary-remind (org-date 2030 3 6) 2) Reminder',
        '%%(shell-command "false") Never',
      }, '\n')
    )
    local data = require('orgmode.agenda.diary_file').collect(path)
    local hits = Diary.on(data, require('orgmode.objects.date').from_string('2030-03-04'))
    H.eq(
      { 'Yearly', '10:15 One day extra words', 'Every week', '50% discount', 'Combined', 'Reminder' },
      vim.tbl_map(function(hit)
        return hit.shown
      end, hits)
    )
    H.eq(10, hits[2].time.hour)
  end)

  it('places timed appointments in order and jumps to the diary line', function()
    local config = require('orgmode.config')
    local path = H.tmp_org('Tuesday Other\n3/4/2030 09:15 Breakfast\n')
    local org = require('orgmode')
    local old = config.org_diary_file
    config.org_agenda_include_diary = true
    config.org_diary_file = path
    local ok, err = pcall(function()
      org.agenda
        :agenda({
          agenda_files = { H.tmp_org('* Later <2030-03-04 Mon 10:00>\n* Earlier <2030-03-04 Mon 08:00>\n') },
          span = 'day',
          from = require('orgmode.objects.date').from_string('2030-03-04'),
        })
        :wait(5000)
      local a = vim.fn.search('Earlier', 'nw')
      local b = vim.fn.search('Breakfast', 'w')
      local c = vim.fn.search('Later', 'nw')
      H.ok(a > 0 and a < b and b < c)
      org.agenda:goto_item()
      H.eq(path, vim.api.nvim_buf_get_name(0))
      H.eq(2, vim.fn.line('.'))
    end)
    config.org_diary_file = old
    config.org_agenda_include_diary = false
    H.close_agenda()
    if not ok then
      error(err)
    end
  end)
end)

describe('recurring planning dates', function()
  it('warns before the next deadline and finds recurring dates in sparse trees', function()
    local Date = require('orgmode.objects.date')
    local day = Date.today():add({ day = 1 })
    local expr = ('<%%%%(org-date %d %d %d)>'):format(day.year, day.month, day.day)
    local path = H.tmp_org(
      '* TODO Soon\nDEADLINE: ' .. expr .. '\n* DONE Closed\nDEADLINE: ' .. expr .. '\n* Appointment ' .. expr .. '\n'
    )
    local agenda = require('orgmode').agenda
    agenda:agenda({ agenda_files = { path }, from = Date.today(), span = 'day' }):wait(5000)
    H.ok(vim.fn.search('Soon', 'nw') > 0, table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n'))
    H.eq(0, vim.fn.search('Closed', 'nw'))
    H.close_agenda()
    vim.cmd.edit(vim.fn.fnameescape(path))
    local sparse = require('orgmode.org.structure.sparse')
    sparse.sparse_tree('d')
    H.eq(1, #sparse.shown(0))
    local date = os.date('%Y-%m-%d', day.timestamp)
    sparse.sparse_tree('D', date .. ' ' .. date)
    H.eq(3, #sparse.shown(0))
    vim.cmd.bwipeout()
  end)
end)
