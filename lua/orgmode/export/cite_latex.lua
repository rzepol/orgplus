-- Citations left to LaTeX: the `natbib` and `biblatex` export processors
-- (Emacs: oc-natbib.el, oc-biblatex.el). A citation becomes a command such
-- as \citep{key}; `#+PRINT_BIBLIOGRAPHY:` the command that prints the list;
-- and the document loads the package.
local M = {}

local function raw(value)
  return { type = 'export_snippet', backend = 'latex', value = value }
end

---Style and variant of a citation; one without a style takes those of
---`#+CITE_EXPORT:`.
local function style_of(state, citation)
  local style, variant = citation.style, citation.variant
  if not style and state.citation_style then
    local default_style, default_variant = state.citation_style:match('^([^/]*)/?(.*)$')
    style = default_style ~= '' and default_style or nil
    variant = variant or (default_variant ~= '' and default_variant or nil)
  end
  return style, variant
end

local natbib = {
  author = { caps = '\\Citeauthor', full = '\\citeauthor*', [''] = '\\citeauthor' },
  noauthor = { bare = '\\citeyear', [''] = '\\citeyearpar' },
  nocite = { [''] = '\\nocite' },
  text = {
    bare = '\\citealt',
    caps = '\\Citet',
    full = '\\citet*',
    ['bare-caps'] = '\\Citealt',
    ['bare-full'] = '\\citealt*',
    ['caps-full'] = '\\Citet*',
    ['bare-caps-full'] = '\\Citealt*',
    [''] = '\\citet',
  },
  [''] = {
    bare = '\\citealp',
    caps = '\\Citep',
    full = '\\citep*',
    ['bare-caps'] = '\\Citealp',
    ['bare-full'] = '\\citealp*',
    ['caps-full'] = '\\Citep*',
    ['bare-caps-full'] = '\\Citealp*',
    [''] = '\\citep',
  },
}

local natbib_styles = { a = 'author', na = 'noauthor', n = 'nocite', t = 'text' }
local natbib_variants = { b = 'bare', c = 'caps', f = 'full', bc = 'bare-caps', bf = 'bare-full', cf = 'caps-full', bcf = 'bare-caps-full' }

-- style, variant, command, command for several keys with notes, no notes
local biblatex = {
  { 'author', 'caps', 'Citeauthor*' },
  { 'author', 'full', 'citeauthor' },
  { 'author', 'caps-full', 'Citeauthor' },
  { 'author', nil, 'citeauthor*' },
  { 'locators', 'bare', 'notecite' },
  { 'locators', 'caps', 'Pnotecite' },
  { 'locators', 'bare-caps', 'Notecite' },
  { 'locators', nil, 'pnotecite' },
  { 'noauthor', 'bare', 'cite*' },
  { 'noauthor', nil, 'autocite*' },
  { 'nocite', nil, 'nocite', nil, true },
  { 'text', 'caps', 'Textcite', 'Textcites' },
  { 'text', nil, 'textcite', 'textcites' },
  { nil, 'bare', 'cite', 'cites' },
  { nil, 'caps', 'Autocite', 'Autocites' },
  { nil, 'bare-caps', 'Cite', 'Cites' },
  { nil, nil, 'autocite', 'autocites' },
}

local biblatex_shortcuts = { a = 'author', b = 'bare', bc = 'bare-caps', c = 'caps', cf = 'caps-full', f = 'full', l = 'locators', n = 'nocite', na = 'noauthor', t = 'text' }

---The row of the table for a style and variant (Emacs:
---org-cite-biblatex-export-citation).
local function biblatex_row(name, variant)
  name = biblatex_shortcuts[name] or name
  variant = biblatex_shortcuts[variant] or variant
  local candidate, by_name
  for _, row in ipairs(biblatex) do
    if row[1] == name and row[2] == variant then
      return row
    elseif row[1] == nil and row[2] == nil then
      candidate = candidate or row
    elseif row[1] == name and name ~= nil and row[2] == nil then
      candidate = row
      by_name = true
    elseif row[1] == nil and row[2] == variant and variant ~= nil then
      if not by_name then
        candidate = row
      end
    end
  end
  return candidate
end

---@param state table see cite.lua
---@param citation OrgCitation
---@param inline fun(text: string): table[] reads a prefix or suffix
---@return table[] nodes
function M.citation(state, citation, inline)
  local out = {}
  local pending = ''
  local function add(value)
    pending = pending .. value
  end
  local function flush()
    if pending ~= '' then
      table.insert(out, raw(pending))
      pending = ''
    end
  end
  local function note(value)
    flush()
    for _, node in ipairs(inline(vim.trim(value))) do
      table.insert(out, node)
    end
  end
  ---`[prefix][suffix]`, with `open` and `shut` in place of the brackets
  local function affixes(prefix, suffix, open, shut)
    open, shut = open or '[', shut or ']'
    if prefix ~= '' then
      add(open)
      note(prefix)
      add(shut)
    end
    if suffix ~= '' then
      add(open)
      note(suffix)
      add(shut)
    elseif prefix ~= '' then
      add(open .. shut)
    end
  end
  local references = citation.references
  local keys = {}
  for _, reference in ipairs(references) do
    table.insert(keys, reference.key)
  end
  -- one key: its own notes; several: those of the whole citation
  local origin = #references == 1 and references[1] or citation
  local style, variant = style_of(state, citation)
  if state.latex == 'natbib' then
    local commands = natbib[natbib_styles[style] or style] or natbib['']
    add(commands[natbib_variants[variant] or variant or ''] or commands[''])
    affixes(origin.prefix, origin.suffix)
    add('{' .. table.concat(keys, ',') .. '}')
  else
    local row = biblatex_row(style, variant)
    local noted = false
    for _, reference in ipairs(references) do
      noted = noted or reference.prefix ~= '' or reference.suffix ~= ''
    end
    if row[4] and #references > 1 and noted then
      add('\\' .. row[4])
      affixes(citation.prefix, citation.suffix, '(', ')')
      for _, reference in ipairs(references) do
        affixes(reference.prefix, reference.suffix)
        add('{' .. reference.key .. '}')
      end
    else
      add('\\' .. row[3])
      if not row[5] then
        affixes(origin.prefix, origin.suffix)
      end
      add('{' .. table.concat(keys, ',') .. '}')
    end
  end
  flush()
  return out
end

---What `#+PRINT_BIBLIOGRAPHY:` becomes.
---@param state table
---@param value string what follows the keyword
---@return string latex
function M.bibliography(state, value)
  if state.latex == 'natbib' then
    local files = {}
    for _, file in ipairs(state.files) do
      table.insert(files, (file:gsub('%.[^./]*$', '')))
    end
    return ('\\bibliographystyle{%s}\n\\bibliography{%s}'):format(state.bibliography_style or 'unsrtnat', table.concat(files, ','))
  end
  -- `:key value` pairs; a value is one word or a quoted string, and each
  -- of its parts between commas is an option of its own
  local options = {}
  local text = value or ''
  local position = 1
  local key
  while position <= #text do
    local from, to = text:find('^%s+', position)
    if from then
      position = to + 1
    else
      local token
      if text:sub(position, position) == '"' then
        local close = text:find('"', position + 1, true) or (#text + 1)
        token = text:sub(position + 1, close - 1)
        position = close + 1
        if key then
          local parts = {}
          for _, part in ipairs(vim.split(token, ',', { plain = true, trimempty = true })) do
            table.insert(parts, key .. '=' .. part)
          end
          table.insert(options, table.concat(parts, ','))
          key = nil
        end
      else
        _, to = text:find('^%S+', position)
        token = text:sub(position, to)
        position = to + 1
        if token:match('^:.') then
          if key then
            table.insert(options, key)
          end
          key = token:sub(2)
        elseif key then
          local parts = {}
          for _, part in ipairs(vim.split(token, ',', { plain = true, trimempty = true })) do
            table.insert(parts, key .. '=' .. part)
          end
          table.insert(options, table.concat(parts, ','))
          key = nil
        end
      end
    end
  end
  return '\\printbibliography' .. (#options > 0 and ('[' .. table.concat(options, ',') .. ']') or '')
end

---The options of the biblatex package for a style of `#+CITE_EXPORT:`
---(Emacs: org-cite-biblatex--package-options).
local function package_options(initial, style)
  local options = {}
  for _, option in ipairs(vim.split((initial or ''):gsub('^%[', ''):gsub('%]$', ''), ',', { plain = true, trimempty = true })) do
    option = vim.trim(option)
    if option ~= '' and not (option:match('^bibstyle') or option:match('^citestyle') or option:match('^style')) then
      table.insert(options, option)
    end
  end
  if style then
    local bib, cite = style:match('^(.-)/(.*)$')
    if bib then
      table.insert(options, 'bibstyle=' .. bib)
      table.insert(options, 'citestyle=' .. cite)
    elseif style:match('^[^,=]+=[^,]+,[^=]+=[^,]+$') then
      table.insert(options, style)
    else
      table.insert(options, 'style=' .. style)
    end
  end
  return #options > 0 and ('[' .. table.concat(options, ',') .. ']') or ''
end

---Load the package in a finished document (Emacs: the export finalizers).
---@param text string the whole LaTeX document
---@param state? table
---@return string
function M.preamble(text, state)
  if not state or not state.latex then
    return text
  end
  local at = text:find('\\begin{document}', 1, true)
  if not at then
    return text
  end
  local head, rest = text:sub(1, at - 1), text:sub(at)
  if state.latex == 'natbib' then
    if head:find('\\usepackage{natbib}', 1, true) or head:find('\\usepackage%[[^\n]-%]{natbib}') then
      return text
    end
    return head .. '\\usepackage{natbib}\n' .. rest
  end
  local resources = {}
  for _, file in ipairs(state.files) do
    table.insert(resources, ('\\addbibresource%s{%s}'):format(file:match('^%a+://') and '[location=remote]' or '', file))
  end
  local lines = vim.split(head, '\n', { plain = true })
  local found
  for index = #lines, 1, -1 do
    if lines[index]:find('\\usepackage{biblatex}', 1, true) or lines[index]:find('\\usepackage%[.-%]{biblatex}') then
      found = index
      break
    end
  end
  if found then
    local before = lines[found]:match('\\usepackage(%[.-%]){biblatex}')
    local options = package_options(before, state.bibliography_style)
    lines[found] = lines[found]:gsub('\\usepackage%[.-%]{biblatex}', function()
      return '\\usepackage' .. options .. '{biblatex}'
    end, 1)
    if not before then
      lines[found] = lines[found]:gsub('\\usepackage{biblatex}', function()
        return '\\usepackage' .. options .. '{biblatex}'
      end, 1)
    end
    for offset, resource in ipairs(resources) do
      table.insert(lines, found + offset, resource)
    end
    return table.concat(lines, '\n') .. rest
  end
  return head .. '\\usepackage' .. package_options(nil, state.bibliography_style) .. '{biblatex}\n' .. table.concat(resources, '\n') .. '\n' .. rest
end

return M
