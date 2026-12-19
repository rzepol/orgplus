-- Send only citation clusters and local bibliography paths to Pandoc.
-- It performs CSL disambiguation and sorting once for the pruned document.
local M = {}
local modes = { t = 'AuthorInText', text = 'AuthorInText', na = 'SuppressAuthor', noauthor = 'SuppressAuthor' }
local function words(text)
  local out = {}
  for word in text:gmatch('%S+') do
    if #out > 0 then
      table.insert(out, { t = 'Space' })
    end
    table.insert(out, { t = 'Str', c = word })
  end
  return out
end
local function paragraph(citation)
  local refs = {}
  for i, ref in ipairs(citation.references) do
    table.insert(refs, {
      citationId = ref.key,
      citationNoteNum = 0,
      citationHash = 0,
      citationMode = { t = modes[citation.style] or 'NormalCitation' },
      citationPrefix = words((i == 1 and citation.prefix .. ' ' or '') .. ref.prefix),
      citationSuffix = words(ref.suffix .. (i == #citation.references and ' ' .. citation.suffix or '')),
    })
  end
  return { t = 'Para', c = { { t = 'Cite', c = { refs, {} } } } }
end

-- Keep emphasis and links as Org export objects, so each writer escapes
-- the result for its own format. Never insert raw processor output.
local function objects(nodes)
  local out = {}
  for _, node in ipairs(nodes) do
    local kind, c = node.t, node.c
    if kind == 'Str' or kind == 'Space' or kind == 'SoftBreak' then
      table.insert(out, { type = 'text', value = c or ' ' })
    elseif kind == 'Strong' or kind == 'Emph' or kind == 'Superscript' or kind == 'Subscript' then
      table.insert(out, { type = ({ Strong = 'bold', Emph = 'italic' })[kind] or kind:lower(), children = objects(c) })
    elseif kind == 'Link' then
      table.insert(out, require('orgmode.export.parse').link(c[3][1], objects(c[2]), 'bracket'))
    elseif kind == 'Quoted' then
      table.insert(out, { type = 'text', value = '“' })
      vim.list_extend(out, objects(c[2]))
      table.insert(out, { type = 'text', value = '”' })
    elseif kind == 'Cite' or kind == 'Span' then
      vim.list_extend(out, objects(c[2]))
    elseif kind == 'Note' then
      table.insert(out, { type = 'footnote_reference', definition = objects(c) })
    elseif kind == 'Para' or kind == 'Plain' or kind == 'SmallCaps' or kind == 'Underline' then
      vim.list_extend(out, objects(c))
    elseif kind == 'Code' then
      table.insert(out, { type = 'code', value = c[2] })
    end
  end
  return out
end

local function convert(command, input)
  local result = vim.system(command, { stdin = input, text = true }):wait(30000)
  if result.code ~= 0 then
    error('CSL processing failed: ' .. (result.stderr or ''), 0)
  end
  return vim.json.decode(result.stdout)
end

local function process(state, blocks, language)
  if vim.fn.executable('pandoc') ~= 1 then
    error('CSL export requires Pandoc with --citeproc', 0)
  end
  local cmd = { 'pandoc', '--from=json', '--to=json', '--citeproc', '--metadata=lang:' .. language }
  for _, path in ipairs(state.csl.paths) do
    table.insert(cmd, '--bibliography=' .. path)
  end
  if state.bibliography_style then
    local path = vim.fs.normalize(state.bibliography_style)
    if not vim.startswith(path, '/') then
      path = vim.fs.joinpath(state.csl.dir, path)
    end
    if vim.fn.filereadable(path) ~= 1 then
      error('No local CSL style file: ' .. path, 0)
    end
    table.insert(cmd, '--csl=' .. path)
  end
  local input = convert({ 'pandoc', '-f', 'markdown', '-t', 'json' }, '')
  input.blocks = blocks
  return convert(cmd, vim.json.encode(input)).blocks
end

function M.process(doc, info)
  local blocks, changes = {}, {}
  -- Record positions during traversal, then replace from the end so that
  -- split clusters and multiple bibliography entries preserve their order.
  local function visit(list)
    for index, node in ipairs(list or {}) do
      if node.type == 'csl_citation' then
        table.insert(blocks, paragraph(node.citation))
        local style = node.citation.style
        table.insert(
          changes,
          { list = list, index = index, cluster = #blocks, hide = style == 'n' or style == 'nocite' }
        )
      elseif node.type == 'keyword' and node.key == 'print_bibliography' then
        table.insert(changes, { list = list, index = index })
      else
        visit(node.title)
        visit(node.section)
        visit(node.children)
        visit(node.caption)
        visit(node.definition)
        for _, item in ipairs(node.items or {}) do
          visit(item.tag)
          visit(item.children)
        end
        for _, row in ipairs(node.rows or {}) do
          for _, cell in ipairs(row.objects or {}) do
            visit(cell)
          end
        end
      end
    end
  end
  visit(info.title)
  visit(doc.section)
  visit(doc.children)
  for _, note in pairs(doc.footnotes) do
    visit(note.children)
  end
  local output = #blocks > 0 and process(info.cite, blocks, info.language) or {}
  local bib = {}
  for _, block in ipairs(output) do
    if block.t == 'Div' and block.c[1][1] == 'refs' then
      for _, entry in ipairs(block.c[2]) do
        if entry.t == 'Div' then
          table.insert(bib, { type = 'paragraph', children = objects(entry.c[2]), bibliography = true, post_blank = 1 })
        end
      end
    end
  end
  for i = #changes, 1, -1 do
    local change = changes[i]
    local replacement = bib
    if change.cluster then
      replacement = change.hide and {} or objects({ output[change.cluster] })
    end
    table.remove(change.list, change.index)
    for j = #replacement, 1, -1 do
      table.insert(change.list, change.index, replacement[j])
    end
  end
end
return M
