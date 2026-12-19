-- Citations in export, as Emacs's `basic` processor writes them.
--
-- A citation becomes text: "(Author, Year)" and the variants of the styles
-- author (a), noauthor (na), nocite (n), text (t), note (ft), numeric (nb)
-- with bare and caps. `#+PRINT_BIBLIOGRAPHY:` becomes one paragraph per
-- cited entry, sorted by author. `#+CITE_EXPORT: basic BIBSTYLE CITESTYLE`
-- sets the default styles.
local Cite = require('orgmode.org.cite')

local M = {}

local function text(value)
  return { type = 'text', value = value }
end

---What is known about the citations of a document before it is read.
---@param lines string[]
---@param opts { filename?: string, backend?: string }
---@return table? state nil when the document cites nothing
function M.state(lines, opts)
  local cited = Cite.cited_keys(lines)
  if #cited == 0 then
    return nil
  end
  local dir = opts.filename and vim.fn.fnamemodify(opts.filename, ':p:h') or vim.fn.getcwd()
  local paths = Cite.files(lines, dir)
  local entries = Cite.entries(paths)
  local state = { backend = opts.backend, entries = entries, cited = cited, years = {} }
  -- the files as they are written, for LaTeX to find
  state.files = {}
  for _, line in ipairs(lines) do
    local value = line:match('^#%+[Cc][Ii][Tt][Ee]_[Ee][Xx][Pp][Oo][Rr][Tt]:%s*(.-)%s*$')
    if value then
      local words = vim.split(value, '%s+', { trimempty = true })
      state.processor = words[1]
      state.bibliography_style = words[2]
      state.citation_style = words[3]
    end
    local file = line:match('^#%+[Bb][Ii][Bb][Ll][Ii][Oo][Gg][Rr][Aa][Pp][Hh][Yy]:%s*(.-)%s*$')
    if file and file ~= '' then
      file = file:gsub('^"(.*)"$', '%1')
      if not vim.tbl_contains(state.files, file) then
        table.insert(state.files, file)
      end
    end
  end
  do
    local ok, config = pcall(require, 'orgmode.config')
    local files = ok and config.org_cite_global_bibliography or {}
    if type(files) == 'string' then
      files = { files }
    end
    for _, file in ipairs(files) do
      if not vim.tbl_contains(state.files, file) then
        table.insert(state.files, file)
      end
    end
  end
  if state.processor == 'csl' then
    state.csl = { paths = paths, dir = dir }
    return state
  end
  -- Typst formats citations itself, unless the basic processor is asked for
  local json = vim.iter(paths):any(function(path)
    return path:lower():match('%.json$')
  end)
  if opts.backend == 'typst' and state.processor ~= 'basic' and not json then
    state.typst = true
    -- only a style named for Typst or CSL is one Typst knows
    if state.processor ~= 'typst' and state.processor ~= 'csl' then
      state.bibliography_style, state.citation_style = nil, nil
    end
  end
  -- natbib and biblatex leave the citations to LaTeX
  if opts.backend == 'latex' and (state.processor == 'natbib' or state.processor == 'biblatex') then
    state.latex = state.processor
  end
  -- years get their disambiguating letters in the order of citing
  for _, key in ipairs(cited) do
    M.year(state, key)
  end
  local sorted = vim.deepcopy(cited)
  local index = {}
  for i, key in ipairs(sorted) do
    index[key] = i
  end
  local function author_of(key)
    local entry = entries[key]
    -- the author field alone, as in Emacs; an entry without one sorts as "nil"
    return tostring(entry and entry.author or 'nil'):lower()
  end
  table.sort(sorted, function(a, b)
    local x, y = author_of(a), author_of(b)
    if x ~= y then
      return x < y
    end
    return index[a] < index[b]
  end)
  state.sorted = sorted
  state.number = {}
  for i, key in ipairs(sorted) do
    state.number[key] = i
  end
  return state
end

local function author(state, key)
  local entry = state.entries[key]
  return entry and (entry.author or entry.editor) or nil
end

---The year of KEY, with a letter when another entry cited has the same
---author and year.
---@param no_suffix? boolean
function M.year(state, key, no_suffix)
  local entry = state.entries[key]
  if not entry then
    return nil
  end
  local year = entry.year or (entry.date or ''):match('^(%d%d%d%d)%D') or (entry.date or ''):match('^(%d%d%d%d)$')
  local cache_key = tostring(author(state, key)) .. '\0' .. tostring(year)
  local known = state.years[cache_key]
  if not known then
    state.years[cache_key] = { { key = key, suffix = '' } }
    return year
  end
  local suffix
  for _, item in ipairs(known) do
    if item.key == key then
      suffix = item.suffix
    end
  end
  if not suffix then
    -- a, b, ... z, aa, ab ...
    local n = #known - 1
    local letters = {}
    repeat
      table.insert(letters, 1, string.char(97 + n % 26))
      n = math.floor(n / 26) - 1
    until n < 0
    suffix = table.concat(letters)
    table.insert(known, { key = key, suffix = suffix })
  end
  if not year then
    return nil
  end
  return no_suffix and year or (year .. suffix)
end

--- A field of the bibliography as nodes: as written for LaTeX, without its
--- braces elsewhere.
local function field(state, value)
  if value == nil then
    return {}
  end
  if state.backend == 'latex' then
    return { { type = 'export_snippet', backend = 'latex', value = value } }
  end
  -- as Emacs: LaTeX commands and entities are kept, the other braces go
  local entities = require('orgmode.export.entities')
  local out = {}
  local init = 1
  local function plain(part)
    part = part:gsub('[{}]', '')
    if part ~= '' then
      table.insert(out, text(part))
    end
  end
  while true do
    local s, e, name = value:find('\\(%a+)', init)
    if not s then
      break
    end
    plain(value:sub(init, s - 1))
    if entities[name] then
      table.insert(out, { type = 'entity', name = name })
    else
      table.insert(out, { type = 'latex_fragment', value = value:sub(s, e) })
    end
    init = e + 1
  end
  plain(value:sub(init))
  return out
end

--- As Emacs's `capitalize`: every word starts with a capital and goes on
--- in small letters.
local function capitalize(value)
  return (value:gsub('(%a)([%w]*)', function(first, rest)
    return first:upper() .. rest:lower()
  end))
end

--- A field that stands directly in a bibliography entry: Emacs leaves it
--- as written (only what is inside the emphasised title is cleaned).
local function outer(state, value)
  if value == nil then
    return {}
  end
  if state.backend == 'latex' then
    return { { type = 'export_snippet', backend = 'latex', value = value } }
  end
  return { text(value) }
end

local function has(variant, kind)
  local sets = {
    bare = { bare = true, ['bare-caps'] = true, b = true, bc = true },
    caps = { caps = true, ['bare-caps'] = true, c = true, bc = true },
  }
  return variant ~= nil and sets[kind][variant] == true
end

---The nodes a citation becomes.
---@param state table
---@param citation OrgCitation
---@param inline fun(text: string): table[] reads a prefix or suffix
---@return table[]
function M.citation(state, citation, inline)
  if state.csl then return { { type = 'csl_citation', citation = citation } } end
  if state.latex then
    return require('orgmode.export.cite_latex').citation(state, citation, inline)
  end
  if state.typst then
    return require('orgmode.export.cite_typst').citation(state, citation, inline)
  end
  local style, variant = citation.style, citation.variant
  if not style and state.citation_style then
    style, variant = state.citation_style:match('^([^/]*)/?(.*)$')
    variant = variant ~= '' and variant or nil
    style = style ~= '' and style or nil
  end
  local out = {}
  local function add(nodes)
    if type(nodes) == 'string' then
      if nodes ~= '' then
        table.insert(out, text(nodes))
      end
      return
    end
    for _, node in ipairs(nodes or {}) do
      table.insert(out, node)
    end
  end
  local function affix(value)
    return value ~= '' and inline(value) or {}
  end

  if style == 'nocite' or style == 'n' then
    return out
  end

  if style == 'numeric' or style == 'nb' then
    local numbers = {}
    for _, ref in ipairs(citation.references) do
      table.insert(numbers, state.number[ref.key] or 0)
    end
    table.sort(numbers)
    local parts = { tostring(numbers[1]) }
    local last = numbers[1]
    for i = 2, #numbers do
      local current, following = numbers[i], numbers[i + 1]
      if following and current == last + 1 and current == following - 1 then
        if parts[#parts] ~= '-' then
          table.insert(parts, '-')
        end
      elseif parts[#parts] == '-' then
        table.insert(parts, tostring(current))
      else
        table.insert(parts, (', %d'):format(current))
      end
      last = current
    end
    -- with several references only the outer prefix and suffix are used
    local prefix, suffix = citation.prefix, citation.suffix
    if #citation.references == 1 then
      prefix = prefix ~= '' and prefix or citation.references[1].prefix
      suffix = suffix ~= '' and suffix or citation.references[1].suffix
    end
    add('(')
    add(affix(prefix))
    add(table.concat(parts))
    add(affix(suffix))
    add(')')
    return out
  end

  local kind = 'default'
  if style == 'author' or style == 'a' then
    kind = 'author'
  elseif style == 'noauthor' or style == 'na' then
    kind = 'noauthor'
  elseif style == 'text' or style == 't' or style == 'note' or style == 'ft' then
    kind = 'text'
  end
  local bare = has(variant, 'bare')
  local caps = has(variant, 'caps') or (kind == 'author' and (variant == 'caps' or variant == 'c'))
  local parens = (kind == 'default' or kind == 'noauthor') and not bare

  if parens then
    add('(')
  end
  add(affix(citation.prefix))
  for i, ref in ipairs(citation.references) do
    if i > 1 then
      add(', ')
    end
    local name = author(state, ref.key)
    local year = M.year(state, ref.key) or '????'
    local name_nodes = name and field(state, caps and capitalize(name) or name) or { text('??') }
    add(affix(ref.prefix))
    if kind == 'author' then
      add(name_nodes)
    elseif kind == 'noauthor' then
      add(year)
    elseif kind == 'text' then
      add(name_nodes)
      add(bare and ' ' or ' (')
      add(year)
      if not bare then
        add(')')
      end
    else
      add(name_nodes)
      add(', ')
      add(year)
    end
    add(affix(ref.suffix))
  end
  add(affix(citation.suffix))
  if parens then
    add(')')
  end
  return out
end

--- "Family, Given and Other Name" -> "Family, Other Name"
local function shorten(names)
  local out = {}
  for _, name in ipairs(vim.split(names, ' and ', { plain = true })) do
    table.insert(out, (name:match('^(.-), ') or name))
  end
  return table.concat(out, ', ')
end

---The bibliography: one list of nodes per cited entry, sorted by author.
---@param state table
---@param style? string of the keyword, else of `#+CITE_EXPORT:`
---@return table[][]
function M.bibliography(state, style)
  if state.csl then return {} end
  style = style or state.bibliography_style
  local out = {}
  for _, key in ipairs(state.sorted) do
    local entry = state.entries[key]
    if entry then
      local nodes = {}
      local function add(value)
        if type(value) == 'string' then
          table.insert(nodes, text(value))
        else
          vim.list_extend(nodes, value)
        end
      end
      if state.backend == 'latex' then
        add({ { type = 'export_snippet', backend = 'latex', value = '\\noindent\n' } })
      end
      local name = entry.author or entry.editor
      local from = entry.publisher or entry.journal or entry.institution or entry.school
      if style == 'plain' then
        add(outer(state, name and shorten(name) or nil))
        add('. ')
        add(outer(state, entry.title))
        if from then
          add(', ')
          add(outer(state, from))
        end
        add(', ')
        add(M.year(state, key, true) or '')
        add('.')
      elseif style == 'numeric' then
        add(('[%d] '):format(state.number[key]))
        add(outer(state, name))
        add(', ')
        add({ { type = 'italic', children = field(state, entry.title) } })
        if from then
          add(', ')
          add(outer(state, from))
        end
        add(', ')
        add(M.year(state, key, true) or '')
        add('.')
      else
        add(outer(state, name))
        add(' (')
        add(M.year(state, key) or '')
        add('). ')
        add({ { type = 'italic', children = field(state, entry.title) } })
        if from then
          add(', ')
          add(outer(state, from))
        end
        add('.')
      end
      if state.backend ~= 'latex' then
        -- an entry without an author starts with a blank, which is dropped
        while nodes[1] and nodes[1].type == 'text' do
          nodes[1].value = nodes[1].value:gsub('^%s+', '')
          if nodes[1].value ~= '' then
            break
          end
          table.remove(nodes, 1)
        end
      end
      table.insert(out, nodes)
    end
  end
  return out
end

return M
