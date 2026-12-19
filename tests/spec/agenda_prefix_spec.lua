-- The prefix of agenda lines (Emacs: org-agenda-prefix-format).
local H = require('helpers')
local Prefix = require('orgmode.agenda.prefix')
local config = require('orgmode.config')

local doc = [[
#+CATEGORY: work
* Area
** TODO Plain task
*** TODO [#A] Deep task with effort                                    :a:bee:
:PROPERTIES:
:Effort: 1:30
:END:
* TODO Top task                                                        :solo:
SCHEDULED: <2030-03-05 Tue 10:00>
* TODO Dated without time
DEADLINE: <2030-03-05 Tue>
* TODO Ranged
SCHEDULED: <2030-03-05 Tue 14:00-15:30>
]]

---The lines of entries, without their tags, sorted.
local function entries(text)
  local out = {}
  for _, line in ipairs(vim.split(text, '\n')) do
    if line:find('TODO ', 1, true) and not line:find('^Global') and not line:find('^Press') then
      line = line:gsub('%s+:[%w_@:]+:%s*$', ''):gsub('%s+$', '')
      -- the dots of Emacs and the line of this plugin after a time
      line = line:gsub('(%d%d:%d%d)%.%.%.%.%.%.', '%1 ┄┄┄┄┄')
      table.insert(out, line)
    end
  end
  table.sort(out)
  return out
end

local function emacs(path, format, form)
  return H.emacs({ '--eval', ([[(progn (require 'org-agenda) (setq org-agenda-files (list "%s") org-agenda-use-time-grid nil org-agenda-prefix-format '((todo . "%s") (agenda . "%s"))) %s (princ (buffer-string)))]]):format(path, format, format, form) })
end

local function with_format(format, fn)
  local saved = config.opts.org_agenda_prefix_format
  local saved_grid = config.opts.org_agenda_use_time_grid
  config.opts.org_agenda_prefix_format = format
  config.opts.org_agenda_use_time_grid = false
  local ok, result = pcall(fn)
  config.opts.org_agenda_prefix_format = saved
  config.opts.org_agenda_use_time_grid = saved_grid
  H.close_agenda()
  if not ok then
    error(result, 0)
  end
  return result
end

local function todo_list(path, format)
  return with_format(format, function()
    local org = require('orgmode')
    H.close_agenda()
    org.agenda:todos({ agenda_files = { path } })
    vim.wait(5000, function()
      return vim.bo.filetype == 'orgagenda'
    end, 20)
    return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  end)
end

local function day_agenda(path, format)
  return with_format(format, function()
    H.close_agenda()
    require('orgmode.api.agenda').agenda({ span = 'day', from = '2030-03-05', org_agenda_files = { path } })
    vim.wait(5000, function()
      return vim.bo.filetype == 'orgagenda'
    end, 20)
    return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  end)
end

describe('agenda prefix: the format', function()
  local values = { c = 'work', t = '10:00', s = 'Scheduled: ', e = '1:30', l = '  ', T = 'bee', b = 'A->B->', i = '' }

  it('the default of Emacs gives the usual line start', function()
    H.eq('  work:       ', Prefix.expand(' %i %-12:c', values))
    H.eq('  work:       10:00       Scheduled:  ', Prefix.expand(' %i %-12:c%?-12t% s', values))
  end)

  it('a field that is empty: left out with ?, else padded; the added character goes too', function()
    local empty = { c = '', t = '', s = '', e = '' }
    H.eq('||', Prefix.expand('|%?-12t|', empty))
    H.eq('|            |', Prefix.expand('|%-12t|', empty))
    H.eq('|      |', Prefix.expand('|%-6:c|', empty))
    H.eq('||', Prefix.expand('|% s|', empty))
  end)

  it('widths, right and left, and cutting', function()
    H.eq('| 1:30|1:30 |1:3|', Prefix.expand('|%5e|%-5e|%.3e|', values))
    H.eq('w   |', Prefix.expand('%-4.2c|', values))
  end)

  it('text and a lone % stay as they are', function()
    H.eq('100% of work', Prefix.expand('100% of %c', values))
    H.eq('%x', Prefix.expand('%x', values))
  end)

  it('an agenda label is split into its time and its word', function()
    local separator = config.org_agenda_time_grid.time_separator
    H.eq({ '10:00 ' .. separator, 'Scheduled:' }, { Prefix.split_label('10:00 ' .. separator .. ' Scheduled:') })
    H.eq({ '14:00-15:30', 'Sched. 2x:' }, { Prefix.split_label('14:00-15:30 Sched. 2x:') })
    H.eq({ '', 'Deadline:' }, { Prefix.split_label('Deadline:') })
    H.eq({ '', '' }, { Prefix.split_label('') })
  end)
end)

describe('agenda prefix: in the views (compared with Emacs)', function()
  local path = H.tmp_org(doc)
  for _, format in ipairs({ ' %i %-12:c', '%l%-8:c[%e] %b', '%-6T|%?-12t% s%5e;', '%-4.2c|%6.3e|' }) do
    it('todo list: "' .. format .. '"', function()
      H.eq(entries(emacs(path, format, '(org-todo-list)')), entries(todo_list(path, { todo = format })))
    end)
  end

  for _, format in ipairs({ ' %-10:c%?-12t% s', '%T/%l/%?e/% t<%s>' }) do
    it('day agenda: "' .. format .. '"', function()
      local expected = entries(emacs(path, format, [[(let ((org-agenda-span 'day) (org-agenda-start-day "2030-03-05")) (org-agenda-list))]]))
      H.eq(expected, entries(day_agenda(path, { agenda = format })))
    end)
  end

  it('without a setting the lines are as before', function()
    local text = todo_list(path, nil)
    H.ok(text:find('\n  work:%s+TODO Plain task'), text)
  end)

  it('one format for every view, or a function', function()
    local text = todo_list(path, '>> ')
    H.ok(text:find('\n>> TODO Plain task', 1, true), text)
    text = todo_list(path, { todo = function(headline)
      return ('[%d] '):format(headline:get_level())
    end })
    H.ok(text:find('\n[3] TODO [#A] Deep task with effort', 1, true), text)
    H.ok(text:find('\n[1] TODO Top task', 1, true), text)
  end)

  it('a view without a format of its own keeps its usual lines', function()
    local text = todo_list(path, { agenda = '>> ' })
    H.ok(text:find('\n  work:%s+TODO Plain task'), text)
  end)
end)
