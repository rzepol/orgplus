local Ox = require('orgmode.export.ox')
local M = {
  name = 'org',
  separator = '\n\n',
  break_line = '\\\\\n',
  markup = {
    bold = { '*' },
    italic = { '/' },
    underline = { '_' },
    strike_through = { '+' },
    code = { '~' },
    verbatim = { '=' },
    superscript = { '^{', '}' },
    subscript = { '_{', '}' },
  },
}
function M.escape(text)
  return text
end
function M.paragraph(text)
  return text
end
function M.link(node, text)
  return '[[' .. node.raw .. (node.children and '][' .. text or '') .. ']]'
end
function M.target(node)
  return '<<' .. node.value .. '>>'
end
function M.note(entry)
  return '[fn:' .. (entry.label or entry.n) .. ']'
end
function M.heading(node, text)
  return ('*'):rep(node.rel_level) .. ' ' .. text
end
function M.code(text, node)
  local name = node.type == 'src_block' and 'src' or 'example'
  local lang = node.lang and ' ' .. node.lang or ''
  local args = node.parameters and node.parameters ~= '' and ' ' .. node.parameters or ''
  text = ('\n' .. text):gsub('\n([ \t]*)(,*)([%*#])', '\n%1,%2%3'):sub(2)
  return '#+begin_' .. name .. lang .. args .. '\n' .. text .. '\n#+end_' .. name
end
function M.block(text, node)
  if node.type == 'drawer' then
    return ':' .. node.name .. ':\n' .. text .. '\n:END:'
  end
  local name = node.kind or node.type:gsub('_block$', '')
  return '#+begin_' .. name .. '\n' .. text .. '\n#+end_' .. name
end
function M.item(label, box, body, item)
  local prefix = item.bullet .. ' '
  return prefix .. box .. (label and label .. ' :: ' or '') .. body:gsub('\n', '\n' .. (' '):rep(#prefix))
end
function M.list(items)
  return table.concat(items, '\n')
end
function M.table(node, inline)
  local layout = Ox.table_layout(node)
  local out = {}
  for _, row in ipairs(layout.rows) do
    local cells = {}
    for c = 1, layout.columns do
      cells[c] = row.rule and '---' or ' ' .. inline(row.objects[c]) .. ' '
    end
    table.insert(out, '|' .. table.concat(cells, row.rule and '+' or '|') .. '|')
  end
  return table.concat(out, '\n')
end
function M.document(body, title, info, opts)
  local out = {}
  if not opts.body_only then
    if title ~= '' then
      table.insert(out, '#+TITLE: ' .. title)
    end
    if info.options.author and info.author then
      table.insert(out, '#+AUTHOR: ' .. info.author)
    end
    if info.options.date and info.date then
      table.insert(out, '#+DATE: ' .. info.date)
    end
    if #out > 0 then
      table.insert(out, '')
    end
  end
  table.insert(out, body)
  for _, note in ipairs(info.footnotes) do
    table.insert(out, '\n' .. M.note(note) .. ' ' .. note.body)
  end
  return table.concat(out, '\n') .. '\n'
end
function M.export(lines, opts)
  return require('orgmode.export.render').export(M, lines, opts)
end
return M
