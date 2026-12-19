local History = require('orgmode.clock.history')
local Duration = require('orgmode.objects.duration')
local utils = require('orgmode.utils')
local Promise = require('orgmode.utils.promise')
local Input = require('orgmode.ui.input')
local Date = require('orgmode.objects.date')
local config = require('orgmode.config')

---@class OrgClock
---@field files OrgFiles
---@field clocked_headline OrgHeadline|nil
local Clock = {}

function Clock:new(opts)
  local data = {
    files = opts.files,
    clocked_headline = nil,
  }
  setmetatable(data, self)
  self.__index = self
  data:init()
  return data
end

-- When first loading, check if there are active clocks.
-- Scanning every file requires all of them to be parsed, so wait until they
-- are loaded instead of blocking the caller.
function Clock:init()
  self.files:load():next(function()
    self:update_clocked_headline()
    if config.org_clock_persist and not self.clocked_headline then
      -- Only on startup. Normal clock commands already know the active entry.
      for _, file in ipairs(History.files(self.files)) do
        if not file:is_archive_file() and file:has_running_clock_candidate() then
          for _, headline in ipairs(file:get_headlines()) do
            if headline:is_clocked_in() then
              self.clocked_headline = headline
              self:_watch_idle()
              return
            end
          end
        end
      end
    end
  end)
end

function Clock:update_clocked_headline()
  local last_clocked_headline = self.files:get_clocked_headline() or self:_get_clocked_headline_in_current_file()
  if last_clocked_headline and last_clocked_headline:is_clocked_in() then
    self.clocked_headline = last_clocked_headline
    self:_watch_idle()
  end
end

-- The current file is not always one of the agenda files, but it can still
-- have a running clock, e.g. after a clock out was undone.
---@private
---@return OrgHeadline|nil
function Clock:_get_clocked_headline_in_current_file()
  if vim.bo.filetype ~= 'org' then
    return nil
  end
  local file = self.files:load_file_sync(utils.current_file_path())
  if not file or not file:has_running_clock_candidate() then
    return nil
  end
  for _, headline in ipairs(file:get_headlines()) do
    if headline:is_clocked_in() then
      return headline
    end
  end
  return nil
end

function Clock:has_clocked_headline()
  self:update_clocked_headline()
  return self.clocked_headline ~= nil
end

function Clock:org_clock_in()
  self:update_clocked_headline()
  local item = self.files:get_closest_headline()
  if item:is_clocked_in() then
    return utils.echo_info(string.format('Clock continues in "%s"', item:get_title()))
  end

  local promise = Promise.resolve()

  if self.clocked_headline and self.clocked_headline:is_clocked_in() then
    local file = self.clocked_headline.file
    promise = file:update(function()
      local clocked_item = file:reload_sync():get_closest_headline({ self.clocked_headline:get_range().start_line, 0 })
      clocked_item:clock_out()
    end)
  end

  return promise:next(function()
    item:clock_in(self:_continuous_start())
    History.remember(item.file.filename)
    self.clocked_headline = item
    self:_watch_idle()
  end)
end

---With `org_clock_continuously` a clock starts when the last one stopped.
---@private
---@return OrgDate | nil
function Clock:_continuous_start()
  if config.org_clock_continuously and self.last_out then
    return self.last_out
  end
  return nil
end

---@param at? OrgDate when the clock stops; now when nil
function Clock:org_clock_out(at)
  self:update_clocked_headline()
  if not self.clocked_headline or not self.clocked_headline:is_clocked_in() then
    return
  end

  local headline = self.clocked_headline
  self.last_out = at or Date.now({ active = false })
  self.clocked_headline = nil
  if vim.api.nvim_get_current_buf() == headline.file:bufnr() then
    headline:clock_out(at)
    return
  end
  -- the clock runs in a file that is not the one shown
  return headline.file:update(function()
    local there = headline.file:reload_sync():get_closest_headline({ headline:get_range().start_line, 0 })
    there:clock_out(at)
  end)
end

---The entries clocked most recently, the latest first (Emacs: the clock
---history). Read from the CLOCK lines of the files, so it outlives a
---restart.
---@param count? integer
---@return { headline: OrgHeadline, at: integer, running: boolean }[]
function Clock:history(count)
  count = count or config.org_clock_history_length or 5
  local found = {}
  for _, file in ipairs(History.files(self.files)) do
    local has_clock = false
    for _, line in ipairs(file.lines or {}) do
      if line:find('CLOCK:', 1, true) then
        has_clock = true
        break
      end
    end
    if has_clock and not file:is_archive_file() then
      for _, headline in ipairs(file:get_headlines()) do
        local logbook = headline:get_logbook()
        local latest, running
        for _, item in ipairs(logbook and logbook.items or {}) do
          local at = (item.end_time or item.start_time).timestamp
          if not item.end_time then
            running = true
            at = math.huge
          end
          if not latest or at > latest then
            latest = at
          end
        end
        if latest then
          table.insert(found, { headline = headline, at = latest, running = running or false })
        end
      end
    end
  end
  table.sort(found, function(a, b)
    if a.at ~= b.at then
      return a.at > b.at
    end
    return a.headline:get_title() < b.headline:get_title()
  end)
  return vim.list_slice(found, 1, count)
end

---Clock in to an entry that may be in another file than the one shown.
---@param headline OrgHeadline
---@return OrgPromise
function Clock:clock_in_headline(headline)
  self:update_clocked_headline()
  if headline:is_clocked_in() then
    utils.echo_info(string.format('Clock continues in "%s"', headline:get_title()))
    return Promise.resolve()
  end
  local promise = Promise.resolve()
  if self.clocked_headline and self.clocked_headline:is_clocked_in() then
    promise = Promise.resolve(self:org_clock_out())
  end
  return promise:next(function()
    return headline.file:update(function()
      local there = headline.file:reload_sync():get_closest_headline({ headline:get_range().start_line, 0 })
      there:clock_in(self:_continuous_start())
      History.remember(there.file.filename)
      self.clocked_headline = there
      self:_watch_idle()
    end)
  end)
end

---Clock in to the entry clocked last (Emacs: org-clock-in-last, C-c C-x C-x).
function Clock:org_clock_in_last()
  for _, entry in ipairs(self:history()) do
    if entry.running then
      return utils.echo_info(string.format('Clock continues in "%s"', entry.headline:get_title()))
    end
    return self:clock_in_headline(entry.headline)
  end
  return utils.echo_info('No entry has been clocked yet')
end

---Choose one of the entries clocked recently and clock in to it, or go to
---it (Emacs: C-u C-c C-x C-i, C-u C-c C-x C-j).
---@param action? 'clock_in' | 'goto'
function Clock:org_clock_select(action)
  local history = self:history()
  if #history == 0 then
    return utils.echo_info('No entry has been clocked yet')
  end
  local labels = {}
  for index, entry in ipairs(history) do
    labels[index] = ('%s%s  (%s)'):format(
      entry.running and '[running] ' or '',
      entry.headline:get_title(),
      vim.fn.fnamemodify(entry.headline.file.filename, ':t')
    )
  end
  return Promise.new(function(resolve)
    vim.ui.select(labels, { prompt = action == 'goto' and 'Go to clocked entry:' or 'Clock in to:' }, function(_, index)
      resolve(index)
    end)
  end):next(function(index)
    local entry = index and history[index]
    if not entry then
      return
    end
    if action == 'goto' then
      return utils.goto_headline(entry.headline)
    end
    return self:clock_in_headline(entry.headline)
  end)
end

-- What asks how to resolve idle time; replaced in tests.
Clock._ask_idle = function(minutes, title)
  local choice = vim.fn.confirm(
    ('You were away for %d minutes while clocked in to "%s".'):format(minutes, title),
    '&Keep the time\n&Subtract it, stay clocked in\nSubtract it, clock &out\n&Cancel the clock',
    1
  )
  return ({ 'keep', 'subtract', 'out', 'cancel' })[choice] or 'keep'
end

-- The time in seconds; replaced in tests.
Clock._now = function()
  return os.time()
end

---Called on every key: after `org_clock_idle_time` minutes without one,
---while a clock runs, ask what to do with the time away (Emacs:
---org-clock-idle-time).
---@return string | nil choice what was chosen, nil when nothing was asked
function Clock:check_idle()
  local now = Clock._now()
  local last = self.last_activity
  self.last_activity = now
  local limit = tonumber(config.org_clock_idle_time)
  if not limit or limit <= 0 or not last or self._resolving then
    return nil
  end
  if now - last < limit * 60 then
    return nil
  end
  if not self.clocked_headline or not self.clocked_headline:is_clocked_in() then
    return nil
  end
  self._resolving = true
  local idle_start = Date.from_timestamp(last, { active = false })
  local choice = Clock._ask_idle(math.floor((now - last) / 60), self.clocked_headline:get_title())
  local headline = self.clocked_headline
  local ok, err = pcall(function()
    if choice == 'cancel' then
      self:org_clock_cancel()
    elseif choice == 'out' then
      self:org_clock_out(idle_start)
    elseif choice == 'subtract' then
      local done = self:org_clock_out(idle_start)
      self.last_out = nil
      Promise.resolve(done):next(function()
        return self:clock_in_headline(headline)
      end)
    end
  end)
  self._resolving = false
  self.last_activity = Clock._now()
  if not ok then
    utils.echo_warning(tostring(err))
  end
  return choice
end

---Start watching for idle time, once a clock runs and the option is set.
---@private
function Clock:_watch_idle()
  if self._watching or not tonumber(config.org_clock_idle_time) then
    return
  end
  self._watching = true
  self.last_activity = Clock._now()
  vim.on_key(function()
    if self.clocked_headline then
      vim.schedule(function()
        self:check_idle()
      end)
    else
      self.last_activity = Clock._now()
    end
  end, vim.api.nvim_create_namespace('orgplus_clock_idle'))
end

function Clock:org_clock_cancel()
  self:update_clocked_headline()
  if not self.clocked_headline or not self.clocked_headline:is_clocked_in() then
    return utils.echo_info('No active clock')
  end

  self.clocked_headline:cancel_active_clock()
  self.clocked_headline = nil
  utils.echo_info('Clock canceled')
end

function Clock:org_clock_goto()
  self:update_clocked_headline()
  if not self.clocked_headline then
    return utils.echo_info('No active or recent clock task')
  end

  if not self.clocked_headline:is_clocked_in() then
    utils.echo_info('No running clock, this is the most recently clocked task')
  end

  utils.goto_headline(self.clocked_headline)
end

function Clock:org_set_effort()
  local item = self.files:get_closest_headline()
  -- TODO: Add Effort_ALL property as autocompletion
  local current_effort = item:get_property('Effort')
  return Input.open('Effort: ', current_effort or ''):next(function(effort)
    if not effort then
      return false
    end
    local duration = Duration.parse(effort)
    if duration == nil then
      return utils.echo_error('Invalid duration format: ' .. effort)
    end
    item:set_property('Effort', effort)
    return item
  end)
end

function Clock:get_statusline()
  if not self.clocked_headline or not self.clocked_headline:is_clocked_in() then
    return ''
  end

  local effort = self.clocked_headline:get_property('effort', false)
  local total = self.clocked_headline:get_logbook():get_total_with_active():to_string()
  if effort then
    return string.format('(Org) [%s/%s] (%s)', total, effort or '', self.clocked_headline:get_title())
  end
  return string.format('(Org) [%s] (%s)', total, self.clocked_headline:get_title())
end

return Clock
