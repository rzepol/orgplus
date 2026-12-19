-- Clocks that were left running (Emacs: org-resolve-clocks, C-c C-x C-z):
-- every open `CLOCK:` line of the agenda files is shown with how long ago
-- it started, and one key decides what becomes of it.
--
--   k  keep it running            K  keep some minutes, then clock out
--   o  clock out now              c  cancel: the clock line goes
--   s  leave it for now           q  stop asking
local Edit = require('orgmode.files.edit')
local M = {}

local weekdays = { 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat' }

local function stamp(time)
  local t = os.date('*t', time)
  return ('[%04d-%02d-%02d %s %02d:%02d]'):format(t.year, t.month, t.day, weekdays[t.wday], t.hour, t.min)
end

---@return integer? time
local function parse(text)
  local year, month, day, hour, min = text:match('(%d%d%d%d)%-(%d%d)%-(%d%d)[^%d%]]*(%d%d?):(%d%d)')
  if not year then
    return nil
  end
  return os.time({ year = tonumber(year), month = tonumber(month), day = tonumber(day), hour = tonumber(hour), min = tonumber(min) })
end

--- The open clocks of LINES: { row, start (time), heading }.
function M.open_clocks(lines)
  local out = {}
  local heading
  for row, line in ipairs(lines) do
    if line:match('^%*+%s') then
      heading = line:gsub('^%*+%s+', '')
    end
    local text = line:match('^%s*CLOCK:%s*(%[[^%]]+%])%s*$')
    local start = text and parse(text)
    if start then
      table.insert(out, { row = row, start = start, heading = heading or '' })
    end
  end
  return out
end

--- LINES with the clock of ROW closed at time STOP.
function M.close(lines, row, stop)
  local out = vim.deepcopy(lines)
  local indent, text = out[row]:match('^(%s*)CLOCK:%s*(%[[^%]]+%])')
  local start = parse(text)
  stop = math.max(stop, start)
  local minutes = math.floor((stop - start) / 60)
  out[row] = ('%sCLOCK: %s--%s => %2d:%02d'):format(indent, text, stamp(stop), math.floor(minutes / 60), minutes % 60)
  return out
end

--- LINES without the clock of ROW; a drawer left empty goes too.
function M.cancel(lines, row)
  local out = vim.deepcopy(lines)
  table.remove(out, row)
  if out[row] and out[row]:match('^%s*:END:%s*$') and out[row - 1] and out[row - 1]:match('^%s*:LOGBOOK:%s*$') then
    table.remove(out, row)
    table.remove(out, row - 1)
  end
  return out
end

--- Asks what to do with a clock; replaced in tests.
M._ask = function(message)
  vim.api.nvim_echo({ { message .. '\n[k]eep  [K]eep minutes  clock [o]ut  [c]ancel  [s]kip  [q]uit: ' } }, false, {})
  local ok, char = pcall(vim.fn.getcharstr)
  vim.cmd('redraw')
  return ok and char or 'q'
end

M._ask_minutes = function()
  local ok, answer = pcall(vim.fn.input, 'Keep how many minutes? ')
  return ok and tonumber(answer) or nil
end

M._now = function()
  return os.time()
end

local function duration(seconds)
  local minutes = math.floor(seconds / 60)
  if minutes >= 24 * 60 then
    return ('%dd %d:%02d'):format(math.floor(minutes / 1440), math.floor(minutes % 1440 / 60), minutes % 60)
  end
  return ('%d:%02d'):format(math.floor(minutes / 60), minutes % 60)
end

---Go through the open clocks of FILES (paths; default: the agenda files).
---@return { kept: integer, closed: integer, cancelled: integer, skipped: integer }
function M.resolve(paths)
  if not paths then
    paths = {}
    for _, file in ipairs(require('orgmode').files:all()) do
      table.insert(paths, file.filename)
    end
  end
  local counts = { kept = 0, closed = 0, cancelled = 0, skipped = 0 }
  local quit = false
  for _, path in ipairs(paths) do
    if quit then
      break
    end
    local snapshot = Edit.snapshot(path)
    local source = snapshot.planned
    local lines = source
    -- from the last clock up, so that rows stay right when lines go
    local clocks = M.open_clocks(lines)
    for index = #clocks, 1, -1 do
      local clock = clocks[index]
      local answer = M._ask(
        ('%s: "%s" has been clocked since %s (%s)'):format(
          vim.fn.fnamemodify(path, ':t'),
          clock.heading,
          stamp(clock.start),
          duration(M._now() - clock.start)
        )
      )
      if answer == 'k' then
        counts.kept = counts.kept + 1
      elseif answer == 'o' then
        lines = M.close(lines, clock.row, M._now())
        counts.closed = counts.closed + 1
      elseif answer == 'K' then
        local minutes = M._ask_minutes()
        if minutes then
          lines = M.close(lines, clock.row, clock.start + minutes * 60)
          counts.closed = counts.closed + 1
        else
          counts.skipped = counts.skipped + 1
        end
      elseif answer == 'c' then
        lines = M.cancel(lines, clock.row)
        counts.cancelled = counts.cancelled + 1
      elseif answer == 's' then
        counts.skipped = counts.skipped + 1
      else
        quit = true
        break
      end
    end
    if lines ~= source then
      Edit.replace(snapshot, lines)
    end
  end
  local total = counts.kept + counts.closed + counts.cancelled + counts.skipped
  if total == 0 and not quit then
    vim.notify('[orgplus] no clock is running')
  else
    vim.notify(
      ('[orgplus] clocks: %d kept, %d clocked out, %d cancelled, %d left'):format(counts.kept, counts.closed, counts.cancelled, counts.skipped)
    )
  end
  pcall(function()
    require('orgmode').files:load(true)
  end)
  return counts
end

return M
