-- What stands in front of an entry in an agenda line (Emacs:
-- org-agenda-prefix-format).
--
-- A format is text with placeholders: %c category, %t time, %s the word for
-- the kind of date ("Scheduled:"), %e effort, %l one blank per level, %T the
-- last tag, %b the headings above the entry, %i an icon (always empty here).
-- Between the % and the letter may stand: `?` (leave the field out when it
-- is empty), `-` and a width as in printf, and one character that is added
-- to a value that is not empty (`%-12:c` gives `work:       `).
local config = require('orgmode.config')

local M = {}

local letters = { c = true, t = true, s = true, e = true, l = true, T = true, b = true, i = true }

---Pad or cut VALUE as printf's `%-W.Ps` does, counting screen columns.
local function fit(value, left, width, precision)
  if precision and vim.fn.strchars(value) > precision then
    value = vim.fn.strcharpart(value, 0, precision)
  end
  local missing = (width or 0) - vim.api.nvim_strwidth(value)
  if missing > 0 then
    value = left and (value .. (' '):rep(missing)) or ((' '):rep(missing) .. value)
  end
  return value
end

---@param format string
---@param values table<string, string> by letter
---@return string
function M.expand(format, values)
  local out = {}
  local pos = 1
  while pos <= #format do
    local start = format:find('%', pos, true)
    if not start then
      table.insert(out, format:sub(pos))
      break
    end
    table.insert(out, format:sub(pos, start - 1))
    local optional, left, size, add, letter = format:match('^%%(%??)(%-?)([%d.]*)([ .;,:!?=|/<>]?)(%a)', start)
    if not letter or not letters[letter] then
      -- not a placeholder: the % stands for itself
      table.insert(out, '%')
      pos = start + 1
    else
      local value = values[letter] or ''
      local width = tonumber(size:match('^%d+'))
      local precision = tonumber(size:match('%.(%d+)'))
      if letter == 'c' and precision and vim.fn.strchars(value) >= precision then
        -- Emacs keeps one character less than the precision of a category
        value = vim.fn.strcharpart(value, 0, math.max(precision - 1, 0))
      end
      if value == '' and optional == '?' then
        value = ''
      else
        if value ~= '' then
          value = value .. add
        end
        value = fit(value, left == '-', width, precision)
      end
      table.insert(out, value)
      pos = start + #optional + #left + #size + #add + 2
    end
  end
  return table.concat(out)
end

---The time and the word of an agenda label, apart: `10:00 ┄┄┄┄┄ Scheduled:`.
---@param label string
---@return string time, string word
function M.split_label(label)
  local time = label:match('^%d%d:%d%d%S*')
  if not time then
    return '', vim.trim(label)
  end
  local rest = label:sub(#time + 1)
  local separator = config.org_agenda_time_grid and config.org_agenda_time_grid.time_separator or ''
  if separator ~= '' and rest:sub(1, #separator + 1) == ' ' .. separator then
    time = time .. ' ' .. separator
    rest = rest:sub(#separator + 2)
  end
  return time, vim.trim(rest)
end

---The values of an entry.
---@param headline OrgHeadline
---@param agenda_item? OrgAgendaItem
---@return table<string, string>
function M.values(headline, agenda_item)
  local time, word = '', ''
  if agenda_item and agenda_item.label then
    time, word = M.split_label(agenda_item.label)
    if word ~= '' then
      -- as wide as the words of Emacs: `Scheduled: `
      word = fit(word, true, 11)
    end
  end
  local tags = headline:get_tags()
  local path = {}
  local parent = headline:get_parent_headline()
  while parent do
    table.insert(path, 1, (parent:get_title()))
    parent = parent:get_parent_headline()
  end
  return {
    c = headline:get_category() or '',
    t = time,
    s = word,
    e = headline:get_property('effort') or '',
    l = (' '):rep(headline:get_level()),
    T = tags[#tags] or '',
    b = #path > 0 and (table.concat(path, '->') .. '->') or '',
    i = '',
  }
end

---The format set for a kind of view, if any.
---@param kind 'agenda'|'todo'|'tags'|'search'
---@return string|fun(headline: OrgHeadline, agenda_item?: OrgAgendaItem): string|nil
function M.format_of(kind)
  local setting = config.org_agenda_prefix_format
  if type(setting) == 'string' or type(setting) == 'function' then
    return setting
  end
  if type(setting) == 'table' then
    return setting[kind]
  end
  return nil
end

---The prefix of an entry, nil when no format is set for the kind of view.
---@param kind 'agenda'|'todo'|'tags'|'search'
---@param headline OrgHeadline
---@param agenda_item? OrgAgendaItem
---@return string|nil
function M.of(kind, headline, agenda_item)
  local format = M.format_of(kind)
  if not format then
    return nil
  end
  if type(format) == 'function' then
    return tostring(format(headline, agenda_item) or '')
  end
  return M.expand(format, M.values(headline, agenda_item))
end

return M
