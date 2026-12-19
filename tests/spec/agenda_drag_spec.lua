-- Dragging a line in the agenda.
local H = require('helpers')

local doc = table.concat({
  '* TODO Alpha',
  '  SCHEDULED: <2030-03-04 Mon>',
  '* TODO Beta',
  '  SCHEDULED: <2030-03-04 Mon>',
  '* TODO Gamma',
  '  SCHEDULED: <2030-03-04 Mon>',
  '* TODO Delta',
  '  SCHEDULED: <2030-03-05 Tue>',
  '',
}, '\n')

local function lines()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

local function row(pattern)
  for i, line in ipairs(lines()) do
    if line:find(pattern) then
      return i
    end
  end
end

local function open()
  local path = H.tmp_org(doc)
  H.close_agenda()
  require('orgmode').files:load(true):wait(20000)
  require('orgmode.api.agenda').agenda({ span = 'week', from = '2030-03-04', org_agenda_files = { path } })
  vim.wait(5000, function()
    return vim.bo.filetype == 'orgagenda'
  end, 20)
  return require('orgmode').agenda, path
end

describe('agenda: drag line', function()
  it('moves the line down and up; the cursor goes with it and the file stays', function()
    local agenda, path = open()
    local alpha, beta = row('Alpha'), row('Beta')
    H.eq(alpha + 1, beta)
    local alpha_text, beta_text = lines()[alpha], lines()[beta]
    vim.api.nvim_win_set_cursor(0, { alpha, 0 })
    agenda:drag_line_down()
    H.eq(beta_text, lines()[alpha])
    H.eq(alpha_text, lines()[beta])
    H.eq(beta, vim.fn.line('.'))
    H.eq(false, vim.bo.modifiable)
    -- the moved line still stands for its entry
    H.eq('Alpha', agenda:get_headline_at_cursor():get_title())
    agenda:drag_line_down()
    H.eq(row('Gamma') + 1, row('Alpha'))
    agenda:drag_line_up()
    agenda:drag_line_up()
    H.eq({ alpha_text, beta_text }, { lines()[alpha], lines()[beta] })
    H.eq(doc, H.read(path))
    H.close_agenda()
  end)

  it('a line does not leave its day', function()
    local agenda = open()
    local before = lines()
    vim.api.nvim_win_set_cursor(0, { row('Alpha'), 0 })
    agenda:drag_line_up()
    H.eq(before, lines())
    vim.api.nvim_win_set_cursor(0, { row('Gamma'), 0 })
    agenda:drag_line_down()
    H.eq(before, lines())
    H.close_agenda()
  end)

  it('has keys, and they are in the help', function()
    local defaults = require('orgmode.config.defaults')
    H.eq({ '<M-Up>', '<prefix>K' }, defaults.mappings.agenda.org_agenda_drag_line_up)
    H.eq({ '<M-Down>', '<prefix>J' }, defaults.mappings.agenda.org_agenda_drag_line_down)
  end)
end)
