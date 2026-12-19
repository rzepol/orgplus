-- Entry text mode (Emacs: org-agenda-entry-text-mode, E): the first lines
-- of the text of an entry, shown below its line in the agenda.
local M = {}

---The first lines of the text of an entry: without its planning line and
---drawers, without the text of entries below it, the common indentation
---taken off.
---@param lines string[] the entry, its heading first
---@param max integer
---@return string[]
function M.of_lines(lines, max)
  local text = {}
  local index = 2
  -- the planning line
  if lines[index] and lines[index]:match('^%s*[A-Z]+:%s*[<%[]') and lines[index]:match('^%s*(%u+):') and ({ SCHEDULED = true, DEADLINE = true, CLOSED = true })[lines[index]:match('^%s*(%u+):')] then
    index = index + 1
  end
  local in_drawer = false
  while index <= #lines do
    local line = lines[index]
    if line:match('^%*+ ') then
      break
    end
    if in_drawer then
      if line:match('^%s*:[Ee][Nn][Dd]:%s*$') then
        in_drawer = false
      end
    elseif line:match('^%s*:[%w_-]+:%s*$') then
      in_drawer = true
    elseif #text > 0 or line:find('%S') then
      table.insert(text, line)
    end
    index = index + 1
  end
  -- the indentation common to the whole text goes, then the lines are cut
  local indent
  for _, line in ipairs(text) do
    if line:find('%S') then
      local own = #line:match('^%s*')
      indent = indent and math.min(indent, own) or own
    end
  end
  text = vim.list_slice(text, 1, max)
  while #text > 0 and not text[#text]:find('%S') do
    table.remove(text)
  end
  for i, line in ipairs(text) do
    text[i] = line:sub((indent or 0) + 1)
  end
  return text
end

---@param headline OrgHeadline
---@param max? integer
---@return string[]
function M.of(headline, max)
  return M.of_lines(headline:get_lines(), max or 5)
end

return M
