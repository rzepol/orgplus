-- Compare visible clocks in chronological order even when the user
-- sorts the agenda by priority or category. Keep the latest end time
-- so a nested clock cannot introduce a spurious gap.
local M = {}

function M.annotate(days, settings)
  local clocks = {}
  for _, day in ipairs(days) do
    for _, item in ipairs(day.agenda_items) do
      if item.log == 'clock' then
        table.insert(clocks, item)
      end
    end
  end
  table.sort(clocks, function(a, b)
    if a.real_date.timestamp == b.real_date.timestamp then
      return a.index < b.index
    end
    return a.real_date.timestamp < b.real_date.timestamp
  end)
  local function minutes(value)
    if type(value) == 'number' then
      return value
    end
    return require('orgmode.org.dblock.columnview').duration_to_minutes(value)
  end
  local min = minutes(settings.min_duration or 0)
  local max = minutes(settings.max_duration or '24:00')
  local gap = minutes(settings.max_gap or '30:00')
  local function allowed_break(previous, start)
    for _, time in ipairs(settings.gap_ok_around or {}) do
      local day = os.date('*t', previous)
      local value = minutes(time)
      day.hour, day.min, day.sec, day.isdst = math.floor(value / 60), value % 60, 0, nil
      local during = os.time(day)
      if during < previous then
        day.day, day.isdst = day.day + 1, nil
        during = os.time(day)
      end
      if during <= start then
        return true
      end
    end
    return false
  end
  local last
  for _, item in ipairs(clocks) do
    local start = item.clock.start_time.timestamp
    local finish = item.clock.end_time and item.clock.end_time.timestamp
    if not finish then
      item.clock_issue = 'No end time'
    else
      local duration = (finish - start) / 60
      if duration < min then
        item.clock_issue = ('Short clock (%d min)'):format(duration)
      elseif duration > max then
        item.clock_issue = ('Long clock (%d min)'):format(duration)
      elseif last and start < last then
        item.clock_issue = ('Clocking overlap (%d min)'):format((math.min(last, finish) - start) / 60)
      elseif last and start - last > gap * 60 and not allowed_break(last, start) then
        item.clock_issue = ('Clocking gap (%d min)'):format((start - last) / 60)
      end
      last = math.max(last or finish, finish)
    end
  end
end

return M
