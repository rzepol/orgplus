-- The relative timer and the countdown timer (Emacs: org-timer).
--
-- A relative timer counts up from when it was started; its value is put into
-- the text as `H:MM:SS`, for notes taken while a recording runs. A countdown
-- timer counts down from a time given and says so when it is over.
local M = {}

---Seconds on a clock that only moves forward. Tests replace it.
M._now = function()
  return vim.uv.hrtime() / 1e9
end

---Tell the user that a countdown is over. Tests replace it.
M._notify = function(message)
  vim.notify(message, vim.log.levels.WARN, { title = 'Org timer' })
  if vim.fn.executable('notify-send') == 1 then
    pcall(vim.uv.spawn, 'notify-send', { args = { 'Org timer', message } })
  end
end

---Ask for a line of text. Tests replace it.
M._read = function(prompt, default)
  local ok, answer = pcall(vim.fn.input, prompt, default or '')
  return ok and answer or nil
end

---@class OrgTimerState
---@field origin number when a relative timer would have shown 0:00:00
---@field finish? number when a countdown is over
---@field paused? number when it was paused
---@field title? string what the countdown is for
---@field handle? uv.uv_timer_t
local state = nil

local function echo(message)
  vim.api.nvim_echo({ { message } }, false, {})
end

---`H:MM:SS` for a number of seconds (Emacs: org-timer-secs-to-hms).
---@param seconds number
---@return string
function M.secs_to_hms(seconds)
  local sign = seconds < 0 and '-' or ''
  local total = math.floor(math.abs(seconds))
  return ('%s%d:%02d:%02d'):format(sign, math.floor(total / 3600), math.floor(total / 60) % 60, total % 60)
end

---Seconds of `H:MM:SS`; nil when the text is not a time (Emacs:
---org-timer-hms-to-secs).
---@param text string
---@return number|nil
function M.hms_to_secs(text)
  local sign, hours, minutes, seconds = vim.trim(text):match('^(%-?)(%d+):(%d%d?):(%d%d?)$')
  if not hours then
    return nil
  end
  local total = tonumber(hours) * 3600 + tonumber(minutes) * 60 + tonumber(seconds)
  return sign == '-' and -total or total
end

---Seconds of what is typed for a time: `H:MM:SS`, `M:SS`, or minutes.
---@param text string
---@param plain_is_minutes? boolean a bare number counts minutes (else seconds)
---@return number|nil
function M.read_time(text, plain_is_minutes)
  text = vim.trim(text or '')
  if text == '' then
    return nil
  end
  local exact = M.hms_to_secs(text)
  if exact then
    return exact
  end
  local sign, minutes, seconds = text:match('^(%-?)(%d+):(%d%d?)$')
  if minutes then
    local total = tonumber(minutes) * 60 + tonumber(seconds)
    return sign == '-' and -total or total
  end
  local number = tonumber(text)
  if number then
    return plain_is_minutes and number * 60 or number
  end
  return nil
end

-- Only complete timer strings inside the selected byte ranges are shifted.
function M.shift_region(region, offset)
  local first, last = region[1][1][2], region[#region][2][2]
  local lines = vim.api.nvim_buf_get_lines(0, first - 1, last, false)
  local count = 0
  for _, range in ipairs(region) do
    local left, right = range[1][3], range[2][3]
    local i = range[1][2] - first + 1
    lines[i] = lines[i]:gsub('()(%-?%d+:%d%d:%d%d)()', function(start, text, finish)
      if start >= left and finish - 1 <= right then
        count = count + 1
        return M.secs_to_hms(M.hms_to_secs(text) + offset)
      end
    end)
  end
  if count > 0 then
    vim.api.nvim_buf_set_lines(0, first - 1, last, false, lines)
  end
  return count
end

function M.start_command()
  local mode = vim.fn.mode()
  if mode == 'v' or mode == 'V' or mode == '\22' then
    local region = vim.fn.getregionpos(vim.fn.getpos('v'), vim.fn.getpos('.'), { type = mode })
    vim.api.nvim_feedkeys(require('orgmode.utils').esc('<Esc>'), 'nx', false)
    local answer = M._read('Shift selected timers by (H:MM:SS): ', '0:00:00')
    local offset = answer and M.read_time(answer:gsub('^%+', ''))
    if offset and offset ~= 0 and #region > 0 then
      return M.shift_region(region, offset)
    end
  elseif vim.v.count > 0 then
    return M.start_with_offset()
  else
    return M.start()
  end
end

local function stop_handle()
  if state and state.handle then
    pcall(function()
      state.handle:stop()
      state.handle:close()
    end)
    state.handle = nil
  end
end

---Is a timer running or paused, and of which kind?
---@return 'relative'|'countdown'|nil kind, boolean paused
function M.status()
  if not state then
    return nil, false
  end
  return state.finish and 'countdown' or 'relative', state.paused ~= nil
end

---The value of the timer in seconds: the time passed, or for a countdown
---the time left. nil when no timer was started.
---@return number|nil
function M.seconds()
  if not state then
    return nil
  end
  local now = state.paused or M._now()
  if state.finish then
    return state.finish - now
  end
  return now - state.origin
end

---The value as it is written into the text.
---@return string|nil
function M.value()
  local seconds = M.seconds()
  return seconds and M.secs_to_hms(seconds) or nil
end

---For the status line: `<0:01:23>`, empty without a timer.
function M.statusline()
  local value = M.value()
  if not value then
    return ''
  end
  return ('<%s%s>'):format(value, state.paused and ' paused' or '')
end

---Start the relative timer, at zero or at an offset.
---@param offset? string|number `H:MM:SS` or seconds the timer starts at
---@return boolean started
function M.start(offset)
  local seconds = 0
  if type(offset) == 'number' then
    seconds = offset
  elseif type(offset) == 'string' and offset ~= '' then
    seconds = M.read_time(offset)
    if not seconds then
      echo(('"%s" is not a time: write H:MM:SS'):format(offset))
      return false
    end
  end
  stop_handle()
  state = { origin = M._now() - seconds }
  echo(('Timer started at %s'):format(M.secs_to_hms(seconds)))
  return true
end

---The timer string under the cursor, if any.
local function time_at_cursor()
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  local from = 1
  while true do
    local start, stop = line:find('%-?%d+:%d%d:%d%d', from)
    if not start then
      return nil
    end
    if col >= start and col <= stop then
      return line:sub(start, stop)
    end
    from = stop + 1
  end
end

---Start the timer at an offset that is asked for; the time under the
---cursor is offered.
function M.start_with_offset()
  local answer = M._read('Start the timer at (H:MM:SS): ', time_at_cursor() or '0:00:00')
  if not answer or vim.trim(answer) == '' then
    return false
  end
  return M.start(answer)
end

---Pause the timer, or let a paused one go on.
function M.pause_or_continue()
  if not state then
    echo('No timer is running')
    return false
  end
  local now = M._now()
  if state.paused then
    local gap = now - state.paused
    state.paused = nil
    if state.finish then
      state.finish = state.finish + gap
      M._arm()
    else
      state.origin = state.origin + gap
    end
    echo(('Timer continues at %s'):format(M.value()))
  else
    state.paused = now
    stop_handle()
    echo(('Timer paused at %s'):format(M.value()))
  end
  return true
end

---Stop the timer.
function M.stop()
  if not state then
    echo('No timer is running')
    return false
  end
  stop_handle()
  state = nil
  echo('Timer stopped')
  return true
end

---The countdown is over.
function M._finish()
  if not state or not state.finish then
    return
  end
  local title = state.title
  stop_handle()
  state = nil
  M._notify(('%s: time out'):format(title and title ~= '' and title or 'Org timer'))
end

---Wait for the end of the countdown.
function M._arm()
  stop_handle()
  if not state or not state.finish or state.paused then
    return
  end
  local wait = math.max(math.floor((state.finish - M._now()) * 1000), 0)
  local handle = vim.uv.new_timer()
  if not handle then
    return
  end
  state.handle = handle
  handle:start(wait, 0, vim.schedule_wrap(function()
    M._finish()
  end))
end

---The entry of the cursor: its title and its Effort, when in an org buffer.
local function entry_at_cursor()
  local ok, orgmode = pcall(require, 'orgmode')
  if not ok or not orgmode.files or vim.bo.filetype ~= 'org' then
    return nil, nil
  end
  local found, headline = pcall(function()
    return orgmode.files:get_closest_headline_or_nil()
  end)
  if not found or not headline then
    return nil, nil
  end
  return headline:get_title(), headline:get_property('effort')
end

---Start a countdown. Without a time the Effort of the entry is used, and
---without one the time is asked for.
---@param time? string|number minutes, or `H:MM:SS`
---@return boolean started
function M.set_timer(time)
  local title, effort = entry_at_cursor()
  local seconds
  if type(time) == 'number' then
    seconds = time * 60
  elseif type(time) == 'string' and time ~= '' then
    seconds = M.read_time(time, true)
  else
    if effort then
      -- an effort is written as hours and minutes: 1:30, 1h 30min, 45
      local ok, duration = pcall(require('orgmode.objects.duration').parse, effort)
      if ok and duration and duration.minutes > 0 then
        seconds = duration.minutes * 60
      end
    end
    if not seconds then
      local answer = M._read('How much time left? (minutes or H:MM:SS): ')
      if not answer or vim.trim(answer) == '' then
        return false
      end
      seconds = M.read_time(answer, true)
      time = answer
    end
  end
  if not seconds or seconds <= 0 then
    echo(('"%s" is not a time: write minutes or H:MM:SS'):format(tostring(time or effort)))
    return false
  end
  local replaced = state ~= nil
  stop_handle()
  state = { origin = M._now(), finish = M._now() + seconds, title = title }
  M._arm()
  echo(('%s for %s'):format(replaced and 'Timer replaced by a countdown' or 'Countdown started', M.secs_to_hms(seconds)))
  return true
end

---The value to write: starts the relative timer when none runs.
local function value_for_text()
  if not state then
    M.start()
  end
  return M.value()
end

---Write the value of the timer at the cursor, followed by a blank.
function M.insert()
  local text = value_for_text() .. ' '
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  vim.api.nvim_buf_set_text(0, row - 1, col, row - 1, col, { text })
  vim.api.nvim_win_set_cursor(0, { row, col + #text })
  return text
end

---The extent of the list item that starts at ROW (1-based): its last row.
local function item_end(lines, row, indent)
  local last = row
  for index = row + 1, #lines do
    local line = lines[index]
    if line:match('^%s*$') then
      -- an empty line stays in the item only when indented text follows
      local following = lines[index + 1]
      if not following or following:match('^%s*$') or #following:match('^%s*') <= indent then
        break
      end
    elseif #line:match('^%s*') <= indent then
      break
    else
      last = index
    end
  end
  return last
end

---Write a list item that starts with the value of the timer: a new one
---after the timer item of the cursor, else in front of the line (Emacs:
---org-timer-item).
---@return boolean written
function M.item()
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local line = lines[row] or ''
  -- the item the cursor is in: its first line
  local first = row
  if not line:match('^%s*[-+*] ') and not line:match('^%s*%d+[.)] ') then
    local indent = #line:match('^%s*')
    for index = row - 1, 1, -1 do
      local above = lines[index]
      if above:match('^%*+ ') or above:match('^%s*$') then
        break
      end
      if (above:match('^%s*[-+] ') or above:match('^%s+%* ') or above:match('^%s*%d+[.)] ')) and #above:match('^%s*') < indent then
        first = index
        break
      end
    end
  end
  local head = lines[first]
  local in_item = (head:match('^%s*[-+] ') or head:match('^%s+%* ') or head:match('^%s*%d+[.)] ')) ~= nil
  if in_item then
    local indent, bullet = head:match('^(%s*)([-+*]) %-?%d+:%d%d:%d%d :: ')
    if not indent then
      echo('This is not a timer list')
      return false
    end
    local last = item_end(lines, first, #indent)
    local text = ('%s%s %s :: '):format(indent, bullet, value_for_text())
    vim.api.nvim_buf_set_lines(0, last, last, false, { text })
    vim.api.nvim_win_set_cursor(0, { last + 1, #text })
    vim.cmd('startinsert!')
    return true
  end
  if line:match('^%*+ ') then
    echo('A timer item cannot start on a heading')
    return false
  end
  local indent, rest = line:match('^(%s*)(.*)$')
  local prefix = ('%s- %s :: '):format(indent, value_for_text())
  vim.api.nvim_buf_set_lines(0, row - 1, row, false, { prefix .. rest })
  if rest == '' then
    vim.api.nvim_win_set_cursor(0, { row, #prefix })
    vim.cmd('startinsert!')
  else
    vim.api.nvim_win_set_cursor(0, { row, #prefix })
  end
  return true
end

---Forget the timer (for tests).
function M._reset()
  stop_handle()
  state = nil
end

return M
