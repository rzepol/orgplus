-- org-protocol: links that another program (a browser bookmark, mostly)
-- hands over to store a link, to capture, or to open a source file.
--
--   org-protocol://store-link?url=URL&title=TITLE
--   org-protocol://capture?template=w&url=URL&title=TITLE&body=TEXT
--   org-protocol://open-source?url=URL
--
-- Emacs receives these through emacsclient. Here `:OrgplusProtocol {link}`
-- takes one, and a running Neovim can be handed one from outside:
--   nvim --server ADDRESS --remote-expr \
--     "v:lua.require'orgmode.org.protocol'.handle('LINK')"
local config = require('orgmode.config')

local M = {}

local function decode(text)
  return (text:gsub('%%(%x%x)', function(hex)
    return string.char(tonumber(hex, 16))
  end))
end

--- "http:/host" as browsers sometimes hand it over becomes "http://host".
function M.sanitize(uri)
  return (uri:gsub('^(%a[%w+.-]*):/+', function(scheme)
    return scheme:lower() == 'file' and (scheme .. ':///') or (scheme .. '://')
  end, 1))
end

---Read an org-protocol link.
---@param link string
---@return { protocol: string, params: table<string, string>, values: string[] }? parsed, string? err
function M.parse(link)
  local rest = link:match('^org%-protocol:/+(.*)$')
  if not rest then
    return nil, 'not an org-protocol link'
  end
  local protocol, tail = rest:match('^([%w%-_]+)(.*)$')
  if not protocol then
    return nil, 'no protocol named in the link'
  end
  local params, values = {}, {}
  if tail:sub(1, 1) == '?' or tail:match('^/%?') then
    local query = tail:gsub('^/?%?', ''):gsub('%+', ' ')
    for _, pair in ipairs(vim.split(query, '&', { plain = true })) do
      local name, value = pair:match('^([^=]*)=?(.*)$')
      if name and name ~= '' then
        params[name] = decode(value)
      end
    end
  else
    -- the old style: values between slashes, in an order the protocol knows
    tail = tail:gsub('^:?/+', '')
    if tail ~= '' then
      for _, value in ipairs(vim.split(tail, '/', { plain = true })) do
        table.insert(values, decode(value))
      end
    end
  end
  return { protocol = protocol, params = params, values = values }
end

--- Give the values of an old-style link their names.
local function assign(parsed, order)
  if next(parsed.params) then
    return parsed.params
  end
  local out = {}
  local values = vim.deepcopy(parsed.values)
  for _, name in ipairs(order) do
    out[name] = table.remove(values, 1)
  end
  while #values > 1 do
    local name = table.remove(values, 1)
    out[name] = table.remove(values, 1)
  end
  return out
end

M.handlers = {}

--- Store a link, for `org_insert_link` to offer; the address also goes
--- into the unnamed register.
M.handlers['store-link'] = function(parsed)
  local params = assign(parsed, { 'url', 'title' })
  if not params.url or params.url == '' then
    return nil, 'store-link: no url'
  end
  local url = M.sanitize(params.url)
  local title = params.title or ''
  local org = require('orgmode')
  org.links.stored_links[url] = title ~= '' and title or url
  vim.fn.setreg('"', url)
  vim.notify(('[orgplus] link stored: %s'):format(title ~= '' and title or url))
  return true
end

--- Capture with what the link carries: %a or %:annotation the link,
--- %:link its address, %:description its title, %i the text.
M.handlers.capture = function(parsed)
  local params = parsed.params
  if not next(params) then
    local order = (parsed.values[1] and #parsed.values[1] == 1) and { 'template', 'url', 'title', 'body' } or { 'url', 'title', 'body' }
    params = assign(parsed, order)
  end
  local url = params.url and params.url ~= '' and M.sanitize(params.url) or nil
  local title = params.title or ''
  local annotation = title
  if url then
    annotation = title:match('%S') and ('[[%s][%s]]'):format(url, title) or ('[[%s]]'):format(url)
  end
  local org = require('orgmode')
  if url then
    org.links.stored_links[url] = title ~= '' and title or url
  end
  local info = vim.tbl_extend('keep', {
    type = url and url:match('^(%a+):') or nil,
    link = url or '',
    description = title,
    annotation = annotation,
    initial = params.body or '',
  }, params)
  local key = params.template or config.org_protocol_default_template_key
  org.capture:with_link(info, key)
  return true
end

--- Open the local file a page was made from, by `org_protocol_project_alist`.
M.handlers['open-source'] = function(parsed)
  local params = assign(parsed, { 'url' })
  if not params.url or params.url == '' then
    return nil, 'open-source: no url'
  end
  local url = M.sanitize(params.url):gsub('[?#].*$', '')
  local names = vim.tbl_keys(config.org_protocol_project_alist or {})
  table.sort(names)
  for _, name in ipairs(names) do
    local project = config.org_protocol_project_alist[name]
    local base = project.base_url
    if base and url:sub(1, #base) == base then
      local path = url:sub(#base + 1)
      local online, working = project.online_suffix or '.html', project.working_suffix or '.org'
      if path == '' or path:sub(-1) == '/' then
        path = path .. 'index' .. online
      end
      if path:sub(-#online) == online then
        path = path:sub(1, -#online - 1) .. working
      end
      local file = vim.fs.normalize(vim.fn.expand(project.working_directory or '.') .. '/' .. path)
      if vim.uv.fs_stat(file) then
        vim.cmd('edit ' .. vim.fn.fnameescape(file))
        return true
      end
      return nil, ('open-source: %s does not exist'):format(file)
    end
  end
  return nil, 'open-source: no project of org_protocol_project_alist has this address'
end

---Act on an org-protocol link.
---@param link string
---@return boolean? done, string? err
function M.handle(link)
  local parsed, err = M.parse(link)
  if not parsed then
    vim.notify('[orgplus] ' .. err, vim.log.levels.WARN)
    return nil, err
  end
  local handler = M.handlers[parsed.protocol]
  local own = (config.org_protocol_protocol_alist or {})[parsed.protocol]
  if own then
    handler = function(p)
      return own(next(p.params) and p.params or p.values, p)
    end
  end
  if not handler then
    err = ('no handler for the protocol "%s"'):format(parsed.protocol)
    vim.notify('[orgplus] ' .. err, vim.log.levels.WARN)
    return nil, err
  end
  local done, failed = handler(parsed)
  if not done and failed then
    vim.notify('[orgplus] ' .. failed, vim.log.levels.WARN)
  end
  return done, failed
end

return M
