-- Citations (Emacs: org-cite with the `basic` processor).
--
--   #+BIBLIOGRAPHY: refs.bib
--   Text [cite:@knuth84] and [cite/t:see @doe2020 p. 5; @lee19].
--
-- This module finds the bibliography files of a document, reads citations,
-- inserts one with completion of the keys, and goes from a citation to its
-- entry in the bibliography. Export is in `orgmode.export.cite`.
local config = require('orgmode.config')
local Bibtex = require('orgmode.org.cite.bibtex')

local M = {}

local key_chars = "[%w%-%._:%?!`'/%*@%+|%(%){}<>&%^%$#%%~]"
M.key_pattern = '@(' .. key_chars .. '+)'

---The bibliography files of a document: its `#+BIBLIOGRAPHY:` lines, then
---`org_cite_global_bibliography`.
---@param lines string[]
---@param dir? string the directory relative names are read against
---@return string[]
function M.files(lines, dir)
  local out, seen = {}, {}
  local function add(path)
    path = vim.trim(path):gsub('^"(.*)"$', '%1')
    if path == '' then
      return
    end
    path = vim.fn.expand(path)
    if not path:match('^/') and dir then
      path = vim.fs.joinpath(dir, path)
    end
    path = vim.fs.normalize(path)
    if not seen[path] then
      seen[path] = true
      table.insert(out, path)
    end
  end
  for _, line in ipairs(lines) do
    local value = line:match('^#%+[Bb][Ii][Bb][Ll][Ii][Oo][Gg][Rr][Aa][Pp][Hh][Yy]:%s*(.-)%s*$')
    if value then
      add(value)
    end
  end
  local global = config.org_cite_global_bibliography
  if type(global) == 'string' then
    global = { global }
  end
  for _, path in ipairs(global or {}) do
    add(path)
  end
  return out
end

---The entries of FILES together: the first file that has a key wins.
---@param files string[]
---@return table<string, table> entries, string[] keys
function M.entries(files)
  local entries, order = {}, {}
  for _, path in ipairs(files) do
    local reader = path:lower():match('%.json$') and require('orgmode.org.cite.json') or Bibtex
    local found, keys = reader.read(path)
    for _, key in ipairs(keys or {}) do
      if not entries[key] then
        entries[key] = found[key]
        table.insert(order, key)
      end
    end
  end
  return entries, order
end

---@class OrgCitation
---@field style? string
---@field variant? string
---@field prefix string global prefix, as written
---@field suffix string global suffix, as written
---@field references { key: string, prefix: string, suffix: string }[]

---Read a citation from what stands between `[cite` and `]`.
---@param head string what follows `cite` up to the colon: '' or '/t' or '/t/caps'
---@param body string what follows the colon
---@return OrgCitation?
function M.parse(head, body)
  local style, variant = head:match('^/([^/]*)/?(.*)$')
  local citation = { style = style ~= '' and style or nil, variant = variant ~= '' and variant or nil, prefix = '', suffix = '', references = {} }
  local parts = vim.split(body, ';', { plain = true })
  local keyed = {}
  for i, part in ipairs(parts) do
    keyed[i] = part:find(M.key_pattern) ~= nil
  end
  local first, last
  for i = 1, #parts do
    if keyed[i] then
      first = first or i
      last = i
    end
  end
  if not first then
    return nil
  end
  if first > 1 then
    citation.prefix = table.concat(parts, ';', 1, first - 1)
  end
  if last < #parts then
    citation.suffix = table.concat(parts, ';', last + 1, #parts)
  end
  for i = first, last do
    local s, e, key = parts[i]:find(M.key_pattern)
    if key then
      table.insert(citation.references, { key = key, prefix = parts[i]:sub(1, s - 1), suffix = parts[i]:sub(e + 1) })
    end
  end
  return citation
end

---Every citation of LINE with its columns.
---@param line string
---@return { from: integer, to: integer, citation: OrgCitation }[] 1-based, inclusive
function M.in_line(line)
  local out = {}
  local init = 1
  while true do
    local s, e, head, body = line:find('%[cite([^%]:%s]*):([^%]]*)%]', init)
    if not s then
      break
    end
    init = e + 1
    local citation = M.parse(head, body)
    if citation then
      table.insert(out, { from = s, to = e, citation = citation })
    end
  end
  return out
end

---The keys cited in LINES, each once, in the order they first appear.
---@param lines string[]
---@return string[]
function M.cited_keys(lines)
  local out, seen = {}, {}
  for _, line in ipairs(lines) do
    for _, found in ipairs(M.in_line(line)) do
      for _, ref in ipairs(found.citation.references) do
        if not seen[ref.key] then
          seen[ref.key] = true
          table.insert(out, ref.key)
        end
      end
    end
  end
  return out
end

local function buffer_entries(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local name = vim.api.nvim_buf_get_name(buf)
  local files = M.files(lines, name ~= '' and vim.fs.dirname(name) or vim.fn.getcwd())
  local entries, order = M.entries(files)
  return entries, order, files
end

---One line describing an entry, for choosing among them.
---@param entry table
---@return string
function M.describe(entry)
  local author = entry.author or entry.editor or ''
  local year = entry.year or (entry.date or ''):match('^%d%d%d%d') or ''
  local title = (entry.title or ''):gsub('[{}]', '')
  return ('%s  %s (%s) %s'):format(entry.id, author, year, title)
end

---The citation key under the cursor, with its citation.
---@return string? key, OrgCitation? citation, { from: integer, to: integer }? range
function M.at_cursor()
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2] + 1
  for _, found in ipairs(M.in_line(line)) do
    if col >= found.from and col <= found.to then
      -- the key the cursor is on, else the first
      local init = found.from
      local chosen
      for _, ref in ipairs(found.citation.references) do
        local s, e = line:find('@' .. ref.key, init, true)
        if s then
          if col >= s and col <= e then
            chosen = ref.key
          end
          init = e + 1
        end
      end
      return chosen or found.citation.references[1].key, found.citation, { from = found.from, to = found.to }
    end
  end
  return nil
end

---Go to the bibliography entry of the citation under the cursor.
---@return boolean followed
function M.follow()
  local key = M.at_cursor()
  if not key then
    return false
  end
  local entries = buffer_entries(vim.api.nvim_get_current_buf())
  local entry = entries[key]
  if not entry then
    vim.notify(('[orgplus] no bibliography entry for "%s"'):format(key), vim.log.levels.WARN)
    return true
  end
  vim.cmd('edit ' .. vim.fn.fnameescape(entry.file))
  vim.api.nvim_win_set_cursor(0, { entry.line, 0 })
  vim.cmd('normal! zv')
  return true
end

--- Asks which entry; replaced in tests.
M._select = function(items, opts, on_choice)
  vim.ui.select(items, opts, on_choice)
end

---Insert a citation at the cursor, or add a key to the citation the cursor
---is in (Emacs: org-cite-insert, C-c C-x @).
function M.insert()
  local buf = vim.api.nvim_get_current_buf()
  local entries, order, files = buffer_entries(buf)
  if #files == 0 then
    return vim.notify('[orgplus] no bibliography: add a #+BIBLIOGRAPHY: line or set org_cite_global_bibliography', vim.log.levels.WARN)
  end
  if #order == 0 then
    return vim.notify('[orgplus] the bibliography has no entries: ' .. table.concat(files, ', '), vim.log.levels.WARN)
  end
  M._select(order, {
    prompt = 'Cite: ',
    format_item = function(key)
      return M.describe(entries[key])
    end,
  }, function(key)
    if not key then
      return
    end
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    local line = vim.api.nvim_get_current_line()
    local _, _, range = M.at_cursor()
    if range then
      -- inside a citation: the key joins it, before the closing bracket
      local new = line:sub(1, range.to - 1) .. ';@' .. key .. line:sub(range.to)
      vim.api.nvim_buf_set_lines(buf, row - 1, row, false, { new })
      return
    end
    local text = ('[cite:@%s]'):format(key)
    local at = math.min(col + (line == '' and 0 or 1), #line)
    vim.api.nvim_buf_set_lines(buf, row - 1, row, false, { line:sub(1, at) .. text .. line:sub(at + 1) })
    vim.api.nvim_win_set_cursor(0, { row, at + #text - 1 })
  end)
end

return M
