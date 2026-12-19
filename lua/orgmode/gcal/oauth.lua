-- OAuth 2.0 for an installed application (loopback redirect with PKCE),
-- or for a service account when the credentials file is a service-account
-- key (a signed request for each token; no login, nothing to expire).
--
-- The client id and secret are read from a file the user provides; the
-- refresh token is stored in an owner-only file. Nothing is encrypted and
-- nothing ever prompts for a password: after the one-time browser approval,
-- access tokens are refreshed silently.
local M = {}

M.auth_endpoint = 'https://accounts.google.com/o/oauth2/v2/auth'
M.token_endpoint = 'https://oauth2.googleapis.com/token'
M.scope = 'https://www.googleapis.com/auth/calendar.events'

local uv = vim.uv or vim.loop

function M.urlencode(s)
  return (tostring(s):gsub('[^%w%-%._~]', function(c)
    return ('%%%02X'):format(c:byte())
  end))
end

function M.urldecode(s)
  return (s:gsub('+', ' '):gsub('%%(%x%x)', function(h)
    return string.char(tonumber(h, 16))
  end))
end

local function form(params)
  local keys = vim.tbl_keys(params)
  table.sort(keys)
  local parts = {}
  for _, k in ipairs(keys) do
    table.insert(parts, M.urlencode(k) .. '=' .. M.urlencode(params[k]))
  end
  return table.concat(parts, '&')
end

local function base64url(bytes)
  return (vim.base64.encode(bytes):gsub('+', '-'):gsub('/', '_'):gsub('=', ''))
end

local function read_json(path)
  local f = io.open(path, 'r')
  if not f then
    return nil, 'cannot read ' .. path
  end
  local text = f:read('*a')
  f:close()
  local ok, data = pcall(vim.json.decode, text)
  if not ok or type(data) ~= 'table' then
    return nil, path .. ' is not valid JSON'
  end
  return data
end

--- Read `{ "client_id": ..., "client_secret": ... }`. Also accepts the file
--- Google's console offers for download (`{ "installed": { ... } }`).
---@return { client_id: string, client_secret: string } | nil, string | nil
function M.load_credentials(path)
  local data, err = read_json(path)
  if not data then
    return nil, err
  end
  data = data.installed or data
  if type(data.client_id) ~= 'string' or data.client_id == '' or type(data.client_secret) ~= 'string' or data.client_secret == '' then
    return nil, path .. ' must contain "client_id" and "client_secret"'
  end
  return { client_id = data.client_id, client_secret = data.client_secret }
end

---@return table | nil
function M.read_token(path)
  local data = read_json(path)
  if not data or type(data.refresh_token) ~= 'string' then
    return nil
  end
  return data
end

--- Write the token file readable by its owner only.
function M.write_token(path, token)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ':h'), 'p', '0700')
  local fd, err = uv.fs_open(path, 'w', 384) -- 0600
  if not fd then
    return nil, 'cannot write ' .. path .. ': ' .. tostring(err)
  end
  uv.fs_write(fd, vim.json.encode(token) .. '\n')
  uv.fs_close(fd)
  -- an existing file keeps its old mode on open(); make sure
  uv.fs_chmod(path, 384)
  return true
end

--- PKCE verifier and its S256 challenge.
---@param random? string 32 random bytes (for tests)
function M.pkce(random)
  local verifier = base64url(random or uv.random(32))
  local hex = vim.fn.sha256(verifier)
  local bytes = hex:gsub('%x%x', function(h)
    return string.char(tonumber(h, 16))
  end)
  return verifier, base64url(bytes)
end

function M.auth_url(creds, redirect_uri, state, challenge)
  return M.auth_endpoint
    .. '?'
    .. form({
      client_id = creds.client_id,
      redirect_uri = redirect_uri,
      response_type = 'code',
      scope = M.scope,
      access_type = 'offline',
      prompt = 'consent',
      state = state,
      code_challenge = challenge,
      code_challenge_method = 'S256',
    })
end

--- Extract the authorization code from the browser's request to the
--- loopback address, checking the state value.
---@param request string raw HTTP request
---@param state string
---@return string | nil code, string | nil err
function M.parse_redirect(request, state)
  local query = (request or ''):match('^GET%s+/[^%s?]*%?(%S*)')
  if not query then
    return nil, 'not an authorization response'
  end
  local params = {}
  for k, v in query:gmatch('([^&=]+)=([^&]*)') do
    params[M.urldecode(k)] = M.urldecode(v)
  end
  if params.error then
    return nil, 'authorization refused: ' .. params.error
  end
  if params.state ~= state then
    return nil, 'state mismatch'
  end
  if not params.code or params.code == '' then
    return nil, 'no authorization code in response'
  end
  return params.code
end

local function token_request(params, transport)
  local res, err = transport({
    method = 'POST',
    url = M.token_endpoint,
    headers = { ['Content-Type'] = 'application/x-www-form-urlencoded' },
    body = form(params),
  })
  if not res then
    return nil, err
  end
  local ok, data = pcall(vim.json.decode, res.body)
  if not ok or type(data) ~= 'table' then
    return nil, ('token endpoint returned HTTP %d'):format(res.status)
  end
  if res.status ~= 200 then
    return nil, data.error_description or data.error or ('HTTP ' .. res.status), data.error
  end
  return data
end

--- Exchange an authorization code for tokens.
function M.exchange(creds, code, verifier, redirect_uri, transport, now)
  local data, err = token_request({
    grant_type = 'authorization_code',
    code = code,
    code_verifier = verifier,
    client_id = creds.client_id,
    client_secret = creds.client_secret,
    redirect_uri = redirect_uri,
  }, transport)
  if not data then
    return nil, err
  end
  if not data.refresh_token then
    return nil, 'Google returned no refresh token'
  end
  return {
    refresh_token = data.refresh_token,
    access_token = data.access_token,
    expires_at = (now or os.time()) + (data.expires_in or 0),
  }
end

--- A service-account key file, as Google's console offers for download
--- (`{ "type": "service_account", "client_email": ..., "private_key": ... }`).
--- Nil (without an error) for any other file.
---@return { client_email: string, private_key: string, token_uri: string } | nil, string | nil
function M.load_service_account(path)
  local data = read_json(path)
  if not data or data.type ~= 'service_account' then
    return nil, nil
  end
  if type(data.client_email) ~= 'string' or type(data.private_key) ~= 'string' then
    return nil, path .. ' is a service-account file without "client_email" and "private_key"'
  end
  return {
    client_email = data.client_email,
    private_key = data.private_key,
    token_uri = type(data.token_uri) == 'string' and data.token_uri or M.token_endpoint,
  }
end

--- RSA-SHA256 signature of TEXT. The key goes to openssl on stdin, so it is
--- neither in the process list nor in a file of its own.
---@return string | nil bytes, string | nil err
function M.sign(text, private_key)
  local input = vim.fn.tempname()
  local f = io.open(input, 'wb')
  if not f then
    return nil, 'cannot write a temporary file'
  end
  f:write(text)
  f:close()
  local ok, result = pcall(function()
    return vim.system({ 'openssl', 'dgst', '-sha256', '-sign', '/dev/stdin', '-binary', input }, { stdin = private_key, text = false }):wait(10000)
  end)
  os.remove(input)
  if not ok then
    return nil, 'could not run openssl: ' .. tostring(result)
  end
  if result.code ~= 0 or not result.stdout or result.stdout == '' then
    return nil, 'openssl could not sign with the service-account key: ' .. vim.trim(result.stderr or '')
  end
  return result.stdout
end

--- The signed statement a service account sends to get an access token.
---@return string | nil, string | nil
function M.assertion(account, now)
  local header = base64url(vim.json.encode({ alg = 'RS256', typ = 'JWT' }))
  local claims = base64url(vim.json.encode({
    iss = account.client_email,
    scope = M.scope,
    aud = account.token_uri,
    iat = now,
    exp = now + 3600,
  }))
  local signature, err = M.sign(header .. '.' .. claims, account.private_key)
  if not signature then
    return nil, err
  end
  return header .. '.' .. claims .. '.' .. base64url(signature)
end

--- Access token of a service account: no login and nothing that expires
--- for good. The token itself is kept in the token file for its hour.
local function service_token(account, ctx, force)
  local now = ctx.now or os.time()
  local cached = read_json(ctx.token_file)
  if not force and cached and cached.service_account == account.client_email and cached.access_token and (cached.expires_at or 0) - 60 > now then
    return cached.access_token
  end
  local assertion, err = M.assertion(account, now)
  if not assertion then
    return nil, err
  end
  local data, rerr, code = token_request({
    grant_type = 'urn:ietf:params:oauth:grant-type:jwt-bearer',
    assertion = assertion,
  }, ctx.transport)
  if not data then
    if code == 'invalid_grant' then
      return nil, 'Google does not accept the service-account key (deleted or disabled?): ' .. tostring(rerr)
    end
    return nil, 'could not get a Google token for the service account: ' .. tostring(rerr)
  end
  if type(data.access_token) ~= 'string' then
    return nil, 'Google returned no access token for the service account'
  end
  -- Not being able to keep it only costs a request next time
  M.write_token(ctx.token_file, {
    service_account = account.client_email,
    access_token = data.access_token,
    expires_at = now + (data.expires_in or 0),
  })
  return data.access_token
end

--- A valid access token, refreshing it when needed.
---@param ctx { credentials_file: string, token_file: string, transport: function, now?: integer }
---@param force? boolean refresh even if the cached token has not expired
---@return string | nil token, string | nil err
function M.access_token(ctx, force)
  local account, account_err = M.load_service_account(ctx.credentials_file)
  if account_err then
    return nil, account_err
  end
  if account then
    return service_token(account, ctx, force)
  end
  local now = ctx.now or os.time()
  local token = M.read_token(ctx.token_file)
  if not token then
    return nil, 'not logged in to Google Calendar: run :OrgplusGcalLogin'
  end
  if not force and token.access_token and (token.expires_at or 0) - 60 > now then
    return token.access_token
  end
  local creds, err = M.load_credentials(ctx.credentials_file)
  if not creds then
    return nil, err
  end
  local data, rerr, code = token_request({
    grant_type = 'refresh_token',
    refresh_token = token.refresh_token,
    client_id = creds.client_id,
    client_secret = creds.client_secret,
  }, ctx.transport)
  if not data then
    if code == 'invalid_grant' then
      return nil, 'Google no longer accepts the stored login (expired or revoked): run :OrgplusGcalLogin'
    end
    return nil, 'could not refresh the Google login: ' .. tostring(rerr)
  end
  token.access_token = data.access_token
  token.expires_at = now + (data.expires_in or 0)
  if data.refresh_token then
    token.refresh_token = data.refresh_token
  end
  local ok, werr = M.write_token(ctx.token_file, token)
  if not ok then
    return nil, werr
  end
  return token.access_token
end

local page = table.concat({
  'HTTP/1.1 200 OK',
  'Content-Type: text/html; charset=utf-8',
  'Connection: close',
  '',
  '<!doctype html><title>orgplus</title><p>%s You can close this tab and return to Neovim.</p>',
}, '\r\n')

--- Interactive login: opens the browser, waits for the redirect on a
--- loopback port, stores the tokens.
---@param ctx { credentials_file: string, token_file: string, transport: function, open?: fun(url: string), timeout_ms?: integer }
---@return boolean | nil ok, string | nil err
function M.login(ctx)
  -- A service account has nothing to log in to; show that its key works
  if M.load_service_account(ctx.credentials_file) then
    local token, token_err = M.access_token(ctx, true)
    return token and true or nil, token_err
  end
  local creds, err = M.load_credentials(ctx.credentials_file)
  if not creds then
    return nil, err
  end

  local server = uv.new_tcp()
  local bound, berr = server:bind('127.0.0.1', 0)
  if not bound then
    server:close()
    return nil, 'cannot open a local port: ' .. tostring(berr)
  end
  local redirect_uri = ('http://127.0.0.1:%d'):format(server:getsockname().port)
  local state = base64url(uv.random(16))
  local verifier, challenge = M.pkce()

  local code, failure
  server:listen(8, function(listen_err)
    if listen_err then
      failure = tostring(listen_err)
      return
    end
    local client = uv.new_tcp()
    server:accept(client)
    local buffer = ''
    client:read_start(function(read_err, chunk)
      if read_err or not chunk then
        if not client:is_closing() then
          client:close()
        end
        return
      end
      buffer = buffer .. chunk
      if not buffer:find('\r\n\r\n', 1, true) and not buffer:find('\n\n', 1, true) then
        return
      end
      local got, perr = M.parse_redirect(buffer, state)
      -- Browsers also ask for /favicon.ico; only a request with a query counts
      if got or perr ~= 'not an authorization response' then
        code, failure = got, perr
      end
      local message = got and 'Login complete.' or ('Login failed: ' .. tostring(perr) .. '.')
      client:write(page:format(message), function()
        if not client:is_closing() then
          client:close()
        end
      end)
    end)
  end)

  local url = M.auth_url(creds, redirect_uri, state, challenge)
  local open = ctx.open or function(u)
    vim.notify('Approve access in your browser. If it does not open, visit:\n' .. u)
    pcall(vim.ui.open, u)
  end
  open(url)

  vim.wait(ctx.timeout_ms or 300000, function()
    return code ~= nil or failure ~= nil
  end, 50)
  if not server:is_closing() then
    server:close()
  end

  if not code then
    return nil, failure or 'timed out waiting for the browser'
  end
  local token, xerr = M.exchange(creds, code, verifier, redirect_uri, ctx.transport)
  if not token then
    return nil, xerr
  end
  return M.write_token(ctx.token_file, token)
end

return M
