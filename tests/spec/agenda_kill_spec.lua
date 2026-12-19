-- Deleting an entry from the agenda.
local H = require('helpers')

describe('agenda: kill entry', function()
  local function run(answer, line)
    local org = require('orgmode')
    local Agenda = require('orgmode.agenda')
    local path = H.tmp_org('* TODO One\n  SCHEDULED: <2030-03-04 Mon>\n** Child\ntext\n* TODO Two\n* Three\n')
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    local headline = org.files:get(path):get_closest_headline({ line, 0 })
    local agenda = org.agenda
    local saved = { agenda._get_headline, agenda.redo, Agenda._confirm_kill }
    local asked, redone
    agenda._get_headline = function()
      return headline
    end
    agenda.redo = function()
      redone = true
    end
    Agenda._confirm_kill = function(message)
      asked = message
      return answer
    end
    local ok, err = pcall(function()
      agenda:kill()
      vim.wait(1000, function()
        return redone == true
      end, 20)
    end)
    agenda._get_headline, agenda.redo, Agenda._confirm_kill = saved[1], saved[2], saved[3]
    vim.cmd('silent! wall')
    vim.cmd('silent! %bwipeout!')
    if not ok then
      error(err, 0)
    end
    return H.read(path), asked, redone
  end

  it('deletes the entry with all below it, after asking, and redraws', function()
    local text, asked, redone = run(true, 1)
    H.eq('* TODO Two\n* Three\n', text)
    H.ok(asked:find('Delete entry with 4 lines in ', 1, true), asked)
    H.eq(true, redone)
    H.ok(vim.fn.getreg('"'):find('* TODO One', 1, true))
  end)

  it('an entry in the middle', function()
    H.eq('* TODO One\n  SCHEDULED: <2030-03-04 Mon>\n** Child\ntext\n* Three\n', (run(true, 5)))
  end)

  it('"no" leaves the file as it is', function()
    local text, asked, redone = run(false, 1)
    H.ok(text:find('* TODO One', 1, true))
    H.ok(asked ~= nil)
    H.eq(nil, redone)
  end)

  it('has a key, and the key is in the help', function()
    local defaults = require('orgmode.config.defaults')
    H.eq('<prefix>xk', defaults.mappings.agenda.org_agenda_kill)
    H.ok(require('orgmode.config.mappings').agenda.org_agenda_kill)
  end)
end)
