-- Source block evaluation: values and results against Emacs (ob-core and
-- the ob-*.el of each language), and the commands in a buffer.
local H = require('tests.helpers')
local Value = require('orgmode.babel.value')
local Core = require('orgmode.babel.core')
local Exec = require('orgmode.babel.exec')
local Lang = require('orgmode.babel.lang')
local Babel = require('orgmode.babel')
local config = require('orgmode.config')

local function have(...)
  for _, name in ipairs({ ... }) do
    if vim.fn.executable(name) ~= 1 then
      return false
    end
  end
  return true
end

local function normalise(text)
  local out = {}
  local lines = vim.split((text:gsub('\n+$', '')), '\n', { plain = true })
  for i, line in ipairs(lines) do
    -- Emacs puts #+end_example on the empty line that followed the result
    local after_example = i > 1 and lines[i - 1]:match('^%s*#%+end_example$') and line == ''
    if not after_example then
      table.insert(out, (line:gsub('^(%s*#%+RESULTS)%[%x+%]', '%1[hash]')))
    end
  end
  return table.concat(out, '\n')
end

local function run_doc(doc, path)
  path = path or H.tmp_org(doc)
  local ctx = { lines = vim.fn.readfile(path), filename = path, errors = {} }
  local lines = Exec.run_all(ctx)
  return table.concat(lines, '\n'), ctx
end

--- Evaluate every block of DOC here and in Emacs; the files must agree.
local function compare(doc)
  local path = H.tmp_org(doc)
  local expected = H.emacs({ path, '--eval', '(oracle-babel)' })
  local ours = run_doc(doc, path)
  H.eq(normalise(expected), normalise(ours))
end

local function src(lang, header, body)
  return ('#+begin_src %s%s\n%s\n#+end_src\n'):format(lang, header ~= '' and (' ' .. header) or '', body)
end

local function doc_of(blocks)
  return table.concat(blocks, '\n')
end

describe('babel values: reading', function()
  it('numbers as Emacs reads and prints them', function()
    local function text(s)
      local n = Value.to_number(s)
      return n and tostring(n) or nil
    end
    H.eq('5', text('5'))
    H.eq('7', text('007'))
    H.eq('-3', text('-3'))
    H.eq('5', text('+5'))
    H.eq('1.5', text('1.50'))
    H.eq('2.0', text('2.0'))
    H.eq('0.5', text('.5'))
    H.eq('1000.0', text('1e3'))
    H.eq('1e-07', text('1e-7'))
    H.eq('1e+21', text('1e21'))
    H.eq('123456789012345678901234567890', text('123456789012345678901234567890'))
    H.eq(nil, text('1.2.3'))
    H.eq(nil, text('abc'))
    H.eq(nil, text('1 2'))
    H.eq(nil, text('1E3'))
    H.eq(nil, text('-'))
    H.eq(nil, text(''))
    H.eq(true, Value.is_number(Value.to_number('4')))
    H.eq(false, Value.is_number('4'))
  end)

  it('cells: numbers, quoted strings, text', function()
    H.eq('7', tostring(Value.read('007')))
    H.eq('two words', Value.read('"two words"'))
    H.eq('plain', Value.read('plain'))
    H.eq('', Value.read(''))
    H.eq('a "b" c', Value.read('a "b" c'))
    H.eq('x', Value.string_read(' "x" '))
  end)

  it('what a program printed: one line stays text, columns make a table', function()
    H.eq('hi', Value.import('hi\n'))
    H.eq('a  b', Value.import('  a  b  \n'))
    H.eq(nil, Value.import(''))
    local rows = Value.import('one two three\n4 5 6\n')
    H.eq({ 'one', 'two', 'three' }, rows[1])
    H.eq('5', tostring(rows[2][2]))
    rows = Value.import('a\tb c\n')
    H.eq({ 'a', 'b c' }, rows[1])
    rows = Value.import('1,2\n3,"x, y"\n')
    H.eq('x, y', rows[2][2])
    rows = Value.import('a b\n\nc\n')
    H.eq(3, #rows)
    rows = Value.import('10\na b\n', 'tab')
    H.eq({ 'a b' }, rows[2])
  end)

  it('lists as scripts write them', function()
    local list = Value.script("[1, 'two', (3, 4.5), None]", true)
    H.eq('1', tostring(list[1]))
    H.eq('two', list[2])
    H.eq('4.5', tostring(list[3][2]))
    H.eq(Value.hline, list[4])
    H.eq('None', Value.script('[None]')[1])
    H.eq("it's", Value.script([=[["it's"]]=])[1])
    H.eq('a"b', Value.script([=[['a"b']]=])[1])
    H.eq('a\nb', Value.script([=[["a\nb"]]=])[1])
    H.eq({}, Value.script('[]'))
    H.eq('[1, 2', Value.script('[1, 2'))
    H.eq("['open]", Value.script("['open]"))
    H.eq('plain text', Value.script('plain text'))
    H.eq('42', tostring(Value.script('42')))
    H.eq('True', Value.script('[True]')[1])
  end)

  it('an org table as a value', function()
    local rows = Value.from_table({ '| a | 1 |', '|---+---|', '| b c | 2.5 |' })
    H.eq('a', rows[1][1])
    H.eq(Value.hline, rows[2])
    H.eq('2.5', tostring(rows[3][2]))
  end)
end)

describe('babel values: writing a result', function()
  local function lines(value, words, info)
    return Value.result_lines(value, words or { 'replace' }, info)
  end

  it('text: lines with a colon, a block from ten lines on', function()
    H.eq({ ': hi' }, lines('hi\n'))
    H.eq({ ': a', ': ', ': b' }, lines('a\n\nb\n'))
    H.eq({}, lines(nil))
    H.eq({}, lines(''))
    local nine = lines(('x\n'):rep(9))
    H.eq(9, #nine)
    local ten = lines(('x\n'):rep(10))
    H.eq('#+begin_example', ten[1])
    H.eq('#+end_example', ten[12])
    H.eq({ ': 5' }, lines(Value.to_number('5')))
  end)

  it('what looks like org is escaped inside blocks', function()
    local out = lines('* star\n#+x\nplain\n', { 'org' })
    H.eq({ '#+begin_src org', ',* star', ',#+x', 'plain', '#+end_src' }, out)
  end)

  it('lists make a table; a list of lists has rows; rules are kept', function()
    H.eq({ '| 1 | two |' }, lines({ Value.to_number('1'), 'two' }))
    H.eq({ '| a |  1 |', '|---+----|', '| b | 22 |' }, lines({ { 'a', Value.to_number('1') }, Value.hline, { 'b', Value.to_number('22') } }))
    H.eq({ '| 1 | (2 3) |' }, lines({ Value.to_number('1'), { Value.to_number('2'), Value.to_number('3') } }))
    H.eq({}, lines({}))
    H.eq({ '| a\\vert{}b |' }, lines({ 'a|b' }))
  end)

  it('each kind of result', function()
    H.eq({ '- a', '- b' }, lines('a\nb\n', { 'list' }))
    H.eq({ '- 1', '- 2\n  3' }, lines({ Value.to_number('1'), { '2', '3' } }, { 'list' }))
    H.eq({ '* raw' }, lines('* raw\n', { 'raw' }))
    H.eq({ ':results:', 'x', ':end:' }, lines('x\n', { 'drawer' }))
    H.eq({ '#+begin_src sh', 'x=1', '#+end_src' }, lines('x=1\n', { 'code' }, { lang = 'sh' }))
    H.eq({ '#+begin_export html', '<b>', '#+end_export' }, lines('<b>\n', { 'html' }))
    H.eq({ '#+begin_export latex', 'x', '#+end_export' }, lines('x\n', { 'latex' }))
    H.eq({ '#+begin_quote', 'w', '#+end_quote' }, lines('w\n', {}, { wrap = 'quote' }))
    H.eq({ '#+begin_src json', '{}', '#+end_src' }, lines('{}\n', {}, { wrap = 'src json' }))
    H.eq({ '#+begin_results', 'w', '#+end_results' }, lines('w\n', {}, { wrap = true }))
    H.eq({ '[[file:out.png]]' }, lines('out.png', { 'file' }))
    H.eq({ '[[file:out.png][Plot]]' }, lines('out.png', { 'file' }, { file_desc = 'Plot' }))
    H.eq({ '[[file:out.png][out.png]]' }, lines('out.png', { 'file' }, { file_desc = true }))
  end)
end)

describe('babel: header arguments', function()
  it('keys and values, with quotes and brackets', function()
    H.eq({ { ':results', 'output' }, { ':var', 'x=5 y="a :b"' }, { ':dir', '/tmp' } }, Core.parse_args(':results output :var x=5 y="a :b" :dir /tmp'))
    H.eq({ { ':var', "l='(1 2 :k)" }, { ':wrap', '' } }, Core.parse_args(":var l='(1 2 :k) :wrap"))
    H.eq({}, Core.parse_args(''))
    H.eq({ { ':results', 'value' } }, Core.parse_args(':RESULTS value'))
  end)

  it('several variables in one argument', function()
    H.eq({ 'x=5', 'y="two words"', "z='(1 2 3)", 't=tbl[0, 1]', 'c=f(a=1, b=2)' }, Core.split_vars([[x=5 y="two words" z='(1 2 3) t=tbl[0, 1] c=f(a=1, b=2)]]))
  end)

  it('later arguments win; :results words replace those of their group', function()
    local params = Core.new_params()
    Core.merge(params, Core.defaults)
    Core.merge(params, Core.parse_args(':results output table :var x=1 y=2 :dir "/a b"'))
    Core.merge(params, Core.parse_args(':results value silent :var x=3'))
    H.eq({ 'table', 'value', 'silent' }, params.results)
    H.eq({ { name = 'x', raw = '3' }, { name = 'y', raw = '2' } }, params.vars)
    H.eq('/a b', params.values[':dir'])
    H.eq('none', params.values[':session'])
  end)

  it('of the file, the entries around the block, #+HEADER lines and the block', function()
    local lines = vim.split(table.concat({
      '#+PROPERTY: header-args :var a=1 :results output',
      '#+PROPERTY: header-args:python :var b=2',
      '* One',
      ':PROPERTIES:',
      ':header-args: :var a=10',
      ':END:',
      '** Two',
      'SCHEDULED: <2030-01-01 Tue>',
      ':PROPERTIES:',
      ':header-args:python: :var c=3',
      ':header-args:ruby: :var d=4',
      ':END:',
      '#+HEADER: :var e=5',
      '#+name: blk',
      '#+begin_src python -n :var f=6',
      'pass',
      '#+end_src',
      '* Three',
      '#+begin_src python',
      'pass',
      '#+end_src',
    }, '\n'), '\n')
    local blocks = Core.blocks(lines)
    H.eq(2, #blocks)
    H.eq('blk', blocks[1].name)
    H.eq(13, blocks[1].first)
    H.eq(':var f=6', blocks[1].header)
    local params = Core.params(lines, blocks[1])
    local got = {}
    for _, var in ipairs(params.vars) do
      got[var.name] = var.raw
    end
    H.eq({ a = '10', b = '2', c = '3', e = '5', f = '6' }, got)
    H.eq({ 'replace', 'output' }, params.results)
    got = {}
    for _, var in ipairs(Core.params(lines, blocks[2]).vars) do
      got[var.name] = var.raw
    end
    H.eq({ a = '1', b = '2' }, got)
  end)

  it('calls and their arguments', function()
    H.eq({ name = 'double', inside = '', args = 'n=5', outside = '' }, Core.parse_call('double(n=5)'))
    H.eq({ name = 'f', inside = ':results output', args = 'a=g(1), b="x, y"', outside = ':results raw' }, Core.parse_call('f[:results output](a=g(1), b="x, y") :results raw'))
    H.eq(nil, Core.parse_call('noargs'))
    H.eq({ { name = 'a', raw = 'g(1, 2)' }, { name = 'b', raw = '"x, y"' }, { raw = '7' } }, Core.split_arguments('a=g(1, 2), b="x, y", 7'))
  end)

  it('literals and indexes', function()
    local ok, value = Core.literal('5')
    H.eq({ true, '5' }, { ok, tostring(value) })
    H.eq({ true, 'a b' }, { Core.literal('"a b"') })
    ok, value = Core.literal("'(1 (2 3) \"x\")")
    H.eq(true, ok)
    H.eq('3', tostring(value[2][2]))
    H.eq('x', value[3])
    H.eq(false, (Core.literal('tbl')))
    H.eq(false, (Core.literal('tbl[0]')))
    local rows = { { 'a', 'b' }, { 'c', 'd' }, { 'e', 'f' } }
    H.eq('b', Core.index(rows, '0,1'))
    H.eq({ 'c', 'd' }, Core.index(rows, '1'))
    H.eq({ 'a', 'c', 'e' }, Core.index(rows, ',0'))
    H.eq('f', Core.index(rows, '-1,-1'))
    H.eq({ { 'c', 'd' }, { 'e', 'f' } }, Core.index(rows, '1:2'))
    H.eq({ { 'b' }, { 'd' } }, Core.index(rows, '0:1,1:1'))
    H.eq({ 'a', 'c', 'e' }, Core.index(rows, '*,0'))
    H.eq(false, (pcall(Core.index, rows, '7')))
    H.eq(false, (pcall(Core.index, rows, 'x')))
  end)
end)

describe('babel: where a result goes', function()
  local function split(text)
    return vim.split(text, '\n', { plain = true })
  end
  local params = Core.merge(Core.new_params(), Core.defaults)

  it('a new result: an empty line, the keyword, the result', function()
    local lines = split('#+begin_src sh\necho\n#+end_src\n\nnext')
    local block = Core.blocks(lines)[1]
    local out, keyword = Core.put_result(lines, block, { ': hi' }, params)
    H.eq(split('#+begin_src sh\necho\n#+end_src\n\n#+RESULTS:\n: hi\n\nnext'), out)
    H.eq(5, keyword)
    -- text right after the block gets an empty line before it
    lines = split('#+begin_src sh\necho\n#+end_src\nnext')
    out = Core.put_result(lines, Core.blocks(lines)[1], { ': hi' }, params)
    H.eq(split('#+begin_src sh\necho\n#+end_src\n\n#+RESULTS:\n: hi\n\nnext'), out)
    -- at the end of the file
    lines = split('#+begin_src sh\necho\n#+end_src')
    out = Core.put_result(lines, Core.blocks(lines)[1], { ': hi' }, params)
    H.eq(split('#+begin_src sh\necho\n#+end_src\n\n#+RESULTS:\n: hi'), out)
  end)

  it('an existing result of each kind is replaced', function()
    for _, old in ipairs({
      ': a\n: b', '| a | b |\n|---+---|\n| c | d |', '#+begin_example\nx\n\ny\n#+end_example', ':results:\nx\n:end:',
      '- a\n- b\n  more', '[[file:x.png]]', '#+begin_src sh\nx\n#+end_src', '#+begin_export html\nx\n#+end_export', '',
    }) do
      local lines = split('#+begin_src sh\necho\n#+end_src\n\n#+RESULTS:\n' .. old .. '\n\nnext')
      if old == '' then
        lines = split('#+begin_src sh\necho\n#+end_src\n\n#+RESULTS:\n\nnext')
      end
      local out = Core.put_result(lines, Core.blocks(lines)[1], { ': new' }, params)
      H.eq(split('#+begin_src sh\necho\n#+end_src\n\n#+RESULTS:\n: new\n\nnext'), out)
    end
  end)

  it('a named block finds its result anywhere; the name is written', function()
    local lines = split('#+RESULTS: blk\n: old\n\n#+name: blk\n#+begin_src sh\necho\n#+end_src')
    local out = Core.put_result(lines, Core.blocks(lines)[1], { ': new' }, params)
    H.eq(split('#+RESULTS: blk\n: new\n\n#+name: blk\n#+begin_src sh\necho\n#+end_src'), out)
    lines = split('#+name: blk\n#+begin_src sh\necho\n#+end_src')
    out = Core.put_result(lines, Core.blocks(lines)[1], { ': new' }, params)
    H.eq('#+RESULTS: blk', out[6])
  end)

  it('append, prepend, a hash, and an indented block', function()
    local lines = split('#+begin_src sh\necho\n#+end_src\n\n#+RESULTS:\n: old')
    local block = Core.blocks(lines)[1]
    local append = Core.merge(Core.new_params(), { { ':results', 'append' } })
    H.eq({ ': old', ': new' }, vim.list_slice(Core.put_result(lines, block, { ': new' }, append), 6))
    local prepend = Core.merge(Core.new_params(), { { ':results', 'prepend' } })
    H.eq({ ': new', ': old' }, vim.list_slice(Core.put_result(lines, block, { ': new' }, prepend), 6))
    H.eq('#+RESULTS[abc123]:', Core.put_result(lines, block, { ': new' }, params, 'abc123')[5])
    lines = split('  #+begin_src sh\n  echo\n  #+end_src')
    H.eq({ '', '  #+RESULTS:', '  : new' }, vim.list_slice(Core.put_result(lines, Core.blocks(lines)[1], { ': new' }, params), 4))
  end)

  it('removing a result takes its keyword and the empty line before it', function()
    local lines = split('#+begin_src sh\necho\n#+end_src\n\n#+RESULTS:\n: a\n: b\n\nnext')
    local out, removed = Core.remove_result(lines, Core.blocks(lines)[1])
    H.eq(true, removed)
    H.eq(split('#+begin_src sh\necho\n#+end_src\n\nnext'), out)
    lines = split('#+begin_src sh\necho\n#+end_src\n\nnext')
    out, removed = Core.remove_result(lines, Core.blocks(lines)[1])
    H.eq(false, removed)
    H.eq(lines, out)
  end)

  it('a block written as a result is not a block to run; text in example blocks is not a block', function()
    local lines = split('#+begin_src sh :results code\necho x\n#+end_src\n\n#+RESULTS:\n#+begin_src sh\nx\n#+end_src\n\n#+begin_example\n#+begin_src sh\nno\n#+end_src\n#+end_example')
    local blocks = Core.blocks(lines)
    H.eq(2, #blocks)
    H.eq(true, blocks[2].is_result)
  end)
end)

describe('babel: evaluation against Emacs', function()
  if not have('emacs', 'sh', 'bash') then
    pending('needs emacs, sh and bash')
    return
  end

  it('shell: the kinds of result', function()
    compare(doc_of({
      src('sh', '', 'echo hi'),
      src('sh', '', 'echo one two three\necho 4 5 6'),
      src('sh', ':results output', 'echo one two three\necho 4 5 6'),
      src('bash', ':results verbatim', 'echo one two three'),
      src('sh', ':results output', 'seq 1 9'),
      src('sh', ':results output', 'seq 1 10'),
      src('sh', ':results output', 'seq 1 12'),
      src('sh', ':results list', 'echo a; echo b'),
      src('sh', ':results raw', 'echo "* raw"'),
      src('sh', ':results drawer', 'echo in drawer'),
      src('sh', ':results code', "echo 'x=1'"),
      src('sh', ':results org', "echo '*bold*'"),
      src('sh', ':results html', "echo '<b>x</b>'"),
      src('sh', ':wrap quote', 'echo wrapped'),
      src('sh', ':results output :wrap src json', "echo '{}'"),
      src('sh', ':results output :wrap', 'echo plain wrap'),
      src('sh', ':results silent', 'echo nothing'),
      src('sh', '', 'true'),
      src('sh', ':results output', "printf 'no newline'"),
      src('sh', ':results table', 'echo "a b"'),
      src('sh', ':results table', 'echo "1,2"\necho "3,4"'),
      src('sh', ':results vector', 'echo single'),
      src('sh', ':results output scalar', 'echo 1 2\necho 3 4'),
      src('sh', ':results value', 'echo ignored\nfalse'),
      src('sh', '', 'echo "  a  b  "'),
      src('sh', ':results output', 'echo "  indented"\necho\necho "after blank"'),
      src('sh', ':results output', 'echo "a|b"\necho ": colon"\necho "#+x"\necho "* star"'),
      src('sh', ':results output', 'echo out; echo err >&2; exit 3'),
    }))
  end)

  it('shell: variables, tables, prologue, command line, text after the block', function()
    compare(doc_of({
      '#+name: tbl\n| a | 1 |\n| b | 2 |\n',
      '#+name: hdr\n| h1 | h2 |\n|----+----|\n| a  |  1 |\n| b  |  2 |\n',
      src('sh', [[:var x=5 y="two words" z='(1 2 3)]], 'echo $x "$y" $z'),
      src('sh', [[:var s="it's" n=007 f=1.50]], 'echo "$s $n $f"'),
      src('sh', ':var t=tbl :results output', 'echo "$t"'),
      src('sh', ':var t=hdr', 'echo "$t"'),
      src('sh', ':var t=hdr :hlines yes :colnames no :results output', 'echo "$t"'),
      src('bash', [[:var l='(1 2 3) :results output]], 'echo "${l[1]}"'),
      src('bash', ':var t=tbl :results output', 'echo "${t[b]}"'),
      src('sh', ':results output :prologue "echo pro" :epilogue "echo epi"', 'echo mid'),
      src('sh', ':results output :cmdline one two', 'echo $1-$2'),
      src('sh', ':results output', 'seq 1 3') .. 'text right after',
      src('sh', ':results append', 'echo more') .. '\n#+RESULTS:\n: old\n',
      src('sh', ':results prepend', 'echo more') .. '\n#+RESULTS:\n: old\n',
      src('sh', ':cache yes', 'echo cached'),
      src('sh', ':noweb yes :results output', 'echo before\n<<frag>>\n  <<frag>> # twice'),
      '#+name: frag\n' .. src('sh', ':eval no', 'echo fragment\necho two'),
    }))
  end)

  it('shell: results written to files', function()
    compare(doc_of({
      src('sh', ':file o1.txt', 'echo A'),
      src('sh', ':file o2.txt :results output', 'echo B'),
      src('sh', ':file o3.txt :results file', 'echo C'),
      src('sh', ':results file :file o4.txt :file-desc Description', 'echo D'),
      src('sh', ':results file :file o5.txt :file-desc', 'echo E'),
      src('sh', ':results output', 'cat o3.txt o4.txt'),
    }))
  end)

  it('python', function()
    if not have('python3') then
      return pending('needs python3')
    end
    compare(doc_of({
      '#+name: nums\n| 1 | 2 |\n| 3 | 4 |\n',
      '#+name: hdr\n| name | n |\n|------+---|\n| x    | 1 |\n| y    | 2 |\n',
      src('python', ':results output', 'print("a b")\nprint([1,2])'),
      src('python', '', 'return 2.0'),
      src('python', '', 'return {"a": 1}'),
      src('python', '', 'return "hello world"'),
      src('python', '', 'return [1, "two", 3.5, None, True, (4, 5)]'),
      src('python', '', 'return [[1, 2], None, [3, "x y"]]'),
      src('python', '', 'x = 1'),
      src('python', ':results value pp', 'return {"a": [1, 2]}'),
      src('python', ':results list', 'return [1, [2, 3], "four"]'),
      src('python', ':results verbatim', 'return [1, 2]'),
      src('python', '', 'return "line one\\nline two"'),
      src('python', ':dir /tmp', 'import os\nreturn os.getcwd()'),
      src('python', ':var a=nums[0,1] b=nums[1,] c=nums[,0] d=nums[-1,-1]', 'return [a, b, c, d]'),
      src('python', ':var t=hdr', 'return [[r[0].upper(), r[1] * 2] for r in t]'),
      src('python', ':var t=hdr :colnames no', 'return t'),
      src('python', ':var t=hdr :hlines yes :colnames no', 'return t'),
      src('python', ':var t=hdr :colnames yes', 'return [[r[0], r[1] + 10] for r in t]'),
      src('python', ':var t=hdr :rownames yes :colnames yes', 'return [[r[0] * 3] for r in t]'),
      src('python', [[:var s="a\"b" m="two words" l='("x" 2)]], 'return [s, m, l]'),
      src('python', ':results output :prologue "print(\'pro\')" :epilogue "print(\'epi\')"', "print('mid')"),
      src('python', ':results latex', 'return "\\\\alpha"'),
      src('python', '', 'return []'),
      src('python', '', 'return ""'),
      src('python', '', 'return 1e21'),
      src('python', '', 'return [1.0, 2.50, -3, 1e-7, 123456789012345678901234567890]'),
      src('python', '', 'if True:\n    y = 3\nreturn y'),
    }))
  end)

  it('calls, references to blocks, :post, header arguments of the file and of entries', function()
    if not have('python3') then
      return pending('needs python3')
    end
    compare(doc_of({
      '#+PROPERTY: header-args:sh :results output',
      '#+name: double\n' .. src('python', ':var n=2', 'return n * 2'),
      src('python', ':var v=double(n=21)', 'return v + 1'),
      src('python', ':var v=double', 'return v + 1'),
      '#+call: double(n=5)\n',
      '#+call: double(7) :results raw\n',
      '#+call: double[:results output](n=1)\n',
      src('sh', '', 'echo from property default\necho two words'),
      '#+header: :var x=3\n#+header: :results output\n' .. src('python', '', 'print(x * 2)'),
      '* Entry\n:PROPERTIES:\n:header-args: :var who="entry"\n:header-args:python: :results output\n:END:\n' .. src('python', '', 'print(who)'),
      '** Child\n:PROPERTIES:\n:header-args: :var who="child"\n:END:\n' .. src('python', '', 'print(who)'),
      src('sh', ':var who="own"', 'echo $who'),
      '* Other\n#+name: wrapit\n' .. src('python', ':var data="x"', 'return "<" + str(data) + ">"'),
      src('sh', ':post wrapit(data=*this*) :results output', 'echo inner'),
      '#+name: text\n#+begin_example\nsome text\n#+end_example\n',
      '#+name: items\n- one\n- two\n',
      src('python', ':var t=text l=items', 'return [t.strip(), len(l)]'),
    }))
  end)

  it('ruby, perl, javascript, lua', function()
    if not have('ruby', 'perl', 'node', 'lua') then
      return pending('needs ruby, perl, node and lua')
    end
    compare(doc_of({
      '#+name: nums\n| 1 | 2 |\n| 3 | 4 |\n',
      src('ruby', '', '[1, "two", [3, 4], nil]'),
      src('ruby', ':results output', 'puts "hello"\nputs [1,2].inspect'),
      src('ruby', ':var x=5 s="str" l=nums', '[x * 2, s.upcase, l.flatten.sum]'),
      src('ruby', '', '"just a string"'),
      src('ruby', '', '3.5'),
      src('perl', ':results output', 'print "hello\\n";'),
      src('perl', ':var x=5 s="a b"', 'return [$x * 2, $s];'),
      src('perl', '', 'return [[1, 2], [3, 4]];'),
      src('perl', ':var t=nums', 'return $t->[1][0];'),
      src('js', '', "return [1, 'two', [3, 4]];"),
      src('js', ':results output', 'console.log("hello");'),
      src('js', ':var x=5 s="str"', 'return s + x;'),
      src('js', '', 'return 42;'),
      src('lua', '', 'return 1 + 2'),
      src('lua', ':results output', 'print("hello")'),
      src('lua', ':var x=5 s="str"', 'return s .. x'),
      src('lua', '', 'return "a", 2'),
      src('lua', '', 'return "text"'),
    }))
  end)

  it('awk, sed, emacs lisp, org', function()
    if not have('awk', 'sed') then
      return pending('needs awk and sed')
    end
    compare(doc_of({
      '#+name: nums\n| 1 | 2 |\n| 3 | 4 |\n',
      src('awk', ':stdin nums', '{ print $1 + $2 }'),
      src('awk', ':stdin nums :var k=10', '{ print $1 * k, $2 }'),
      src('sed', ':in-file /etc/passwd :results output :cmd-line -n', '1s/.*/X/p'),
      src('emacs-lisp', '', '(+ 1 2)'),
      src('emacs-lisp', ':var x=5', '(list x "s" (list 1 2))'),
      src('emacs-lisp', '', '"a string"'),
      src('emacs-lisp', '', "'((1 2) (3 4))"),
      src('emacs-lisp', ':var tbl=nums', '(mapcar (lambda (row) (apply (function +) row)) tbl)'),
      src('org', ':results raw replace', '*bold* text'),
    }))
  end)
end)

describe('babel: evaluation, apart from Emacs', function()
  local function run(blocks)
    local text, ctx = run_doc(doc_of(blocks))
    return vim.split(text, '\n', { plain = true }), ctx
  end

  it('C and C++ are compiled and run', function()
    if not have('gcc', 'g++') then
      return pending('needs gcc and g++')
    end
    local lines = run({
      src('C', '', 'printf("%d %d\\n", 1, 2);\nprintf("%d %d\\n", 3, 4);'),
      src('C', ':var x=5 s="str" f=1.5 :results output', 'printf("%d %s %.1f\\n", x, s, f);'),
      src('C++', ':includes <iostream> :results output', 'std::cout << "cpp" << std::endl;'),
      src('C', ':results output', '#include <stdio.h>\nint main(void) { puts("own main"); return 0; }'),
    })
    local text = table.concat(lines, '\n')
    H.ok(text:find('| 1 | 2 |\n| 3 | 4 |', 1, true), text)
    H.ok(text:find(': 5 str 1.5', 1, true), text)
    H.ok(text:find(': cpp', 1, true), text)
    H.ok(text:find(': own main', 1, true), text)
  end)

  it('a compile error is reported, with what the compiler said', function()
    if not have('gcc') then
      return pending('needs gcc')
    end
    local ok, err = pcall(run, { src('C', '', 'this is not C') })
    H.eq(false, ok)
    H.ok(tostring(err):find('Compilation failed', 1, true), err)
  end)

  it('sqlite: rows make a table, with a header on request', function()
    if not have('sqlite3') then
      return pending('needs sqlite3')
    end
    local lines = run({
      src('sqlite', '', "select 1, 'a';\nselect 2, 'b';"),
      src('sqlite', ':colnames yes', "select 1 as n, 'a' as s;"),
      src('sqlite', ':var v=7', 'select $v + 1;'),
    })
    local text = table.concat(lines, '\n')
    H.ok(text:find('| 1 | a |\n| 2 | b |', 1, true), text)
    H.ok(text:find('| n | s |\n|---+---|\n| 1 | a |', 1, true), text)
    H.ok(text:find(': 8', 1, true), text)
  end)

  it('dot writes its file and links it', function()
    if not have('dot') then
      return pending('needs dot')
    end
    local path = H.tmp_org(src('dot', ':file graph.svg', 'digraph { a -> b }'))
    local text = run_doc(nil, path)
    H.ok(text:find('#+RESULTS:\n[[file:graph.svg]]', 1, true), text)
    local written = vim.fn.fnamemodify(path, ':h') .. '/graph.svg'
    H.eq(1, vim.fn.filereadable(written))
    os.remove(written)
  end)

  it('typst compiles its block into the file and links it', function()
    if not have('typst') then
      return pending('needs typst')
    end
    local path = H.tmp_org(src('typst', ':file formula.svg', '$ a^2 + b^2 = c^2 $'))
    local text = run_doc(nil, path)
    H.ok(text:find('#+RESULTS:\n[[file:formula.svg]]', 1, true), text)
    local written = vim.fn.fnamemodify(path, ':h') .. '/formula.svg'
    H.ok(table.concat(vim.fn.readfile(written), '\n'):find('<svg', 1, true))
    os.remove(written)
  end)

  it('a typst block without :file, or with a file Typst cannot write, says so', function()
    local ok, err = pcall(run, { src('typst', '', '$x$') })
    H.eq(false, ok)
    H.ok(tostring(err):find('needs a :file header argument', 1, true), tostring(err))
    ok, err = pcall(run, { src('typst', ':file out.jpg', '$x$') })
    H.eq(false, ok)
    H.ok(tostring(err):find('ends in .svg, .png or .pdf', 1, true), tostring(err))
  end)

  it('what a program writes to stderr and its exit code are kept for the user', function()
    local _, ctx = run({ src('sh', ':results output', 'echo out; echo oops >&2; exit 3') })
    H.eq({ 'sh exited with code 3', 'oops' }, ctx.errors)
  end)

  it('errors: unknown language, missing reference, bad index, missing program, self reference', function()
    local function message(blocks)
      local ok, err = pcall(run, blocks)
      H.eq(false, ok)
      return tostring(err)
    end
    H.ok(message({ src('cobol', '', 'x') }):find('No way to evaluate `cobol`', 1, true))
    H.ok(message({ src('sh', ':var x=nothing', 'echo') }):find('Reference `nothing` not found', 1, true))
    H.ok(message({ '#+name: t\n| 1 |\n', src('sh', ':var x=t[5,0]', 'echo') }):find('outside the value', 1, true))
    H.ok(message({ '#+call: nothing()\n' }):find('Reference `nothing` not found', 1, true))
    H.ok(message({ '#+name: me\n' .. src('sh', ':var x=me', 'echo') }):find('nest too deeply', 1, true))
    H.ok(message({ '#+name: a\n' .. src('sh', ':noweb yes', '<<a>>') }):find('nest too deeply', 1, true))
    H.ok(message({ src('sh', ':dir /nonexistent-dir-xyz', 'echo') }):find('does not exist', 1, true))
    local saved = Lang.languages.missing
    Lang.register('missing', { command = { 'no-such-program-xyz' } })
    local text = message({ src('missing', '', 'x') })
    Lang.languages.missing = saved
    H.ok(text:find('not installed', 1, true), text)
  end)

  it(':eval no and a declined confirmation run nothing', function()
    local doc = doc_of({ src('sh', ':eval no', 'echo x'), src('sh', '', 'echo y') })
    local path = H.tmp_org(doc)
    local asked = {}
    local ctx = { lines = vim.fn.readfile(path), filename = path, errors = {}, confirm = function(_, lang, body)
      table.insert(asked, lang .. ':' .. body)
      return false
    end }
    local lines, outcomes = Exec.run_all(ctx)
    H.eq(vim.fn.readfile(path), lines)
    H.eq({ 'sh:echo y' }, asked)
    H.ok(outcomes[1].skipped:find('is disabled', 1, true))
    H.ok(outcomes[2].skipped:find('not confirmed', 1, true))
  end)

  it(':cache yes: an unchanged block is not run again, a changed one is', function()
    local counter = vim.fn.tempname()
    local body = ('echo x >> %s; wc -l < %s'):format(counter, counter)
    local path = H.tmp_org(src('sh', ':cache yes :results output', body))
    local ctx = { lines = vim.fn.readfile(path), filename = path, errors = {} }
    local first = Exec.run_all(ctx)
    H.ok(first[5]:match('^#%+RESULTS%[%x+%]:$'), first[5])
    H.eq(': 1', first[6])
    local second, outcomes = Exec.run_all({ lines = first, filename = path, errors = {} })
    H.eq(first, second)
    H.eq(true, outcomes[1].cached)
    local changed = vim.list_slice(first)
    changed[2] = changed[2] .. ' '
    changed[2] = changed[2]:gsub('wc %-l', 'wc  -l')
    local third = Exec.run_all({ lines = changed, filename = path, errors = {} })
    H.eq(': 2', third[6])
    H.ok(third[5] ~= first[5])
    os.remove(counter)
  end)

  it('noweb: named blocks, :noweb-ref, a call, the prefix of the line, and off by default', function()
    local lines = run({
      '#+name: one\n' .. src('sh', ':eval no', 'echo 1'),
      src('sh', ':eval no :noweb-ref parts', 'echo p1'),
      src('sh', ':eval no :noweb-ref parts', 'echo p2'),
      '#+name: val\n' .. src('sh', ':results output', 'echo 42'),
      src('sh', ':noweb yes :results output', '<<one>>\n<<parts>>\n# <<one>>\necho <<val()>> end'),
      src('sh', ':results output', "echo '<<one>>'"),
    })
    local text = table.concat(lines, '\n')
    H.ok(text:find(': 1\n: p1\n: p2\n: 42 end', 1, true), text)
    H.ok(text:find(': <<one>>', 1, true), text)
  end)

  it('a reference into another file, and the library', function()
    local other = H.tmp_org('#+name: remote\n| 7 | 8 |\n\n#+name: triple\n' .. src('sh', ':var n=1 :results output', 'echo $((n * 3))'))
    local lines = run({ src('sh', (':var t=%s:remote[0,1] :results output'):format(other), 'echo $t') })
    H.eq(': 8', lines[6])
    local path = H.tmp_org('#+call: triple(n=4)\n')
    local ctx = { lines = vim.fn.readfile(path), filename = path, errors = {}, library = { vim.fn.readfile(other) } }
    local out = Exec.run_all(ctx)
    H.eq({ '#+call: triple(n=4)', '', '#+RESULTS:', ': 12' }, out)
  end)

  it('a language added by the user: a command, or a function', function()
    local saved = { Lang.languages.cat, Lang.languages.shout }
    Lang.register('cat', { command = { 'cat' }, ext = 'txt' })
    Lang.register('shout', function(_, body)
      return body:upper()
    end)
    local lines = run({ src('cat', ':results output', 'as is'), src('shout', '', 'loud') })
    Lang.languages.cat, Lang.languages.shout = saved[1], saved[2]
    local text = table.concat(lines, '\n')
    H.ok(text:find(': as is', 1, true), text)
    H.ok(text:find(': LOUD', 1, true), text)
  end)

  it('a time limit stops a block', function()
    Lang.timeout = 1
    local ok, err = pcall(run, { src('sh', '', 'sleep 20') })
    Lang.timeout = nil
    H.eq(false, ok)
    H.ok(tostring(err):find('stopped after 1 seconds', 1, true), err)
  end)

  it('blocks of a range only', function()
    local doc = doc_of({ '* A', src('sh', '', 'echo a'), '* B', src('sh', '', 'echo b'), '* C', src('sh', '', 'echo c') })
    local path = H.tmp_org(doc)
    local ctx = { lines = vim.fn.readfile(path), filename = path, errors = {} }
    local lines, outcomes = Exec.run_all(ctx, 6, 10)
    H.eq(1, #outcomes)
    local text = table.concat(lines, '\n')
    H.ok(text:find(': b', 1, true) and not text:find(': a', 1, true) and not text:find(': c', 1, true), text)
  end)
end)

describe('babel: sessions', function()
  local Session = require('orgmode.babel.session')

  local function run(blocks)
    local text, ctx = run_doc(doc_of(blocks))
    return text, ctx
  end

  it('shell: a later block sees what an earlier one set; other sessions and no session do not', function()
    local text = run({
      src('sh', ':session a :results output', 'x=41; cd /tmp'),
      src('sh', ':session a :results output', 'echo $((x + 1)); pwd'),
      src('sh', ':session b :results output', 'echo "[$x]"'),
      src('sh', ':results output', 'echo "[$x]"'),
      src('sh', ':session a', 'echo one two\necho 3 4'),
      src('sh', ':session a :results output', "printf 'no newline'"),
    })
    H.ok(text:find(': 42\n: /tmp', 1, true), text)
    H.eq(2, select(2, text:gsub(': %[%]', '')))
    H.ok(text:find('| one | two |\n|   3 |   4 |', 1, true), text)
    H.ok(text:find(': no newline', 1, true), text)
    H.eq(2, Session.kill_all())
  end)

  it('python: variables stay; the value is that of the last expression', function()
    if not have('python3') then
      return pending('needs python3')
    end
    local text, ctx = run({
      src('python', ':session p :results output', 'total = 40\nprint("set")'),
      src('python', ':session p', 'total += 2\ntotal'),
      src('python', ':session p', '[total, "x"]'),
      src('python', ':session p', 'y = 1'),
      src('python', ':session p :var k=3', 'def f(n):\n    return n * k\n\nf(total)'),
      src('python', ':session p :results output', 'print(undefined_name)'),
      src('python', ':session p', 'total'),
    })
    H.ok(text:find(': set', 1, true), text)
    H.ok(text:find(': 42', 1, true), text)
    H.ok(text:find('| 42 | x |', 1, true), text)
    H.ok(text:find(': None', 1, true), text)
    H.ok(text:find(': 126', 1, true), text)
    -- an error is reported and the session goes on
    H.ok(table.concat(ctx.errors, '\n'):find('NameError', 1, true), vim.inspect(ctx.errors))
    H.eq(1, Session.kill_all())
  end)

  it('a session that takes too long is ended; a language without sessions says so', function()
    Lang.timeout = 1
    local ok, err = pcall(run, { src('sh', ':session slow', 'sleep 20') })
    Lang.timeout = nil
    H.eq(false, ok)
    H.ok(tostring(err):find('stopped after 1 seconds', 1, true), err)
    H.eq(0, Session.kill_all())
    if have('awk') then
      local path = H.tmp_org(src('awk', ':session r', 'BEGIN { print 1 + 1 }'))
      local _, outcomes = Exec.run_all({ lines = vim.fn.readfile(path), filename = path, errors = {} })
      H.eq(true, outcomes[1].no_session)
    end
  end)

  it('ruby: local variables and methods stay; the value is that of the last expression', function()
    if not have('ruby') then
      return pending('needs ruby')
    end
    local text, ctx = run({
      src('ruby', ':session r :results output', 'total = 40\nputs "set"'),
      src('ruby', ':session r', 'total += 2\ntotal'),
      src('ruby', ':session r', '[total, "x"]'),
      src('ruby', ':session r :var k=3', 'def triple(n)\n  n * 3\nend\ntriple(total) + k'),
      src('ruby', ':session r :results output', 'puts undefined_name'),
      src('ruby', ':session r', 'triple(1)'),
      src('ruby', ':session other', 'defined?(total) ? 1 : 0'),
      src('ruby', ':session r :results pp', '{ "a" => total }'),
    })
    H.ok(text:find(': set', 1, true), text)
    H.ok(text:find(': 42', 1, true), text)
    H.ok(text:find('| 42 | x |', 1, true), text)
    H.ok(text:find(': 129', 1, true), text)
    H.ok(text:find(': 3\n', 1, true), text)
    H.ok(text:find(': 0\n', 1, true), text)
    H.ok(text:find('"a"', 1, true) and text:find('42}', 1, true), text)
    H.ok(table.concat(ctx.errors, '\n'):find('NameError', 1, true), vim.inspect(ctx.errors))
    H.eq(2, Session.kill_all())
  end)

  it('js: declarations stay; the value is that of the last expression or of return', function()
    if not have('node') then
      return pending('needs node')
    end
    local text, ctx = run({
      src('js', ':session j :results output', 'var total = 40;\nlet more = 1;\nconsole.log("set");'),
      src('js', ':session j', 'total += 2;\ntotal + more'),
      src('js', ':session j', 'return [total, "x"];'),
      src('js', ':session j :var k=3', 'function triple(n) { return n * 3; }\ntriple(total) + k'),
      src('js', ':session j :results output', 'console.log(undefinedName);'),
      src('js', ':session j', 'triple(1)'),
      src('js', ':session j', 'require("path").basename("/a/b.txt")'),
      src('js', ':session other', 'typeof total'),
    })
    H.ok(text:find(': set', 1, true), text)
    H.ok(text:find(': 43', 1, true), text)
    H.ok(text:find('| 42 | x |', 1, true), text)
    H.ok(text:find(': 129', 1, true), text)
    H.ok(text:find(': 3\n', 1, true), text)
    H.ok(text:find(': b.txt', 1, true), text)
    H.ok(text:find(': undefined', 1, true), text)
    H.ok(table.concat(ctx.errors, '\n'):find('ReferenceError', 1, true), vim.inspect(ctx.errors))
    H.eq(2, Session.kill_all())
  end)

  it('lua: global variables and functions stay, local ones do not', function()
    if not (have('lua') or have('luajit')) then
      return pending('needs lua')
    end
    local text, ctx = run({
      src('lua', ':session l :results output', 'total = 40\nlocal gone = 1\nprint("set")'),
      src('lua', ':session l', 'total = total + 2\nreturn total'),
      src('lua', ':session l', 'return total, "x"'),
      src('lua', ':session l :var k=3', 'function triple(n) return n * 3 end\nreturn triple(total) + k'),
      src('lua', ':session l :results output', 'error("went wrong")'),
      src('lua', ':session l', 'return triple(1)'),
      src('lua', ':session l', 'return gone == nil and "forgotten" or "kept"'),
      src('lua', ':session other', 'return total == nil and "apart" or "shared"'),
    })
    H.ok(text:find(': set', 1, true), text)
    H.ok(text:find(': 42', 1, true), text)
    H.ok(text:find('42, x', 1, true) or text:find('| 42 | x |', 1, true), text)
    H.ok(text:find(': 129', 1, true), text)
    H.ok(text:find(': 3\n', 1, true), text)
    H.ok(text:find(': forgotten', 1, true), text)
    H.ok(text:find(': apart', 1, true), text)
    H.ok(table.concat(ctx.errors, '\n'):find('went wrong', 1, true), vim.inspect(ctx.errors))
    H.eq(2, Session.kill_all())
  end)

  it('a session gives the same result as a block run on its own', function()
    for _, case in ipairs({
      { 'ruby', 'ruby', '[[1, 2], [3, 4]]' },
      { 'ruby', 'ruby', '"text"' },
      { 'ruby', 'ruby', 'nil' },
      { 'lua', 'lua', 'return 1, "two"' },
      { 'lua', 'lua', 'return "text"' },
      { 'lua', 'lua', 'return 1.5' },
      { 'js', 'node', 'return [[1, 2], [3, 4]];' },
      { 'js', 'node', 'return "text";' },
      { 'js', 'node', 'return 7;' },
    }) do
      if have(case[2]) then
        local alone = run({ src(case[1], '', case[3]) })
        local shared = run({ src(case[1], ':session same', case[3]) })
        H.eq(alone:match('#%+RESULTS:.*$'), shared:match('#%+RESULTS:.*$'))
      end
    end
    Session.kill_all()
  end)
end)

describe('babel: in a buffer', function()
  local answers
  local saved_confirm = Babel._confirm

  local function open(doc, row)
    vim.cmd('silent! %bwipeout!')
    local path = H.tmp_org(doc)
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    vim.api.nvim_win_set_cursor(0, { row or 1, 0 })
    answers = {}
    Babel._confirm = function(question, many)
      table.insert(answers, question .. (many and ' [many]' or ''))
      return 'yes'
    end
    return path
  end
  local function buffer()
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
  end
  local function done()
    Babel._confirm = saved_confirm
    vim.cmd('silent! %bwipeout!')
  end

  it('the block at the cursor is evaluated after a question; the cursor stays', function()
    open(src('sh', ':results output', 'echo hi') .. '\ntext\n', 2)
    H.eq(true, Babel.execute())
    H.eq({ '#+begin_src sh :results output', 'echo hi', '#+end_src', '', '#+RESULTS:', ': hi', '', 'text' }, buffer())
    H.eq({ 'Evaluate this sh code block?' }, answers)
    H.eq(2, vim.api.nvim_win_get_cursor(0)[1])
    -- again, from the result: it is replaced, not added to
    vim.api.nvim_win_set_cursor(0, { 6, 0 })
    Babel.execute()
    H.eq(8, #buffer())
    -- one undo step takes the result away
    vim.cmd('silent undo')
    H.eq(5, #buffer())
    done()
  end)

  it('declined: nothing changes', function()
    open(src('sh', '', 'echo hi'), 1)
    Babel._confirm = function()
      return 'no'
    end
    local before = buffer()
    Babel.execute()
    H.eq(before, buffer())
    done()
  end)

  it('no question when configured so, or when a function says so', function()
    open(src('sh', '', 'echo hi') .. '\n' .. src('python', ':results output', 'print(1)'), 1)
    local saved = config.org_confirm_babel_evaluate
    config.org_confirm_babel_evaluate = false
    Babel.execute()
    H.eq({}, answers)
    config.org_confirm_babel_evaluate = function(lang)
      return lang ~= 'sh'
    end
    Babel.execute()
    H.eq({}, answers)
    if have('python3') then
      vim.api.nvim_win_set_cursor(0, { 9, 0 })
      Babel.execute()
      H.eq({ 'Evaluate this python code block?' }, answers)
    end
    config.org_confirm_babel_evaluate = saved
    done()
  end)

  it('the key for the thing at the cursor evaluates on the block, a call and a result', function()
    open('#+name: two\n' .. src('sh', ':results output', 'echo 2') .. '\n#+call: two()\n', 2)
    local org = require('orgmode')
    org.action('org_mappings.toggle_checkbox')
    H.eq(': 2', buffer()[7])
    vim.api.nvim_win_set_cursor(0, { 9, 0 })
    org.action('org_mappings.toggle_checkbox')
    H.eq({ '#+call: two()', '', '#+RESULTS:', ': 2' }, vim.list_slice(buffer(), 9, 12))
    H.eq({ 'Evaluate this sh code block (two)?', 'Evaluate this sh code block (two)?' }, answers)
    done()
  end)

  it('every block of the buffer; "all" stops the questions', function()
    open(doc_of({ src('sh', '', 'echo a'), src('sh', '', 'echo b'), src('sh', '', 'echo c') }), 1)
    Babel._confirm = function(question, many)
      table.insert(answers, question .. (many and ' [many]' or ''))
      return #answers == 2 and 'all' or 'yes'
    end
    Babel.execute_buffer()
    local text = table.concat(buffer(), '\n')
    H.ok(text:find(': a', 1, true) and text:find(': b', 1, true) and text:find(': c', 1, true), text)
    H.eq({ 'Evaluate this sh code block? [many]', 'Evaluate this sh code block? [many]' }, answers)
    done()
  end)

  it('the blocks of the entry at the cursor only', function()
    open(doc_of({ '* A', src('sh', '', 'echo a'), '* B', src('sh', '', 'echo b'), '** B1', src('sh', '', 'echo b1'), '* C', src('sh', '', 'echo c') }), 7)
    Babel.execute_subtree()
    local text = table.concat(buffer(), '\n')
    H.ok(text:find(': b\n', 1, true) and text:find(': b1', 1, true), text)
    H.ok(not text:find(': a', 1, true) and not text:find(': c', 1, true), text)
    done()
  end)

  it('an error in a later block keeps the results of the earlier ones', function()
    open(doc_of({ src('sh', '', 'echo a'), src('sh', ':var x=missing', 'echo b') }), 1)
    Babel.execute_buffer()
    local text = table.concat(buffer(), '\n')
    H.ok(text:find(': a', 1, true), text)
    done()
  end)

  it('a result is removed; all results are removed', function()
    local doc = doc_of({ src('sh', '', 'echo a') .. '\n#+RESULTS:\n: a\n', src('sh', '', 'echo b') .. '\n#+RESULTS:\n: b\n', 'end' })
    open(doc, 2)
    Babel.remove_result()
    H.eq({ '#+begin_src sh', 'echo a', '#+end_src', '', '#+begin_src sh' }, vim.list_slice(buffer(), 1, 5))
    Babel.remove_all_results()
    H.eq({ '#+begin_src sh', 'echo a', '#+end_src', '', '#+begin_src sh', 'echo b', '#+end_src', '', 'end' }, buffer())
    done()
  end)

  it('silent results are shown, not written', function()
    open(src('sh', ':results silent', 'echo quiet'), 1)
    local before = buffer()
    local messages = {}
    local notify = vim.notify
    vim.notify = function(message)
      table.insert(messages, message)
    end
    Babel.execute()
    vim.notify = notify
    H.eq(before, buffer())
    H.eq({ '[orgplus] Result: quiet' }, messages)
    done()
  end)

  it('stderr of the program is shown', function()
    open(src('sh', ':results output', 'echo out; echo oops >&2'), 1)
    local messages = {}
    local notify = vim.notify
    vim.notify = function(message)
      table.insert(messages, message)
    end
    Babel.execute()
    vim.notify = notify
    H.eq(': out', buffer()[6])
    H.eq({ '[orgplus] oops' }, messages)
    done()
  end)

  it('inline code: the result follows it, and replaces an older one', function()
    open('Total: src_sh[:results output]{echo 42} items, call_two() more.\n\n#+name: two\n' .. src('sh', ':results output', 'echo 2'), 1)
    vim.api.nvim_win_set_cursor(0, { 1, 10 })
    H.eq(true, Babel.execute())
    H.eq('Total: src_sh[:results output]{echo 42} {{{results(=42=)}}} items, call_two() more.', buffer()[1])
    Babel.execute()
    H.eq('Total: src_sh[:results output]{echo 42} {{{results(=42=)}}} items, call_two() more.', buffer()[1])
    local col = buffer()[1]:find('call_two', 1, true)
    vim.api.nvim_win_set_cursor(0, { 1, col + 2 })
    Babel.execute()
    H.eq('Total: src_sh[:results output]{echo 42} {{{results(=42=)}}} items, call_two() {{{results(=2=)}}} more.', buffer()[1])
    -- elsewhere on the line there is nothing to evaluate
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    H.eq(false, Babel.execute())
    done()
  end)

  it('inline code is found by the cursor', function()
    local line = 'a src_python{1 + {2}} b src_sh[:x y]{echo} c call_f[:a b](x=1)[:c d] e'
    H.eq(nil, Babel._inline_at(line, 0))
    H.eq({ 'python', '1 + {2}' }, { Babel._inline_at(line, 5).lang, Babel._inline_at(line, 5).body })
    H.eq({ 'sh', ':x y', 'echo' }, { Babel._inline_at(line, 30).lang, Babel._inline_at(line, 30).header, Babel._inline_at(line, 30).body })
    H.eq('f[:a b](x=1)[:c d]', Babel._inline_at(line, 50).call)
  end)

  it('moving between blocks, to a result', function()
    open(doc_of({ 'text', src('sh', '', 'echo a') .. '\n#+RESULTS:\n: a\n', '#+name: second\n' .. src('sh', '', 'echo b') }), 1)
    Babel.goto_block(1)
    H.eq(2, vim.api.nvim_win_get_cursor(0)[1])
    Babel.goto_result()
    H.eq(6, vim.api.nvim_win_get_cursor(0)[1])
    Babel.goto_block(1)
    H.eq(10, vim.api.nvim_win_get_cursor(0)[1])
    Babel.goto_block(1)
    H.eq(10, vim.api.nvim_win_get_cursor(0)[1])
    Babel.goto_block(-1)
    H.eq(2, vim.api.nvim_win_get_cursor(0)[1])
    done()
  end)

  it('the block as it would run is shown with its variables', function()
    open(doc_of({ '#+name: part\n' .. src('sh', '', 'echo part'), src('sh', ':noweb yes :var x=5', 'echo top\n<<part>>') }), 7)
    Babel.expand()
    H.eq({ '# variable: x = 5', 'echo top', 'echo part' }, buffer())
    H.eq('nofile', vim.bo.buftype)
    done()
  end)

  it('a library file: its named blocks can be called from any file', function()
    local library = H.tmp_org('#+name: lib_add\n' .. src('sh', ':var a=1 b=2 :results output', 'echo $((a + b))'))
    H.eq(1, Babel.ingest(library))
    open('#+call: lib_add(a=4, b=5)\n', 1)
    Babel.execute()
    H.eq({ '#+call: lib_add(a=4, b=5)', '', '#+RESULTS:', ': 9' }, buffer())
    Babel.library = {}
    H.eq(nil, Babel.ingest('/nonexistent/library.org'))
    done()
  end)

  it('the keys', function()
    local defaults = require('orgmode.config.defaults').mappings.org
    H.eq('<prefix>be', defaults.org_babel_execute)
    H.eq('<prefix>bb', defaults.org_babel_execute_buffer)
    H.eq('<prefix>bs', defaults.org_babel_execute_subtree)
    H.eq('<prefix>bk', defaults.org_babel_remove_result)
    H.eq('<prefix>bK', defaults.org_babel_remove_all_results)
    H.eq(true, require('orgmode.config.defaults').org_confirm_babel_evaluate)
  end)
end)
