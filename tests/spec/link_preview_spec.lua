local H = require('helpers')
local config = require('orgmode.config')
local images = require('orgmode.org.structure.images')
local preview = require('orgmode.org.links.preview')
local attach = require('orgmode.org.attach')
local download = require('orgmode.org.download')
local Promise = require('orgmode.utils.promise')

local function fixture(text, get, fn)
  local path = H.tmp_org(text)
  vim.cmd.edit(vim.fn.fnameescape(path))
  local buf = vim.api.nvim_get_current_buf()
  local old, backend = download.get, images.backend
  download.get = get
  images.backend = {
    set = function()
      return 123
    end,
    del = function() end,
  }
  local ok, err = pcall(fn, buf, path)
  images.disable(buf)
  images.backend, download.get = backend, old
  config.org_display_remote_inline_images = false
  vim.cmd('silent! %bwipeout!')
  if not ok then
    error(err, 0)
  end
end

local png = '\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\0\100\0\0\0\40'

describe('link previews', function()
  it('completes buffer abbreviations and only uses registered transforms', function()
    fixture('#+LINK: bug https://example.org/%(upper)\n* A\n', nil, function()
      local links = require('orgmode').links
      local items = links:autocomplete({ base = 'bu', matcher = vim.startswith })
      H.ok(vim.tbl_contains(items, 'bug:'))
      local abbrev = require('orgmode.org.links.abbrev')
      local words = abbrev.for_buffer()
      H.eq('bug:abc', (abbrev.expand('bug:abc', words)))
      config.org_link_abbrev_functions.upper = string.upper
      H.eq('https://example.org/ABC%20', (abbrev.expand('bug:abc%20', words)))
      config.org_link_abbrev_functions.upper = nil
      vim.api.nvim_buf_set_lines(0, 0, 1, false, { '#+LINK: new https://example.org/new/' })
      H.eq(nil, abbrev.for_buffer().bug)
      H.ok(abbrev.for_buffer().new)
    end)
  end)

  it('previews a heading from a link without changing the current buffer or running a handler', function()
    fixture('[[*Next][go]]\n* Next\nbody\n', nil, function(buf, path)
      vim.api.nvim_win_set_cursor(0, { 1, 4 })
      H.eq({ 'body' }, preview.read('file:' .. path .. '::3').lines)
      local win = preview.show():wait(2000)
      H.eq(buf, vim.api.nvim_get_current_buf())
      H.eq('* Next', vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, 1, false)[1])
      vim.api.nvim_win_close(win, true)
      H.eq(false, (pcall(preview.read, 'shell:echo')))
      H.eq(false, (pcall(preview.read, '*Missing')))
    end)
  end)

  it('reads an HTTP title and drops a delayed preview after the cursor leaves', function()
    local resolve
    fixture('[[https://example.org/]]\n* Next\n', function()
      return Promise.new(function(done)
        resolve = done
      end)
    end, function()
      local bytes = '<html><title>Org test</title></html>'
      local p = preview.read('https://example.org/')
      resolve(bytes)
      H.eq('Org test', p:wait().lines[1])
      vim.api.nvim_win_set_cursor(0, { 1, 5 })
      local delayed = preview.show()
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      resolve(bytes)
      H.eq(nil, (delayed:wait()))
    end)
  end)

  it('renders a real PDF page when the tools are installed', function()
    if vim.fn.executable('typst') ~= 1 or vim.fn.executable('pdftoppm') ~= 1 then
      return pending('needs typst and pdftoppm')
    end
    local path = vim.fn.tempname() .. '.pdf'
    H.eq(0, vim.system({ 'typst', 'compile', '-', path }, { stdin = 'One #pagebreak() Two' }):wait().code)
    local item = preview.read('docview:' .. path .. '::2'):wait(12000)
    H.ok(images.png_size(item.bytes))
    vim.fn.delete(path)
  end)

  it('draws and removes the preview with its float', function()
    fixture('* A\n', nil, function()
      local removed
      images.backend.del = function(id)
        removed = id
      end
      local win = images.preview(png)
      vim.api.nvim_win_close(win, true)
      H.eq(123, removed)
    end)
  end)
end)

describe('remote images and attachments', function()
  it('restricts curl protocols and passes the URL as one literal argument', function()
    H.eq(false, (pcall(function()
      download.get('file:///etc/hosts'):wait()
    end)))
    if vim.fn.executable('curl') ~= 1 then
      return pending('needs curl')
    end
    local url = 'https://example.org/a[1-5].png?x=1&y=2'
    local system, argv = vim.system
    vim.system = function(args, opts, done)
      argv = args
      done({ code = 0, stdout = 'a\0b' })
    end
    local p = download.get(url)
    vim.system = system
    H.eq('a\0b', p:wait())
    H.eq(url, argv[#argv])
    H.eq('--', argv[#argv - 1])
    H.ok(vim.tbl_contains(argv, '--globoff'))
    H.eq('=http,https', argv[vim.fn.index(argv, '--proto-redir') + 2])
  end)

  it('converts raster downloads and declines arbitrary image delegates', function()
    H.eq(false, (pcall(images.remote_png, '<svg/>')))
    if vim.fn.executable('magick') ~= 1 then
      return pending('needs magick')
    end
    local jpg = vim.system({ 'magick', '-size', '11x8', 'xc:red', 'jpeg:-' }):wait()
    local bytes = images.remote_png(jpg.stdout):wait()
    H.eq({ 11, 8 }, { images.png_size(bytes) })
  end)

  it('does not fetch by default, deduplicates, and ignores a disabled display', function()
    local calls, resolve = 0, nil
    fixture('[[https://example.org/a.png?q=1]]\n[[https://example.org/a.png?q=1]]\n', function()
      calls = calls + 1
      return Promise.new(function(done)
        resolve = done
      end)
    end, function(buf)
      H.eq({}, images.links({ '[[file:https://example.org/a.png]]' }))
      images.enable(buf)
      H.eq(0, calls)
      config.org_display_remote_inline_images = true
      images.refresh(buf)
      vim.wait(500, function()
        return resolve ~= nil
      end)
      resolve(png)
      H.ok(vim.wait(500, function()
        return #images.shown(buf) == 2
      end))
      images.refresh(buf)
      H.eq(1, calls)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, { '[[https://example.org/b.png]]' })
      images.refresh(buf)
      vim.wait(500, function()
        return calls == 2
      end)
      images.disable(buf)
      resolve(png)
      vim.wait(30)
      H.eq({}, images.shown(buf))
    end)
  end)

  it('writes binary data once and tags the original entry', function()
    local dir = vim.fn.tempname()
    fixture('* A\n:PROPERTIES:\n:DIR: ' .. dir .. '\n:END:\n* B\n', function()
      return Promise.resolve('one\0two')
    end, function()
      local url = 'https://example.org/My%20file.png?x=y#frag'
      local function save()
        return attach.attach_url(require('orgmode').files:get_closest_headline(), url):wait()
      end
      H.eq(dir .. '/My file.png', save())
      H.ok(vim.fn.getline(1):find(':ATTACH:', 1, true))
      H.eq(false, (pcall(save)))
      H.eq('one\0two', H.read(dir .. '/My file.png'))
    end)
  end)

  it('refuses traversal, a failed transfer and changed entries without creating an ID', function()
    local calls = 0
    fixture('* A\n', function()
      calls = calls + 1
      if calls == 1 then
        return Promise.reject('failed')
      end
      return Promise.resolve('bytes')
    end, function()
      local h = require('orgmode').files:get_closest_headline()
      local function save(name, edit)
        local p = attach.attach_url(h, 'https://example.org/' .. name)
        if edit then
          vim.api.nvim_set_current_line('* B')
        end
        p:wait()
      end
      H.eq(false, (pcall(save, '..%2Fout')))
      H.eq(0, calls)
      H.eq(false, (pcall(save, 'file')))
      H.eq(false, (pcall(save, 'file', true)))
      H.eq(1, vim.fn.line('$'))
    end)
  end)
end)
