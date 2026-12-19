-- Blocked tasks in the agenda (Emacs: org-agenda-dim-blocked-tasks).
--
-- A task that cannot be closed yet (open children, an earlier sibling under
-- an ORDERED parent, an unticked checkbox) is shown dimmed, or left out
-- when the option is 'invisible'.
local config = require('orgmode.config')

local M = {}

M.hl_group = '@org.agenda.dimmed'

---@param headline OrgHeadline
---@return boolean
function M.is_blocked(headline)
  if not config.org_agenda_dim_blocked_tasks then
    return false
  end
  local ok, blocked = pcall(headline.is_blocked, headline)
  return ok and blocked or false
end

---@param headline OrgHeadline
---@return boolean true when the entry is left out of the agenda
function M.hidden(headline)
  return config.org_agenda_dim_blocked_tasks == 'invisible' and M.is_blocked(headline)
end

---@param line OrgAgendaLine
---@param headline OrgHeadline
---@return OrgAgendaLine
function M.dim(line, headline)
  if not M.is_blocked(headline) then
    return line
  end
  line.hl_group = M.hl_group
  for _, token in ipairs(line.tokens) do
    if not token.virt_text_chunks then
      token.hl_group = M.hl_group
      token.add_markup_to_headline = nil
    end
  end
  line.metadata.blocked = true
  return line
end

return M
