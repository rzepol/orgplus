-- org-protocol: reading the links, storing a link, capturing with what a
-- link carries, and opening the source of a page.
local H = require('helpers')
local Protocol = require('orgmode.org.protocol')
local config = require('orgmode.config')

local function quiet(run)
  local notify = vim.notify
  local said = {}
  vim.notify = function(message)
    table.insert(said, message)
  end
  local ok, err = pcall(run, said)
  vim.notify = notify
  if not ok then
    error(err, 0)
  end
end

describe('org-protocol: reading a link', function()
  it('the new style, with names', function()
    local parsed = Protocol.parse('org-protocol://capture?template=w&url=https%3A%2F%2Fexample.org%2Fa%3Fb%3D1&title=A+title%21&body=Some%0Atext')
    H.eq('capture', parsed.protocol)
    H.eq('w', parsed.params.template)
    H.eq('https://example.org/a?b=1', parsed.params.url)
    H.eq('A title!', parsed.params.title)
    H.eq('Some\ntext', parsed.params.body)
  end)

  it('the old style, with values between slashes', function()
    local parsed = Protocol.parse('org-protocol://store-link/https%3A%2F%2Fexample.org%2F/The%20title')
    H.eq('store-link', parsed.protocol)
    H.eq({ 'https://example.org/', 'The title' }, parsed.values)
    parsed = Protocol.parse('org-protocol:/capture:/w/https%3A%2F%2Fexample.org/Title/Body')
    H.eq('capture', parsed.protocol)
    H.eq({ 'w', 'https://example.org', 'Title', 'Body' }, parsed.values)
  end)

  it('a slash before the question mark, an empty value, no value', function()
    local parsed = Protocol.parse('org-protocol://store-link/?url=https%3A%2F%2Fexample.org&title=')
    H.eq('https://example.org', parsed.params.url)
    H.eq('', parsed.params.title)
    H.eq('', Protocol.parse('org-protocol://capture?flag').params.flag)
  end)

  it('what is not such a link', function()
    H.eq(nil, (Protocol.parse('https://example.org')))
    H.eq(nil, (Protocol.parse('org-protocol://')))
  end)

  it('mends addresses that lost a slash', function()
    H.eq('https://example.org/x', Protocol.sanitize('https:/example.org/x'))
    H.eq('https://example.org/x', Protocol.sanitize('https://example.org/x'))
    H.eq('file:///home/x', Protocol.sanitize('file:/home/x'))
    H.eq('no scheme here', Protocol.sanitize('no scheme here'))
  end)
end)

describe('org-protocol: store-link', function()
  it('stores the link for inserting and yanks the address', function()
    quiet(function(said)
      local links = require('orgmode').links
      links.stored_links = {}
      H.eq(true, (Protocol.handle('org-protocol://store-link?url=https%3A%2F%2Fexample.org%2Fpage&title=The+page')))
      H.eq('The page', links.stored_links['https://example.org/page'])
      H.eq('https://example.org/page', vim.fn.getreg('"'))
      H.ok(said[#said]:find('link stored: The page', 1, true))
      Protocol.handle('org-protocol://store-link/https%3A%2Fexample.org%2Fold')
      H.eq('https://example.org/old', links.stored_links['https://example.org/old'])
    end)
  end)

  it('without an address nothing is stored', function()
    quiet(function(said)
      local done, err = Protocol.handle('org-protocol://store-link?title=x')
      H.eq(nil, done)
      H.eq('store-link: no url', err)
      H.ok(said[#said]:find('no url', 1, true))
    end)
  end)
end)

describe('org-protocol: capture', function()
  local function capture(link, template)
    vim.cmd('silent! %bwipeout!')
    local path = H.tmp_org('* Inbox\n')
    local org = require('orgmode')
    local before = org.capture.templates
    org.capture.templates = require('orgmode.capture.templates'):new({
      w = { description = 'Web', template = template, target = path, headline = 'Inbox', properties = { immediate_finish = true } },
    })
    local ok, err
    quiet(function()
      ok, err = pcall(Protocol.handle, link)
    end)
    vim.wait(3000, function()
      return #vim.split(H.read(path), '\n') > 2
    end, 20)
    vim.wait(200)
    org.capture.templates = before
    if not ok then
      error(err, 0)
    end
    return H.read(path)
  end

  it('the link, its parts and the text fill the template', function()
    local text = capture(
      'org-protocol://capture?template=w&url=https%3A%2F%2Fexample.org%2Fpage&title=The+page&body=Selected+text',
      '* %:description\n%a\n%:link (%:type)\n%i\n'
    )
    H.ok(text:find('** The page\n[[https://example.org/page][The page]]\nhttps://example.org/page (https)\nSelected text', 1, true), text)
  end)

  it('other names of the link are placeholders too; unknown ones are empty', function()
    local text = capture('org-protocol://capture?template=w&url=https%3A%2F%2Fexample.org&title=T&extra=More', '* %:title / %:extra / [%:nosuch] / %:annotation\n')
    H.ok(text:find('** T / More / [] / [[https://example.org][T]]', 1, true), text)
  end)

  it('a percent sign in the address is not taken for a placeholder', function()
    local text = capture('org-protocol://capture?template=w&url=https%3A%2F%2Fexample.org%2F100%25true%2520x&title=T', '* Saved\n%:link\n%a\n')
    H.ok(text:find('\nhttps://example.org/100%true%20x\n[[https://example.org/100%true%20x][T]]', 1, true), text)
  end)

  it('without a title the address is the link; the old style works', function()
    local text = capture('org-protocol://capture?template=w&url=https%3A%2F%2Fexample.org%2Fp', '* Entry\n%a\n')
    H.ok(text:find('\n[[https://example.org/p]]', 1, true), text)
    text = capture('org-protocol://capture/w/https%3A%2F%2Fexample.org%2Fq/Old+style/The%20body', '* %:description\n%a\n%i\n')
    H.ok(text:find('** Old+style\n[[https://example.org/q][Old+style]]\nThe body', 1, true), text)
  end)

  it('the default template is used when the link names none', function()
    local before = config.org_protocol_default_template_key
    config.org_protocol_default_template_key = 'w'
    local text = capture('org-protocol://capture?url=https%3A%2F%2Fexample.org&title=Default', '* %:description\n')
    config.org_protocol_default_template_key = before
    H.ok(text:find('** Default', 1, true), text)
  end)

  it('the link is stored as well, and a later capture is not given it', function()
    local links = require('orgmode').links
    links.stored_links = {}
    capture('org-protocol://capture?template=w&url=https%3A%2F%2Fexample.org%2Fs&title=Stored', '* x\n')
    H.eq('Stored', links.stored_links['https://example.org/s'])
    H.eq(nil, require('orgmode').capture.link_info)
  end)

  it('an unknown template is reported and nothing is kept for later', function()
    quiet(function()
      Protocol.handle('org-protocol://capture?template=Q&url=https%3A%2F%2Fexample.org&title=T')
    end)
    H.eq(nil, require('orgmode').capture.link_info)
  end)
end)

describe('org-protocol: open-source and handlers of your own', function()
  it('opens the file a page was made from', function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir .. '/sub', 'p')
    vim.fn.writefile({ '* page' }, dir .. '/sub/page.org')
    vim.fn.writefile({ '* index' }, dir .. '/index.org')
    local before = config.org_protocol_project_alist
    config.org_protocol_project_alist = { site = { base_url = 'https://example.org/site/', working_directory = dir } }
    quiet(function(said)
      vim.cmd('silent! %bwipeout!')
      H.eq(true, (Protocol.handle('org-protocol://open-source?url=https%3A%2F%2Fexample.org%2Fsite%2Fsub%2Fpage.html%23top')))
      H.eq(vim.fs.normalize(dir .. '/sub/page.org'), vim.fs.normalize(vim.api.nvim_buf_get_name(0)))
      H.eq(true, (Protocol.handle('org-protocol://open-source?url=https%3A%2F%2Fexample.org%2Fsite%2F')))
      H.eq(vim.fs.normalize(dir .. '/index.org'), vim.fs.normalize(vim.api.nvim_buf_get_name(0)))
      local done, err = Protocol.handle('org-protocol://open-source?url=https%3A%2F%2Fexample.org%2Fsite%2Fmissing.html')
      H.eq(nil, done)
      H.ok(err:find('does not exist', 1, true))
      done, err = Protocol.handle('org-protocol://open-source?url=https%3A%2F%2Felsewhere.org%2Fx.html')
      H.ok(err:find('no project', 1, true))
      H.ok(said[#said]:find('no project', 1, true))
    end)
    config.org_protocol_project_alist = before
    vim.fn.delete(dir, 'rf')
  end)

  it('other suffixes', function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    vim.fn.writefile({ 'x' }, dir .. '/a.txt')
    local before = config.org_protocol_project_alist
    config.org_protocol_project_alist = { site = { base_url = 'https://example.org/', working_directory = dir, online_suffix = '.php', working_suffix = '.txt' } }
    quiet(function()
      H.eq(true, (Protocol.handle('org-protocol://open-source?url=https%3A%2F%2Fexample.org%2Fa.php')))
    end)
    config.org_protocol_project_alist = before
    vim.fn.delete(dir, 'rf')
  end)

  it('a handler of your own gets what the link carries', function()
    local before = config.org_protocol_protocol_alist
    local got
    config.org_protocol_protocol_alist = { greet = function(params)
      got = params
      return true
    end }
    quiet(function(said)
      H.eq(true, (Protocol.handle('org-protocol://greet?name=World')))
      H.eq('World', got.name)
      Protocol.handle('org-protocol://greet/a/b')
      H.eq({ 'a', 'b' }, got)
      local done, err = Protocol.handle('org-protocol://nosuch?x=1')
      H.eq(nil, done)
      H.ok(err:find('no handler', 1, true))
      H.ok(said[#said]:find('no handler', 1, true))
      Protocol.handle('not a link')
      H.ok(said[#said]:find('not an org-protocol link', 1, true))
    end)
    config.org_protocol_protocol_alist = before
  end)

  it('the command exists', function()
    H.eq(2, vim.fn.exists(':OrgplusProtocol'))
    H.eq(2, vim.fn.exists(':OrgplusPublish'))
  end)
end)
