-- OAuth: credentials, token storage, refresh, and the browser login flow
-- (against a fake token endpoint; the "browser" is a curl call to the
-- loopback address).
local H = require('helpers')
local oauth = require('orgmode.gcal.oauth')
local http = require('orgmode.gcal.http')
local uv = vim.uv

local function tmpfile(content)
  local path = vim.fn.tempname() .. '.json'
  if content then H.write(path, content) end
  return path
end

--- Transport that records requests and replies from a list.
local function fake(replies)
  local calls = {}
  local function transport(req)
    table.insert(calls, req)
    local reply = replies[#calls]
    if type(reply) == 'function' then reply = reply(req) end
    if not reply then return nil, 'no reply configured' end
    if reply.error then return nil, reply.error end
    return { status = reply.status or 200, body = type(reply.body) == 'table' and vim.json.encode(reply.body) or reply.body or '' }
  end
  return transport, calls
end

local function form(body)
  local out = {}
  for k, v in body:gmatch('([^&=]+)=([^&]*)') do out[oauth.urldecode(k)] = oauth.urldecode(v) end
  return out
end

describe('oauth helpers', function()
  it('urlencode and urldecode round-trip awkward strings', function()
    for _, s in ipairs({ 'a b', 'x@example.com', 'a/b?c=d&e', 'é—ü', '100%', '~-._' }) do
      H.eq(s, oauth.urldecode(oauth.urlencode(s)))
    end
    H.eq('someone%40example.com', oauth.urlencode('someone@example.com'))
    H.eq('~-._', oauth.urlencode('~-._'))
  end)

  it('PKCE challenge matches the RFC 7636 example', function()
    -- verifier from the RFC appendix B, produced here from its raw bytes
    local raw = string.char(116, 24, 223, 180, 151, 153, 224, 37, 79, 250, 96, 125, 216, 173, 187, 186, 22, 212, 37, 77, 105, 214, 191, 240, 91, 88, 5, 88, 83, 132, 141, 121)
    local verifier, challenge = oauth.pkce(raw)
    H.eq('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk', verifier)
    H.eq('E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM', challenge)
  end)

  it('PKCE verifiers are random and URL safe', function()
    local a, b = oauth.pkce(), oauth.pkce()
    H.ok(a ~= b)
    H.ok(a:match('^[%w%-_]+$') and #a >= 43)
  end)

  it('auth_url carries everything Google needs', function()
    local url = oauth.auth_url({ client_id = 'cid.apps', client_secret = 's' }, 'http://127.0.0.1:1234', 'st8', 'chal')
    local base, query = url:match('^(.-)%?(.*)$')
    H.eq(oauth.auth_endpoint, base)
    local q = form(query)
    H.eq('cid.apps', q.client_id)
    H.eq('http://127.0.0.1:1234', q.redirect_uri)
    H.eq('code', q.response_type)
    H.eq('offline', q.access_type)
    H.eq('S256', q.code_challenge_method)
    H.eq('chal', q.code_challenge)
    H.eq('st8', q.state)
    H.eq('https://www.googleapis.com/auth/calendar.events', q.scope)
    H.ok(not url:find('client_secret', 1, true), 'the secret must not be in the browser URL')
  end)

  it('parse_redirect accepts a good response and rejects the rest', function()
    H.eq('4/abc def', (oauth.parse_redirect('GET /?state=S&code=4%2Fabc+def HTTP/1.1\r\n\r\n', 'S')))
    H.eq('state mismatch', select(2, oauth.parse_redirect('GET /?state=X&code=c HTTP/1.1\r\n\r\n', 'S')))
    H.eq('authorization refused: access_denied', select(2, oauth.parse_redirect('GET /?error=access_denied&state=S HTTP/1.1\r\n\r\n', 'S')))
    H.eq('no authorization code in response', select(2, oauth.parse_redirect('GET /?state=S HTTP/1.1\r\n\r\n', 'S')))
    H.eq('not an authorization response', select(2, oauth.parse_redirect('GET /favicon.ico HTTP/1.1\r\n\r\n', 'S')))
    H.eq('not an authorization response', select(2, oauth.parse_redirect('', 'S')))
    H.eq('not an authorization response', select(2, oauth.parse_redirect(nil, 'S')))
  end)
end)

describe('oauth credentials and token files', function()
  it('reads the simple and the Google-console formats', function()
    H.eq({ client_id = 'a', client_secret = 'b' }, oauth.load_credentials(tmpfile('{"client_id":"a","client_secret":"b"}')))
    H.eq({ client_id = 'a', client_secret = 'b' },
      oauth.load_credentials(tmpfile('{"installed":{"client_id":"a","client_secret":"b","project_id":"p"}}')))
  end)

  it('explains what is wrong with a bad credentials file', function()
    local missing = vim.fn.tempname()
    H.ok(select(2, oauth.load_credentials(missing)):find('cannot read', 1, true))
    H.ok(select(2, oauth.load_credentials(tmpfile('not json'))):find('not valid JSON', 1, true))
    H.ok(select(2, oauth.load_credentials(tmpfile('{"client_id":"a"}'))):find('client_secret', 1, true))
    H.ok(select(2, oauth.load_credentials(tmpfile('{"client_id":"","client_secret":"b"}'))):find('client_id', 1, true))
    H.ok(select(2, oauth.load_credentials(tmpfile('[1,2]'))))
  end)

  it('writes the token file readable by the owner only, creating directories', function()
    local path = vim.fn.tempname() .. '/nested/token.json'
    H.ok(oauth.write_token(path, { refresh_token = 'r', access_token = 'a', expires_at = 5 }))
    H.eq(384, uv.fs_stat(path).mode % 512) -- 0600
    H.eq({ refresh_token = 'r', access_token = 'a', expires_at = 5 }, oauth.read_token(path))
  end)

  it('tightens the mode of an existing world-readable token file', function()
    local path = tmpfile('{}')
    uv.fs_chmod(path, 420) -- 0644
    oauth.write_token(path, { refresh_token = 'r' })
    H.eq(384, uv.fs_stat(path).mode % 512)
  end)

  it('read_token returns nil for missing, corrupt or incomplete files', function()
    H.eq(nil, oauth.read_token(vim.fn.tempname()))
    H.eq(nil, oauth.read_token(tmpfile('garbage')))
    H.eq(nil, oauth.read_token(tmpfile('{"access_token":"a"}')))
  end)
end)

describe('oauth access tokens', function()
  local creds = tmpfile('{"client_id":"cid","client_secret":"sec"}')

  it('uses the cached token while it is valid, without any request', function()
    local token = tmpfile()
    oauth.write_token(token, { refresh_token = 'r', access_token = 'cached', expires_at = 2000 })
    local transport, calls = fake({})
    H.eq('cached', (oauth.access_token({ credentials_file = creds, token_file = token, transport = transport, now = 1000 })))
    H.eq(0, #calls)
  end)

  it('refreshes an expired token and stores the new one', function()
    local token = tmpfile()
    oauth.write_token(token, { refresh_token = 'r1', access_token = 'old', expires_at = 900 })
    local transport, calls = fake({ { body = { access_token = 'new', expires_in = 3600 } } })
    H.eq('new', (oauth.access_token({ credentials_file = creds, token_file = token, transport = transport, now = 1000 })))
    H.eq(1, #calls)
    H.eq(oauth.token_endpoint, calls[1].url)
    H.eq({ grant_type = 'refresh_token', refresh_token = 'r1', client_id = 'cid', client_secret = 'sec' }, form(calls[1].body))
    H.eq({ refresh_token = 'r1', access_token = 'new', expires_at = 4600 }, oauth.read_token(token))
  end)

  it('refreshes a token that is about to expire', function()
    local token = tmpfile()
    oauth.write_token(token, { refresh_token = 'r', access_token = 'old', expires_at = 1030 })
    local transport, calls = fake({ { body = { access_token = 'new', expires_in = 10 } } })
    H.eq('new', (oauth.access_token({ credentials_file = creds, token_file = token, transport = transport, now = 1000 })))
    H.eq(1, #calls)
  end)

  it('force refreshes even a valid token', function()
    local token = tmpfile()
    oauth.write_token(token, { refresh_token = 'r', access_token = 'cached', expires_at = 9999 })
    local transport = fake({ { body = { access_token = 'forced', expires_in = 10 } } })
    H.eq('forced', (oauth.access_token({ credentials_file = creds, token_file = token, transport = transport, now = 1000 }, true)))
  end)

  it('keeps a rotated refresh token', function()
    local token = tmpfile()
    oauth.write_token(token, { refresh_token = 'r1', expires_at = 0 })
    local transport = fake({ { body = { access_token = 'a', expires_in = 10, refresh_token = 'r2' } } })
    oauth.access_token({ credentials_file = creds, token_file = token, transport = transport, now = 1000 })
    H.eq('r2', oauth.read_token(token).refresh_token)
  end)

  it('tells the user to log in when there is no token', function()
    local transport, calls = fake({})
    local t, err = oauth.access_token({ credentials_file = creds, token_file = vim.fn.tempname(), transport = transport })
    H.eq(nil, t)
    H.ok(err:find(':OrgplusGcalLogin', 1, true))
    H.eq(0, #calls)
  end)

  it('tells the user to log in again when Google rejects the refresh token', function()
    local token = tmpfile()
    oauth.write_token(token, { refresh_token = 'r', expires_at = 0 })
    local transport = fake({ { status = 400, body = { error = 'invalid_grant', error_description = 'Token has been expired or revoked.' } } })
    local t, err = oauth.access_token({ credentials_file = creds, token_file = token, transport = transport, now = 1000 })
    H.eq(nil, t)
    H.ok(err:find('expired or revoked', 1, true) and err:find(':OrgplusGcalLogin', 1, true), err)
    H.eq('r', oauth.read_token(token).refresh_token, 'the stored token must be left alone')
  end)

  it('reports network failures and garbage replies without losing the token', function()
    local token = tmpfile()
    oauth.write_token(token, { refresh_token = 'r', expires_at = 0 })
    for _, reply in ipairs({ { error = 'network error (curl exit 6)' }, { status = 502, body = '<html>bad gateway</html>' }, { status = 500, body = { error = 'internal' } } }) do
      local t, err = oauth.access_token({ credentials_file = creds, token_file = token, transport = fake({ reply }), now = 1000 })
      H.eq(nil, t)
      H.ok(err:find('could not refresh', 1, true), err)
    end
    H.eq('r', oauth.read_token(token).refresh_token)
  end)

  it('reports a missing credentials file when a refresh is needed', function()
    local token = tmpfile()
    oauth.write_token(token, { refresh_token = 'r', expires_at = 0 })
    local t, err = oauth.access_token({ credentials_file = vim.fn.tempname(), token_file = token, transport = fake({}), now = 1000 })
    H.eq(nil, t)
    H.ok(err:find('cannot read', 1, true))
  end)
end)

describe('service account', function()
  -- A real key made for the test; the signature is checked with its public half
  local key = vim.fn.tempname() .. '.pem'
  local pub = vim.fn.tempname() .. '.pub'
  assert(vim.system({ 'openssl', 'genrsa', '-out', key, '2048' }):wait().code == 0, 'openssl genrsa')
  assert(vim.system({ 'openssl', 'rsa', '-in', key, '-pubout', '-out', pub }):wait().code == 0, 'openssl rsa')
  local account = { type = 'service_account', client_email = 'robot@example-project.iam.gserviceaccount.com', private_key = H.read(key), token_uri = oauth.token_endpoint }
  local creds = tmpfile(vim.json.encode(account))

  local function decode(part)
    return vim.json.decode(vim.base64.decode(part:gsub('-', '+'):gsub('_', '/') .. ('='):rep((4 - #part % 4) % 4)))
  end

  it('recognises a service-account file and nothing else', function()
    H.eq(account.client_email, oauth.load_service_account(creds).client_email)
    H.eq(nil, (oauth.load_service_account(tmpfile('{"client_id":"cid","client_secret":"sec"}'))))
    H.eq(nil, (oauth.load_service_account('/nonexistent/file.json')))
    local _, err = oauth.load_service_account(tmpfile('{"type":"service_account"}'))
    H.ok(err and err:find('client_email', 1, true), tostring(err))
  end)

  it('asks for a token with a statement signed by the key', function()
    local token = tmpfile()
    local transport, calls = fake({ { body = { access_token = 'sa-token', expires_in = 3600 } } })
    H.eq('sa-token', (oauth.access_token({ credentials_file = creds, token_file = token, transport = transport, now = 1000 })))
    H.eq(1, #calls)
    H.eq(oauth.token_endpoint, calls[1].url)
    local sent = form(calls[1].body)
    H.eq('urn:ietf:params:oauth:grant-type:jwt-bearer', sent.grant_type)
    local header, claims, signature = sent.assertion:match('^([%w_-]+)%.([%w_-]+)%.([%w_-]+)$')
    H.ok(header, sent.assertion)
    H.eq({ alg = 'RS256', typ = 'JWT' }, decode(header))
    H.eq({ iss = account.client_email, scope = oauth.scope, aud = oauth.token_endpoint, iat = 1000, exp = 4600 }, decode(claims))
    local input, sig = vim.fn.tempname(), vim.fn.tempname()
    H.write(input, header .. '.' .. claims)
    local f = assert(io.open(sig, 'wb'))
    f:write(vim.base64.decode(signature:gsub('-', '+'):gsub('_', '/') .. ('='):rep((4 - #signature % 4) % 4)))
    f:close()
    local check = vim.system({ 'openssl', 'dgst', '-sha256', '-verify', pub, '-signature', sig, input }, { text = true }):wait()
    H.eq(0, check.code, check.stdout .. check.stderr)
  end)

  it('keeps the token for its hour, owner-only, and asks again after', function()
    local token = tmpfile()
    local transport, calls = fake({ { body = { access_token = 'one', expires_in = 3600 } }, { body = { access_token = 'two', expires_in = 3600 } } })
    local ctx = { credentials_file = creds, token_file = token, transport = transport, now = 1000 }
    H.eq('one', (oauth.access_token(ctx)))
    H.eq('one', (oauth.access_token(ctx)))
    H.eq(1, #calls)
    H.eq(384, uv.fs_stat(token).mode % 512)
    ctx.now = 4600
    H.eq('two', (oauth.access_token(ctx)))
    H.eq(2, #calls)
  end)

  it('does not use the token of an earlier browser login or another account', function()
    local token = tmpfile()
    oauth.write_token(token, { refresh_token = 'r', access_token = 'browser', expires_at = 9000 })
    local transport, calls = fake({ { body = { access_token = 'sa', expires_in = 3600 } } })
    H.eq('sa', (oauth.access_token({ credentials_file = creds, token_file = token, transport = transport, now = 1000 })))
    H.eq(1, #calls)
  end)

  it('force asks again; login checks the key without a browser', function()
    local token = tmpfile()
    local transport, calls = fake({ { body = { access_token = 'one', expires_in = 3600 } }, { body = { access_token = 'two', expires_in = 3600 } }, { body = { access_token = 'three', expires_in = 3600 } } })
    local ctx = { credentials_file = creds, token_file = token, transport = transport, now = 1000 }
    H.eq('one', (oauth.access_token(ctx)))
    H.eq('two', (oauth.access_token(ctx, true)))
    H.eq(true, (oauth.login(ctx)))
    H.eq(3, #calls)
  end)

  it('explains a key Google rejects and a key that cannot sign', function()
    local transport = fake({ { status = 400, body = { error = 'invalid_grant', error_description = 'Invalid JWT Signature.' } } })
    local token, err = oauth.access_token({ credentials_file = creds, token_file = tmpfile(), transport = transport, now = 1000 })
    H.eq(nil, token)
    H.ok(err:find('does not accept the service-account key', 1, true) and err:find('Invalid JWT Signature', 1, true), err)

    local broken = tmpfile(vim.json.encode(vim.tbl_extend('force', account, { private_key = 'not a key' })))
    local calls
    transport, calls = fake({})
    token, err = oauth.access_token({ credentials_file = broken, token_file = tmpfile(), transport = transport, now = 1000 })
    H.eq(nil, token)
    H.ok(err:find('could not sign', 1, true), err)
    H.eq(0, #calls)
    local ok
    ok, err = oauth.login({ credentials_file = broken, token_file = tmpfile(), transport = transport })
    H.eq(nil, ok)
    H.ok(err:find('could not sign', 1, true), err)
  end)
end)

describe('oauth login flow', function()
  local creds = tmpfile('{"client_id":"cid","client_secret":"sec"}')

  --- Run login with a scripted "browser". BROWSE(url, params) is called with
  --- the authorization URL and must hit the redirect address.
  local function login(browse, replies, timeout)
    local token = vim.fn.tempname() .. '.json'
    local transport, calls = fake(replies)
    local ok, err = oauth.login({
      credentials_file = creds,
      token_file = token,
      transport = transport,
      timeout_ms = timeout or 5000,
      open = function(url)
        local params = form(url:match('%?(.*)$'))
        vim.schedule(function() browse(url, params) end)
      end,
    })
    return ok, err, token, calls
  end

  local function visit(url)
    vim.system({ 'curl', '-s', '--max-time', '5', url }, { text = true })
  end

  it('completes: exchanges the code with the PKCE verifier and stores the tokens', function()
    local seen
    local ok, err, token, calls = login(function(_, params)
      seen = params
      visit(params.redirect_uri .. '/?state=' .. oauth.urlencode(params.state) .. '&code=the-code')
    end, { { body = { access_token = 'a1', refresh_token = 'r1', expires_in = 3600 } } })
    H.eq(true, ok, tostring(err))
    H.ok(seen.redirect_uri:match('^http://127%.0%.0%.1:%d+$'), seen.redirect_uri)
    local sent = form(calls[1].body)
    H.eq('authorization_code', sent.grant_type)
    H.eq('the-code', sent.code)
    H.eq(seen.redirect_uri, sent.redirect_uri)
    H.eq('cid', sent.client_id)
    -- the verifier sent must hash to the challenge shown to the browser
    local hex = vim.fn.sha256(sent.code_verifier)
    local bytes = hex:gsub('%x%x', function(h) return string.char(tonumber(h, 16)) end)
    H.eq(seen.code_challenge, (vim.base64.encode(bytes):gsub('+', '-'):gsub('/', '_'):gsub('=', '')))
    local stored = oauth.read_token(token)
    H.eq('r1', stored.refresh_token)
    H.eq('a1', stored.access_token)
    H.eq(384, uv.fs_stat(token).mode % 512)
  end)

  it('ignores a favicon request before the real redirect', function()
    local ok = login(function(_, params)
      visit(params.redirect_uri .. '/favicon.ico')
      vim.defer_fn(function()
        visit(params.redirect_uri .. '/?state=' .. oauth.urlencode(params.state) .. '&code=c')
      end, 200)
    end, { { body = { access_token = 'a', refresh_token = 'r', expires_in = 1 } } })
    H.eq(true, ok)
  end)

  it('fails when the user refuses access, storing nothing', function()
    local ok, err, token, calls = login(function(_, params)
      visit(params.redirect_uri .. '/?error=access_denied&state=' .. oauth.urlencode(params.state))
    end, {})
    H.eq(nil, ok)
    H.eq('authorization refused: access_denied', err)
    H.eq(0, #calls)
    H.eq(nil, uv.fs_stat(token))
  end)

  it('rejects a redirect with the wrong state (forged request)', function()
    local ok, err, token = login(function(_, params)
      visit(params.redirect_uri .. '/?state=forged&code=evil')
    end, {})
    H.eq(nil, ok)
    H.eq('state mismatch', err)
    H.eq(nil, uv.fs_stat(token))
  end)

  it('times out when the browser never comes back', function()
    local ok, err = login(function() end, {}, 300)
    H.eq(nil, ok)
    H.eq('timed out waiting for the browser', err)
  end)

  it('fails when Google rejects the code or returns no refresh token', function()
    local function go(reply)
      return login(function(_, params)
        visit(params.redirect_uri .. '/?state=' .. oauth.urlencode(params.state) .. '&code=c')
      end, { reply })
    end
    local ok, err, token = go({ status = 400, body = { error = 'invalid_grant', error_description = 'Bad Request' } })
    H.eq(nil, ok)
    H.eq('Bad Request', err)
    H.eq(nil, uv.fs_stat(token))
    ok, err = go({ body = { access_token = 'a', expires_in = 10 } })
    H.eq(nil, ok)
    H.eq('Google returned no refresh token', err)
  end)

  it('fails early without credentials', function()
    local ok, err = oauth.login({ credentials_file = vim.fn.tempname(), token_file = vim.fn.tempname(), transport = fake({}) })
    H.eq(nil, ok)
    H.ok(err:find('cannot read', 1, true))
  end)
end)

describe('http through curl', function()
  it('builds a curl config with quoting, sorted headers and the body', function()
    local config = http.curl_config({
      method = 'PATCH',
      url = 'https://example.com/a?b=c',
      headers = { ['If-Match'] = '"abc"', Authorization = 'Bearer tok' },
      body = '{"summary":"say \\"hi\\"\\n"}',
    })
    H.ok(config:find('request = "PATCH"', 1, true))
    H.ok(config:find('url = "https://example.com/a?b=c"', 1, true))
    H.ok(config:find('header = "If-Match: \\"abc\\""', 1, true), config)
    H.ok(config:find('header = "Authorization: Bearer tok"', 1, true) < config:find('header = "If-Match', 1, true))
    H.ok(config:find('data-binary = "{\\"summary\\":\\"say \\\\\\"hi\\\\\\"\\\\n\\"}"', 1, true), config)
  end)

  it('parses curl output into status and body', function()
    H.eq({ status = 200, body = '{"a":1}' }, http.parse_output('{"a":1}\n200'))
    H.eq({ status = 204, body = '' }, http.parse_output('\n204'))
    H.eq({ status = 404, body = 'line1\nline2' }, http.parse_output('line1\nline2\n404'))
    H.eq(nil, (http.parse_output('')))
    H.eq(nil, (http.parse_output(nil)))
  end)

  it('performs a real request against a local server: method, headers and body arrive intact', function()
    local server = uv.new_tcp()
    server:bind('127.0.0.1', 0)
    local port = server:getsockname().port
    local received = ''
    server:listen(4, function()
      local client = uv.new_tcp()
      server:accept(client)
      client:read_start(function(_, chunk)
        if not chunk then return end
        received = received .. chunk
        local head, body = received:match('^(.-)\r\n\r\n(.*)$')
        local length = head and tonumber(head:match('[Cc]ontent%-[Ll]ength: (%d+)'))
        if head and #body >= (length or 0) then
          local reply = '{"id":"ev1","etag":"\\"e1\\""}'
          client:write(('HTTP/1.1 200 OK\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s'):format(#reply, reply), function()
            client:close()
          end)
        end
      end)
    end)
    local body = '{"summary":"Jantar — \\"São João\\"","n":"a\\nb"}'
    local res, err = http.request({
      method = 'PATCH',
      url = ('http://127.0.0.1:%d/calendars/x/events/y'):format(port),
      headers = { Authorization = 'Bearer secret-token', ['If-Match'] = '"etag-1"', ['Content-Type'] = 'application/json' },
      body = body,
    })
    server:close()
    H.ok(res, tostring(err))
    H.eq(200, res.status)
    H.eq({ id = 'ev1', etag = '"e1"' }, vim.json.decode(res.body))
    H.ok(received:find('^PATCH /calendars/x/events/y HTTP/1%.1'), received)
    H.ok(received:find('Authorization: Bearer secret-token', 1, true))
    H.ok(received:find('If-Match: "etag-1"', 1, true))
    H.eq(body, received:match('\r\n\r\n(.*)$'))
  end)

  it('reports an unreachable server as a network error', function()
    local res, err = http.request({ method = 'GET', url = 'http://127.0.0.1:1/' })
    H.eq(nil, res)
    H.ok(err:find('network error', 1, true), err)
  end)
end)
