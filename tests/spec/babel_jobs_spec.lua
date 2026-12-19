local H = require('tests.helpers')
local Babel = require('orgmode.babel')
local Async = require('orgmode.babel.async')
local Session = require('orgmode.babel.session')
local config = require('orgmode.config')
local Exec = require('orgmode.babel.exec')

local function has(text, part)
  H.ok(text:find(part, 1, true), ('Missing %s in %s'):format(part, text))
end

local function src(header, body)
  return '#+begin_src ' .. header .. '\n' .. body .. '\n#+end_src'
end

local function run(...)
  local ctx = { lines = vim.split(table.concat({ ... }, '\n\n'), '\n'), errors = {} }
  local lines = Exec.run_all(ctx)
  H.eq({}, ctx.errors)
  return table.concat(lines, '\n')
end

describe('Babel sessions', function()
  it('SQLite preserves transactions and temporary tables across queries with different headers', function()
    if vim.fn.executable('sqlite3') ~= 1 then
      return pending('needs sqlite3')
    end
    local sql = 'sqlite :session db'
    local text = run(
      src(sql, 'create temp table t(n); insert into t values(41); begin;'),
      src(sql, 'update t set n = n+1;'),
      src(sql .. ' :colnames yes', 'select n from t;'),
      src(sql, 'rollback; select n from t'),
      src(sql .. '2', "select count(*) from sqlite_temp_master where name='t';")
    )
    has(text, '| 42 |')
    has(text, ': 41')
    has(text, ': 0')
    H.eq(2, Session.kill_all())
  end)

  it('Perl keeps package variables and subs across output and value blocks', function()
    if vim.fn.executable('perl') ~= 1 then
      return pending('needs perl')
    end
    local perl = 'perl :session pkg'
    local text = run(
      src(perl .. ' :results output', '$n = 40; sub answer { $n + 2 }'),
      src(perl, 'answer()'),
      src(perl .. ' :results output', 'print "still $n";'),
      src(perl .. '2', 'defined($n) ? 1 : 0')
    )
    has(text, ': 42')
    has(text, ': still 40')
    has(text, ': 0')
    Session.kill_all()
  end)

  it('immediately restarting a named session survives the old exit callback', function()
    local sh = 'sh :session restart'
    run(src(sh, 'x=old'))
    Session.kill_all()
    has(run(src(sh, 'x=new'), src(sh, 'echo "$x"')), ': new')
    Session.kill_all()
  end)
end)

local function buffer(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
end

local function wait(buf)
  H.ok(
    vim.wait(4000, function()
      return not Async.running(buf)
    end, 10),
    'Babel job still running'
  )
end

local function editor(text, fn)
  local confirm, timeout, notify = Babel._confirm, config.org_babel_timeout, vim.notify
  local messages = {}
  vim.notify = function(message)
    table.insert(messages, message)
  end
  Babel._confirm = function()
    return 'yes'
  end
  vim.cmd('enew!')
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(text, '\n'))
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  local ok, err = pcall(fn, buf, function()
    return table.concat(messages, '\n')
  end)
  Async.cancel(buf)
  wait(buf)
  Session.kill_all()
  vim.cmd('silent! %bwipeout!')
  Babel._confirm, config.org_babel_timeout, vim.notify = confirm, timeout, notify
  if not ok then
    error(err, 0)
  end
end

describe('background Babel commands', function()
  local slow = src('sh :async yes :results output', 'sleep 0.12; echo first')
  it('returns immediately, follows a moved block and writes to the original buffer only', function()
    editor(slow, function(buf)
      H.ok(Babel.execute())
      H.ok(Async.running(buf))
      vim.api.nvim_buf_set_lines(buf, 0, 0, false, { 'inserted' })
      vim.cmd('hide enew')
      wait(buf)
      has(buffer(buf), 'inserted\n#+begin_src')
      has(buffer(buf), ': first')
      H.eq('', buffer(0))
    end)
  end)

  it('leaves edits to the body, inherited headers and stored result alone', function()
    for _, index in ipairs({ 0, 2, 6 }) do
      editor('#+PROPERTY: header-args :cache no\n' .. slow .. '\n\n#+RESULTS:\n: old', function(buf, messages)
        vim.api.nvim_win_set_cursor(0, { 2, 0 })
        Babel.execute()
        vim.api.nvim_buf_set_lines(buf, index, index + 1, false, { ': edited' })
        local edited = buffer(buf)
        wait(buf)
        H.eq(edited, buffer(buf))
        has(messages(), 'discarded')
      end)
    end
  end)

  it('two overlapping blocks can finish out of order', function()
    editor(slow .. '\n\n' .. src('sh', 'echo second'), function(buf)
      Babel.execute()
      vim.api.nvim_win_set_cursor(0, { 5, 0 })
      Babel.execute(true)
      wait(buf)
      has(buffer(buf), ': first')
      has(buffer(buf), ': second')
    end)
  end)

  it('waits for named dependencies and post-processing in the background', function()
    local doc = src('sh :var n=integer() :post add(x=*this*) :async yes', 'echo "$n"')
      .. '\n#+name: integer\n'
      .. src('sh', 'echo 40')
      .. '\n#+name: add\n'
      .. src('sh :var x=0', 'echo $((x+2))')
    editor(doc, function(buf)
      Babel.execute()
      H.ok(Async.running(buf))
      wait(buf)
      has(buffer(buf), ': 42')
    end)
  end)

  it('runs inline expressions asynchronously', function()
    editor('src_sh[:async yes]{echo hello} {{{results(=old=)}}}', function(buf)
      Babel.execute()
      wait(buf)
      has(buffer(buf), '{{{results(=hello=)}}}')
    end)
  end)

  it('cancels an active process or session without replacing earlier results', function()
    for _, args in ipairs({ '', ' :session abort' }) do
      local text = src('sh :async yes' .. args, 'sleep 15') .. '\n\n#+RESULTS:\n: saved'
      editor(text, function(buf, messages)
        Babel.execute()
        H.eq(1, Babel.cancel())
        wait(buf)
        H.eq(text, buffer(buf))
        has(messages(), 'cancelled')
        H.eq(0, Session.kill_all())
      end)
    end
  end)

  it('times out in the background and leaves previous results intact', function()
    local text = src('sh :async yes', 'sleep 15') .. '\n\n#+RESULTS:\n: saved'
    editor(text, function(buf, messages)
      config.org_babel_timeout = 0.1
      Babel.execute()
      wait(buf)
      H.eq(text, buffer(buf))
      has(messages(), 'stopped after')
    end)
  end)

  it('rejects overlapping use of a session without losing the first reply', function()
    editor(src('sh :session test :async yes', 'sleep 0.1; echo ok'), function(buf, messages)
      Babel.execute()
      Babel.execute()
      wait(buf)
      has(messages(), 'busy')
      has(buffer(buf), ': ok')
    end)
  end)

  it('uses document order for a background buffer command', function()
    editor(
      '#+PROPERTY: header-args :async yes :session seq\n'
        .. src('sh', 'sleep 0.1; n=41')
        .. '\n'
        .. src('sh', 'echo $((n+1))'),
      function(buf)
        Babel.execute_buffer()
        H.ok(Async.running(buf))
        wait(buf)
        has(buffer(buf), ': 42')
      end
    )
  end)

  it('cancels on buffer deletion', function()
    editor(slow, function(buf)
      Babel.execute()
      vim.api.nvim_buf_delete(buf, { force = true })
      wait(buf)
      H.eq('', buffer(0))
    end)
  end)
end)

-- Exercise command construction and real interpreters in a local POSIX
-- shell. No network access or user SSH configuration is involved.
local function with_ssh(fn)
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, 'p')
  H.write(
    tmp .. '/ssh',
    [[#!/bin/sh
[ "$1 $2 $3 $4 $5" = "-T -o BatchMode=yes -- tester@lab" ] || exit 97
[ "$#" = 6 ] || exit 98
exec sh -c "$6"
]]
  )
  vim.fn.setfperm(tmp .. '/ssh', 'rwx------')
  local path = vim.env.PATH
  vim.env.PATH = tmp .. ':' .. path
  local ok, err = pcall(fn, tmp)
  Session.kill_all()
  vim.env.PATH = path
  vim.fn.delete(tmp, 'rf')
  if not ok then
    error(err, 0)
  end
end

describe('Babel SSH working directories', function()
  it('quotes spaces, apostrophes and shell metacharacters and creates directories remotely', function()
    with_ssh(function(tmp)
      local dir = tmp .. "/one's $(echo danger); two"
      local text = run(src('sh :results output :mkdirp yes :dir "/ssh:tester@lab:' .. dir .. '"', 'pwd'))
      H.eq(1, vim.fn.isdirectory(dir))
      has(text, ': ' .. dir)
    end)
  end)

  it('transports temporary value files, scripts and variables across SSH', function()
    with_ssh(function(tmp)
      local args = ' :dir tester@lab:' .. tmp
      has(run(src('python' .. args .. ' :var n=41', 'print("noise")\nreturn n + 1')), ': 42')
      has(run(src('python' .. args .. ' :results output', 'print("hello")')), ': hello')
      has(run(src('sh' .. args .. ' :cmdline abc', 'echo "$1"')), ': abc')
      if vim.fn.executable('node') == 1 then
        has(run(src('js' .. args, 'return 21 * 2;')), ': 42')
      end
      if vim.fn.executable('awk') == 1 then
        H.write(tmp .. '/in.txt', '41\n')
        has(run(src('awk' .. args .. ' :in-file in.txt', '{print $1+1}')), ': 42')
      end
    end)
  end)

  it('keeps shell sessions separate by host and directory', function()
    with_ssh(function(tmp)
      local args = 'sh :session x :dir tester@lab:' .. tmp
      local text = run(
        src(args, 'n=41'),
        src('sh :session x', 'echo "local[$n]"'),
        src(args .. '/other :mkdirp yes', 'echo "other[$n]"'),
        src(args, 'echo $((n+1))')
      )
      has(text, ': local[]')
      has(text, ': other[]')
      has(text, ': 42')
    end)
  end)

  it('never falls back to local execution for invalid, unsupported or unreachable destinations', function()
    with_ssh(function(tmp)
      for _, header in ipairs({
        'sh :dir /ssh:-oProxyCommand:/tmp',
        'sh :dir /sudo:me@server:/tmp',
        'sh :dir user@host:relative',
        'sh :dir ssh://host/tmp',
        'sh :dir bad;host:/tmp',
        'sh :dir tester@lab:' .. tmp .. '/missing',
        'sh :dir tester@lab:/tmp :file x',
        'python :session p :dir tester@lab:/tmp',
        'C :dir tester@lab:/tmp',
      }) do
        local ok = pcall(run, src(header, 'echo unexpected'))
        H.eq(false, ok, header)
      end
    end)
  end)

  it('shows the destination before a background remote job and respects refusal', function()
    with_ssh(function(tmp)
      local text = src('sh :async yes :dir tester@lab:' .. tmp, 'echo ok')
      editor(text, function(buf)
        local asked
        Babel._confirm = function(question)
          asked = question
          return 'no'
        end
        Babel.execute()
        has(asked, 'tester@lab:' .. tmp)
        H.eq(text, buffer(buf))
        Babel._confirm = function()
          return 'yes'
        end
        Babel.execute()
        wait(buf)
        has(buffer(buf), ': ok')
      end)
    end)
  end)
end)

describe('background execution edge cases', function()
  it('reuses value wrappers and session driver state in the background', function()
    if vim.fn.executable('python3') ~= 1 then
      return pending('needs python3')
    end
    editor(src('python :session py :async yes', 'n = 40\nn + 2'), function(buf)
      Babel.execute()
      wait(buf)
      has(buffer(buf), ': 42')
      vim.api.nvim_buf_set_lines(buf, 1, 3, false, { 'n + 3' })
      Babel.execute()
      wait(buf)
      has(buffer(buf), ': 43')
    end)
  end)

  it('handles a call header and retained results on process failure', function()
    local doc = '#+call: fail() :async yes\n\n#+RESULTS:\n: previous\n\n#+name: fail\n' .. src('sh', 'exit 5')
    editor(doc, function(buf, messages)
      Babel.execute()
      H.ok(Async.running(buf))
      wait(buf)
      H.eq(doc, buffer(buf))
      has(messages(), 'exited with code 5')
    end)
  end)

  it('stops a background buffer pass when the snapshot changes', function()
    local doc = src('sh :async yes', 'sleep 0.1; echo one') .. '\n' .. src('sh', 'echo two')
    editor(doc, function(buf, messages)
      local count = 0
      Babel._confirm = function()
        count = count + 1
        return 'yes'
      end
      Babel.execute_buffer()
      vim.api.nvim_buf_set_lines(buf, 0, 0, false, { 'new' })
      wait(buf)
      H.eq('new\n' .. doc, buffer(buf))
      H.eq(1, count)
      has(messages(), 'discarded')
    end)
  end)

  it('honors an explicit async no and avoids prompting for a cache hit', function()
    editor('#+PROPERTY: header-args :async yes\n' .. src('sh :cache yes :async no', 'echo cached'), function(buf)
      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      Babel.execute()
      H.eq(false, Async.running(buf))
      has(buffer(buf), ': cached')
      local asked = false
      Babel._confirm = function()
        asked = true
        return 'no'
      end
      Babel.execute(true)
      H.eq(false, asked)
      H.eq(false, Async.running(buf))
    end)
  end)

  it('does not silently switch databases in a SQLite session', function()
    if vim.fn.executable('sqlite3') ~= 1 then
      return pending('needs sqlite3')
    end
    run(src('sqlite :session check', 'select 1;'))
    local ok, err = pcall(run, src('sqlite :session check :db ' .. vim.fn.tempname(), 'select 2;'))
    Session.kill_all()
    H.eq(false, ok)
    has(err, 'Cannot change :db')
  end)
end)
