-- SSH transport for :dir. Only the host and a quoted working directory
-- go on the SSH command line. Scripts and variable values travel on stdin.
local M = {}

local function quote(s)
  return "'" .. s:gsub("'", "'\"'\"'") .. "'"
end

function M.parse(dir)
  if not dir then
    return
  end
  local host, path = dir:match('^/ssh:([^:]+):(/.*)$')
  if not host then
    host, path = dir:match('^([^/:]+):(/.*)$')
  end
  if not host and not dir:match('^/?[^/:]+:') then
    return
  end
  if
    not host
    or not (host:match('^[%w_][%w_.%-]*$') or host:match('^[%w_][%w_.%-]*@[%w_][%w_.%-]*$'))
    or path:find('%c')
    or path:match('^//')
  then
    error('Expected :dir /ssh:user@host:/absolute/path or host:/absolute/path', 0)
  end
  return { host = host, path = path }
end

local function ssh(remote, command)
  local path = quote(remote.path)
  local mkdir = remote.mkdir and ('mkdir -p ' .. path .. ' && ') or ''
  return { 'ssh', '-T', '-o', 'BatchMode=yes', '--', remote.host, mkdir .. 'cd ' .. path .. ' && exec ' .. command }
end

function M.session(remote, cmd)
  return ssh(remote, table.concat(vim.tbl_map(quote, cmd), ' '))
end

-- Some Babel runners use one temporary script or a file to return a
-- structured value. Give it a private counterpart for this SSH invocation.
function M.command(run, cmd, stdin)
  local lines = { 'set -e' }
  local file = run.files[1]
  local output = false
  local function argument(text)
    if not file or not text:find(file, 1, true) then
      return quote(text)
    end
    local parts = vim.split(text, file, { plain = true })
    return table.concat(vim.tbl_map(quote, parts), '"$work/block' .. (file:match('%.%w+$') or '') .. '"')
  end
  if file then
    table.insert(lines, 'work=$(mktemp -d /tmp/org-babel.XXXXXXXXXX)')
    table.insert(lines, [[trap 'rm -rf -- "$work"' EXIT]])
    local handle = io.open(file, 'r')
    if handle then
      local script = handle:read('*a')
      handle:close()
      table.insert(lines, 'printf %s ' .. quote(script) .. ' > ' .. argument(file))
      table.insert(lines, 'chmod 700 ' .. argument(file))
    else
      output = true
    end
  end
  local command = table.concat(vim.tbl_map(argument, cmd), ' ')
  table.insert(lines, 'printf %s ' .. argument(stdin or '') .. ' | ' .. command .. (output and ' >/dev/null' or ''))
  if output then
    table.insert(lines, 'cat ' .. argument(file))
  end
  return ssh(run.remote, 'sh -s'), table.concat(lines, '\n') .. '\n', output and file or nil
end

return M
