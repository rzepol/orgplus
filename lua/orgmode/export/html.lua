-- SPDX-License-Identifier: GPL-3.0-or-later
-- The default stylesheet includes rules shared with GNU Emacs ox-html.el
-- (Copyright (C) 2011-2026 Free Software Foundation, Inc.), incorporated on 2026-12-14.
-- See LICENSE and THIRD_PARTY_NOTICES.md in the project root.

-- HTML export. The body is written as Emacs writes it (ox-html.el), so
-- style sheets made for Emacs's exports fit.
local Ox = require('orgmode.export.ox')
local Parse = require('orgmode.export.parse')
local entities = require('orgmode.export.entities')

local M = {}

local function encode(text)
  return (text:gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;'))
end
M.encode = encode

local function attribute(text)
  return (encode(text):gsub('"', '&quot;'))
end

local function class_name(text)
  return (text:gsub('[^a-zA-Z0-9_]', '_'))
end

local function nonblank(text)
  return text ~= nil and text:match('%S') ~= nil
end

---`#+ATTR_HTML: :width 300 :alt text` as a list of pairs.
local function read_attributes(element)
  local text = element and element.attr and element.attr.html
  local out = {}
  if not text then
    return out
  end
  local pos = 1
  while true do
    local start, stop, key = text:find(':([%w%-_]+)', pos)
    if not start then
      break
    end
    local next_start = text:find('%s:[%w%-_]+', stop + 1)
    local value = vim.trim(text:sub(stop + 1, next_start and next_start - 1 or #text))
    if value == 'nil' then
      value = nil
    end
    table.insert(out, { key, value })
    pos = next_start or (#text + 1)
  end
  return out
end

local function attribute_string(pairs_list)
  local parts = {}
  for _, pair in ipairs(pairs_list) do
    if pair[2] then
      table.insert(parts, ('%s="%s"'):format(pair[1], attribute(pair[2])))
    end
  end
  return table.concat(parts, ' ')
end

local function set_attribute(pairs_list, key, value, first)
  for _, pair in ipairs(pairs_list) do
    if pair[1] == key then
      pair[2] = value
      return
    end
  end
  table.insert(pairs_list, first and 1 or (#pairs_list + 1), { key, value })
end

local function get_attribute(pairs_list, key)
  for _, pair in ipairs(pairs_list) do
    if pair[1] == key then
      return pair[2]
    end
  end
end

--------------------------------------------------------------------------
-- Objects

local markup = {
  bold = '<b>%s</b>',
  italic = '<i>%s</i>',
  underline = '<span class="underline">%s</span>',
  strike_through = '<del>%s</del>',
}

---An object that an option leaves out. The blanks after it stay only when
---text without a blank at its end comes before it (as when Emacs prunes the
---tree).
---@param kept table|nil the last object before it that was written
---@param following table|nil the object after it
---@return boolean swallow whether the blanks after it go too
---@return table|nil kept what now counts as the last object written
function M.prune(kept, following)
  if not (following and following.type == 'text' and following.value:match('^[ \t]')) then
    return false, kept
  end
  if kept and kept.type == 'text' and not kept.value:match('[ \t\n]$') then
    return false, { type = 'text', value = ' ' }
  end
  return true, kept
end

local function plain_text(text, info)
  local out = encode(text)
  if info.options['-'] then
    out = out:gsub('\\%-', '&shy;'):gsub('%-%-%-([^%-])', '&mdash;%1'):gsub('%-%-([^%-])', '&ndash;%1'):gsub('%.%.%.', '&hellip;')
  end
  if info.options['\\n'] then
    out = out:gsub('[ \t]*\n', '<br />\n')
  end
  return out
end

local function url_encode(text)
  return (text:gsub('[^%w%-%._~:/%?#%[%]@!%$&\'%(%)%*%+,;=%%]', function(char)
    return ('%%%02X'):format(char:byte())
  end))
end

local function file_uri(path)
  if path:match('^~') then
    path = vim.fn.expand(path)
  end
  if path:match('^/') then
    return 'file://' .. path
  end
  return path
end

local function timestamp(node, info)
  local text = plain_text(node.value, info)
  return ('<span class="timestamp-wrapper"><span class="timestamp">%s</span></span>'):format((text:gsub('%-%-', '&ndash;')))
end

local objects

local function image(source, attributes)
  local list = { { 'src', source }, { 'alt', source:match('[^/]*$') } }
  if source:match('%.svg$') then
    table.insert(list, { 'class', 'org-svg' })
  end
  for _, pair in ipairs(attributes or {}) do
    set_attribute(list, pair[1], pair[2])
  end
  return ('<img %s />'):format(attribute_string(list))
end

local function link(node, info, ctx)
  local desc = node.children and objects(node.children, info, ctx) or nil
  if desc and not nonblank(desc) then
    desc = nil
  end
  -- the attributes of the paragraph go to its first link
  local attributes = {}
  if ctx.paragraph and not ctx.paragraph._attributes_used then
    ctx.paragraph._attributes_used = true
    attributes = read_attributes(ctx.paragraph)
  end
  local extra = attribute_string(attributes)
  extra = extra ~= '' and (' ' .. extra) or ''
  local kind = node.kind
  local path
  if kind == 'file' or kind == 'attachment' then
    path = file_uri(node.path)
    if info.options.html_link_org_files_as_html ~= false then
      local base = path:match('^(.+)%.[oO][rR][gG]$')
      if base then
        path = base .. '.html'
      end
    end
    if node.search and node.search:sub(1, 1) == '#' then
      path = path .. node.search
    end
  elseif kind == 'doi' then
    path = url_encode('https://doi.org/' .. node.path)
  elseif kind ~= 'fuzzy' and kind ~= 'custom-id' and kind ~= 'id' and kind ~= 'coderef' then
    path = url_encode(kind .. ':' .. node.path)
  end

  if kind == 'radio' then
    local destination = info.resolve(node)
    return destination and ('<a href="#%s"%s>%s</a>'):format(info.ref(destination), extra, desc or '') or (desc or '')
  end
  if Ox.is_image(node) and info.options.html_inline_images ~= false then
    return image(path, attributes)
  end
  if kind == 'custom-id' or kind == 'fuzzy' or kind == 'id' then
    local destination = info.resolve(node)
    if not destination then
      table.insert(info.broken, node.raw)
      local setting = info.options['broken-links']
      if setting == 'mark' then
        return ('[BROKEN LINK: %s]'):format(encode(node.path))
      elseif setting then
        return ''
      end
      return ('<i>%s</i>'):format(desc or plain_text(node.raw, info))
    end
    if destination.type == 'headline' then
      local text = desc
      if not text then
        if destination.numbers then
          text = table.concat(destination.numbers, '.')
        else
          text = objects(destination.title, info, ctx)
        end
      end
      return ('<a href="#%s"%s>%s</a>'):format(info.ref(destination), extra, text)
    end
    local text = desc
    if not text then
      local number = destination.ordinal
      if destination.type == 'target' then
        local holder = destination.inside
        number = holder and holder.type == 'table' and holder.ordinal or nil
      end
      text = number and tostring(number) or 'No description for this link'
    end
    return ('<a href="#%s"%s>%s</a>'):format(info.ref(destination), extra, text)
  end
  if kind == 'coderef' then
    return desc or encode(node.path)
  end
  if desc then
    return ('<a href="%s"%s>%s</a>'):format(encode(path), extra, desc)
  end
  return ('<a href="%s"%s>%s</a>'):format(encode(path), extra, encode(path))
end

local function footnote_reference(node, info, ctx, previous)
  if not info.options.f then
    return ''
  end
  local entry, first, nth = info.footnote(node)
  local label = entry.label
  if label and label:match('^%d+$') then
    label = nil
  end
  local id = ('fnr.%s%s'):format(label or entry.n, first and '' or ('.' .. (nth - 1)))
  local separator = previous and previous.type == 'footnote_reference' and '<sup>, </sup>' or ''
  return ('%s<sup><a id="%s" class="footref" href="#fn.%s" role="doc-backlink">%d</a></sup>'):format(
    separator,
    id,
    label or entry.n,
    entry.n
  )
end

local function latex_fragment(value)
  -- left as it is, for MathJax
  local inner = value:match('^%$%$(.*)%$%$$')
  if inner then
    return '\\[' .. inner .. '\\]'
  end
  inner = value:match('^%$(.*)%$$')
  if inner then
    return '\\(' .. inner .. '\\)'
  end
  return value
end

---@param list table[] objects
---@param info table
---@param ctx? table
---@return string
objects = function(list, info, ctx)
  ctx = ctx or {}
  -- a format built on this one writes the text inside an object itself
  local inner = ctx.objects or objects
  local options = info.options
  local out = {}
  local swallow = false
  local pruned = false
  local kept = ctx.previous
  for index, node in ipairs(list) do
    local kind = node.type
    local text
    pruned = false
    if kind == 'text' then
      -- the blanks after an object that is left out go with it
      local value = node.quoted or node.value
      text = Ox.quotes((ctx.plain_text or plain_text)(swallow and value:gsub('^[ \t]+', '') or value, info), info, 'html')
      swallow = false
    elseif markup[kind] then
      if options['*'] then
        text = markup[kind]:format(inner(node.children, info, ctx))
      else
        local marker = (ctx.plain_text or plain_text)(({ bold = '*', italic = '/', underline = '_', strike_through = '+' })[kind], info)
        text = marker .. inner(node.children, info, ctx) .. marker
      end
    elseif kind == 'verbatim' or kind == 'code' then
      text = ('<code>%s</code>'):format(encode(node.value))
    elseif kind == 'entity' then
      text = options.e and entities[node.name].html or (ctx.plain_text or plain_text)('\\' .. node.name, info)
    elseif kind == 'line_break' then
      text = '<br />\n'
    elseif kind == 'subscript' or kind == 'superscript' then
      local wanted = options['^'] == true or (options['^'] == '{}' and node.braces)
      local inner = inner(node.children, info, ctx)
      if wanted then
        text = (kind == 'subscript' and '<sub>%s</sub>' or '<sup>%s</sup>'):format(inner)
      else
        local marker = (ctx.plain_text or plain_text)(kind == 'subscript' and '_' or '^', info)
        text = marker .. (node.braces and ('{' .. inner .. '}') or inner)
      end
    elseif kind == 'link' then
      text = link(node, info, ctx)
      swallow = text == ''
    elseif kind == 'footnote_reference' then
      text = ctx.toc and '' or footnote_reference(node, info, ctx, list[index - 1] or ctx.previous)
      pruned = not options.f
    elseif kind == 'timestamp' then
      -- the option only concerns a paragraph that holds nothing but dates
      local setting = options['<']
      local wanted = true
      if ctx.only_timestamps then
        if setting == 'active' then
          wanted = node.active
        elseif setting == 'inactive' then
          wanted = not node.active
        else
          wanted = setting ~= false
        end
      end
      text = wanted and timestamp(node, info) or ''
      pruned = not wanted
    elseif kind == 'statistics_cookie' then
      text = options.stat and ('<code>%s</code>'):format(node.value) or ''
      pruned = not options.stat
    elseif kind == 'target' then
      text = ('<a id="%s"></a>'):format(info.ref(node))
    elseif kind == 'radio_target' then
      text = ('<a id="%s">%s</a>'):format(info.ref(node), inner(node.children, info, ctx))
    elseif kind == 'latex_fragment' then
      text = latex_fragment(node.value)
    elseif kind == 'export_snippet' then
      text = node.backend == 'html' and node.value or ''
      swallow = node.backend ~= 'html'
    elseif kind == 'inline_src_block' or kind == 'inline_babel_call' then
      -- by default the result stands for the code
      local exports = (node.header or ''):match(':exports%s+(%S+)') or 'results'
      local shown = {}
      if kind == 'inline_src_block' and (exports == 'code' or exports == 'both' or (exports == 'results' and not node.result)) then
        table.insert(shown, ('<code class="src src-%s">%s</code>'):format(node.lang, encode(node.value)))
      end
      if node.result and (exports == 'results' or exports == 'both') then
        table.insert(shown, (inner(node.result, info, ctx)))
      end
      text = table.concat(shown, ' ')
      swallow = text == ''
    else
      text = ''
    end
    if pruned then
      swallow, kept = M.prune(kept, list[index + 1])
    else
      kept = node
    end
    table.insert(out, text)
  end
  return table.concat(out), swallow, pruned
end
M.objects = objects

--------------------------------------------------------------------------
-- Elements

local elements

---What Emacs does with the text of an element: one newline at its end,
---then its empty lines.
local function close(text, post_blank)
  if text == nil or text == '' then
    return ''
  end
  return text:gsub('\n*$', '') .. '\n' .. ('\n'):rep(post_blank or 0)
end

local function paragraph(node, info, ctx)
  local only_timestamps = true
  for _, object in ipairs(node.children) do
    if object.type ~= 'timestamp' and not (object.type == 'text' and object.value:match('^%s*$')) then
      only_timestamps = false
      break
    end
  end
  -- a bibliography entry made by a citation processor has no final newline
  local contents = objects(node.children, info, { paragraph = node, only_timestamps = only_timestamps }) .. (node.bibliography and '' or '\n')
  if info.options['\\n'] then
    contents = contents:gsub('\n$', '<br />\n')
  end
  local holder = ctx.holder
  if holder == 'item' and ctx.index == 1 and (ctx.count == 1 or (ctx.count == 2 and ctx.siblings[2].type == 'plain_list')) then
    return contents
  end
  if node.bibliography then
    return ('<p>\n%s</p>'):format(contents)
  end
  local picture = Ox.standalone_image(node)
  if picture and info.options.html_inline_images ~= false then
    local caption = ''
    if node.caption then
      caption = objects(node.caption, info)
      if nonblank(caption) then
        caption = ('<span class="figure-number">Figure %d: </span>%s'):format(node.ordinal, caption)
      end
    end
    return ('\n<div id="%s" class="figure">\n<p>%s</p>%s\n</div>'):format(
      info.ref(node),
      contents,
      nonblank(caption) and ('\n<p>' .. caption .. '</p>') or ''
    )
  end
  local attributes = node._attributes_used and '' or attribute_string(read_attributes(node))
  local extra = (holder == 'footnote') and ' class="footpara"' or ''
  return ('<p%s%s>\n%s</p>'):format(attributes ~= '' and (' ' .. attributes) or '', extra, contents)
end

local checkbox = { on = '<code>[X]</code>', off = '<code>[&nbsp;]</code>', trans = '<code>[-]</code>' }

---One item of a list, or a heading that is written as one.
local function list_item(contents, kind, box, term_counter_id, headline)
  local class = box and (' class="%s"'):format(box) or ''
  local mark = box and (checkbox[box] .. ' ') or ''
  local extra_newline = (nonblank(contents) and headline) and '\n' or ''
  local open
  if kind == 'ordered' then
    open = ('<li%s%s>'):format(class, term_counter_id and (' value="%s"'):format(term_counter_id) or '') .. (headline and (headline .. '<br />') or '')
  elseif kind == 'unordered' then
    open = ('<li%s%s>'):format(class, term_counter_id and (' id="%s"'):format(term_counter_id) or '') .. (headline and (headline .. '<br />') or '')
  else
    open = ('<dt%s>%s</dt><dd>'):format(class, mark .. (term_counter_id or '(no term)'))
  end
  return open
    .. (kind ~= 'descriptive' and mark or '')
    .. extra_newline
    .. (nonblank(contents) and vim.trim(contents) or '')
    .. extra_newline
    .. (kind == 'descriptive' and '</dd>' or '</li>')
end

local function plain_list(node, info)
  local tag = ({ ordered = 'ol', unordered = 'ul', descriptive = 'dl' })[node.kind]
  local attributes = read_attributes(node)
  local class = vim.trim('org-' .. tag .. ' ' .. (get_attribute(attributes, 'class') or ''))
  set_attribute(attributes, 'class', class)
  local out = {}
  for _, item in ipairs(node.items) do
    local contents = elements(item.children, info, { holder = 'item' })
    local term = item.tag and objects(item.tag, info) or item.counter
    table.insert(out, close(list_item(contents, node.kind, item.checkbox, term), item.post_blank))
  end
  return ('<%s %s>\n%s</%s>'):format(tag, attribute_string(attributes), table.concat(out), tag)
end

local function is_number(text)
  if text:match('^[<>]?[%-%+%^%.%d]*%d[%-%+%^%.%deEdDx%(%)%%:]*$') then
    return true
  end
  return text:match('^[<>]?[%-%+]?0[xX][%x%.]+$') ~= nil
    or text:match('^[<>]?[%-%+]?%d+#[%w%.]+$') ~= nil
    or text == 'nan'
    or text:match('^[%-%+u]?inf$') ~= nil
end

local function org_table(node, info)
  if not info.options['|'] then
    return ''
  end
  -- rows of cookies say how a column is aligned and are not shown
  local layout = Ox.table_layout(node)
  local rows, cookies, columns = layout.rows, layout.cookies, layout.columns
  -- groups of rows, between the rules
  local groups = { {} }
  for index, row in ipairs(rows) do
    if row.rule then
      if #groups[#groups] > 0 and index < #rows then
        table.insert(groups, {})
      end
    else
      table.insert(groups[#groups], row)
    end
  end
  if #groups[#groups] == 0 then
    table.remove(groups)
  end
  if #groups == 0 then
    return ''
  end
  local has_header = #groups > 1
  -- alignment: the cookie, or right when at least half of a column is numbers
  local align = {}
  for column = 1, columns do
    local cookie = cookies[column]
    if cookie then
      align[column] = ({ l = 'left', r = 'right', c = 'center' })[cookie]
    else
      local numbers, total, previous = 0, 0, false
      for _, row in ipairs(rows) do
        if not row.rule then
          local value = row.objects[column] and Parse.plain(row.objects[column]) or ''
          total = total + 1
          if is_number(value) or (value == '' and previous) then
            previous = true
            numbers = numbers + 1
          else
            previous = false
          end
        end
      end
      align[column] = (total > 0 and numbers / total >= 0.5) and 'right' or 'left'
    end
  end
  local specs = {}
  for column = 1, columns do
    local starts = column == 1 or layout.left[column]
    local ends = column == columns or layout.right[column]
    table.insert(specs, (starts and '\n<colgroup>' or '') .. ('\n<col  class="org-%s" />'):format(align[column]) .. (ends and '\n</colgroup>' or ''))
  end
  local body = {}
  for group_index, group in ipairs(groups) do
    local open, shut = '<tbody>', '\n</tbody>'
    if group_index == 1 and has_header then
      open, shut = '<thead>', '\n</thead>'
    end
    for row_index, row in ipairs(group) do
      local cells = {}
      for column = 1, #row.cells do
        local contents = objects(row.objects[column], info)
        if not nonblank(contents) then
          contents = '&nbsp;'
        end
        if group_index == 1 and has_header then
          table.insert(cells, ('\n<th scope="col" class="org-%s">%s</th>'):format(align[column], contents))
        else
          table.insert(cells, ('\n<td class="org-%s">%s</td>'):format(align[column], contents))
        end
      end
      table.insert(
        body,
        (row_index == 1 and open or '') .. '\n<tr>' .. table.concat(cells) .. '\n</tr>' .. (row_index == #group and shut or '') .. '\n'
      )
    end
  end
  local attributes = {}
  if node.name then
    table.insert(attributes, { 'id', info.ref(node) })
  end
  for _, pair in ipairs({ { 'border', '2' }, { 'cellspacing', '0' }, { 'cellpadding', '6' }, { 'rules', 'groups' }, { 'frame', 'hsides' } }) do
    table.insert(attributes, pair)
  end
  for _, pair in ipairs(read_attributes(node)) do
    set_attribute(attributes, pair[1], pair[2])
  end
  local caption = ''
  if node.caption then
    caption = ('<caption class="t-above"><span class="table-number">Table %d:</span> %s</caption>'):format(node.ordinal, objects(node.caption, info))
  end
  return ('<table %s>\n%s\n%s\n%s</table>'):format(attribute_string(attributes), caption, table.concat(specs, '\n'), table.concat(body))
end

---The lines of a block, with numbers when the block asks for them (-n, +n).
local function code(lines, parameters, info)
  local numbered = parameters and (parameters:match('^%-n') or parameters:match('%s%-n') or parameters:match('^%+n') or parameters:match('%s%+n'))
  local start = 0
  if numbered then
    local plus = parameters:match('%+n%s*(%d*)')
    local minus = parameters:match('%-n%s+(%d+)')
    if plus then
      start = (info.line_count or 0) + (tonumber(plus) or 1) - 1
    elseif minus then
      start = tonumber(minus) - 1
    end
    info.line_count = start + #lines
  end
  local width = #tostring(#lines + start)
  local out = {}
  for index, line in ipairs(lines) do
    local text = encode(line)
    if numbered then
      text = ('<span class="linenr">%' .. width .. 'd: </span>'):format(start + index) .. text
    end
    table.insert(out, text .. '\n')
  end
  return table.concat(out)
end

local function strip_indent(lines)
  local min
  for _, line in ipairs(lines) do
    if line:match('%S') then
      local width = #line:match('^[ \t]*')
      min = min and math.min(min, width) or width
    end
  end
  local out = {}
  for _, line in ipairs(lines) do
    table.insert(out, (line:sub((min or 0) + 1)))
  end
  return out
end

local function id_attribute(node, info, always)
  if always or node.name then
    return (' id="%s"'):format(info.ref(node))
  end
  return ''
end

local function block_attributes(node, info, class, always_id)
  local attributes = read_attributes(node)
  if class then
    local own = get_attribute(attributes, 'class')
    set_attribute(attributes, 'class', own and (class .. ' ' .. own) or class, true)
  end
  if (always_id or node.name) and not get_attribute(attributes, 'id') then
    table.insert(attributes, { 'id', info.ref(node) })
  end
  local text = attribute_string(attributes)
  return text ~= '' and (' ' .. text) or ''
end

local toc

---@param node table
---@param info table
---@param ctx table
---@return string|nil
local function element(node, info, ctx)
  local kind = node.type
  local options = info.options
  if kind == 'paragraph' then
    return paragraph(node, info, ctx)
  elseif kind == 'plain_list' then
    return plain_list(node, info)
  elseif kind == 'table' then
    return org_table(node, info)
  elseif kind == 'src_block' then
    local caption = ''
    if node.caption then
      caption = ('<label class="org-src-name"><span class="listing-number">Listing %d: </span>%s</label>'):format(node.ordinal, vim.trim(objects(node.caption, info)))
    end
    return ('<div class="org-src-container">\n%s<pre class="src src-%s"%s><code>%s</code></pre>\n</div>'):format(
      caption,
      node.lang or 'nil',
      id_attribute(node, info),
      code(node.value, node.parameters, info)
    )
  elseif kind == 'example_block' then
    return ('<pre%s>\n%s</pre>'):format(block_attributes(node, info, 'example', true), code(node.value, node.parameters, info))
  elseif kind == 'fixed_width' then
    if not options[':'] then
      return nil
    end
    return ('<pre class="example">\n%s</pre>'):format(code(node.value))
  elseif kind == 'quote_block' then
    return ('<blockquote%s>\n%s</blockquote>'):format(block_attributes(node, info), elements(node.children, info, {}))
  elseif kind == 'center_block' then
    return ('<div class="org-center">\n%s</div>'):format(elements(node.children, info, {}))
  elseif kind == 'verse_block' then
    local contents = (ctx.objects or objects)(node.children, info, { plain_text = ctx.plain_text })
    contents = contents:gsub('<br />[ \t]*\n', '\n'):gsub('[ \t]*\n', '<br />\n')
    contents = ('\n' .. contents):gsub('\n([ \t]+)', function(space)
      return '\n' .. ('&nbsp;'):rep(#space)
    end):sub(2)
    return ('<p class="verse">\n%s</p>'):format(contents)
  elseif kind == 'special_block' then
    local attributes = read_attributes(node)
    local own = get_attribute(attributes, 'class')
    set_attribute(attributes, 'class', own and (own .. ' ' .. node.kind) or node.kind)
    if not get_attribute(attributes, 'id') then
      table.insert(attributes, { 'id', info.ref(node) })
    end
    return ('<div %s>\n%s\n</div>'):format(attribute_string(attributes), elements(node.children, info, {}))
  elseif kind == 'dynamic_block' then
    return elements(node.children, info, {})
  elseif kind == 'drawer' then
    if not Ox.with_drawer(info, node.name) then
      return nil
    end
    return elements(node.children, info, {})
  elseif kind == 'horizontal_rule' then
    return '<hr />'
  elseif kind == 'export_block' then
    return node.backend == 'html' and table.concat(node.value, '\n') or nil
  elseif kind == 'keyword' then
    if node.key == 'html' then
      return node.value
    elseif node.key == 'toc' then
      if node.value:match('headlines') then
        local depth = tonumber(node.value:match('%d+'))
        local scope = node.value:match('local') and ctx.headline or nil
        return toc(info, depth or true, scope, scope ~= nil)
      end
    end
    return nil
  elseif kind == 'latex_environment' then
    return table.concat(strip_indent(node.value), '\n')
  elseif kind == 'planning' then
    if not options.p then
      return nil
    end
    local parts = {}
    for _, word in ipairs({ 'CLOSED', 'DEADLINE', 'SCHEDULED' }) do
      local stamp, blank, more = node.value:match(word .. ':%s*([<%[][^>%]]*[>%]])(%s*)(.?)')
      if stamp then
        -- the blank between two dates stays with the first
        stamp = stamp .. (more ~= '' and blank or '')
        table.insert(parts, ('<span class="timestamp-kwd">%s:</span> <span class="timestamp">%s</span> '):format(word, plain_text(stamp, info)))
      end
    end
    return ('<p><span class="timestamp-wrapper">%s</span></p>'):format(vim.trim(table.concat(parts)))
  elseif kind == 'clock' then
    if not options.c then
      return nil
    end
    local stamp = node.value:match('([%[<].*[%]>])') or ''
    local duration = node.value:match('=>%s*(%S+)')
    return ('<p>\n<span class="timestamp-wrapper">\n<span class="timestamp-kwd">CLOCK:</span> <span class="timestamp">%s</span>%s\n</span>\n</p>'):format(
      (plain_text(stamp, info):gsub('%-%-', '&ndash;')),
      duration and (' <span class="timestamp">(%s)</span>'):format(duration) or ''
    )
  end
  return nil
end

---@param list table[] elements
---@param info table
---@param ctx table
---@return string
M.element = element
M.close = close
M.code_lines = code
M.plain_text = plain_text
M.toc = function(...)
  return toc(...)
end

elements = function(list, info, ctx)
  local out = {}
  for index, node in ipairs(list) do
    local text = element(node, info, { holder = ctx.holder, headline = ctx.headline, index = index, count = #list, siblings = list })
    table.insert(out, close(text, node.post_blank))
  end
  return table.concat(out)
end
M.elements = elements

--------------------------------------------------------------------------
-- Headings

local function format_headline(headline, info, text, with_tags)
  local options = info.options
  local parts = {}
  if options.todo and headline.todo then
    table.insert(parts, ('<span class="%s %s">%s</span> '):format(headline.done and 'done' or 'todo', class_name(headline.todo), headline.todo))
  end
  if options.pri and headline.priority then
    table.insert(parts, ('<span class="priority">[%s]</span> '):format(headline.priority))
  end
  table.insert(parts, text)
  if with_tags and #headline.tags > 0 then
    local tags = {}
    for _, tag in ipairs(headline.tags) do
      table.insert(tags, ('<span class="%s">%s</span>'):format(class_name(tag), tag))
    end
    table.insert(parts, '&nbsp;&nbsp;&nbsp<span class="tag">' .. table.concat(tags, '&nbsp;') .. '</span>')
  end
  return table.concat(parts)
end

local function section(headline, info)
  -- an entry with nothing below its heading has no text block at all
  if not headline.has_section and (#headline.children == 0 or headline.low_level) then
    return ''
  end
  local level = headline.rel_level + 1
  local id = (headline.properties and headline.properties.CUSTOM_ID) or (headline.numbers and table.concat(headline.numbers, '-')) or info.ref(headline)
  return ('<div class="outline-text-%d" id="text-%s">\n%s</div>\n'):format(level, id, close(elements(headline.section or {}, info, { headline = headline }), 0))
end

local headlines

local function headline_html(headline, info, index, siblings, has_section_before)
  local level = headline.rel_level + 1
  local id = info.ref(headline)
  local text = format_headline(headline, info, objects(headline.title, info), info.options.tags ~= false)
  local contents = section(headline, info) .. headlines(headline, info)
  if headline.low_level then
    local tag = headline.numbers and 'ol' or 'ul'
    local first = index == 1
    local last = index == #siblings
    return (first and ('<%s class="org-%s">\n'):format(tag, tag) or '')
      .. list_item(contents, headline.numbers and 'ordered' or 'unordered', nil, nil, ('<a id="%s"></a>'):format(id) .. text)
      .. '\n'
      .. (last and ('</%s>\n'):format(tag) or '')
  end
  local properties = headline.properties or {}
  local number = headline.numbers and ('<span class="section-number-%d">%s.</span> '):format(level, table.concat(headline.numbers, '.')) or ''
  return ('<div id="outline-container-%s" class="outline-%d%s">\n<h%d id="%s"%s>%s%s</h%d>\n%s</div>\n'):format(
    id,
    level,
    properties.HTML_CONTAINER_CLASS and (' ' .. properties.HTML_CONTAINER_CLASS) or '',
    level,
    id,
    properties.HTML_HEADLINE_CLASS and (' class="%s"'):format(properties.HTML_HEADLINE_CLASS) or '',
    number,
    text,
    level,
    contents
  )
end

headlines = function(node, info)
  local out = {}
  for index, child in ipairs(node.children) do
    table.insert(out, headline_html(child, info, index, node.children))
  end
  return table.concat(out)
end

--------------------------------------------------------------------------
-- Table of contents, footnotes, the whole

toc = function(info, depth, scope, is_local)
  local entries = Ox.toc_headlines(info, depth, scope)
  if #entries == 0 then
    return nil
  end
  info.toc_count = info.toc_count or 0
  local suffix = info.toc_count > 0 and ('-' .. info.toc_count) or ''
  info.toc_count = info.toc_count + 1
  local previous = is_local and (entries[1].rel_level - 1) or 0
  local start = previous
  local parts = {}
  for _, headline in ipairs(entries) do
    local level = headline.rel_level
    local count = level - previous
    local times = count > 0 and (count - 1) or -count
    previous = level
    table.insert(parts, ((count > 0 and '\n<ul>\n<li>' or '</li>\n</ul>\n')):rep(times))
    table.insert(parts, count > 0 and '\n<ul>\n<li>' or '</li>\n<li>')
    local title = headline.title
    if headline.properties and headline.properties.ALT_TITLE then
      title = Parse.inline(headline.properties.ALT_TITLE)
    end
    local text = objects(title, info, { toc = true, in_link = true })
    -- inside the link of the entry there can be no other link
    text = text:gsub('<a [^>]*>', ''):gsub('</a>', '')
    local number = (not headline.low_level and headline.numbers) and (table.concat(headline.numbers, '.') .. '. ') or ''
    table.insert(parts, ('<a href="#%s">%s%s</a>'):format(info.ref(headline), number, format_headline(headline, info, text, info.options.tags == true)))
  end
  table.insert(parts, ('</li>\n</ul>\n'):rep(previous - start))
  local inner = ('<div id="text-table-of-contents%s" role="doc-toc">%s</div>\n'):format(suffix, table.concat(parts))
  if is_local then
    return inner
  end
  return ('<div id="table-of-contents%s" role="doc-toc">\n<h2>Table of Contents</h2>\n%s</div>\n'):format(suffix, inner)
end

local function footnote_section(info)
  if #info.footnotes == 0 then
    return ''
  end
  local parts = {}
  local index = 1
  -- a definition can refer to further footnotes, so the list may grow
  while index <= #info.footnotes do
    local entry = info.footnotes[index]
    local label = entry.label
    if label and label:match('^%d+$') then
      label = nil
    end
    local anchor = ('<a id="fn.%s" class="footnum" href="#fnr.%s" role="doc-backlink">%d</a>'):format(label or entry.n, label or entry.n, entry.n)
    local contents
    if entry.inline then
      contents = ('<p class="footpara">%s</p>'):format(vim.trim(objects(entry.inline, info)))
    else
      contents = vim.trim(elements(entry.definition or {}, info, { holder = 'footnote' }))
    end
    table.insert(parts, ('<div class="footdef"><sup>%s</sup> <div class="footpara" role="doc-footnote">%s</div></div>\n'):format(anchor, contents))
    index = index + 1
  end
  return ('<div id="footnotes">\n<h2 class="footnotes">Footnotes: </h2>\n<div id="text-footnotes">\n\n%s\n\n</div>\n</div>'):format(table.concat(parts, '\n'))
end

---The body of the page: table of contents, text, footnotes.
---@param doc table
---@param info table
---@return string
function M.body(doc, info)
  -- the text of a section ends with one newline, whatever follows its last element
  local contents = close(elements(doc.section or {}, info, {}), 0) .. headlines(doc, info)
  local contents_toc = ''
  if info.options.toc then
    contents_toc = toc(info, info.options.toc) or ''
  end
  return contents_toc .. contents .. footnote_section(info)
end

M.style = [[
body { max-width: 46em; margin: 2em auto; padding: 0 1em; line-height: 1.5; font-family: sans-serif; }
.title { text-align: center; margin-bottom: .2em; }
.subtitle { text-align: center; font-size: medium; font-weight: bold; margin-top: 0; }
.todo { font-family: monospace; color: #c00; }
.done { font-family: monospace; color: #080; }
.priority { font-family: monospace; color: #c60; }
.tag { background-color: #eee; font-family: monospace; padding: 2px; font-size: 80%; font-weight: normal; }
.timestamp { color: #777; }
.timestamp-kwd { color: #5f9ea0; }
.org-right { margin-left: auto; margin-right: 0; text-align: right; }
.org-left { margin-left: 0; margin-right: auto; text-align: left; }
.org-center { margin-left: auto; margin-right: auto; text-align: center; }
.underline { text-decoration: underline; }
#postamble p, #preamble p { font-size: 90%; margin: .2em; }
p.verse { margin-left: 3%; }
pre { border: 1px solid #e6e6e6; border-radius: 3px; background-color: #f5f5f5; padding: 8pt; font-family: monospace; overflow: auto; }
pre.src { position: relative; }
.linenr { color: #999; }
table { border-collapse: collapse; margin: 1em 0; }
caption.t-above { caption-side: top; }
caption.t-bottom { caption-side: bottom; }
td, th { vertical-align: top; padding: .2em .6em; }
th.org-right { text-align: right; }
th.org-left { text-align: left; }
th.org-center { text-align: center; }
td.org-right { text-align: right; }
td.org-left { text-align: left; }
td.org-center { text-align: center; }
thead { border-top: 2px solid; border-bottom: 1px solid; }
tbody { border-bottom: 1px solid; }
dt { font-weight: bold; }
.footpara { display: inline; }
.footdef { margin-bottom: 1em; }
.figure { padding: 1em; }
.figure p { text-align: center; }
img { max-width: 100%; }
blockquote { border-left: 3px solid #ccc; margin-left: 1em; padding-left: 1em; }
#table-of-contents { margin-bottom: 2em; }
li.on, li.off, li.trans { list-style: none; margin-left: -1.6em; }
]]

---The whole page.
---@param lines string[]
---@param opts? table see Ox.prepare; `body_only` leaves out everything around the body
---@return string html, table info
function M.export(lines, opts)
  opts = vim.tbl_extend('force', { backend = 'html' }, opts or {})
  local doc, info = Ox.prepare(lines, opts)
  local body = M.body(doc, info)
  if opts.body_only then
    return body, info
  end
  local options = info.options
  local keywords = info.keywords
  local plain_title = encode(Parse.plain(info.title))
  local out = {
    '<!DOCTYPE html>',
    ('<html lang="%s">'):format(attribute(info.language)),
    '<head>',
    '<meta charset="utf-8" />',
    '<meta name="viewport" content="width=device-width, initial-scale=1" />',
    ('<title>%s</title>'):format(plain_title),
  }
  if options.author and info.author then
    table.insert(out, ('<meta name="author" content="%s" />'):format(attribute(info.author)))
  end
  if keywords.DESCRIPTION then
    table.insert(out, ('<meta name="description" content="%s" />'):format(attribute(keywords.DESCRIPTION)))
  end
  if keywords.KEYWORDS then
    table.insert(out, ('<meta name="keywords" content="%s" />'):format(attribute(keywords.KEYWORDS)))
  end
  table.insert(out, '<meta name="generator" content="Org Mode" />')
  if options.html_style ~= false then
    table.insert(out, '<style>' .. (options.html_style or M.style) .. '</style>')
  end
  if keywords.HTML_HEAD then
    table.insert(out, keywords.HTML_HEAD)
  end
  if keywords.HTML_HEAD_EXTRA then
    table.insert(out, keywords.HTML_HEAD_EXTRA)
  end
  if options.tex and body:find('\\[%(%[]') then
    table.insert(out, '<script id="MathJax-script" async src="https://cdn.jsdelivr.net/npm/mathjax@3/es5/tex-mml-chtml.js"></script>')
  end
  table.insert(out, '</head>')
  table.insert(out, '<body>')
  table.insert(out, '<div id="content" class="content">')
  if options.title and #info.title > 0 then
    local subtitle = keywords.SUBTITLE and ('\n<br />\n<span class="subtitle">%s</span>\n'):format(objects(Parse.inline(keywords.SUBTITLE), info)) or ''
    table.insert(out, ('<h1 class="title">%s%s</h1>'):format(objects(info.title, info), subtitle))
  end
  table.insert(out, (body:gsub('\n$', '')))
  table.insert(out, '</div>')
  local post = {}
  if options.date and info.date and info.date ~= '' then
    table.insert(post, ('<p class="date">Date: %s</p>'):format(objects(Parse.inline(info.date), info)))
  end
  if options.author and info.author and info.author ~= '' then
    table.insert(post, ('<p class="author">Author: %s</p>'):format(objects(Parse.inline(info.author), info)))
  end
  if options.email and info.email then
    table.insert(post, ('<p class="email">Email: <a href="mailto:%s">%s</a></p>'):format(attribute(info.email), encode(info.email)))
  end
  if options.timestamp then
    table.insert(post, ('<p class="date">Created: %s</p>'):format(os.date('%Y-%m-%d %a %H:%M')))
  end
  if #post > 0 then
    table.insert(out, '<div id="postamble" class="status">')
    vim.list_extend(out, post)
    table.insert(out, '</div>')
  end
  table.insert(out, '</body>')
  table.insert(out, '</html>')
  return table.concat(out, '\n') .. '\n', info
end

return M
