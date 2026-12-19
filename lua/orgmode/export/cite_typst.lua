-- Citations in a Typst export. Typst reads BibTeX files and formats
-- citations and the bibliography itself (it ships the common CSL styles),
-- so a citation becomes `#cite(<key>)` and `#+PRINT_BIBLIOGRAPHY:` becomes
-- `#bibliography(...)`. `#+CITE_EXPORT: basic` keeps the text of the basic
-- processor instead.
local M = {}

local function snippet(value)
  return { type = 'export_snippet', backend = 'typst', value = value }
end

local function str(text)
  return '"' .. text:gsub('\\', '\\\\'):gsub('"', '\\"') .. '"'
end

-- the `form` of a style of org
local forms = {
  t = 'prose',
  text = 'prose',
  a = 'author',
  author = 'author',
  na = 'year',
  noauthor = 'year',
  n = 'none',
  nocite = 'none',
}

---@param state table see cite.lua
---@param citation OrgCitation
---@param inline fun(text: string): table[] reads a prefix or suffix
---@return table[] nodes
function M.citation(state, citation, inline)
  local out = {}
  local function text(value)
    for _, node in ipairs(inline(value)) do
      table.insert(out, node)
    end
  end
  local style = citation.style
  if not style and state.citation_style then
    style = state.citation_style:match('^([^/]*)')
  end
  local form = forms[style or '']
  if vim.trim(citation.prefix) ~= '' then
    text(vim.trim(citation.prefix) .. ' ')
  end
  for index, reference in ipairs(citation.references) do
    if index > 1 and (vim.trim(reference.prefix) ~= '' or form == 'prose' or form == 'author' or form == 'year') then
      table.insert(out, snippet(form and ', ' or ' '))
    end
    if vim.trim(reference.prefix) ~= '' then
      text(vim.trim(reference.prefix) .. ' ')
    end
    if not state.entries[reference.key] then
      -- Typst stops at a key it does not know
      state.unknown = state.unknown or {}
      table.insert(state.unknown, reference.key)
      table.insert(out, snippet(('\\@%s'):format((reference.key:gsub('[\\%*_`%$#@<%[%]~]', '\\%0')))))
    else
      local key = reference.key
      local label = key:match('^[%w_][%w_%-%.:]*$') and not key:match('[%.:]$') and ('<' .. key .. '>') or ('label(' .. str(key) .. ')')
      local head = '#cite(' .. label
      if form == 'none' then
        head = head .. ', form: none'
      elseif form then
        head = head .. ', form: ' .. str(form)
      end
      local suffix = vim.trim(reference.suffix)
      if suffix ~= '' and form ~= 'none' then
        table.insert(out, snippet(head .. ', supplement: ['))
        text(suffix)
        table.insert(out, snippet('])'))
      else
        table.insert(out, snippet(head .. ')'))
      end
    end
  end
  if vim.trim(citation.suffix) ~= '' then
    text(' ' .. vim.trim(citation.suffix))
  end
  return out
end

---What `#+PRINT_BIBLIOGRAPHY:` becomes.
---@param state table
---@param value string what follows the keyword: `:title Text`, `:full t`
---@param info? table the export, told when a file lies outside the document's directory
---@return string typst
function M.bibliography(state, value, info)
  state.typst_printed = true
  local files = {}
  for _, file in ipairs(state.files) do
    if file:match('^~') then
      file = vim.fn.expand(file)
    end
    if info and (file:match('^/') or file:match('^%.%./')) then
      info.typst_root = true
    end
    table.insert(files, str(file))
  end
  local args = { #files == 1 and files[1] or ('(' .. table.concat(files, ', ') .. ')') }
  local title = value:match(':title%s+"([^"]*)"') or value:match(':title%s+(%S+)')
  if title == 'none' or title == 'nil' then
    table.insert(args, 'title: none')
  elseif title then
    table.insert(args, ('title: [%s]'):format(title))
  end
  local style = value:match(':style%s+(%S+)') or state.bibliography_style
  if style then
    table.insert(args, 'style: ' .. str(style))
  end
  if value:match(':full%s+t') then
    table.insert(args, 'full: true')
  end
  return '#bibliography(' .. table.concat(args, ', ') .. ')'
end

return M
