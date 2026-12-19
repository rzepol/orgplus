-- Capture: the clock options of a template, templates offered by context,
-- and the %A placeholder.
local H = require('helpers')
local Template = require('orgmode.capture.template')
local Contexts = require('orgmode.capture.contexts')
local config = require('orgmode.config')

local function capture(path, properties, template)
  local org = require('orgmode')
  properties = vim.tbl_extend('force', { immediate_finish = true }, properties or {})
  template = template or '* New entry'
  org.capture:open_template(Template:new({
    template = template,
    target = path,
    headline = 'Inbox',
    properties = properties,
  }))
  local marker = vim.split(template, '\n')[1]
  vim.wait(3000, function()
    return H.read(path):find(marker, 1, true) ~= nil
  end, 20)
  vim.wait(200)
  return H.read(path)
end

local function stop_clock()
  local clock = require('orgmode').clock
  pcall(function()
    clock:update_clocked_headline()
    if clock.clocked_headline and clock.clocked_headline:is_clocked_in() then
      local done = clock:org_clock_out()
      if done and done.wait then
        done:wait()
      end
    end
  end)
  clock.clocked_headline = nil
end

local base = '* Inbox\n* Other\n'

describe('capture clock options', function()
  it('without clock_in no clock is written', function()
    vim.cmd('silent! %bwipeout!')
    local text = capture(H.tmp_org(base))
    H.ok(not text:find('CLOCK:', 1, true))
  end)

  it('clock_in writes a closed clock into the filed entry', function()
    vim.cmd('silent! %bwipeout!')
    local text = capture(H.tmp_org(base), { clock_in = true })
    local at = text:find('** New entry', 1, true)
    H.ok(at, text)
    local entry = text:sub(at, text:find('* Other', 1, true) - 1)
    H.ok(entry:find(':LOGBOOK:', 1, true), entry)
    H.ok(entry:match('CLOCK: %[%d%d%d%d%-%d%d%-%d%d %a+ %d%d:%d%d%]%-%-%[%d%d%d%d%-%d%d%-%d%d %a+ %d%d:%d%d%] => +%d+:%d%d'), entry)
    stop_clock()
  end)

  it('the clock is in the new entry, not in its target heading', function()
    vim.cmd('silent! %bwipeout!')
    local text = capture(H.tmp_org(base), { clock_in = true })
    local inbox = text:sub(1, text:find('** New entry', 1, true) - 1)
    H.ok(not inbox:find('CLOCK:', 1, true), text)
    stop_clock()
  end)

  it('clock_keep leaves the clock running in the entry', function()
    vim.cmd('silent! %bwipeout!')
    local path = H.tmp_org(base)
    local text = capture(path, { clock_in = true, clock_keep = true })
    H.ok(text:match('CLOCK: %[%d%d%d%d%-%d%d%-%d%d %a+ %d%d:%d%d%]\n'), text)
    H.ok(not text:find('%]%-%-%['), text)
    local clock = require('orgmode').clock
    H.ok(clock.clocked_headline and clock.clocked_headline:get_title() == 'New entry')
    stop_clock()
  end)

  local function with_running(properties)
    vim.cmd('silent! %bwipeout!')
    local other = H.tmp_org('* Running task\n* Idle\n')
    local org = require('orgmode')
    vim.cmd('edit ' .. vim.fn.fnameescape(other))
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    org.clock:org_clock_in()
    vim.wait(100)
    vim.cmd('silent write')
    local path = H.tmp_org(base)
    local text = capture(path, properties)
    vim.wait(300)
    vim.cmd('silent! wall')
    return text, H.read(other)
  end

  it('a clock running elsewhere is stopped when the capture clocks in', function()
    local text, other = with_running({ clock_in = true })
    H.ok(text:find('CLOCK:', 1, true))
    H.ok(other:find('%]%-%-%['), other)
    local _, clocks = other:gsub('CLOCK:', '')
    H.eq(1, clocks)
    stop_clock()
  end)

  it('clock_resume starts the interrupted clock again', function()
    local text, other = with_running({ clock_in = true, clock_resume = true })
    H.ok(text:find('%]%-%-%['), text)
    local _, clocks = other:gsub('CLOCK:', '')
    H.eq(2, clocks, other)
    -- the newest line is the running one
    H.ok(other:match('CLOCK: %[[^%]]+%]\n'), other)
    local clock = require('orgmode').clock
    clock:update_clocked_headline()
    H.eq('Running task', clock.clocked_headline and clock.clocked_headline:get_title())
    stop_clock()
  end)

  it('clock_keep wins over clock_resume', function()
    local _, other = with_running({ clock_in = true, clock_keep = true, clock_resume = true })
    local _, clocks = other:gsub('CLOCK:', '')
    H.eq(1, clocks, other)
    local clock = require('orgmode').clock
    H.eq('New entry', clock.clocked_headline and clock.clocked_headline:get_title())
    stop_clock()
  end)

  it('without clock_in a running clock is left alone', function()
    local _, other = with_running({})
    H.ok(not other:find('%]%-%-%['), other)
    stop_clock()
  end)

  it('the options are validated as booleans', function()
    local ok = pcall(Template.new, Template, { template = '* x', properties = { clock_in = 'yes' } })
    H.ok(not ok)
  end)
end)

describe('capture templates in contexts', function()
  local here = { file = '/home/u/notes/refs.bib', buffer = 'refs.bib', mode = 'bib' }

  it('a rule holds when its condition matches', function()
    H.ok(Contexts.rule_holds({ in_file = '\\.bib$' }, here))
    H.ok(not Contexts.rule_holds({ in_file = '\\.org$' }, here))
    H.ok(Contexts.rule_holds({ not_in_file = '\\.org$' }, here))
    H.ok(not Contexts.rule_holds({ not_in_file = 'notes' }, here))
    H.ok(Contexts.rule_holds({ in_mode = 'bib' }, here))
    H.ok(not Contexts.rule_holds({ not_in_mode = 'bib' }, here))
    H.ok(Contexts.rule_holds({ in_buffer = '^refs' }, here))
    H.ok(not Contexts.rule_holds({ not_in_buffer = '^refs' }, here))
  end)

  it('every condition of one rule must hold', function()
    H.ok(Contexts.rule_holds({ in_file = 'notes', in_mode = 'bib' }, here))
    H.ok(not Contexts.rule_holds({ in_file = 'notes', in_mode = 'org' }, here))
  end)

  it('a function rule and a `when` condition get the context', function()
    H.ok(Contexts.rule_holds(function(c)
      return c.mode == 'bib'
    end, here))
    H.ok(not Contexts.rule_holds({ when = function(c)
      return c.mode == 'org'
    end }, here))
    H.ok(not Contexts.rule_holds(function()
      error('boom')
    end, here))
  end)

  it('an empty rule and a buffer without a file', function()
    H.ok(not Contexts.rule_holds({}, here))
    H.ok(not Contexts.rule_holds({ in_file = '.' }, { file = '', buffer = '', mode = '' }))
    H.ok(Contexts.rule_holds({ not_in_file = '.' }, { file = '', buffer = '', mode = '' }))
  end)

  local function with_rules(rules, body)
    local before = config.org_capture_templates_contexts
    config.org_capture_templates_contexts = rules
    local ok, err = pcall(body)
    config.org_capture_templates_contexts = before
    if not ok then
      error(err, 0)
    end
  end

  it('a template without rules is always offered', function()
    with_rules({ b = { { in_mode = 'org' } } }, function()
      H.ok(Contexts.offered('t', here))
      H.ok(not Contexts.offered('b', here))
    end)
  end)

  it('any one of several rules is enough; a single rule needs no list', function()
    with_rules({ b = { { in_mode = 'org' }, { in_file = 'bib' } }, c = { in_mode = 'bib' }, d = function()
      return false
    end }, function()
      H.ok(Contexts.offered('b', here))
      H.ok(Contexts.offered('c', here))
      H.ok(not Contexts.offered('d', here))
    end)
  end)

  local function menu_keys(templates, context)
    local capture = require('orgmode').capture
    capture.context = context
    local keys = {}
    for _, item in ipairs(capture:_create_menu_items(templates)) do
      table.insert(keys, item.key)
    end
    capture.context = nil
    return table.concat(keys)
  end

  it('the capture menu leaves out templates whose rules fail', function()
    local templates = {
      t = Template:new({ description = 'Task', template = '* TODO %?' }),
      b = Template:new({ description = 'Bib', template = '* %?' }),
      j = Template:new({ description = 'Journal', template = '* %?' }),
    }
    with_rules({ b = { { in_mode = 'bib' } }, j = { { in_mode = 'org' } } }, function()
      H.eq('bt', menu_keys(templates, here))
      H.eq('jt', menu_keys(templates, { file = '/x/a.org', buffer = 'a.org', mode = 'org' }))
    end)
    H.eq('bjt', menu_keys(templates, here))
  end)

  it('rules for a two-key template use the full key', function()
    local sub = { w = Template:new({ description = 'Work', template = '* %?' }), h = Template:new({ description = 'Home', template = '* %?' }) }
    local capture = require('orgmode').capture
    with_rules({ tw = { { in_mode = 'org' } } }, function()
      capture.context = here
      local keys = {}
      for _, item in ipairs(capture:_create_menu_items(sub, 't')) do
        table.insert(keys, item.key)
      end
      capture.context = nil
      H.eq('h', table.concat(keys))
    end)
  end)

  it('the context is taken from the buffer the capture starts in', function()
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org('* A\n')))
    local c = Contexts.here()
    H.eq('org', c.mode)
    H.ok(c.file:match('%.org$'))
  end)
end)

describe('capture %A', function()
  local Input = require('orgmode.ui.input')

  local function compile(answer)
    local path = H.tmp_org('* Here\ntext\n')
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    local open = Input.open
    Input.open = function()
      return require('orgmode.utils.promise').resolve(answer)
    end
    local template = Template:new({ template = '* Note %A' })
    local ok, content = pcall(function()
      return template:compile():wait()
    end)
    Input.open = open
    H.ok(ok, tostring(content))
    return type(content) == 'table' and table.concat(content, '\n') or content, path
  end

  it('asks for a description and makes a link with it', function()
    local content, path = compile('the note')
    H.eq(('* Note [[file:%s::2][the note]]'):format(path), content)
  end)

  it('an empty description gives a bare link', function()
    local content, path = compile('')
    H.eq(('* Note [[file:%s::2]]'):format(path), content)
  end)
end)
