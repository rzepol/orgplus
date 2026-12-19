---@class OrgMapEntry
---@field provided_opts table
---@field handler string
---@field handler_cmd string
---@field args table[]
---@field modes table[]
---@field opts table
---@field type table
---@field desc string
---@field help_desc? string
---@field command_name? string
local MapEntry = {}

---@param handler string
---@param opts? table
function MapEntry.action(handler, opts)
  opts = opts or {}
  local action = { ('"%s"'):format(handler) }

  if opts.args then
    for _, arg in ipairs(opts.args) do
      table.insert(action, ('"%s"'):format(arg))
    end
    opts.args = nil
  end

  local formatted_action = ('<cmd>lua require("orgmode").action(%s)<CR>'):format(table.concat(action, ','))

  return MapEntry:new(formatted_action, opts)
end

function MapEntry.text_object(handler, opts)
  return MapEntry:new((':<C-U>lua require("orgmode.org.text_objects").%s()<CR>'):format(handler), {
    opts = opts,
    type = 'operator',
    modes = { 'x' },
  })
end

function MapEntry.custom(handler, opts)
  return MapEntry:new(handler, opts)
end

-- Optional integrations register their commands only when enabled.
function MapEntry.command(command, opts)
  local entry = MapEntry:new('<Cmd>' .. command .. '<CR>', opts)
  entry.command_name = command:match('^%S+')
  return entry
end

function MapEntry:available()
  return not self.command_name or vim.fn.exists(':' .. self.command_name) == 2
end

function MapEntry:with_handler(handler)
  local map_entry = MapEntry:new(self.handler, self.provided_opts)
  map_entry.handler = handler
  return map_entry
end

---@param handler string|function
---@param opts? table<string, any>
function MapEntry:new(handler, opts)
  opts = opts or {}
  vim.validate('handler', handler, { 'string', 'function' })
  vim.validate('modes', opts.modes, 'table', true)
  vim.validate('desc', opts.desc, 'string', true)
  vim.validate('help_desc', opts.help_desc, 'string', true)
  vim.validate('type', opts.type, 'string', true)

  local data = {}
  data.provided_opts = opts
  data.handler = handler
  data.opts = vim.tbl_extend('keep', opts.opts or {}, {
    nowait = true,
    silent = true,
    buffer = true,
  })
  data.help_desc = data.opts.help_desc
  data.opts.help_desc = nil
  data.modes = opts.modes or { 'n' }
  data.type = opts.type or 'action'
  setmetatable(data, self)
  self.__index = self
  return data
end

-- A local mapping in the current buffer can hide an existing global one.
local function global_taken(lhs, mode)
  local existing = vim.fn.maparg(lhs, mode, false, true)
  if existing.buffer ~= 1 then
    return existing.buffer == 0
  end
  local raw = vim.keycode(lhs)
  for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
    if map.lhsraw == raw or map.lhsrawalt == raw then
      return true
    end
  end
  return false
end

---@param default_mapping string|table
---@param user_mapping? string|table
---@param opts? table
---@param set? function
function MapEntry:attach(default_mapping, user_mapping, opts, set)
  if not self:available() then
    return
  end
  set = set or vim.keymap.set
  local mapping = vim.deepcopy(default_mapping)
  if user_mapping ~= nil then
    mapping = vim.deepcopy(user_mapping)
  end

  -- Allow disabling specific mapping
  if not mapping then
    return
  end

  if type(mapping) == 'string' then
    mapping = { mapping }
  end

  if type(mapping) ~= 'table' then
    error(
      'Invalid mapping provided for ' .. tostring(self.handler) .. '. Only string and array of strings can be provided',
      0
    )
  end

  local map_opts = vim.tbl_extend('force', self.opts, opts or {})

  local prefix = ''
  if map_opts.prefix then
    prefix = map_opts.prefix
    map_opts.prefix = nil
  end

  if type(user_mapping) == 'table' and user_mapping.desc then
    map_opts.desc = user_mapping.desc
  end

  for _, map in ipairs(mapping) do
    if prefix ~= '' then
      map = map:gsub('<prefix>', function() return prefix end)
    end
    for _, mode in ipairs(self.modes) do
      -- Keep a pre-existing global shortcut, independently for each mode.
      if map_opts.buffer or not global_taken(map, mode) then
        set(mode, map, self.handler, map_opts)
      end
    end
    if self.type == 'operator' then
      set('o', map, (':normal v%s<CR>'):format(map), map_opts)
    end
  end
end

return MapEntry
