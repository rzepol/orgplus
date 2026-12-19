-- Links to PDF and similar documents: parsed into file and page, and handed
-- to an external viewer.
local H = require('helpers')
local links = require('orgmode.org.links.types.document')

describe('links.parse', function()
  local home = vim.fn.expand('~')

  it('docview link with a page', function()
    H.eq({ file = home .. '/a/b.pdf', page = 101 }, links.parse('docview:~/a/b.pdf::101', '/org'))
  end)

  it('pdf-tools forms', function()
    H.eq({ file = '/a/b.pdf', page = 7 }, links.parse('pdf:/a/b.pdf::7', '/org'))
    H.eq({ file = '/a/b.pdf', page = 7 }, links.parse('pdfview:/a/b.pdf::7', '/org'))
  end)

  it('file link and bare path to a document', function()
    H.eq({ file = '/a/b.pdf', page = 12 }, links.parse('file:/a/b.pdf::12', '/org'))
    H.eq({ file = '/a/b.PDF' }, links.parse('/a/b.PDF', '/org'))
    H.eq({ file = '/org/sub/b.djvu' }, links.parse('./sub/b.djvu', '/org'))
    H.eq({ file = '/b.epub' }, links.parse('file:../b.epub', '/org'))
  end)

  it('relative paths start from the org file', function()
    H.eq({ file = '/org/b.pdf', page = 3 }, links.parse('docview:b.pdf::3', '/org'))
    H.eq({ file = '/org/b.pdf', page = 3 }, links.parse('file:b.pdf::3', '/org'))
  end)

  it('a docview link needs no known extension', function()
    H.eq({ file = '/a/scan', page = 2 }, links.parse('docview:/a/scan::2', '/org'))
  end)

  it('a target that is not a page number gives no page', function()
    H.eq({ file = '/a/b.pdf' }, links.parse('file:/a/b.pdf::Intro', '/org'))
    H.eq({ file = '/a/b.pdf' }, links.parse('docview:/a/b.pdf::0', '/org'))
    H.eq({ file = '/a/b.pdf' }, links.parse('docview:/a/b.pdf', '/org'))
  end)

  it('spaces in the path are kept', function()
    H.eq({ file = '/a/my texts.pdf', page = 5 }, links.parse('docview:/a/my texts.pdf::5', '/org'))
  end)

  it('other links are not documents', function()
    for _, link in ipairs({
      'file:/a/notes.org', 'file:/a/notes.org::12', '/a/notes.txt', 'https://example.com/a.pdf',
      'id:abc', '*Heading', 'Heading.pdf', '#custom', 'docview:', 'mailto:x.pdf',
    }) do
      H.eq(nil, links.parse(link, '/org'), link)
    end
  end)
end)

describe('links.follow', function()
  local saved = { exe = links._executable, desk = links._desktop_default, spawn = links._spawn, open = links._open }
  local installed, desktop, spawned, opened

  local function stub(opts)
    installed, desktop, spawned, opened = opts.installed or {}, opts.desktop, {}, {}
    links._executable = function(name)
      return installed[name] == true
    end
    links._desktop_default = function()
      return desktop
    end
    links._spawn = function(cmd)
      table.insert(spawned, cmd)
    end
    links._open = function(file)
      table.insert(opened, file)
    end
    links.config.viewer = opts.viewer
    links.clear_cache()
  end

  local function restore()
    links._executable, links._desktop_default, links._spawn, links._open = saved.exe, saved.desk, saved.spawn, saved.open
    links.config.viewer = nil
    links.clear_cache()
  end

  local pdf = vim.fn.tempname() .. ' texts.pdf'
  H.write(pdf, '%PDF-1.4\n')

  it('the desktop default is used when it is a known viewer', function()
    stub({ installed = { zathura = true, okular = true }, desktop = 'okularApplication_pdf.desktop' })
    H.eq(true, links.follow('docview:' .. pdf .. '::101'))
    H.eq({ { 'okular', '--unique', '-p', '101', pdf } }, spawned)
    restore()
  end)

  it('otherwise the first installed viewer', function()
    stub({ installed = { evince = true, mupdf = true }, desktop = 'firefox.desktop' })
    links.follow('file:' .. pdf .. '::4')
    links.follow(pdf)
    H.eq({ { 'evince', '-i', '4', pdf }, { 'evince', pdf } }, spawned)
    restore()
  end)

  it('each known viewer gets its own page argument', function()
    local expected = {
      zathura = { 'zathura', '-P', '9', pdf },
      okular = { 'okular', '--unique', '-p', '9', pdf },
      evince = { 'evince', '-i', '9', pdf },
      mupdf = { 'mupdf', pdf, '9' },
      sioyek = { 'sioyek', '--page', '9', pdf },
    }
    for name, cmd in pairs(expected) do
      stub({ installed = { [name] = true }, viewer = name })
      links.follow('docview:' .. pdf .. '::9')
      H.eq({ cmd }, spawned, name)
    end
    restore()
  end)

  it('a command template: {file} and {page} are filled in', function()
    stub({ installed = { myview = true }, viewer = { 'myview', '--goto={page}', '{file}' } })
    links.follow('docview:' .. pdf .. '::9')
    links.follow('docview:' .. pdf)
    H.eq({ { 'myview', '--goto=9', pdf }, { 'myview', '--goto=1', pdf } }, spawned)
    restore()
  end)

  it('a command template without {file} gets the file appended', function()
    stub({ installed = { myview = true }, viewer = { 'myview' } })
    links.follow(pdf)
    H.eq({ { 'myview', pdf } }, spawned)
    restore()
  end)

  it('no viewer: the system opener, without a page', function()
    stub({})
    H.eq(true, links.follow('docview:' .. pdf .. '::9'))
    H.eq({}, spawned)
    H.eq({ pdf }, opened)
    restore()
  end)

  it('a configured viewer that is not installed starts nothing', function()
    stub({ viewer = 'zathura' })
    H.eq(true, links.follow('docview:' .. pdf .. '::9'))
    H.eq({}, spawned)
    H.eq({}, opened)
    restore()
  end)

  it('a missing file is reported and nothing is started', function()
    stub({ installed = { zathura = true } })
    H.eq(true, links.follow('docview:/no/such/file.pdf::3'))
    H.eq({}, spawned)
    restore()
  end)

  it('links that are not documents are left to the other link types', function()
    stub({ installed = { zathura = true } })
    H.eq(false, links.follow('file:/a/notes.org::12'))
    H.eq(false, links.follow('https://example.com'))
    H.eq({}, spawned)
    restore()
  end)

  it('following the link under the cursor in an org buffer starts the viewer', function()
    stub({ installed = { zathura = true } })
    local path = H.tmp_org('* Cantata\n  Text: [[docview:' .. pdf .. '::101][BWV 4]]\n  Line: [[file:' .. pdf .. '::12]]\n')
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    for _, pos in ipairs({ { 2, 12 }, { 3, 12 } }) do
      vim.api.nvim_win_set_cursor(0, pos)
      require('orgmode').action('org_mappings.open_at_point')
    end
    H.eq({ { 'zathura', '-P', '101', pdf }, { 'zathura', '-P', '12', pdf } }, spawned)
    H.eq(path, vim.api.nvim_buf_get_name(0))
    vim.cmd('bwipeout!')
    restore()
  end)
end)
