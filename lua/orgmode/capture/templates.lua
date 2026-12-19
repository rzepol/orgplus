local config = require('orgmode.config')
local Template = require('orgmode.capture.template')

---@see https://orgmode.org/manual/Capture-templates.html

---@class OrgCaptureTemplates
---@field templates table<string, OrgCaptureTemplate>
local Templates = {}

---@param templates? table<string, OrgCaptureTemplate>
---@return OrgCaptureTemplates
function Templates:new(templates)
  local opts = {}

  vim.validate('templates', templates, 'table', true)

  opts.templates = {}
  for key, template in pairs(templates or config.org_capture_templates) do
    if type(template) == 'table' then
      local tpl = vim.deepcopy(template)
      if not tpl.target then
        tpl.target = config.org_default_notes_file
      end
      opts.templates[key] = Template:new(tpl)
    else
      opts.templates[key] = template
    end
  end

  setmetatable(opts, self)
  self.__index = self
  return opts
end

function Templates:get_list()
  return self.templates
end

-- A context can redirect to a flat shortcut (e.g. bj) or to a leaf
-- under one or more nested subtemplates. A group cannot be opened directly.
function Templates:find_leaf(key)
  local list = self:get_list()
  for i = 1, #key do
    local item = list[key:sub(i)]
    if item then
      if type(item) == 'table' and not next(item.subtemplates) then
        return item
      end
      return nil
    end
    local parent = list[key:sub(i, i)]
    if type(parent) ~= 'table' then
      return nil
    end
    list = parent.subtemplates
  end
end

return Templates
