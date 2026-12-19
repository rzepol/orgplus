local M = {
  name = 'texinfo',
  separator = '\n\n',
  break_line = '@*\n',
  markup = {
    bold = { '@strong{', '}' },
    italic = { '@emph{', '}' },
    underline = { '@emph{', '}' },
    code = { '@code{', '}' },
    verbatim = { '@samp{', '}' },
    superscript = { '@sup{', '}' },
    subscript = { '@sub{', '}' },
  },
}
function M.escape(text)
  return (text:gsub('[@{}]', '@%0'))
end
local function arg(text)
  return (text:gsub(',', '@comma{}'))
end
function M.paragraph(text)
  return text
end
function M.link(node, text, info)
  if node.kind:match('^https?$') then
    return '@uref{' .. arg(M.escape(node.raw)) .. (node.children and ',' .. arg(text) or '') .. '}'
  end
  local to = info.resolve(node)
  if to and (to.type == 'headline' or to.type == 'target') then
    return '@ref{' .. arg(M.escape(info.ref(to))) .. ',,' .. arg(text) .. '}'
  end
  return text
end
function M.target(node, info)
  return '@anchor{' .. arg(M.escape(info.ref(node))) .. '}'
end
function M.note(entry)
  return '@footnote{' .. (entry.body or '') .. '}'
end
function M.code(text)
  return '@example\n' .. M.escape(text) .. '\n@end example'
end
function M.block(text, node)
  if node.type == 'quote_block' then
    return '@quotation\n' .. text .. '\n@end quotation'
  end
  return text
end
function M.item(label, box, text)
  return '@item' .. (label and ' ' .. label or '') .. '\n' .. box .. text
end
function M.list(items, kind)
  local name = ({ ordered = 'enumerate', descriptive = 'table @asis', unordered = 'itemize @bullet' })[kind]
  return '@' .. name .. '\n' .. table.concat(items, '\n') .. '\n@end ' .. name:match('^%w+')
end
function M.table(node)
  return table.concat(require('orgmode.export.table_texinfo').render(node), '\n')
end
function M.keyword(node)
  if node.key == 'index' then
    return '@cindex ' .. M.escape(node.value)
  end
end
function M.heading(node, title, info)
  local levels = node.numbers and { 'chapter', 'section', 'subsection', 'subsubsection' }
    or { 'unnumbered', 'unnumberedsec', 'unnumberedsubsec', 'unnumberedsubsubsec' }
  local level = levels[node.rel_level]
  if not level then
    return '@anchor{' .. arg(M.escape(info.ref(node))) .. '}\n@subsubheading ' .. title
  end
  return '@node ' .. arg(M.escape(info.ref(node))) .. '\n@' .. level .. ' ' .. title
end
function M.document(body, title, info, opts)
  if opts.body_only then
    return body .. '\n'
  end
  local keys = info.keywords
  local file = keys.TEXINFO_FILENAME or vim.fn.fnamemodify(info.filename or 'manual', ':t:r') .. '.info'
  local out = {
    '\\input texinfo',
    '@setfilename ' .. M.escape(vim.fs.basename(file)),
    '@documentencoding UTF-8',
    '@settitle ' .. title,
  }
  if keys.TEXINFO_HEADER then
    table.insert(out, keys.TEXINFO_HEADER)
  end
  if info.options.toc then
    table.insert(out, '@contents')
  end
  vim.list_extend(out, { '@node Top', '@top ' .. title, '', body })
  if keys.INDEX then
    vim.list_extend(out, { '@node Index', '@unnumbered Index', '@printindex cp' })
  end
  table.insert(out, '@bye')
  return table.concat(out, '\n') .. '\n'
end
function M.export(lines, opts)
  return require('orgmode.export.render').export(M, lines, opts)
end
return M
