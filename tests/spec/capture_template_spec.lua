-- Capture templates: %i (the selected text), %c, %l, %\N, and the options
-- immediate_finish and jump_to_captured.
local H = require('helpers')
local Template = require('orgmode.capture.template')

local function compiled(template, initial)
  local t = Template:new({ template = template })
  t.initial_content = initial
  local result
  t:compile():next(function(lines)
    result = lines
  end)
  vim.wait(2000, function()
    return result ~= nil
  end, 10)
  return table.concat(result, '\n')
end

local function trimmed(text)
  return (text:gsub('%s+$', ''))
end

local function elisp(text)
  return '"' .. text:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\n', '\\n') .. '"'
end

describe('capture %i (vs Emacs)', function()
  local cases = {
    { 'indented: every line gets the indentation', '* Note\n  %i\n', 'one\ntwo\nthree' },
    { 'a quote mark before it goes before every line', '* Note\n  > %i tail\n', 'one\ntwo' },
    { 'in the heading', '* Note %i\n', 'one' },
    { 'at the start of a line', '* Note\n%i\nafter\n', 'one\ntwo' },
    { 'twice', '* Note\n  %i\n  - %i\n', 'a\nb' },
    { 'a selection with an empty line', '* Note\n  %i\n', 'a\n\nb' },
    { 'a selection that holds a percent sign', '* Note\n  %i\n', '100% sure\n50%' },
  }
  for _, case in ipairs(cases) do
    it(case[1], function()
      local emacs = H.emacs({ '--eval', ('(oracle-capture-fill %s %s)'):format(elisp(case[2]), elisp(case[3])) })
      H.eq(trimmed(emacs), trimmed(compiled(case[2], case[3])))
    end)
  end
end)

describe('capture %i: without Emacs', function()
  it('nothing selected: it stands for nothing', function()
    H.eq('* Note\n  \nend', compiled('* Note\n  %i\nend', nil))
  end)
  it('placeholders inside the selected text are left as they are', function()
    H.eq('* Note\n  see %t and %^{x} and %i', compiled('* Note\n  %i', 'see %t and %^{x} and %i'))
  end)
  it('a template without it is not changed by a selection', function()
    H.eq('* Note', compiled('* Note', 'selected'))
  end)
end)

describe('capture: other placeholders', function()
  it('%c is what was last yanked', function()
    vim.fn.setreg('"', 'yanked text')
    H.eq('* yanked text', compiled('* %c'))
  end)

  it('%l is a link to the place the capture began at', function()
    local path = H.tmp_org('* A\n* B\n')
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    local got = compiled('* Note\n  %l')
    vim.cmd('silent! %bwipeout!')
    H.eq(('* Note\n  [[file:%s::2]]'):format(path), got)
  end)

  it('%\\1 repeats what was typed at the first prompt, %\\2 at the second', function()
    local input = vim.fn.input
    local answers = { 'Milk', 'Shop' }
    local i = 0
    vim.fn.input = function()
      i = i + 1
      return answers[i]
    end
    local ok, got = pcall(compiled, '* %^{What} at %^{Where}\n  %\\2: %\\1, %\\1')
    vim.fn.input = input
    H.ok(ok, got)
    H.eq('* Milk at Shop\n  Shop: Milk, Milk', got)
  end)

  it('an answer with a percent sign is kept', function()
    local input = vim.fn.input
    vim.fn.input = function()
      return '50% off'
    end
    local ok, got = pcall(compiled, '* %^{What}\n  %\\1')
    vim.fn.input = input
    H.ok(ok, got)
    H.eq('* 50% off\n  50% off', got)
  end)
end)

describe('capture: template options', function()
  local function capture(opts, before)
    local org = require('orgmode')
    vim.cmd('silent! %bwipeout!')
    if before then
      before()
    end
    org.capture:open_template(Template:new(opts))
    if not (opts.properties and opts.properties.immediate_finish) then
      -- the window opens once the template is filled in
      vim.wait(3000, function()
        return vim.b.org_capture == true
      end, 10)
    end
    return org
  end

  it('immediate_finish files the entry without waiting', function()
    local target = H.tmp_org('* Existing\n')
    capture({ template = '* Quick note', target = target, properties = { immediate_finish = true } })
    vim.wait(3000, function()
      return H.read(target):find('Quick note', 1, true) ~= nil
    end, 20)
    H.eq('* Existing\n* Quick note\n', H.read(target))
    H.ok(not vim.b.org_capture, 'the capture window is still open')
    vim.cmd('silent! %bwipeout!')
  end)

  it('immediate_finish with %? in the template: not left in insert mode', function()
    local target = H.tmp_org('* Existing\n')
    capture({ template = '* Quick %?', target = target, properties = { immediate_finish = true } })
    vim.wait(3000, function()
      return H.read(target):find('Quick', 1, true) ~= nil
    end, 20)
    H.ok(H.read(target):find('* Quick', 1, true), H.read(target))
    H.eq('n', vim.fn.mode())
    vim.cmd('silent! %bwipeout!')
  end)

  it('without the option the window stays open', function()
    local target = H.tmp_org('* Existing\n')
    local org = capture({ template = '* Slow note', target = target })
    vim.wait(200)
    H.eq('* Existing\n', H.read(target))
    H.ok(vim.b.org_capture, 'the capture window is not open')
    org.capture:kill()
    vim.cmd('silent! %bwipeout!')
  end)

  it('jump_to_captured goes to the entry in its file', function()
    local target = H.tmp_org('* Existing\ntext\n* Other\n')
    local org = capture({ template = '* Jumped to', target = target, properties = { jump_to_captured = true } })
    org.capture:refile()
    H.eq(target, vim.api.nvim_buf_get_name(0))
    H.eq('* Jumped to', vim.api.nvim_get_current_line())
    vim.cmd('silent! %bwipeout!')
  end)

  it('jump_to_captured under a heading, with empty lines before the entry', function()
    local target = H.tmp_org('* Inbox\n** Old\n* Other\n')
    local org = capture({
      template = '* Filed',
      target = target,
      headline = 'Inbox',
      properties = { jump_to_captured = true, empty_lines = { before = 1 } },
    })
    org.capture:refile()
    H.eq(target, vim.api.nvim_buf_get_name(0))
    H.eq('** Filed', vim.api.nvim_get_current_line())
    H.eq({ '* Inbox', '** Old', '', '** Filed', '* Other' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    vim.cmd('silent! %bwipeout!')
  end)

  it('both options together', function()
    local target = H.tmp_org('* Existing\n')
    capture({ template = '* Both', target = target, properties = { immediate_finish = true, jump_to_captured = true } })
    vim.wait(3000, function()
      return vim.api.nvim_buf_get_name(0) == target and vim.api.nvim_get_current_line() == '* Both'
    end, 20)
    H.eq(target, vim.api.nvim_buf_get_name(0))
    H.eq('* Both', vim.api.nvim_get_current_line())
    vim.cmd('silent! %bwipeout!')
  end)

  it('an option of the wrong type is refused', function()
    H.ok(not pcall(Template.new, Template, { template = '* x', properties = { immediate_finish = 'yes' } }))
  end)
end)

describe('capture: started with a selection', function()
  local function prompt_with(keys)
    local org = require('orgmode')
    vim.cmd('silent! %bwipeout!')
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org('* A\nfirst line\nsecond line\nthird\n')))
    local seen
    local create = org.capture._create_prompt
    org.capture._create_prompt = function(self)
      seen = self.initial_content
    end
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    -- through a key, as the capture key does it: the selection is still active when prompt() runs
    local ok, err = true, nil
    vim.keymap.set({ 'n', 'x' }, '<F9>', function()
      ok, err = pcall(function()
        org.capture:prompt()
      end)
    end, { buffer = true })
    vim.cmd('normal! zR')
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys .. '<F9>', true, false, true), 'mx', false)
    org.capture._create_prompt = create
    local mode = vim.fn.mode()
    vim.cmd('silent! %bwipeout!')
    H.ok(ok, err)
    return seen, mode
  end

  it('whole lines', function()
    local seen, mode = prompt_with('Vj')
    H.eq('first line\nsecond line', seen)
    H.eq('n', mode)
  end)
  it('part of a line', function()
    H.eq('first', (prompt_with('ve')))
  end)
  it('no selection', function()
    H.eq(nil, (prompt_with('l')))
  end)
  it('a block', function()
    H.eq('fir\nsec', (prompt_with('<C-v>jll')))
  end)
  it('the selection goes to the template that is opened, and only to that one', function()
    local org = require('orgmode')
    local target = H.tmp_org('* Existing\n')
    local function opened()
      vim.wait(3000, function()
        return vim.b.org_capture == true
      end, 10)
    end
    vim.cmd('silent! %bwipeout!')
    org.capture.initial_content = 'picked\ntext'
    org.capture:open_template(Template:new({ template = '* Note\n  %i', target = target }))
    opened()
    H.eq({ '* Note', '  picked', '  text' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    org.capture:kill()
    org.capture:open_template(Template:new({ template = '* Note\n  %i', target = target }))
    opened()
    H.eq({ '* Note', '  ' }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
    org.capture:kill()
    vim.cmd('silent! %bwipeout!')
  end)
  it('the capture key is mapped for a selection too', function()
    local entry = require('orgmode.config.mappings').global.org_capture
    H.eq({ 'n', 'x' }, entry.modes)
  end)
end)
