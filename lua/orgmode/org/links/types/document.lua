-- Links to documents that Neovim cannot show (PDF and the like): opened in an
-- external viewer, at the page the link names.
--
--   [[docview:~/scores/texts.pdf::101][BWV 4]]    Emacs' doc-view link, page 101
--   [[pdf:~/scores/texts.pdf::101]]               pdf-tools' form
--   [[file:~/scores/texts.pdf::101]]              a file link to a document
--   [[~/scores/texts.pdf]]
local M = {}

M.config = {
  -- nil: the desktop's default PDF application when it is one of `viewers`,
  -- otherwise the first of them that is installed, otherwise the system opener
  -- (which cannot go to a page).
  -- A name from `viewers`, or a command such as
  -- { 'zathura', '-P', '{page}', '{file}' }.
  viewer = nil,
}

-- File types handed to a viewer. Anything else is left to the other link types.
M.extensions = { pdf = true, ps = true, eps = true, djvu = true, dvi = true, epub = true, xps = true, cbz = true }

-- Link types that always mean "a document, optionally with ::page".
local protocols = { docview = true, pdf = true, pdfview = true }

--- Command line of each known viewer; `page` may be nil.
M.viewers = {
  zathura = function(file, page)
    return page and { 'zathura', '-P', tostring(page), file } or { 'zathura', file }
  end,
  okular = function(file, page)
    -- --unique: later links reuse the window instead of opening another.
    return page and { 'okular', '--unique', '-p', tostring(page), file } or { 'okular', '--unique', file }
  end,
  evince = function(file, page)
    return page and { 'evince', '-i', tostring(page), file } or { 'evince', file }
  end,
  mupdf = function(file, page)
    return page and { 'mupdf', file, tostring(page) } or { 'mupdf', file }
  end,
  sioyek = function(file, page)
    return page and { 'sioyek', '--page', tostring(page), file } or { 'sioyek', file }
  end,
}
-- Order tried when the desktop default is not a known viewer.
M.viewer_order = { 'zathura', 'okular', 'evince', 'sioyek', 'mupdf' }

-- Replaced in tests.
M._executable = function(name)
  return vim.fn.executable(name) == 1
end
M._desktop_default = function()
  if vim.fn.executable('xdg-mime') ~= 1 then
    return nil
  end
  local res = vim.system({ 'xdg-mime', 'query', 'default', 'application/pdf' }, { text = true }):wait()
  return res.code == 0 and vim.trim(res.stdout or '') or nil
end
M._spawn = function(cmd)
  vim.system(cmd, { detach = true })
end
M._open = function(file)
  vim.ui.open(file)
end

--- Split a link into file and page.
---@param link string the link target, without brackets
---@param base_dir? string directory relative paths start from
---@return { file: string, page?: integer } | nil nil when the link is not a document
function M.parse(link, base_dir)
  local protocol, rest = link:match('^(%w+):(.*)$')
  if protocol and not protocols[protocol] and protocol ~= 'file' then
    return nil
  end
  local path = protocol and rest or link
  local target
  local at = path:find('::', 1, true)
  if at then
    path, target = path:sub(1, at - 1), path:sub(at + 2)
  end
  path = vim.trim(path)
  if path == '' then
    return nil
  end

  local ext = (path:match('%.(%w+)$') or ''):lower()
  if not protocols[protocol or ''] then
    -- Without a protocol only an explicit path is a file (as in Org).
    if not protocol and not (path:match('^~?/') or path:match('^%.%.?/')) then
      return nil
    end
    if not M.extensions[ext] then
      return nil
    end
  end

  if path:sub(1, 1) == '~' then
    path = vim.fn.expand(path)
  elseif path:sub(1, 1) ~= '/' then
    path = (base_dir or vim.fn.expand('%:p:h')) .. '/' .. path
  end
  path = vim.fs.normalize(path)

  local page = target and tonumber(vim.trim(target):match('^%d+$'))
  if page and page < 1 then
    page = nil
  end
  return { file = path, page = page }
end

local default_viewer -- cached name, or false for "none"

function M.clear_cache()
  default_viewer = nil
end

--- Name of the viewer used when none is configured, or nil.
function M.detect()
  if default_viewer == nil then
    default_viewer = false
    local desktop = (M._desktop_default() or ''):lower()
    for _, name in ipairs(M.viewer_order) do
      if desktop:find(name, 1, true) and M._executable(name) then
        default_viewer = name
        break
      end
    end
    if not default_viewer then
      for _, name in ipairs(M.viewer_order) do
        if M._executable(name) then
          default_viewer = name
          break
        end
      end
    end
  end
  return default_viewer or nil
end

--- The command that shows FILE at PAGE, or nil when only the system opener is left.
---@return string[] | nil
function M.command(file, page)
  local viewer = M.config.viewer
  if type(viewer) == 'table' then
    local cmd, has_file = {}, false
    for _, arg in ipairs(viewer) do
      has_file = has_file or arg:find('{file}', 1, true) ~= nil
      arg = arg:gsub('{file}', function()
        return file
      end)
      arg = arg:gsub('{page}', tostring(page or 1))
      table.insert(cmd, arg)
    end
    if not has_file then
      table.insert(cmd, file)
    end
    return cmd
  end
  local name = viewer or M.detect()
  if not name then
    return nil
  end
  local build = M.viewers[name]
  if build then
    return build(file, page)
  end
  -- An unknown program name: run it on the file.
  return { name, file }
end

local function warn(msg)
  vim.notify('[orgplus] ' .. msg, vim.log.levels.WARN)
end

--- Follow LINK if it names a document. Returns true when it was handled
--- (also when the file is missing: no other link type could do better).
---@param link string
---@return boolean
function M.follow(link)
  local doc = M.parse(link)
  if not doc then
    return false
  end
  if not vim.uv.fs_stat(doc.file) then
    warn('no such file: ' .. doc.file)
    return true
  end
  local cmd = M.command(doc.file, doc.page)
  if not cmd then
    if doc.page then
      warn('no known PDF viewer found; opening without going to page ' .. doc.page)
    end
    M._open(doc.file)
    return true
  end
  if not M._executable(cmd[1]) then
    warn(('viewer "%s" is not installed'):format(cmd[1]))
    return true
  end
  M._spawn(cmd)
  return true
end

--- The link type, registered with the built-in ones (orgmode.org.links).
M.source = {
  get_name = function()
    return 'document'
  end,
  follow = function(_, link)
    return M.follow(link)
  end,
  autocomplete = function()
    return {}
  end,
}

return M
