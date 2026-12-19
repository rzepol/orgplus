-- OpenDocument Text 1.3. The mimetype must be first, uncompressed, with
-- no extra fields. Package files in a private directory, without a shell.
local mime = 'application/vnd.oasis.opendocument.text'
local M = { name = 'odt', markup = {}, break_line = '<text:line-break/>' }
local properties = {
  bold = 'fo:font-weight="bold"',
  italic = 'fo:font-style="italic"',
  code = 'fo:font-family="monospace"',
  verbatim = 'fo:font-family="monospace"',
  underline = 'style:text-underline-style="solid"',
  strike_through = 'style:text-line-through-style="solid"',
  superscript = 'style:text-position="super 58%"',
  subscript = 'style:text-position="sub 58%"',
}
local styles = {}
for _, name in ipairs(vim.fn.sort(vim.tbl_keys(properties))) do
  M.markup[name] = { '<text:span text:style-name="' .. name .. '">', '</text:span>' }
  table.insert(
    styles,
    ('<style:style style:name="%s" style:family="text"><style:text-properties %s/></style:style>'):format(
      name,
      properties[name]
    )
  )
end
for _, kind in ipairs({ 'ordered', 'unordered' }) do
  table.insert(styles, '<text:list-style style:name="' .. kind .. '">')
  for level = 1, 10 do
    local spec = kind == 'ordered' and 'number style:num-format="1" style:num-suffix="."'
      or 'bullet text:bullet-char="•"'
    table.insert(styles, ('<text:list-level-style-%s text:level="%d"/>'):format(spec, level))
  end
  table.insert(styles, '</text:list-style>')
end
table.insert(
  styles,
  '<style:style style:name="Title" style:family="paragraph"><style:text-properties fo:font-size="20pt" fo:font-weight="bold"/></style:style>'
)

function M.escape(text)
  return (
    text:gsub('[%z\1-\8\11\12\14-\31]', ''):gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;'):gsub('"', '&quot;')
  )
end
function M.link(node, text, info)
  local to = info.resolve(node)
  local url = to and '#' .. info.ref(to) or node.kind == 'file' and node.path or node.raw
  return '<text:a xlink:type="simple" xlink:href="' .. M.escape(url) .. '">' .. text .. '</text:a>'
end
function M.target(node, info)
  return '<text:bookmark text:name="' .. M.escape(info.ref(node)) .. '"/>'
end
function M.heading(node, title, info)
  return ('<text:h text:outline-level="%d">%s%s</text:h>'):format(node.rel_level, M.target(node, info), title)
end
function M.paragraph(text)
  return '<text:p>' .. text .. '</text:p>'
end
function M.note(entry, first)
  if not first then
    return '<text:note-ref text:ref-name="fn' .. entry.n .. '">' .. entry.n .. '</text:note-ref>'
  end
  local body = entry.inline and M.paragraph(entry.body) or entry.body
  return ('<text:note text:id="fn%d" text:note-class="footnote"><text:note-citation>%d</text:note-citation><text:note-body>%s</text:note-body></text:note>'):format(
    entry.n,
    entry.n,
    body
  )
end
function M.code(text)
  local content = M.escape(text)
    :gsub(' +', function(spaces)
      return '<text:s text:c="' .. #spaces .. '"/>'
    end)
    :gsub('\n', M.break_line)
    :gsub('\t', '<text:tab/>')
  return M.paragraph('<text:span text:style-name="code">' .. content .. '</text:span>')
end
function M.item(label, box, text)
  local prefix = box .. (label and label .. ' — ' or '')
  if text:match('^<text:p>') then
    text = text:gsub('^<text:p>', function()
      return '<text:p>' .. prefix
    end)
  else
    text = M.paragraph(prefix) .. text
  end
  return '<text:list-item>' .. text .. '</text:list-item>'
end
function M.list(items, kind)
  return '<text:list text:style-name="'
    .. (kind == 'ordered' and 'ordered' or 'unordered')
    .. '">'
    .. table.concat(items)
    .. '</text:list>'
end
function M.table(node, inline)
  local layout = require('orgmode.export.ox').table_layout(node)
  local out = { '<table:table><table:table-column table:number-columns-repeated="' .. layout.columns .. '"/>' }
  for _, row in ipairs(layout.rows) do
    if not row.rule then
      table.insert(out, '<table:table-row>')
      for c = 1, layout.columns do
        table.insert(
          out,
          '<table:table-cell office:value-type="string">'
            .. M.paragraph(inline(row.objects[c]))
            .. '</table:table-cell>'
        )
      end
      table.insert(out, '</table:table-row>')
    end
  end
  return table.concat(out) .. '</table:table>'
end

local xml = '<?xml version="1.0" encoding="UTF-8"?>\n'
local namespaces = [[xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0"
 xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"
 xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0"
 xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0"
 xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0"
 xmlns:xlink="http://www.w3.org/1999/xlink" office:version="1.3"]]
local manifest = xml
  .. [[<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.3">
<manifest:file-entry manifest:full-path="/" manifest:media-type="application/vnd.oasis.opendocument.text" manifest:version="1.3"/>
<manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>
<manifest:file-entry manifest:full-path="styles.xml" manifest:media-type="text/xml"/>
<manifest:file-entry manifest:full-path="meta.xml" manifest:media-type="text/xml"/>
</manifest:manifest>]]

local named_styles = xml
  .. '<office:document-styles '
  .. namespaces
  .. '><office:styles><style:default-style style:family="paragraph"/></office:styles></office:document-styles>'

local function package_odt(dir, content, metadata)
  vim.fn.mkdir(dir .. '/META-INF', 'p', 448)
  for path, bytes in pairs({
    mimetype = mime,
    ['META-INF/manifest.xml'] = manifest,
    ['content.xml'] = content,
    ['meta.xml'] = metadata,
    ['styles.xml'] = named_styles,
  }) do
    local f = assert(io.open(dir .. '/' .. path, 'wb'))
    local ok, err = f:write(bytes)
    assert(f:close())
    assert(ok, err)
  end
  local result = vim
    .system({
      'zip',
      '-X',
      '-q',
      '-0',
      'document.odt',
      'mimetype',
      'META-INF/manifest.xml',
      'content.xml',
      'styles.xml',
      'meta.xml',
    }, { cwd = dir, env = { ZIPOPT = '' } })
    :wait(30000)
  if result.code ~= 0 then
    error('ODT packaging failed: ' .. result.stderr, 0)
  end
  local f = assert(io.open(dir .. '/document.odt', 'rb'))
  local bytes = f:read('*a')
  f:close()
  return assert(bytes)
end

function M.document(body, title, info, opts)
  if not opts.body_only and title ~= '' then
    body = '<text:p text:style-name="Title">' .. title .. '</text:p>\n' .. body
  end
  local content = xml
    .. '<office:document-content '
    .. namespaces
    .. '><office:automatic-styles>'
    .. table.concat(styles)
    .. '</office:automatic-styles><office:body><office:text>'
    .. body
    .. '</office:text></office:body></office:document-content>'
  local meta = xml
    .. '<office:document-meta '
    .. namespaces
    .. ' xmlns:dc="http://purl.org/dc/elements/1.1/"><office:meta><dc:title>'
    .. M.escape(info.options.title and info.keywords.TITLE or '')
    .. '</dc:title><dc:creator>'
    .. M.escape(info.options.author and info.author or '')
    .. '</dc:creator></office:meta></office:document-meta>'
  if vim.fn.executable('zip') ~= 1 then
    error('ODT export requires zip', 0)
  end
  local dir = vim.fn.tempname()
  local ok, bytes = pcall(package_odt, dir, content, meta)
  vim.fn.delete(dir, 'rf')
  if not ok then
    error(bytes, 0)
  end
  return bytes
end
function M.export(lines, opts)
  return require('orgmode.export.render').export(M, lines, opts)
end
return M
