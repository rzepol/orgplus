local Promise = require('orgmode.utils.promise')
local utils = require('orgmode.utils')
local ts_utils = require('orgmode.utils.treesitter')
local Headline = require('orgmode.files.headline')
local ts = vim.treesitter
local config = require('orgmode.config')
local Block = require('orgmode.files.elements.block')
local Hyperlink = require('orgmode.org.links.hyperlink')
local Range = require('orgmode.files.elements.range')
local Footnote = require('orgmode.objects.footnote')
local Memoize = require('orgmode.utils.memoize')
local Buffers = require('orgmode.state.buffers')
local Disk = require('orgmode.files.disk')
local Edit = require('orgmode.files.edit')

local clean_empty_line = vim.fn.has('nvim-0.13') == 1 or vim.fn.has('nvim-0.12.3') == 1

-- Shared by all files, so an OrgFile created again for the same path never gets
-- a version that a handle built from the earlier one still holds
local last_version = 0
local function next_version()
  last_version = last_version + 1
  return last_version
end

---@class OrgFileMetadata
---@field stamp string Disk stamp at the last lookup
---@field mtime number File modified time in nanoseconds
---@field mtime_sec number File modified time in seconds
---@field changedtick number
---@field bufnr? number Buffer the content was read from, nil when read from disk. Its text may differ from the disk

---@class OrgFileOpts
---@field filename string
---@field lines? string[]
---@field buf? number
---@field stat? uv.fs_stat.result Stat of the file, if it was already read

---@class OrgFile
---@field filename string
---@field buf number
---@field index number
---@field lines string[]
---@field content string
---@field version number Changes with every content change, never repeats across files
---@field metadata OrgFileMetadata
---@field parser vim.treesitter.LanguageTree
---@field root TSNode
---@field memoize_cache? table Memoized method results, released with the file
local OrgFile = {}

-- The root node id only changes on a re-parse, so a buffer edited since the
-- last parse would still hit results built for the old tree. The changedtick
-- in the key turns that into a miss, and the method re-parses when it runs.
local memoize = Memoize:new(OrgFile, function(self)
  local tick = 0
  local bufnr = self:bufnr()
  if bufnr > -1 then
    tick = vim.api.nvim_buf_get_changedtick(bufnr)
  end
  return self, table.concat({ 'file', self.root and self.root:id() or '', tick }, '_')
end)

local function set_stat(metadata, stat)
  metadata.stamp = Disk.stamp(stat)
  -- Retain the individual fields for callers inspecting file metadata.
  metadata.mtime = stat and stat.mtime.nsec or 0
  metadata.mtime_sec = stat and stat.mtime.sec or 0
end

---Constructor function, should not be used directly
---@param opts OrgFileOpts
---@return OrgFile
function OrgFile:new(opts)
  local stat = opts.stat or vim.uv.fs_stat(opts.filename)
  local data = {
    filename = opts.filename,
    index = 0,
    buf = opts.buf or -1,
    lines = opts.lines or {},
    content = table.concat(opts.lines or {}, '\n'),
    version = next_version(),
    metadata = {
      changedtick = opts.buf and vim.api.nvim_buf_get_changedtick(opts.buf) or 0,
    },
  }
  set_stat(data.metadata, stat)
  local this = setmetatable(data, self)
  if this.buf > 0 then
    this:_update_lines(this:_get_lines(this.buf))
    this.metadata.bufnr = this.buf
  end
  return this
end

--- Do not pair bytes from an earlier read with a newer file identity.
--- Bound retries if another process is continuously rewriting this file.
local function read_stable(path, stat, accept, retries)
  return utils.readfile(path, { schedule = true }):next(function(lines)
    local current = Disk.stat(path)
    if not current then
      return false
    end
    if Disk.stamp(stat) == Disk.stamp(current) then
      return accept(lines, current)
    end
    if retries == 0 then
      error(path .. ' keeps changing during read', 0)
    end
    return read_stable(path, current, accept, retries - 1)
  end, function(err)
    if Disk.current(path) == '' then
      return false
    end
    error(err, 0)
  end)
end

---Load the file
---@return OrgPromise<OrgFile | false>
function OrgFile.load(filename, from_buffer)
  local bufnr = Buffers.get_buffer_by_filename(filename)

  if bufnr > -1 and vim.api.nvim_buf_is_loaded(bufnr) and vim.bo[bufnr].filetype == 'org' then
    return OrgFile:new({ filename = filename, buf = bufnr }):reload(from_buffer)
  end

  if not utils.is_org_file(filename) then
    return Promise.resolve(false)
  end

  -- Start the first stat without blocking agenda startup.
  return Promise.new(function(resolve)
    vim.uv.fs_stat(filename, function(err, stat)
      vim.schedule(function()
        resolve(not err and stat or false)
      end)
    end)
  end):next(function(stat)
    if not stat then
      return false
    end
    return read_stable(filename, stat, function(lines, current)
      local file = OrgFile:new({ filename = filename, lines = lines, stat = current })
      if file:bufnr() > -1 then
        return file:reload(from_buffer)
      end
      return file
    end, 2)
  end)
end

---Reload if either the buffer or its backing file changed. A buffer always
---wins over disk while it has edits. Its last *saved* stamp lives in Disk.
---@return OrgPromise<OrgFile | false>
function OrgFile:reload(from_buffer)
  local bufnr = self:bufnr()
  local stat = Disk.stat(self.filename)
  local changed = Disk.stamp(stat) ~= self.metadata.stamp
  if not from_buffer and bufnr > -1 and stat and not vim.bo[bufnr].modified and Disk.stale(bufnr) then
    local ok, err = Disk.refresh(bufnr)
    bufnr = self:bufnr()
    if not ok and err and bufnr > -1 then
      return Promise.reject(err)
    end
    stat = Disk.stat(self.filename)
  end
  if bufnr > -1 then
    local tick = vim.api.nvim_buf_get_changedtick(bufnr)
    if self.metadata.bufnr ~= bufnr or self.metadata.changedtick ~= tick then
      self:_update_lines(self:_get_lines(bufnr))
      self.metadata.changedtick = tick
    end
    self.metadata.bufnr = bufnr
    if not from_buffer or not Disk.stale(bufnr) then
      set_stat(self.metadata, stat)
    end
    return Promise.resolve(self)
  end
  if not stat and (self.metadata.stamp ~= '' or self.metadata.bufnr) then
    return Promise.resolve(false)
  end
  if stat and (changed or self.metadata.bufnr) then
    return read_stable(self.filename, stat, function(lines, current)
      if self:bufnr() > -1 then
        return self:reload(from_buffer)
      end
      self:_update_lines(lines)
      self.metadata.bufnr = nil
      set_stat(self.metadata, current)
      return self
    end, 2)
  end
  return Promise.resolve(self)
end

---sync reload the file if it has been modified
---@param timeout? number
---@return OrgFile
function OrgFile:reload_sync(timeout)
  local current = self:reload():wait(timeout)
  assert(current, self.filename .. ' no longer exists')
  return current
end

---@param action fun(...:OrgFile):any
function OrgFile:update(action)
  local current = self.filename == utils.current_file_path()
  local update = Edit.run(self.filename, function()
    return action(self)
  end, { stamp = self.metadata.stamp })
  if current then
    return update
  end
  return update:next(function(result)
    return self:reload():next(function()
      return result
    end)
  end)
end

---@param action fun(...:OrgFile):any
function OrgFile:update_sync(action, timeout)
  return self:update(action):wait(timeout)
end

--- Check the buffer identity and changedtick as well as its disk stamp.
---@return boolean
function OrgFile:is_modified()
  local bufnr = self:bufnr()
  if bufnr > -1 then
    local cur_changedtick = vim.api.nvim_buf_get_changedtick(bufnr)
    if self.metadata.bufnr ~= bufnr or cur_changedtick ~= self.metadata.changedtick then
      return true
    end
  elseif self.metadata.bufnr then
    return true
  end
  return Disk.current(self.filename) ~= self.metadata.stamp
end

---Parse the file and update the root node
---@param skip_if_not_modified? boolean If true, skip parsing the file if it has not been modified
---@return TSNode
function OrgFile:parse(skip_if_not_modified)
  if skip_if_not_modified and self.root and not self:is_modified() then
    return self.root
  end
  self.parser = self:_get_parser()
  local trees = self.parser:parse()
  self.root = trees[1]:root()
  return self.root
end

---Parse the file in small steps, without blocking the editor.
---After this, `parse` returns the parsed tree right away.
---@return OrgPromise<TSNode>
function OrgFile:parse_async()
  if self.root and not self:is_modified() then
    return Promise.resolve(self.root)
  end
  -- Buffers are parsed by the highlighter already, and an async parse never
  -- finishes if the buffer is deleted in the middle of it
  if self:bufnr() > -1 then
    return Promise.resolve(self:parse())
  end

  return Promise.new(function(resolve)
    local parser = self:_get_parser()
    parser:parse(nil, function(err, trees)
      -- A parse that takes longer than 'redrawtime' is cancelled, finish it synchronously
      if err or not trees then
        return resolve(self:parse())
      end
      self.parser = parser
      self.root = trees[1]:root()
      resolve(self.root)
    end)
  end)
end

---Parse the given tree-sitter query
---Prefer get_ts_captures if detailed node information is not required
---@param query string
---@param parent_node? TSNode
function OrgFile:get_ts_matches(query, parent_node)
  self:parse()
  parent_node = parent_node or self.root
  if not parent_node then
    return {}
  end
  local ts_query = ts_utils.get_query(query)
  local matches = {}

  for _, match, _ in ts_query:iter_matches(parent_node, self:get_source(), nil, nil, { all = true }) do
    local items = {}
    for id, nodes in pairs(match) do
      local name = ts_query.captures[id]
      for _, node in ipairs(nodes) do
        local node_text = self:get_node_text_list(node)
        items[name] = {
          node = node,
          text_list = node_text,
          text = node_text[1],
        }
      end
    end
    table.insert(matches, items)
  end
  return matches
end

---@param query string
---@param node? TSNode
---@return TSNode[]
function OrgFile:get_ts_captures(query, node)
  self:parse()
  node = node or self.root
  if not node then
    return {}
  end
  local ts_query = ts_utils.get_query(query)
  local matches = {}

  for _, match in ts_query:iter_captures(node, self:get_source()) do
    table.insert(matches, match)
  end
  return matches
end

memoize('get_headlines')
---@return OrgHeadline[]
function OrgFile:get_headlines()
  if self:is_archive_file() then
    return {}
  end
  local matches = self:get_ts_captures('(section (headline) @headline)')
  local headlines = {}
  local outline = require('orgmode.files.outline')
  for _, node in ipairs(matches) do
    -- The END line of an inline task parses as a heading but is not an entry.
    -- Checked on the node's text: a headline object built on END resolves to
    -- the task it closes.
    if not outline.is_inline_end(self:get_node_text(node)) then
      table.insert(headlines, Headline:new(node, self))
    end
  end
  return headlines
end

memoize('get_top_level_headlines')
---@return OrgHeadline[]
function OrgFile:get_top_level_headlines()
  if self:is_archive_file() then
    return {}
  end
  local matches = self:get_ts_captures('(document (section (headline) @headline))')
  return vim.tbl_map(function(node)
    return Headline:new(node, self)
  end, matches)
end

memoize('get_headlines_including_archived')
---@return OrgHeadline[]
function OrgFile:get_headlines_including_archived()
  local matches = self:get_ts_captures('(section (headline) @headline)')
  return vim.tbl_map(function(node)
    return Headline:new(node, self)
  end, matches)
end

---@param title string
---@param exact? boolean
---@return OrgHeadline[]
function OrgFile:find_headlines_by_title(title, exact)
  return vim.tbl_filter(function(item)
    local pattern = '^' .. vim.pesc(title:lower())
    if exact then
      pattern = pattern .. '$'
    end
    return item:get_title():lower():match(pattern)
  end, self:get_headlines())
end

---@param title string
---@return OrgHeadline | nil
function OrgFile:find_headline_by_title(title)
  return utils.find(self:get_headlines(), function(item)
    return item:get_title():lower() == title:lower()
  end)
end

---Find headlines with the given ID as their own property
---@param id string
---@return OrgHeadline[]
function OrgFile:find_headlines_by_id(id)
  return vim.tbl_filter(function(item)
    return item:get_property('id', false) == id
  end, self:get_headlines())
end

---@param outline_key string see OrgHeadline:get_outline_key()
---@return OrgHeadline[]
function OrgFile:find_headlines_by_outline_key(outline_key)
  return vim.tbl_filter(function(item)
    return item:get_outline_key() == outline_key
  end, self:get_headlines())
end

memoize('get_todo_keywords')
function OrgFile:get_todo_keywords()
  -- `#+SEQ_TODO:` is another name for `#+TODO:`; the keywords of
  -- `#+TYP_TODO:` are read as a sequence too
  local todo_directives = self:_get_directive({ 'todo', 'seq_todo', 'typ_todo' }, true)

  if not todo_directives then
    return config:get_todo_keywords()
  end

  if type(todo_directives) ~= 'table' then
    todo_directives = { todo_directives }
  end

  local keywords_data = {}
  for _, directive in ipairs(todo_directives) do
    local keywords = vim.split(vim.trim(directive), '%s+')
    table.insert(keywords_data, keywords)
  end

  return config:build_todo_keywords(keywords_data)
end

---@return OrgHeadline[]
function OrgFile:get_unfinished_todo_entries()
  if self:is_archive_file() then
    return {}
  end

  return vim.tbl_filter(function(headline)
    return not headline:is_archived() and headline:is_todo()
  end, self:get_headlines())
end

---@param search OrgSearch
---@param todo_only boolean
---@return OrgHeadline[]
function OrgFile:apply_search(search, todo_only)
  if self:is_archive_file() then
    return {}
  end

  return vim.tbl_filter(function(item)
    ---@cast item OrgHeadline
    if item:is_archived() or (todo_only and not item:is_todo()) then
      return false
    end

    local deadline = item:get_deadline_date()
    local scheduled = item:get_scheduled_date()
    local closed = item:get_closed_date()
    local properties = item:get_own_properties()
    local priority = item:get_priority()
    local level = item:get_level()

    return search:check({
      props = vim.tbl_extend('keep', {}, properties, {
        category = item:get_category(),
        deadline = deadline and deadline:to_wrapped_string(true),
        scheduled = scheduled and scheduled:to_wrapped_string(true),
        closed = closed and closed:to_wrapped_string(false),
        priority = priority,
        todo = item:get_todo() or '',
        level = level,
      }),
      tags = item:get_tags(),
      tag_groups = self:get_tag_groups(),
      todo = item:get_todo() or '',
    })
  end, self:get_headlines())
end

---@param search_term string
---@param no_escape? boolean
---@param ignore_archive_flag? boolean
---@return OrgHeadline[]
function OrgFile:find_headlines_matching_search_term(search_term, no_escape, ignore_archive_flag)
  if self:is_archive_file() and not ignore_archive_flag then
    return {}
  end
  local term = search_term:lower()
  if not no_escape then
    term = vim.pesc(term)
  end

  return vim.tbl_filter(function(item)
    return item:matches_search_term(term)
  end, self:get_headlines_including_archived())
end

---Find headlines where property value is matching the term partially from start
---@param property_name string
---@param term string
---@return OrgHeadline[]
function OrgFile:find_headlines_with_property_matching(property_name, term)
  return vim.tbl_filter(function(item)
    local property = item:get_property(property_name)
    return property and property:lower():match('^' .. vim.pesc(term:lower()))
  end, self:get_headlines())
end

---Find headlines where property value is matching the term exactly
---@param property_name string
---@param term string
---@return OrgHeadline[]
function OrgFile:find_headlines_with_property(property_name, term)
  return vim.tbl_filter(function(item)
    local property = item:get_property(property_name)
    return property and property:lower() == term:lower()
  end, self:get_headlines())
end

memoize('get_opened_headlines')
---@return OrgHeadline[]
function OrgFile:get_opened_headlines()
  if self:is_archive_file() then
    return {}
  end

  return vim.tbl_filter(function(headline)
    return not headline:is_archived()
  end, self:get_headlines())
end

--- Check if this file is an org archive file
--- @return boolean
function OrgFile:is_archive_file()
  return vim.fn.fnamemodify(self.filename, ':e') == 'org_archive'
end

function OrgFile:closest_headline_node(cursor)
  self:parse()
  if not cursor then
    cursor = vim.api.nvim_win_get_cursor(0)
  end
  local node = self:_closest_headline_node(cursor)
  if not node then
    return nil
  end
  -- An inline task (15 or more stars) ends at its END line. The text after
  -- it belongs to the entry around it, and END is not an entry of its own.
  local stars = node:field('stars')[1]
  local _, _, _, stars_end = (stars or node):range()
  local outline = require('orgmode.files.outline')
  local min_level = outline.config.inline_min_level
  if not stars or not min_level or stars_end < min_level then
    return node
  end
  local bufnr = self:bufnr()
  local lines = bufnr > -1 and vim.api.nvim_buf_get_lines(bufnr, 0, -1, false) or self.lines
  local region = outline.inline_regions(lines)[cursor[1]]
  if region == 'end' then
    local first = outline.inline_task_at(lines, cursor[1])
    return first and self:_closest_headline_node({ first, 0 }) or node
  end
  if region == 'after' then
    local section = node:parent()
    local outer = section and section:parent()
    if outer and outer:type() == 'section' then
      return outer:field('headline')[1]
    end
    return nil
  end
  return node
end

---@private
function OrgFile:_closest_headline_node(cursor)
  local cursor_range = { cursor[1] - 1, cursor[2], cursor[1] - 1, cursor[2] + 1 }

  local node = self.parser:named_node_for_range(cursor_range)

  if not node then
    return nil
  end

  if node:type() == 'headline' then
    return node
  end

  if node:type() == 'section' then
    return node:field('headline')[1]
  end

  while node and node:type() ~= 'headline' do
    if node:type() == 'section' then
      node = node:field('headline')[1]
      break
    end
    node = node:parent()
  end

  return node
end

---@return OrgHeadline
function OrgFile:get_closest_headline(cursor)
  local node = self:closest_headline_node(cursor)
  if not node then
    error('No headline found', 0)
  end
  return Headline:new(node, self)
end

---@return OrgHeadline | nil
function OrgFile:get_closest_headline_or_nil(cursor)
  local node = self:closest_headline_node(cursor)
  if not node then
    return nil
  end
  return Headline:new(node, self)
end

---Check whether the raw text could hold a running clock, without parsing.
---Clocking out appends `--[end] => duration` to the same line, so a running
---clock is a CLOCK entry whose line ends after its single timestamp. Scanning
---the raw lines avoids a treesitter parse for files that cannot hold one.
---The same shape also occurs in example blocks and property drawers, so this
---only decides whether a parse is worth it. The parser gives the answer.
---For a file without a buffer this sees exactly what the parser would see:
---`_get_parser` builds the string parser from the same content. A buffer backed
---file is read from the buffer, which is the source the parser uses there.
---@return boolean
function OrgFile:has_running_clock_candidate()
  local lines = self.lines
  if self:bufnr() > -1 then
    lines = self:_get_lines(self:bufnr())
  end
  for _, line in ipairs(lines) do
    if line:find('^%s*:?[Cc][Ll][Oo][Cc][Kk]:%s*%[[^%]]*%]%s*$') then
      return true
    end
  end
  return false
end

function OrgFile:get_node_at_cursor(cursor)
  self:parse()
  if not cursor then
    cursor = vim.api.nvim_win_get_cursor(0)
  end
  local row = cursor[1] - 1
  local col = cursor[2]

  return self.root:named_descendant_for_range(row, col, row, col)
end

---@param node? TSNode
---@param range? number[]
---@return string
function OrgFile:get_node_text(node, range)
  if not node then
    return ''
  end
  local opts = {}
  if range then
    opts = { metadata = { range = range } }
  end

  local _, _, _, end_col = node:range()
  local text = ts.get_node_text(node, self:get_source(), opts)
  if clean_empty_line and end_col == 0 and text:sub(-1) == '\n' then
    return text:sub(1, -2)
  end
  return text
end

---@param node? TSNode
---@param range? number[]
---@return string[]
function OrgFile:get_node_text_list(node, range)
  local node_text = self:get_node_text(node, range)
  if node_text == '' then
    return {}
  end
  return vim.split(self:get_node_text(node, range), '\n', { plain = true })
end

---@param node? TSNode
---@param text string
---@param front_trim boolean? If true,trim the text from the front by 1 character
---@return boolean
function OrgFile:set_node_text(node, text, front_trim)
  if not node then
    return false
  end
  local bufnr = self:get_valid_bufnr()
  local start_row, start_col, end_row, end_col = node:range()
  local replacement = vim.split(text, '\n', { plain = true })
  if string.len(text) == 0 then
    replacement = {}
    if front_trim then
      start_col = math.max(start_col - 1, 0)
    else
      end_col = end_col + 1
    end
  end
  -- Some nodes have end range as row = next_line and col = 0
  -- for example a single line headline on line 10 gives
  -- (section: 10, 0, 11, 0) instead of (section: 10, 0, 10, 10)
  -- If we are setting text at the end of the file it will throw an out of range error
  -- To avoid that,get the last line number and it's last column
  local last_line = vim.api.nvim_buf_line_count(bufnr) - 1
  if end_row > last_line then
    end_row = last_line
    end_col = vim.api.nvim_buf_get_lines(bufnr, end_row, end_row + 1, false)[1]:len()
  end
  local ok = pcall(vim.api.nvim_buf_set_text, bufnr, start_row, start_col, end_row, end_col, replacement)
  return ok
end

---@param node? TSNode
---@param lines string[]
---@return boolean
function OrgFile:set_node_lines(node, lines)
  if not node then
    return false
  end
  local bufnr = self:get_valid_bufnr()
  local start_row, _, end_row, _ = node:range()
  vim.api.nvim_buf_set_lines(bufnr, start_row, end_row, false, lines)
  return true
end

---@return number
function OrgFile:bufnr()
  local bufnr = Buffers.get_buffer_by_filename(self.filename)
  -- Do not consider unloaded buffers as valid
  -- Treesitter is not working in them
  if bufnr > -1 and vim.api.nvim_buf_is_loaded(bufnr) then
    return bufnr
  end
  return -1
end

---@private
---@param filename string
function OrgFile._load_buffer(filename)
  local bufnr = vim.fn.bufadd(filename)
  vim.api.nvim_set_option_value('modeline', false, { buf = bufnr })
  vim.api.nvim_set_option_value('swapfile', false, { buf = bufnr })
  vim.fn.bufload(bufnr)
  return bufnr
end

---Return valid buffer handle or throw an error if it's not valid
---@return number
function OrgFile:get_valid_bufnr()
  local bufnr = self:bufnr()
  if bufnr < 0 then
    error('[orgmode] No valid buffer for file ' .. self.filename .. ' to edit', 0)
  end
  -- Do not consider unloaded buffers as valid
  -- Treesitter is not working in them
  if not vim.api.nvim_buf_is_loaded(bufnr) then
    error(
      '[orgmode] Cannot edit buffer ' .. tostring(bufnr) .. ' for file ' .. self.filename .. ', it is not loaded',
      0
    )
  end
  return bufnr
end

memoize('get_filetags')
--- Get tags list applied on file level via #+FILETAGS
--- @return string[]
function OrgFile:get_filetags()
  return utils.parse_tags_string(self:_get_directive('filetags'))
end

memoize('get_tags')
--- Get all unique tags from the file (file-level tags + headline tags)
--- @return string[]
function OrgFile:get_tags()
  local tags = {}
  local file_tags = self:get_filetags()
  if file_tags and #file_tags > 0 then
    for _, tag in ipairs(file_tags) do
      tags[tag] = 1
    end
  end
  for _, headline in ipairs(self:get_headlines()) do
    local htags = headline:get_tags()
    if htags and #htags > 0 then
      for _, tag in ipairs(htags) do
        tags[tag] = 1
      end
    end
  end
  for _, tag in ipairs(self:get_declared_tags()) do
    tags[tag] = 1
  end
  local taglist = vim.tbl_keys(tags)
  table.sort(taglist)
  return taglist
end

memoize('get_tag_alist')
---The tags declared for the file, with their menu keys and groups: its
---`#+TAGS:` lines, or `org_tag_alist` when it has none.
---@return OrgTagMenuItem[]
function OrgFile:get_tag_alist()
  local lines = self:_get_directive('tags', true)
  if not lines or #lines == 0 then
    local global = config.org_tag_alist or {}
    lines = type(global) == 'table' and global or { global }
  end
  return require('orgmode.org.tag_menu').parse(lines)
end

memoize('get_tag_groups')
---The group tags of the file: what each stands for in a search. Empty when
---`org_group_tags` is off.
---@return table<string, { tags: string[], patterns: string[] }>
function OrgFile:get_tag_groups()
  if config.org_group_tags == false then
    return {}
  end
  local lines = self:_get_directive('tags', true)
  if not lines or #lines == 0 then
    local global = config.org_tag_alist or {}
    lines = type(global) == 'table' and global or { global }
  end
  return require('orgmode.org.tag_menu').groups(lines)
end

memoize('get_declared_tags')
---Tags declared for the file with `#+TAGS:` lines, in the order written.
---Selection keys (`work(w)`), group braces and brackets and `\n` are syntax
---of the Emacs tag menu and are left out.
---@return string[]
function OrgFile:get_declared_tags()
  local tags = {}
  for _, item in ipairs(self:get_tag_alist()) do
    if item.tag then
      table.insert(tags, item.tag)
    end
  end
  return tags
end

memoize('get_blocks')
--- @return OrgBlock[]
function OrgFile:get_blocks()
  local matches = self:get_ts_captures('(block) @block')
  return vim.tbl_map(function(node)
    return Block:new(node, self)
  end, matches)
end

function OrgFile:get_header_args()
  local header_args_prop = self:get_directive_property('header-args')
  if not header_args_prop then
    return vim.tbl_extend('force', {}, config.org_babel_default_header_args)
  end
  local header_args = config:parse_header_args(header_args_prop)
  return vim.tbl_extend('force', config.org_babel_default_header_args, header_args)
end

memoize('get_directive_property')
--- @param name string
--- @return string | nil
function OrgFile:get_directive_property(name)
  local properties = self:get_directive_properties()
  return properties[name:lower()]
end

memoize('get_directive_properties')
---@return table<string, string>
function OrgFile:get_directive_properties()
  self:parse(true)
  local properties = {}
  local directives_body = self.root:field('body')[1]
  if not directives_body then
    return properties
  end
  local directives = directives_body:field('directive')
  if not directives or #directives == 0 then
    return properties
  end

  for _, directive in ipairs(directives) do
    local name = directive:field('name')[1]
    local value = directive:field('value')[1]

    if name and value then
      local name_text = self:get_node_text(name)
      if name_text:lower() == 'property' then
        local value_items = vim.split(self:get_node_text(value), '%s+')
        if #value_items > 1 then
          properties[value_items[1]:lower()] = table.concat({ unpack(value_items, 2) }, ' ')
        end
      end
    end
  end

  return properties
end

memoize('get_drawer')
---@return table<string, string> | nil
function OrgFile:get_drawer(name)
  self:parse(true)
  local document_body = self.root:field('body')[1]
  if not document_body then
    return nil
  end

  local drawer = utils.find(ts_utils.get_named_children(document_body), function(node)
    if node:type() == 'drawer' then
      local drawer_name = node:field('name')[1]
      if drawer_name and self:get_node_text(drawer_name):lower() == name:lower() then
        return true
      end
    end
    return false
  end)

  if not drawer then
    return nil
  end

  return drawer
end

memoize('get_properties')
---@return table<string, string>, table<string, OrgRange>, TSNode | nil
function OrgFile:get_properties()
  local property_drawer = self:get_drawer('properties')
  if not property_drawer then
    return {}, {}, nil
  end
  local properties = {}
  local properties_ranges = {}
  local contents_node = property_drawer:field('contents')[1]
  local contents = self:get_node_text_list(contents_node)
  local start_line = contents_node and contents_node:start() or 0
  for i, line in ipairs(contents) do
    local property_name, property_value = line:match('^%s*:([^:]-):%s*(.*)$')
    if property_name and property_value then
      properties[property_name:lower()] = property_value
      properties_ranges[property_name:lower()] = Range.from_line(start_line + i)
    end
  end
  return properties, properties_ranges, property_drawer
end

memoize('get_property')
---@return string | nil, OrgRange
function OrgFile:get_property(name)
  local property_drawer, properties_ranges = self:get_properties()
  return property_drawer[name:lower()], properties_ranges[name:lower()]
end

---@param name string
---@param value? string
---@return OrgFile
function OrgFile:set_property(name, value)
  local bufnr = self:get_valid_bufnr()

  if not value then
    local existing_property, property_range = self:get_property(name)
    if existing_property and property_range then
      vim.fn.deletebufline(bufnr, property_range.start_line)
    end
    self:parse()
    local properties, _, properties_drawer = self:get_properties()
    if vim.tbl_isempty(properties) then
      self:set_node_lines(properties_drawer, {})
      self:parse()
    end
    return self
  end

  local _, _, properties_drawer = self:get_properties()
  local property = (':%s: %s'):format(name, value)

  if not properties_drawer then
    vim.api.nvim_buf_set_lines(bufnr, 0, 0, false, {
      ':PROPERTIES:',
      property,
      ':END:',
    })
    self:parse()
    return self
  end

  local existing_property, property_range = self:get_property(name)
  if existing_property then
    vim.api.nvim_buf_set_lines(bufnr, property_range.start_line - 1, property_range.start_line, false, { property })
    self:parse()
    return self
  end

  local property_end = properties_drawer and properties_drawer:end_()
  vim.api.nvim_buf_set_lines(bufnr, property_end - 1, property_end - 1, false, { property })
  self:parse()
  return self
end

memoize('get_category')
--- Get the category name for this file
--- If no category is set, the filename without extension is returned
--- @return string
function OrgFile:get_category()
  local category = self:_get_directive('category')
  if category then
    return category
  end

  return vim.fn.fnamemodify(self.filename, ':t:r') or ''
end

memoize('get_title')
--- Get the title for this file
--- If no title is set, the filename without extension is returned
--- @return string
function OrgFile:get_title()
  local title = self:_get_directive('title')
  if title then
    return title
  end

  return vim.fn.fnamemodify(self.filename, ':t:r') or ''
end

memoize('get_opened_unfinished_headlines')
---@return OrgHeadline[]
function OrgFile:get_opened_unfinished_headlines()
  if self:is_archive_file() then
    return {}
  end

  return vim.tbl_filter(function(item)
    ---@cast item OrgHeadline
    return not item:is_archived() and not item:is_done()
  end, self:get_headlines())
end

--- Get the archive file location for this file
--- If this file is an archive file, it returns null
--- @return string | nil
function OrgFile:get_archive_file_location()
  local archive_location = self:_get_directive('archive')
  return config:parse_archive_location(self.filename, archive_location)
end

memoize('get_links')
---@return OrgHyperlink[]
function OrgFile:get_links()
  self:parse(true)
  local links = {}
  local matches = self:get_ts_captures([[
    (link) @link
    (link_desc url: (expr)+) @link
  ]])

  local source = self:get_source()
  for _, node in ipairs(matches) do
    table.insert(links, Hyperlink.from_node(node, source))
  end

  return links
end

---@param footnote_reference OrgFootnote
---@return OrgFootnote | nil
function OrgFile:find_footnote_definition(footnote_reference)
  self:parse(true)
  local ts_query = ts_utils.get_query(([[
      (fndef label: (expr) @_label (#eq? @_label "%s")) @footnotes
  ]]):format(footnote_reference.label))

  for _, match in ts_query:iter_captures(self.root, self:get_source()) do
    if match and match:type() == 'fndef' then
      return Footnote.from_node(match, self:get_source())
    end
  end
end

---@param footnote_definition OrgFootnote
---@return OrgFootnote | nil
function OrgFile:find_footnote_reference(footnote_definition)
  self:parse(true)
  local ts_query = ts_utils.get_query(([[
      (fnref label: (expr) @_label (#eq? @_label "%s")) @footnotes
  ]]):format(footnote_definition.label))

  local matches = {}
  for _, match in ts_query:iter_captures(self.root, self:get_source()) do
    if match:type() == 'fnref' then
      table.insert(matches, match)
    end
  end
  if #matches > 0 then
    return Footnote.from_node(matches[#matches], self:get_source())
  end
end

memoize('get_directive')
---@param directive_name string
---@return string[] | string | nil
function OrgFile:get_directive(directive_name)
  return self:_get_directive(directive_name)
end

--- Get headline id or create a new one if it doesn't exist
--- @return string
function OrgFile:id_get_or_create()
  local id = self:get_property('id')
  if id then
    return id
  end
  local org_id = require('orgmode.org.id').new()
  self:set_property('ID', org_id)
  return org_id
end

---@private
---@param directive_name string
---@param all_matches? boolean If true, returns an array of all matching directive values
---@return  string[] | string | nil
--- The keyword lines of the files named on `#+SETUPFILE:` lines, as
--- { name (lower case), value }, in order. Files are looked for beside this
--- one; a setup file may name others. Web addresses are not fetched.
---@private
function OrgFile:_setup_keywords()
  local names = self:_get_own_directive('setupfile', true)
  if not names then
    return {}
  end
  local out, seen = {}, {}
  local function read(name, dir, depth)
    name = vim.trim(name):gsub('^"(.*)"$', '%1')
    if name:match('^%a+://') or depth > 5 then
      return
    end
    local path = vim.fn.expand(name)
    if not path:match('^/') then
      path = dir .. '/' .. path
    end
    path = vim.fs.normalize(path)
    if seen[path] or vim.fn.filereadable(path) == 0 then
      return
    end
    seen[path] = true
    for _, line in ipairs(vim.fn.readfile(path)) do
      local key, value = line:match('^%s*#%+([%w_]+):%s*(.-)%s*$')
      if key and value ~= '' then
        if key:lower() == 'setupfile' then
          read(value, vim.fn.fnamemodify(path, ':h'), depth + 1)
        else
          table.insert(out, { key:lower(), value })
        end
      end
    end
  end
  for _, name in ipairs(names) do
    read(name, vim.fn.fnamemodify(self.filename, ':p:h'), 1)
  end
  return out
end

--- A keyword of the file; what the file itself says comes before what its
--- setup files say (`#+SETUPFILE:`).
function OrgFile:_get_directive(directive_name, all_matches)
  local own = self:_get_own_directive(directive_name, all_matches)
  if not all_matches and own then
    return own
  end
  local wanted = type(directive_name) == 'table' and directive_name or { directive_name }
  local from_setup = {}
  for _, pair in ipairs(self:_setup_keywords()) do
    for _, name in ipairs(wanted) do
      if pair[1] == name:lower() then
        table.insert(from_setup, pair[2])
      end
    end
  end
  if not all_matches then
    return from_setup[1]
  end
  if #from_setup == 0 then
    return own
  end
  return vim.list_extend(from_setup, own or {})
end

-- Only share settings during a synchronous read. A setup file or the
-- configuration can change without changing the Org file's version.
local priority_cache

---@param fn fun()
function OrgFile.with_priority_cache(fn)
  local previous = priority_cache
  priority_cache = {}
  local ok, err = pcall(fn)
  priority_cache = previous
  if not ok then
    error(err, 0)
  end
end

--- The three priorities of this file: `#+PRIORITIES: highest lowest default`,
--- else those of the configuration.
function OrgFile:get_priority_range()
  if not priority_cache then
    return self:_read_priority_range()
  end
  local cached = priority_cache[self]
  if not cached then
    cached = { self:_read_priority_range() }
    priority_cache[self] = cached
  end
  return cached[1], cached[2]
end

---@private
function OrgFile:_read_priority_range()
  local value = self:_get_directive('priorities')
  local parts = value and vim.split(vim.trim(value), '%s+') or {}
  if #parts == 3 then
    local numbers = parts[1]:match('^%d+$') and parts[2]:match('^%d+$') and parts[3]:match('^%d+$')
    local letters = parts[1]:match('^%a$') and parts[2]:match('^%a$') and parts[3]:match('^%a$')
    if numbers then
      return { highest = tonumber(parts[1]), lowest = tonumber(parts[2]), default = tonumber(parts[3]) }, true
    elseif letters then
      return { highest = parts[1]:upper(), lowest = parts[2]:upper(), default = parts[3]:upper() }, true
    end
  end
  return config:get_priority_range(), false
end

--- Whether PRIORITY (the text of a cookie) is one of this file's.
function OrgFile:is_priority(priority)
  local range, own = self:get_priority_range()
  if not own then
    return config:get_priorities()[priority] ~= nil
  end
  if type(range.highest) == 'number' then
    local number = tonumber(priority)
    return number ~= nil and number >= range.highest and number <= range.lowest
  end
  return #priority == 1 and priority >= range.highest and priority <= range.lowest
end

function OrgFile:_get_own_directive(directive_name, all_matches)
  self:parse(true)
  local directives_body = self.root:field('body')[1]
  if not directives_body then
    return nil
  end
  local directives = directives_body:field('directive')
  if not directives or #directives == 0 then
    return nil
  end

  if all_matches then
    local results = {}
    for _, directive in ipairs(directives) do
      local name = directive:field('name')[1]
      local value = directive:field('value')[1]

      if name and value then
        local name_text = self:get_node_text(name):lower()
        local wanted = type(directive_name) == 'table' and vim.tbl_contains(directive_name, name_text)
          or (type(directive_name) == 'string' and name_text == directive_name:lower())
        if wanted then
          table.insert(results, self:get_node_text(value))
        end
      end
    end
    return #results > 0 and results or nil
  end

  for _, directive in ipairs(directives) do
    local name = directive:field('name')[1]
    local value = directive:field('value')[1]

    if name and value then
      local name_text = self:get_node_text(name)
      if name_text:lower() == directive_name:lower() then
        return self:get_node_text(value)
      end
    end
  end

  return nil
end

function OrgFile:_update_lines(lines)
  local content = table.concat(lines, '\n')
  if content ~= self.content then
    self.version = next_version()
  end
  self.lines = lines
  self.content = content
  self:parse()
  return self
end

---@private
---Get all buffer lines, ensure empty buffer returns empty table
---@return string[]
function OrgFile:_get_lines(bufnr)
  return Edit.lines(bufnr)
end

---@private
---@return vim.treesitter.LanguageTree
function OrgFile:_get_parser()
  local bufnr = self:bufnr()

  if bufnr > -1 then
    -- Always get the fresh parser for the buffer
    return ts.get_parser(bufnr, 'org', {})
  end

  -- Rebuild only when the text changed. This also covers a buffer that got
  -- unloaded, because the source of its parser is the buffer number.
  if not self.parser or self.parser:source() ~= self.content then
    return ts.get_string_parser(self.content, 'org', {})
  end

  return self.parser
end

--- Get the ts source for the file
--- If there is a buffer, return buffer number
--- Otherwise, return the string content
---@return integer | string
function OrgFile:get_source()
  local bufnr = self:bufnr()
  if bufnr > -1 then
    return bufnr
  end
  return self.content
end

return OrgFile
