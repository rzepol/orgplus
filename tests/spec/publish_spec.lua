-- Publishing: the files of a project, what is published when, the sitemap
-- (compared with Emacs) and the commands.
local H = require('helpers')
local Publish = require('orgmode.export.publish')
local config = require('orgmode.config')

local function write(path, text)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ':h'), 'p')
  local handle = assert(io.open(path, 'w'))
  handle:write(text)
  handle:close()
end

--- A project in a new directory; RUN gets its source and output directory.
local function with_site(settings, run)
  local root = vim.fn.tempname()
  local src, out = root .. '/src', root .. '/out'
  write(src .. '/index.org', '#+TITLE: Home page\n* Hello\nSee [[file:sub/b.org][B]].\n')
  write(src .. '/a.org', '#+TITLE: Zebra\n* Z\n')
  write(src .. '/c.org', '* No title here\ntext\n')
  write(src .. '/sub/b.org', '#+TITLE: Bee\n* B\nBack [[file:../index.org][home]].\n')
  write(src .. '/sub/deep/d.org', '#+TITLE: Deep one\n* D\n')
  write(src .. '/draft.org', '#+TITLE: Draft\n')
  write(src .. '/img/p.png', 'png')
  write(src .. '/.hidden.org', '* hidden\n')
  write(src .. '/notes.txt', 'notes')
  local before = config.org_publish_project_alist
  local projects = {
    site = vim.tbl_extend('force', { base_directory = src, publishing_directory = out, recursive = true, exclude = 'draft' }, settings or {}),
    pictures = { base_directory = src .. '/img', base_extension = 'png|jpg', publishing_directory = out .. '/img', publishing_function = 'attachment' },
    all = { components = { 'site', 'pictures' } },
  }
  config.org_publish_project_alist = projects
  for name in pairs(projects) do
    Publish.forget(name)
  end
  local ok, err = pcall(run, src, out, projects)
  config.org_publish_project_alist = before
  vim.fn.delete(root, 'rf')
  if not ok then
    error(err, 0)
  end
end

local function names(paths, base)
  local out = {}
  for _, path in ipairs(paths) do
    table.insert(out, (path:sub(#vim.fs.normalize(vim.fn.fnamemodify(base, ':p')) + 2)))
  end
  table.sort(out)
  return table.concat(out, ' ')
end

local function exists(path)
  return vim.uv.fs_stat(path) ~= nil
end

describe('publishing: the files of a project', function()
  it('org files, in directories below too, without the excluded and hidden ones', function()
    with_site(nil, function(src)
      H.eq('a.org c.org index.org sub/b.org sub/deep/d.org', names(Publish.files(Publish.project('site')), src))
    end)
  end)

  it('without recursive only the directory itself', function()
    with_site({ recursive = false }, function(src)
      H.eq('a.org c.org index.org', names(Publish.files(Publish.project('site')), src))
    end)
  end)

  it('other endings, any ending, and files included by name', function()
    with_site({ base_extension = 'txt', recursive = false, include = { 'draft.org', 'missing.org' } }, function(src)
      H.eq('draft.org notes.txt', names(Publish.files(Publish.project('site')), src))
    end)
    with_site({ base_extension = 'any', recursive = false }, function(src)
      H.eq('a.org c.org index.org notes.txt', names(Publish.files(Publish.project('site')), src))
    end)
    with_site(nil, function(src)
      H.eq('p.png', names(Publish.files(Publish.project('pictures')), src .. '/img'))
    end)
  end)

  it('a project of components stands for them', function()
    with_site(nil, function()
      H.eq('site pictures', table.concat(Publish.expand('all'), ' '))
      H.eq('site', table.concat(Publish.expand('site'), ' '))
      H.eq('', table.concat(Publish.expand('nosuch'), ' '))
    end)
  end)

  it('finds the project of a file', function()
    with_site(nil, function(src)
      H.eq('site', Publish.project_of(src .. '/sub/b.org').name)
      H.eq('pictures', Publish.project_of(src .. '/img/p.png').name)
      H.eq(nil, Publish.project_of(src .. '/draft.org'))
      H.eq(nil, Publish.project_of('/nowhere/x.org'))
    end)
  end)
end)

describe('publishing: a project', function()
  it('writes each file as HTML in the same place below the output directory', function()
    with_site(nil, function(_, out)
      local result = Publish.publish('site')
      H.eq(0, #result.errors)
      H.eq(5, #result.published)
      H.eq('a.html c.html index.html sub/b.html sub/deep/d.html', names(result.published, out))
      H.ok(exists(out .. '/sub/deep/d.html'))
      H.ok(not exists(out .. '/draft.html'))
      H.ok(H.read(out .. '/index.html'):find('href="sub/b.html"', 1, true))
      H.ok(H.read(out .. '/sub/b.html'):find('href="../index.html"', 1, true))
      H.ok(H.read(out .. '/a.html'):find('<h1 class="title">Zebra</h1>', 1, true))
    end)
  end)

  it('publishes again only what changed', function()
    with_site(nil, function(src, out)
      Publish.publish('site')
      local again = Publish.publish('site')
      H.eq(0, #again.published)
      H.eq(5, again.skipped)
      -- a file changed
      write(src .. '/a.org', '#+TITLE: Zebra\n* Z changed\n')
      local later = os.time() + 100
      vim.uv.fs_utime(src .. '/a.org', later, later)
      local third = Publish.publish('site')
      H.eq('a.html', names(third.published, out))
      H.eq(4, third.skipped)
      H.ok(H.read(out .. '/a.html'):find('Z changed', 1, true))
      -- an output file went away
      os.remove(out .. '/c.html')
      H.eq('c.html', names(Publish.publish('site').published, out))
      -- forced
      H.eq(5, #Publish.publish('site', { force = true }).published)
      -- forgotten
      Publish.forget('site')
      H.eq(5, #Publish.publish('site').published)
    end)
  end)

  it('a file is published again when a file it includes changed', function()
    with_site(nil, function(src, out)
      write(src .. '/part.inc', 'Included text.\n')
      write(src .. '/a.org', '#+TITLE: Zebra\n#+INCLUDE: "part.inc"\n')
      Publish.publish('site')
      H.ok(H.read(out .. '/a.html'):find('Included text', 1, true))
      write(src .. '/part.inc', 'Other text.\n')
      local later = os.time() + 200
      vim.uv.fs_utime(src .. '/part.inc', later, later)
      H.eq('a.html', names(Publish.publish('site').published, out))
      H.ok(H.read(out .. '/a.html'):find('Other text', 1, true))
    end)
  end)

  it('other formats, several at once, and a function of your own', function()
    with_site({ recursive = false, publishing_function = { 'md', 'latex', 'ascii' } }, function(_, out)
      local result = Publish.publish('site')
      H.eq(0, #result.errors)
      H.eq('a.md a.tex a.txt c.md c.tex c.txt index.md index.tex index.txt', names(result.published, out))
      H.eq(0, #Publish.publish('site').published)
    end)
    with_site({ recursive = false, publishing_function = 'typst' }, function(_, out)
      local result = Publish.publish('site')
      H.eq(0, #result.errors)
      H.eq('a.typ c.typ index.typ', names(result.published, out))
      H.ok(H.read(out .. '/a.typ'):find('#let org-title', 1, true))
    end)
    with_site({ recursive = false, publishing_function = 'beamer' }, function(_, out)
      Publish.publish('site')
      H.ok(H.read(out .. '/a.tex'):find('{beamer}', 1, true))
    end)
    with_site({
      recursive = false,
      publishing_function = function(project, file, dir)
        local target = dir .. '/' .. vim.fn.fnamemodify(file, ':t') .. '.seen'
        vim.fn.writefile({ project.name }, target)
        return target
      end,
    }, function(_, out)
      local result = Publish.publish('site')
      H.eq('a.org.seen c.org.seen index.org.seen', names(result.published, out))
      H.eq('site', H.read(out .. '/a.org.seen'):gsub('%s+$', ''))
    end)
  end)

  it('attachments are copied, and components are published together', function()
    with_site(nil, function(_, out)
      local result = Publish.publish('all')
      H.eq(0, #result.errors)
      H.eq(6, #result.published)
      H.eq('png', H.read(out .. '/img/p.png'))
      local again = Publish.publish_all()
      H.eq(0, #again.published)
      H.eq(6, again.skipped)
    end)
  end)

  it('the options of a project are defaults that a file can override', function()
    with_site({ recursive = false, options = { toc = false, num = false } }, function(src, out)
      write(src .. '/a.org', '#+TITLE: Zebra\n* One\n* Two\n')
      write(src .. '/c.org', '#+OPTIONS: toc:t num:t\n* One\n* Two\n')
      Publish.publish('site')
      local a, c = H.read(out .. '/a.html'), H.read(out .. '/c.html')
      H.ok(not a:find('<div id="table-of-contents"', 1, true))
      H.ok(not a:find('<span class="section-number', 1, true))
      H.ok(c:find('<div id="table-of-contents"', 1, true))
      H.ok(c:find('<span class="section-number', 1, true))
    end)
  end)

  it('problems are reported and the rest is published', function()
    with_site({ recursive = false, publishing_function = 'nosuch' }, function()
      local result = Publish.publish('site')
      H.eq(0, #result.published)
      H.eq(3, #result.errors)
      H.ok(result.errors[1]:find('unknown publishing function', 1, true))
    end)
    with_site(nil, function()
      H.ok(Publish.publish('nosuch').errors[1]:find('no publishing project', 1, true))
      config.org_publish_project_alist.broken = { base_directory = '/tmp' }
      H.ok(Publish.publish('broken').errors[1]:find('publishing_directory', 1, true))
    end)
  end)
end)

describe('publishing: the sitemap', function()
  local function emacs_sitemap(src, out, style)
    H.emacs({ '--eval', ([[(progn (require 'ox-publish)
      (setq org-publish-timestamp-directory "%s/ts/"
            org-publish-project-alist
            '(("site" :base-directory "%s" :publishing-directory "%s" :recursive t :exclude "draft"
               :publishing-function org-html-publish-to-html :auto-sitemap t :sitemap-style %s :sitemap-title "Map")))
      (org-publish "site" t))]]):format(out, src, out, style) })
    local text = H.read(src .. '/sitemap.org')
    os.remove(src .. '/sitemap.org')
    return (text:gsub('%s+$', ''))
  end

  for _, style in ipairs({ 'list', 'tree' }) do
    it('as a ' .. style .. ', as Emacs writes it', function()
      with_site({ auto_sitemap = true, sitemap_style = style, sitemap_title = 'Map' }, function(src, out)
        local expected = emacs_sitemap(src, out, style)
        H.eq(expected, table.concat(Publish.sitemap_lines(Publish.project('site')), '\n'))
      end)
    end)

    it('collates mixed-case titles and directory paths in a ' .. style .. ' like Emacs', function()
      with_site({ sitemap_style = style, sitemap_title = 'Map' }, function(src, out)
        write(src .. '/sub/one.org', '#+TITLE: apple\n')
        write(src .. '/sub/two.org', '#+TITLE: École\n')
        write(src .. '/sub-2/page.org', '#+TITLE: Apple\n')
        write(src .. '/Zoo/start.org', '#+TITLE: zebra\n')
        local expected = emacs_sitemap(src, out, style)
        H.eq(expected, table.concat(Publish.sitemap_lines(Publish.project('site')), '\n'))
      end)
    end)
  end

  it('keeps distinct pages with the same title in path order', function()
    with_site({ recursive = false }, function(src)
      write(src .. '/b.org', '#+TITLE: Zebra\n')
      local map = table.concat(Publish.sitemap_lines(Publish.project('site')), '\n')
      H.ok(map:find('- [[file:a.org][Zebra]]\n- [[file:b.org][Zebra]]', 1, true), map)
    end)
  end)

  it('is written into the project and published with it', function()
    with_site({ auto_sitemap = true }, function(src, out)
      local result = Publish.publish('site')
      H.eq(6, #result.published)
      H.ok(exists(src .. '/sitemap.org'))
      H.eq('#+TITLE: Sitemap for project site', vim.fn.readfile(src .. '/sitemap.org')[1])
      local page = H.read(out .. '/sitemap.html')
      H.ok(page:find('href="sub/b.html"', 1, true))
      H.ok(not page:find('sitemap.html', 1, true))
      -- nothing changed: the sitemap is not written again, so nothing is published
      H.eq(0, #Publish.publish('site').published)
    end)
  end)

  it('under another name', function()
    with_site({ auto_sitemap = true, sitemap_filename = 'map.org', recursive = false }, function(src, out)
      Publish.publish('site')
      H.ok(exists(out .. '/map.html'))
      H.ok(not exists(src .. '/sitemap.org'))
    end)
  end)
end)

describe('publishing: commands', function()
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

  it('publishes the file of the buffer, saving it first', function()
    with_site(nil, function(src, out)
      quiet(function(said)
        vim.cmd('silent! %bwipeout!')
        vim.cmd('edit ' .. vim.fn.fnameescape(src .. '/a.org'))
        vim.api.nvim_buf_set_lines(0, -1, -1, false, { 'Added line.' })
        Publish.current_file()
        H.ok(H.read(out .. '/a.html'):find('Added line', 1, true))
        H.ok(not exists(out .. '/index.html'))
        H.ok(said[#said]:find('published 1 file,', 1, true), said[#said])
        Publish.current_file()
        H.ok(said[#said]:find('published 0 files, 1 up to date', 1, true), said[#said])
        Publish.current_file({ force = true })
        H.ok(said[#said]:find('published 1 file,', 1, true))
      end)
    end)
  end)

  it('publishes the project of the buffer, a chosen one, and all', function()
    with_site(nil, function(src, out)
      quiet(function(said)
        vim.cmd('silent! %bwipeout!')
        vim.cmd('edit ' .. vim.fn.fnameescape(src .. '/sub/b.org'))
        Publish.current_project()
        H.ok(exists(out .. '/index.html'))
        H.ok(not exists(out .. '/img/p.png'))
        local before = Publish._select
        Publish._select = function(items, _, on_choice)
          H.eq('all pictures site', table.concat(items, ' '))
          on_choice('pictures')
        end
        Publish.choose()
        Publish._select = before
        H.ok(exists(out .. '/img/p.png'))
        Publish.all({ force = true })
        H.ok(said[#said]:find('published 6 files', 1, true), said[#said])
      end)
    end)
  end)

  it('says so when the file is in no project, or there are none', function()
    quiet(function(said)
      vim.cmd('silent! %bwipeout!')
      vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org('* x\n')))
      Publish.current_file()
      H.ok(said[#said]:find('not in a publishing project', 1, true))
      Publish.current_project()
      H.ok(said[#said]:find('not in a publishing project', 1, true))
      local before = config.org_publish_project_alist
      config.org_publish_project_alist = {}
      Publish.all()
      H.ok(said[#said]:find('no publishing projects', 1, true))
      Publish.choose()
      H.ok(said[#said]:find('no publishing projects', 1, true))
      config.org_publish_project_alist = before
    end)
  end)
end)

describe('advanced publishing', function()
  it('generates and publishes an index, with grouped links, hooks and a custom sitemap', function()
    local events = {}
    with_site({
      makeindex = true,
      auto_sitemap = true,
      sitemap_sort_folders = 'first',
      preparation_function = function(project)
        table.insert(events, 'start ' .. project.name)
        write(
          project.base_directory .. '/a.org',
          '#+TITLE: A\n* Alpha\n#+INDEX: Things\n#+begin_example\n#+INDEX: Sample\n#+end_example\n* Private :noexport:\n#+INDEX: Hidden\n'
        )
        write(project.base_directory .. '/sub/b.org', '#+TITLE: B\n#+INDEX: Things\n')
      end,
      completion_function = {
        function(project)
          table.insert(events, 'end ' .. project.name)
        end,
      },
      sitemap_format_entry = function(path, title)
        return title .. ' (' .. path .. ')'
      end,
    }, function(src, out)
      local result = Publish.publish('site')
      H.eq({}, result.errors)
      H.eq({ 'start site', 'end site' }, events)
      local index = H.read(src .. '/theindex.org')
      H.ok(not index:find('Hidden') and not index:find('Sample'), index)
      H.ok(index:find('[[file:a.org::*Alpha][Alpha]]', 1, true), index)
      H.ok(index:find('[[file:sub/b.org][B]]', 1, true), index)
      H.ok(exists(out .. '/theindex.html'))
      H.eq('- sub', vim.fn.readfile(src .. '/sitemap.org')[3])
      H.ok(H.read(src .. '/sitemap.org'):find('A (a.org)', 1, true))
    end)
  end)
  it('does not overwrite a hand-written index or publish after failed preparation', function()
    with_site({ makeindex = true }, function(src, out, projects)
      write(src .. '/theindex.org', 'my index\n')
      H.eq(1, #Publish.publish('site').errors)
      H.eq('my index\n', H.read(src .. '/theindex.org'))
      projects.site.preparation_function = function()
        error('failed job')
      end
      local result = Publish.publish('site')
      H.ok(result.errors[1]:find('failed job', 1, true))
      H.ok(not exists(out .. '/index.html'))
    end)
  end)
  it('sorts list entries by document date in both directions', function()
    with_site({ sitemap_style = 'list', sitemap_sort_files = 'chronologically' }, function(src)
      write(src .. '/a.org', '#+TITLE: Z\n#+DATE: <1901-01-01 Tue>\n')
      write(src .. '/c.org', '#+TITLE: A\n#+DATE: 2199-01-01\n')
      local site = Publish.project('site')
      H.eq('- [[file:a.org][Z]]', Publish.sitemap_lines(site)[3])
      site.sitemap_sort_files = 'anti-chronologically'
      H.eq('- [[file:c.org][A]]', Publish.sitemap_lines(site)[3])
    end)
  end)
  it('compiles PDF files with real LaTeX, leaving no intermediates in the output', function()
    if vim.fn.executable('latexmk') ~= 1 then
      return pending('needs latexmk')
    end
    with_site({ publishing_function = 'pdf' }, function(src, out)
      local targets = Publish.publish_file(Publish.project('site'), src .. '/a.org')
      H.eq({ out .. '/a.pdf' }, targets)
      H.eq('%PDF', H.read(targets[1]):sub(1, 4))
      H.ok(not exists(out .. '/a.tex'))
    end)
  end)
  it('runs rsync locally with a new directory and spaces in the path', function()
    if vim.fn.executable('rsync') ~= 1 then
      return pending('needs rsync')
    end
    with_site(nil, function(src, out)
      local dest = out .. '/two words/sub/a.org'
      require('orgmode.export.publish_target').upload(src .. '/a.org', dest)
      H.eq(H.read(src .. '/a.org'), H.read(dest))
    end)
  end)

  it('stages remote files by relative path, retries a failed upload and skips successful transfers', function()
    local target = require('orgmode.export.publish_target')
    local upload = target.upload
    local calls, staged = {}, {}
    local ok, err = pcall(with_site, { publishing_directory = 'user@example.org:/my site' }, function(src)
      target.upload = function(path, dest)
        H.ok(H.read(path):find('Bee', 1, true))
        table.insert(staged, path)
        table.insert(calls, dest)
        if #calls == 1 then
          error('connection failed')
        end
      end
      local project = Publish.project('site')
      local file = src .. '/sub/b.org'
      H.eq(false, (pcall(Publish.publish_file, project, file)))
      H.eq({ 'user@example.org:/my site/sub/b.html' }, Publish.publish_file(project, file))
      H.eq(nil, (Publish.publish_file(project, file)))
      H.eq(2, #calls)
      H.ok(not exists(staged[1]) and not exists(staged[2]))
    end)
    target.upload = upload
    if not ok then
      error(err, 0)
    end
  end)
  it('keeps source files intact when the project publishes Org into its own directory', function()
    with_site({ publishing_function = 'org' }, function(src, _, projects)
      projects.site.publishing_directory = src
      local old = H.read(src .. '/a.org')
      H.eq(5, #Publish.publish('site').errors)
      H.eq(old, H.read(src .. '/a.org'))
    end)
  end)
end)
