-- roff with the man macro package. Never let prose start a request.
local M = {
  name = 'man',
  break_line = '\n.br\n',
  markup = {
    bold = { '\\fB', '\\fP' },
    italic = { '\\fI', '\\fP' },
    underline = { '\\fI', '\\fP' },
    code = { '\\fB', '\\fP' },
    verbatim = { '\\fB', '\\fP' },
  },
}
function M.escape(text)
  local safe = text:gsub('\\', '\\e'):gsub('%-', '\\-')
  return (('\n' .. safe):gsub("\n([.'])", '\n\\&%1'):sub(2))
end
local function argument(text)
  return '"' .. text:gsub('"', '\\(dq'):gsub('[\r\n]', ' ') .. '"'
end
function M.heading(node, title)
  return (node.rel_level == 1 and '.SH ' or '.SS ') .. argument(title)
end
function M.paragraph(text, in_item)
  return (in_item and '' or '.PP\n') .. text
end
function M.link(node, text)
  if node.children and node.kind:match('^https?') then
    return text .. ' <' .. M.escape(node.raw) .. '>'
  end
  return text
end
function M.note(entry)
  return '[' .. entry.n .. ']'
end
function M.code(text)
  return '.nf\n' .. M.escape(text) .. '\n.fi'
end
function M.item(label, box, text, _, index, kind)
  if label then
    return '.TP\n\\fB' .. label .. '\\fP\n' .. box .. text
  end
  return '.IP ' .. (kind == 'ordered' and index .. '.' or '\\(bu') .. ' 4\n' .. box .. text
end
function M.list(items)
  return '.RS\n' .. table.concat(items, '\n') .. '\n.RE'
end
function M.table(node, inline)
  local lines = {}
  for _, row in ipairs(node.rows) do
    if not row.rule then
      table.insert(lines, table.concat(vim.tbl_map(inline, row.objects), '\t'))
    end
  end
  return '.nf\n' .. table.concat(lines, '\n') .. '\n.fi'
end
function M.document(body, title, info, opts)
  local keys = info.keywords
  if not opts.body_only then
    -- Uppercase the plain name before escaping, leaving roff commands intact.
    local name = title ~= '' and require('orgmode.export.parse').plain(info.title)
      or vim.fn.fnamemodify(info.filename or 'manual', ':t:r')
    body = '.TH '
      .. argument(M.escape(name:upper()))
      .. ' '
      .. argument(M.escape(keys.MAN_SECTION or '1'))
      .. ' '
      .. argument(M.escape(info.options.date and info.date or ''))
      .. '\n'
      .. (keys.MAN_HEADER and keys.MAN_HEADER .. '\n' or '')
      .. body
  end
  if #info.footnotes > 0 then
    body = body .. '\n.SH NOTES'
    for _, entry in ipairs(info.footnotes) do
      body = body .. '\n.IP ' .. M.note(entry) .. ' 4\n' .. entry.body
    end
  end
  return body .. '\n'
end
function M.export(lines, opts)
  return require('orgmode.export.render').export(M, lines, opts)
end
return M
