-- HTTP through curl. Headers and body are passed on stdin so that tokens
-- never appear in the process list.
local M = {}

local function quote(value)
  return '"' .. tostring(value):gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\n', '\\n') .. '"'
end

--- curl config (for `curl --config -`) describing a request.
---@param req { method: string, url: string, headers?: table<string, string>, body?: string }
---@return string
function M.curl_config(req)
  local lines = {
    'silent',
    'show-error',
    'max-time = 30',
    'request = ' .. quote(req.method),
    'url = ' .. quote(req.url),
    -- status code on its own last line
    'write-out = "\\n%{http_code}"',
  }
  local names = vim.tbl_keys(req.headers or {})
  table.sort(names)
  for _, name in ipairs(names) do
    table.insert(lines, 'header = ' .. quote(name .. ': ' .. req.headers[name]))
  end
  if req.body then
    table.insert(lines, 'data-binary = ' .. quote(req.body))
  end
  return table.concat(lines, '\n') .. '\n'
end

--- Split curl output produced with the write-out above.
---@return { status: integer, body: string } | nil, string | nil
function M.parse_output(stdout)
  local body, status = (stdout or ''):match('^(.*)\n(%d%d%d)$')
  if not status then
    return nil, 'unexpected response from curl'
  end
  return { status = tonumber(status), body = body }
end

--- Perform a request (blocking).
---@param req { method: string, url: string, headers?: table<string, string>, body?: string }
---@return { status: integer, body: string } | nil, string | nil
function M.request(req)
  local ok, result = pcall(function()
    return vim.system({ 'curl', '--config', '-' }, { stdin = M.curl_config(req), text = true }):wait(40000)
  end)
  if not ok then
    return nil, 'could not run curl: ' .. tostring(result)
  end
  if result.code ~= 0 then
    return nil, ('network error (curl exit %d): %s'):format(result.code, vim.trim(result.stderr or ''))
  end
  return M.parse_output(result.stdout)
end

return M
