local utils = require('orgmode.utils')
local ts_utils = require('orgmode.utils.treesitter')
local Date = require('orgmode.objects.date')
local Range = require('orgmode.files.elements.range')
local config = require('orgmode.config')
local PriorityState = require('orgmode.objects.priority_state')
local indent = require('orgmode.org.indent')
local Logbook = require('orgmode.files.elements.logbook')
local OrgId = require('orgmode.org.id')
local Memoize = require('orgmode.utils.memoize')
local EventManager = require('orgmode.events')
local events = EventManager.event

---@alias OrgPlanDateTypes 'DEADLINE' | 'SCHEDULED' | 'CLOSED'

---@class OrgHeadline
---@field headline TSNode
---@field file OrgFile
---@field index? number
local Headline = {}

local memoize = Memoize:new(Headline, function(self)
  ---@cast self OrgHeadline
  return self.file, 'headline_' .. self.headline:id()
end)

---@param headline_node TSNode tree sitter headline node
---@param file OrgFile
function Headline:new(headline_node, file)
  local data = {
    headline = headline_node,
    file = file,
  }
  setmetatable(data, self)
  return data
end

---Return up to date headline node
---@return TSNode
function Headline:node()
  local bufnr = self.file:bufnr()
  if bufnr < 0 then
    return self.headline
  end
  return self:refresh().headline
end

--- Refresh the headline
--- @return OrgHeadline
function Headline:refresh()
  local start_row, start_col = self.headline:start()
  local updated_headline = self.file:closest_headline_node({ start_row + 1, start_col })
  if updated_headline then
    self.headline = updated_headline
  end
  return self
end

---An inline task: a heading with so many stars that it is part of the text
---of the entry it is in, not of the outline (see orgmode.files.outline).
---@return boolean
function Headline:is_inline_task()
  local min_level = require('orgmode.files.outline').config.inline_min_level
  return min_level ~= false and self:get_level() >= min_level
end

memoize('get_level')
---@return number
function Headline:get_level()
  local _, end_col = self:_get_child_node('stars'):end_()
  return end_col
end

-- The cookie belongs to the tree, but its validity can change with an
-- external setup file even while this headline stays unchanged.
---@return string, TSNode | nil
function Headline:get_priority()
  local priority, node = self:_get_priority_cookie()
  if node and self.file:is_priority(priority) then
    return priority, node
  end
  return '', nil
end

memoize('_get_priority_cookie')
---@private
function Headline:_get_priority_cookie()
  local item = self:_get_child_node('item')

  local priority_node = item and item:field('priority')[1]

  if not priority_node then
    return '', nil
  end

  local value = self.file:get_node_text(priority_node)
  -- Parse only the priority cookie, [#A] -> A
  return value:sub(3, -2), priority_node
end

---@param amount number
---@param recursive? boolean
---@param dryRun? boolean
---@return string[]
function Headline:promote(amount, recursive, dryRun)
  if self:is_inline_task() then
    utils.echo_warning('An inline task has no outline level to change.')
    return {}
  end
  amount = math.min(amount or 1, self:get_level() - 1)
  recursive = recursive or false
  if self:get_level() == 1 then
    utils.echo_warning('Cannot demote top level heading.')
    return {}
  end

  return self:_handle_promote_demote(recursive, function(start_line, lines)
    for i, line in ipairs(lines) do
      if line:sub(1, 1) == '*' then
        lines[i] = line:sub(1 + amount)
      elseif vim.trim(line:sub(1, amount)) == '' then
        -- Content keeps its indentation when it is not adapted to the level
        -- (same as Emacs with `org-adapt-indentation` nil)
        if config:should_indent(self.file:bufnr()) then
          lines[i] = line:sub(1 + amount)
        end
      end
    end
    return lines
  end, dryRun)
end

---@param amount number
---@param recursive? boolean
---@param dryRun? boolean
---@return string[]
function Headline:demote(amount, recursive, dryRun)
  if self:is_inline_task() then
    utils.echo_warning('An inline task has no outline level to change.')
    return {}
  end
  amount = amount or 1
  recursive = recursive or false

  return self:_handle_promote_demote(recursive, function(start_line, lines)
    for i, line in ipairs(lines) do
      if line:sub(1, 1) == '*' then
        lines[i] = string.rep('*', amount) .. line
      else
        if config:should_indent(self.file:bufnr()) then
          lines[i] = self:_apply_indent(line, amount)
        end
      end
    end
    return lines
  end, dryRun)
end

---@return boolean
function Headline:is_clocked_in()
  local logbook = self:get_logbook()
  return logbook and logbook:is_active() or false
end

---@param at? OrgDate when the clock starts; now when nil
function Headline:clock_in(at)
  local logbook = self:get_logbook()
  if not logbook then
    logbook = Logbook.new_from_headline(self)
  end
  logbook:add_clock_in(at)
  EventManager.dispatch(events.ClockedIn:new(self))
  return self:refresh()
end

---@param at? OrgDate when the clock stops; now when nil
function Headline:clock_out(at)
  local logbook = self:get_logbook()
  if logbook then
    logbook:clock_out(at)
    EventManager.dispatch(events.ClockedOut:new(self))
  end
  return self:refresh()
end

function Headline:cancel_active_clock()
  local logbook = self:get_logbook()
  if logbook then
    logbook:cancel_active_clock()
  end
  return self:refresh()
end

---@return OrgLogbook | nil
function Headline:get_logbook()
  local drawer = self:get_drawer('logbook')
  if drawer then
    return Logbook.from_node(drawer, self.file, self:get_non_plan_dates())
  end
  return nil
end

memoize('get_state_changes')
---The state changes logged in the headline's own section, in a drawer or
---not: lines `- State "NEW" from "OLD" [date]`, with the first line of
---their note.
---@return { state: string, from?: string, date: OrgDate, note?: string }[]
function Headline:get_state_changes()
  local body = self:node():parent():field('body')[1]
  if not body then
    return {}
  end
  local lines = self.file:get_node_text_list(body)
  local changes = {}
  for i, line in ipairs(lines) do
    local state, rest = line:match('^%s*%- State "([^"]*)"%s+from%s+(.*)$')
    if state then
      local from, stamp, tail = rest:match('^"([^"]*)"%s+%[([^%]]+)%](.*)$')
      if not stamp then
        stamp, tail = rest:match('^%[([^%]]+)%](.*)$')
      end
      local date = stamp and Date.from_string(stamp)
      if date then
        local note = nil
        if tail:match('\\\\%s*$') and lines[i + 1] then
          note = vim.trim(lines[i + 1])
        end
        table.insert(changes, { state = state, from = from, date = date, note = note ~= '' and note or nil })
      end
    end
  end
  return changes
end

memoize('get_section_logbook')
---Clocks of the headline's own section, in every drawer and outside drawers.
---Read-only, clocking in and out goes through `get_logbook`.
---@return OrgLogbook | nil
function Headline:get_section_logbook()
  local dates = self:get_non_plan_dates()
  if #dates == 0 then
    return nil
  end
  local body = self:node():parent():field('body')[1]
  if not body then
    return nil
  end
  return Logbook.from_section(self.file:get_node_text_list(body), body, dates)
end

---@return OrgDate | nil
function Headline:get_closed_date()
  local dates = self:get_plan_dates()
  return vim.tbl_get(dates, 'CLOSED', 1)
end

function Headline:get_priority_sort_value()
  local priority = self:get_priority()
  local prio_range = self.file:get_priority_range()
  return PriorityState:new(priority, prio_range):get_sort_value()
end

function Headline:is_archived()
  return #vim.tbl_filter(function(tag)
    return tag:upper() == 'ARCHIVE'
  end, self:get_tags()) > 0
end

---Check if headline has tag
---@param tag string
---@return boolean
function Headline:has_tag(tag)
  for _, tag_item in ipairs(self:get_tags()) do
    if tag_item == tag then
      return true
    end
  end
  return false
end

memoize('get_category')
--- @return string
function Headline:get_category()
  local category = self:get_property('category', true)

  if category then
    return category
  end

  return self.file:get_category()
end

---@param headline OrgHeadline
---@return string[]
local function get_parent_titles(headline)
  local inner_to_outer_parent_headlines = {}
  local parent_section = headline:node():parent():parent()

  while parent_section and parent_section:type() == 'section' do
    local headline_node = parent_section:field('headline')[1]
    if headline_node then
      local parent = Headline:new(headline_node, headline.file)
      local headline_title = parent:get_title()
      table.insert(inner_to_outer_parent_headlines, headline_title)
    end
    parent_section = parent_section:parent()
  end

  -- reverse headline order
  return utils.reverse(inner_to_outer_parent_headlines)
end

memoize('get_outline_path')
--- @return string
function Headline:get_outline_path()
  local outline_path = table.concat(get_parent_titles(self), '/')
  return outline_path
end

local statistics_cookie_patterns = { '%[%d*/%d*%]', '%[%d*%%%]' }

---@param text string
---@return string
local function remove_statistics_cookies(text)
  for _, pattern in ipairs(statistics_cookie_patterns) do
    text = text:gsub(pattern, '')
  end
  return text
end

memoize('get_outline_key')
--- Outline path and headline line, joined by '/'. Unlike the line number, it survives edits elsewhere
--- in the file. It identifies a headline only while no other headline has the same key: headlines with
--- the same text and parents share it, and so can others through a '/' in a title.
--- Statistics cookies are left out: checking a box or changing the TODO state of a child rewrites
--- them without anyone editing that headline.
--- @return string
function Headline:get_outline_key()
  local parts = vim.tbl_map(remove_statistics_cookies, get_parent_titles(self))
  table.insert(parts, remove_statistics_cookies(self:get_headline_line_content()))
  return table.concat(parts, '/')
end

---@param tags string
function Headline:set_tags(tags)
  ---@type TSNode
  local predecessor = nil
  for _, node in ipairs(ts_utils.get_named_children(self:node())) do
    if node:type() ~= 'tag_list' then
      predecessor = node
    end
  end

  if not predecessor then
    return nil
  end

  local bufnr = self.file:get_valid_bufnr()
  local txt = self.file:get_node_text(predecessor)
  local pred_end_row, pred_end_col, _ = predecessor:end_()
  local line = vim.api.nvim_buf_get_lines(bufnr, pred_end_row, pred_end_row + 1, false)[1]
  local stars = line:match('^%*+%s*')
  local end_col = line:len()

  local text = ''
  tags = vim
    .trim(tags)
    :gsub('[%s:-]+', ':') -- Convert all whitespace, existing colons and hyphens into a single colon
    :gsub('^:', '')
    :gsub(':$', '')

  if tags ~= '' then
    tags = ':' .. tags .. ':'

    local to_col = config.org_tags_column
    local tags_width = vim.api.nvim_strwidth(tags)
    if to_col < 0 then
      to_col = math.abs(to_col) - tags_width
    end

    local spaces = math.max(to_col - (vim.api.nvim_strwidth(txt) + stars:len()), 1)
    text = string.rep(' ', spaces) .. tags
  end

  vim.api.nvim_buf_set_text(bufnr, pred_end_row, pred_end_col, pred_end_row, end_col, { text })
end

---@param tag string
---@return boolean newly_added
function Headline:add_tag(tag)
  local current_tags = self:get_own_tags()
  local present = vim.tbl_contains(current_tags, tag)
  if not present then
    table.insert(current_tags, tag)
  end
  self:set_tags(utils.tags_to_string(current_tags))
  return not present
end

---@param tag string
---@return boolean newly_removed
function Headline:remove_tag(tag)
  local current_tags = self:get_own_tags()
  ---@type string[]
  local new_tags = vim.tbl_filter(function(i)
    return i ~= tag
  end, current_tags)
  local present = #new_tags ~= #current_tags
  if present then
    self:set_tags(utils.tags_to_string(new_tags))
  end
  return present
end

---@param tag string
---@return boolean newly_added
function Headline:toggle_tag(tag)
  local current_tags = self:get_own_tags()
  local present = vim.tbl_contains(current_tags, tag)
  if present then
    current_tags = vim.tbl_filter(function(i)
      return i ~= tag
    end, current_tags)
  else
    table.insert(current_tags, tag)
  end
  self:set_tags(utils.tags_to_string(current_tags))
  return not present
end

function Headline:align_tags()
  local own_tags, node = self:get_own_tags()
  if node then
    self:set_tags(utils.tags_to_string(own_tags))
  end
end

---@param priority string
function Headline:set_priority(priority)
  local _, priority_node = self:get_priority()
  priority = vim.trim(priority)

  if priority == '' then
    if priority_node then
      return self:_set_node_text(priority_node, '')
    end
    return
  end

  if priority_node then
    return self:_set_node_text(priority_node, ('[#%s]'):format(priority))
  end

  local todo, todo_node = self:get_todo()
  if todo then
    return self:_set_node_text(todo_node, ('%s [#%s]'):format(todo, priority))
  end

  local stars = self:_get_child_node('stars')
  local _, level = stars:end_()
  return self:_set_node_text(stars, ('%s [#%s]'):format(('*'):rep(level), priority))
end

---@param keyword string
function Headline:set_todo(keyword)
  local todo, node = self:get_todo()
  if todo then
    self:_set_node_text(node, keyword)
    return self:update_parent_cookie()
  end

  local stars = self:_get_child_node('stars')
  local _, level = stars:end_()
  self:_set_node_text(stars, ('%s %s'):format(('*'):rep(level), keyword))
  return self:update_parent_cookie()
end

memoize('get_todo')
--- Returns the headlines todo keyword, it's node,
--- it's type (todo or done) and it's index in the todo_keywords list
--- @return string | nil, TSNode | nil, string | nil, number | nil
function Headline:get_todo()
  -- A valid keyword can only be the first child
  local first_item_node = self:_get_child_node('item')
  local todo_node = first_item_node and first_item_node:named_child(0)
  if not todo_node then
    return nil, nil, nil
  end

  local todo_keywords = self.file:get_todo_keywords()

  local text = self.file:get_node_text(todo_node)
  local keyword_by_value = todo_keywords:find(text)
  if not keyword_by_value then
    return nil, nil, nil, nil
  end

  return text, todo_node, keyword_by_value.type, keyword_by_value.index
end

---@return boolean
function Headline:is_todo()
  local _, _, type = self:get_todo()
  return type == 'TODO'
end

---@return boolean
function Headline:is_done()
  local _, _, type = self:get_todo()
  return type == 'DONE'
end

---@return string, number
function Headline:get_title()
  local priority = self:get_priority()
  return self:_get_title(priority)
end

memoize('_get_title')
---@private
function Headline:_get_title(priority)
  local title_node = self:_get_child_node('item')
  local title = self.file:get_node_text(title_node) or ''
  local word, todo_node = self:get_todo()
  local offset = title_node and select(2, title_node:start()) or 0
  if todo_node and word then
    local new_title = title:gsub('^' .. vim.pesc(word) .. '%s*', '')
    offset = offset + (title:len() - new_title:len())
    title = new_title
  end
  if priority ~= '' then
    local new_title = title:gsub('^' .. vim.pesc(('[#%s]'):format(priority)) .. '%s*', '')
    offset = offset + title:len() - new_title:len()
    title = new_title
  end
  return title, offset
end

memoize('get_own_properties')
---@return table<string, string>, TSNode | nil
function Headline:get_own_properties()
  local section = self:node():parent()
  local properties_node = section and section:field('property_drawer')[1]

  if not properties_node then
    return {}, nil
  end

  local properties = {}

  if properties_node then
    for _, node in ipairs(ts_utils.get_named_children(properties_node)) do
      local name = node:field('name')[1]
      local value = node:field('value')[1]

      if name then
        properties[self.file:get_node_text(name):lower()] = self.file:get_node_text(value) or ''
      end
    end
  end

  return properties, properties_node
end

memoize('get_properties')
---@return table<string, string>, TSNode | nil
function Headline:get_properties()
  local properties, own_properties_node = self:get_own_properties()

  if not config.org_use_property_inheritance then
    return properties, own_properties_node
  end

  local parent_section = self:node():parent():parent()
  while parent_section and parent_section:type() == 'section' do
    local headline_node = parent_section:field('headline')[1]
    if headline_node then
      local headline = Headline:new(headline_node, self.file)
      for name, value in pairs(headline:get_own_properties()) do
        if properties[name] == nil and config:use_property_inheritance(name) then
          properties[name] = value
        end
      end
    end
    parent_section = parent_section:parent()
  end

  return properties, own_properties_node
end

---@param name string
---@param value? string
---@return OrgHeadline
function Headline:set_property(name, value)
  local bufnr = self.file:get_valid_bufnr()
  if not value then
    local existing_property, property_node = self:get_property(name, false)
    if existing_property and property_node then
      vim.fn.deletebufline(bufnr, property_node:start() + 1)
    end
    self:refresh()
    local properties, properties_node = self:get_own_properties()
    if vim.tbl_isempty(properties) then
      self:_set_node_lines(properties_node, {})
    end
    return self:refresh()
  end

  local _, properties = self:get_own_properties()
  if not properties then
    local append_line = self:get_append_line()
    local property_drawer = { ':PROPERTIES:', ':END:' }
    if config:should_indent(self.file:bufnr()) then
      property_drawer = self:_apply_indent(property_drawer) --[[ @as string[] ]]
    else
      -- Not adapting indentation: a new drawer lines up with the planning
      -- line when there is one, and starts at the margin otherwise (as in Emacs)
      local above = vim.api.nvim_buf_get_lines(bufnr, append_line - 1, append_line, false)[1] or ''
      local plan_indent = above:match('^(%s*)[A-Z]+:%s') or ''
      if append_line - 1 > self:get_range().start_line - 1 and plan_indent ~= '' then
        property_drawer = { plan_indent .. ':PROPERTIES:', plan_indent .. ':END:' }
      end
    end
    vim.api.nvim_buf_set_lines(bufnr, append_line, append_line, false, property_drawer)
    _, properties = self:refresh():get_own_properties()
  end

  -- As Emacs writes it: the value starts in a fixed column after short
  -- names, and an empty value leaves nothing after the name
  local property = vim.trim(('%-10s %s'):format((':%s:'):format(name), value))
  local existing_property, property_node = self:get_property(name, false)
  if existing_property then
    return self:_set_node_text(property_node, property)
  end
  local property_end = properties and properties:end_()

  -- A new property lines up with the drawer it goes into
  local end_line = vim.api.nvim_buf_get_lines(bufnr, property_end - 1, property_end, false)[1] or ''
  local new_line = end_line:match('^%s*') .. property
  vim.api.nvim_buf_set_lines(bufnr, property_end - 1, property_end - 1, false, { new_line })
  return self:refresh()
end

---@param note string[] | nil
---@return OrgHeadline
function Headline:add_note(note)
  if not note then
    return self
  end
  local drawer = config.org_log_into_drawer
  local append_line
  if drawer ~= nil then
    append_line = self:get_drawer_append_line(drawer)
  else
    append_line = self:get_append_line()
  end
  vim.api.nvim_buf_set_lines(self.file:get_valid_bufnr(), append_line, append_line, false, note)
  EventManager.dispatch(events.NoteAdded:new(self, note))
  return self:refresh()
end

---@param property_name string
---@param search_parents? boolean if true, search parent headlines;
---                               if false, only search this headline;
---                               if nil (default), check
---                               `org_use_property_inheritance`
---@return string | nil, TSNode | nil
function Headline:get_property(property_name, search_parents)
  local _, properties = self:get_own_properties()
  if properties then
    for _, node in ipairs(ts_utils.get_named_children(properties)) do
      local name = node:field('name')[1]
      local value = node:field('value')[1]
      if name and self.file:get_node_text(name):lower() == property_name:lower() then
        return value and self.file:get_node_text(value) or '', node
      end
    end
  end

  if search_parents == nil then
    search_parents = config:use_property_inheritance(property_name)
  end

  if not search_parents then
    return nil, nil
  end

  local parent_section = self:node():parent():parent()
  while parent_section and parent_section:type() == 'section' do
    local headline_node = parent_section:field('headline')[1]
    if headline_node then
      local headline = Headline:new(headline_node, self.file)
      local property, property_node = headline:get_property(property_name, false)
      if property then
        return property, property_node
      end
    end
    parent_section = parent_section:parent()
  end

  return nil, nil
end

function Headline:matches_search_term(term)
  if self:get_title():lower():match(term) then
    return true
  end
  local body = self.file:get_node_text(self:node():parent():field('body')[1])
  return body:lower():match(term) ~= nil
end

function Headline:content()
  return self.file:get_node_text_list(self:node():parent():field('body')[1])
end

---@return OrgDate[]
function Headline:get_deadline_and_scheduled_dates()
  local dates = { self:get_deadline_date(), self:get_scheduled_date() }
  return vim.tbl_filter(function(date)
    return date ~= nil
  end, dates)
end

---@return OrgDate | nil
function Headline:get_scheduled_date()
  local dates = self:get_plan_dates()
  return vim.tbl_get(dates, 'SCHEDULED', 1)
end

---@return OrgDate | nil
function Headline:get_deadline_date()
  local dates = self:get_plan_dates()
  return vim.tbl_get(dates, 'DEADLINE', 1)
end

memoize('get_tags')
---@return string[], TSNode | nil
function Headline:get_tags()
  local tags, own_tags_node = self:get_own_tags()
  if not config.org_use_tag_inheritance then
    return tags, own_tags_node
  end

  local parent_tags = {}
  local parent_section = self:node():parent():parent()
  while parent_section and parent_section:type() == 'section' do
    local headline = parent_section:field('headline')[1]
    if headline then
      local node = headline:field('tags')[1]
      if node then
        local parent_tags_list = utils.parse_tags_string(self.file:get_node_text(node))
        utils.concat(parent_tags, utils.reverse(parent_tags_list), true)
      end
    end
    parent_section = parent_section:parent()
  end
  local file_tags = self.file:get_filetags()

  local all_tags = utils.concat({}, file_tags)
  utils.concat(all_tags, utils.reverse(parent_tags), true)
  all_tags = config:exclude_tags(all_tags)
  utils.concat(all_tags, tags, true)

  return all_tags, own_tags_node
end

---@return OrgHeadline | nil
function Headline:get_parent_headline()
  -- Refresh before consulting the cache. A buffer edit can move a heading
  -- to a different parent without changing the heading itself.
  self:node()
  local node = self:_parent_headline_node()
  return node and Headline:new(node, self.file)
end

memoize('_parent_headline_node')
---@private
function Headline:_parent_headline_node()
  local parent_section = self.headline:parent():parent()
  if not parent_section then
    return nil
  end

  -- The parent of a top-level section is the document itself.
  return parent_section:field('headline')[1]
end

memoize('get_own_tags')
---@return string[], TSNode | nil
function Headline:get_own_tags()
  local node = self:_get_child_node('tags')
  if node then
    return utils.parse_tags_string(self.file:get_node_text(node)), node
  end
  return {}, nil
end

---@return OrgDate[]
function Headline:get_repeater_dates()
  return vim.tbl_filter(function(date)
    return date:get_repeater()
  end, self:get_all_dates())
end

---@return boolean
function Headline:is_first_section()
  return self:get_prev_headline_same_level() == nil
end

---@return boolean
function Headline:is_last_section()
  return self:get_next_headline_same_level() == nil
end

---@return OrgHeadline | nil
function Headline:get_prev_headline_same_level()
  local prev_section = self:node():parent():prev_named_sibling()
  if not prev_section or prev_section:type() ~= 'section' then
    return nil
  end

  return Headline:new(prev_section:field('headline')[1], self.file)
end

---@return OrgHeadline | nil
function Headline:get_next_headline_same_level()
  local next_section = self:node():parent():next_named_sibling()
  if not next_section or next_section:type() ~= 'section' then
    return nil
  end

  return Headline:new(next_section:field('headline')[1], self.file)
end

---@return number
function Headline:get_append_line()
  local _, properties = self:get_own_properties()
  if properties then
    local row = properties:end_()
    return row
  end
  local plan = self:node():parent():field('plan')[1]
  if plan then
    local _, _, has_plan_dates = self:get_plan_dates()
    if has_plan_dates then
      local row = plan:end_()
      return row
    end
  end
  local row = self:node():end_()
  return row
end

memoize('get_plan_dates')
---@return OrgTable<OrgPlanDateTypes, OrgDate[]>,OrgTable<OrgPlanDateTypes, TSNode>, boolean
function Headline:get_plan_dates()
  local plan = self:node():parent():field('plan')[1]
  local dates = {}
  local dates_nodes = {}
  local has_plan_dates = false

  if not plan then
    return dates, dates_nodes, has_plan_dates
  end

  local valid_plan_types = { 'SCHEDULED', 'DEADLINE', 'CLOSED', 'NONE' }

  for _, node in ipairs(ts_utils.get_named_children(plan)) do
    local name_node = node:field('name')[1]
    local name = name_node and self.file:get_node_text(name_node)
    local timestamp = node:field('timestamp')[1]

    if not name or not vim.tbl_contains(valid_plan_types, name:upper()) then
      name = 'NONE'
    end

    if name ~= 'NONE' then
      has_plan_dates = true
    end
    local zone, zone_end = self:get_zones()
    dates[name:upper()] = Date.from_node(timestamp, self.file:get_source(), {
      type = name:upper(),
      zone = zone,
      zone_end = zone_end,
    })
    dates_nodes[name:upper()] = node
  end
  return dates, dates_nodes, has_plan_dates
end

memoize('get_all_dates')
---Return all dates including the ones added to the body of the headline
---@return OrgDate[]
function Headline:get_all_dates()
  local d = self:get_plan_dates()
  local plan_dates = utils.flatten(vim.tbl_values(d))
  local body_dates_list = self:get_non_plan_dates()

  return vim.list_extend(plan_dates, body_dates_list)
end

memoize('get_non_plan_dates')
---@return OrgDate[]
function Headline:get_non_plan_dates()
  local headline_node = self:node()
  local section = headline_node:parent()
  if not section then
    return {}
  end

  local body_node = section:field('body')[1]
  local property_node = section:field('property_drawer')[1]
  local matches = {}

  local headline_matches = self.file:get_ts_captures('(item (timestamp) @timestamp)', headline_node)
  vim.list_extend(matches, headline_matches)

  if property_node then
    local property_matches = self.file:get_ts_captures('(property (value (timestamp) @timestamp))', property_node)
    vim.list_extend(matches, property_matches)
  end

  if body_node then
    local body_matches = self.file:get_ts_captures(
      [[
        (paragraph (timestamp) @timestamp)
        (table (row (cell (contents (timestamp) @timestamp))))
        (drawer (contents (timestamp) @timestamp))
        (fndef (description (timestamp) @timestamp))
      ]],
      body_node
    )
    vim.list_extend(matches, body_matches)
  end

  local all_dates = {}
  local source = self.file:get_source()
  local zone, zone_end = self:get_zones()
  for _, match in ipairs(matches) do
    local dates = Date.from_node(match, source, { zone = zone, zone_end = zone_end })
    vim.list_extend(all_dates, dates)
  end

  return all_dates
end

memoize('get_zones')
---The zones the times of this entry are written in: its own TIMEZONE
---property and, for the end of a time range, TIMEZONE_END. Nil when the
---entry names no zone, or one that is not in the zone database.
---@return string | nil zone, string | nil zone_end
function Headline:get_zones()
  if not config.org_use_timezone_property then
    return nil, nil
  end
  local tz = require('orgmode.objects.tz')
  local zone = vim.trim(self:get_property('TIMEZONE', false) or '')
  if zone == '' or not tz.load(zone) then
    return nil, nil
  end
  local zone_end = vim.trim(self:get_property('TIMEZONE_END', false) or '')
  if zone_end == '' or not tz.load(zone_end) then
    return zone, nil
  end
  return zone, zone_end
end

---@param sorted? boolean
---@return string, TSNode | nil
function Headline:tags_to_string(sorted)
  local tags, node = self:get_tags()
  return utils.tags_to_string(tags, sorted), node
end

---@return boolean
function Headline:has_child_headlines()
  return #self:get_child_headlines() > 0
end

---@return boolean
function Headline:is_one_line()
  local start_row, _, end_row, end_col = self:node():parent():range()
  -- One line sections have end range on the next line with 0 column
  -- Example: If headline is on line 5, range will be (5, 1, 6, 0)
  return start_row == end_row or (start_row + 1 == end_row and end_col == 0)
end

memoize('get_child_headlines')
---@return OrgHeadline[]
function Headline:get_child_headlines()
  local child_sections = self:node():parent():field('subsection')
  local headlines = {}
  for _, child_section in ipairs(child_sections) do
    local child = Headline:new(child_section:field('headline')[1], self.file)
    -- Inline tasks are text of this entry, not children of it
    if not child:is_inline_task() then
      table.insert(headlines, child)
    end
  end

  return headlines
end

---@param category string
---@return boolean
function Headline:matches_category(category)
  return self:get_category() == category
end

---@return OrgDate[]
function Headline:get_valid_dates_for_agenda()
  local all_dates = self:get_all_dates()
  local dates = {}
  local inactive_too = require('orgmode.config').org_agenda_include_inactive_timestamps
  for _, date in ipairs(all_dates) do
    if not date.active and inactive_too and not date:is_closed() then
      -- Emacs: org-agenda-include-inactive-timestamps. A clock line is one
      -- item with its time range; other timestamps are listed as they are.
      local start = date.related_date
      if date.is_date_range_end and start and not start.date_only and not date.date_only then
        -- the end of a clock: shown with its start
      else
        local listed = date:as_time_range()
        -- a copy would lose what ties the two ends of a range together
        table.insert(dates, listed.type == 'NONE' and listed or listed:clone({ type = 'NONE' }))
      end
    elseif not (date.active and not date:is_closed() and not date:is_obsolete_range_end()) then
      -- not shown
    elseif date.zoned then
      -- Written in the zone of the entry. The agenda item converts it to the
      -- viewer's zone (OrgDate:occurrence_on).
      local start = date.related_date
      if date.is_date_range_end and start and start.zoned and not start.date_only then
        -- The end of `<start>--<end>`: shown with its start, as one time range
      else
        local planned = date:as_time_range()
        table.insert(dates, planned)
        -- An entry that ends on a later day for the viewer (a flight) gets a
        -- line on that day too. For a repeating entry that can differ from
        -- one repeat to the next, so it always carries the second date.
        if planned.timestamp_end and (planned:get_repeater() or planned:in_zone():get_end_day_offset() > 0) then
          local arrival = planned:clone({ type = 'NONE' })
          arrival.agenda_part = 'end'
          table.insert(dates, arrival)
        end
      end
    else
      if date.type == 'LOGBOOK' then
        -- Active timestamp in a log note is a plain timestamp, not a planning date
        date = date:clone({ type = 'NONE' })
      end
      table.insert(dates, date)
      if not date:is_none() and date.related_date then
        local new_date = date:clone({ type = 'NONE' })
        table.insert(dates, new_date)
      end
    end
  end
  return dates
end

---@param date OrgDate
---@param remove_closed? boolean also remove the CLOSED date, as Emacs does when an entry is planned again
function Headline:set_deadline_date(date, remove_closed)
  return self:_add_date('DEADLINE', date, true, remove_closed)
end

---@param date OrgDate
---@param remove_closed? boolean also remove the CLOSED date
function Headline:set_scheduled_date(date, remove_closed)
  return self:_add_date('SCHEDULED', date, true, remove_closed)
end

---@param date? OrgDate
function Headline:set_closed_date(date)
  local dates = self:get_plan_dates()
  if vim.tbl_get(dates, 'CLOSED', 1) then
    return
  end
  return self:_add_date('CLOSED', date or Date.now(), false)
end

function Headline:remove_closed_date()
  return self:_remove_date('CLOSED')
end

function Headline:remove_deadline_date()
  return self:_remove_date('DEADLINE')
end

function Headline:remove_scheduled_date()
  return self:_remove_date('SCHEDULED')
end

---@return OrgStatisticsCookie[]
function Headline:get_cookies()
  local item = self:_get_child_node('item')
  if not item then
    return {}
  end
  return utils.find_statistics_cookies(self.file:get_node_text(item), item)
end

---@param cookies OrgStatisticsCookie[]
function Headline:_set_cookies(cookies, num, denum)
  local bufnr = self.file:get_valid_bufnr()
  -- Backwards, so that a replaced cookie does not move the ones before it
  for i = #cookies, 1, -1 do
    local cookie = cookies[i]
    local new_cookie_val
    if cookie.text:find('%%') then
      new_cookie_val = ('[%d%%]'):format((num / denum) * 100)
    else
      new_cookie_val = ('[%d/%d]'):format(num, denum)
    end
    local start_row, start_col, end_row, end_col = unpack(cookie.range)
    pcall(vim.api.nvim_buf_set_text, bufnr, start_row, start_col, end_row, end_col, { new_cookie_val })
  end
  return self:refresh()
end

---Checked and all checkboxes in the lists of this entry's own text.
---@param deep boolean also the boxes of items inside items
---@return number checked, number total
function Headline:_count_checkboxes(deep)
  local checked, total = 0, 0
  local function count(list)
    local boxes = self:child_checkboxes(list)
    total = total + #boxes
    for _, box in ipairs(boxes) do
      if box:match('%[%w%]') then
        checked = checked + 1
      end
    end
    if deep then
      for _, item in ipairs(ts_utils.get_named_children(list)) do
        for child in item:iter_children() do
          if child:type() == 'list' then
            count(child)
          end
        end
      end
    end
  end
  local section = self:node():parent()
  local body = section and section:field('body')[1]
  if body then
    for node in body:iter_children() do
      if node:type() == 'list' then
        count(node)
      end
    end
  end
  return checked, total
end

---Update the cookie of this entry from its checkboxes, then those of the
---entries above it.
function Headline:update_cookie()
  local headline = self:_update_own_cookie()
  local parent = headline:get_parent_headline()
  if parent then
    parent:update_cookie()
  end
  return headline
end

function Headline:_update_own_cookie()
  -- Return early if the headline doesn't have a cookie
  local cookies = self:get_cookies()
  if #cookies == 0 then
    return self
  end
  if not self:node():parent() then
    return self
  end

  local cookie_data = (self:get_property('COOKIE_DATA') or ''):lower()
  if cookie_data:find('todo') then
    return self
  end
  -- As in Emacs: the boxes of the whole tree are counted when the entry or
  -- the configuration asks for it.
  local recursive = cookie_data:find('recursive') ~= nil or config.org_checkbox_hierarchical_statistics == false
  local num_checked_boxes, num_boxes = self:_count_checkboxes(recursive)

  local function add_descendants(headline)
    for _, child in ipairs(headline:get_child_headlines()) do
      local checked, total = child:_count_checkboxes(recursive)
      num_checked_boxes = num_checked_boxes + checked
      num_boxes = num_boxes + total
      add_descendants(child)
    end
  end

  if recursive then
    add_descendants(self)
  elseif num_boxes == 0 then
    local children = self:get_child_headlines()
    local has_todo_child = false
    for _, child in ipairs(children) do
      if child:get_todo() ~= nil then
        has_todo_child = true
        break
      end
    end
    if has_todo_child and not cookie_data:find('checkbox') then
      -- this cookie counts the TODO entries below
      return self
    end
    -- An entry without boxes of its own sums those of the entries below
    -- it (Emacs would write [0/0] here).
    add_descendants(self)
  end

  -- Set the cookie
  return self:_set_cookies(cookies, num_checked_boxes, num_boxes)
end

function Headline:update_todo_cookie()
  -- Update cookie state from a TODO state change

  -- Return early if the headline doesn't have a cookie
  local cookies = self:get_cookies()
  if #cookies == 0 then
    return self
  end

  -- Count done children headlines and total children with TODO keywords
  local children = self:get_child_headlines()
  local headlines_with_todo = vim.tbl_filter(function(h)
    local todo, _, _ = h:get_todo()
    return todo ~= nil
  end, children)

  local dones = vim.tbl_filter(function(h)
    return h:is_done()
  end, headlines_with_todo)

  -- Set the cookie
  return self:_set_cookies(cookies, #dones, #headlines_with_todo)
end

function Headline:update_parent_cookie()
  local parent = self:get_parent_headline()
  if parent then
    parent:update_todo_cookie()
  end
  return self
end

function Headline:child_checkboxes(list_node)
  return require('orgmode.files.elements.listitem').checkboxes_of(self.file, ts_utils.get_named_children(list_node))
end

---@return TSNode | nil
function Headline:get_drawer(name)
  local section = self:node():parent()
  if not section then
    return nil
  end
  local body = section:field('body')[1]
  if not body then
    return nil
  end

  for _, node in ipairs(ts_utils.get_named_children(body)) do
    if node:type() == 'drawer' then
      local drawer_name = node:field('name')
      if #drawer_name and string.lower(self.file:get_node_text(drawer_name[1])) == string.lower(name) then
        return node
      end
    end
  end
end

---Return the line number where content can be appended within
---the drawer with the given name, matched case-insensitively
---@param name string
---@return number
function Headline:get_drawer_append_line(name)
  local drawer = self:get_drawer(name)

  if not drawer then
    local bufnr = self.file:get_valid_bufnr()
    local append_line = self:get_append_line()
    local new_drawer = self:_apply_indent({ ':' .. name .. ':', ':END:' }) --[[ @as string[] ]]
    vim.api.nvim_buf_set_lines(bufnr, append_line, append_line, false, new_drawer)
    drawer = self:get_drawer(name)
  end
  local name_row = drawer and drawer:field('name')[1]:end_() or 0
  return name_row + 1
end

---True when the entry's own text (up to the next heading of any level) has
---a checkbox that is not ticked (Emacs: org-block-todo-from-checkboxes).
---@return boolean
function Headline:has_open_checkbox()
  if self:get_property('NOBLOCKING', false) then
    return false
  end
  local range = self:get_range()
  local lines = self.file.lines
  for row = range.start_line + 1, range.end_line do
    local text = lines[row]
    if not text or text:match('^%*+ ') then
      break
    end
    local rest = text:match('^%s*[-+]%s+(.*)$')
      or text:match('^%s+%*%s+(.*)$')
      or text:match('^%s*%d+[.)]%s+(.*)$')
    if rest then
      rest = rest:gsub('^%[@[^%]]*%]%s*', '')
      if rest:match('^%[[- ]%]') then
        return true
      end
    end
  end
  return false
end

---True when a change to a done state would be refused.
---@return boolean
function Headline:is_blocked()
  local config = require('orgmode.config')
  if not config.org_enforce_todo_dependencies and not config.org_enforce_todo_checkbox_dependencies then
    return false
  end
  if not self:is_todo() or self:is_done() then
    return false
  end
  if config.org_enforce_todo_dependencies and self:get_todo_blocker() then
    return true
  end
  return config.org_enforce_todo_checkbox_dependencies and self:has_open_checkbox() or false
end

---Headline that blocks this one from being switched to a done state:
---1. Any descendant that is a todo and is not done
---2. If the parent has the `ORDERED` property, any not done todo before this headline in the parent subtree
---3. Same check as 2. for each ancestor that is itself a not done todo
---@return OrgHeadline | nil
function Headline:get_todo_blocker()
  if self:is_done() then
    return nil
  end
  -- Emacs: an entry with a NOBLOCKING property is never blocked
  if self:get_property('NOBLOCKING', false) then
    return nil
  end

  local function is_open(headline)
    return headline:is_todo() and not headline:is_done()
  end

  local function first_open_descendant(headline)
    for _, child in ipairs(headline:get_child_headlines()) do
      if is_open(child) then
        return child
      end
      local nested = first_open_descendant(child)
      if nested then
        return nested
      end
    end
    return nil
  end

  local blocker = first_open_descendant(self)
  if blocker then
    return blocker
  end

  -- First not done todo in the parent subtree that comes before the given headline
  local function first_open_before(parent, headline)
    local line = headline:get_range().start_line
    local function search(list)
      for _, child in ipairs(list) do
        if child:get_range().start_line >= line then
          return nil
        end
        if is_open(child) then
          return child
        end
        local nested = search(child:get_child_headlines())
        if nested then
          return nested
        end
      end
      return nil
    end
    return search(parent:get_child_headlines())
  end

  local function is_ordered(headline)
    local ordered = headline:get_property('ORDERED', false)
    return ordered ~= nil and ordered ~= '' and ordered:lower() ~= 'nil'
  end

  local current = self
  local parent = current:get_parent_headline()
  local is_direct_parent = true
  while parent do
    if is_ordered(parent) then
      blocker = first_open_before(parent, current)
      if blocker then
        return is_direct_parent and blocker or parent
      end
    end
    if not is_open(parent) then
      return nil
    end
    current = parent
    parent = current:get_parent_headline()
    is_direct_parent = false
  end

  return nil
end

memoize('get_range')
---@return OrgRange
function Headline:get_range()
  return Range.from_node(self:node():parent())
end

---@return string[]
function Headline:get_lines()
  return self.file:get_node_text_list(self:node():parent())
end

memoize('get_headline_line_content')
---@return string
function Headline:get_headline_line_content()
  local line = self.file:get_node_text(self:node()):gsub('\n', '')
  return line
end

---@param amount? number
---@return string
function Headline:get_indent(amount)
  local indent = config:get_indent(amount or self:get_level() + 1, self.file:bufnr())
  if amount or config:should_indent(self.file:bufnr()) then
    return indent
  end
  return self:_get_existing_indent()
end

---When indentation is not adapted to the headline level, new planning lines,
---drawers and notes follow the indentation of the existing planning line or drawer
---that starts the headline content (same as Emacs with `org-adapt-indentation` nil).
---@private
---@return string
function Headline:_get_existing_indent()
  local start_line = self:get_range().start_line
  local bufnr = self.file:bufnr()
  local line = self.file.lines[start_line + 1]
  if bufnr > -1 and vim.api.nvim_buf_is_loaded(bufnr) then
    -- Buffer can be ahead of the parsed lines when called in the middle of an edit
    line = vim.api.nvim_buf_get_lines(bufnr, start_line, start_line + 1, false)[1]
  end
  if not line then
    return ''
  end
  local indent, rest = line:match('^(%s*)(.*)$')
  if rest:match('^:[%w_-]+:%s*$') or rest:match('^[A-Z]+:%s') then
    for _, name in ipairs({ 'SCHEDULED', 'DEADLINE', 'CLOSED' }) do
      if rest:match('^' .. name .. ':') then
        return indent
      end
    end
    if rest:match('^:[%w_-]+:%s*$') then
      return indent
    end
  end
  return ''
end

function Headline:is_same(other_headline)
  return self.file.filename == other_headline.filename
    and self:get_range():is_same(other_headline:get_range())
    and self:get_headline_line_content() == other_headline:get_headline_line_content()
end

function Headline:id_get_or_create()
  local id_prop = self:get_property('ID', false)
  if id_prop then
    return vim.trim(id_prop)
  end
  local org_id = OrgId.new()
  self:set_property('ID', org_id)
  return org_id
end

---@param type OrgPlanDateTypes
---@param date OrgDate
---@param active? boolean
---@param remove_closed? boolean the entry is planned again: its CLOSED date goes
---@private
function Headline:_add_date(type, date, active, remove_closed)
  local _, date_nodes, has_plan_dates = self:get_plan_dates()
  local text = type .. ': ' .. date:to_wrapped_string(active)
  if not has_plan_dates then
    local start_line = self:node():start()
    vim.fn.appendbufline(self.file:get_valid_bufnr(), start_line + 1, self:_apply_indent(text) --[[@as string]])
    return self:refresh()
  end
  if type ~= 'CLOSED' then
    -- Emacs writes a scheduled or deadline date that is set or changed at
    -- the start of the planning line, before what is already there.
    local line_nr = nil
    for _, node in pairs(date_nodes) do
      line_nr = node:start()
      break
    end
    local bufnr = self.file:get_valid_bufnr()
    local line = vim.api.nvim_buf_get_lines(bufnr, line_nr, line_nr + 1, false)[1]
    local indent, rest = line:match('^(%s*)(.*)$')
    -- What the new date replaces: the old one of its kind, and CLOSED when
    -- the entry is planned again (the line and its indentation stay)
    for _, replaced in ipairs({ type, remove_closed and 'CLOSED' or nil }) do
      if date_nodes[replaced] then
        local old = self.file:get_node_text(date_nodes[replaced])
        local from, to = rest:find(old, 1, true)
        if from then
          rest = rest:sub(1, from - 1) .. rest:sub(to + 1)
        end
      end
    end
    rest = vim.trim((rest:gsub('%s+', ' ')))
    local new_line = indent .. text .. (rest ~= '' and (' ' .. rest) or '')
    if new_line ~= line then
      vim.api.nvim_buf_set_lines(bufnr, line_nr, line_nr + 1, false, { new_line })
    end
    return self:refresh()
  end

  if date_nodes[type] then
    return self:_set_node_text(date_nodes[type], text)
  end

  local keys = vim.tbl_keys(date_nodes)
  local other_types = vim.tbl_filter(function(t)
    return t ~= type
  end, { 'DEADLINE', 'SCHEDULED', 'CLOSED' })
  local last_child = date_nodes[keys[#keys]]
  for _, date_type in ipairs(other_types) do
    if date_nodes[date_type] then
      last_child = date_nodes[date_type]
      break
    end
  end
  local ptext = self.file:get_node_text(last_child)
  return self:_set_node_text(last_child, ptext .. ' ' .. text)
end

---@param type OrgPlanDateTypes
---@private
function Headline:_remove_date(type)
  local _, date_nodes = self:get_plan_dates()
  if vim.tbl_count(date_nodes) == 0 or not date_nodes[type] then
    return
  end
  local line_nr = date_nodes[type]:start()
  self.file:set_node_text(date_nodes[type], '', true)
  local bufnr = self.file:get_valid_bufnr()
  local cur_line = vim.api.nvim_buf_get_lines(bufnr, line_nr, line_nr + 1, false)[1]
  if vim.trim(cur_line) == '' then
    vim.fn.deletebufline(bufnr, line_nr + 1)
  end
  return self:refresh()
end

---@param text string[]|string
---@param amount? number
function Headline:_apply_indent(text, amount)
  local indent_text = self:get_indent(amount)

  if indent_text == '' then
    return text
  end

  if type(text) ~= 'table' then
    return indent_text .. text
  end

  for i, line in ipairs(text) do
    text[i] = indent_text .. line
  end

  return text
end

function Headline:_get_child_node(name)
  return self:node():field(name)[1]
end

---@param node? TSNode
---@param text string
---@return OrgHeadline
function Headline:_set_node_text(node, text)
  self.file:set_node_text(node, text)
  return self:refresh()
end

---@param node? TSNode
---@param text string[]
---@return OrgHeadline
function Headline:_set_node_lines(node, text)
  self.file:set_node_lines(node, text)
  return self:refresh()
end

---@private
---@param recursive? boolean
---@param modifier function
---@param dryRun? boolean
function Headline:_handle_promote_demote(recursive, modifier, dryRun)
  local whole_subtree = function()
    local parent = self:node():parent()
    local text = self.file:get_node_text(parent)
    local start = parent and parent:start()
    local lines = modifier(start, vim.split(text, '\n', { plain = true }))
    if dryRun then
      return lines
    end
    return self:_set_node_lines(self:node():parent(), lines)
  end

  if recursive then
    return whole_subtree()
  end

  local first_child_section = nil
  for _, node in ipairs(ts_utils.get_named_children(self:node():parent())) do
    if node:type() == 'section' then
      first_child_section = node
      break
    end
  end

  if not first_child_section then
    return whole_subtree()
  end

  local start = self:node():start()
  local end_line = first_child_section:start()
  local bufnr = self.file:get_valid_bufnr()
  local lines = modifier(start, vim.api.nvim_buf_get_lines(bufnr, start, end_line, false))
  if dryRun then
    return lines
  end
  vim.api.nvim_buf_set_lines(bufnr, start, end_line, false, lines)
  return self:refresh()
end

---@param drawer_name string
---@param content string
---@return OrgHeadline
function Headline:add_to_drawer(drawer_name, content)
  local append_line = self:get_drawer_append_line(drawer_name)
  local bufnr = self.file:get_valid_bufnr()

  -- Add the content indented appropriately
  local indented_content = self:_apply_indent(content) --[[ @as string ]]
  vim.api.nvim_buf_set_lines(bufnr, append_line, append_line, false, { indented_content })

  return self:refresh()
end

return Headline
