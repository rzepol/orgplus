-- The "n" agenda command: the agenda with the global TODO list below it.
local H = require('helpers')

--- Lines of the buffer from the TODO list heading on, as 'KEYWORD title'.
local function todo_entries(text)
  local out, inside = {}, false
  for line in (text .. '\n'):gmatch('(.-)\n') do
    if line:match('^Global list of TODO items') then
      inside = true
    elseif inside and line:match('^%s+[^%s:]+:%s') then
      local rest = line:gsub('^%s+[^%s:]+:%s+', '', 1)
      rest = rest:gsub('%s+:[%w_@:]+:%s*$', ''):gsub('%s+', ' '):gsub('%s+$', '')
      table.insert(out, rest)
    end
  end
  return out
end

local function nvim_n(files)
  local org = require('orgmode')
  local config = require('orgmode.config').opts
  local saved = config.org_agenda_files
  config.org_agenda_files = files
  org.files:load(true):wait(20000)
  org.agenda:open_by_key('n')
  vim.wait(5000, function() return vim.bo.filetype == 'orgagenda' end, 20)
  config.org_agenda_files = saved
  H.ok(vim.bo.filetype == 'orgagenda', 'agenda buffer did not open')
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
  vim.cmd('bwipeout!')
  org.files:load(true):wait(20000)
  return text
end

describe('agenda block: agenda and all TODOs', function()
  it('is offered in the agenda prompt under n', function()
    local item = require('orgmode').agenda:_build_menu():get_entry_by_key('n')
    H.ok(item, 'no n command')
    H.eq('Agenda and all TODOs', item.label)
  end)

  it('shows the agenda first and the TODO list after it', function()
    local text = nvim_n(H.agenda_files())
    local week, todos = text:find('\n?[^\n]*agenda[^\n]*\n'), text:find('Global list of TODO items')
    H.ok(week and todos and week < todos, 'agenda is not above the TODO list:\n' .. text)
  end)

  it('lists the same TODO entries as Emacs', function()
    local files = H.agenda_files()
    local quoted = vim.tbl_map(function(f) return ('"%s"'):format(f) end, files)
    local emacs = todo_entries(H.emacs({ '--eval', ('(oracle-agenda-and-todos (list %s))'):format(table.concat(quoted, ' ')) }))
    local nvim = todo_entries(nvim_n(files))
    H.ok(#emacs > 0, 'Emacs listed no TODO entries')
    table.sort(emacs)
    table.sort(nvim)
    H.eq(emacs, nvim)
  end)
end)
