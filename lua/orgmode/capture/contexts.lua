-- Capture templates offered only in some places (Emacs:
-- org-capture-templates-contexts).
--
--   org_capture_templates_contexts = {
--     b = { { in_file = '%.bib$' }, { in_mode = 'tex' } },
--     j = { { not_in_file = 'journal' } },
--   }
--
-- A template with rules is offered when any one of its rules holds. Within
-- a rule every condition named must hold. A rule may also be a function
-- that gets the context and returns true.
local config = require('orgmode.config')

local M = {}

---Where the capture was started.
---@return { file: string, buffer: string, mode: string }
function M.here()
  return {
    file = vim.api.nvim_buf_get_name(0),
    buffer = vim.fn.bufname('%'),
    mode = vim.bo.filetype,
  }
end

local function matches(text, pattern)
  local ok, found = pcall(vim.fn.match, text or '', pattern)
  return ok and found >= 0
end

---@param rule table | function
---@param context table
---@return boolean
function M.rule_holds(rule, context)
  if type(rule) == 'function' then
    local ok, result = pcall(rule, context)
    return ok and result and true or false
  end
  if type(rule) ~= 'table' then
    return false
  end
  local file = context.file or ''
  local any = false
  local function check(value, test)
    if value == nil then
      return true
    end
    any = true
    return test(value)
  end
  local ok = check(rule.in_file, function(p)
    return file ~= '' and matches(file, p)
  end) and check(rule.not_in_file, function(p)
    return file == '' or not matches(file, p)
  end) and check(rule.in_buffer, function(p)
    return matches(context.buffer, p)
  end) and check(rule.not_in_buffer, function(p)
    return not matches(context.buffer, p)
  end) and check(rule.in_mode, function(p)
    return matches(context.mode, p)
  end) and check(rule.not_in_mode, function(p)
    return not matches(context.mode, p)
  end) and check(rule.when, function(fn)
    local called, result = pcall(fn, context)
    return called and result and true or false
  end)
  return any and ok
end

---@param key string the template's full key
---@param context? table
---@return string? full key to open, or nil when hidden
function M.resolve(key, context)
  local rules = (config.org_capture_templates_contexts or {})[key]
  if not rules or not context then
    return key
  end
  if type(rules) == 'function' or rules[1] == nil then
    rules = { rules }
  end
  for _, rule in ipairs(rules) do
    if M.rule_holds(rule, context) then
      return type(rule) == 'table' and rule.template or key
    end
  end
end

function M.offered(key, context)
  return M.resolve(key, context) ~= nil
end

return M
