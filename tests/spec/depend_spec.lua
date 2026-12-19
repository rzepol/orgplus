-- Dependencies by TRIGGER and BLOCKER properties (org-depend).
local H = require('helpers')
local Depend = require('orgmode.org.depend')
local config = require('orgmode.config')

local keywords = { TODO = false, NEXT = false, WAITING = false, DONE = true, CANCELLED = true }

local function lines_of(text)
  return vim.split(text, '\n', { plain = true })
end

describe('org-depend: blockers', function()
  local text = [[
* TODO First
* TODO Second
:PROPERTIES:
:BLOCKER: previous-sibling
:END:
* DONE Finished
:PROPERTIES:
:ID: done-one
:END:
* TODO Open
:PROPERTIES:
:ID: open-one
:END:
* TODO By id
:PROPERTIES:
:BLOCKER: done-one open-one
:END:
* TODO Only done
:PROPERTIES:
:BLOCKER: done-one nosuch-id
:END:
* TODO Free]]
  local lines = lines_of(text)

  it('the entry above at the same level blocks until it is done', function()
    H.eq('TODO First', Depend.blocker(lines, 2, keywords))
    local done = vim.deepcopy(lines)
    done[1] = '* DONE First'
    H.eq(nil, Depend.blocker(done, 2, keywords))
  end)

  it('entries named by ID block until they are done', function()
    H.eq('TODO Open', Depend.blocker(lines, 14, keywords))
    H.eq(nil, Depend.blocker(lines, 18, keywords))
  end)

  it('no property, no blocker; from a line inside the entry', function()
    H.eq(nil, Depend.blocker(lines, 22, keywords))
    H.eq('TODO First', Depend.blocker(lines, 4, keywords))
    H.eq(nil, Depend.blocker(lines, 1, keywords))
  end)

  it('an entry without a keyword is not done; the first entry has none above', function()
    H.eq('Plain', Depend.blocker(lines_of('* Plain\n* TODO B\n:PROPERTIES:\n:BLOCKER: previous-sibling\n:END:'), 2, keywords))
    H.eq(nil, Depend.blocker(lines_of('* TODO B\n:PROPERTIES:\n:BLOCKER: previous-sibling\n:END:'), 1, keywords))
    -- an entry of a higher level in between ends the search
    H.eq(nil, Depend.blocker(lines_of('** TODO A\n* Top\n** TODO B\n:PROPERTIES:\n:BLOCKER: previous-sibling\n:END:'), 3, keywords))
    -- entries below the one above are passed over
    H.eq('TODO A', Depend.blocker(lines_of('* TODO A\n** DONE child\n* TODO B\n:PROPERTIES:\n:BLOCKER: previous-sibling\n:END:'), 3, keywords))
  end)
end)

describe('org-depend: triggers', function()
  it('chain-siblings hands the keyword and the trigger to the next entry', function()
    local lines = lines_of('* DONE One\n:PROPERTIES:\n:TRIGGER: chain-siblings(NEXT)\n:END:\n** child\n* Two\ntext\n* Three')
    local done = Depend.trigger(lines, 1, keywords)
    H.eq({
      '* DONE One',
      ':PROPERTIES:',
      ':TRIGGER: chain-siblings(NEXT)',
      ':END:',
      '** child',
      '* NEXT Two',
      ':PROPERTIES:',
      ':TRIGGER:  chain-siblings(NEXT)',
      ':END:',
      'text',
      '* Three',
    }, lines)
    H.eq({ 'NEXT: NEXT Two' }, done)
  end)

  it('the keyword of the next entry is replaced; its drawer and tags are kept', function()
    local lines = lines_of('* DONE One\n:PROPERTIES:\n:TRIGGER: chain-siblings(NEXT)\n:END:\n* TODO Two    :tag:\nSCHEDULED: <2031-05-06 Tue>\n:PROPERTIES:\n:Owner: me\n:END:')
    Depend.trigger(lines, 1, keywords)
    H.eq('* NEXT Two    :tag:', lines[5])
    H.eq({ ':PROPERTIES:', ':Owner: me', ':TRIGGER:  chain-siblings(NEXT)', ':END:' }, vim.list_slice(lines, 7, 10))
  end)

  it('the last entry of its level has nothing to hand on to', function()
    local lines = lines_of('* Top\n** DONE One\n:PROPERTIES:\n:TRIGGER: chain-siblings(NEXT)\n:END:\n* Other')
    local before = vim.deepcopy(lines)
    H.eq({}, Depend.trigger(lines, 2, keywords))
    H.eq(before, lines)
  end)

  it('chain-siblings-scheduled hands on the date', function()
    local lines = lines_of('* DONE One\nSCHEDULED: <2031-05-06 Tue>\n:PROPERTIES:\n:TRIGGER: chain-siblings-scheduled\n:END:\n* TODO Two\n* TODO Three\nDEADLINE: <2031-06-01 Sun>')
    Depend.trigger(lines, 1, keywords)
    H.eq({ '* TODO Two', 'SCHEDULED: <2031-05-06 Tue>', ':PROPERTIES:', ':TRIGGER:  chain-siblings-scheduled', ':END:' }, vim.list_slice(lines, 6, 10))
    -- next to a deadline, and over an old date
    local other = lines_of('* DONE One\nSCHEDULED: <2031-05-06 Tue>\n:PROPERTIES:\n:TRIGGER: chain-siblings-scheduled\n:END:\n* TODO Three\nDEADLINE: <2031-06-01 Sun>')
    Depend.trigger(other, 1, keywords)
    H.eq('SCHEDULED: <2031-05-06 Tue> DEADLINE: <2031-06-01 Sun>', other[7])
    local old = lines_of('* DONE One\nSCHEDULED: <2031-05-06 Tue>\n:PROPERTIES:\n:TRIGGER: chain-siblings-scheduled\n:END:\n* TODO Four\nSCHEDULED: <2030-01-01 Tue>')
    Depend.trigger(old, 1, keywords)
    H.eq('SCHEDULED: <2031-05-06 Tue>', old[7])
    -- without a date nothing happens
    local none = lines_of('* DONE One\n:PROPERTIES:\n:TRIGGER: chain-siblings-scheduled\n:END:\n* TODO Two')
    H.eq({}, Depend.trigger(none, 1, keywords))
  end)

  it('an entry named by ID gets a keyword; several triggers work together', function()
    local lines = lines_of('* DONE One\n:PROPERTIES:\n:TRIGGER: far(WAITING) chain-siblings(NEXT) nosuch(TODO)\n:END:\n* Two\n* Elsewhere\n** Far entry\n:PROPERTIES:\n:ID: far\n:END:')
    local done = Depend.trigger(lines, 1, keywords)
    local text = table.concat(lines, '\n')
    H.ok(text:find('** WAITING Far entry', 1, true), text)
    H.ok(text:find('* NEXT Two', 1, true), text)
    H.eq(2, #done)
  end)

  it('the same trigger is not written twice', function()
    local lines = lines_of('* DONE One\n:PROPERTIES:\n:TRIGGER: chain-siblings(NEXT)\n:END:\n* Two\n:PROPERTIES:\n:TRIGGER: chain-siblings(NEXT) other(TODO)\n:END:')
    Depend.trigger(lines, 1, keywords)
    H.eq(':TRIGGER: chain-siblings(NEXT) other(TODO)', lines[7])
  end)
end)

describe('org-depend: in a buffer', function()
  local function with(settings, run)
    local saved = {}
    for option, value in pairs(settings) do
      saved[option] = config[option]
      config[option] = value
    end
    local ok, err = pcall(run)
    for option in pairs(settings) do
      config[option] = saved[option]
    end
    if not ok then
      error(err, 0)
    end
  end

  local function row_of(path, heading)
    for row, line in ipairs(vim.fn.readfile(path)) do
      if line == heading then
        return row
      end
    end
    error('no line ' .. heading)
  end

  it('finishing an entry sets off its trigger, and the chain goes on', function()
    local path = H.tmp_org('* TODO One\n:PROPERTIES:\n:TRIGGER: chain-siblings(TODO)\n:END:\n* Two\n* Three\n')
    local text = H.nvim_set_todo(path, 1, 'd')
    H.ok(text:find('* DONE One', 1, true), text)
    H.ok(text:find('* TODO Two\n:PROPERTIES:\n:TRIGGER:  chain-siblings(TODO)\n:END:', 1, true), text)
    text = H.nvim_set_todo(path, row_of(path, '* TODO Two'), 'd')
    H.ok(text:find('* TODO Three\n:PROPERTIES:\n:TRIGGER:  chain-siblings(TODO)\n:END:', 1, true), text)
  end)

  it('a change that does not finish the entry sets nothing off', function()
    local path = H.tmp_org('* One\n:PROPERTIES:\n:TRIGGER: chain-siblings(TODO)\n:END:\n* Two\n')
    local text = H.nvim_set_todo(path, 1, 't')
    H.ok(text:find('* TODO One', 1, true), text)
    H.ok(text:find('\n* Two', 1, true), text)
  end)

  it('a blocked entry stays as it is until what blocks it is done', function()
    local path = H.tmp_org('* TODO One\n* TODO Two\n:PROPERTIES:\n:BLOCKER: previous-sibling\n:END:\n')
    local text = H.nvim_set_todo(path, 2, 'd')
    H.ok(text:find('* TODO Two', 1, true), text)
    H.nvim_set_todo(path, 1, 'd')
    text = H.nvim_set_todo(path, row_of(path, '* TODO Two'), 'd')
    H.ok(text:find('* DONE Two', 1, true), text)
  end)

  it('can be switched off', function()
    with({ org_depend = false }, function()
      local path = H.tmp_org('* TODO One\n:PROPERTIES:\n:TRIGGER: chain-siblings(TODO)\n:END:\n* Two\n* TODO Three\n:PROPERTIES:\n:BLOCKER: previous-sibling\n:END:\n')
      local text = H.nvim_set_todo(path, 1, 'd')
      H.ok(not text:find('* TODO Two', 1, true), text)
      text = H.nvim_set_todo(path, row_of(path, '* TODO Three'), 'd')
      H.ok(text:find('* DONE Three', 1, true), text)
    end)
  end)
end)
