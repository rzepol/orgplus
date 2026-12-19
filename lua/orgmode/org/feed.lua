-- Feeds (Emacs: org-feed): the new items of an RSS or Atom feed become
-- entries below a heading of an org file.
--
--   org_feed_alist = {
--     news = { url = 'https://example.org/feed.xml', file = '~/org/feeds.org', headline = 'News' },
--   }
--
-- Which items were already added is kept in a FEEDSTATUS drawer of the
-- heading, so an item is added once even after its entry was deleted.
local config = require('orgmode.config')

local Edit = require('orgmode.files.edit')
local M = {}

M.default_template = '\n* %h\n  %U\n  %description\n  %a\n'

--- Fetch a feed; replaced in tests. Returns the text, or nil and why not.
---@param url string
---@return string? text, string? err
M._fetch = function(url)
  local path = url:match('^file://(.*)$')
  if path then
    local ok, lines = pcall(vim.fn.readfile, path)
    if not ok then
      return nil, 'cannot read ' .. path
    end
    return table.concat(lines, '\n')
  end
  if vim.fn.executable('curl') ~= 1 then
    return nil, 'curl is not installed'
  end
  local result = vim.system({ 'curl', '--fail', '--silent', '--show-error', '--location', '--max-time', '30', url }, { text = true }):wait(40000)
  if result.code ~= 0 then
    return nil, vim.trim(result.stderr or '') ~= '' and vim.trim(result.stderr) or ('curl failed (%s)'):format(result.code)
  end
  return result.stdout
end

local entities = { amp = '&', lt = '<', gt = '>', quot = '"', apos = "'", nbsp = ' ' }

local function codepoint(n)
  return n and n > 0 and n < 0x110000 and vim.fn.nr2char(n, true) or ''
end

--- The text of an XML value: CDATA opened, entities as characters.
function M.unescape(text)
  text = text:gsub('<!%[CDATA%[(.-)%]%]>', function(inner)
    return (inner:gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;'))
  end)
  text = text:gsub('&#x(%x+);', function(hex)
    return codepoint(tonumber(hex, 16))
  end)
  text = text:gsub('&#(%d+);', function(digits)
    return codepoint(tonumber(digits))
  end)
  text = text:gsub('&(%a+);', function(name)
    return entities[name] or ('&' .. name .. ';')
  end)
  return vim.trim(text)
end

local function field(item, name)
  local inner = item:match('<' .. name .. '[^>]->(.-)</' .. name .. '>') or item:match('<' .. name .. '>(.-)</' .. name .. '>')
  return inner and M.unescape(inner) or nil
end

---The items of a feed, as written in it.
---@param text string RSS or Atom
---@return table[] items each with guid, title, link, description, pubDate and the other fields by name
function M.parse(text)
  local items = {}
  local atom = not text:find('<item[%s>]') and text:find('<entry[%s>]') ~= nil
  local tag = atom and 'entry' or 'item'
  for body in text:gmatch('<' .. tag .. '[^>]->(.-)</' .. tag .. '>') do
    local item = { full = body }
    for name, value in body:gmatch('<([%w:_%-]+)[^>/]->(.-)</%1>') do
      if item[name] == nil then
        item[name] = M.unescape(value)
      end
    end
    if atom then
      item.link = body:match('<link[^>]-rel="alternate"[^>]-href="([^"]*)"') or body:match('<link[^>]-href="([^"]*)"') or item.link
      item.link = item.link and M.unescape(item.link) or nil
      item.guid = item.id
      item.description = item.summary or item.content
      item.pubDate = item.updated or item.published
      item.permalink = false
    else
      local attributes = body:match('<guid([^>]*)>') or ''
      item.permalink = item.guid ~= nil and not attributes:match('isPermaLink%s*=%s*"false"')
      item.title = field(body, 'title')
      item.description = field(body, 'description')
    end
    item.guid = item.guid or item.link or vim.fn.sha256(body)
    table.insert(items, item)
  end
  return items
end

local month_numbers = { jan = 1, feb = 2, mar = 3, apr = 4, may = 5, jun = 6, jul = 7, aug = 8, sep = 9, oct = 10, nov = 11, dec = 12 }

--- Seconds east of UTC that "+0200", "Z" or "GMT" stands for.
local function offset_of(zone)
  if not zone or zone == '' or zone == 'Z' or zone == 'GMT' or zone == 'UT' or zone == 'UTC' then
    return 0
  end
  local sign, hours, minutes = zone:match('^([+-])(%d%d):?(%d%d)$')
  if sign then
    return (sign == '-' and -1 or 1) * (tonumber(hours) * 3600 + tonumber(minutes) * 60)
  end
  return 0
end

--- Days from 1970-01-01 to a date of the Gregorian calendar.
local function days(year, month, day)
  if month <= 2 then
    year = year - 1
    month = month + 12
  end
  local era = math.floor(year / 400)
  local yoe = year - era * 400
  local doy = math.floor((153 * (month - 3) + 2) / 5) + day - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

---When an item is dated, as a time.
---@param text? string "Tue, 06 May 2031 10:00:00 +0000" or "2031-05-06T10:00:00Z"
---@return integer? seconds since 1970
function M.time(text)
  if not text then
    return nil
  end
  local year, month, day, hour, minute, second, zone
  day, month, year, hour, minute, second, zone = text:match('(%d%d?)%s+(%a%a%a)%a*%s+(%d%d%d%d)%s+(%d%d?):(%d%d):?(%d*)%s*(%S*)')
  if day then
    month = month_numbers[month:lower()]
  else
    year, month, day, hour, minute, second, zone = text:match('(%d%d%d%d)%-(%d%d)%-(%d%d)[T ](%d%d):(%d%d):?(%d*)[%.%d]*%s*(%S*)')
    month = tonumber(month)
  end
  if not year or not month then
    local y, m, d = text:match('(%d%d%d%d)%-(%d%d)%-(%d%d)')
    if not y then
      return nil
    end
    return os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 0 })
  end
  local utc = days(tonumber(year), month, tonumber(day)) * 86400 + tonumber(hour) * 3600 + tonumber(minute) * 60 + (tonumber(second) or 0)
  return utc - offset_of(zone)
end

local function stamp(time, with_time, inactive)
  local text = os.date(with_time and '%Y-%m-%d %a %H:%M' or '%Y-%m-%d %a', time)
  return inactive and ('[' .. text .. ']') or ('<' .. text .. '>')
end

---The entry an item becomes.
---@param item table
---@param template? string
---@return string[] lines
function M.format(item, template)
  template = template or M.default_template
  local description = item.description or '???'
  local time = M.time(item.pubDate) or os.time()
  local link = (item.permalink and item.guid) or item.link
  local values = {
    h = item.title or vim.split(description, '\n', { plain = true })[1] or '???',
    t = stamp(time, false, false),
    T = stamp(time, true, false),
    u = stamp(time, false, true),
    U = stamp(time, true, true),
    a = link and ('[[%s]]\n'):format(link) or '',
  }
  local out = {}
  for _, line in ipairs(vim.split(template, '\n', { plain = true })) do
    local indent, alone = line:match('^([ \t]*)%%(%a+)[ \t]*$')
    if alone and not values[alone] then
      -- a field alone on its line: every line of it gets the indentation
      for _, part in ipairs(vim.split(item[alone] or '', '\n', { plain = true })) do
        table.insert(out, part ~= '' and (indent .. vim.trim(part)) or '')
      end
    else
      local written = line:gsub('%%(%a+)', function(name)
        return values[name] or item[name] or ''
      end)
      for _, part in ipairs(vim.split(written, '\n', { plain = true })) do
        table.insert(out, part)
      end
    end
  end
  -- "%a" ends with a line break of its own: one empty line ends the entry
  while #out > 1 and out[#out] == '' and out[#out - 1] == '' do
    table.remove(out)
  end
  return out
end

-- the heading and its status -----------------------------------------------

local function level_of(line)
  local stars = line:match('^(%*+)%s')
  return stars and #stars or nil
end

--- The heading of a feed in LINES: its row, level and the row after its
--- subtree. Made at the end of the file when missing.
local function heading(lines, title)
  for row, line in ipairs(lines) do
    local level = level_of(line)
    if level then
      local text = line:gsub('^%*+%s+', ''):gsub('%s+:[%w_@#%%:]+:%s*$', '')
      if vim.trim(text) == title then
        local stop = row + 1
        while stop <= #lines and not (level_of(lines[stop]) and level_of(lines[stop]) <= level) do
          stop = stop + 1
        end
        return row, level, stop
      end
    end
  end
  if #lines > 0 and lines[#lines] ~= '' then
    table.insert(lines, '')
  end
  table.insert(lines, '* ' .. title)
  return #lines, 1, #lines + 1
end

--- The rows of the status drawer of the heading at ROW, when it has one.
local function drawer(lines, row, stop)
  for index = row + 1, stop - 1 do
    if level_of(lines[index]) then
      return nil
    end
    if lines[index]:match('^%s*:FEEDSTATUS:%s*$') then
      for last = index + 1, stop - 1 do
        if lines[last]:match('^%s*:END:%s*$') then
          return index, last
        end
      end
    end
  end
  return nil
end

--- The items already handled: guid -> hash.
local function read_status(lines, first, last)
  local seen, order = {}, {}
  if not first then
    return seen, order
  end
  local text = table.concat(vim.list_slice(lines, first + 1, last - 1), '\n')
  -- ("guid" t "hash") ..., with \" and \\ in a guid
  local pos = 1
  while true do
    local start = text:find('("', pos, true)
    if not start then
      break
    end
    local index = start + 2
    local guid = {}
    while index <= #text do
      local c = text:sub(index, index)
      if c == '\\' then
        table.insert(guid, text:sub(index + 1, index + 1))
        index = index + 2
      elseif c == '"' then
        break
      else
        table.insert(guid, c)
        index = index + 1
      end
    end
    local hash = text:match('^"%s+%a+%s+"(%x*)"', index)
    if seen[table.concat(guid)] == nil then
      table.insert(order, table.concat(guid))
    end
    seen[table.concat(guid)] = hash or ''
    pos = index + 1
  end
  return seen, order
end

local function status_lines(status)
  local parts = {}
  for _, entry in ipairs(status) do
    table.insert(parts, ('("%s" t "%s")'):format(entry.guid:gsub('\\', '\\\\'):gsub('"', '\\"'), entry.hash))
  end
  local out = { '  :FEEDSTATUS:' }
  if #parts > 0 then
    for index, part in ipairs(parts) do
      table.insert(out, (index == 1 and '  (' or '   ') .. part .. (index == #parts and ')' or ''))
    end
  end
  table.insert(out, '  :END:')
  return out
end

---Add the new items of a feed to LINES.
---@param lines string[] changed in place
---@param feed table { headline, template?, filter? }
---@param items table[]
---@return integer added
function M.merge(lines, feed, items)
  local row, level, stop = heading(lines, feed.headline)
  local first, last = drawer(lines, row, stop)
  local status, order = read_status(lines, first, last)
  local new = {}
  for _, item in ipairs(items) do
    if status[item.guid] == nil and (not feed.filter or feed.filter(item)) then
      table.insert(new, item)
    end
    if status[item.guid] == nil then
      table.insert(order, item.guid)
    end
    status[item.guid] = vim.fn.sha256(item.full or ''):sub(1, 40)
  end
  -- the entries, at the end of what is below the heading
  -- the last item of the feed first, as in Emacs: feeds list the newest
  -- first, so the entries end up in the order they were published
  local added = {}
  for index = #new, 1, -1 do
    local item = new[index]
    for _, line in ipairs(M.format(item, feed.template)) do
      local stars = line:match('^(%*+)%s')
      if stars then
        line = ('*'):rep(level + #stars) .. line:sub(#stars + 1)
      end
      table.insert(added, line)
    end
  end
  local at = stop
  while at > row + 1 and lines[at - 1] == '' do
    at = at - 1
  end
  for index, line in ipairs(added) do
    table.insert(lines, at + index - 1, line)
  end
  -- the status
  local written = {}
  for _, guid in ipairs(order) do
    table.insert(written, { guid = guid, hash = status[guid] })
  end
  local block = status_lines(written)
  if first then
    for _ = first, last do
      table.remove(lines, first)
    end
    for index, line in ipairs(block) do
      table.insert(lines, first + index - 1, line)
    end
  else
    -- after the heading's own lines, before the first entry below it
    local where = row + 1
    while where <= #lines and not level_of(lines[where]) do
      where = where + 1
    end
    while where > row + 1 and lines[where - 1] == '' do
      where = where - 1
    end
    for index, line in ipairs(block) do
      table.insert(lines, where + index - 1, line)
    end
  end
  return #new
end

-- commands ------------------------------------------------------------------

---@return table<string, table>
function M.feeds()
  return config.org_feed_alist or {}
end

---Fetch one feed and add its new items.
---@param name string
---@return integer? added, string? err
function M.update(name)
  local feed = M.feeds()[name]
  if not feed then
    return nil, ('no feed named "%s" in org_feed_alist'):format(name)
  end
  if not feed.url or not feed.file or not feed.headline then
    return nil, ('%s: url, file and headline are needed'):format(name)
  end
  local text, err = M._fetch(feed.url)
  if not text then
    return nil, ('%s: %s'):format(name, err)
  end
  local items = M.parse(text)
  local path = vim.fs.normalize(vim.fn.fnamemodify(vim.fn.expand(feed.file), ':p'))
  local ok, added = pcall(function()
    local snapshot = Edit.snapshot(path)
    local lines = vim.list_slice(snapshot.planned)
    local count = M.merge(lines, feed, items)
    if snapshot.stamp == '' then
      vim.fn.mkdir(vim.fn.fnamemodify(path, ':h'), 'p')
    end
    Edit.replace(snapshot, lines)
    return count
  end)
  if not ok then
    return nil, ('%s: %s'):format(name, added)
  end
  return added
end

---Fetch every feed (Emacs: org-feed-update-all).
function M.update_all()
  local names = vim.tbl_keys(M.feeds())
  table.sort(names)
  if #names == 0 then
    return vim.notify('[orgplus] no feeds: set org_feed_alist', vim.log.levels.WARN)
  end
  local total, errors = 0, {}
  for _, name in ipairs(names) do
    local added, err = M.update(name)
    if added then
      total = total + added
    else
      table.insert(errors, err)
    end
  end
  local message = ('[orgplus] %d new item%s from %d feed%s'):format(total, total == 1 and '' or 's', #names, #names == 1 and '' or 's')
  if #errors > 0 then
    vim.notify(message .. '\nFailed:\n' .. table.concat(errors, '\n'), vim.log.levels.ERROR)
  else
    vim.notify(message)
  end
  return total, errors
end

--- Go to the heading of a feed (Emacs: org-feed-goto-inbox).
function M.goto_inbox(name)
  local feed = M.feeds()[name]
  if not feed then
    return vim.notify(('[orgplus] no feed named "%s"'):format(tostring(name)), vim.log.levels.WARN)
  end
  vim.cmd('edit ' .. vim.fn.fnameescape(vim.fn.expand(feed.file)))
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  for row, line in ipairs(lines) do
    if level_of(line) and vim.trim((line:gsub('^%*+%s+', ''):gsub('%s+:[%w_@#%%:]+:%s*$', ''))) == feed.headline then
      vim.api.nvim_win_set_cursor(0, { row, 0 })
      vim.cmd('normal! zv')
      return
    end
  end
end

--- Asks which feed; replaced in tests.
M._select = function(items, opts, on_choice)
  vim.ui.select(items, opts, on_choice)
end

function M.choose_inbox()
  local names = vim.tbl_keys(M.feeds())
  table.sort(names)
  if #names == 0 then
    return vim.notify('[orgplus] no feeds: set org_feed_alist', vim.log.levels.WARN)
  elseif #names == 1 then
    return M.goto_inbox(names[1])
  end
  M._select(names, { prompt = 'Feed: ' }, function(name)
    if name then
      M.goto_inbox(name)
    end
  end)
end

return M
