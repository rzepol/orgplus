-- The tag menu: tags declared with keys are toggled with one key each.
local H = require('helpers')
local Menu = require('orgmode.org.tag_menu')

local function tags(items)
  return vim.tbl_map(function(item)
    return item.newline and '\\n' or ('%s(%s)%s'):format(item.tag, item.key or '', item.group and ('#' .. item.group) or '')
  end, items)
end

--- A getchar that gives KEYS one after the other, then <CR>.
local function typing(keys)
  local i = 0
  return function()
    i = i + 1
    return keys[i] or '\r'
  end
end

local quiet = function() end

describe('tag menu: the declaration', function()
  it('tags with keys, without keys, and exclusive groups', function()
    H.eq({ '@work(w)', '@home(h)', 'laptop(l)#1', 'phone()#1', 'urgent()' },
      tags(Menu.parse({ '@work(w) @home(h) { laptop(l) phone } urgent' })))
  end)

  it('several lines add up, a tag counts once, groups are numbered', function()
    H.eq({ 'a(a)#1', 'b()#1', 'c()', 'd()#2', 'e(x)#2' },
      tags(Menu.parse({ '{ a(a) b } c', 'c { d e(x) } a' })))
  end)

  it('a line break and group tags', function()
    H.eq({ 'one()', '\\n', 'area()', 'garden()', 'kitchen()' },
      tags(Menu.parse({ 'one \\n [ area : garden kitchen ]' })))
  end)

  it('words that are not tags are left out', function()
    H.eq({ 'ok()' }, tags(Menu.parse({ 'ok not-a-tag a.b' })))
  end)

  it('has_keys', function()
    H.eq(true, Menu.has_keys(Menu.parse({ 'a b(b)' })))
    H.eq(false, Menu.has_keys(Menu.parse({ 'a b' })))
    H.eq(false, Menu.has_keys({}))
  end)
end)

describe('tag menu: keys', function()
  it('a tag without a key gets its first letter, @ aside', function()
    H.eq({ '@work(w)', 'urgent(u)' }, tags(Menu.items(Menu.parse({ '@work urgent' }), {})))
  end)

  it('a letter that is taken is not given twice: the next free digit', function()
    H.eq({ 'work(w)', 'waiting(0)', 'weekly(1)' }, tags(Menu.items(Menu.parse({ 'work(w) waiting weekly' }), {})))
  end)

  it('a declared key is kept even when an earlier tag would like the letter', function()
    H.eq({ 'home(0)', 'hobby(h)' }, tags(Menu.items(Menu.parse({ 'home hobby(h)' }), {})))
  end)

  it('tags of the entry that are not declared are added at the end', function()
    H.eq({ 'work(w)', 'odd(o)', 'other(0)' }, tags(Menu.items(Menu.parse({ 'work(w)' }), { 'work', 'odd', 'other' })))
  end)

  it('the declaration itself is not changed', function()
    local declared = Menu.parse({ 'work' })
    Menu.items(declared, { 'x' })
    H.eq({ 'work()' }, tags(declared))
  end)
end)

describe('tag menu: toggling', function()
  local items = Menu.items(Menu.parse({ 'work(w) { laptop(l) phone(p) desk(d) } urgent(u)' }), {})

  it('on, at the end', function()
    H.eq({ 'a', 'work' }, Menu.toggle({ 'a' }, items, 'work'))
  end)

  it('off, the others keep their order', function()
    H.eq({ 'a', 'b' }, Menu.toggle({ 'a', 'work', 'b' }, items, 'work'))
  end)

  it('a tag of a group replaces the other of its group', function()
    H.eq({ 'work', 'urgent', 'phone' }, Menu.toggle({ 'work', 'laptop', 'urgent' }, items, 'phone'))
  end)

  it('turning a group tag off leaves nothing of the group', function()
    H.eq({ 'work' }, Menu.toggle({ 'work', 'laptop' }, items, 'laptop'))
  end)

  it('a tag outside the group does not disturb it', function()
    H.eq({ 'laptop', 'urgent' }, Menu.toggle({ 'laptop' }, items, 'urgent'))
  end)

  it('the list given is not changed', function()
    local selected = { 'laptop' }
    Menu.toggle(selected, items, 'phone')
    H.eq({ 'laptop' }, selected)
  end)
end)

describe('tag menu: the keys typed', function()
  local function run(declaration, current, keys, ask)
    local items = Menu.items(Menu.parse({ declaration }), current)
    return Menu.open(items, current, { getchar = typing(keys), echo = quiet, ask = ask })
  end

  it('keys toggle, Enter accepts', function()
    H.eq({ 'old', 'work', 'urgent' }, run('work(w) home(h) urgent(u)', { 'old' }, { 'w', 'u' }))
  end)

  it('the same key twice changes nothing', function()
    H.eq({ 'old' }, run('work(w)', { 'old' }, { 'w', 'w' }))
  end)

  it('Escape and Ctrl-C cancel', function()
    H.eq(nil, run('work(w)', { 'old' }, { 'w', '\27' }))
    H.eq(nil, run('work(w)', { 'old' }, { '\3' }))
  end)

  it('Space clears, and tags can be chosen after it', function()
    H.eq({}, run('work(w)', { 'old', 'work' }, { ' ' }))
    H.eq({ 'work' }, run('work(w)', { 'old' }, { ' ', 'w' }))
  end)

  it('q accepts, unless q is the key of a tag', function()
    H.eq({ 'work' }, run('work(w)', {}, { 'w', 'q', 'w' }))
    H.eq({ 'quiet' }, run('quiet(q)', {}, { 'q' }))
  end)

  it('a key that belongs to no tag is ignored', function()
    H.eq({ 'work' }, run('work(w)', {}, { 'z', '9', 'w' }))
  end)

  it('a tag of the entry that is not declared can be turned off by its own key', function()
    H.eq({}, run('work(w)', { 'odd' }, { 'o' }))
  end)

  it('Tab asks for a tag in full; a new one is added, a set one removed', function()
    H.eq({ 'old', 'brand_new' }, run('work(w)', { 'old' }, { '\t' }, function() return 'brand_new' end))
    H.eq({}, run('work(w)', { 'old' }, { '\t' }, function() return ':old:' end))
    H.eq({ 'old' }, run('work(w)', { 'old' }, { '\t' }, function() return nil end))
  end)

  it('a tag typed in full obeys its group', function()
    H.eq({ 'phone' }, run('{ laptop(l) phone(p) }', { 'laptop' }, { '\t' }, function() return 'phone' end))
  end)

  it('exclusive group by keys', function()
    H.eq({ 'desk' }, run('{ laptop(l) phone(p) desk(d) }', {}, { 'l', 'p', 'd' }))
  end)

  it('shows the tags chosen so far, the keys and the groups', function()
    local shown = {}
    local items = Menu.items(Menu.parse({ 'work(w) { laptop(l) phone(p) }' }), { 'old' })
    Menu.open(items, { 'old' }, {
      getchar = typing({ 'w' }),
      echo = function(chunks)
        local text = ''
        for _, chunk in ipairs(chunks) do text = text .. chunk[1] end
        table.insert(shown, text)
      end,
    })
    H.eq(2, #shown)
    H.ok(shown[1]:find('Tags: :old:\n[w] work  { [l] laptop  [p] phone  }  [o] old  \n', 1, true), shown[1])
    H.ok(shown[2]:find('Tags: :old:work:\n', 1, true), shown[2])
  end)

  it('with no tags it says so', function()
    local chunks = Menu.render(Menu.items(Menu.parse({ 'work(w)' }), {}), {})
    H.eq('(none)', chunks[2][1])
  end)
end)

describe('tag menu: setting the tags of an entry', function()
  local config = require('orgmode.config').opts
  local doc = table.concat({
    '#+TAGS: @work(w) @home(h) { laptop(l) phone(p) } urgent',
    '* TODO Call the bank :phone:odd:',
    '* Plain',
    '',
  }, '\n')

  --- Run the tag command on LINE with KEYS typed. Returns the file text and
  --- whether the plain prompt was used instead of the menu.
  local function set_tags(text, line, keys, answer)
    local path = H.tmp_org(text)
    local Input = require('orgmode.ui.input')
    local Promise = require('orgmode.utils.promise')
    local saved = { getcharstr = vim.fn.getcharstr, open = Input.open, echo = vim.api.nvim_echo }
    local next_key, prompted = typing(keys), false
    vim.fn.getcharstr = function() return next_key() end
    vim.api.nvim_echo = function() end
    Input.open = function()
      prompted = true
      return Promise.resolve(answer)
    end
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    local ok, err = pcall(function()
      require('orgmode').org_mappings:set_tags():wait(5000)
    end)
    vim.fn.getcharstr, Input.open, vim.api.nvim_echo = saved.getcharstr, saved.open, saved.echo
    vim.wait(50)
    vim.cmd('silent write')
    vim.cmd('bwipeout!')
    if not ok then error(err, 0) end
    return H.read(path), prompted
  end

  local function headings(text)
    local out = {}
    for line in text:gmatch('[^\n]+') do
      if line:match('^%*') then table.insert(out, (line:gsub('%s+', ' '))) end
    end
    return out
  end

  it('the menu is used when the file declares a key', function()
    local out, prompted = set_tags(doc, 2, { 'w', 'l' })
    H.eq(false, prompted)
    H.eq({ '* TODO Call the bank :odd:@work:laptop:', '* Plain' }, headings(out))
  end)

  it('tags are aligned as the tag command aligns them', function()
    local out = set_tags(doc, 3, { 'h' })
    H.ok(out:find('\n%* Plain%s+:@home:\n'), out)
    H.ok(#out:match('\n(%* Plain[^\n]*)') > 40, out)
  end)

  it('cancelling leaves the entry alone', function()
    local out = set_tags(doc, 2, { 'w', '\27' })
    H.eq(doc, out)
  end)

  it('Space then Enter removes all tags', function()
    local out = set_tags(doc, 2, { ' ' })
    H.eq({ '* TODO Call the bank', '* Plain' }, headings(out))
  end)

  it('without keys in the file the plain prompt is used', function()
    local out, prompted = set_tags('#+TAGS: work home\n* Plain\n', 2, {}, ':work:')
    H.eq(true, prompted)
    H.eq({ '* Plain :work:' }, headings(out))
  end)

  it('without #+TAGS: the plain prompt is used', function()
    local _, prompted = set_tags('* Plain\n', 1, {}, ':x:')
    H.eq(true, prompted)
  end)

  it('org_tag_alist stands in for a file without #+TAGS:', function()
    config.org_tag_alist = { 'errand(e) { low(l) high(h) }' }
    local out, prompted = set_tags('* Plain :low:\n', 1, { 'e', 'h' })
    config.org_tag_alist = {}
    H.eq(false, prompted)
    H.eq({ '* Plain :errand:high:' }, headings(out))
  end)

  it('the #+TAGS: of a file come before org_tag_alist', function()
    config.org_tag_alist = { 'errand(e)' }
    local out = set_tags(doc, 3, { 'e', 'w' })
    config.org_tag_alist = {}
    H.eq({ '* TODO Call the bank :phone:odd:', '* Plain :@work:' }, headings(out))
  end)

  it('org_use_fast_tag_selection = false keeps the plain prompt', function()
    config.org_use_fast_tag_selection = false
    local _, prompted = set_tags(doc, 3, {}, ':x:')
    config.org_use_fast_tag_selection = 'auto'
    H.eq(true, prompted)
  end)

  it('org_use_fast_tag_selection = true: the menu with the tags in use', function()
    config.org_use_fast_tag_selection = true
    local out, prompted = set_tags('* One :alpha:\n* Two :beta:\n* Three\n', 3, { 'a', 'b' })
    config.org_use_fast_tag_selection = 'auto'
    H.eq(false, prompted)
    H.eq({ '* One :alpha:', '* Two :beta:', '* Three :alpha:beta:' }, headings(out))
  end)
end)
