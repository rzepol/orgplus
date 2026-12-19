-- Tables from files and to files (Emacs: org-table-import, org-table-export).
local H = require('helpers')
local T = require('orgmode.org.structure.table')

local function emacs_import(file)
  return H.emacs({ '--eval', ([[(progn (require 'org-table) (with-temp-buffer (org-mode) (org-table-import "%s" nil) (princ (buffer-string))))]]):format(file) })
end

local function emacs_export(org, out, format)
  return H.emacs({ org, '--eval', ([[(progn (require 'org-table) (goto-char (point-min)) (forward-line 2) (org-table-export "%s" "%s") (princ (with-temp-buffer (insert-file-contents "%s") (buffer-string))))]]):format(out, format, out) })
end

local function tmp(name, text)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  H.write(dir .. '/' .. name, text)
  return dir .. '/' .. name, dir
end

local function import_into_buffer(file, before)
  vim.cmd('enew!')
  vim.bo.filetype = 'org'
  vim.api.nvim_buf_set_lines(0, 0, -1, false, before or { '' })
  vim.api.nvim_win_set_cursor(0, { #(before or { '' }), 0 })
  local done = T.import(file)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  return lines, done
end

describe('table import (compared with Emacs)', function()
  for name, text in pairs({
    ['a.csv'] = 'name,qty,note\n"Smith, J",3,"said ""hi"""\nplain,,x\n',
    ['b.tsv'] = 'a\tb c\t\n1\t\t3\n',
    ['c.txt'] = 'one two   three\nfour  five\n',
    ['d.csv'] = 'x,y\r\n1,2\r\n\r\n3,4\r\n',
    ['e.txt'] = 'a,b\n1,2\n',
    ['f.txt'] = 'a\tb\n1\t2\n',
  }) do
    it(name, function()
      local file = tmp(name, text)
      local lines = import_into_buffer(file)
      H.eq(vim.trim(emacs_import(file)), table.concat(lines, '\n'))
      vim.cmd('bwipeout!')
    end)
  end
end)

describe('table import', function()
  it('reads the fields of a CSV line', function()
    H.eq({ 'a', 'b', 'c' }, T.csv_fields('a,b,c'))
    H.eq({ 'a', '', 'c', '' }, T.csv_fields('a,,c,'))
    H.eq({ 'Smith, J', '3', 'said "hi"' }, T.csv_fields('"Smith, J",3,"said ""hi"""'))
    H.eq({ '', 'x' }, T.csv_fields('"",x'))
    H.eq({ 'open, never closed' }, T.csv_fields('"open, never closed'))
    H.eq({ '' }, T.csv_fields(''))
  end)

  it('a bar in a field does not split the column', function()
    local file = tmp('a.csv', 'a,b\nx|y,2\n')
    local lines = import_into_buffer(file)
    H.eq({ '| a         | b |', '| x\\vert{}y | 2 |' }, lines)
    vim.cmd('bwipeout!')
  end)

  it('goes below a line with text, keeps its indentation, and the cursor is in the first field', function()
    local file = tmp('a.csv', 'a,b\n1,2\n')
    local lines = import_into_buffer(file, { '* Entry', '  Some text' })
    H.eq({ '* Entry', '  Some text', '  | a | b |', '  | 1 | 2 |' }, lines)
    H.eq(3, vim.fn.line('.'))
    vim.cmd('bwipeout!')
  end)

  it('a missing or empty file changes nothing', function()
    local empty = tmp('e.csv', '\n\n')
    local lines, done = import_into_buffer(empty, { 'keep' })
    H.eq({ 'keep' }, lines)
    H.eq(false, done)
    lines, done = import_into_buffer('/nonexistent/x.csv', { 'keep' })
    H.eq({ 'keep' }, lines)
    H.eq(false, done)
    vim.cmd('silent! %bwipeout!')
  end)
end)

local table_doc = [[
* Entry
| name     | qty | note      |
|----------+-----+-----------|
| Smith, J |   3 | said "hi" |
| plain    |     | x\vert{}y |
#+TBLFM: $2=3
]]

describe('table export (compared with Emacs)', function()
  for _, format in ipairs({ 'tsv', 'csv', 'org', 'html', 'latex', 'texinfo' }) do
    it(format, function()
      local org, dir = tmp('t.org', table_doc)
      local theirs = emacs_export(org, dir .. '/emacs.out', 'orgtbl-to-' .. (format == 'org' and 'orgtbl' or format))
      vim.cmd('silent edit ' .. vim.fn.fnameescape(org))
      vim.bo.filetype = 'org'
      vim.api.nvim_win_set_cursor(0, { 4, 3 })
      H.eq(true, T.export(dir .. '/ours.out', format))
      H.eq(vim.trim((theirs:gsub('^Export done%.%s*', ''))), vim.trim(H.read(dir .. '/ours.out')))
      vim.cmd('bwipeout!')
    end)
  end
end)

describe('table export', function()
  local function open(text)
    local org, dir = tmp('t.org', text or table_doc)
    vim.cmd('silent edit ' .. vim.fn.fnameescape(org))
    vim.bo.filetype = 'org'
    vim.api.nvim_win_set_cursor(0, { 4, 3 })
    return dir
  end

  it('the ending of the file decides the format', function()
    local dir = open()
    H.eq(true, T.export(dir .. '/x.csv'))
    H.eq('name,qty,note\n"Smith, J",3,"said ""hi"""\nplain,,x\\vert{}y\n', H.read(dir .. '/x.csv'))
    H.eq(true, T.export(dir .. '/x.dat'))
    H.eq('name\tqty\tnote', vim.split(H.read(dir .. '/x.dat'), '\n')[1])
    H.eq('csv', T.format_of('A.CSV'))
    H.eq('org', T.format_of('a.org'))
    H.eq('tsv', T.format_of('noext'))
    H.eq('html', T.format_of('a.HTM'))
    H.eq('latex', T.format_of('a.tex'))
    H.eq('texinfo', T.format_of('a.texi'))
    vim.cmd('bwipeout!')
  end)

  it('uses the TABLE_EXPORT properties of the entry, relative to the org file', function()
    local dir = open('* Entry\n:PROPERTIES:\n:TABLE_EXPORT_FILE: out/numbers.txt\n:TABLE_EXPORT_FORMAT: orgtbl-to-csv\n:END:\n| a | b |\n| 1 | 2 |\n')
    vim.fn.mkdir(dir .. '/out', 'p')
    vim.api.nvim_win_set_cursor(0, { 6, 3 })
    H.eq(true, T.export())
    H.eq('a,b\n1,2\n', H.read(dir .. '/out/numbers.txt'))
    vim.cmd('bwipeout!')
  end)

  it('asks before writing over a file, and refuses a format it does not know', function()
    local dir = open()
    H.write(dir .. '/there.csv', 'old\n')
    local saved = T._overwrite
    local asked = 0
    T._overwrite = function()
      asked = asked + 1
      return false
    end
    local done = T.export(dir .. '/there.csv')
    T._overwrite = saved
    H.eq(false, done)
    H.eq(1, asked)
    H.eq('old\n', H.read(dir .. '/there.csv'))
    H.eq(false, T.export(dir .. '/x.out', 'orgtbl-to-unknown'))
    H.eq(nil, vim.uv.fs_stat(dir .. '/x.out'))
    vim.cmd('bwipeout!')
  end)

  it('outside a table nothing is written; the keys are mapped', function()
    local dir = open()
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    H.eq(false, T.export(dir .. '/no.csv'))
    H.eq(nil, vim.uv.fs_stat(dir .. '/no.csv'))
    H.ok(vim.fn.maparg('<Leader>o|I', 'n') ~= '')
    H.ok(vim.fn.maparg('<Leader>o|E', 'n') ~= '')
    vim.cmd('bwipeout!')
  end)
end)

describe('formatted table fragments', function()
  it('escapes markup in Texinfo and hides the control column', function()
    local fragment = T.export_lines(
      { { '!', 'first', 'last' }, { '#', '*a, b*', '@{x}' }, { '*', '[[https://example.org][Link]]', '~foo~' } },
      'texinfo'
    )
    H.eq('@item @strong{a@comma{} b}', fragment[2])
    H.eq('@tab @@@{x@}', fragment[3])
    H.eq('@item @uref{https://example.org,Link}', fragment[4])
    H.eq('@tab @code{foo}', fragment[5])
    H.eq('@end multitable', fragment[6])
  end)
end)
