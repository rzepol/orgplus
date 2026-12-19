-- Smart quotes (#+OPTIONS: ':t), compared with Emacs in every format.
local H = require('tests.helpers')
local Export = require('orgmode.export')

local fixtures = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h') .. '/fixtures/export/'
local path = fixtures .. 'smart_quotes.org'

local function number_ids(text)
  local seen, count = {}, 0
  return (text:gsub('org%x%x%x%x%x%x%x', function(id)
    if not seen[id] then
      count = count + 1
      seen[id] = 'orgID' .. count
    end
    return seen[id]
  end))
end

local function ours(backend, lines, opts)
  return (Export.to_string(backend, lines or vim.fn.readfile(path), vim.tbl_extend('force', { filename = path, body_only = true }, opts or {})))
end

local function same(backend, emacs_backend, setup, opts, lines_path)
  local file = lines_path or path
  local expected = H.emacs({ file, '--eval', ('(progn %s (oracle-export "%s"))'):format(setup or '', emacs_backend) })
  H.eq(number_ids(expected), number_ids(ours(backend, vim.fn.readfile(file), vim.tbl_extend('force', { filename = file }, opts or {}))))
end

describe('smart quotes (vs Emacs)', function()
  it('HTML', function()
    same('html', 'html')
  end)

  it('LaTeX', function()
    same('latex', 'latex')
  end)

  it('Markdown', function()
    same('md', 'md')
  end)

  it('plain text in UTF-8', function()
    same('ascii', 'ascii', "(setq org-ascii-charset 'utf-8)", { charset = 'utf-8' })
  end)

  it('plain text in ASCII keeps the quotes as typed', function()
    same('ascii', 'ascii', '', { charset = 'ascii' })
  end)

  for _, language in ipairs({ 'de', 'fr', 'es', 'ru', 'sv', 'da' }) do
    it('the quotes of the language ' .. language .. ', in HTML and LaTeX', function()
      local file = H.tmp_org(('#+LANGUAGE: %s\n#+OPTIONS: \':t toc:nil\n\n"Outer \'inner\' text," it\'s said.\n'):format(language))
      same('html', 'html', '', nil, file)
      same('latex', 'latex', '', nil, file)
    end)
  end

  it('without the option nothing changes', function()
    local file = H.tmp_org('He said "hello" and it\'s fine.\n')
    same('html', 'html', '', nil, file)
    H.ok(ours('html', { 'He said "hello".' }):find('"hello"', 1, true))
  end)
end)

describe('smart quotes: Typst', function()
  it('quotes are written as characters, and Typst is told not to make its own', function()
    local text = Export.to_string('typst', { "#+OPTIONS: ':t", 'He said "hello" and \'bye\'. It\'s "a \'b\' c".' }, {})
    H.ok(text:find('He said “hello” and ’bye’. It’s “a ‘b’ c”.', 1, true), text)
    H.ok(text:find('#set smartquote(enabled: false)', 1, true), text)
  end)

  it('without the option the quotes stay as typed', function()
    local text = Export.to_string('typst', { 'He said "hello".' }, { body_only = true })
    H.eq('He said "hello".\n', text)
  end)
end)
