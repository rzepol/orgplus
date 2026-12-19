-- Attachments (Emacs: org-attach, C-c C-a). Files that belong to an entry
-- are kept in a directory of their own: the one its `DIR` property names,
-- or one made from its `ID` below `org_attach_id_dir` (`data/` beside the
-- org file): `data/0f/1e2d3c-…` for the ID `0f1e2d3c-…`. An entry with
-- attachments carries the tag ATTACH.
local config = require('orgmode.config')
local Promise = require('orgmode.utils.promise')
local Input = require('orgmode.ui.input')
local Menu = require('orgmode.ui.menu')
local utils = require('orgmode.utils')

local M = {}

---The directory names an ID can stand for, as in Emacs: first two characters
---and the rest (UUIDs), first six and the rest (timestamp IDs), and a
---fallback for short IDs.
---@param id string
---@return string[]
function M.id_paths(id)
  local paths = {}
  if #id > 2 then
    table.insert(paths, id:sub(1, 2) .. '/' .. id:sub(3))
  end
  if #id > 6 then
    table.insert(paths, id:sub(1, 6) .. '/' .. id:sub(7))
  end
  table.insert(paths, '__/' .. id:sub(1, 1) .. '/' .. id)
  return paths
end

local function is_dir(path)
  local stat = vim.uv.fs_stat(path)
  return stat ~= nil and stat.type == 'directory'
end

---@param headline OrgHeadline
---@return string
local function file_dir(headline)
  return vim.fs.dirname(vim.fs.normalize(headline.file.filename))
end

local function absolute(path, base)
  if path:sub(1, 1) == '~' then
    path = vim.fn.expand(path)
  elseif path:sub(1, 1) ~= '/' then
    path = base .. '/' .. path
  end
  return (vim.fs.normalize(path):gsub('/$', ''))
end

---Does the entry take the attachment directory of an entry above it?
local function inherits()
  local setting = config.org_attach_use_inheritance
  if setting == 'selective' or setting == nil then
    return config.org_use_property_inheritance == true
  end
  return setting == true
end

---The attachment directory of the entry, nil when it has neither a `DIR`
---nor an `ID` property. The directory need not exist.
---@param headline OrgHeadline
---@return string | nil
function M.dir(headline)
  local inherit = inherits()
  local dir = headline:get_property('DIR', inherit)
  local base = file_dir(headline)
  if dir and vim.trim(dir) ~= '' then
    return absolute(vim.trim(dir), base)
  end
  local id = headline:get_property('ID', inherit)
  id = id and vim.trim(id)
  if not id or id == '' then
    return nil
  end
  local root = absolute(config.org_attach_id_dir or 'data/', base)
  local paths = M.id_paths(id)
  -- one that is there already wins over the first
  for _, path in ipairs(paths) do
    if is_dir(root .. '/' .. path) then
      return root .. '/' .. path
    end
  end
  return root .. '/' .. paths[1]
end

---The directory, made when it is missing; the entry gets an ID when it has
---neither `DIR` nor `ID`.
---@param headline OrgHeadline
---@return string
function M.dir_get_create(headline)
  local dir = M.dir(headline)
  if not dir then
    headline:id_get_or_create()
    headline = headline:refresh() or headline
    dir = assert(M.dir(headline))
  end
  vim.fn.mkdir(dir, 'p')
  return dir
end

---Names of the attached files, sorted; names starting with a dot and
---backup files (`~`) are left out, as in Emacs.
---@param dir string | nil
---@return string[]
function M.files(dir)
  local names = {}
  if not dir or not is_dir(dir) then
    return names
  end
  for name, kind in vim.fs.dir(dir) do
    if not name:match('^%.') and not name:match('~$') and kind ~= 'directory' then
      table.insert(names, name)
    end
  end
  table.sort(names)
  return names
end

---Give the entry the tag ATTACH, or take it away.
---@param headline OrgHeadline
---@param on boolean
function M.tag(headline, on)
  local name = config.org_attach_auto_tag
  if not name or name == '' then
    return
  end
  local tags, found = {}, false
  for _, tag in ipairs(headline:get_own_tags()) do
    if tag == name then
      found = true
    else
      table.insert(tags, tag)
    end
  end
  if on == found then
    return
  end
  if on then
    table.insert(tags, name)
  end
  headline:set_tags(#tags > 0 and (':%s:'):format(table.concat(tags, ':')) or '')
end

---Attach FILE to the entry.
---@param headline OrgHeadline
---@param file string
---@param method? 'cp' | 'mv' | 'ln' | 'lns'
---@return string | nil target, string | nil error
function M.attach(headline, file, method)
  method = method or config.org_attach_method or 'cp'
  file = absolute(file, vim.fn.getcwd())
  local stat = vim.uv.fs_stat(file)
  if not stat then
    return nil, 'No such file: ' .. file
  end
  if stat.type == 'directory' then
    return nil, 'Not a file: ' .. file
  end
  local dir = M.dir_get_create(headline)
  local target = dir .. '/' .. vim.fs.basename(file)
  local ok, err
  if method == 'mv' then
    ok, err = vim.uv.fs_rename(file, target)
    if not ok then
      -- another file system: copy, then remove
      ok, err = vim.uv.fs_copyfile(file, target)
      if ok then
        vim.uv.fs_unlink(file)
      end
    end
  elseif method == 'ln' then
    ok, err = vim.uv.fs_link(file, target)
  elseif method == 'lns' then
    ok, err = vim.uv.fs_symlink(file, target)
  else
    ok, err = vim.uv.fs_copyfile(file, target)
  end
  if not ok then
    return nil, tostring(err)
  end
  M.tag(headline:refresh() or headline, true)
  return target, nil
end

---Remove one attachment.
---@return boolean
function M.delete_one(headline, name)
  local dir = M.dir(headline)
  if not dir or name == '' or name:find('/', 1, true) then
    return false
  end
  local ok = vim.uv.fs_unlink(dir .. '/' .. name)
  return ok and true or false
end

---Remove every attachment and the directory; the tag goes.
---@return integer removed
function M.delete_all(headline)
  local dir = M.dir(headline)
  if not dir or not is_dir(dir) then
    M.tag(headline, false)
    return 0
  end
  local count = #M.files(dir)
  vim.fn.delete(dir, 'rf')
  M.tag(headline, false)
  return count
end

---Make the tag say what is on disk: after files were added or removed
---outside (Emacs: org-attach-sync). An empty directory is removed.
---@return integer files
function M.sync(headline)
  local dir = M.dir(headline)
  local count = #M.files(dir)
  if dir and is_dir(dir) and count == 0 and vim.tbl_isempty(vim.fn.readdir(dir)) then
    vim.fn.delete(dir, 'd')
  end
  M.tag(headline, count > 0)
  return count
end

---Name a directory for the attachments of the entry (its `DIR` property).
---Files already attached move there.
---@param headline OrgHeadline
---@param dir string | nil nil forgets the directory: back to the one of the ID
---@return string | nil new_dir
function M.set_directory(headline, dir)
  local old = M.dir(headline)
  headline:set_property('DIR', dir)
  headline = headline:refresh() or headline
  local new = M.dir(headline)
  if not new and old and #M.files(old) > 0 then
    headline:id_get_or_create()
    headline = headline:refresh() or headline
    new = M.dir(headline)
  end
  if old and new and old ~= new and is_dir(old) then
    local names = M.files(old)
    if #names > 0 then
      vim.fn.mkdir(new, 'p')
      for _, name in ipairs(names) do
        if not vim.uv.fs_rename(old .. '/' .. name, new .. '/' .. name) then
          if vim.uv.fs_copyfile(old .. '/' .. name, new .. '/' .. name) then
            vim.uv.fs_unlink(old .. '/' .. name)
          end
        end
      end
    end
    if vim.tbl_isempty(vim.fn.readdir(old)) then
      vim.fn.delete(old, 'd')
    end
  end
  return new
end

---The file an `attachment:` link names, for the entry it is written in.
---@param headline OrgHeadline | nil
---@param path string the link without `attachment:`
---@return string | nil
function M.expand(headline, path)
  local dir = headline and M.dir(headline)
  if not dir then
    return nil
  end
  path = path:gsub('::.*$', '')
  return dir .. '/' .. path
end

-- What opens a file or a directory outside Neovim; replaced in tests.
M._open = function(path)
  vim.ui.open(path)
end

local function current_headline()
  return require('orgmode').files:get_closest_headline_or_nil()
end

local function info(message)
  utils.echo_info(message)
end

local function complete_names(names)
  return function(arg_lead)
    return vim.tbl_filter(function(name)
      return name:sub(1, #arg_lead) == arg_lead
    end, names)
  end
end

---Ask which attachment, unless there is only one.
local function choose(headline, prompt)
  local names = M.files(M.dir(headline))
  if #names == 0 then
    info('The entry has no attachments')
    return Promise.resolve(nil)
  end
  if #names == 1 then
    return Promise.resolve(names[1])
  end
  return Input.open(prompt, '', complete_names(names)):next(function(name)
    if not name or name == '' then
      return nil
    end
    if not vim.tbl_contains(names, name) then
      info('No attachment named ' .. name)
      return nil
    end
    return name
  end)
end

---The commands of the menu, by name.
M.commands = {}

local function attach_with(method)
  return function(headline)
    return Input.open(('File to attach (%s): '):format(method or config.org_attach_method or 'cp'), '', 'file'):next(function(file)
      if not file or vim.trim(file) == '' then
        return
      end
      local target, err = M.attach(headline, vim.trim(file), method)
      if not target then
        return utils.echo_warning(err)
      end
      info(('File "%s" is now an attachment'):format(vim.fs.basename(target)))
    end)
  end
end

function M.url_name(url)
  local path = url:match('^https?://[^/?#]+(/[^?#]*)')
  local name = path and path:match('/([^/]+)$')
  if name then
    return vim.uri_decode(name)
  end
end

-- Download before creating any directories. Never write through a symlink
-- or replace an existing attachment, even if it appeared during the request.
function M.attach_url(headline, url, name)
  name = name or M.url_name(url)
  if not name or name == '' or name:find('[/\\%c]') or name:sub(1, 1) == '.' or name:sub(-1) == '~' then
    return Promise.reject('Expected a visible attachment filename without a path')
  end
  local buf = vim.api.nvim_get_current_buf()
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  return require('orgmode.org.download').get(url, 32 * 1024 * 1024):next(function(bytes)
    if vim.api.nvim_get_current_buf() ~= buf or vim.api.nvim_buf_get_changedtick(buf) ~= tick then
      error('The entry changed or its buffer was left during download', 0)
    end
    local target = M.dir_get_create(headline) .. '/' .. name
    local fd, err = vim.uv.fs_open(target, 'wx', 384)
    if not fd then
      error(err, 0)
    end
    local written, problem = vim.uv.fs_write(fd, bytes, 0)
    local closed, close_error = vim.uv.fs_close(fd)
    if written ~= #bytes or not closed then
      vim.uv.fs_unlink(target)
      error(problem or close_error or 'Incomplete download', 0)
    end
    M.tag(headline:refresh() or headline, true)
    return target
  end)
end

function M.commands.url(headline)
  return Input.open('URL to attach: ', '')
    :next(function(url)
      if not url or url == '' then
        return
      end
      return Input.open('Save attachment as: ', M.url_name(url) or ''):next(function(name)
        if not name or name == '' then
          return
        end
        return M.attach_url(headline, url, name):next(function(target)
          info('Attached ' .. target)
        end)
      end)
    end)
    :catch(function(err)
      utils.echo_warning(tostring(err))
    end)
end

M.commands.attach = attach_with(nil)
M.commands.attach_cp = attach_with('cp')
M.commands.attach_mv = attach_with('mv')
M.commands.attach_ln = attach_with('ln')
M.commands.attach_lns = attach_with('lns')

---Attach the file of another buffer.
function M.commands.buffer(headline)
  local names = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_get_name(buf)
    if vim.bo[buf].buflisted and name ~= '' and vim.uv.fs_stat(name) and name ~= headline.file.filename then
      table.insert(names, name)
    end
  end
  if #names == 0 then
    return info('No other buffer has a file')
  end
  return Input.open('Buffer whose file to attach: ', '', complete_names(names)):next(function(file)
    if not file or file == '' then
      return
    end
    local target, err = M.attach(headline, file, 'cp')
    if not target then
      return utils.echo_warning(err)
    end
    info(('File "%s" is now an attachment'):format(vim.fs.basename(target)))
  end)
end

---A new, empty attachment, opened to write.
function M.commands.new(headline)
  return Input.open('New attachment named: ', ''):next(function(name)
    if not name or vim.trim(name) == '' then
      return
    end
    name = vim.trim(name)
    if name:find('/', 1, true) then
      return utils.echo_warning('A name, not a path')
    end
    local dir = M.dir_get_create(headline)
    M.tag(headline:refresh() or headline, true)
    vim.cmd.split(vim.fn.fnameescape(dir .. '/' .. name))
  end)
end

function M.commands.sync(headline)
  local count = M.sync(headline)
  info(count == 0 and 'The entry has no attachments' or ('%d attachment%s'):format(count, count == 1 and '' or 's'))
end

function M.commands.open(headline)
  return choose(headline, 'Open attachment: '):next(function(name)
    if name then
      M._open(M.dir(headline) .. '/' .. name)
    end
  end)
end

function M.commands.open_in_nvim(headline)
  return choose(headline, 'Open attachment here: '):next(function(name)
    if name then
      vim.cmd.split(vim.fn.fnameescape(M.dir(headline) .. '/' .. name))
    end
  end)
end

function M.commands.reveal(headline)
  M._open(M.dir_get_create(headline))
end

function M.commands.reveal_in_nvim(headline)
  vim.cmd.split(vim.fn.fnameescape(M.dir_get_create(headline)))
end

function M.commands.delete_one(headline)
  return choose(headline, 'Delete attachment: '):next(function(name)
    if not name then
      return
    end
    if vim.fn.confirm(('Delete the attachment "%s"?'):format(name), '&Yes\n&No', 2) ~= 1 then
      return
    end
    if M.delete_one(headline, name) then
      M.sync(headline)
      info(('Deleted "%s"'):format(name))
    end
  end)
end

function M.commands.delete_all(headline)
  local count = #M.files(M.dir(headline))
  if count == 0 then
    M.tag(headline, false)
    return info('The entry has no attachments')
  end
  if vim.fn.confirm(('Delete all %d attachments of this entry?'):format(count), '&Yes\n&No', 2) ~= 1 then
    return
  end
  M.delete_all(headline)
  info(('Deleted %d attachment%s'):format(count, count == 1 and '' or 's'))
end

function M.commands.set_directory(headline)
  return Input.open('Attachment directory: ', headline:get_property('DIR', false) or '', 'dir'):next(function(dir)
    if not dir or vim.trim(dir) == '' then
      return
    end
    info('Attachments are kept in ' .. tostring(M.set_directory(headline, vim.trim(dir))))
  end)
end

function M.commands.unset_directory(headline)
  if not headline:get_property('DIR', false) then
    return info('The entry names no attachment directory')
  end
  local new = M.set_directory(headline, nil)
  info(new and ('Attachments are kept in ' .. new) or 'The directory is forgotten')
end

---The menu: key, command, what it says.
M.menu = {
  { 'a', 'attach', 'Attach a file (copy, unless org_attach_method says otherwise)' },
  { 'c', 'attach_cp', 'Attach a copy of a file' },
  { 'm', 'attach_mv', 'Attach a file by moving it' },
  { 'l', 'attach_ln', 'Attach a file as a hard link' },
  { 'y', 'attach_lns', 'Attach a file as a symbolic link' },
  { 'b', 'buffer', "Attach the file of another buffer" },
  { 'u', 'url', 'Attach from an HTTP or HTTPS URL' },
  { 'n', 'new', 'Make a new attachment and edit it' },
  { 'z', 'sync', 'Bring the ATTACH tag in line with the directory' },
  { 'o', 'open', 'Open an attachment with the system' },
  { 'O', 'open_in_nvim', 'Open an attachment in Neovim' },
  { 'f', 'reveal', 'Open the attachment directory with the system' },
  { 'F', 'reveal_in_nvim', 'Open the attachment directory in Neovim' },
  { 'd', 'delete_one', 'Delete one attachment' },
  { 'D', 'delete_all', 'Delete all attachments' },
  { 's', 'set_directory', 'Name the directory for the attachments (DIR property)' },
  { 'S', 'unset_directory', 'Forget that directory' },
}

---Run a command of the menu on the entry at the cursor.
---@param name string
function M.run(name)
  local headline = current_headline()
  if not headline then
    return utils.echo_warning('No entry at the cursor')
  end
  return M.commands[name](headline)
end

---The attach menu (Emacs: C-c C-a).
function M.dispatch()
  local headline = current_headline()
  if not headline then
    return utils.echo_warning('No entry at the cursor')
  end
  local dir = M.dir(headline)
  local count = #M.files(dir)
  local title = dir and ('Attachments (%d) in %s'):format(count, vim.fn.fnamemodify(dir, ':~')) or 'No attachment directory yet'
  local menu = Menu:new({ title = title, prompt = 'Attach' })
  for _, item in ipairs(M.menu) do
    menu:add_option({
      label = item[3],
      key = item[1],
      action = function()
        return M.run(item[2])
      end,
    })
  end
  menu:add_option({ label = 'Quit', key = 'q' })
  menu:add_separator({ icon = ' ', length = 1 })
  return menu:open()
end

---Link type for `attachment:name`.
local Link = {}
Link.__index = Link

function Link:get_name()
  return 'attachment'
end

function Link:follow(link)
  local path = link:match('^attachment:(.+)$')
  if not path then
    return false
  end
  local file = M.expand(current_headline(), path)
  if not file then
    utils.echo_warning('The entry has no attachment directory')
    return true
  end
  if not vim.uv.fs_stat(file) then
    utils.echo_warning('No such attachment: ' .. file)
    return true
  end
  local document = require('orgmode.org.links.types.document')
  local ext = (file:match('%.(%w+)$') or ''):lower()
  if document.extensions and document.extensions[ext] then
    M._open(file)
  else
    vim.cmd.edit(vim.fn.fnameescape(file))
  end
  return true
end

---@param context OrgCompletionContext | string
function Link:autocomplete(context)
  local base = type(context) == 'table' and context.base or context
  local lead = type(base) == 'string' and base:match('^attachment:(.*)$')
  if not lead then
    return {}
  end
  local out = {}
  local headline = current_headline()
  for _, name in ipairs(M.files(headline and M.dir(headline))) do
    if name:sub(1, #lead) == lead then
      table.insert(out, 'attachment:' .. name)
    end
  end
  return out
end

M.link = setmetatable({}, Link)

return M
