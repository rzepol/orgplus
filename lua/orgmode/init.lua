_G.orgmode = _G.orgmode or {}
_G.Org = _G.Org or {}
---@type Org | nil
local instance = nil

local auto_instance_keys = {
  files = true,
  agenda = true,
  capture = true,
  clock = true,
  org_mappings = true,
  notifications = true,
  completion = true,
  links = true,
}

---@class Org
---@field initialized boolean
---@field setup_called boolean
---@field files OrgFiles
---@field highlighter OrgHighlighter
---@field buffers OrgBuffers
---@field agenda OrgAgenda
---@field capture OrgCapture
---@field clock OrgClock
---@field completion OrgCompletion
---@field org_mappings OrgMappings
---@field notifications OrgNotifications
---@field links OrgLinks
local Org = {}
setmetatable(Org, {
  __index = function(tbl, key)
    if auto_instance_keys[key] then
      Org.instance()
    end
    return rawget(tbl, key)
  end,
})

function Org:new()
  require('orgmode.org.global')(self)
  self.initialized = false
  self.setup_called = false
  self:setup_autocmds()
  require('orgmode.config'):setup_ts_predicates()
  return self
end

function Org:init()
  if self.initialized then
    return
  end
  self.buffers = require('orgmode.state.buffers').init()
  require('orgmode.events').init()
  self.highlighter = require('orgmode.colors.highlighter'):new()
  require('orgmode.colors.highlights').define_highlights()
  self.files = require('orgmode.files'):new({
    paths = require('orgmode.config').org_agenda_files,
  })
  -- Load the agenda files in the background, so that opening a single org file
  -- is not blocked by it. Anything that needs all files waits via `ensure_loaded`.
  self.files:load()
  self.links = require('orgmode.org.links'):new({ files = self.files })
  self.agenda = require('orgmode.agenda'):new({
    files = self.files,
    links = self.links,
  })
  self.capture = require('orgmode.capture'):new({
    files = self.files,
  })
  self.completion = require('orgmode.org.autocompletion'):new({ files = self.files, links = self.links })
  self.org_mappings = require('orgmode.org.mappings'):new({
    capture = self.capture,
    agenda = self.agenda,
    files = self.files,
    links = self.links,
    completion = self.completion,
  })
  self.clock = require('orgmode.clock'):new({
    files = self.files,
  })
  self.statusline_debounced = require('orgmode.utils').debounce('statusline', function()
    return self.clock:get_statusline()
  end, 300)
  self.initialized = true
end

---@param file? string
function Org:reload(file)
  self:init()
  return self.files:reload(file)
end

function Org:setup_autocmds()
  local org_augroup = vim.api.nvim_create_augroup('orgmode_nvim', { clear = true })
  require('orgmode.files.disk').track(org_augroup)
  vim.api.nvim_create_autocmd('BufWinEnter', {
    pattern = { '*.org', '*.org_archive' },
    group = org_augroup,
    callback = function(event)
      if not vim.bo[event.buf].filetype or vim.bo[event.buf].filetype == '' then
        vim.bo[event.buf].filetype = 'org'
      end
    end,
  })
  vim.api.nvim_create_autocmd('BufWritePost', {
    pattern = { '*.org', '*.org_archive' },
    group = org_augroup,
    callback = function(event)
      self:reload(vim.fn.fnamemodify(event.file, ':p'))
    end,
  })
  -- A Lua autocmd error alone is suppressed by :silent! write. A Vimscript
  -- exception aborts that write too. Keep the error text out of Ex commands.
  function _G.orgmode.before_save(buf)
    if require('orgmode.config').org_crypt_use_before_save then
      local ok, err = pcall(function()
        require('orgmode.org.crypt').before_save(buf)
      end)
      if not ok then
        return tostring(err)
      end
    end
    return ''
  end
  vim.api.nvim_create_autocmd('BufWritePre', {
    pattern = { '*.org', '*.org_archive' },
    group = org_augroup,
    command = [[let b:org_write_error = v:lua.orgmode.before_save(bufnr()) | if !empty(b:org_write_error) | throw b:org_write_error | endif]],
  })
  vim.api.nvim_create_user_command('OrgplusProtocol', function(cmd)
    require('orgmode.org.protocol').handle(cmd.args)
  end, { nargs = 1, desc = 'Act on an org-protocol:// link' })
  vim.api.nvim_create_user_command('OrgplusPublish', function(cmd)
    local Publish = require('orgmode.export.publish')
    if cmd.args == '' then
      return Publish.all({ force = cmd.bang })
    end
    Publish.report(Publish.publish(cmd.args, { force = cmd.bang }))
  end, {
    nargs = '?',
    bang = true,
    desc = 'Publish a project of org_publish_project_alist, or all; ! publishes everything again',
    complete = function()
      local names = vim.tbl_keys(require('orgmode.export.publish').projects())
      table.sort(names)
      return names
    end,
  })
  vim.api.nvim_create_user_command('OrgplusIcalImport', function(cmd)
    local added, skipped, mixed = require('orgmode.export.ical_import').import(cmd.fargs[1], cmd.fargs[2])
    if not added then
      return vim.notify('[orgplus] ' .. skipped, vim.log.levels.WARN)
    end
    if mixed then
      return vim.notify(('[orgplus] %d calendar entries added, %d duplicates or cancellations'):format(added, skipped))
    end
    vim.notify(('[orgplus] %d event%s added, %d already there'):format(added, added == 1 and '' or 's', skipped))
  end, { nargs = '+', complete = 'file', desc = 'Import calendar events and tasks into the current or named org file' })
  vim.api.nvim_create_user_command('OrgplusFeedUpdate', function(cmd)
    local Feed = require('orgmode.org.feed')
    if cmd.args == '' then
      return Feed.update_all()
    end
    local added, err = Feed.update(cmd.args)
    vim.notify(added and ('[orgplus] %d new item%s'):format(added, added == 1 and '' or 's') or ('[orgplus] ' .. err), added and vim.log.levels.INFO or vim.log.levels.ERROR)
  end, { nargs = '?', desc = 'Fetch a feed of org_feed_alist, or all' })
  vim.api.nvim_create_autocmd('FileType', {
    pattern = 'org',
    group = org_augroup,
    callback = function()
      self:reload(vim.fn.expand('<afile>:p'))
    end,
  })
  vim.api.nvim_create_autocmd('ColorScheme', {
    pattern = '*',
    group = org_augroup,
    callback = function()
      if self.initialized then
        require('orgmode.colors.highlights').define_highlights()
      end
    end,
  })

  vim.api.nvim_create_autocmd({ 'BufNew' }, {
    pattern = { '*.org', '*.org_archive' },
    group = org_augroup,
    callback = function(event)
      if self.buffers then
        self.buffers.add(event.buf)
      end
    end,
  })

  vim.api.nvim_create_autocmd('BufWipeout', {
    pattern = { '*.org', '*.org_archive' },
    group = org_augroup,
    callback = function(event)
      if self.buffers then
        self.buffers.remove(event.buf)
      end
    end,
  })
end

---@param opts? OrgConfigOpts
---@return Org
function Org.setup(opts)
  opts = opts or {}
  local config = require('orgmode.config')
  config:install_grammar()
  config:extend(opts)
  instance = Org:new()
  instance.setup_called = true
  vim.defer_fn(function()
    if config.notifications.enabled and #vim.api.nvim_list_uis() > 0 then
      Org.files:load():next(vim.schedule_wrap(function()
        instance.notifications = require('orgmode.notifications')
          :new({
            files = Org.files,
          })
          :start_timer()
      end))
    end
    config:setup_mappings('global')
  end, 1)
  return instance
end

---@private
---@param cmd string
---@param opts string
function Org._set_dot_repeat(cmd, opts)
  local repeat_action = { string.format('%q', cmd) }
  if opts then
    table.insert(repeat_action, string.format('%q', tostring(opts)))
  end
  -- Allow Vim to autoload vim-repeat without leaving E117 in v:errmsg
  -- after every mapped action when the optional plugin is absent.
  local action = ("lua require('orgmode').action(%s)"):format(table.concat(repeat_action, ','))
  pcall(vim.fn['repeat#set'], vim.keycode('<Cmd>') .. action .. vim.keycode('<CR>'))
end

---@param cmd string
---@param opts? any
function Org.action(cmd, opts)
  local parts = vim.split(cmd, '.', { plain = true })
  if #parts < 2 then
    return
  end
  local org = Org.instance()
  local item = nil
  for i = 1, #parts - 1 do
    local part = parts[i]
    if not item then
      item = part == 'agenda' and org.agenda:current() or org[part]
    else
      item = item[part]
    end
  end
  if item and item[parts[#parts]] then
    local method = item[parts[#parts]]
    local success, result = pcall(method, item, opts)
    if not success then
      if result.message then
        return require('orgmode.utils').echo_error(result.message)
      end
      if type(result) == 'string' then
        return require('orgmode.utils').echo_error(result)
      end
    end
    Org._set_dot_repeat(cmd, opts)
    return result
  end
end

function Org.cron(opts)
  local ok, result = pcall(function()
    local config = require('orgmode.config'):extend(opts or {})
    if not config.notifications.cron_enabled then
      return vim.cmd([[qa!]])
    end
    Org.files:load_sync(true, 20000)
    instance.notifications = require('orgmode.notifications')
      :new({
        files = Org.files,
      })
      :cron()
  end)

  if not ok then
    require('orgmode.utils').system_notification('Orgmode failed to run cron: ' .. tostring(result))
    return vim.cmd([[qa!]])
  end
end

function Org.instance()
  if not instance then
    instance = Org:new()
  end
  instance:init()
  return instance
end

function Org.destroy()
  if instance then
    instance = nil
    collectgarbage()
  end
end

function Org.is_setup_called()
  if not instance then
    return false
  end
  return instance.setup_called
end

function _G.orgmode.statusline()
  if not instance or not instance.initialized then
    return ''
  end
  local clock = instance.statusline_debounced() or ''
  local timer = require('orgmode.clock.timer').statusline()
  if timer == '' then
    return clock
  end
  return clock == '' and timer or (clock .. ' ' .. timer)
end

return Org
