-- The outline of an org file, read from its lines: which lines are headings,
-- where a subtree ends, what an inline task covers, and how a heading
-- changes level.
--
-- This is the one definition of those things. Code that walks or rewrites
-- the outline as a whole (sorting, pasting, numbering, folding, sparse
-- trees) works on lists of lines through this module. Code that edits one
-- entry goes through OrgHeadline, which answers the same questions from the
-- treesitter tree and uses this module where the two could disagree (inline
-- tasks).
local M = {}

M.config = {
  -- Headings with at least this many stars are inline tasks: part of the text
  -- of the entry they are in, not of the outline. false: ordinary headings.
  inline_min_level = 15,
  -- Column tags are aligned to when a heading changes level (as org_tags_column).
  tags_column = -77,
}

--- Number of stars of a heading line (inline tasks included), or nil.
---@param line string
---@return integer | nil
function M.stars(line)
  local stars = line:match('^(%*+) ')
  return stars and #stars or nil
end

---@param line string
---@return boolean
function M.is_inline(line)
  local n = M.stars(line)
  return n ~= nil and M.config.inline_min_level ~= false and n >= M.config.inline_min_level
end

--- Outline level of a heading line; nil for other lines and for inline tasks.
---@param line string
---@return integer | nil
function M.level(line)
  local n = M.stars(line)
  if n and not M.is_inline(line) then
    return n
  end
  return nil
end

---@param buf? integer
---@return string[]
function M.buf_lines(buf)
  return vim.api.nvim_buf_get_lines(buf or 0, 0, -1, false)
end

--- The heading on line I or the nearest one above it.
---@return integer | nil lnum, integer | nil level
function M.heading_above(lines, i)
  for j = math.min(i, #lines), 1, -1 do
    local level = M.level(lines[j])
    if level then
      return j, level
    end
  end
  return nil, nil
end

--- The first heading after line I.
---@return integer | nil lnum, integer | nil level
function M.next_heading(lines, i)
  for j = i + 1, #lines do
    local level = M.level(lines[j])
    if level then
      return j, level
    end
  end
  return nil, nil
end

--- Last line of the subtree of the heading on line I, trailing blank lines
--- included (the line before the next heading that is not deeper).
---@return integer
function M.subtree_end(lines, i)
  local level = assert(M.level(lines[i]), 'not a heading')
  for j = i + 1, #lines do
    local other = M.level(lines[j])
    if other and other <= level then
      return j - 1
    end
  end
  return #lines
end

--- Last line of the subtree that is not blank.
---@return integer
function M.subtree_text_end(lines, i)
  local last = M.subtree_end(lines, i)
  while last > i and not lines[last]:find('%S') do
    last = last - 1
  end
  return last
end

--- Lines of the direct children of the heading on line I (of every
--- top-level heading when I is nil).
---@return integer[]
function M.children(lines, i)
  local first, last, min = 1, #lines, nil
  if i then
    first, last = i + 1, M.subtree_end(lines, i)
  end
  local out = {}
  local j = first
  while j <= last do
    local level = M.level(lines[j])
    if level then
      -- The first heading sets the level of the children; a shallower one
      -- found later is a child as well.
      if not min or level <= min then
        min = level
        table.insert(out, j)
      end
    end
    j = j + 1
  end
  return out
end

---@param line string
---@return boolean
function M.is_inline_end(line)
  return M.is_inline(line) and line:match('^%*+ +END%s*$') ~= nil
end

--- The inline task line I belongs to.
---@return integer | nil first, integer | nil last
function M.inline_task_at(lines, i)
  for j = i, 1, -1 do
    local line = lines[j]
    if M.level(line) then
      return nil, nil
    end
    if M.is_inline(line) then
      if M.is_inline_end(line) then
        if j ~= i then
          return nil, nil
        end
        -- On the END line: the task starts at the inline heading above.
        for k = j - 1, 1, -1 do
          if M.level(lines[k]) or M.is_inline_end(lines[k]) then
            return nil, nil
          end
          if M.is_inline(lines[k]) then
            return k, j
          end
        end
        return nil, nil
      end
      -- An opening line: the task runs to its END, if there is one before
      -- the next heading of any kind.
      for k = j + 1, #lines do
        if M.stars(lines[k]) then
          if M.is_inline_end(lines[k]) then
            return (k >= i) and j or nil, (k >= i) and k or nil
          end
          break
        end
      end
      if j == i then
        return j, j
      end
      return nil, nil
    end
  end
  return nil, nil
end

--- For every line: 'task' inside an inline task (its END line included),
--- 'after' for the text of the entry that follows one, nil otherwise.
---@return table<integer, 'open' | 'task' | 'end' | 'lone' | 'after'>
function M.inline_regions(lines)
  local out = {}
  local i = 1
  local after = false
  while i <= #lines do
    local line = lines[i]
    if M.level(line) then
      after = false
    elseif M.is_inline(line) then
      local last
      if not M.is_inline_end(line) then
        for k = i + 1, #lines do
          if M.stars(lines[k]) then
            if M.is_inline_end(lines[k]) then
              last = k
            end
            break
          end
        end
      end
      if last then
        out[i] = 'open'
        for k = i + 1, last - 1 do
          out[k] = 'task'
        end
        out[last] = 'end'
        i = last
      else
        out[i] = 'lone'
      end
      after = true
    elseif after then
      out[i] = 'after'
    end
    i = i + 1
  end
  return out
end

--- The property drawer of the entry on line I (below its planning line, if
--- any). Names are upper-cased.
---@param lines string[]
---@param i integer line of the heading
---@return table<string, string> properties, integer | nil first, integer | nil last lines of the drawer
function M.properties(lines, i)
  local j = i + 1
  if lines[j] and M.planning(lines[j]) then
    j = j + 1
  end
  local out = {}
  if not (lines[j] and lines[j]:upper():match('^%s*:PROPERTIES:%s*$')) then
    return out, nil, nil
  end
  for k = j + 1, #lines do
    local key, value = lines[k]:match('^%s*:([^:%s]+):%s*(.-)%s*$')
    if not key then
      return {}, nil, nil
    end
    if key:upper() == 'END' then
      return out, j, k
    end
    out[key:upper()] = value
  end
  return {}, nil, nil
end

--- The planning dates on LINE (the line after a heading): the text between
--- the brackets of each, by keyword.
---@param line string
---@return table<string, { text: string, col: integer, end_col: integer }> | nil nil when LINE is not a planning line
function M.planning(line)
  local out
  for _, name in ipairs({ 'SCHEDULED', 'DEADLINE', 'CLOSED' }) do
    local from, to, text = line:find(name .. ': *[<%[]([^>%]]+)[>%]]')
    if from then
      out = out or {}
      out[name] = { text = text, col = from - 1, end_col = to }
    end
  end
  if out and line:match('^%s*%u+:') then
    return out
  end
  return nil
end

local tag_pattern = '^(.-)[ \t]+(:[%w_@#%%:\128-\255]+:)[ \t]*$'

--- Put the tags of a heading line at the tags column (Emacs: org-align-tags).
---@param line string
---@return string
function M.align_tags(line)
  local title, tags = line:match(tag_pattern)
  if not title then
    return line
  end
  local column = M.config.tags_column
  if column < 0 then
    column = -column - vim.api.nvim_strwidth(tags)
  end
  local width = vim.api.nvim_strwidth(title)
  return title .. (' '):rep(math.max(column - width, 1)) .. tags
end

--- Change the number of stars of a heading line by DELTA and realign its tags.
---@return string
function M.shift_heading(line, delta)
  local stars, rest = line:match('^(%*+)( .*)$')
  local level = math.max(#stars + delta, 1)
  return M.align_tags(('*'):rep(level) .. rest)
end

--- Shift every heading in LINES by DELTA levels. Inline tasks are left alone.
--- With opts.indent the text below the headings moves by the same amount
--- (org_adapt_indentation).
---@param lines string[]
---@param delta integer
---@param opts? { indent?: boolean }
---@return string[]
function M.shift(lines, delta, opts)
  local out = {}
  for i, line in ipairs(lines) do
    if M.level(line) then
      out[i] = M.shift_heading(line, delta)
    elseif opts and opts.indent and line:find('%S') and not M.is_inline(line) then
      if delta > 0 then
        out[i] = (' '):rep(delta) .. line
      else
        out[i] = line:gsub('^' .. (' ?'):rep(-delta), '', 1)
      end
    else
      out[i] = line
    end
  end
  return out
end

--- Title of a heading line without stars, TODO keyword, priority and tags.
---@param line string
---@param keywords? table<string, any> set of TODO keywords
---@return string title, string | nil todo, string | nil priority, string | nil tags
function M.parts(line, keywords)
  local rest = line:gsub('^%*+ +', '', 1)
  local tags
  local before, found = (' ' .. rest):match(tag_pattern)
  if before then
    rest, tags = before:sub(2), found
  end
  local todo
  local word, after = rest:match('^(%S+)%s*(.*)$')
  if word and keywords and keywords[word] then
    todo, rest = word, after
  end
  local priority
  local p, after_priority = rest:match('^%[#(%w)%]%s*(.*)$')
  if p then
    priority, rest = p, after_priority
  end
  return vim.trim(rest), todo, priority, tags
end

return M
