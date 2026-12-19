-- Sessions (`:session name`): blocks that share one running process, so a
-- later block sees the variables of an earlier one. A session lives until it is
-- ended or Neovim exits.
local Async = require('orgmode.babel.async')
local M = {}

---@type table<string, { job: integer, buffer: string, errors: string[], dead: boolean, busy: boolean, db?: string }>
M.sessions = {}

local counter = 0

local function marker()
  counter = counter + 1
  return ('org_babel_eoe_%d_%d'):format(vim.fn.getpid(), counter)
end

---@param key string language and name of the session
---@param cmd string[]
---@param dir? string
local function start(key, cmd, dir)
  local session = { buffer = '', errors = {}, dead = false, busy = false }
  local ok, job = pcall(vim.fn.jobstart, cmd, {
    cwd = dir,
    on_stdout = function(_, data)
      session.buffer = session.buffer .. table.concat(data, '\n')
    end,
    on_stderr = function(_, data)
      local text = table.concat(data, '\n')
      if text ~= '' then
        table.insert(session.errors, text)
      end
    end,
    on_exit = function()
      session.dead = true
      if M.sessions[key] == session then
        M.sessions[key] = nil
      end
    end,
  })
  if not ok or job <= 0 then
    error(('Could not start `%s` for the session'):format(cmd[1]), 0)
  end
  session.job = job
  M.sessions[key] = session
  return session
end

---Send text to a session and return what it printed up to the marker.
---@param key string
---@param cmd string[] how to start the process when the session is new
---@param text string must make the process print "\n" .. mark .. "\n" at the end
---@param mark string
---@param opts OrgBabelRun
---@return string
function M.eval(key, cmd, text, mark, opts)
  Async.check()
  local sqlite = key:match('^sqlite:')
  if opts.remote then
    cmd = require('orgmode.babel.remote').session(opts.remote, cmd)
    key = 'ssh:' .. opts.remote.host .. ':' .. opts.remote.path .. ':' .. key
  end
  local session = M.sessions[key]
  if session and session.busy then
    error(('Session %s is busy'):format(key), 0)
  end
  if session and sqlite and session.db ~= opts.params.values[':db'] then
    error('Cannot change :db in a running SQLite session', 0)
  end
  if not session or session.dead then
    if vim.fn.executable(cmd[1]) ~= 1 then
      error(('`%s` is not installed or not on the PATH'):format(cmd[1]), 0)
    end
    session = start(key, cmd, opts.dir)
    if sqlite then session.db = opts.params.values[':db'] end
  end
  session.buffer = ''
  session.errors = {}
  if vim.fn.chansend(session.job, text) == 0 then
    M.kill(key)
    error('The session closed before the block could run', 0)
  end
  session.busy = true
  local ending = '\n' .. mark .. '\n'
  local found
  local function stop()
    if M.sessions[key] == session then M.kill(key) end
  end
  local done = Async.wait(opts.timeout and math.ceil(opts.timeout * 1000) or 2 ^ 30, function()
    found = session.buffer:find(ending, 1, true)
    return found ~= nil or session.dead
  end, stop)
  -- stderr may arrive a moment after the marker
  Async.wait(20, function()
    return session.dead
  end, stop)
  session.busy = false
  if not found then
    local name = key:gsub('^[^:]*:', '')
    if session.dead and #session.errors > 0 then
      error(vim.trim(table.concat(session.errors)), 0)
    end
    if session.dead then
      error(('The session `%s` ended while the block ran'):format(name), 0)
    end
    if not done then
      stop()
      error(('The block was stopped after %s seconds; the session `%s` is ended'):format(opts.timeout or 0, name), 0)
    end
  end
  local errors = vim.trim(table.concat(session.errors, '\n'))
  if errors ~= '' then
    if opts.strict then error(errors, 0) end
    table.insert(opts.errors, errors)
  end
  return session.buffer:sub(1, found - 1)
end

function M.kill(key)
  local session = M.sessions[key]
  if session then
    session.dead = true
    pcall(vim.fn.jobstop, session.job)
    M.sessions[key] = nil
  end
end

---End every session. Returns how many there were.
function M.kill_all()
  local count = 0
  for key in pairs(M.sessions) do
    M.kill(key)
    count = count + 1
  end
  return count
end

M.marker = marker

-- Package variables and subroutines persist across evals. The value wrapper
-- temporarily selects its result file as the default Perl output handle.
M.perl_driver = [==[
$| = 1;
my $source = '';
while (my $line = <STDIN>) {
    if ($line =~ /^#org-end (\S+)/) {
        my $mark = $1;
        eval $source;
        my $error = $@;
        select STDOUT;
        print STDERR $error if $error;
        print "\n$mark\n";
        $source = '';
    } else {
        $source .= $line;
    }
}
]==]

---The loop a Python session runs: read code up to a marker line, run it in
---one namespace, print the marker. With a first line `#org-value FILE PARAMS`
---the value of the last expression is written to FILE as Emacs writes it.
M.python_driver = [==[
import sys, ast, traceback
__org_ns = {'__name__': '__main__'}
%s
__org_ns['__org_babel_python_format_value'] = __org_babel_python_format_value
while True:
    __org_lines = []
    __org_mark = None
    for __org_line in sys.stdin:
        if __org_line.startswith('#org-end '):
            __org_mark = __org_line.split()[1]
            break
        __org_lines.append(__org_line)
    if __org_mark is None:
        break
    __org_src = ''.join(__org_lines)
    try:
        __org_value = None
        if __org_lines and __org_lines[0].startswith('#org-value '):
            __org_file, __org_params = __org_lines[0].rstrip('\n').split(' ', 2)[1:]
            __org_tree = ast.parse(__org_src)
            __org_last = __org_tree.body[-1] if __org_tree.body else None
            if isinstance(__org_last, ast.Expr):
                __org_tree.body.pop()
                exec(compile(__org_tree, '<org>', 'exec'), __org_ns)
                __org_value = eval(compile(ast.Expression(__org_last.value), '<org>', 'eval'), __org_ns)
            else:
                exec(compile(__org_tree, '<org>', 'exec'), __org_ns)
            __org_babel_python_format_value(__org_value, __org_file, __org_params.split(','))
        else:
            exec(compile(__org_src, '<org>', 'exec'), __org_ns)
    except BaseException:
        traceback.print_exc()
    sys.stdout.write('\n' + __org_mark + '\n')
    sys.stdout.flush()
    sys.stderr.flush()
]==]

---The loop a Ruby session runs. Code is evaluated at the top level, so its
---local variables are there for the next block. With a first line
---`#org-value FILE [pp]` the value of the code is written to FILE.
M.ruby_driver = [==[
$stdout.sync = true
def __org_loop
  loop do
    lines = []
    mark = nil
    while (line = $stdin.gets)
      if line.start_with?('#org-end ')
        mark = line.split[1]
        break
      end
      lines << line
    end
    break if mark.nil?
    begin
      if lines[0] && lines[0].start_with?('#org-value ')
        _, file, how = lines[0].chomp.split(' ', 3)
        value = eval(lines[1..-1].join, TOPLEVEL_BINDING, '(org)')
        File.open(file, 'w') do |f|
          if how == 'pp'
            require 'pp'
            PP.pp(value, f)
          else
            f.write((value.class == String) ? value : value.inspect)
          end
        end
      else
        eval(lines.join, TOPLEVEL_BINDING, '(org)')
      end
    rescue Exception => e
      $stderr.puts("#{e.class}: #{e.message}")
    end
    $stdout.write("\n#{mark}\n")
    $stdout.flush
    $stderr.flush
  end
end
__org_loop
]==]

---The loop a JavaScript session runs (node). Code runs in the global
---context, so what it declares is there for the next block. With a first
---line `#org-value FILE` the value of the last expression is written to
---FILE; code that uses `return` is run as the body of a function.
M.js_driver = [==[
const __org_vm = require('vm'), __org_util = require('util'), __org_fs = require('fs');
global.require = require;
let __org_lines = [];
require('readline').createInterface({ input: process.stdin, terminal: false }).on('line', (line) => {
  if (!line.startsWith('#org-end ')) {
    __org_lines.push(line);
    return;
  }
  const mark = line.split(' ')[1];
  const lines = __org_lines;
  __org_lines = [];
  try {
    if (lines.length && lines[0].startsWith('#org-value ')) {
      const file = lines[0].split(' ')[1];
      const source = lines.slice(1).join('\n');
      let value;
      try {
        value = __org_vm.runInThisContext(source, { filename: 'org' });
      } catch (error) {
        if (!(error instanceof SyntaxError) || !/return/.test(String(error.message))) throw error;
        value = __org_vm.runInThisContext('(function(){' + source + '\n}())', { filename: 'org' });
      }
      __org_fs.writeFileSync(file, __org_util.inspect(value));
    } else {
      __org_vm.runInThisContext(lines.join('\n'), { filename: 'org' });
    }
  } catch (error) {
    process.stderr.write(String((error && error.stack) || error) + '\n');
  }
  process.stdout.write('\n' + mark + '\n');
});
]==]

---The loop a Lua session runs. Each block is a chunk of its own: global
---variables and functions are there for the next block, `local` ones are
---not.
M.lua_driver = [==[
io.stdout:setvbuf('no')
while true do
  local lines, mark = {}, nil
  while true do
    local line = io.read('*l')
    if not line then
      break
    end
    mark = line:match('^#org%-end (%S+)')
    if mark then
      break
    end
    lines[#lines + 1] = line
  end
  if not mark then
    break
  end
  local chunk, problem = (loadstring or load)(table.concat(lines, '\n'), '=org')
  if chunk then
    local ok, raised = pcall(chunk)
    if not ok then
      io.stderr:write(tostring(raised), '\n')
    end
  else
    io.stderr:write(tostring(problem), '\n')
  end
  io.stdout:write('\n', mark, '\n')
  io.stdout:flush()
  io.stderr:flush()
end
]==]

return M
