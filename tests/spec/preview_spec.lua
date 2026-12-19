-- Formula preview: which text is a formula, the Typst written for it, and
-- the pictures Typst makes.
local H = require('tests.helpers')
local preview = require('orgmode.org.structure.preview')
local images = require('orgmode.org.structure.images')
local config = require('orgmode.config')

local have_typst = vim.fn.executable('typst') == 1
local have_mitex = vim.fn.isdirectory(vim.fn.expand('~/.cache/typst/packages/preview/mitex/' .. config.org_typst_mitex_version)) == 1

local function found(text)
  local out = {}
  for _, entry in ipairs(preview.fragments(vim.split(text, '\n', { plain = true }))) do
    local parts = {}
    for _, part in ipairs(entry.parts) do
      table.insert(parts, (part.latex and 'E:' or (part.display and 'D:' or 'I:')) .. part.text)
    end
    table.insert(out, entry.line .. ' ' .. table.concat(parts, ' | '))
  end
  return out
end

--- A backend that records what is drawn.
local function recorder()
  local r = { next = 1, drawn = {} }
  r.set = function(data_or_id, opts)
    if type(data_or_id) == 'string' then
      local id = r.next
      r.next = id + 1
      r.drawn[id] = vim.deepcopy(opts)
      return id
    end
    r.drawn[data_or_id] = vim.deepcopy(opts)
    return data_or_id
  end
  r.del = function(id)
    r.drawn[id] = nil
    return true
  end
  return r
end

local function with_cache(fn)
  local saved = preview.cache_dir
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  preview.cache_dir = function()
    return dir
  end
  local ok, err = pcall(fn, dir)
  preview.cache_dir = saved
  if not ok then
    error(err, 0)
  end
end

describe('formula preview: finding formulas', function()
  it('inline and displayed math on one line, in order', function()
    H.eq({ '1 I:x^2 | I:a/b | D:sum_i i | D:y' }, found('A $x^2$ and \\(a/b\\) then $$sum_i i$$ and \\[y\\].'))
  end)

  it('each line with formulas is one entry', function()
    H.eq({ '1 I:a', '3 I:b' }, found('One $a$.\nNothing.\nTwo $b$.'))
  end)

  it('dollars that are money are not math', function()
    H.eq({}, found('It costs $5 and $10 more.'))
    H.eq({}, found('A $ b $ c'))
    H.eq({}, found('Paid $5, got $3back'))
  end)

  it('a single character is math when it is a letter or digit', function()
    H.eq({ '1 I:x | I:2' }, found('Let $x$ be $2$.'))
  end)

  it('displayed math over several lines ends on its last line', function()
    H.eq({ '4 D:a = b\n+ c' }, found('Text\n\\[\na = b\n+ c \\]\nmore'))
    H.eq({ '3 D:x\ny' }, found('$$x\ny\n$$'))
  end)

  it('an environment is LaTeX whatever the file says', function()
    H.eq({ '3 E:\\begin{align}\na &= b\n\\end{align}' }, found('\\begin{align}\na &= b\n\\end{align}'))
  end)

  it('nothing inside blocks, keyword lines and fixed-width lines', function()
    H.eq({ '7 I:z' }, found('#+begin_src sh\necho $a$ $b$\n#+end_src\n#+TITLE: $t$\n: $f$\n\nReal $z$.'))
  end)

  it('an escaped dollar does not open math', function()
    H.eq({}, found('Price \\$5 and \\$6'))
  end)
end)

describe('formula preview: the Typst written', function()
  it('Typst math is passed on; parts of a line stand side by side', function()
    local body, mitex = preview.body({ { text = 'x^2', display = false }, { text = 'sum_i i', display = true } }, 'typst')
    H.eq('$x^2$ #h(1.5em) $ sum_i i $', body)
    H.eq(false, mitex)
  end)

  it('LaTeX math goes to mitex', function()
    local body, mitex = preview.body({ { text = '\\frac{a}{b}', display = false }, { text = '\\int x', display = true } }, 'latex')
    H.eq('#mi(`\\frac{a}{b}`) #h(1.5em) #mitex(`\\int x`)', body)
    H.eq(true, mitex)
  end)

  it('an environment goes to mitex also in a file of Typst math', function()
    local body, mitex = preview.body({ { text = '\\begin{align}a\\end{align}', display = true, latex = true } }, 'typst')
    H.eq('#mitex(`\\begin{align}a\\end{align}`)', body)
    H.eq(true, mitex)
  end)

  it('the document: a page that fits, the colour of the text, a page for each line', function()
    local text = preview.document({ '$a$', '$b$' }, { mitex = false, colour = '#abcdef' })
    H.eq('#set page(width: auto, height: auto, margin: 3pt, fill: none)\n#set text(size: 11pt, fill: rgb("#abcdef"))\n$a$\n#pagebreak()\n$b$\n', text)
    H.ok(preview.document({ '$a$' }, { mitex = true, colour = '#000000' }):find('^#import "@preview/mitex:'))
  end)

  it('org_preview_typst_header is written into every picture', function()
    local saved = config.org_preview_typst_header
    config.org_preview_typst_header = '#set text(font: "New Computer Modern")'
    local text = preview.document({ '$a$' }, { mitex = false, colour = '#000000' })
    config.org_preview_typst_header = saved
    H.ok(text:find('\n#set text(font: "New Computer Modern")\n$a$', 1, true), text)
  end)

  it('the syntax: the option, or #+TYPST_MATH: of the file', function()
    local saved = config.org_typst_math
    config.org_typst_math = 'typst'
    H.eq('typst', preview.syntax({ 'Text' }))
    H.eq('latex', preview.syntax({ '#+TYPST_MATH: latex', 'Text' }))
    config.org_typst_math = 'latex'
    H.eq('latex', preview.syntax({ 'Text' }))
    H.eq('typst', preview.syntax({ '#+typst_math: typst' }))
    config.org_typst_math = saved
  end)
end)

describe('formula preview: pictures', function()
  it('Typst makes a PNG for each line, and the cache serves it the next time', function()
    if not have_typst then
      return pending('needs typst')
    end
    with_cache(function(dir)
      local bytes, errors = preview.render({ { body = '$x^2$', mitex = false }, { body = '$ sum_(i=1)^n i $', mitex = false } })
      H.eq({}, errors)
      local w1, h1 = images.png_size(bytes[1])
      local w2, h2 = images.png_size(bytes[2])
      H.ok(w1 and w1 > 10 and h1 > 10)
      -- the sum is the larger picture
      H.ok(w2 > w1 and h2 > h1)
      H.eq(2, #vim.fn.glob(dir .. '/*.png', false, true))
      -- from the cache: Typst is not asked again
      local saved = preview.compile
      local asked = 0
      preview.compile = function(...)
        asked = asked + 1
        return saved(...)
      end
      local again = preview.render({ { body = '$x^2$', mitex = false } })
      preview.compile = saved
      H.eq(0, asked)
      H.eq(bytes[1], again[1])
    end)
  end)

  it('a formula Typst cannot read is reported; the others are still drawn', function()
    if not have_typst then
      return pending('needs typst')
    end
    with_cache(function()
      local bytes, errors = preview.render({ { body = '$a$', mitex = false }, { body = '$ nosuchname(x) $', mitex = false }, { body = '$b$', mitex = false } })
      H.ok(bytes[1] and bytes[3] and not bytes[2])
      H.ok(errors[2] and errors[2]:find('unknown variable', 1, true), vim.inspect(errors))
    end)
  end)

  it('LaTeX math is drawn through mitex, when Typst has the package', function()
    if not have_typst or not have_mitex then
      return pending('needs typst and the package mitex in its cache')
    end
    with_cache(function()
      local body, mitex = preview.body({ { text = '\\frac{a}{b} + \\alpha', display = true } }, 'latex')
      local bytes, errors = preview.render({ { body = body, mitex = mitex } })
      H.eq({}, errors)
      H.ok(images.png_size(bytes[1]))
    end)
  end)

  it('without Typst: says so', function()
    local saved = config.org_typst_command
    config.org_typst_command = 'no-such-typst'
    with_cache(function()
      local bytes, errors = preview.render({ { body = '$a$', mitex = false } })
      H.eq(nil, bytes[1])
      H.eq('no-such-typst is not installed', errors[1])
    end)
    config.org_typst_command = saved
  end)
end)

describe('formula preview: in a buffer', function()
  local function open(text)
    local path = H.tmp_org(text)
    vim.cmd.edit(path)
    return vim.api.nvim_get_current_buf()
  end

  local function guarded(fn)
    return function()
      if not have_typst then
        return pending('needs typst')
      end
      local r = recorder()
      images.backend = r
      local ok, err
      with_cache(function()
        ok, err = pcall(fn, r)
      end)
      images.backend = nil
      pcall(preview.disable, 0)
      pcall(images.disable, 0)
      vim.cmd('silent! bwipeout!')
      if not ok then
        error(err, 0)
      end
    end
  end

  it('lines with formulas get a picture below them', guarded(function(r)
    local buf = open('Intro.\nEuler: $e^(i pi) + 1 = 0$ here.\nNothing.\n$$ sum_(i=1)^n i $$\n')
    preview.enable(buf)
    local shown = images.shown(buf)
    H.eq(2, #shown)
    H.eq({ 2, 4 }, { shown[1].line, shown[2].line })
    H.eq('formula:2', shown[1].path)
    H.ok(shown[1].rows >= 1 and shown[1].cols >= 3)
    H.ok(shown[2].rows > shown[1].rows)
    H.eq(2, vim.tbl_count(r.drawn))
    H.eq(true, preview.is_enabled(buf))
    H.eq(false, images.is_enabled(buf))
  end))

  it('turning it off removes the pictures', guarded(function(r)
    local buf = open('A $x$.\n')
    preview.enable(buf)
    H.eq(1, vim.tbl_count(r.drawn))
    preview.disable(buf)
    H.eq(0, vim.tbl_count(r.drawn))
    H.eq({}, images.shown(buf))
    H.eq(false, preview.is_enabled(buf))
  end))

  it('pictures of links and formulas are switched on and off separately', guarded(function()
    local buf = open('A $x$.\n[[file:nothere.png]]\n')
    images.enable(buf)
    H.eq(0, #images.shown(buf))
    H.eq(1, #images.problems(buf))
    preview.enable(buf)
    H.eq(1, #images.shown(buf))
    images.disable(buf)
    H.eq(1, #images.shown(buf))
    H.eq({}, images.problems(buf))
    H.eq(true, preview.is_enabled(buf))
    preview.disable(buf)
    H.eq(0, #images.shown(buf))
  end))

  it('a changed formula is drawn again', guarded(function()
    local buf = open('A $x$.\n')
    preview.enable(buf)
    local before = images.shown(buf)[1]
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { 'A $$ sum_(i=1)^n (x_i)/(y_i) = integral_0^1 f(x) dif x $$ and more.' })
    images.refresh(buf)
    local after = images.shown(buf)[1]
    H.ok(after.cols > before.cols, vim.inspect({ before, after }))
  end))

  it('a mistake is listed as a problem with its line', guarded(function()
    local buf = open('Good $x$.\nBad $nosuchname(1)$.\n')
    preview.enable(buf)
    H.eq(1, #images.shown(buf))
    H.ok(images.problems(buf)[1]:find('^line 2: '), vim.inspect(images.problems(buf)))
  end))

  it('org_preview_scale makes the pictures larger', guarded(function()
    local buf = open('$$ sum_(i=1)^n (x_i)/(y_i) = integral_0^1 f(x) dif x $$\n')
    preview.enable(buf)
    local small = images.shown(buf)[1].cols
    preview.disable(buf)
    local saved = config.org_preview_scale
    config.org_preview_scale = 2
    preview.enable(buf)
    local large = images.shown(buf)[1].cols
    config.org_preview_scale = saved
    H.ok(large > small * 1.5, small .. ' ' .. large)
  end))

  it('the key is mapped and the toggle reports what it showed', guarded(function()
    local buf = open('A $x$ and $y$.\nB $z$.\n')
    H.ok(vim.fn.maparg('<Leader>oxl', 'n') ~= '')
    H.eq('2 lines of formulas shown', preview.toggle(buf))
    preview.toggle(buf)
    H.eq(false, preview.is_enabled(buf))
  end))
end)
