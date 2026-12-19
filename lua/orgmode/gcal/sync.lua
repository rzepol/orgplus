-- Events.list pagination and incremental checkpoints. A token represents one
-- completed window, with the same query options and local destination.
local M = {}

local function checkpoint(opts, calendar)
  local key = vim.fn.sha256(table.concat({
    opts.api,
    opts.account or '',
    calendar.id,
    calendar.file,
    tostring(calendar.series),
    tostring(opts.days_back or 30),
    tostring(opts.days_ahead or 90),
    tostring(opts.remove_cancelled ~= false),
  }, '\n'))
  local dir = opts.sync_directory or (vim.fn.stdpath('state') .. '/orgplus/gcal')
  return vim.fn.expand(dir) .. '/' .. key .. '.json'
end

local function read(path)
  local file = io.open(path, 'r')
  if not file then
    return {}
  end
  local content = file:read('*a')
  file:close()
  local ok, state = pcall(vim.json.decode, content)
  if ok and type(state) == 'table' and type(state.token) == 'string' and state.token ~= '' then
    return state
  end
  return {}
end

-- Write beside the old file, with owner-only permissions, then rename.
function M.commit(calendar)
  if not calendar.pending then
    return true
  end
  local path = calendar.checkpoint
  local dir = vim.fs.dirname(path)
  local ok, err = pcall(vim.fn.mkdir, dir, 'p', '0700')
  if not ok then
    return nil, err
  end
  local fd, tmp = vim.uv.fs_mkstemp(path .. '.XXXXXX')
  if not fd then
    return nil, tmp
  end
  local text = vim.json.encode(calendar.pending) .. '\n'
  local written, message = vim.uv.fs_write(fd, text, 0)
  local closed, close_err = vim.uv.fs_close(fd)
  if written == #text and closed then
    local moved
    moved, message = vim.uv.fs_rename(tmp, path)
    if moved then
      return true
    end
  end
  vim.uv.fs_unlink(tmp)
  return nil, message or close_err or 'incomplete sync checkpoint'
end

local function nonempty(value)
  return type(value) == 'string' and value ~= '' and value or nil
end

local function pages(opts, calendar, query)
  local base = ('%s/calendars/%s/events?%s'):format(opts.api, opts.urlencode(calendar.id), query)
  local seen, positions = {}, {}
  local page
  repeat
    local url = base .. (page and ('&pageToken=' .. opts.urlencode(page)) or '')
    local data, err, status = opts.request(url)
    if not data then
      return nil, err, status
    end
    if type(data) ~= 'table' or (data.items ~= nil and (type(data.items) ~= 'table' or not vim.islist(data.items))) then
      return nil, 'invalid events page'
    end
    for _, event in ipairs(data.items or {}) do
      local id = type(event) == 'table' and nonempty(event.id)
      if not id then
        return nil, 'invalid event id'
      end
      positions[id] = positions[id] or #calendar.events + 1
      calendar.events[positions[id]] = event
    end
    calendar.zone = nonempty(data.timeZone) or calendar.zone
    page = nonempty(data.nextPageToken)
    if not page then
      return true, nonempty(data.nextSyncToken)
    end
    if seen[page] then
      return nil, 'repeated page token'
    end
    seen[page] = true
  until false
end

function M.list(opts, id, now, format_time)
  local calendar =
    { id = id, file = vim.fs.normalize(opts.calendars[id]), events = {}, series = opts.recurring == 'series' }
  local lower = now - (opts.days_back or 30) * 86400
  local upper = now + (opts.days_ahead or 90) * 86400
  local query = ('singleEvents=%s&showDeleted=true&maxResults=2500'):format(tostring(not calendar.series))
  local day = math.floor(now / 86400)
  local state = {}
  if opts.incremental then
    calendar.checkpoint = checkpoint(opts, calendar)
    state = read(calendar.checkpoint)
  end
  local ok, token, status
  -- Rebase once per UTC day. Otherwise unchanged events newly entering
  -- the rolling horizon would never arrive on an incremental request.
  if state.day == day and not opts.full and vim.fn.filereadable(calendar.file) == 1 then
    calendar.zone = state.zone
    ok, token, status = pages(opts, calendar, query .. '&syncToken=' .. opts.urlencode(state.token))
    if ok then
      calendar.incremental = true
      calendar.lower, calendar.upper = lower, upper
    elseif status == 410 then
      calendar.events, calendar.zone = {}, nil
      calendar.reset = true
    else
      return nil, token
    end
  end
  if not ok then
    query = query
      .. '&timeMin='
      .. opts.urlencode(format_time(lower))
      .. '&timeMax='
      .. opts.urlencode(format_time(upper))
    ok, token = pages(opts, calendar, query)
    if not ok then
      return nil, token
    end
  end
  if opts.incremental then
    if not token then
      return nil, 'missing nextSyncToken on final page'
    end
    calendar.pending = { day = day, token = token, zone = calendar.zone }
  end
  return calendar
end

return M
