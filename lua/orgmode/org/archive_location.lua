local Edit = require('orgmode.files.edit')
-- Where an entry is archived (Emacs: org-archive-location).
--
--   FILE::HEADING
--
-- FILE is a file name in which `%s` stands for the name of the current
-- file; empty means the current file itself. HEADING, when given, is the
-- heading the entry goes below (`* Archive`); `%s` in it stands for the
-- file name too. `datetree/` as HEADING files the entry in a date tree, and
-- `datetree/* Heading` below that heading of the day.
--
-- The location is taken from the entry's ARCHIVE property (or that of an
-- entry above it), else the first `#+ARCHIVE:` line of the file (what Emacs
-- does in practice), else `org_archive_location`.
local config = require('orgmode.config')

local M = {}

---@param location string
---@param file string the file the entry is in
---@return { file: string, same_file: boolean, heading?: string, datetree: boolean }
function M.parse(location, file)
  local file_part, heading_part = location:match('^(.-)::(.*)$')
  if not file_part then
    file_part, heading_part = location, ''
  end
  file = vim.fs.normalize(vim.fn.fnamemodify(file, ':p'))
  local name = vim.fn.fnamemodify(file, ':t')
  local out = { datetree = false }
  file_part = vim.trim(file_part)
  if file_part == '' then
    out.file = file
  else
    local target = file_part:gsub('%%s', function()
      return name
    end)
    target = vim.fn.expand(target)
    if not target:match('^/') then
      target = vim.fn.fnamemodify(file, ':h') .. '/' .. target
    end
    out.file = vim.fs.normalize(target)
  end
  out.same_file = out.file == file
  local heading = heading_part:gsub('%%s', function()
    return name
  end)
  heading = vim.trim(heading)
  local rest = heading:match('^datetree/(.*)$')
  if rest then
    out.datetree = true
    heading = vim.trim(rest)
  end
  out.heading = heading ~= '' and heading or nil
  return out
end

---The location that holds for the entry at ROW of LINES.
---@param lines string[]
---@param row integer the heading's row
---@return string location
function M.location_at(lines, row)
  -- the ARCHIVE property of the entry or of one above it
  local function level_of(line)
    local stars = line:match('^(%*+)%s')
    return stars and #stars or nil
  end
  local level = level_of(lines[row] or '')
  local at = row
  while at and level do
    local index = at + 1
    while lines[index] and not level_of(lines[index]) do
      local value = lines[index]:match('^%s*:ARCHIVE:%s*(.-)%s*$')
      if value and value ~= '' then
        return value
      end
      if lines[index]:match('^%s*:END:%s*$') then
        break
      end
      index = index + 1
    end
    -- the entry above
    local parent
    for back = at - 1, 1, -1 do
      local other = level_of(lines[back])
      if other and other < level then
        parent = back
        level = other
        break
      end
    end
    at = parent
  end
  for _, line in ipairs(lines) do
    local value = line:match('^#%+[Aa][Rr][Cc][Hh][Ii][Vv][Ee]:%s*(.-)%s*$')
    if value and value ~= '' then
      return value
    end
  end
  return config.org_archive_location
end

local function level_of(line)
  local stars = line:match('^(%*+)%s')
  return stars and #stars or nil
end

local function blank(line)
  return line:match('^%s*$') ~= nil
end

-- A row that is followed through insertions and removals: that of the
-- entry being archived, when it is in the same file.
local tracked

local function ins(lines, at, line)
  table.insert(lines, at, line)
  if tracked and at <= tracked then
    tracked = tracked + 1
  end
end

local function del(lines, at)
  table.remove(lines, at)
  if tracked and at < tracked then
    tracked = tracked - 1
  end
end

local function subtree_end(lines, row)
  local level = level_of(lines[row])
  for index = row + 1, #lines do
    local other = level_of(lines[index])
    if other and other <= level then
      return index - 1
    end
  end
  return #lines
end

--- Put ENTRY at the end of the subtree of ROW; the empty lines the
--- subtree ended with go, and one comes before the entry when asked.
local function append_to_subtree(lines, row, entry, with_blank)
  local last = subtree_end(lines, row)
  if config.org_archive_reversed_order then
    -- Leave the parent's property drawer and introductory text in place.
    for i = row + 1, last do
      if level_of(lines[i]) then
        last = i - 1
        break
      end
    end
  end
  if with_blank then
    while last > row and blank(lines[last]) do
      del(lines, last)
      last = last - 1
    end
  else
    -- in a date tree: after the last line with text
    while last > row and blank(lines[last]) do
      last = last - 1
    end
  end
  local at = last + 1
  if with_blank then
    ins(lines, at, '')
    at = at + 1
  end
  for index, line in ipairs(entry) do
    ins(lines, at + index - 1, line)
  end
  return at
end

--- The row of the heading written as HEADING (tags after it allowed).
local function find_heading(lines, heading)
  for row, line in ipairs(lines) do
    if level_of(line) then
      local bare = line:gsub('%s+:[%w_@#%%:]+:%s*$', ''):gsub('%s+$', '')
      if bare == heading then
        return row
      end
    end
  end
  return nil
end

--- The child of PARENT (nil: the top) at LEVEL titled TITLE, made in the
--- order of the titles that look like PATTERN when it is missing.
local function child(lines, parent, level, title, pattern)
  local first = parent and parent + 1 or 1
  local last = parent and subtree_end(lines, parent) or #lines
  local before
  for row = first, last do
    if level_of(lines[row]) == level then
      local text = lines[row]:sub(level + 2)
      if text == title then
        return row
      end
      if not before and pattern and text:match(pattern) and text > title then
        before = row
      end
    end
  end
  local heading = ('*'):rep(level) .. ' ' .. title
  if before then
    ins(lines, before, heading)
    return before
  end
  if parent then
    while last > parent and blank(lines[last]) do
      last = last - 1
    end
  else
    local headings = false
    for _, line in ipairs(lines) do
      headings = headings or level_of(line) ~= nil
    end
    if headings and lines[last] and not blank(lines[last]) then
      table.insert(lines, '')
      last = last + 1
    end
  end
  ins(lines, last + 1, heading)
  return last + 1
end

local months = { 'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December' }
local weekdays = { 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday' }

--- The level an entry gets at TARGET.
function M.target_level(target)
  if target.datetree then
    return target.heading and 5 or 4
  end
  if target.heading then
    return #(target.heading:match('^%*+') or '') + 1
  end
  return 1
end

---Put ENTRY (lines, already at the level of the target) into LINES.
---@param lines string[] the file archived to; changed and returned
---@param entry string[]
---@param target table from M.parse
---@param opts { source: string, date?: { year: integer, month: integer, day: integer }, track?: integer }
---@return string[] lines, integer? row where the row opts.track is now
function M.insert(lines, entry, target, opts)
  tracked = opts.track
  lines = M._insert(lines, entry, target, opts)
  local row = tracked
  tracked = nil
  return lines, row
end

function M._insert(lines, entry, target, opts)
  -- the entry comes with the empty lines it ended with, as in Emacs
  local empty = #lines == 0 or (#lines == 1 and lines[1] == '')
  if empty and not target.same_file then
    lines = { '#    -*- mode: org -*-', '', '', ('Archived entries from file %s'):format(opts.source) }
    if not target.datetree then
      table.insert(lines, '')
    end
  end
  if target.datetree then
    local date = opts.date
    local time = os.time({ year = date.year, month = date.month, day = date.day, hour = 12 })
    local year = child(lines, nil, 1, ('%04d'):format(date.year), '^%d%d%d%d$')
    local month = child(lines, year, 2, ('%04d-%02d %s'):format(date.year, date.month, months[date.month]), '^%d%d%d%d%-%d%d ')
    local day = child(
      lines,
      month,
      3,
      ('%04d-%02d-%02d %s'):format(date.year, date.month, date.day, weekdays[tonumber(os.date('%w', time)) + 1]),
      '^%d%d%d%d%-%d%d%-%d%d '
    )
    local below = day
    if target.heading then
      below = child(lines, day, 4, (target.heading:gsub('^%*+%s*', '')), nil)
    end
    append_to_subtree(lines, below, entry, false)
    return lines
  end
  if target.heading then
    local row = find_heading(lines, target.heading)
    if not row then
      table.insert(lines, '')
      table.insert(lines, target.heading)
      row = #lines
    end
    append_to_subtree(lines, row, entry, true)
    return lines
  end
  if config.org_archive_reversed_order then
    for row, line in ipairs(lines) do
      if level_of(line) then
        for i, text in ipairs(entry) do
          ins(lines, row + i - 1, text)
        end
        return lines
      end
    end
  end
  table.insert(lines, '')
  vim.list_extend(lines, entry)
  return lines
end

local function buffer_of(path)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.fs.normalize(vim.api.nvim_buf_get_name(buf)) == path then
      return buf
    end
  end
  return nil
end

--- Replace the rows of BUF that differ, so that the rest keeps its marks.
local function set_lines(buf, lines)
  local old = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local first = 1
  while old[first] and old[first] == lines[first] do
    first = first + 1
  end
  local old_last, new_last = #old, #lines
  while old_last >= first and new_last >= first and old[old_last] == lines[new_last] do
    old_last = old_last - 1
    new_last = new_last - 1
  end
  vim.api.nvim_buf_set_lines(buf, first - 1, old_last, false, vim.list_slice(lines, first, new_last))
end

--- The lines of the file of HEADLINE as they are now.
function M.lines_of(file)
  local buf = buffer_of(vim.fs.normalize(file.filename))
  if buf then
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false), buf
  end
  return vim.fn.readfile(file.filename), nil
end

--- Prepare the complete entry in memory. A temporary file could expose
--- decrypted text and would run the save hooks before the entry is ready.
local function prepare(entry, change)
  local buf = vim.api.nvim_create_buf(false, true)
  local ok, result = pcall(function()
    local name = vim.fn.tempname() .. '.org'
    vim.api.nvim_buf_set_name(buf, name)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, entry)
    vim.api.nvim_buf_call(buf, function()
      change(require('orgmode.files.file'):new({ filename = name, buf = buf }))
    end)
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  end)
  vim.api.nvim_buf_delete(buf, { force = true })
  if not ok then
    error(result, 0)
  end
  return result
end

---Move HEADLINE below the entry "Archive" of its own level, tagged
---ARCHIVE, that is made as the last entry beside it when missing (Emacs:
---org-archive-to-archive-sibling, C-c C-x A).
function M.archive_sibling(capture, headline)
  local utils = require('orgmode.utils')
  local Date = require('orgmode.objects.date')
  local file = headline.file
  local range = headline:get_range()
  local level = headline:get_level()
  local parent = headline:get_parent_headline()
  local parent_row = parent and parent:get_range().start_line

  local entry = capture:_adapt_headline_level(headline, level, false)
  entry = prepare(entry, function(scratch_file)
    scratch_file:get_closest_headline({ 1, 0 }):set_property('ARCHIVE_TIME', Date.now():to_string())
    scratch_file:get_closest_headline({ 1, 0 }):align_tags()
  end)

  local lines, buf = M.lines_of(file)
  if not buf then
    buf = vim.fn.bufadd(file.filename)
    vim.fn.bufload(buf)
    lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  end
  local last = range.end_line
  while lines[last + 1] and blank(lines[last + 1]) do
    last = last + 1
    table.insert(entry, '')
  end

  tracked = range.start_line
  local first = parent_row and parent_row + 1 or 1
  local stop = parent_row and subtree_end(lines, parent_row) or #lines
  local sibling
  for row = first, stop do
    if level_of(lines[row]) == level and lines[row]:match('^%*+%s+Archive%s+.*:ARCHIVE:') then
      sibling = row
    end
  end
  if not sibling then
    local heading = ('*'):rep(level) .. ' Archive'
    local tags = ':ARCHIVE:'
    heading = heading .. (' '):rep(math.max(1, 77 - #heading - #tags)) .. tags
    local at = stop
    while at > (parent_row or 0) and lines[at] and blank(lines[at]) do
      at = at - 1
    end
    ins(lines, at + 1, heading)
    sibling = at + 1
  end
  append_to_subtree(lines, sibling, entry, false)
  local row = tracked
  tracked = nil
  local count = range.end_line - range.start_line + 1
  while lines[row + count] and blank(lines[row + count]) do
    count = count + 1
  end
  for _ = 1, count do
    table.remove(lines, row)
  end
  set_lines(buf, lines)
  utils.echo_info('Archived to the sibling "Archive"')
end

--- For the key: the entry at the cursor.
function M.archive_sibling_at_cursor()
  local org = require('orgmode')
  return M.archive_sibling(org.capture, org.files:get_closest_headline())
end

---Archive HEADLINE to TARGET, including the default archive file.
---@param capture table the capture object (for its files and level change)
---@param headline OrgHeadline
---@param target table from M.parse
function M.archive(capture, headline, target)
  local utils = require('orgmode.utils')
  local Date = require('orgmode.objects.date')
  local file = headline.file
  if not target.same_file then
    Edit.check_destination(target.file)
  end

  local todo_state = headline:get_todo()
  local category = headline:get_category()
  local outline_path = headline:get_outline_path()
  local own_tags = headline:get_own_tags()
  local inherited_tags = vim.tbl_filter(function(tag)
    return not vim.tbl_contains(own_tags, tag)
  end, headline:get_tags())
  local closed = headline:get_closed_date()
  local range = headline:get_range()
  local old_level = headline:get_level()
  local level = M.target_level(target)

  local entry = headline:get_lines()
  if level ~= old_level then
    entry = capture:_adapt_headline_level(headline, level - 1, false)
  end

  entry = prepare(entry, function(scratch_file)
    local archived = scratch_file:get_closest_headline({ 1, 0 })
    if target.same_file and #inherited_tags > 0 then
      local tags = vim.list_extend(vim.deepcopy(inherited_tags), own_tags)
      archived:set_tags(':' .. table.concat(tags, ':') .. ':')
      archived = scratch_file:get_closest_headline({ 1, 0 })
    end
    archived:set_property('ARCHIVE_TIME', Date.now():to_string())
    archived:set_property('ARCHIVE_FILE', vim.fn.fnamemodify(file.filename, ':~'))
    if outline_path ~= '' then
      archived:set_property('ARCHIVE_OLPATH', outline_path)
    end
    archived:set_property('ARCHIVE_CATEGORY', category)
    if todo_state then
      archived:set_property('ARCHIVE_TODO', todo_state)
    end
    if #inherited_tags > 0 then
      archived:set_property('ARCHIVE_ITAGS', table.concat(inherited_tags, ' '))
    end
    if level ~= old_level then
      scratch_file:get_closest_headline({ 1, 0 }):align_tags()
    end
  end)

  -- Keep the original state in ARCHIVE_TODO. Use the source file's
  -- keywords, including its local #+TODO sequences, for the archived copy.
  local mark = config.org_archive_mark_done
  if mark and todo_state and not headline:is_done() then
    local done
    for _, keyword in ipairs(file:get_todo_keywords():all()) do
      if keyword.type == 'DONE' then
        done = done or keyword.value
        if keyword.value == mark then
          done = mark
          break
        end
      end
    end
    if done then
      local stars, state, rest = entry[1]:match('^(%*+%s+)(%S+)(.*)$')
      if state == todo_state then
        entry[1] = stars .. done .. rest
      end
    end
  end

  local today = os.date('*t')
  local date = closed and { year = closed.year, month = closed.month, day = closed.day }
    or { year = today.year, month = today.month, day = today.day }
  local opts = { source = file.filename, date = date }

  local source_lines, source_buf = M.lines_of(file)
  if not source_buf then
    source_buf = vim.fn.bufadd(file.filename)
    vim.fn.bufload(source_buf)
    source_lines = vim.api.nvim_buf_get_lines(source_buf, 0, -1, false)
  end
  -- the entry goes with the empty lines after it
  local last = range.end_line
  while source_lines[last + 1] and blank(source_lines[last + 1]) do
    last = last + 1
    table.insert(entry, '')
  end

  if target.same_file then
    -- as in Emacs: first the copy, then the entry itself goes
    opts.track = range.start_line
    local lines, row = M.insert(source_lines, entry, target, opts)
    local count = range.end_line - range.start_line + 1
    -- with the empty lines that follow it now
    while lines[row + count] and blank(lines[row + count]) do
      count = count + 1
    end
    for _ = 1, count do
      table.remove(lines, row)
    end
    set_lines(source_buf, lines)
    utils.echo_info(('Archived under heading: %s'):format(target.heading or '(end of file)'))
    return
  end

  -- Write the entry, header and archive properties together. A rejected
  -- write leaves the source intact, including for newly created archives.
  vim.fn.mkdir(vim.fn.fnamemodify(target.file, ':h'), 'p')
  local check_source = Edit.watch_source(source_buf)
  local destination = require('orgmode.files.file'):new({ filename = target.file })
  destination:update_sync(function()
    local buf = vim.api.nvim_get_current_buf()
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    set_lines(buf, M.insert(lines, entry, target, opts))
  end)
  check_source()
  -- Delete the exact rows so marks on identical adjacent headings survive.
  vim.api.nvim_buf_set_lines(source_buf, range.start_line - 1, last, true, {})
  utils.echo_info(('Archived to %s'):format(target.file))
end

return M
