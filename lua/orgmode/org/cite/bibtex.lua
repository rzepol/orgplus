-- A reader for BibTeX files: enough for citations (Emacs: oc-basic).
--
-- Each entry becomes a table of its fields by lower-case name, with `id`
-- (the key), `type` and `line`. Values keep their inner braces, lose the
-- outer delimiters, and have runs of blanks made one space, as in Emacs.
-- `@string` abbreviations and `#` concatenation are understood.
local M = {}

local months = {
  jan = 'January', feb = 'February', mar = 'March', apr = 'April', may = 'May', jun = 'June',
  jul = 'July', aug = 'August', sep = 'September', oct = 'October', nov = 'November', dec = 'December',
}

---@param text string
---@return table<string, table> entries by key, string[] keys in file order
function M.parse(text)
  local entries, order = {}, {}
  local strings = {}
  local pos, length = 1, #text

  local function line_of(at)
    local _, count = text:sub(1, at):gsub('\n', '')
    return count + 1
  end

  local function skip_space()
    pos = text:find('[^%s]', pos) or (length + 1)
  end

  --- One piece of a value: {braced}, "quoted", a number or an abbreviation.
  local function piece()
    skip_space()
    local c = text:sub(pos, pos)
    if c == '{' then
      local depth, start = 0, pos
      while pos <= length do
        local d = text:sub(pos, pos)
        if d == '\\' then
          pos = pos + 1
        elseif d == '{' then
          depth = depth + 1
        elseif d == '}' then
          depth = depth - 1
          if depth == 0 then
            break
          end
        end
        pos = pos + 1
      end
      local value = text:sub(start + 1, pos - 1)
      pos = pos + 1
      return value
    elseif c == '"' then
      local depth, start = 0, pos
      pos = pos + 1
      while pos <= length do
        local d = text:sub(pos, pos)
        if d == '\\' then
          pos = pos + 1
        elseif d == '{' then
          depth = depth + 1
        elseif d == '}' then
          depth = depth - 1
        elseif d == '"' and depth == 0 then
          break
        end
        pos = pos + 1
      end
      local value = text:sub(start + 1, pos - 1)
      pos = pos + 1
      return value
    end
    local word = text:match('^[%w_%-%.:]+', pos)
    if not word then
      return nil
    end
    pos = pos + #word
    if word:match('^%d+$') then
      return word
    end
    return strings[word:lower()] or months[word:lower()] or word
  end

  local function value()
    local parts = {}
    while true do
      local p = piece()
      if p == nil then
        break
      end
      table.insert(parts, p)
      skip_space()
      if text:sub(pos, pos) == '#' then
        pos = pos + 1
      else
        break
      end
    end
    return (table.concat(parts):gsub('[ \t\n\r]+', ' '))
  end

  while true do
    local at = text:find('@', pos, true)
    if not at then
      break
    end
    -- an entry starts a line (after blanks); anything else is a comment
    local before = text:sub(1, at - 1):match('[^\n]*$')
    local kind = text:match('^@(%a+)%s*[{(]', at)
    if not kind or before:match('%S') then
      pos = at + 1
    else
      local entry_line = line_of(at)
      pos = text:find('[{(]', at) + 1
      kind = kind:lower()
      if kind == 'comment' or kind == 'preamble' then
        -- skip to the matching close
        local depth = 1
        while pos <= length and depth > 0 do
          local d = text:sub(pos, pos)
          if d == '{' or d == '(' then
            depth = depth + 1
          elseif d == '}' or d == ')' then
            depth = depth - 1
          end
          pos = pos + 1
        end
      elseif kind == 'string' then
        skip_space()
        local name = text:match('^[%w_%-%.:]+', pos)
        if name then
          pos = pos + #name
          skip_space()
          if text:sub(pos, pos) == '=' then
            pos = pos + 1
            strings[name:lower()] = value()
          end
        end
        pos = (text:find('[})]', pos) or length) + 1
      else
        skip_space()
        local key = text:match('^[^%s,{}()]+', pos)
        if key then
          pos = pos + #key
          local entry = { id = key, type = kind, line = entry_line }
          while true do
            skip_space()
            local c = text:sub(pos, pos)
            if c == ',' then
              pos = pos + 1
            elseif c == '}' or c == ')' or c == '' then
              pos = pos + 1
              break
            else
              local name = text:match('^[%w_%-%.:]+', pos)
              if not name then
                pos = pos + 1
              else
                pos = pos + #name
                skip_space()
                if text:sub(pos, pos) == '=' then
                  pos = pos + 1
                  entry[name:lower()] = value()
                end
              end
            end
          end
          if not entries[key] then
            table.insert(order, key)
          end
          entries[key] = entry
        end
      end
    end
  end
  return entries, order
end

local cache = {} -- path -> { mtime, entries, order }

---@param path string
---@return table<string, table>? entries, string[]? keys
function M.read(path)
  local stat = vim.uv.fs_stat(path)
  if not stat then
    return nil, nil
  end
  local kept = cache[path]
  if kept and kept.mtime == stat.mtime.sec and kept.nsec == stat.mtime.nsec and kept.size == stat.size then
    return kept.entries, kept.order
  end
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then
    return nil, nil
  end
  local entries, order = M.parse(table.concat(lines, '\n'))
  for _, entry in pairs(entries) do
    entry.file = path
  end
  cache[path] = { mtime = stat.mtime.sec, nsec = stat.mtime.nsec, size = stat.size, entries = entries, order = order }
  return entries, order
end

return M
