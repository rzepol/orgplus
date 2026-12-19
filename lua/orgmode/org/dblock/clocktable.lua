-- The clock table (Emacs: `#+BEGIN: clocktable`, org-clock-report).
--
-- The clock lines of a file, a subtree or the agenda files are added up per
-- heading and written as a table. Layout, columns and wording follow
-- org-clocktable-write-default.
local Align = require('orgmode.org.dblock.align')

local M = {}

M.defaults = {
  maxlevel = 2,
  scope = false,
  block = false,
  wstart = 1,
  mstart = 1,
  indent = true,
  narrow = '40!',
}

local DAY = 86400

---------------------------------------------------------------------------
-- Time
---------------------------------------------------------------------------

local function at(year, month, day, hour, min)
  return os.time({ year = year, month = month, day = day, hour = hour or 0, min = min or 0, sec = 0, isdst = nil })
end

local function parts(time)
  return os.date('*t', time)
end

local function midnight(time)
  local t = parts(time)
  return at(t.year, t.month, t.day)
end

---The time a `:tstart` / `:tend` value stands for (Emacs: org-matcher-time).
---@param text string
---@param now integer
---@return integer?
function M.matcher_time(text, now)
  text = vim.trim(text):gsub('^[<%[]', ''):gsub('[>%]]$', '')
  local today = midnight(now)
  if text == 'now' then
    return now
  elseif text == 'today' then
    return today
  elseif text == 'tomorrow' then
    return today + DAY
  elseif text == 'yesterday' then
    return today - DAY
  end
  local sign, amount, unit = text:match('^([-+])(%d+)([hdwmy])$')
  if sign then
    local seconds = ({ h = 3600, d = DAY, w = 7 * DAY, m = 31 * DAY, y = 365.25 * DAY })[unit] * tonumber(amount)
    local base = unit == 'h' and now or today
    return math.floor(base + (sign == '-' and -seconds or seconds))
  end
  local year, month, day = text:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)')
  if not year then
    return nil
  end
  local hour, min = text:match('(%d%d?):(%d%d)')
  return at(tonumber(year), tonumber(month), tonumber(day), tonumber(hour), tonumber(min))
end

local ordinals = { '1st', '2nd', '3rd', '4th' }

local function monday_of_iso_week(year, week)
  -- January 4 is always in week 1
  local jan4 = at(year, 1, 4, 12)
  local weekday = (tonumber(os.date('%w', jan4)) + 6) % 7
  local t = parts(jan4)
  return at(t.year, t.month, t.day - weekday + (week - 1) * 7)
end

---The start and end of a `:block` value and the words Emacs puts in the
---caption (org-clock-special-range).
---@param block string|number
---@param now integer
---@param wstart? integer first day of the week, 1 = Monday
---@param mstart? integer first day of the month
---@return integer? from, integer? to, string? text, string? unit
function M.special_range(block, now, wstart, mstart)
  wstart = wstart or 1
  mstart = mstart or 1
  local key = tostring(block)
  local today = parts(now)
  local shift = 0
  local year, month, day = today.year, today.month, today.day
  local unit

  local y, m, d = key:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)$')
  local wy, ww = key:match('^(%d%d%d%d)%-[wW](%d%d?)$')
  local qy, qq = key:match('^(%d%d%d%d)%-[qQ](%d)$')
  local my, mm = key:match('^(%d%d%d%d)%-(%d%d)$')
  if y then
    year, month, day, unit = tonumber(y), tonumber(m), tonumber(d), 'day'
  elseif wy then
    local monday = parts(monday_of_iso_week(tonumber(wy), tonumber(ww)))
    year, month, day = monday.year, monday.month, monday.day
    unit = 'week'
  elseif qy then
    year, month, day, unit = tonumber(qy), (tonumber(qq) - 1) * 3 + 1, 1, 'quarter'
  elseif my then
    year, month, day, unit = tonumber(my), tonumber(mm), 1, 'month'
  elseif key:match('^%d%d%d%d$') then
    year, month, day, unit = tonumber(key), 1, 1, 'year'
  else
    local name, sign, amount = key:match('^(%a+)([-+]?)(%d*)$')
    if not name then
      error(('No such time block %s'):format(key), 0)
    end
    if amount ~= '' then
      shift = tonumber(amount) * (sign == '-' and -1 or 1)
    end
    local names = {
      today = { 'day', 0 }, yesterday = { 'day', -1 },
      thisweek = { 'week', 0 }, lastweek = { 'week', -1 },
      thismonth = { 'month', 0 }, lastmonth = { 'month', -1 },
      thisyear = { 'year', 0 }, lastyear = { 'year', -1 },
      thisq = { 'quarter', 0 }, lastq = { 'quarter', -1 },
      untilnow = { 'untilnow', 0 },
    }
    local found = names[name]
    if not found or (amount ~= '' and found[2] ~= 0) then
      error(('No such time block %s'):format(amount ~= '' and name or key), 0)
    end
    unit = found[1]
    shift = shift + found[2]
    if unit == 'untilnow' then
      return nil, now, 'now', unit
    end
  end

  local from, to, text
  if unit == 'day' then
    from = at(year, month, day + shift)
    local f = parts(from)
    to = at(f.year, f.month, f.day + 1)
    text = os.date('%A, %B %d, %Y', from)
  elseif unit == 'week' then
    local base = at(year, month, day, 12)
    local weekday = tonumber(os.date('%w', base))
    local back = (weekday - wstart) % 7
    from = at(year, month, day - back + shift * 7)
    local f = parts(from)
    to = at(f.year, f.month, f.day + 7)
    text = 'week ' .. os.date('%G-W%V', from + 12 * 3600)
  elseif unit == 'month' then
    from = at(year, month + shift, mstart)
    local f = parts(from)
    to = at(f.year, f.month + 1, mstart)
    text = os.date('%B %Y', from)
  elseif unit == 'quarter' then
    local quarter = math.floor((month - 1) / 3) + shift
    from = at(year, quarter * 3 + 1, 1)
    local f = parts(from)
    to = at(f.year, f.month + 3, 1)
    text = ('%s quarter of %d'):format(ordinals[math.floor((f.month - 1) / 3) + 1], f.year)
  else
    from = at(year + shift, 1, 1)
    local f = parts(from)
    to = at(f.year + 1, 1, 1)
    text = ('the year %d'):format(f.year)
  end
  return from, to, text, unit
end

---@param minutes number
---@return string
function M.duration(minutes)
  minutes = math.floor(minutes + 0.5)
  local days = math.floor(minutes / 1440)
  local rest = minutes - days * 1440
  local clock = ('%d:%02d'):format(math.floor(rest / 60), rest % 60)
  if days > 0 then
    return ('%dd %s'):format(days, clock)
  end
  return clock
end

---------------------------------------------------------------------------
-- Reading a file
---------------------------------------------------------------------------

local function stamp_time(stamp)
  local year, month, day, hour, min = stamp:match('(%d%d%d%d)%-(%d%d)%-(%d%d)[^%d%]]*(%d%d?):(%d%d)')
  if not year then
    return nil
  end
  return at(tonumber(year), tonumber(month), tonumber(day), tonumber(hour), tonumber(min))
end

---Minutes of a CLOCK line inside the range, or nil when it is no clock line.
---@param line string
---@param from? integer
---@param to? integer
---@return number?
function M.clock_minutes(line, from, to, now)
  local body = line:match('^%s*CLOCK:%s*(.*)$')
  if not body then
    return nil
  end
  local first, second = body:match('^(%[[^%]]+%])%-%-(%[[^%]]+%])')
  if not first and now then
    first = body:match('^(%[[^%]]+%])%s*$')
  end
  if first then
    local started, ended = stamp_time(first), now
    if second then
      ended = stamp_time(second)
    end
    if not started or not ended then
      return 0
    end
    local seconds = (to and math.min(ended, to) or ended) - (from and math.max(started, from) or started)
    return seconds > 0 and math.floor(seconds / 60) or 0
  end
  local hours, minutes = body:match('^=>%s*(%d+):(%d%d)')
  if hours then
    return tonumber(hours) * 60 + tonumber(minutes)
  end
  return 0
end

---@class OrgClockEntry
---@field level integer
---@field line integer
---@field title string heading text without keyword, priority and tags
---@field todo? string
---@field tags string[] own tags
---@field all_tags string[] with the inherited ones
---@field own number minutes clocked on the entry itself
---@field total number with the entries below it
---@field properties table<string, string>
---@field timestamp? string
---@field last integer last line of the entry's own text

local function split_tags(text)
  local tags = {}
  for tag in text:gmatch('[^:]+') do
    table.insert(tags, tag)
  end
  return tags
end

---The headings of a text with the minutes clocked on each.
---@param lines string[]
---@param opts { from?: integer, to?: integer, keywords?: string[], first?: integer, last?: integer }
---@return OrgClockEntry[] entries, string[] filetags
function M.scan(lines, opts)
  opts = opts or {}
  local keywords = {}
  for _, keyword in ipairs(opts.keywords or {}) do
    keywords[keyword] = true
  end
  local filetags = {}
  for _, line in ipairs(lines) do
    local value = line:match('^#%+[Ff][Ii][Ll][Ee][Tt][Aa][Gg][Ss]:%s*(.-)%s*$')
    if value then
      for tag in value:gmatch('[^:%s]+') do
        table.insert(filetags, tag)
      end
    end
  end
  local entries = {}
  local current
  local in_properties = false
  for row = opts.first or 1, opts.last or #lines do
    local line = lines[row]
    local stars, rest = line:match('^(%*+)%s+(.*)$')
    if stars then
      local tags = {}
      local tag_text = rest:match('%s(:[%w_@#%%:]+:)%s*$')
      if tag_text then
        tags = split_tags(tag_text)
        rest = rest:sub(1, #rest - #rest:match('%s:[%w_@#%%:]+:%s*$'))
      end
      rest = vim.trim(rest)
      local todo
      local word = rest:match('^(%S+)')
      if word and keywords[word] then
        todo = word
        rest = vim.trim(rest:sub(#word + 1))
      end
      local priority = rest:match('^%[#(%w)%]')
      rest = rest:gsub('^%[#%w%]%s*', '')
      local commented = rest:match('^COMMENT%s') ~= nil or rest == 'COMMENT'
      rest = rest:gsub('^COMMENT%s+', '')
      current = {
        priority = priority,
        commented = commented,
        level = #stars,
        line = row,
        title = vim.trim(rest),
        todo = todo,
        tags = tags,
        own = 0,
        total = 0,
        properties = {},
        last = row,
      }
      table.insert(entries, current)
      in_properties = false
      -- a property drawer counts only right after the heading and its planning line
      current.drawer_row = row + 1
    elseif current then
      current.last = row
      if row == current.drawer_row and line:match('^%s*[A-Z]+:%s*[<%[]') and not line:match('^%s*CLOCK:') then
        current.drawer_row = row + 1
      end
      local minutes = M.clock_minutes(line, opts.from, opts.to, opts.running_until)
      if minutes then
        current.own = current.own + minutes
      elseif line:match('^%s*:PROPERTIES:%s*$') and row == current.drawer_row then
        in_properties = true
      elseif line:match('^%s*:END:%s*$') then
        in_properties = false
      elseif in_properties then
        local name, value = line:match('^%s*:([^:%s]+):%s*(.-)%s*$')
        if name then
          current.properties[name:upper()] = value
          current.property_lines = current.property_lines or {}
          current.property_lines[name:upper()] = row
          current.property_names = current.property_names or {}
          current.property_names[name:upper()] = name
        end
      else
        local planning = line:match('^%s*[A-Z]+: ')
        if planning then
          for _, word in ipairs({ 'SCHEDULED', 'DEADLINE' }) do
            local stamp = line:match(word .. ':%s*(%b<>)')
            if stamp then
              current[word:lower()] = current[word:lower()] or stamp
            end
          end
          current.closed = current.closed or line:match('CLOSED:%s*(%b[])')
        end
        if not line:match('^%s*CLOSED:') or line:match('SCHEDULED:') or line:match('DEADLINE:') then
          local plain = line:gsub('SCHEDULED:%s*%b<>', ''):gsub('DEADLINE:%s*%b<>', ''):gsub('CLOSED:%s*%b[]', '')
          current.active = current.active or plain:match('<%d%d%d%d%-%d%d%-%d%d[^>]*>')
          current.inactive = current.inactive or plain:match('%[%d%d%d%d%-%d%d%-%d%d[^%]]*%]')
        end
      end
    end
  end
  -- totals and inherited tags
  local stack = {}
  for _, entry in ipairs(entries) do
    while #stack > 0 and stack[#stack].level >= entry.level do
      table.remove(stack)
    end
    entry.parent = stack[#stack]
    local all = {}
    local seen = {}
    local function add(list)
      for _, tag in ipairs(list) do
        if not seen[tag] then
          seen[tag] = true
          table.insert(all, tag)
        end
      end
    end
    add(filetags)
    for _, ancestor in ipairs(stack) do
      add(ancestor.tags)
    end
    add(entry.tags)
    entry.all_tags = all
    entry.timestamp = entry.scheduled or entry.deadline or entry.active or entry.inactive
    table.insert(stack, entry)
  end
  return entries, filetags
end

---Add the minutes of each entry up into the entries above it. With a
---filter only the entries it lets through count.
---@param entries OrgClockEntry[]
---@param filter? fun(entry: OrgClockEntry): boolean
---@return number total
function M.sum(entries, filter)
  local total = 0
  for _, entry in ipairs(entries) do
    entry.total = 0
  end
  for _, entry in ipairs(entries) do
    if entry.own > 0 and (not filter or filter(entry)) then
      total = total + entry.own
      local node = entry
      while node do
        node.total = node.total + entry.own
        node = node.parent
      end
    end
  end
  return total
end

---------------------------------------------------------------------------
-- Writing
---------------------------------------------------------------------------

---@param text string
---@param max integer
---@return string
function M.shorten(text, max)
  local length = vim.fn.strchars(text)
  if length <= max then
    return text
  end
  local n = math.max(max - 4, 1)
  -- the longest start of at most n + 1 characters that ends a word
  for take = math.min(n + 1, length), 2, -1 do
    local head = vim.fn.strcharpart(text, 0, take)
    local next_char = vim.fn.strcharpart(text, take, 1)
    if head:sub(-1) ~= ' ' and (next_char == ' ' or next_char == '') then
      return head .. '...'
    end
  end
  return vim.fn.strcharpart(text, 0, max - 3) .. '...'
end

local function display_title(title)
  title = title:gsub('%[%d*%%%]', ''):gsub('%[%d*/%d*%]', '')
  title = title:gsub('%[%[([^%]]-)%]%[(.-)%]%]', '%2'):gsub('%[%[(.-)%]%]', '%1')
  return vim.trim(title)
end

local function link_target(title)
  -- as org-link-heading-search-string: without statistics cookies, brackets escaped
  local search = vim.trim((title:gsub('%[%d*%%%]', ''):gsub('%[%d*/%d*%]', '')))
  search = search:gsub('%s+', ' ')
  return '*' .. search:gsub('([%[%]])', '\\%1')
end

local function indent_string(level)
  if level == 1 then
    return ''
  end
  return '\\_' .. string.rep(' ', 2 * (level - 1))
end

---@class OrgClockFileData
---@field file? string
---@field title? string
---@field total number
---@field entries OrgClockEntry[] those with time, down to maxlevel

-- Keys are the columns of an Org clock report, in display order.
M.languages = {
  en = { 'File', 'L', 'Timestamp', 'Headline', 'Time', 'ALL', 'Total time', 'File time', 'Clock summary at' },
  de = { 'Datei', 'E', 'Zeitstempel', 'Kopfzeile', 'Dauer', 'GESAMT', 'Gesamtdauer', 'Dateizeit', 'Erstellt am' },
  es = {
    'Archivo',
    'N',
    'Fecha y hora',
    'Tarea',
    'Duración',
    'TODO',
    'Duración total',
    'Tiempo archivo',
    'Generado el',
  },
  fr = {
    'Fichier',
    'N',
    'Horodatage',
    'En-tête',
    'Durée',
    'TOUT',
    'Durée totale',
    'Durée fichier',
    'Horodatage sommaire à',
  },
  nl = { 'Bestand', 'N', 'Tijdstip', 'Rubriek', 'Duur', 'ALLES', 'Totale duur', 'Bestandstijd', 'Klok overzicht op' },
  nn = { 'Fil', 'N', 'Tidspunkt', 'Overskrift', 'Tid', 'ALLE', 'Total tid', 'Filtid', 'Tidsoversyn' },
  pl = {
    'Plik',
    'P',
    'Data i godzina',
    'Nagłówek',
    'Czas',
    'WSZYSTKO',
    'Czas całkowity',
    'Czas pliku',
    'Poddumowanie zegara na',
  },
  ['pt-br'] = {
    'Arquivo',
    'N',
    'Data e hora',
    'Título',
    'Hora',
    'TODOS',
    'Hora total',
    'Hora do arquivo',
    'Resumo das horas em',
  },
  sk = {
    'Súbor',
    'L',
    'Časová značka',
    'Záhlavie',
    'Čas',
    'VŠETKO',
    'Celkový čas',
    'Čas súboru',
    'Časový súhrn pre',
  },
}

local function labels(params)
  return M.languages[tostring(params.lang):lower()] or M.languages.en
end

-- Only functions registered by the user can be selected by a document.
M.formatters = {}

local function sort_rows(rows, first, sort)
  if not sort or first > #rows then
    return
  end
  local column = type(sort) == 'table' and tonumber(sort[1])
  local kind = column and tostring(sort[#sort]):gsub('^%?', '')
  if not column or column < 1 or not kind:match('^[aAnNtT]$') then
    error('Expected :sort (COLUMN . ?a), ?n or ?t (uppercase for descending)', 0)
  end
  local Table = require('orgmode.org.structure.table')
  local data = Table.parse(vim.list_slice(rows, first))
  local sorted = assert(Table.sort(data, 1, column, kind))
  for i, line in ipairs(Table.render(sorted, '')) do
    rows[first + i - 1] = line
  end
end

---The lines of one clock table.
---@param tables OrgClockFileData[]
---@param params table
---@param caption? string nil for the standard caption
---@return string[]
function M.render(tables, params, caption)
  if params.formatter and params.formatter ~= 'org-clocktable-write-default' then
    local formatter = M.formatters[params.formatter]
    if not formatter then
      error('Unknown clocktable formatter: ' .. tostring(params.formatter), 0)
    end
    return formatter(tables, params, caption)
  end
  local words = labels(params)
  local maxlevel = params.maxlevel or 3
  local compact = params.compact and true or false
  local narrow = params.narrow
  if narrow == nil or narrow == false then
    narrow = compact and '40!' or nil
  end
  local level_column = not compact and params.level and true or false
  local timestamp = params.timestamp and true or false
  local tags = params.tags and true or false
  local properties = type(params.properties) == 'table' and params.properties or {}
  local link = params.link and true or false
  local emphasize = params.emphasize and true or false
  local multifile = params.multifile and true or false
  local percent = params.formula == '%' and not params.formula_quoted
  local indent = compact or (params.indent and true or false)

  local time_columns = 1
  if not compact and maxlevel >= 2 then
    local deepest
    for _, data in ipairs(tables) do
      if data.total > 0 then
        for _, entry in ipairs(data.entries) do
          deepest = math.max(deepest or 0, entry.level)
        end
      end
    end
    time_columns = math.min(maxlevel, tonumber(params.tcolumns) or 100, deepest or 1)
  end

  local total = 0
  for _, data in ipairs(tables) do
    total = total + data.total
  end

  local narrow_cut = false
  if type(narrow) == 'number' and link then
    narrow = ('%d!'):format(narrow)
  end
  if type(narrow) == 'string' then
    local width = narrow:match('^(%d+)!$')
    if not width then
      error(('Invalid value %s of :narrow property in clock table'):format(narrow), 0)
    end
    narrow_cut = true
    narrow = tonumber(width)
  end

  local out = {}
  if caption ~= '' then
    table.insert(out, caption)
  end
  local rows = {}
  local function bars(count)
    return string.rep('|', math.max(0, count))
  end

  if narrow and not narrow_cut then
    table.insert(rows, '|' .. (multifile and '|' or '') .. (level_column and '|' or '') .. (timestamp and '|' or '')
      .. (tags and '|' or '') .. bars(#properties) .. ('<%d>| |'):format(narrow))
  end
  table.insert(rows, '|' .. (multifile and words[1] .. '|' or '') .. (level_column and words[2] .. '|' or '')
    .. (timestamp and words[3] .. '|' or '') .. (tags and 'Tags |' or '')
    .. (#properties > 0 and (table.concat(properties, '|') .. '|') or '')
    .. words[4] .. '|' .. words[5] .. '|' .. bars(time_columns - 1) .. (percent and '%|' or ''))
  table.insert(rows, '|-')
  table.insert(rows, '|' .. (multifile and '| ' .. words[6] .. ' ' or '') .. (level_column and '|' or '') .. (timestamp and '|' or '')
    .. (tags and '|' or '') .. bars(#properties) .. '*' .. words[7] .. '*| *' .. M.duration(total) .. '*|'
    .. bars(time_columns - 1) .. (percent and (total == 0 and '0.0|' or '100.0|') or ''))

  if total > 0 then
    for _, data in ipairs(tables) do
      if data.total > 0 or not params.fileskip0 then
        table.insert(rows, '|-')
        if multifile then
          local name = vim.fn.fnamemodify(data.file or '', ':t')
          if params.filetitle and data.title then
            name = data.title
          end
          table.insert(rows, ('| %s %s%s%s%s| *' .. words[8] .. '* | *%s*|%s%s'):format(
            name, '', level_column and '| ' or '', timestamp and '| ' or '',
            (tags and '| ' or '') .. bars(#properties),
            M.duration(data.total), bars(time_columns - 1),
            percent and (' %.1f |'):format(100 * data.total / total) or ''
          ))
        end
        local first = #rows + 1
        if maxlevel > 0 then
          for _, entry in ipairs(data.entries) do
            local headline = entry.title
            if link then
              local target = link_target(entry.title)
              if data.file and data.file ~= '' then
                target = ('file:%s::%s'):format(data.file, target)
              end
              headline = ('[[%s][%s]]'):format(target, display_title(entry.title))
            end
            if narrow_cut then
              local target, description = headline:match('^%[%[(.-)%]%[(.-)%]%]$')
              if target then
                headline = ('[[%s][%s]]'):format(target, M.shorten(description, narrow))
              else
                headline = M.shorten(headline, narrow)
              end
            end
            local function field(text)
              if emphasize and entry.level == 1 then
                return '*' .. text .. '* |'
              elseif emphasize and entry.level == 2 then
                return '/' .. text .. '/ |'
              end
              return text .. ' |'
            end
            local cells = {}
            for _, name in ipairs(properties) do
              table.insert(cells, entry.property_values and entry.property_values[name] or '')
            end
            table.insert(rows, '|' .. (multifile and '|' or '')
              .. (level_column and (entry.level .. '|') or '')
              .. (timestamp and ((entry.timestamp or '') .. '|') or '')
              .. (tags and (table.concat(entry.all_tags, ', ') .. '|') or '')
              .. (#properties > 0 and (table.concat(cells, '|') .. '|') or '')
              .. (indent and indent_string(entry.level) or '')
              .. field(headline)
              .. bars(math.min(time_columns, entry.level) - 1)
              .. field(M.duration(entry.total))
              .. bars(time_columns - entry.level)
              .. (percent and ('%.1f |'):format(100 * entry.total / total) or ''))
          end
        end
        sort_rows(rows, first, params.sort)
      end
    end
  end
  vim.list_extend(out, Align.align(rows))
  return out
end

---------------------------------------------------------------------------
-- The block
---------------------------------------------------------------------------

local function read_file(path)
  local bufnr = vim.fn.bufnr(path)
  if bufnr > 0 and vim.api.nvim_buf_is_loaded(bufnr) and vim.api.nvim_buf_get_name(bufnr) == vim.fn.fnamemodify(path, ':p') then
    return vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  end
  local ok, lines = pcall(vim.fn.readfile, path)
  return ok and lines or nil
end

local function keywords_of(lines)
  local config = require('orgmode.config')
  local words = {}
  local ok, global = pcall(function()
    return config:get_todo_keywords():keys()
  end)
  if ok and type(global) == 'table' then
    for word in pairs(global) do
      table.insert(words, word)
    end
  end
  for _, line in ipairs(lines) do
    local value = line:match('^#%+[Tt][Oo][Dd][Oo]:%s*(.*)$')
      or line:match('^#%+[Ss][Ee][Qq]_[Tt][Oo][Dd][Oo]:%s*(.*)$')
      or line:match('^#%+[Tt][Yy][Pp]_[Tt][Oo][Dd][Oo]:%s*(.*)$')
    if value then
      for word in value:gmatch('%S+') do
        if word ~= '|' then
          table.insert(words, (word:gsub('%(.*%)$', '')))
        end
      end
    end
  end
  return words
end

local function title_of(lines)
  for _, line in ipairs(lines) do
    local title = line:match('^#%+[Tt][Ii][Tt][Ll][Ee]:%s*(.-)%s*$')
    if title and title ~= '' then
      return title
    end
  end
end

local function tree_bounds(lines, row, mode)
  -- mode: 'subtree', 'tree' (the top-level ancestor), or a level number
  local start, level
  local smallest
  for i = row, 1, -1 do
    local stars = lines[i]:match('^(%*+)%s')
    if stars and (not smallest or #stars < smallest) then
      smallest = #stars
      if mode == 'subtree' then
        start, level = i, #stars
        break
      elseif mode == 'tree' then
        start, level = i, #stars
        if #stars == 1 then
          break
        end
      elseif #stars <= mode then
        start, level = i, #stars
        break
      end
    end
  end
  if not start then
    return nil
  end
  local last = #lines
  for i = start + 1, #lines do
    local stars = lines[i]:match('^(%*+)%s')
    if stars and #stars <= level then
      last = i - 1
      break
    end
  end
  return start, last
end

function M.matcher_for(match)
  if not match or match == '' then
    return nil
  end
  local Search = require('orgmode.files.elements.search')
  local search = Search:new(match)
  return function(entry)
    local props = {}
    for name, value in pairs(entry.properties) do
      props[name] = value
    end
    return search:check({ props = props, tags = entry.all_tags, todo = entry.todo or '' })
  end
end

---The data of one file for the table.
---@param lines string[]
---@param params table
---@param range { from?: integer, to?: integer, first?: integer, last?: integer }
---@return OrgClockFileData
function M.collect(lines, params, range)
  local entries = M.scan(lines, {
    running_until = range.running_until,
    from = range.from,
    to = range.to,
    first = range.first,
    last = range.last,
    keywords = keywords_of(lines),
  })
  local total = M.sum(entries, M.matcher_for(params.match))
  local maxlevel = params.maxlevel or 3
  local properties = type(params.properties) == 'table' and params.properties or {}
  local shown = {}
  for _, entry in ipairs(entries) do
    if entry.total > 0 and entry.level <= maxlevel then
      if #properties > 0 then
        entry.property_values = {}
        for _, name in ipairs(properties) do
          local value = entry.properties[name:upper()]
          if value == nil and params['inherit-props'] then
            local node = entry.parent
            while node and value == nil do
              value = node.properties[name:upper()]
              node = node.parent
            end
          end
          entry.property_values[name] = value
        end
      end
      table.insert(shown, entry)
    end
  end
  return { total = total, entries = shown, title = title_of(lines) }
end

local function agenda_files()
  local ok, org = pcall(require, 'orgmode')
  if not ok or not org.files then
    return {}
  end
  local names = {}
  for _, file in ipairs(org.files:all()) do
    table.insert(names, file.filename)
  end
  table.sort(names)
  return names
end

---@param stamp integer
---@return string
local function inactive_stamp(stamp, with_time)
  return os.date(with_time and '[%Y-%m-%d %a %H:%M]' or '[%Y-%m-%d %a]', stamp)
end

---@param params table
---@param context OrgDblockContext
---@return string[]
function M.write(params, context)
  local merged = vim.deepcopy(M.defaults)
  for key, value in pairs(params) do
    merged[key] = value
  end
  params = merged
  params.formula_quoted = context.quoted and context.quoted.formula or false
  local now = context.now or os.time()

  local from, to, range_text
  if params.tstart then
    from = M.matcher_time(tostring(params.tstart), now)
  end
  if params.tend then
    to = M.matcher_time(tostring(params.tend), now)
  end
  if params.block then
    from, to, range_text = M.special_range(params.block, now, tonumber(params.wstart), tonumber(params.mstart))
  end

  -- the files, and the part of each, the scope names
  local sources = {}
  local scope = params.scope
  local own = { lines = context.lines, file = context.filename }
  if type(scope) == 'table' then
    params.multifile = true
    local base = context.filename and vim.fn.fnamemodify(context.filename, ':h') or vim.fn.getcwd()
    for _, name in ipairs(scope) do
      local path = vim.fn.fnamemodify(name:match('^[/~]') and vim.fn.expand(name) or (base .. '/' .. name), ':p')
      local lines = read_file(path)
      if lines then
        table.insert(sources, { lines = lines, file = path })
      end
    end
  elseif scope == 'agenda' or scope == 'agenda-with-archives' then
    params.multifile = true
    for _, path in ipairs(agenda_files()) do
      local lines = path == context.filename and context.lines or read_file(path)
      if lines then
        table.insert(sources, { lines = lines, file = path })
      end
    end
  elseif scope == 'subtree' or scope == 'tree' or (type(scope) == 'string' and scope:match('^tree%d+$')) then
    local mode = scope == 'subtree' and 'subtree' or scope == 'tree' and 'tree' or tonumber(scope:match('%d+'))
    local first, last = tree_bounds(context.lines, context.row, mode)
    if not first then
      error('The clock table is in no entry: the scope ' .. scope .. ' has nothing to read', 0)
    end
    own.first, own.last = first, last
    table.insert(sources, own)
  elseif not scope or scope == 'file' or scope == 'nil' or scope == 'file-with-archives' then
    table.insert(sources, own)
  else
    error(('Unknown clock table scope %s'):format(tostring(scope)), 0)
  end
  if scope == 'agenda-with-archives' or scope == 'file-with-archives' then
    local Archive = require('orgmode.org.archive_location')
    local seen = {}
    for _, source in ipairs(sources) do
      if source.file then
        seen[vim.fs.normalize(source.file)] = true
      end
    end
    for i = 1, #sources do
      local source = sources[i]
      if source.file then
        local locations = { Archive.location_at(source.lines, 0) }
        for _, entry in ipairs(M.scan(source.lines, {})) do
          if entry.properties.ARCHIVE then
            table.insert(locations, entry.properties.ARCHIVE)
          end
        end
        for _, location in ipairs(locations) do
          local path = Archive.parse(location, source.file).file
          if not seen[path] then
            seen[path] = true
            local lines = read_file(path)
            if lines then
              table.insert(sources, { file = path, lines = lines })
            end
          end
        end
      end
    end
  end
  if params.hidefiles then
    params.multifile = false
  end

  local function tables_for(range_from, range_to)
    local tables = {}
    for _, source in ipairs(sources) do
      local data = M.collect(source.lines, params, {
        running_until = require('orgmode.config').org_clock_report_include_clocking_task and now or nil,
        from = range_from,
        to = range_to,
        first = source.first,
        last = source.last,
      })
      data.file = source.file
      table.insert(tables, data)
    end
    return tables
  end

  local stamp = inactive_stamp(now, true)
  local out = {}
  local step = params.step
  if step and step ~= 'nil' then
    out = M.steps(params, from, to, now, tables_for)
  else
    local caption = params.header
    if type(caption) ~= 'string' then
      caption = ('#+CAPTION: %s %s%s'):format(labels(params)[9], stamp, range_text and (', for %s.'):format(range_text) or '')
    else
      caption = caption:gsub('\n$', '')
    end
    out = M.render(tables_for(from, to), params, caption)
  end

  -- a formula line: the one asked for, or the one the block had
  local formula_line
  if type(params.formula) == 'string' and params.formula_quoted then
    formula_line = '#+TBLFM: ' .. params.formula
  elseif not params.formula or params.formula == '%' then
    for _, line in ipairs(context.content or {}) do
      local found = line:match('^%s*(#%+[Tt][Bb][Ll][Ff][Mm]:.*)$')
      if found then
        formula_line = found
        break
      end
    end
  else
    error('Invalid :formula parameter in clocktable', 0)
  end
  if formula_line and not (step and step ~= 'nil') then
    local Formula = require('orgmode.org.structure.formula')
    local Table = require('orgmode.org.structure.table')
    local first_row
    for i, line in ipairs(out) do
      if line:match('^|') then
        first_row = i
        break
      end
    end
    if first_row then
      local table_lines = vim.list_slice(out, first_row)
      local rows = Table.parse(table_lines)
      local new_rows = Formula.calculate(rows, Formula.parse_tblfm({ formula_line }))
      local rendered = Align.align(Table.render(new_rows, ''))
      out = vim.list_slice(out, 1, first_row - 1)
      vim.list_extend(out, rendered)
    end
    table.insert(out, formula_line)
  end
  return out
end

---One table per day, week, month or year of the range (`:step`).
function M.steps(params, from, to, now, tables_for)
  local step = tostring(params.step)
  local names = {
    day = 'Daily report: ', week = 'Weekly report starting on: ', semimonth = 'Semimonthly report starting on: ',
    month = 'Monthly report starting on: ', quarter = 'Quarterly report starting on: ', year = 'Annual report starting on: ',
  }
  if not names[step] then
    error(('Unknown `:step\' specification: %s'):format(step), 0)
  end
  if not from or not to then
    error('Clocktable `:step` can only be used together with `:block` or `:tstart, :end`', 0)
  end
  local out = {}
  local wstart = tonumber(params.wstart) or 1
  local mstart = tonumber(params.mstart) or 1
  local cursor = from
  local last_skipped = false
  while cursor < to do
    local t = parts(cursor)
    local next_time
    if step == 'day' then
      next_time = at(t.year, t.month, t.day + 1)
    elseif step == 'week' then
      local weekday = tonumber(os.date('%w', cursor))
      local ahead = (wstart - weekday) % 7
      next_time = at(t.year, t.month, t.day + (ahead == 0 and 7 or ahead))
    elseif step == 'semimonth' then
      if t.day < 16 then
        next_time = at(t.year, t.month, 16)
      else
        next_time = at(t.year, t.month + 1, 1)
      end
    elseif step == 'month' then
      next_time = at(t.year, t.month + 1, mstart)
    elseif step == 'quarter' then
      next_time = at(t.year, t.month + 3, mstart)
    else
      next_time = at(t.year + 1, 1, 1)
    end
    local step_end = math.min(next_time, to)
    local tables = tables_for(cursor, step_end)
    local total = 0
    for _, data in ipairs(tables) do
      total = total + data.total
    end
    last_skipped = params.stepskip0 and total == 0 or false
    if not last_skipped then
      table.insert(out, '')
      table.insert(out, names[step] .. inactive_stamp(cursor, false))
      local sub = vim.deepcopy(params)
      vim.list_extend(out, M.render(tables, sub, ''))
    end
    cursor = next_time
  end
  -- Emacs leaves an empty line behind when the last table was left out
  if last_skipped then
    table.insert(out, '')
  end
  return out
end

return M
