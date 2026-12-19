-- Radio targets: in a buffer and in the exporters.
local H = require('tests.helpers')
local radio = require('orgmode.org.links.radio')

local text = '* Head\nA <<<Radio One>>> here and <<<two>>>.\nLater radio  one and RADIO ONE, not radio ones nor preradio one; two but not twofold.\n** Sub two\n'

describe('radio targets in a buffer', function()
  it('finds the targets and the words that point to them', function()
    local lines = vim.split(text, '\n')
    local targets = radio.targets(lines)
    H.eq({ 'radio one', 'two' }, { targets[1].key, targets[2].key })
    H.eq({ 2, 2 }, { targets[1].lnum, targets[1].col })
    local found = {}
    for _, match in ipairs(radio.matches(lines[3], targets)) do
      table.insert(found, lines[3]:sub(match.from + 1, match.to) .. '>' .. match.target.key)
    end
    H.eq({ 'radio  one>radio one', 'RADIO ONE>radio one', 'two>two' }, found)
    -- the target itself is not a link to itself
    H.eq(0, #radio.matches(lines[2], targets))
  end)

  it('a longer target wins over a shorter one inside it', function()
    local lines = { '<<<one>>> <<<one two>>>', 'see one two and one' }
    local found = {}
    for _, match in ipairs(radio.matches(lines[2], radio.targets(lines))) do
      table.insert(found, match.target.key)
    end
    H.eq({ 'one two', 'one' }, found)
  end)

  it('following the words goes to the target; elsewhere nothing happens', function()
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
    vim.wait(100)
    vim.api.nvim_win_set_cursor(0, { 3, 8 })
    require('orgmode').action('org_mappings.open_at_point')
    local at = vim.api.nvim_win_get_cursor(0)
    vim.api.nvim_win_set_cursor(0, { 4, 8 })
    require('orgmode').action('org_mappings.open_at_point')
    local second = vim.api.nvim_win_get_cursor(0)
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    H.eq(false, radio.follow())
    vim.cmd('bwipeout!')
    H.eq({ 2, 2 }, at)
    H.eq({ 2, 27 }, second)
  end)

  it('the words are shown as links, and follow the text as it changes', function()
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
    vim.wait(100)
    local buf = vim.api.nvim_get_current_buf()
    H.eq({ { 2, 6, 16 }, { 2, 21, 30 }, { 2, 65, 68 }, { 3, 7, 10 } }, radio.shown(buf))
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { 'No targets any more.' })
    vim.wait(400)
    local after = radio.shown(buf)
    vim.cmd('bwipeout!')
    H.eq({}, after)
  end)
end)

describe('radio targets in the exporters (compared with Emacs)', function()
  local doc = '#+OPTIONS: toc:nil\nA <<<radio one>>> here. Later Radio  One and radio\none again, not radio ones nor preradio one. In *bold radio one* and [[https://e.com][a radio one link]] and =radio one=.\n* Head radio one\n| radio one |\n'
  local function number_ids(out)
    local seen, count = {}, 0
    return (out:gsub('org%x%x%x%x%x%x%x', function(id)
      if not seen[id] then
        count = count + 1
        seen[id] = 'orgID' .. count
      end
      return seen[id]
    end))
  end
  for _, backend in ipairs({ 'html', 'md', 'latex', 'ascii' }) do
    it(backend, function()
      local path = H.tmp_org(doc)
      local expected = H.emacs({ path, '--eval', ('(oracle-export "%s")'):format(backend) })
      local ours = require('orgmode.export.' .. backend).export(vim.fn.readfile(path), { filename = path, body_only = true })
      H.eq(number_ids(expected), number_ids(ours))
    end)
  end

  it('without a target nothing changes', function()
    local parse = require('orgmode.export.parse')
    parse.document({ 'plain text' }, {})
    H.eq(1, #parse.inline('radio one'))
  end)
end)
