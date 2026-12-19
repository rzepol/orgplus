---@alias OrgTodoKeywordType 'TODO' | 'DONE'

---@class OrgTodoKeyword
---@field keyword string
---@field index number
---@field type OrgTodoKeywordType
---@field value string
---@field shortcut string
---@field hl string
---@field has_fast_access boolean
---@field sequence_index number The sequence this keyword belongs to
---@field log_enter? 'time' | 'note' What to log when entering this state (`!` or `@` before the slash)
---@field log_leave? 'time' | 'note' What to log when leaving this state (`!` or `@` after the slash)
local TodoKeyword = {}
TodoKeyword.__index = TodoKeyword

---@param opts { type: OrgTodoKeywordType, keyword: string, index: number, sequence_index?: number }
---@return OrgTodoKeyword
function TodoKeyword:new(opts)
  local this = setmetatable({
    keyword = opts.keyword,
    type = opts.type,
    index = opts.index,
    has_fast_access = false,
    sequence_index = opts.sequence_index or 1,
  }, self)
  this:parse()
  return this
end

function TodoKeyword:empty()
  return setmetatable({
    keyword = '',
    value = '',
    type = '',
    index = 1,
    has_fast_access = false,
    hl = '',
    sequence_index = 1,
  }, self)
end

function TodoKeyword:is_empty()
  return self.keyword == ''
end

local log_types = { ['!'] = 'time', ['@'] = 'note' }

---Parse keyword definition in the Emacs format `KEYWORD(k@/!)`:
---fast access key, then what to log when entering the state,
---then (after the slash) what to log when leaving it.
function TodoKeyword:parse()
  self.value = self.keyword
  self.shortcut = self.keyword:sub(1, 1):lower()
  self.log_enter = nil
  self.log_leave = nil

  local value, spec = self.keyword:match('^(.*)%(([^%)]*)%)$')
  if not value then
    return
  end
  self.value = value

  local shortcut, enter, leave = spec:match('^([^@!/]?)([@!]?)/?([@!]?)$')
  if not shortcut then
    -- Unknown logging spec. Keep the previous behavior: first character is the shortcut.
    shortcut = spec:sub(1, 1)
    enter, leave = '', ''
  end

  if shortcut ~= '' then
    self.shortcut = shortcut
    self.has_fast_access = true
  else
    self.shortcut = value:sub(1, 1):lower()
  end
  self.log_enter = log_types[enter]
  self.log_leave = log_types[leave]
end

return TodoKeyword
