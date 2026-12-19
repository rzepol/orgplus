local H = require('helpers')
local Export = require('orgmode.export')
local config = require('orgmode.config')
local example = {
  '#+TITLE: T & T',
  '#+AUTHOR: Éva',
  '#+MAN_SECTION: 5',
  '* First',
  'Body *bold* [[https://example.org][go]] and [[*Second]].',
  '',
  '- [X] one',
  '- two',
  '',
  '| head | b |',
  '|---+---|',
  '| A | B |',
  '',
  '** Sub',
  'Notes [fn:a].',
  '* Second',
  '#+begin_src sh',
  'echo hi',
  '#+end_src',
  '',
  '[fn:a] a note.',
  '* Secret :noexport:',
  'excluded',
}
local function has(text, expected)
  H.ok(text:find(expected, 1, true), expected .. ' missing in ' .. text:sub(1, 500))
end
local function run(command, stdin)
  local result = vim.system(command, { stdin = stdin }):wait(20000)
  H.eq(0, result.code, result.stderr)
  return result.stdout
end

describe('native document formats', function()
  for _, backend in ipairs({ 'texinfo', 'man', 'org', 'odt' }) do
    it('shares pruning and subtree scope in ' .. backend, function()
      if backend == 'odt' and vim.fn.executable('zip') ~= 1 then
        return pending('needs zip')
      end
      local doc, info = Export.to_string(backend, example, { subtree = 4 })
      H.eq('First', info.keywords.TITLE)
      H.ok(not doc:find('excluded', 1, true))
      H.ok(not doc:find('echo hi', 1, true))
      has(doc, 'bold')
      has(doc, 'a note.')
    end)
  end
  it('writes Org alongside the original without overwriting it', function()
    local path = H.tmp_org(table.concat(example, '\n') .. '\n')
    vim.cmd.edit(vim.fn.fnameescape(path))
    local target = Export.native({ extension = 'org', quiet = true })
    H.eq(path:gsub('%.org$', '.export.org'), target)
    local text = H.read(target)
    has(text, '*bold*')
    has(text, '- [X] one')
    has(text, '[fn:a] a note.')
    has(text, '#+begin_src sh')
    H.ok(not text:find('excluded', 1, true))
    has(H.read(path), 'excluded')
    vim.cmd.bwipeout()
  end)
  it('uses a valid Texinfo hierarchy, tables and cross references', function()
    local source = Export.to_string('texinfo', example)
    has(source, '@chapter First')
    has(source, '@section Sub')
    has(source, '@multitable')
    has(source, '@ref{')
    if vim.fn.executable('makeinfo') == 1 then
      has(run({ 'makeinfo', '--plaintext', '-o', '-', '-' }, source), 'a note.')
    end
  end)
  it('escapes roff control lines and formats with groff', function()
    local source = Export.to_string('man', example)
    has(source, '.TH "T & T" "5"')
    has(source, '.SH "First"')
    has(source, '.SS "Sub"')
    local safe = Export.to_string('man', { '.danger', '\\command', "'request" }, { body_only = true })
    has(safe, '\\&.danger')
    has(safe, '\\ecommand')
    has(safe, "\\&'request")
    if vim.fn.executable('groff') == 1 then
      has(run({ 'groff', '-Tutf8', '-man' }, source), 'echo hi')
    end
  end)
  it('builds an ODT archive with readable content, metadata and styles', function()
    if vim.fn.executable('zip') ~= 1 or vim.fn.executable('unzip') ~= 1 then
      return pending('needs zip and unzip')
    end
    local path = vim.fn.tempname() .. '.odt'
    local doc = Export.to_string('odt', example)
    H.eq('PK', doc:sub(1, 2))
    H.eq('mimetype', doc:sub(31, 38))
    H.write(path, doc)
    H.eq('application/vnd.oasis.opendocument.text', run({ 'unzip', '-p', path, 'mimetype' }))
    for _, part in ipairs({ 'content.xml', 'META-INF/manifest.xml', 'meta.xml', 'styles.xml' }) do
      local xml = run({ 'unzip', '-p', path, part })
      if vim.fn.executable('xmllint') == 1 then
        run({ 'xmllint', '--noout', '-' }, xml)
      end
      if part == 'content.xml' then
        for _, expected in ipairs({
          'T &amp; T',
          '<table:table>',
          '<text:note ',
          '<text:list ',
          'text:style-name="bold"',
        }) do
          has(xml, expected)
        end
      end
    end
    if vim.fn.executable('pandoc') == 1 then
      has(run({ 'pandoc', '-f', 'odt', '-t', 'plain', path }), 'a note.')
    end
    vim.fn.delete(path)
  end)
end)

describe('export scope and filters', function()
  it('keeps closed headings, drops their text, and remaps the subtree after filtering', function()
    local lines = { '* One', 'private', '* Two', 'shown', '** Three', 'hidden' }
    vim.cmd.edit(vim.fn.fnameescape(H.tmp_org(table.concat(lines, '\n') .. '\n')))
    vim.cmd('setlocal foldmethod=manual foldenable')
    vim.cmd('normal! zE')
    vim.cmd('1,2fold')
    vim.cmd('5,6fold')
    local text = Export.to_string('org', lines, { visible_only = true, subtree = 3 })
    has(text, '#+TITLE: Two')
    has(text, 'shown')
    has(text, '* Three')
    H.ok(not text:find('hidden'))
    H.ok(not text:find('private'))
    vim.cmd.bwipeout()
  end)
  it('captures a visual range before opening the menu', function()
    vim.cmd.edit(vim.fn.fnameescape(H.tmp_org('before\nfirst\nlast\nafter\n')))
    local prompt, selected = Export.prompt
    Export.prompt = function(lines)
      selected = lines
    end
    vim.api.nvim_feedkeys(vim.keycode('2GVj<Leader>oe'), 'xt', false)
    Export.prompt = prompt
    vim.cmd('silent! %bwipeout!')
    H.eq({ 'first', 'last' }, selected)
  end)
  it('runs ordered hooks for the requested backend without editing source lines', function()
    local source = { 'outside', '* Heading', 'body', 'outside' }
    local text = Export.to_string('org', source, {
      region = { 2, 3 },
      filters = {
        before_parsing = function(lines)
          table.insert(lines, 'added')
        end,
        options = function(options)
          options.tags = false
        end,
        parse_tree = function(tree)
          tree.children[1].title[1].value = 'Changed'
        end,
        final_output = {
          function(value, backend, info)
            H.eq(false, info.options.tags)
            return backend .. value
          end,
          function(value)
            return value .. '!'
          end,
        },
      },
    })
    H.eq('org* Changed\n\nbody added\n!', text:gsub('body\nadded', 'body added'))
    H.eq(4, #source)
  end)
end)

describe('CSL and JSON bibliographies', function()
  local path = vim.fn.tempname() .. '.json'
  H.write(path, [=[[
{"id":"smith","title":"A & B","type":"book","author":[{"family":"Smith","given":"Ann"}],"issued":{"date-parts":[[2021]]}},
{"id":"other","title":"Uncited","type":"book","author":[{"literal":"Organisation"}]}
]=] .. ']')
  local lines = {
    '#+BIBLIOGRAPHY: ' .. path,
    '#+OPTIONS: toc:nil',
    'Text [cite:@smith] and [cite/t:@smith p. 2].',
    '',
    '#+PRINT_BIBLIOGRAPHY:',
    '* Hidden :noexport:',
    '[cite:@other]',
  }
  it('shows author, date and source location for JSON records', function()
    local entries = require('orgmode.org.cite').entries({ path })
    H.eq('Ann Smith', entries.smith.author)
    H.eq('2021', entries.smith.year)
    H.eq(2, entries.smith.line)
    H.eq('Organisation', entries.other.author)
    H.eq(3, entries.other.line)
    has(Export.to_string('html', lines), 'Smith')
  end)
  it('highlights citation reference keys through the bundled grammar', function()
    vim.cmd.edit(vim.fn.fnameescape(H.tmp_org('A [cite/t:@smith].')))
    local root = vim.treesitter.get_parser(0, 'org'):parse()[1]:root()
    local query = vim.treesitter.query.get('org', 'highlights')
    local seen = false
    for id, node in query:iter_captures(root, 0) do
      if query.captures[id] == 'markup.link.label' and vim.treesitter.get_node_text(node, 0):find('smith') then
        seen = true
      end
    end
    vim.cmd.bwipeout()
    H.ok(seen)
  end)
  it('follows JSON citations to their record', function()
    vim.cmd.edit(vim.fn.fnameescape(H.tmp_org(table.concat(lines, '\n'))))
    vim.api.nvim_win_set_cursor(0, { 3, 9 })
    H.ok(require('orgmode.org.cite').follow())
    H.eq(path, vim.api.nvim_buf_get_name(0))
    H.eq(2, vim.fn.line('.'))
    vim.cmd('silent! %bwipeout!')
  end)
  it('renders CSL through Pandoc once for visible citations and escapes output', function()
    if vim.fn.executable('pandoc') ~= 1 then
      return pending('needs pandoc')
    end
    local source = vim.list_extend({ '#+CITE_EXPORT: csl' }, lines)
    local html = Export.to_string('html', source, { body_only = true })
    has(html, 'Smith')
    has(html, '2021')
    has(html, '<i>A &amp; B</i>')
    H.ok(not html:find('Uncited'))
  end)
end)

describe('Beamer environments', function()
  it('uses custom block templates, including the selected environment and title', function()
    local old, select = config.org_beamer_environments_extra, vim.ui.select
    config.org_beamer_environments_extra = { question = { '\\begin{question}{%h}', '\\end{question}' } }
    vim.cmd.edit(vim.fn.fnameescape(H.tmp_org('* Frame\n** Ask\nbody\n')))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    vim.ui.select = function(items, _, done)
      H.ok(vim.tbl_contains(items, 'question'))
      done('question')
    end
    local beamer = require('orgmode.export.beamer')
    beamer.select_environment()
    vim.ui.select = select
    local tex = beamer.export(vim.api.nvim_buf_get_lines(0, 0, -1, false), { body_only = true })
    config.org_beamer_environments_extra = old
    vim.cmd('silent! %bwipeout!')
    has(tex, '\\begin{question}{Ask}')
    has(tex, '\\end{question}')
  end)
end)

describe('export configuration', function()
  it('applies a local CSL style to BibTeX input', function()
    if vim.fn.executable('pandoc') ~= 1 then
      return pending('needs pandoc')
    end
    local base = vim.fn.tempname()
    vim.fn.mkdir(base, 'p')
    H.write(base .. '/refs.bib', '@book{a, author={Ann Smith}, title={Example}, year={2020}}\n')
    H.write(
      base .. '/local.csl',
      [[<style xmlns="http://purl.org/net/xbiblio/csl" version="1.0" class="in-text">
      <info><title>Local</title><id>urn:local</id><updated>2026-01-01T00:00:00Z</updated></info>
      <citation><layout prefix="[" suffix="]"><text variable="title"/></layout></citation>
      <bibliography><layout><text variable="title" prefix="Work: "/></layout></bibliography></style>]]
    )
    local html = Export.to_string('html', {
      '#+BIBLIOGRAPHY: refs.bib',
      '#+CITE_EXPORT: csl local.csl',
      'Text [cite:@a] here.',
      '',
      '#+PRINT_BIBLIOGRAPHY:',
    }, { body_only = true, filename = base .. '/test.org' })
    has(html, '[Example]')
    has(html, 'Work: Example')
  end)
  it('passes the format name to global and per-export filters, in order', function()
    local saved = config.org_export_filters
    config.org_export_filters = {
      final_output = function(text, name)
        return text .. 'global ' .. name
      end,
    }
    local text = Export.to_string(
      'md',
      { 'body' },
      { filters = {
        final_output = function(raw)
          return raw .. ' local'
        end,
      } }
    )
    config.org_export_filters = saved
    has(text, 'global md local')
  end)
  it('excludes content-view body lines and keeps headings at all levels', function()
    local lines = { '#+STARTUP: content', '* A', 'private', '** B', 'hidden' }
    vim.cmd.edit(vim.fn.fnameescape(H.tmp_org(table.concat(lines, '\n') .. '\n')))
    local text = Export.to_string('org', lines, { visible_only = true })
    vim.cmd.bwipeout()
    H.eq('* A\n\n** B\n', text)
  end)
end)
