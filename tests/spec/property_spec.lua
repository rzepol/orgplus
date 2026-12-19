-- Set and delete a property by command (Emacs: org-set-property, C-c C-x p,
-- and org-delete-property), compared with Emacs.
local H = require('helpers')

local doc = table.concat({
  '* Plain',                                   -- 1
  '* TODO Planned',                            -- 2
  '  SCHEDULED: <2030-03-08 Fri>',
  '  Body text.',
  '* With drawer',                             -- 5
  '  :PROPERTIES:',
  '  :CATEGORY: work',
  '  :END:',
  '* Body only',                               -- 9
  '  Some text.',
  '** Child :tag:',                            -- 11
  '   :PROPERTIES:',
  '   :Effort:   1:00',
  '   :END:',
  '* With logbook',                            -- 15
  '  :LOGBOOK:',
  '  - Note taken on [2030-03-01 Fri 10:00]',
  '  :END:',
  '* Two properties',                          -- 19
  ':PROPERTIES:',
  ':LOCATION: Chicago',
  ':TIMEZONE: US/Central',
  ':END:',
  '',
}, '\n')

local function nvim(path, line, fn)
  vim.cmd('edit ' .. vim.fn.fnameescape(path))
  vim.api.nvim_win_set_cursor(0, { line, 0 })
  local result = fn(require('orgmode').org_mappings)
  if type(result) == 'table' and result.wait then
    result:wait(5000)
  end
  vim.cmd('silent write')
  vim.cmd('bwipeout!')
  return H.read(path)
end

local function set_both(line, name, value)
  local a, b = H.tmp_org(doc), H.tmp_org(doc)
  H.emacs({ a, '--eval', ('(oracle-set-property %d "%s" "%s")'):format(line, name, value) })
  local out = nvim(b, line, function(mappings) return mappings:set_property(name, value) end)
  return H.read(a), out
end

local function delete_both(line, name)
  local a, b = H.tmp_org(doc), H.tmp_org(doc)
  H.emacs({ a, '--eval', ('(oracle-delete-property %d "%s")'):format(line, name) })
  local out = nvim(b, line, function(mappings) return mappings:delete_property(name) end)
  return H.read(a), out
end

describe('set a property (vs Emacs)', function()
  local cases = {
    { 'an entry with nothing gets a drawer', 1, 'LOCATION', 'Chicago' },
    { 'the drawer goes after the planning line, before the text', 2, 'LOCATION', 'Chicago' },
    { 'the cursor may be in the body of the entry', 4, 'LOCATION', 'Chicago' },
    { 'a new property is added at the end of the drawer', 5, 'TIMEZONE', 'US/Eastern' },
    { 'an existing property gets its new value', 5, 'CATEGORY', 'home' },
    { 'the name is matched in any case', 5, 'category', 'home' },
    { 'the drawer goes before body text', 9, 'LOCATION', 'Home office' },
    { 'a short name is padded', 11, 'ZETA', 'z' },
    { 'a padded value is replaced', 11, 'Effort', '2:30' },
    { 'an empty value', 11, 'LOCATION', '' },
    { 'the drawer goes before a logbook', 15, 'ZETA', 'z' },
    { 'a drawer at the margin stays there', 19, 'ZETA', 'z' },
    { 'a long name', 19, 'A_RATHER_LONG_PROPERTY_NAME', 'value with spaces' },
    { 'a value that is already there', 19, 'LOCATION', 'Chicago' },
  }
  for _, c in ipairs(cases) do
    it(c[1], function()
      local emacs, out = set_both(c[2], c[3], c[4])
      H.eq(emacs, out)
    end)
  end

  it('the file is unchanged when the value is the same', function()
    local _, out = set_both(19, 'LOCATION', 'Chicago')
    H.eq(doc, out)
  end)
end)

describe('delete a property (vs Emacs)', function()
  local cases = {
    { 'one of two', 19, 'LOCATION' },
    { 'the last one: the drawer goes too', 5, 'CATEGORY' },
    { 'the name in another case', 19, 'timezone' },
    { 'from the body of a child', 13, 'Effort' },
  }
  for _, c in ipairs(cases) do
    it(c[1], function()
      local emacs, out = delete_both(c[2], c[3])
      H.ok(emacs ~= doc, 'oracle did not change the file')
      H.eq(emacs, out)
    end)
  end

  it('a property the entry does not have: nothing changes', function()
    local b = H.tmp_org(doc)
    local out = nvim(b, 1, function(mappings) return mappings:delete_property('LOCATION') end)
    H.eq(doc, out)
  end)
end)

describe('property commands: asking', function()
  local Input = require('orgmode.ui.input')
  local Promise = require('orgmode.utils.promise')

  --- Run FN with the prompt answered from ANSWERS, in order. Returns what was asked.
  local function with_answers(answers, fn)
    local asked = {}
    local saved = Input.open
    Input.open = function(prompt, default, completion)
      table.insert(asked, { prompt = prompt, default = default, completion = completion })
      return Promise.resolve(answers[#asked])
    end
    -- The steps after an answer run later: wait for the command to finish
    -- before the real prompt is put back.
    local ok, err = pcall(function()
      local result = fn()
      if type(result) == 'table' and result.wait then
        result:wait(5000)
      end
    end)
    Input.open = saved
    if not ok then error(err, 0) end
    return asked
  end

  local with_all = table.concat({
    '#+PROPERTY: Kind_ALL errand "phone call" meeting',
    '* One',
    '  :PROPERTIES:',
    '  :LOCATION: Chicago',
    '  :Kind:     errand',
    '  :END:',
    '* Two',
    '  :PROPERTIES:',
    '  :LOCATION: New York',
    '  :Custom_Name: x',
    '  :END:',
    '* Three',
    '',
  }, '\n')

  it('asks for the name, then for the value, and sets it', function()
    local path = H.tmp_org(with_all)
    local asked
    local out = nvim(path, 12, function(mappings)
      local result
      asked = with_answers({ 'LOCATION', 'Boston' }, function() result = mappings:set_property(); return result end)
      return result
    end)
    H.eq('Property: ', asked[1].prompt)
    H.eq('LOCATION value: ', asked[2].prompt)
    H.ok(out:find('* Three\n:PROPERTIES:\n:LOCATION: Boston\n:END:\n', 1, true), out)
  end)

  it('the current value is offered for editing', function()
    local path = H.tmp_org(with_all)
    local asked
    nvim(path, 2, function(mappings)
      asked = with_answers({ 'LOCATION', 'Chicago' }, function() return mappings:set_property() end)
    end)
    H.eq('Chicago', asked[2].default)
    H.eq(with_all, H.read(path))
  end)

  it('names offered: those used in the file, as written, and the usual ones', function()
    local path = H.tmp_org(with_all)
    local asked
    nvim(path, 12, function(mappings)
      asked = with_answers({ nil }, function() return mappings:set_property() end)
    end)
    local complete = asked[1].completion
    H.eq({ 'CUSTOM_ID', 'Custom_Name' }, complete('cu'))
    H.eq({ 'Custom_Name' }, complete('custom_n'))
    H.eq({ 'LOCATION', 'LOGGING' }, complete('lo'))
    H.eq({ 'TIMEZONE', 'TIMEZONE_END' }, complete('time'))
    H.eq({ 'Kind' }, complete('k'))
  end)

  it('values offered: the ones in use in the file', function()
    local path = H.tmp_org(with_all)
    local asked
    nvim(path, 12, function(mappings)
      asked = with_answers({ 'LOCATION', nil }, function() return mappings:set_property() end)
    end)
    H.eq({ 'Chicago', 'New York' }, asked[2].completion(''))
    H.eq({ 'New York' }, asked[2].completion('n'))
  end)

  it('values offered: the allowed ones when NAME_ALL is set, quoted values whole', function()
    local path = H.tmp_org(with_all)
    local asked
    nvim(path, 12, function(mappings)
      asked = with_answers({ 'Kind', nil }, function() return mappings:set_property() end)
    end)
    H.eq({ 'errand', 'phone call', 'meeting' }, asked[2].completion(''))
  end)

  it('no name, or no value: nothing changes', function()
    local path = H.tmp_org(with_all)
    nvim(path, 12, function(mappings)
      with_answers({ '' }, function() return mappings:set_property() end)
      with_answers({ nil }, function() return mappings:set_property() end)
      with_answers({ 'LOCATION', nil }, function() return mappings:set_property() end)
    end)
    H.eq(with_all, H.read(path))
  end)

  it('a name with a space or a colon is refused', function()
    local path = H.tmp_org(with_all)
    nvim(path, 12, function(mappings)
      with_answers({ 'two words', 'x' }, function() return mappings:set_property() end)
      with_answers({ 'a:b', 'x' }, function() return mappings:set_property() end)
    end)
    H.eq(with_all, H.read(path))
  end)

  it('colons typed around the name are dropped', function()
    local path = H.tmp_org(with_all)
    local out = nvim(path, 12, function(mappings)
      local result
      with_answers({ ':ZETA:', 'z' }, function() result = mappings:set_property(); return result end)
      return result
    end)
    H.ok(out:find(':ZETA:     z\n', 1, true), out)
  end)

  it('delete offers the properties of the entry only', function()
    local path = H.tmp_org(with_all)
    local asked
    local out = nvim(path, 7, function(mappings)
      local result
      asked = with_answers({ 'Custom_Name' }, function() result = mappings:delete_property(); return result end)
      return result
    end)
    H.eq({ 'Custom_Name', 'LOCATION' }, asked[1].completion(''))
    H.ok(not out:find('Custom_Name', 1, true))
    H.ok(out:find('* Two\n  :PROPERTIES:\n  :LOCATION: New York\n  :END:\n', 1, true), out)
  end)

  it('delete on an entry without properties does not ask', function()
    local path = H.tmp_org(with_all)
    local asked
    nvim(path, 12, function(mappings)
      asked = with_answers({ 'LOCATION' }, function() return mappings:delete_property() end)
    end)
    H.eq({}, asked)
    H.eq(with_all, H.read(path))
  end)

  it('the keys are mapped in an org buffer and listed in the help', function()
    local path = H.tmp_org(with_all)
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    local prefix = require('orgmode.config').mappings.prefix
    H.ok(vim.fn.maparg(prefix .. 'xp', 'n') ~= '', 'xp is not mapped')
    H.ok(vim.fn.maparg(prefix .. 'xP', 'n') ~= '', 'xP is not mapped')
    vim.cmd('bwipeout!')
    for _, kind in ipairs({ 'org', 'agenda' }) do
      local content = table.concat(require('orgmode.objects.help').prepare_content(kind), '\n')
      H.ok(content:find('Set a property of the entry', 1, true), kind)
      H.ok(content:find('Delete a property of the entry', 1, true), kind)
    end
  end)

  it('from the agenda the entry of the line is changed and the agenda redrawn', function()
    local path = H.tmp_org('* TODO Errand\n  SCHEDULED: <2030-03-05 Tue>\n')
    H.close_agenda()
    require('orgmode').files:load(true):wait(20000)
    require('orgmode.api.agenda').agenda({ span = 'week', from = '2030-03-04', org_agenda_files = { path } })
    vim.wait(5000, function() return vim.bo.filetype == 'orgagenda' end, 20)
    local row
    for i, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
      if line:find('Errand') then row = i end
    end
    vim.api.nvim_win_set_cursor(0, { row, 0 })
    with_answers({ 'CATEGORY', 'town' }, function()
      require('orgmode').agenda:set_property()
      vim.wait(5000, function()
        return vim.bo.filetype == 'orgagenda' and vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]:find('town:') ~= nil
      end, 20)
    end)
    local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
    vim.cmd('silent! wall')
    H.close_agenda()
    vim.cmd('silent! %bwipeout!')
    H.ok(line:find('town:'), line)
    H.eq('* TODO Errand\n  SCHEDULED: <2030-03-05 Tue>\n  :PROPERTIES:\n  :CATEGORY: town\n  :END:\n', H.read(path))
  end)
end)

describe('#+TAGS: lines', function()
  local text = table.concat({
    '#+TAGS: @work(w) @home(h) { laptop(l) phone } urgent',
    '#+TAGS: [ area : garden kitchen ] \\n later',
    '#+TAGS: urgent',
    '* One :used:',
    '',
  }, '\n')

  it('declare tags, without their keys and group syntax, each once', function()
    local path = H.tmp_org(text)
    local file = require('orgmode').files:load_file_sync(path)
    H.eq({ '@work', '@home', 'laptop', 'phone', 'urgent', 'area', 'garden', 'kitchen', 'later' }, file:get_declared_tags())
  end)

  it('are offered with the tags in use when a tag is asked for', function()
    local path = H.tmp_org(text)
    local file = require('orgmode').files:load_file_sync(path)
    local tags = file:get_tags()
    for _, tag in ipairs({ '@work', 'phone', 'kitchen', 'used' }) do
      H.ok(vim.tbl_contains(tags, tag), tag .. ' is missing: ' .. vim.inspect(tags))
    end
    H.ok(not vim.tbl_contains(tags, '{') and not vim.tbl_contains(tags, ':'))
  end)

  it('a file without the line declares nothing', function()
    local path = H.tmp_org('* One :used:\n')
    local file = require('orgmode').files:load_file_sync(path)
    H.eq({}, file:get_declared_tags())
    H.eq({ 'used' }, file:get_tags())
  end)
end)
