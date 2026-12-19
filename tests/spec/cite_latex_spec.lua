-- Citations left to LaTeX (natbib, biblatex), compared with Emacs.
local H = require('tests.helpers')
local Latex = require('orgmode.export.latex')

local bib = [==[
@book{knuth84, author = {Donald E. Knuth}, title = {The TeXbook}, year = {1984}, publisher = {Addison-Wesley}}
@article{lamport86, author = {Leslie Lamport}, title = {LaTeX}, journal = {J}, year = {1986}}
]==]

local citations = [==[
Plain [cite:@knuth84]. Two [cite:@knuth84;@lamport86]. Text [cite/t:@knuth84]. Author [cite/a:@knuth84].
No author [cite/na:@knuth84]. Nocite [cite/n:@lamport86]. With notes [cite:see @knuth84 p. 3; also @lamport86 ch. 2].
Global [cite:for example; @knuth84 p. 3; and others]. Caps [cite/t/c:@knuth84]. Full [cite/t/f:@knuth84]. Bare [cite/t/b:@knuth84].
Bare paren [cite//b:@knuth84]. Locators [cite/l:@knuth84 p. 5]. Numeric [cite/nb:@knuth84]. Title [cite/title:@knuth84]. Note [cite/ft:@knuth84].
Author caps full [cite/a/cf:@knuth84]. Year [cite/y:@knuth84]. Bare caps [cite/t/bc:@knuth84]. Na bare [cite/na/b:@knuth84].
Global both [cite:see; @knuth84; @lamport86 p. 2; end]. Global only [cite:see; @knuth84; @lamport86; end]. Markup [cite:/see/ @knuth84 *p. 3*].
Text multi [cite/t:@knuth84 p. 1; @lamport86]. Prefix only [cite:see @knuth84]. Nocite note [cite/n:see @knuth84 p. 2].
Variants [cite//bcf:@knuth84] [cite/t/cf:@knuth84] [cite/a/f:@knuth84] [cite/l/b:@knuth84] [cite/l/bc:@knuth84] [cite//c:@knuth84] [cite//bc:@knuth84] [cite/a/c:@knuth84] [cite/l/c:@knuth84] [cite//f:@knuth84] [cite/t/bf:@knuth84] [cite/t/bcf:@knuth84].
]==]

---Write the bibliography and a document beside it; return the document.
local function document(cite_export, head, tail)
  local path = H.tmp_org('')
  local dir = vim.fn.fnamemodify(path, ':h')
  H.write(dir .. '/refs.bib', bib)
  H.write(path, ('#+TITLE: T\n#+OPTIONS: toc:nil\n#+BIBLIOGRAPHY: refs.bib\n%s#+CITE_EXPORT: %s\n\n%s\n%s\n'):format(head or '', cite_export, citations, tail or '#+PRINT_BIBLIOGRAPHY:'))
  return path
end

local function emacs(path, body_only)
  local form = body_only and "(org-export-as 'latex nil nil t)" or "(org-export-as 'latex)"
  local out = H.emacs({ path, '--eval', ("(progn (require 'ox-latex) (require 'oc-natbib) (require 'oc-biblatex) (setq org-export-with-author nil) (princ %s))"):format(form) })
  return (out:gsub('%% Created [^\n]*\n', ''):gsub('\n+$', ''))
end

local function ours(path, body_only)
  local out = Latex.export(vim.fn.readfile(path), { filename = path, body_only = body_only })
  return (out:gsub('%% Created [^\n]*\n', ''):gsub('\n+$', ''))
end

describe('citations in LaTeX export, compared with Emacs', function()
  for _, setup in ipairs({
    'natbib',
    'natbib plainnat authoryear',
    'natbib plain /b',
    'natbib plain t/c',
    'biblatex',
    'biblatex numeric,backend=bibtex verbose',
    'biblatex authoryear/numeric t/c',
    'biblatex bibstyle=numeric,citestyle=verbose',
  }) do
    it('#+CITE_EXPORT: ' .. setup, function()
      local path = document(setup)
      H.eq(emacs(path), ours(path))
    end)
  end

  it('biblatex: options of the bibliography line', function()
    for _, value in ipairs({
      ':heading subbibliography :title Refs here :keyword a,b',
      ':title "Refs here" :keyword a',
      ':title :keyword a',
      'stray :keyword a',
    }) do
      local path = document('biblatex', nil, '#+PRINT_BIBLIOGRAPHY: ' .. value)
      H.eq(emacs(path, true), ours(path, true))
    end
  end)

  it('biblatex: a package line of the document keeps its options and gets the style', function()
    local path = document('biblatex numeric', '#+LATEX_HEADER: \\usepackage[backend=biber,style=alphabetic]{biblatex}\n')
    H.eq(emacs(path), ours(path))
  end)

  it('natbib: a package line of the document is not repeated', function()
    local path = document('natbib', '#+LATEX_HEADER: \\usepackage[numbers]{natbib}\n')
    H.eq(emacs(path), ours(path))
  end)

  it('a second bibliography file with blanks in its name', function()
    local path = document('natbib', '#+BIBLIOGRAPHY: "more refs.bib"\n')
    H.eq(emacs(path), ours(path))
    path = document('biblatex', '#+BIBLIOGRAPHY: "more refs.bib"\n')
    H.eq(emacs(path), ours(path))
  end)
end)

describe('citations in LaTeX export: without Emacs', function()
  it('only the body: no package is loaded', function()
    local path = document('natbib')
    local text = ours(path, true)
    H.ok(text:find('\\citep{knuth84}', 1, true), text)
    H.ok(not text:find('usepackage', 1, true), text)
  end)

  it('the basic processor still writes the text itself', function()
    local path = document('basic')
    local text = ours(path, true)
    H.ok(text:find('(Donald E. Knuth, 1984)', 1, true), text)
    H.ok(not text:find('\\citep', 1, true), text)
  end)

  it('other formats are not given LaTeX commands', function()
    local path = document('natbib')
    local text = require('orgmode.export.html').export(vim.fn.readfile(path), { filename = path, body_only = true })
    H.ok(not text:find('\\citep', 1, true), text)
    H.ok(text:find('Knuth', 1, true), text)
  end)
end)
