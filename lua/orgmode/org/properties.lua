-- Property commands and completion for a given headline. The caller chooses
-- the entry before the first prompt, so later steps need no cursor lookup.
local Input = require('orgmode.ui.input')
local Promise = require('orgmode.utils.promise')
local utils = require('orgmode.utils')
local M = {}

-- Property names offered when one is asked for, besides those in use
local known_properties = {
  'ARCHIVE',
  'CATEGORY',
  'COLUMNS',
  'CUSTOM_ID',
  'Effort',
  'ID',
  'LOCATION',
  'LOGGING',
  'ORDERED',
  'STYLE',
  'TIMEZONE',
  'TIMEZONE_END',
  'VISIBILITY',
}

---Names of the properties used in the file of the headline, as written.
---@param headline OrgHeadline
---@param own_only? boolean only those of the headline itself
---@return string[]
local function property_names(headline, own_only)
  local names = {}
  local headlines = own_only and { headline } or headline.file:get_headlines()
  for _, item in ipairs(headlines) do
    local _, drawer = item:get_own_properties()
    if drawer then
      for line in item.file:get_node_text(drawer):gmatch('[^\n]+') do
        local name = line:match('^%s*:([^:%s]+):')
        if name and name:upper() ~= 'PROPERTIES' and name:upper() ~= 'END' then
          names[name] = true
        end
      end
    end
  end
  if not own_only then
    for _, name in ipairs(known_properties) do
      local used = false
      for existing in pairs(names) do
        used = used or existing:lower() == name:lower()
      end
      if not used then
        names[name] = true
      end
    end
  end
  local list = vim.tbl_keys(names)
  table.sort(list)
  return list
end

---Values offered for a property: the ones `NAME_ALL` allows when it is set
---(on the entry, above it, or for the file), else the ones in use in the file.
---@param headline OrgHeadline
---@param name string
---@return string[]
local function property_values(headline, name)
  local allowed = headline:get_property(name .. '_ALL', true) or headline.file:get_directive_property(name .. '_ALL')
  local values = {}
  if allowed and vim.trim(allowed) ~= '' then
    -- Values with spaces are written in double quotes
    local rest = allowed
    while true do
      rest = rest:gsub('^%s+', '')
      if rest == '' then
        break
      end
      local quoted, after = rest:match('^"([^"]*)"(.*)$')
      if quoted then
        table.insert(values, quoted)
        rest = after
      else
        local word, remaining = rest:match('^(%S+)(.*)$')
        table.insert(values, word)
        rest = remaining
      end
    end
    return values
  end
  local seen = {}
  for _, item in ipairs(headline.file:get_headlines()) do
    local value = item:get_property(name, false)
    if value and value ~= '' and not seen[value] then
      seen[value] = true
      table.insert(values, value)
    end
  end
  table.sort(values)
  return values
end

local function starting_with(list)
  return function(arg_lead)
    return vim.tbl_filter(function(item)
      return item:lower():find(arg_lead:lower(), 1, true) == 1
    end, list)
  end
end

---Set a property of the entry at the cursor (Emacs: org-set-property).
---@param headline OrgHeadline
---@param name? string asked for when not given
---@param value? string asked for when not given
function M.set(headline, name, value)
  return Promise.resolve(name or Input.open('Property: ', '', starting_with(property_names(headline))))
    :next(function(chosen)
      chosen = chosen and vim.trim(chosen):gsub('^:', ''):gsub(':$', '') or ''
      if chosen == '' then
        return nil
      end
      if chosen:find('%s') or chosen:find(':') then
        utils.echo_warning(('"%s" is not a property name (no spaces or colons)'):format(chosen))
        return nil
      end
      name = chosen
      if value then
        return value
      end
      local current = headline:get_property(name, false) or ''
      return Input.open(('%s value: '):format(name), current, starting_with(property_values(headline, name)))
    end)
    :next(function(new_value)
      if not new_value then
        return nil
      end
      new_value = vim.trim(new_value)
      if headline:get_property(name, false) == new_value then
        return headline
      end
      return headline:set_property(name, new_value)
    end)
end

---Delete a property of the entry at the cursor (Emacs: org-delete-property).
---@param headline OrgHeadline
---@param name? string asked for when not given
function M.delete(headline, name)
  local own = property_names(headline, true)
  if #own == 0 then
    utils.echo_info('The entry has no properties')
    return Promise.resolve(nil)
  end
  return Promise.resolve(name or Input.open('Delete property: ', '', starting_with(own))):next(function(chosen)
    chosen = chosen and vim.trim(chosen) or ''
    if chosen == '' then
      return nil
    end
    if not headline:get_property(chosen, false) then
      utils.echo_info(('The entry has no property "%s"'):format(chosen))
      return nil
    end
    return headline:set_property(chosen, nil)
  end)
end

return M
