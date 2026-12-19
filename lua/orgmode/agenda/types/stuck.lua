-- Stuck projects (Emacs: org-agenda-list-stuck-projects).
--
-- A project is an entry that matches a search; it is stuck when nothing in
-- it says what to do next: no heading with one of the keywords named, no
-- heading with one of the tags named, and no text matching the pattern.
-- The heading of the project itself counts, as in Emacs.
local config = require('orgmode.config')
local OrgAgendaTagsType = require('orgmode.agenda.types.tags')

---@class OrgAgendaStuckType:OrgAgendaTagsType
local OrgAgendaStuckType = {}
OrgAgendaStuckType.__index = OrgAgendaStuckType

---The setting, with what is left out filled in.
---@return { match: string, todo: string[], tags: string[], pattern: string }
function OrgAgendaStuckType.setting(value)
  value = value or config.org_stuck_projects or {}
  return {
    match = value[1] or value.match or '+LEVEL=2/-DONE',
    todo = value[2] or value.todo or {},
    tags = value[3] or value.tags or {},
    pattern = value[4] or value.pattern or '',
  }
end

---Do the lines of a project say what to do next?
---@param lines string[] the heading of the project and all below it
---@param setting table from OrgAgendaStuckType.setting
---@param open_keywords string[] the keywords of the file that are not done
---@return boolean
function OrgAgendaStuckType.has_next_action(lines, setting, open_keywords)
  local keywords = {}
  for _, keyword in ipairs(setting.todo) do
    if keyword == '*' then
      for _, open in ipairs(open_keywords or {}) do
        keywords[open] = true
      end
    else
      keywords[keyword] = true
    end
  end
  local tags, any_tag = {}, false
  for _, tag in ipairs(setting.tags) do
    if tag == '*' then
      any_tag = true
    else
      tags[tag] = true
    end
  end
  local regex = setting.pattern ~= '' and vim.regex('\\C' .. setting.pattern) or nil
  for _, line in ipairs(lines) do
    local keyword = line:match('^%*+[ \t]+(%S+)')
    if keyword and keywords[keyword] then
      return true
    end
    if line:match('^%*+ ') then
      local found = line:match('[ \t](:[%w_@#%%:]+:)[ \t]*$')
      if found then
        if any_tag then
          return true
        end
        for tag in found:gmatch('[^:]+') do
          if tags[tag] then
            return true
          end
        end
      end
    end
    if regex and regex:match_str(line) then
      return true
    end
  end
  return false
end

---@param opts OrgAgendaTagsTypeOpts
function OrgAgendaStuckType:new(opts)
  opts = opts or {}
  local setting = OrgAgendaStuckType.setting(opts.stuck_projects)
  if #setting.todo == 0 and #setting.tags == 0 and setting.pattern == '' then
    require('orgmode.utils').echo_warning('org_stuck_projects names no keyword, tag or pattern that makes a project not stuck')
    return nil
  end
  opts.match_query = setting.match
  opts.header = opts.header or 'List of stuck projects: '
  opts.id = opts.id or 'stuck'
  setmetatable(self, { __index = OrgAgendaTagsType })
  local obj = OrgAgendaTagsType:new(opts)
  setmetatable(obj, self)
  obj.stuck = setting
  return obj
end

function OrgAgendaStuckType:get_file_headlines(file)
  local headlines = OrgAgendaTagsType.get_file_headlines(self, file)
  local open_keywords = {}
  for _, keyword in ipairs(file:get_todo_keywords():all()) do
    if keyword.type == 'TODO' then
      table.insert(open_keywords, keyword.value)
    end
  end
  return vim.tbl_filter(function(headline)
    local range = headline:get_range()
    local lines = vim.list_slice(file.lines, range.start_line, range.end_line)
    return not OrgAgendaStuckType.has_next_action(lines, self.stuck, open_keywords)
  end, headlines)
end

return OrgAgendaStuckType
