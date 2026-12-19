-- Several sets of TODO keywords in one file.
local H = require('tests.helpers')

local text = '#+TODO: TODO NEXT | DONE\n#+SEQ_TODO: REPORT BUG KNOWNCAUSE | FIXED\n#+TYP_TODO: Fred Sara | Finished\n* BUG one\n* Sara two\n* three\n'

local function open()
  vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
  vim.wait(100)
  return require('orgmode').files:get_current_file()
end

describe('TODO keywords: several sets in one file', function()
  it('every kind of keyword line is read, in the order of the file', function()
    local keywords = open():get_todo_keywords()
    vim.cmd('bwipeout!')
    H.eq({ 'TODO', 'NEXT', 'DONE', 'REPORT', 'BUG', 'KNOWNCAUSE', 'FIXED', 'Fred', 'Sara', 'Finished' }, keywords:all_values())
    H.eq(3, #keywords.sequences)
    H.eq('DONE', keywords:find('FIXED').type)
    H.eq('DONE', keywords:find('Finished').type)
    H.eq('TODO', keywords:find('Sara').type)
  end)

  it('headings carry the keywords of any set', function()
    local file = open()
    local headlines = file:get_headlines()
    local seen = {}
    for _, headline in ipairs(headlines) do
      table.insert(seen, tostring(headline:get_todo()) .. ':' .. headline:get_title())
    end
    vim.cmd('bwipeout!')
    H.eq({ 'BUG:one', 'Sara:two', 'nil:three' }, seen)
  end)

  it('the next and the previous state stay within the set of the keyword', function()
    local file = open()
    local TodoState = require('orgmode.objects.todo_state')
    local todos = file:get_todo_keywords()
    vim.cmd('bwipeout!')
    local function walk(from, method, steps)
      local state = TodoState:new({ current_state = from, todos = todos })
      local out = {}
      for _ = 1, steps do
        table.insert(out, state[method](state).value)
      end
      return out
    end
    H.eq({ 'KNOWNCAUSE', 'FIXED', '', 'TODO' }, walk('BUG', 'get_next', 4))
    H.eq({ 'REPORT', '', 'Finished' }, walk('BUG', 'get_prev', 3))
    H.eq({ 'Finished', '' }, walk('Sara', 'get_next', 2))
  end)

  it('a state is set by name across sets', function()
    open()
    vim.api.nvim_win_set_cursor(0, { 6, 0 })
    require('orgmode').org_mappings:_todo_change_state(nil, 'KNOWNCAUSE')
    local line = vim.api.nvim_buf_get_lines(0, 5, 6, false)[1]
    vim.cmd('bwipeout!')
    H.eq('* KNOWNCAUSE three', line)
  end)
end)
