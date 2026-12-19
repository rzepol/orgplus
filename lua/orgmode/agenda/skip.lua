-- Agenda behaviour specific to this workflow.
local M = {}

--- Skip function for `org_agenda_skip_function`.
---
--- Entries without a TODO keyword are events: once their day has passed they
--- must not pile up on today's agenda as "Sched. 12x". They are shown only on
--- the day (or, for repeaters, the occurrence) they are scheduled for.
---
--- Entries with any TODO keyword (done or not) are left to the normal rules.
---@param ctx { headline: table, date: table, agenda_item: table }
---@return boolean skip
function M.skip_past_events(ctx)
  local headline = ctx.headline
  if headline:get_todo() then
    return false
  end
  local item = ctx.agenda_item
  if not item.headline_date:is_scheduled() then
    return false
  end
  return not item.is_same_day
end

return M
