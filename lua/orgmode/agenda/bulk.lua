-- Bulk actions of the agenda (Emacs: org-agenda-bulk-mark and
-- org-agenda-bulk-action): mark entries, then do one thing to all of them.
--
-- A mark remembers its entry by file, title and line (and ID when it has
-- one). Before anything is done to an entry it is looked up again in its
-- file, and an entry that cannot be told apart from another any more is left
-- alone and reported.
local Promise = require('orgmode.utils.promise')
local Date = require('orgmode.objects.date')
local utils = require('orgmode.utils')
local Input = require('orgmode.ui.input')

local M = {}

local namespace = vim.api.nvim_create_namespace('org_agenda_bulk')

---@alias OrgBulkMark OrgAgendaLineHeadlineRef

---@param a OrgAgendaLineHeadlineRef
---@param b OrgAgendaLineHeadlineRef
local function same_entry(a, b)
  if a.filename ~= b.filename then
    return false
  end
  if a.id or b.id then
    return a.id == b.id
  end
  return a.title == b.title and a.start_line == b.start_line
end

---@param marks OrgBulkMark[]
---@param ref OrgAgendaLineHeadlineRef
---@return number | nil
function M.index_of(marks, ref)
  for i, mark in ipairs(marks) do
    if same_entry(mark, ref) then
      return i
    end
  end
end

---@param marks OrgBulkMark[]
---@param ref OrgAgendaLineHeadlineRef
---@return boolean added
function M.mark(marks, ref)
  if M.index_of(marks, ref) then
    return false
  end
  table.insert(marks, vim.deepcopy(ref))
  return true
end

---@param marks OrgBulkMark[]
---@param ref OrgAgendaLineHeadlineRef
---@return boolean removed
function M.unmark(marks, ref)
  local index = M.index_of(marks, ref)
  if not index then
    return false
  end
  table.remove(marks, index)
  return true
end

---The entry of a mark as its file has it now.
---@param mark OrgBulkMark
---@param headlines { ref: OrgAgendaLineHeadlineRef, headline: any }[] every entry of the file
---@return any | nil headline
---@return string | nil reason when there is none
function M.resolve(mark, headlines)
  local same_title = {}
  for _, item in ipairs(headlines) do
    if mark.id then
      if item.ref.id == mark.id then
        return item.headline
      end
    elseif item.ref.title == mark.title then
      if item.ref.start_line == mark.start_line then
        return item.headline
      end
      table.insert(same_title, item.headline)
    end
  end
  if #same_title == 1 then
    return same_title[1]
  end
  if #same_title > 1 then
    return nil, 'moved, and other entries have the same title'
  end
  return nil, 'not found'
end

---@param file OrgFile
local function file_headlines(file)
  return vim.tbl_map(function(headline)
    return {
      headline = headline,
      ref = {
        filename = file.filename,
        id = headline:get_property('id', false),
        title = headline:get_title(),
        start_line = headline:get_range().start_line,
      },
    }
  end, file:get_headlines())
end

---Show `>` in front of every agenda line of a marked entry.
---@param bufnr number
---@param lines OrgAgendaLine[]
---@param marks OrgBulkMark[]
---@return number count of lines shown as marked
function M.show(bufnr, lines, marks)
  vim.api.nvim_buf_clear_namespace(bufnr, namespace, 0, -1)
  local count = 0
  if #marks == 0 then
    return count
  end
  local line_count = vim.api.nvim_buf_line_count(bufnr)
  for _, line in ipairs(lines) do
    if line.headline_ref and line.line_nr <= line_count and M.index_of(marks, line.headline_ref) then
      vim.api.nvim_buf_set_extmark(bufnr, namespace, line.line_nr - 1, 0, {
        virt_text = { { '>', '@org.agenda.bulk_mark' } },
        virt_text_pos = 'overlay',
        line_hl_group = '@org.agenda.bulk_line',
        priority = 200,
      })
      count = count + 1
    end
  end
  return count
end

---Line numbers shown as marked, for tests.
---@param bufnr number
---@return number[]
function M.shown(bufnr)
  return vim.tbl_map(function(mark)
    return mark[2] + 1
  end, vim.api.nvim_buf_get_extmarks(bufnr, namespace, 0, -1, {}))
end

-- The actions. Each takes what the user was asked for once, and is run with
-- the cursor on the entry in its file.

M.actions = {
  ['$'] = { name = 'archive' },
  t = { name = 'todo' },
  ['+'] = { name = 'add tag' },
  ['-'] = { name = 'remove tag' },
  s = { name = 'schedule' },
  S = { name = 'scatter' },
  f = { name = 'custom function' },
  d = { name = 'deadline' },
  r = { name = 'refile' },
}

M.prompt = 'Bulk: [$]archive [t]odo [+/-]tag [s]chedule [d]eadline [r]efile [S]catter [f]unction [p]ersist marks'

---Ask for what the action needs. Resolves to nil when the user gave nothing.
---@param key string
---@return OrgPromise<any>
function M.ask(key)
  local org = require('orgmode')
  if key == 'S' then
    return Input.open('Scatter over how many days? ', '7'):next(function(value)
      local n = tonumber(value)
      if n and n > 0 and n == math.floor(n) then
        return n
      end
    end)
  elseif key == 'f' then
    local choices = require('orgmode.config').org_agenda_bulk_custom_functions or {}
    local keys = vim.tbl_keys(choices)
    table.sort(keys)
    if #keys == 0 then
      utils.echo_warning('Configure org_agenda_bulk_custom_functions first')
      return Promise.resolve(nil)
    end
    return Input.open('Function (' .. table.concat(keys, ', ') .. '): ', ''):next(function(name)
      return choices[name]
    end)
  end
  if key == '$' then
    return Promise.resolve(true)
  end
  if key == 't' then
    local keywords = require('orgmode.config'):get_todo_keywords():all_values()
    return Input.open('Todo state (empty for none): ', '', M.complete_todo):next(function(value)
      if value == nil then
        return nil
      end
      local keyword, message = M.match_keyword(value, keywords)
      if not keyword then
        utils.echo_warning(message)
      end
      return keyword
    end)
  end
  if key == '+' or key == '-' then
    return Input.open(key == '+' and 'Tag to add: ' or 'Tag to remove: ', '', M.complete_tag):next(function(value)
      value = vim.trim(value or ''):gsub('^:', ''):gsub(':$', '')
      return value ~= '' and value or nil
    end)
  end
  if key == 's' or key == 'd' then
    local Calendar = require('orgmode.objects.calendar')
    return Calendar.new({
      date = Date.today(),
      clearable = true,
      title = key == 's' and 'Schedule the marked entries' or 'Deadline of the marked entries',
    })
      :open()
      :next(function(date, cleared)
        if cleared then
          return { cleared = true }
        end
        return date and { date = date } or nil
      end)
  end
  if key == 'r' then
    return org.capture:get_destination():next(function(destination)
      if not destination or not destination.file then
        return nil
      end
      return {
        filename = destination.file.filename,
        title = destination.headline and destination.headline:get_title() or nil,
      }
    end)
  end
  return Promise.resolve(nil)
end

---The keyword meant by what was typed: itself, in any case, or the only
---one that starts with it. Empty stands for no keyword.
---@param typed string
---@param keywords string[]
---@return string | nil keyword
---@return string | nil message when there is none
function M.match_keyword(typed, keywords)
  typed = vim.trim(typed)
  if typed == '' then
    return ''
  end
  local starting = {}
  for _, keyword in ipairs(keywords) do
    if keyword == typed then
      return keyword
    end
  end
  for _, keyword in ipairs(keywords) do
    if keyword:lower() == typed:lower() then
      return keyword
    end
    if keyword:lower():find(typed:lower(), 1, true) == 1 then
      table.insert(starting, keyword)
    end
  end
  if #starting == 1 then
    return starting[1]
  end
  if #starting > 1 then
    return nil, ('"%s" can be %s'):format(typed, table.concat(starting, ' or '))
  end
  return nil, ('"%s" is not a TODO keyword'):format(typed)
end

function M.complete_todo(arg_lead)
  return vim.tbl_filter(function(keyword)
    return keyword:lower():find(arg_lead:lower(), 1, true) == 1
  end, require('orgmode.config'):get_todo_keywords():all_values())
end

function M.complete_tag(arg_lead)
  return vim.tbl_filter(function(tag)
    return tag:lower():find(arg_lead:lower(), 1, true) == 1
  end, require('orgmode').files:get_tags())
end

---Do the action to the entry at the cursor of its file.
---@param key string
---@param arg any what `ask` resolved to
---@param headline OrgHeadline
---@return any | OrgPromise<any> `false` when nothing was changed
local function run(key, arg, headline)
  local org = require('orgmode')
  if key == 'f' then
    return arg(headline)
  elseif key == 'S' then
    local days = assert(tonumber(arg), 'Expected a number of days')
    assert(days > 0 and math.floor(days) == days, 'Expected a positive integer')
    key, arg = 's', { date = Date.today():add({ day = math.random(days) }) }
  end
  if key == '$' then
    return org.capture:refile_file_headline_to_archive(headline)
  end
  if key == 't' then
    if (headline:get_todo() or '') == arg then
      return false
    end
    -- nil when the change was refused (a blocked entry)
    local before = headline:get_todo() or ''
    return Promise.resolve(org.org_mappings:_todo_change_state(nil, arg)):next(function()
      local after = org.files:get_closest_headline():get_todo() or ''
      -- A repeating entry goes back to its first state, which is a change too
      return after ~= before or #headline:get_repeater_dates() > 0
    end)
  end
  if key == '+' or key == '-' then
    local tags = headline:get_own_tags()
    local index = nil
    for i, tag in ipairs(tags) do
      if tag == arg then
        index = i
      end
    end
    if key == '+' then
      if index then
        return false
      end
      table.insert(tags, arg)
    else
      if not index then
        return false
      end
      table.remove(tags, index)
    end
    return org.org_mappings:set_tags(tags)
  end
  if key == 's' or key == 'd' then
    local type = key == 's' and 'scheduled' or 'deadline'
    if arg.cleared then
      local old = key == 's' and headline:get_scheduled_date() or headline:get_deadline_date()
      if not old then
        return false
      end
    end
    return org.org_mappings:set_plan_date(type, arg.date, arg.cleared, headline)
  end
  if key == 'r' then
    local destination_file = org.files:load_file_sync(arg.filename)
    if not destination_file then
      error(('cannot read %s'):format(arg.filename), 0)
    end
    local destination_headline = nil
    if arg.title then
      for _, candidate in ipairs(destination_file:get_headlines()) do
        if candidate:get_title() == arg.title then
          destination_headline = candidate
          break
        end
      end
      if not destination_headline then
        error(('no entry "%s" in %s'):format(arg.title, arg.filename), 0)
      end
      local target = destination_headline:get_range()
      local source = headline:get_range()
      if
        destination_file.filename == headline.file.filename
        and target.start_line >= source.start_line
        and target.start_line <= source.end_line
      then
        error('cannot be refiled into itself', 0)
      end
    end
    return org.capture:_refile_from_org_file({
      source_headline = headline,
      destination_file = destination_file,
      destination_headline = destination_headline,
    })
  end
  error(('unknown bulk action "%s"'):format(key), 0)
end

---@class OrgBulkReport
---@field action string
---@field done string[] titles
---@field unchanged string[] titles of entries that already were as asked
---@field failed { title: string, reason: string }[]

---Do the action to every marked entry, one after the other, in the order
---they were marked (as Emacs does; it is the order they arrive in an archive
---or under a refile target). What is done to one entry can move the others,
---so each is followed by an extmark in the buffer of its file.
---@param marks OrgBulkMark[]
---@param key string
---@param arg any
---@return OrgPromise<OrgBulkReport>
function M.execute(marks, key, arg)
  local org = require('orgmode')
  ---@type OrgBulkReport
  local report = { action = M.actions[key].name, done = {}, unchanged = {}, failed = {} }
  local tracking = vim.api.nvim_create_namespace('org_agenda_bulk_tracking')

  -- Buffers loaded here stay loaded until the end, or their extmarks are lost
  local buffers = {}
  local function buffer_of(filename)
    if not buffers[filename] then
      local bufnr = vim.fn.bufadd(filename)
      local was_loaded = vim.api.nvim_buf_is_loaded(bufnr)
      if not was_loaded then
        vim.fn.bufload(bufnr)
        vim.api.nvim_set_option_value('swapfile', false, { buf = bufnr })
      end
      buffers[filename] = { bufnr = bufnr, was_loaded = was_loaded }
    end
    return buffers[filename].bufnr
  end

  local function fail(mark, reason)
    table.insert(report.failed, {
      title = mark.title,
      reason = tostring(type(reason) == 'table' and (reason.message or vim.inspect(reason)) or reason),
    })
  end

  ---@type { mark: OrgBulkMark, bufnr: number, extmark: number }[]
  local targets = {}
  for _, mark in ipairs(marks) do
    local ok, err = pcall(function()
      local file = org.files:load_file_sync(mark.filename)
      if not file then
        error('file not found', 0)
      end
      local headline, reason = M.resolve(mark, file_headlines(file))
      if not headline then
        error(reason, 0)
      end
      local bufnr = buffer_of(mark.filename)
      -- Over the whole heading line, so that the mark is known to be lost
      -- when the line is deleted (the entry went away with its parent)
      local line = headline:get_range().start_line - 1
      local extmark = vim.api.nvim_buf_set_extmark(bufnr, tracking, line, 0, {
        end_row = line + 1,
        end_col = 0,
        invalidate = true,
        undo_restore = false,
      })
      table.insert(targets, { mark = mark, bufnr = bufnr, extmark = extmark })
    end)
    if not ok then
      fail(mark, err)
    end
  end

  local function one(target)
    local mark = target.mark
    local ok, result = pcall(function()
      local position = vim.api.nvim_buf_get_extmark_by_id(target.bufnr, tracking, target.extmark, { details = true })
      if not position[1] or (position[3] and position[3].invalid) then
        error('removed by an earlier step', 0)
      end
      local file = org.files:load_file_sync(mark.filename)
      local headline = nil
      for _, candidate in ipairs(file and file:get_headlines() or {}) do
        if candidate:get_range().start_line == position[1] + 1 then
          headline = candidate
          break
        end
      end
      -- Never act on another entry than the one that was marked
      if not headline or headline:get_title() ~= mark.title then
        error('removed by an earlier step', 0)
      end
      return file:update(function()
        vim.fn.cursor({ headline:get_range().start_line, 1 })
        return run(key, arg, headline)
      end)
    end)
    local promise = ok and Promise.resolve(result) or Promise.reject(result)
    return promise:next(function(outcome)
      table.insert(outcome == false and report.unchanged or report.done, mark.title)
    end, function(err)
      fail(mark, err)
    end)
  end

  local chain = Promise.resolve()
  for _, target in ipairs(targets) do
    chain = chain:next(function()
      return one(target)
    end)
  end
  return chain:next(function()
    -- Earlier actions can insert planning lines above other marks.
    -- Use the tracked positions before releasing the source buffers.
    for _, target in ipairs(targets) do
      if vim.api.nvim_buf_is_valid(target.bufnr) then
        local pos = vim.api.nvim_buf_get_extmark_by_id(target.bufnr, tracking, target.extmark, { details = true })
        if pos[1] and not pos[3].invalid then
          target.mark.start_line = pos[1] + 1
        end
      end
    end
    for _, buffer in pairs(buffers) do
      if vim.api.nvim_buf_is_valid(buffer.bufnr) then
        vim.api.nvim_buf_clear_namespace(buffer.bufnr, tracking, 0, -1)
        -- A file that was not open before is closed again, unless a step left it unsaved
        if not buffer.was_loaded and not vim.bo[buffer.bufnr].modified and vim.fn.bufwinid(buffer.bufnr) == -1 then
          vim.api.nvim_buf_delete(buffer.bufnr, { unload = true })
        end
      end
    end
    return report
  end)
end

---@param report OrgBulkReport
---@return string[]
function M.describe(report)
  local function count(n)
    return ('%d %s'):format(n, n == 1 and 'entry' or 'entries')
  end
  local lines = { ('Bulk %s: %s changed'):format(report.action, count(#report.done)) }
  if #report.unchanged > 0 then
    lines[1] = lines[1] .. (', %s already so'):format(count(#report.unchanged))
  end
  for _, failure in ipairs(report.failed) do
    table.insert(lines, ('  not done: %s (%s)'):format(failure.title, failure.reason))
  end
  return lines
end

return M
