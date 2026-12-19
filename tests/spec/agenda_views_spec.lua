local H = require('helpers')
local org = require('orgmode')
local Date = require('orgmode.objects.date')
local config = require('orgmode.config')
local doc = [[
* Project
** TODO Alpha
:PROPERTIES:
:EFFORT: 0:30
:END:
** TODO Beta
:PROPERTIES:
:EFFORT: 2:00
:END:
* Elsewhere
** TODO Gamma
:PROPERTIES:
:EFFORT: 0:15
:END:
]]

local function todos()
  H.close_agenda()
  local agenda = org.agenda
  agenda:todos({ agenda_files = { H.tmp_org(doc) } }):wait(5000)
  return agenda
end

local function contents()
  return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
end

describe('independent agendas', function()
  it('keeps limits, marks and filters local to each window', function()
    local first = todos()
    local win = vim.api.nvim_get_current_win()
    first.filters:parse('+top=Project+effort<=1:00')
    first:redo('filter', true):wait(5000)
    H.ok(contents():find('Alpha') and not contents():find('Beta') and not contents():find('Gamma'), contents())
    H.eq(1, first:bulk_mark_all())
    first:open_additional('t'):wait(5000)
    local second = org.agenda:current()
    H.ok(first ~= second)
    second:todos({ agenda_files = { H.tmp_org(doc) } }):wait(5000)
    second:limit(2):wait(5000)
    org.action('agenda.bulk_mark_all')
    H.eq(2, #second.marks)
    second:limit(0):wait(5000)
    second:bulk_unmark_all()
    H.eq(3, second:bulk_mark_all())
    second:quit()
    vim.api.nvim_set_current_win(win)
    H.ok(org.agenda:current() == first)
    H.eq(1, #first.marks)
    first.filters:parse('-effort>30min')
    first:redo('filter', true):wait(5000)
    H.ok(contents():find('Gamma') and not contents():find('Beta'))
    H.close_agenda()
  end)

  it('scatters marked tasks and retains marks when planning lines move', function()
    local agenda = todos()
    H.eq(2, agenda:bulk_mark_matching('Alpha\\|Beta'))
    agenda:bulk_action('p'):wait()
    local report = agenda:bulk_action('S', 1):wait(5000)
    H.eq(2, #report.done, vim.inspect(report))
    H.eq(2, #require('orgmode.agenda.bulk').shown(agenda.buf))
    local selected = {}
    agenda:bulk_action('p'):wait()
    agenda
      :bulk_action('f', function(headline)
        selected[headline:get_title()] = headline:get_scheduled_date():to_date_string()
      end)
      :wait(5000)
    local tomorrow = Date.today():add({ day = 1 }):to_date_string()
    H.eq({ Alpha = tomorrow, Beta = tomorrow }, selected)
    H.eq(0, #agenda.marks)
    H.close_agenda()
  end)

  it('exports only the displayed events, including times, escaped commas and CRLF', function()
    local path = H.tmp_org('* Meeting, team\n<2030-03-04 Mon 10:00-11:30>\n* Hidden\n<2030-03-05 Tue>\n')
    local agenda = org.agenda
    agenda:agenda({ agenda_files = { path }, span = 'day', from = Date.from_string('2030-03-04') }):wait(5000)
    local base = vim.fn.tempname()
    H.eq(base .. '.ics', agenda:write(base .. '.ics'):wait())
    local data = H.read(base .. '.ics')
    H.ok(data:find('SUMMARY:Meeting\\, team\r\n', 1, true) and not data:find('Hidden'), data)
    H.ok(data:find('DTSTART:20300304T100000') and data:find('DTEND:20300304T113000'), data)
    agenda:write(base .. '.org'):wait()
    H.ok(H.read(base .. '.org'):find('#+TITLE: Agenda\n\n: ', 1, true))
    H.close_agenda()
  end)

  it('exports custom views in sequence, restoring the live agenda', function()
    local agenda = todos()
    local previous = config.org_agenda_custom_commands
    local settings = config.org_agenda_exporter_settings
    local original = contents()
    local base = vim.fn.tempname()
    local function command(text)
      return { types = { { type = 'todo', org_agenda_files = { H.tmp_org('* TODO ' .. text .. '\n') } } } }
    end
    config.org_agenda_custom_commands = { j = command('First'), k = command('Second') }
    config.org_agenda_exporter_settings = { ics = { title = 'Tasks' } }
    local ok, result = pcall(function()
      return agenda:write_commands({ j = base .. '.ics', k = base .. '.txt' }):wait(5000)
    end)
    config.org_agenda_custom_commands = previous
    config.org_agenda_exporter_settings = settings
    H.ok(ok, vim.inspect(result))
    H.eq(original, contents())
    H.eq(agenda.buf, vim.api.nvim_get_current_buf())
    local data = H.read(result.j)
    H.ok(data:find('VTODO') and data:find('SUMMARY:First') and data:find('X%-WR%-CALNAME:Tasks'), data)
    H.ok(H.read(result.k):find('Second'))
    H.close_agenda()
  end)

  it('prints PDF and PostScript when the converters are installed', function()
    if vim.fn.executable('typst') == 0 then
      return pending('needs typst')
    end
    local agenda = todos()
    local base = vim.fn.tempname()
    H.ok(H.read(agenda:write(base .. '.pdf'):wait()):find('^%%PDF'))
    if vim.fn.executable('pdftops') == 1 then
      H.ok(H.read(agenda:write(base .. '.ps'):wait()):find('^%%!PS'))
    end
    H.close_agenda()
  end)
end)

describe('clock checks', function()
  it('checks visible intervals and restores the previous log setting', function()
    local path = H.tmp_org([[
* TODO Check
:LOGBOOK:
CLOCK: [2030-03-04 Mon 13:00]
CLOCK: [2030-03-04 Mon 12:00]--[2030-03-04 Mon 12:45] =>  0:45
CLOCK: [2030-03-04 Mon 09:30]--[2030-03-04 Mon 09:45] =>  0:15
CLOCK: [2030-03-04 Mon 09:00]--[2030-03-04 Mon 10:00] =>  1:00
:END:
]])
    local agenda = org.agenda
    agenda:agenda({ agenda_files = { path }, from = Date.from_string('2030-03-04'), span = 'day' }):wait(5000)
    local old = config.org_agenda_clock_consistency_checks
    config.org_agenda_clock_consistency_checks = { max_gap = '1:00' }
    agenda:toggle_clock_check():wait(5000)
    config.org_agenda_clock_consistency_checks = old
    local shown = contents()
    H.ok(shown:find('No end time') and shown:find('overlap %(15 min%)') and shown:find('gap %(120 min%)'), shown)
    agenda:toggle_clock_check():wait(5000)
    H.ok(not contents():find('Clocked'))
    H.close_agenda()
  end)
end)

describe('agenda export safety', function()
  it('leaves an earlier export intact when conversion fails', function()
    local path = vim.fn.tempname() .. '.pdf'
    H.write(path, 'old')
    local previous = vim.system
    vim.system = function()
      return {
        wait = function()
          return { code = 1, stderr = 'conversion failed' }
        end,
      }
    end
    local ok, err = pcall(require('orgmode.agenda.export').write, path, { 'new' }, {})
    vim.system = previous
    H.ok(not ok and tostring(err):find('conversion failed'))
    H.eq('old', H.read(path))
    H.eq({}, vim.fn.glob(path .. '.*', false, true))
  end)
end)
