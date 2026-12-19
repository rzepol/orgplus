-- Running source blocks: one small definition per language, following the
-- ob-*.el file of each. A definition gets the expanded body and the values
-- of the variables and returns what the block evaluates to.
local Value = require('orgmode.babel.value')
local wrappers = require('orgmode.babel.wrappers')
local Session = require('orgmode.babel.session')

local Async = require('orgmode.babel.async')
local Remote = require('orgmode.babel.remote')
local M = {}

---Seconds a block may run. nil: no limit.
M.timeout = nil

---Fill the `%s` of a wrapper copied from Emacs.
local function fill(template, ...)
  local args = { ... }
  local index = 0
  return (template:gsub('%%([s%%])', function(c)
    if c == '%' then
      return '%'
    end
    index = index + 1
    return tostring(args[index])
  end))
end
M.fill = fill

---@class OrgBabelRun
---@field params OrgBabelParams
---@field vars { name: string, value: any }[]
---@field dir? string
---@field errors string[] what the programs wrote to stderr
---@field lang string
---@field files string[]
---@field remote? table
---@field session? string
---@field strict? boolean
---@field timeout? number
---@field output_file? string
---@field stdin? string

---@param run OrgBabelRun
---@param cmd string[]
---@param stdin? string
---@return string stdout
function M.system(run, cmd, stdin)
  local output
  if run.remote then
    cmd, stdin, output = Remote.command(run, cmd, stdin)
  end
  if vim.fn.executable(cmd[1]) ~= 1 then
    error(('`%s` is not installed or not on the PATH'):format(cmd[1]), 0)
  end
  local timeout = run.timeout and math.ceil(run.timeout * 1000)
  local result = Async.system(cmd, { stdin = stdin or '', cwd = run.dir, text = true }, timeout)
  if result.code == 124 and result.signal ~= 0 then
    error(('`%s` was stopped after %s seconds'):format(cmd[1], run.timeout), 0)
  end
  if result.code ~= 0 and (run.remote or run.strict) then
    error(('%s exited with code %d: %s'):format(cmd[1], result.code, vim.trim(result.stderr or '')), 0)
  end
  if output then
    local handle = assert(io.open(output, 'w'))
    handle:write(result.stdout or '')
    handle:close()
    return ''
  end
  local stderr = result.stderr or ''
  if result.code ~= 0 then
    table.insert(run.errors, ('%s exited with code %d'):format(cmd[1], result.code))
  end
  if stderr:find('%S') then
    table.insert(run.errors, (stderr:gsub('%s+$', '')))
  end
  return result.stdout or ''
end

local function tempfile(run, ext)
  local path = vim.fn.tempname() .. (ext and ('.' .. ext) or '')
  table.insert(run.files, path)
  return path
end

local function read_file(path)
  local handle = io.open(path, 'r')
  if not handle then
    return ''
  end
  local text = handle:read('*a')
  handle:close()
  return text
end

local function write_file(path, text)
  local handle = assert(io.open(path, 'w'))
  handle:write(text)
  handle:close()
end

local function has(run, word)
  return vim.tbl_contains(run.params.results, word)
end

---Whether the result is kept as the text the program wrote
---(org-babel-result-cond).
local function scalar(run)
  if has(run, 'scalar') or has(run, 'verbatim') or has(run, 'html') or has(run, 'code') or has(run, 'pp') or has(run, 'file') then
    return true
  end
  return (has(run, 'output') or has(run, 'raw') or has(run, 'org')) and not has(run, 'table')
end
M.scalar = scalar

local function wants_output(run)
  return has(run, 'output')
end

---Prologue, variables, body, epilogue.
local function expand(run, body, var_lines)
  local parts = {}
  local prologue = run.params.values[':prologue']
  if prologue then
    table.insert(parts, prologue)
  end
  vim.list_extend(parts, var_lines or {})
  table.insert(parts, body)
  local epilogue = run.params.values[':epilogue']
  if epilogue then
    table.insert(parts, epilogue)
  end
  return table.concat(parts, '\n')
end

local function indent_lines(text, prefix)
  local out = {}
  for _, line in ipairs(vim.split(text, '\n', { plain = true })) do
    table.insert(out, prefix .. line)
  end
  return table.concat(out, '\n')
end

local function chomp(text)
  return (text:gsub('\n$', ''))
end

---A string as Emacs prints it with %S.
local function quoted(text)
  return '"' .. text:gsub('\\', '\\\\'):gsub('"', '\\"') .. '"'
end

local function is_table(value)
  return Value.is_list(value) and (Value.is_list(value[1]) or value[1] == Value.hline)
end

--------------------------------------------------------------------------
-- Shells

local shells = { sh = 'sh', bash = 'bash', zsh = 'zsh', fish = 'fish', csh = 'csh', ksh = 'ksh', dash = 'dash', ash = 'ash', mksh = 'mksh', posh = 'posh' }

local function sh_text(value, sep, hline)
  local function echo(v)
    return type(v) == 'string' and v or Value.sexp(v)
  end
  if is_table(value) then
    local rows = {}
    for _, row in ipairs(value) do
      if row == Value.hline then
        if hline then
          table.insert(rows, hline)
        end
      else
        local cells = {}
        for _, cell in ipairs(row) do
          table.insert(cells, echo(cell))
        end
        table.insert(rows, table.concat(cells, sep))
      end
    end
    return table.concat(rows, '\n')
  elseif Value.is_list(value) then
    local items = {}
    for _, item in ipairs(value) do
      table.insert(items, echo(item))
    end
    return table.concat(items, '\n')
  end
  return echo(value)
end

local function sh_quote(value, sep, hline)
  return "'" .. sh_text(value, sep, hline):gsub("'", "'\"'\"'") .. "'"
end

local function shell_vars(run, shell)
  local sep = run.params.values[':separator'] or '\t'
  local hline = run.params.values[':hlines'] == 'yes' and (run.params.values[':hline-string'] or 'hline') or nil
  local lines = {}
  for _, var in ipairs(run.vars) do
    local value = var.value
    if shell:match('bash$') and Value.is_list(value) and #value > 0 then
      if Value.is_list(value[1]) and #value[1] >= 2 then
        local out = { ('unset %s'):format(var.name), ('declare -A %s'):format(var.name) }
        for _, row in ipairs(value) do
          if row ~= Value.hline then
            local rest = vim.list_slice(row, 2)
            table.insert(out, ('%s[%s]=%s'):format(var.name, sh_quote(row[1], sep, hline), sh_quote(rest, sep, hline)))
          end
        end
        table.insert(lines, table.concat(out, '\n'))
      else
        local items = {}
        for _, item in ipairs(value) do
          table.insert(items, sh_quote(item, sep, hline))
        end
        table.insert(lines, ('unset %s\ndeclare -a %s=( %s )'):format(var.name, var.name, table.concat(items, ' ')))
      end
    elseif shell:match('fish$') then
      table.insert(lines, ('set %s %s'):format(var.name, sh_quote(value, sep, hline)))
    else
      table.insert(lines, ('%s=%s'):format(var.name, sh_quote(value, sep, hline)))
    end
  end
  return lines
end

local function shell(command)
  return function(run, body)
    local cmd = command
    if cmd == 'shell' then
      cmd = run.remote and 'sh' or vim.env.SHELL or 'sh'
    end
    local value_is_exit_status = has(run, 'value')
    local full = expand(run, body, shell_vars(run, cmd))
    if value_is_exit_status then
      full = full .. '\necho $?'
    end
    local out
    local values = run.params.values
    if run.session then
      local mark = Session.marker()
      out = Session.eval(('%s:%s'):format(cmd, run.session), { cmd }, ("%s\nprintf '\\n%%s\\n' %s\n"):format(vim.trim(full), mark), mark, run)
    elseif values[':stdin'] or values[':cmdline'] or values[':shebang'] then
      local script = tempfile(run, 'sh')
      write_file(script, (values[':shebang'] or ('#!/usr/bin/env ' .. cmd)) .. '\n\n' .. full)
      vim.fn.setfperm(script, 'rwx------')
      local stdin = run.stdin or ''
      out = M.system(run, { cmd, '-c', script .. ' ' .. (values[':cmdline'] or '') }, stdin)
    else
      out = M.system(run, { cmd }, vim.trim(full))
    end
    if value_is_exit_status then
      local last
      for line in out:gmatch('[^\n]+') do
        last = line
      end
      out = last or ''
    end
    if scalar(run) then
      return out
    end
    return Value.import(out)
  end
end

--------------------------------------------------------------------------
-- Languages whose values are read back from a list literal

local function python_var(value)
  if Value.is_list(value) then
    local items = {}
    for _, item in ipairs(value) do
      table.insert(items, python_var(item))
    end
    return '[' .. table.concat(items, ', ') .. ']'
  elseif value == Value.hline then
    return 'None'
  elseif type(value) == 'string' then
    if value:find('[\n\r]') then
      return '""' .. quoted(value) .. '""'
    end
    return quoted(value)
  end
  return tostring(value)
end

local function python(run, body)
  local command = run.remote and 'python3' or M.python_command or (vim.fn.executable('python3') == 1 and 'python3' or 'python')
  local var_lines = {}
  for _, var in ipairs(run.vars) do
    table.insert(var_lines, ('%s=%s'):format(var.name, python_var(var.value)))
  end
  local preamble = {}
  if run.params.values[':prologue'] then
    table.insert(preamble, run.params.values[':prologue'])
  end
  vim.list_extend(preamble, var_lines)
  local epilogue = run.params.values[':epilogue']
  local full_body = epilogue and (body .. '\n' .. epilogue) or body
  local prefix = #preamble > 0 and (table.concat(preamble, '\n') .. '\n') or ''
  if run.session then
    local driver = tempfile(run, 'py')
    write_file(driver, fill(Session.python_driver, wrappers.python_def))
    local mark = Session.marker()
    local key = ('python:%s'):format(run.session)
    local function finish(text)
      return ('%s\n#org-end %s\n'):format(text, mark)
    end
    if wants_output(run) then
      local out = Session.eval(key, { command, '-u', driver }, finish(prefix .. full_body), mark, run)
      return scalar(run) and out or Value.script(vim.trim(out), true)
    end
    local file = tempfile(run)
    local header = ('#org-value %s %s\n'):format(file, table.concat(run.params.results, ','))
    Session.eval(key, { command, '-u', driver }, finish(header .. prefix .. full_body), mark, run)
    local raw = read_file(file)
    if scalar(run) or raw:sub(1, 1) == '{' then
      return raw
    end
    return Value.script(raw, true)
  end
  if wants_output(run) then
    local out = M.system(run, { command }, prefix .. full_body)
    if scalar(run) then
      return out
    end
    return Value.script(vim.trim(out), true)
  end
  local file = tempfile(run)
  local words = {}
  for _, word in ipairs(run.params.results) do
    table.insert(words, quoted(word))
  end
  local script = prefix
    .. wrappers.python_def
    .. '\ndef main():\n'
    .. indent_lines(full_body, '    ')
    .. ('\n\n__org_babel_python_format_value(main(), %s, [%s])'):format(quoted(file):gsub('"', "'"), table.concat(words, ', '))
  M.system(run, { command }, script)
  local raw = read_file(file)
  if scalar(run) then
    return raw
  end
  if raw:sub(1, 1) == '{' then
    return raw
  end
  return Value.script(raw, true)
end

local function ruby_var(value)
  if Value.is_list(value) then
    local items = {}
    for _, item in ipairs(value) do
      table.insert(items, ruby_var(item))
    end
    return '[' .. table.concat(items, ', \n') .. ']'
  elseif value == Value.hline then
    return 'nil'
  end
  return Value.sexp(value)
end

local function nil_to_hline(value, symbol)
  if Value.is_list(value) then
    for i, item in ipairs(value) do
      if item == symbol then
        value[i] = Value.hline
      end
    end
  end
  return value
end

local function ruby(run, body)
  local var_lines = {}
  for _, var in ipairs(run.vars) do
    table.insert(var_lines, ('%s=%s'):format(var.name, ruby_var(var.value)))
  end
  local full = expand(run, body, var_lines)
  if run.session then
    local driver = tempfile(run, 'rb')
    write_file(driver, Session.ruby_driver)
    local mark = Session.marker()
    local key = ('ruby:%s'):format(run.session)
    if wants_output(run) then
      local out = Session.eval(key, { 'ruby', driver }, ('%s\n#org-end %s\n'):format(full, mark), mark, run)
      return scalar(run) and out or nil_to_hline(Value.script(vim.trim(out)), 'nil')
    end
    local file = tempfile(run)
    Session.eval(key, { 'ruby', driver }, ('#org-value %s %s\n%s\n#org-end %s\n'):format(file, has(run, 'pp') and 'pp' or 'plain', full, mark), mark, run)
    local raw = read_file(file)
    return scalar(run) and raw or nil_to_hline(Value.script(raw), 'nil')
  end
  if wants_output(run) then
    local out = M.system(run, { 'ruby' }, full)
    return scalar(run) and out or nil_to_hline(Value.script(vim.trim(out)), 'nil')
  end
  local file = tempfile(run)
  M.system(run, { 'ruby' }, fill(has(run, 'pp') and wrappers.ruby_pp or wrappers.ruby, full, file))
  local raw = read_file(file)
  if scalar(run) then
    return raw
  end
  return nil_to_hline(Value.script(raw), 'nil')
end

local function perl_var(value, level)
  local prefix = ('  '):rep(level)
  local text
  if Value.is_list(value) then
    local items = {}
    for _, item in ipairs(value) do
      table.insert(items, perl_var(item, level + 1))
    end
    text = '[\n' .. table.concat(items) .. prefix .. ']'
  else
    text = ('q(%s)'):format(tostring(value))
  end
  return prefix .. text .. (level > 0 and ',\n' or '')
end

local function perl(run, body)
  local var_lines = {}
  for _, var in ipairs(run.vars) do
    local list = Value.is_list(var.value)
    table.insert(var_lines, ('my $%s=%s%s;\n'):format(var.name, list and '\n' or '', perl_var(var.value, 0)))
  end
  local full = expand(run, body, var_lines)
  if run.session then
    local mark = Session.marker()
    local file = not wants_output(run) and tempfile(run)
    local script = file and fill(wrappers.perl, full, file) or full
    local out = Session.eval('perl:' .. run.session, { 'perl', '-e', Session.perl_driver },
      ('%s\n#org-end %s\n'):format(script, mark), mark, run)
    local raw = file and read_file(file) or out
    return scalar(run) and raw or Value.import(raw, 'tab')
  end
  if wants_output(run) then
    local out = M.system(run, { 'perl' }, full)
    return scalar(run) and out or Value.import(out, 'tab')
  end
  local file = tempfile(run)
  M.system(run, { 'perl' }, fill(wrappers.perl, full, file))
  local raw = read_file(file)
  if scalar(run) then
    return raw
  end
  return Value.import(raw, 'tab')
end

local function js_var(value)
  if Value.is_list(value) then
    local items = {}
    for _, item in ipairs(value) do
      table.insert(items, js_var(item))
    end
    return '[' .. table.concat(items, ', ') .. ']'
  end
  return (Value.sexp(value):gsub('\n', '\\n'))
end

local function js(run, body)
  local command = run.params.values[':cmd'] or 'node'
  local var_lines = {}
  for _, var in ipairs(run.vars) do
    table.insert(var_lines, ('var %s=%s;'):format(var.name, js_var(var.value)))
  end
  local full = expand(run, body, var_lines)
  if run.session then
    local driver = tempfile(run, 'js')
    write_file(driver, Session.js_driver)
    local mark = Session.marker()
    local key = ('js:%s'):format(run.session)
    local cmd = vim.list_extend(vim.split(command, ' ', { trimempty = true }), { driver })
    if wants_output(run) then
      local out = Session.eval(key, cmd, ('%s\n#org-end %s\n'):format(full, mark), mark, run)
      return out
    end
    local file = tempfile(run)
    Session.eval(key, cmd, ('#org-value %s\n%s\n#org-end %s\n'):format(file, full, mark), mark, run)
    local raw = read_file(file)
    if scalar(run) then
      return raw
    end
    local text = vim.trim(raw)
    local inner = text:match("^'(.*)'$")
    if inner and not inner:find("'") then
      return inner
    end
    return Value.script(text)
  end
  local script = tempfile(run, 'js')
  if wants_output(run) then
    write_file(script, full)
  else
    write_file(script, fill(wrappers.js, full))
  end
  local out = M.system(run, vim.list_extend(vim.split(command, ' ', { trimempty = true }), { script }))
  if scalar(run) or wants_output(run) then
    return out
  end
  -- util.inspect writes strings in single quotes
  local text = vim.trim(out)
  local inner = text:match("^'(.*)'$")
  if inner and not inner:find("'") then
    return inner
  end
  return Value.script(text)
end

local function lua_var(value)
  if Value.is_list(value) then
    if #value == 1 and not Value.is_list(value[1]) then
      return lua_var(value[1])
    end
    local items = {}
    for _, item in ipairs(value) do
      table.insert(items, lua_var(item))
    end
    return '{' .. table.concat(items, ', ') .. '}'
  elseif value == Value.hline then
    return 'None'
  end
  return Value.sexp(value)
end

local function lua(run, body)
  local command = run.remote and 'lua' or M.lua_command or (vim.fn.executable('lua') == 1 and 'lua' or 'luajit')
  local var_lines = {}
  for _, var in ipairs(run.vars) do
    table.insert(var_lines, ('%s=%s'):format(var.name, lua_var(var.value)))
  end
  local preamble = {}
  if run.params.values[':prologue'] then
    table.insert(preamble, run.params.values[':prologue'])
  end
  vim.list_extend(preamble, var_lines)
  local prefix = #preamble > 0 and (table.concat(preamble, '\n') .. '\n') or ''
  local epilogue = run.params.values[':epilogue']
  local full_body = epilogue and (body .. '\n' .. epilogue) or body
  local driver, mark, key
  if run.session then
    driver = tempfile(run, 'lua')
    write_file(driver, Session.lua_driver)
    mark = Session.marker()
    key = ('lua:%s'):format(run.session)
  end
  if wants_output(run) then
    local out
    if run.session then
      out = Session.eval(key, { command, driver }, ('%s\n#org-end %s\n'):format(prefix .. full_body, mark), mark, run)
    else
      out = M.system(run, { command, '-' }, prefix .. full_body)
    end
    return scalar(run) and out or nil_to_hline(Value.script(vim.trim(out)), 'None')
  end
  local file = tempfile(run)
  local script = prefix .. fill(wrappers.lua, indent_lines(vim.trim(full_body), '\t'), has(run, 'pp') and 'true' or 'false', ', ', file)
  if run.session then
    Session.eval(key, { command, driver }, ('%s\n#org-end %s\n'):format(script, mark), mark, run)
  else
    M.system(run, { command, '-' }, script)
  end
  local raw = read_file(file)
  if scalar(run) then
    return raw
  end
  return nil_to_hline(Value.script(raw), 'None')
end

--------------------------------------------------------------------------
-- Compiled, and the small tools

local function c_var(var)
  local value = var.value
  if Value.is_number(value) then
    return ('%s %s = %s;'):format(value.float and 'double' or 'int', var.name, tostring(value))
  elseif type(value) == 'string' then
    return ('const char* %s = %s;'):format(var.name, quoted(value))
  end
  error(('A table or list cannot be passed to C (variable `%s`)'):format(var.name), 0)
end

local function list_arg(text)
  if not text then
    return {}
  end
  local _, value = require('orgmode.babel.core').literal(text)
  if Value.is_list(value) then
    local out = {}
    for _, item in ipairs(value) do
      table.insert(out, tostring(item))
    end
    return out
  end
  return vim.split(text, '%s+', { trimempty = true })
end

local function compiled(compiler, ext)
  return function(run, body)
    local values = run.params.values
    local parts = {}
    local includes = list_arg(values[':includes'])
    if #includes == 0 and not body:find('#include') then
      includes = ext == 'cpp' and { '<iostream>' } or { '<stdio.h>', '<stdlib.h>', '<string.h>' }
    end
    for _, include in ipairs(includes) do
      table.insert(parts, '#include ' .. include)
    end
    for _, define in ipairs(list_arg(values[':defines'])) do
      table.insert(parts, '#define ' .. define)
    end
    for _, namespace in ipairs(list_arg(values[':namespaces'])) do
      table.insert(parts, ('using namespace %s;'):format(namespace))
    end
    local var_lines = {}
    for _, var in ipairs(run.vars) do
      table.insert(var_lines, c_var(var))
    end
    vim.list_extend(parts, var_lines)
    if values[':main'] == 'no' or body:find('main%s*%(') then
      table.insert(parts, body)
    else
      table.insert(parts, ('int main() {\n%s\nreturn 0;\n}'):format(body))
    end
    local source = tempfile(run, ext)
    local binary = tempfile(run, 'bin')
    write_file(source, table.concat(parts, '\n') .. '\n')
    local cmd = { compiler, '-o', binary }
    vim.list_extend(cmd, vim.split(values[':flags'] or '', '%s+', { trimempty = true }))
    table.insert(cmd, source)
    vim.list_extend(cmd, vim.split(values[':libs'] or '', '%s+', { trimempty = true }))
    local before = #run.errors
    M.system(run, cmd)
    if vim.fn.filereadable(binary) ~= 1 then
      error(('Compilation failed:\n%s'):format(table.concat(vim.list_slice(run.errors, before + 1), '\n')), 0)
    end
    local run_cmd = { binary }
    vim.list_extend(run_cmd, vim.split(values[':cmdline'] or '', '%s+', { trimempty = true }))
    local out = M.system(run, run_cmd, run.stdin)
    if scalar(run) then
      return out
    end
    return Value.import(out)
  end
end

local function file_of(run, key)
  local path = run.params.values[key]
  if not path then
    return nil
  end
  return run.remote and path or vim.fn.fnamemodify(vim.fn.expand(path), ':p')
end

local function awk(run, body)
  local script = tempfile(run, 'awk')
  write_file(script, body)
  local cmd = { 'awk' }
  vim.list_extend(cmd, vim.split(run.params.values[':cmd-line'] or '', '%s+', { trimempty = true }))
  for _, var in ipairs(run.vars) do
    vim.list_extend(cmd, { '-v', ('%s=%s'):format(var.name, sh_text(var.value, '\t')) })
  end
  vim.list_extend(cmd, { '-f', script })
  local in_file = file_of(run, ':in-file')
  if in_file then
    table.insert(cmd, in_file)
  end
  local out = M.system(run, cmd, run.stdin or '')
  if scalar(run) then
    return out
  end
  return Value.import(out)
end

local function sed(run, body)
  local script = tempfile(run, 'sed')
  write_file(script, body)
  local cmd = { 'sed' }
  vim.list_extend(cmd, vim.split(run.params.values[':cmd-line'] or '', '%s+', { trimempty = true }))
  vim.list_extend(cmd, { '-f', script })
  local in_file = file_of(run, ':in-file')
  if in_file then
    table.insert(cmd, in_file)
  end
  local out = M.system(run, cmd, run.stdin or '')
  return out
end

local function sqlite(run, body)
  local values = run.params.values
  local cmd = { 'sqlite3' }
  local header = values[':header'] == 'yes' or values[':colnames'] == 'yes'
  if header then
    table.insert(cmd, '-header')
  end
  vim.list_extend(cmd, { '-separator', values[':separator'] or '|' })
  local db = values[':db'] or ':memory:'
  table.insert(cmd, run.remote and db or vim.fn.expand(db))
  for _, var in ipairs(run.vars) do
    local text = Value.is_number(var.value) and tostring(var.value) or ("'" .. sh_text(var.value, ','):gsub("'", "''") .. "'")
    body = body:gsub('%$' .. vim.pesc(var.name) .. '%f[^%w_]', (text:gsub('%%', '%%%%')))
  end
  local out
  if run.session then
    local mark = Session.marker()
    local separator = values[':separator'] or '|'
    if separator:find('[%c"]') then
      error('Unsupported SQLite session separator', 0)
    end
    -- Reset display options on each request, preserving the database,
    -- temp tables and transactions across blocks.
    local text = ('.mode list\n.headers %s\n.separator "%s"\n%s\n;\n.print\n.print %s\n')
      :format(header and 'on' or 'off', separator, body, mark)
    out = Session.eval('sqlite:' .. run.session, { 'sqlite3', '-batch', cmd[#cmd] }, text, mark, run)
  else
    out = M.system(run, cmd, body)
  end
  if scalar(run) then
    return out
  end
  local rows = {}
  for line in out:gmatch('[^\n]+') do
    local row = {}
    for _, cell in ipairs(vim.split(line, values[':separator'] or '|', { plain = true })) do
      table.insert(row, Value.read(cell))
    end
    table.insert(rows, row)
  end
  if #rows == 0 then
    return nil
  end
  if #rows == 1 and #rows[1] == 1 then
    return rows[1][1]
  end
  if values[':colnames'] == 'yes' and #rows > 1 then
    table.insert(rows, 2, Value.hline)
  end
  return rows
end

local function elisp_var(value)
  if Value.is_list(value) then
    local items = {}
    for _, item in ipairs(value) do
      table.insert(items, elisp_var(item))
    end
    return '(' .. table.concat(items, ' ') .. ')'
  end
  return Value.sexp(value)
end

local function elisp(run, body)
  local bindings = {}
  for _, var in ipairs(run.vars) do
    table.insert(bindings, ('(%s (quote %s))'):format(var.name, elisp_var(var.value)))
  end
  local form = ('(let (%s)\n%s\n)'):format(table.concat(bindings, ' '), body)
  local program
  if wants_output(run) then
    program = ('(let ((standard-output (function external-debugging-output))) (setq standard-output t) %s)'):format(form)
  else
    program = ('(let ((value %s)) (princ (if (stringp value) value (format "%%S" value))))'):format(form)
  end
  local file = tempfile(run, 'el')
  write_file(file, program)
  local out = M.system(run, { 'emacs', '--batch', '-Q', '-l', file })
  if scalar(run) or wants_output(run) then
    return out
  end
  local value = Value.script(out)
  return nil_to_hline(value, 'hline')
end

local function dot(run, body)
  local file = run.params.values[':file']
  if not file then
    error('A dot block needs a :file header argument', 0)
  end
  local out = run.output_file or file
  local kind = vim.fn.fnamemodify(out, ':e')
  local cmd = { run.params.values[':cmd'] or 'dot', '-T' .. (kind ~= '' and kind or 'png'), '-o', out }
  vim.list_extend(cmd, vim.split(run.params.values[':cmdline'] or '', '%s+', { trimempty = true }))
  M.system(run, cmd, body)
  return nil
end

---A Typst block is compiled into the file of its `:file` (svg, png or
---pdf). The page takes the size of what is drawn, unless the block sets
---a page itself.
local function typst(run, body)
  local file = run.params.values[':file']
  if not file then
    error('A typst block needs a :file header argument', 0)
  end
  local out = run.output_file or file
  local kind = vim.fn.fnamemodify(out, ':e')
  if kind ~= 'svg' and kind ~= 'png' and kind ~= 'pdf' then
    error('The :file of a typst block ends in .svg, .png or .pdf', 0)
  end
  if not body:match('#set%s+page') then
    body = '#set page(width: auto, height: auto, margin: 5pt)\n' .. body
  end
  local cmd = { run.params.values[':cmd'] or 'typst', 'compile', '--format', kind }
  vim.list_extend(cmd, vim.split(run.params.values[':cmdline'] or '', '%s+', { trimempty = true }))
  vim.list_extend(cmd, { '-', out })
  M.system(run, cmd, expand(run, body))
  return nil
end

local function org(_, body)
  return body
end

local function script_runner(command, ext)
  return function(run, body)
    local file = tempfile(run, ext)
    write_file(file, expand(run, body))
    local cmd = vim.list_extend(vim.list_slice(command), { file })
    local out = M.system(run, cmd, run.stdin)
    if scalar(run) then
      return out
    end
    return Value.import(out)
  end
end

---@type table<string, fun(run: OrgBabelRun, body: string): any>
M.languages = {
  shell = shell('shell'),
  python = python,
  ruby = ruby,
  perl = perl,
  js = js,
  javascript = js,
  lua = lua,
  C = compiled('gcc', 'c'),
  c = compiled('gcc', 'c'),
  ['C++'] = compiled('g++', 'cpp'),
  cpp = compiled('g++', 'cpp'),
  awk = awk,
  sed = sed,
  sqlite = sqlite,
  ['emacs-lisp'] = elisp,
  elisp = elisp,
  dot = dot,
  typst = typst,
  org = org,
  php = script_runner({ 'php' }, 'php'),
  go = script_runner({ 'go', 'run' }, 'go'),
}
for name, command in pairs(shells) do
  M.languages[name] = shell(command)
end

---Languages that can keep a session.
M.session_languages = { python = true, shell = true, ruby = true, js = true, javascript = true, lua = true, sqlite = true, perl = true }
for name in pairs(shells) do
  M.session_languages[name] = true
end

---Languages whose default is the text they print, not a value.
M.defaults = {
  dot = { { ':results', 'file' }, { ':exports', 'results' } },
  typst = { { ':results', 'file' }, { ':exports', 'results' } },
  org = { { ':results', 'raw silent' }, { ':exports', 'code' } },
  sqlite = {},
}

-- Remote commands may use one temporary file. Compiled languages require
-- a separate build and run, and custom runners may access local resources.
local remote_runners = {}
for _, name in ipairs({ 'shell', 'python', 'ruby', 'js', 'javascript', 'perl', 'lua', 'sqlite', 'awk', 'sed', 'php', 'go', 'emacs-lisp', 'elisp' }) do
  remote_runners[name] = M.languages[name]
end
for name in pairs(shells) do
  remote_runners[name] = M.languages[name]
end

function M.execute(run, body)
  local runner = M.languages[run.lang]
  if run.remote then
    if remote_runners[run.lang] ~= runner or run.output_file or has(run, 'file') then
      error('Remote :dir requires a supported interpreter and a text result', 0)
    end
    if run.session and not (shells[run.lang] or run.lang == 'shell' or run.lang == 'sqlite') then
      error('Remote sessions are supported for shells and SQLite', 0)
    end
  end
  run.timeout = M.timeout
  run.files = {}
  local ok, value = pcall(runner, run, body)
  for _, file in ipairs(run.files) do
    os.remove(file)
  end
  if not ok then error(value, 0) end
  return value
end

---Add or replace a language.
---@param name string
---@param definition (fun(run: OrgBabelRun, body: string): any) | { command: string[], ext?: string }
function M.register(name, definition)
  if type(definition) == 'table' then
    M.languages[name] = script_runner(definition.command, definition.ext)
  else
    M.languages[name] = definition
  end
end

M.sh_text = sh_text

return M
