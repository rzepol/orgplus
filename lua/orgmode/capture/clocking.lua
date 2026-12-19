-- Clock options of a capture template (Emacs: :clock-in, :clock-keep,
-- :clock-resume).
--
-- The entry only exists in its file once the capture is filed, so the clock
-- is written then: it starts at the time the capture was opened. A clock
-- that ran in another entry is stopped when the capture opens, as in Emacs,
-- and `clock_resume` starts it again when the capture ends.
local Date = require('orgmode.objects.date')

local M = {}

local function clock()
  return require('orgmode').clock
end

---@param window table the capture window
---@param template OrgCaptureTemplate
function M.start(window, template)
  local props = template.properties or {}
  if not props.clock_in then
    return
  end
  local c = clock()
  if not c then
    return
  end
  window.clock_start = Date.now({ active = false })
  c:update_clocked_headline()
  local running = c.clocked_headline
  if running and running:is_clocked_in() then
    window.clock_interrupted = { file = running.file.filename, line = running:get_range().start_line }
    c:org_clock_out(window.clock_start)
  end
end

---@param window table
local function resume(window)
  local was = window.clock_interrupted
  window.clock_interrupted = nil
  if not was then
    return
  end
  local c = clock()
  local file = c.files:get(was.file)
  if not file then
    return
  end
  local headline = file:reload_sync():get_closest_headline({ was.line, 0 })
  if headline then
    return c:clock_in_headline(headline)
  end
end

---The capture was filed: ENTRY_LINE is where its entry starts in FILE.
---@param window table
---@param template OrgCaptureTemplate
---@param file OrgFile
---@param entry_line? integer
function M.finish(window, template, file, entry_line)
  local props = template.properties or {}
  local start = window.clock_start
  window.clock_start = nil
  if not props.clock_in or not start then
    return
  end
  local c = clock()
  if entry_line then
    file:update_sync(function()
      local headline = file:reload_sync():get_closest_headline({ entry_line, 0 })
      if not headline then
        return
      end
      headline:clock_in(start)
      if props.clock_keep then
        c.clocked_headline = file:reload_sync():get_closest_headline({ entry_line, 0 })
        if c._watch_idle then
          c:_watch_idle()
        end
      else
        headline = file:reload_sync():get_closest_headline({ entry_line, 0 })
        headline:clock_out(Date.now({ active = false }))
        c.last_out = Date.now({ active = false })
      end
    end)
  end
  -- Emacs: clock_keep wins over clock_resume
  if props.clock_resume and not props.clock_keep then
    return resume(window)
  end
end

---The capture was abandoned.
---@param window table
---@param template OrgCaptureTemplate
function M.abort(window, template)
  local props = template.properties or {}
  window.clock_start = nil
  if props.clock_in and props.clock_resume then
    return resume(window)
  end
end

return M
