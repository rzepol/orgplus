-- Typst export. There is no Emacs exporter to follow, so the output is
-- written to read well as Typst: headings with `=`, lists with `-` and `+`,
-- `*bold*` and `_italic_`, and functions only where markup has no form.
--
-- Math: what stands between `$...$` is Typst math and is passed on as it
-- is (`org_typst_math = 'typst'`, the default), or LaTeX math that the
-- Typst package mitex renders (`'latex'`). `#+TYPST_MATH:` sets it for one
-- file.
local Ox = require('orgmode.export.ox')
local Parse = require('orgmode.export.parse')
local Html = require('orgmode.export.html')
local entities = require('orgmode.export.entities')

local M = {}

local function nonblank(text)
  return text ~= nil and text:match('%S') ~= nil
end

---One newline at the end of an element, then its empty lines.
local function close(text, post_blank)
  if text == nil or text == '' then
    return ''
  end
  return text:gsub('\n*$', '') .. '\n' .. ('\n'):rep(post_blank or 0)
end

---Indent every line but the first.
local function hang(text, width)
  local pad = (' '):rep(width)
  return (text:gsub('\n([^\n])', '\n' .. pad .. '%1'))
end

---`#+ATTR_TYPST: :width 50% :placement top` as a table.
local function attributes(element)
  local text = element and element.attr and element.attr.typst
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
    out[key] = value ~= 'nil' and value or false
    pos = next_start or (#text + 1)
  end
  return out
end

---A string of Typst code.
local function str(text)
  return '"' .. text:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\n', '\\n') .. '"'
end
M.str = str

---Text as Typst markup: what would be read as markup is escaped.
---@param text string
---@param info table
---@return string
local function plain_text(text, info)
  local special = info.options['-']
  if special then
    -- a soft hyphen
    text = text:gsub('\\%-', '\1')
  end
  text = text:gsub('[\\%*_`%$#@<%[%]~]', '\\%0')
  -- the start of a comment
  text = text:gsub('//+', function(run)
    return ('\\/'):rep(#run)
  end)
  if special then
    text = text:gsub('\1', '-?')
  else
    -- Typst makes dashes and an ellipsis of these
    text = text
      :gsub('%-%-+', function(run)
        return ('\\-'):rep(#run)
      end)
      :gsub('%.%.%.', '\\.\\.\\.')
  end
  -- a line that would start a list, a term or a heading
  text = text:gsub('\n([ \t]*)([%-%+/=])', '\n%1\\%2'):gsub('\n([ \t]*%d+)%.', '\n%1\\.')
  return text
end
M.plain_text = plain_text

---Inline code.
local function raw(text)
  if text == '' then
    return '#raw("")'
  end
  if text:find('`', 1, true) or text:find('\n', 1, true) or text:match('^%s') or text:match('%s$') then
    return '#raw(' .. str(text) .. ')'
  end
  return '`' .. text .. '`'
end

--------------------------------------------------------------------------
-- Labels

local function valid_label(name)
  return name ~= nil and name:match('^[%w_][%w_%-%.:]*$') ~= nil and not name:match('[%.:]$')
end

---The label of what a link may point to: its own name when Typst can read
---it and no other element has it, else a generated one.
local function label_of(node, info)
  if node._typst_label then
    return node._typst_label
  end
  local user
  if node.type == 'headline' then
    user = node.properties and node.properties.CUSTOM_ID
  elseif node.type == 'target' then
    user = node.value
  elseif node.type == 'footnote' then
    user = nil
  elseif node.type ~= 'drawer' then
    user = node.name
  end
  local label = user
  if not valid_label(label) or info.typst_labels[label] then
    label = info.ref(node)
    if not valid_label(label) or info.typst_labels[label] then
      label = 'org-' .. vim.fn.sha256(tostring(label) .. tostring(vim.tbl_count(info.typst_labels))):sub(1, 7)
    end
  end
  info.typst_labels[label] = node
  node._typst_label = label
  return label
end

---Whether a label is to be written for an element: it has a name of its
---own, or a link of the document points to it.
local function wants_label(node, info)
  if info.typst_targets[node] then
    return true
  end
  if node.type == 'headline' then
    return node.properties ~= nil and node.properties.CUSTOM_ID ~= nil
  end
  return node.name ~= nil
end

---Put the label of an element after what is written for it. Markup that
---is not one call (a paragraph, a list) gets an invisible anchor before it.
local function with_label(node, output, info, call)
  if not wants_label(node, info) or not nonblank(output) then
    return output
  end
  local label = label_of(node, info)
  if call then
    return output .. ' <' .. label .. '>'
  end
  return ('#metadata(none) <%s>\n'):format(label) .. output
end

local objects, elements

--------------------------------------------------------------------------
-- Pictures and links

local image_extensions = { png = true, jpg = true, jpeg = true, gif = true, svg = true, pdf = true, webp = true }

local function is_image(node)
  if node.type ~= 'link' or node.children or (node.kind ~= 'file' and node.kind ~= 'attachment') then
    return false
  end
  local extension = node.path:match('%.(%w+)$')
  return extension ~= nil and image_extensions[extension:lower()] == true
end

---A path as Typst is to read it. One outside the directory of the document
---needs the whole file system as the root of the compilation.
local function file_path(path, info)
  if path:match('^~') then
    path = vim.fn.expand(path)
  end
  if path:match('^/') or path:match('^%.%./') or path:find('/../', 1, true) then
    info.typst_root = true
  end
  return path
end

---Arguments `key: value` from attributes, for the keys given.
local function arguments(attr, keys)
  local out = {}
  for _, key in ipairs(keys) do
    if attr[key] then
      table.insert(out, ('%s: %s'):format(key, attr[key]))
    end
  end
  return out
end

local function image_call(node, info, attr)
  local args = { str(file_path(node.path, info)) }
  vim.list_extend(args, arguments(attr, { 'width', 'height', 'fit', 'alt' }))
  return ('image(%s)'):format(table.concat(args, ', '))
end

---`figure(BODY, caption: [...])` when the element has a caption, with the
---label after it; else BODY alone. BODY is Typst code (no `#`).
local function figure(node, body, info, attr)
  if not node.caption then
    return with_label(node, '#' .. body, info, true)
  end
  local args = { hang(body, 2) }
  table.insert(args, ('caption: [%s]'):format(vim.trim(objects(node.caption, info, {}))))
  vim.list_extend(args, arguments(attr or {}, { 'placement', 'scope', 'kind', 'supplement', 'gap' }))
  local out = '#figure(\n  ' .. table.concat(args, ',\n  ') .. ',\n)'
  info.typst_targets[node] = info.typst_targets[node] or (node.name ~= nil)
  return with_label(node, out, info, true)
end

---Whether a link to NODE can be a number (`@label`): Typst numbers
---headings and figures only.
local function numbered(node)
  if node.type == 'headline' then
    return node.numbers ~= nil
  end
  return node.caption ~= nil and (node.type == 'table' or node.type == 'src_block' or node.type == 'paragraph')
end

local function link(node, info, ctx)
  local desc = node.children and objects(node.children, info, ctx) or nil
  if desc == '' then
    desc = nil
  end
  local kind = node.kind
  if is_image(node) then
    local call = image_call(node, info, attributes(ctx.paragraph))
    return '#' .. (ctx.paragraph and ctx.paragraph.children and #ctx.paragraph.children > 1 and ('box(%s)'):format(call) or call)
  end
  if kind == 'custom-id' or kind == 'fuzzy' or kind == 'id' or kind == 'radio' then
    local destination = info.resolve(node)
    if not destination then
      if kind == 'radio' then
        return desc or ''
      end
      table.insert(info.broken, node.raw)
      local setting = info.options['broken-links']
      if setting == 'mark' then
        return ('\\[BROKEN LINK: %s\\]'):format(plain_text(node.path, info))
      elseif setting then
        return ''
      end
      return desc or raw(node.raw)
    end
    local label = label_of(destination, info)
    if not desc and numbered(destination) then
      return ('#ref(<%s>, supplement: none)'):format(label)
    end
    if not desc and destination.type == 'headline' then
      desc = vim.trim(objects(destination.title, info, { no_footnote = true }))
    end
    return ('#link(<%s>)[%s]'):format(label, desc or plain_text(node.path, info))
  end
  if kind == 'coderef' then
    return desc or plain_text(node.path, info)
  end
  local path
  if kind == 'file' or kind == 'attachment' then
    path = node.path
    if path:match('^~') then
      path = vim.fn.expand(path)
    end
    if path:match('^/') then
      path = 'file://' .. path
    end
  elseif kind == 'doi' then
    path = 'https://doi.org/' .. node.path
  else
    path = kind .. ':' .. node.path
  end
  if desc then
    return ('#link(%s)[%s]'):format(str(path), desc)
  end
  return ('#link(%s)'):format(str(path))
end

--------------------------------------------------------------------------
-- Footnotes

local function footnote_reference(node, info, ctx)
  if not info.options.f or ctx.no_footnote then
    return ''
  end
  local entry, first = info.footnote(node)
  entry.type = 'footnote'
  if not first then
    return ('#footnote(<%s>)'):format(label_of(entry, info))
  end
  local inner = { in_footnote = true }
  local text
  if entry.inline then
    text = objects(entry.inline, info, inner)
  else
    text = elements(entry.definition or {}, info, inner)
  end
  text = vim.trim(text)
  local out = ('#footnote[%s]'):format(text)
  if entry.label and (info.footnote_uses[entry.label] or 0) > 1 then
    out = out .. (' <%s>'):format(label_of(entry, info))
  end
  return out
end

--------------------------------------------------------------------------
-- Math

---The math of a fragment and whether it is displayed, or nil when the
---fragment is LaTeX of another kind.
local function math_of(value)
  local inner = value:match('^%$%$(.*)%$%$$') or value:match('^\\%[(.*)\\%]$')
  if inner then
    return inner, true
  end
  inner = value:match('^%$(.*)%$$') or value:match('^\\%((.*)\\%)$')
  if inner then
    return inner, false
  end
  return nil
end

local function fragment(value, info)
  local inner, display = math_of(value)
  if not inner then
    -- a command of LaTeX has no meaning here
    table.insert(info.typst_notes, ('LaTeX left as text: %s'):format(value))
    return plain_text(value, info)
  end
  inner = vim.trim(inner)
  if info.typst_math == 'latex' then
    info.typst_mitex = true
    local fence = inner:find('`', 1, true) and '```' or '`'
    return ('#%s(%s%s%s)'):format(display and 'mitex' or 'mi', fence, fence == '```' and (' ' .. inner .. ' ') or inner, fence)
  end
  return display and ('$ ' .. inner .. ' $') or ('$' .. inner .. '$')
end

--------------------------------------------------------------------------
-- Objects

local markup = { bold = '*%s*', italic = '_%s_', underline = '#underline[%s]', strike_through = '#strike[%s]' }

objects = function(list, info, ctx)
  ctx = ctx or {}
  local options = info.options
  local out = {}
  local swallow = false
  local kept
  for index, node in ipairs(list) do
    local kind = node.type
    local text
    local pruned = false
    if kind == 'text' then
      local value = node.quoted or node.value
      value = swallow and value:gsub('^[ \t]+', '') or value
      text = Ox.quotes(plain_text(value, info), info, 'utf8')
      if ctx.verse then
        text = ctx.verse(text)
      end
      swallow = false
    elseif markup[kind] then
      local inner = objects(node.children, info, ctx)
      if options['*'] then
        text = markup[kind]:format(inner)
      else
        local marker = plain_text(({ bold = '*', italic = '/', underline = '_', strike_through = '+' })[kind], info)
        text = marker .. inner .. marker
      end
    elseif kind == 'verbatim' or kind == 'code' then
      text = raw(node.value)
    elseif kind == 'entity' then
      if options.e then
        text = plain_text(entities[node.name].utf8, info)
      else
        text = plain_text('\\' .. node.name, info)
      end
    elseif kind == 'line_break' then
      text = ' \\\n'
    elseif kind == 'subscript' or kind == 'superscript' then
      local wanted = options['^'] == true or (options['^'] == '{}' and node.braces)
      local inner = objects(node.children, info, ctx)
      if wanted then
        text = (kind == 'subscript' and '#sub[%s]' or '#super[%s]'):format(inner)
      else
        text = plain_text(kind == 'subscript' and '_' or '^', info) .. (node.braces and ('{' .. inner .. '}') or inner)
      end
    elseif kind == 'link' then
      text = link(node, info, ctx)
      swallow = text == ''
    elseif kind == 'footnote_reference' then
      text = footnote_reference(node, info, ctx)
      pruned = not options.f
    elseif kind == 'timestamp' then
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
      if wanted then
        text = ('#emph[%s]'):format(plain_text(node.value, info))
      else
        text = ''
        pruned = true
      end
    elseif kind == 'statistics_cookie' then
      text = options.stat and plain_text(node.value, info) or ''
      pruned = not options.stat
    elseif kind == 'target' then
      text = ('#metadata(none) <%s>'):format(label_of(node, info))
    elseif kind == 'radio_target' then
      text = ('#metadata(none) <%s>%s'):format(label_of(node, info), objects(node.children, info, ctx))
    elseif kind == 'latex_fragment' then
      if options.tex == false then
        text = ''
        pruned = true
      elseif options.tex == 'verbatim' then
        text = plain_text(node.value, info)
      else
        text = fragment(node.value, info)
      end
    elseif kind == 'export_snippet' then
      local shown = node.backend == 'typst'
      text = shown and node.value or ''
      swallow = not shown
    elseif kind == 'inline_src_block' or kind == 'inline_babel_call' then
      local exports = (node.header or ''):match(':exports%s+(%S+)') or 'results'
      local shown = {}
      if kind == 'inline_src_block' and (exports == 'code' or exports == 'both' or (exports == 'results' and not node.result)) then
        table.insert(shown, raw(node.value))
      end
      if node.result and (exports == 'results' or exports == 'both') then
        table.insert(shown, (objects(node.result, info, ctx)))
      end
      text = table.concat(shown, ' ')
      swallow = text == ''
    else
      text = ''
    end
    if pruned then
      swallow, kept = Html.prune(kept, list[index + 1])
    else
      kept = node
    end
    table.insert(out, text)
  end
  return table.concat(out)
end
M.objects = objects

--------------------------------------------------------------------------
-- Tables

local function is_number(text)
  return text:match('^[<>]?[%-%+%^%.%d]*%d[%-%+%^%.%deEdDx%(%)%%:]*$') ~= nil
end

local function org_table(node, info)
  if not info.options['|'] then
    return ''
  end
  local attr = attributes(node)
  local layout = Ox.table_layout(node)
  local rows, cookies, columns = layout.rows, layout.cookies, layout.columns
  if columns == 0 then
    return ''
  end
  local align = {}
  for column = 1, columns do
    if cookies[column] then
      align[column] = ({ l = 'left', r = 'right', c = 'center' })[cookies[column]]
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
  -- the rows before the first rule inside the table are its header
  local header_end
  do
    local first_rule
    for index, row in ipairs(rows) do
      if row.rule and index > 1 and not first_rule then
        first_rule = index
      elseif first_rule and not row.rule then
        header_end = first_rule - 1
        break
      end
    end
  end
  local args = {
    ('columns: %s'):format(attr.columns or tostring(columns)),
    ('align: %s'):format(attr.align or (columns == 1 and align[1] or ('(' .. table.concat(align, ', ') .. ')'))),
    ('stroke: %s'):format(attr.stroke or 'none'),
  }
  vim.list_extend(args, arguments(attr, { 'inset', 'fill', 'gutter', 'column-gutter', 'row-gutter' }))
  local function cells_of(row)
    local cells = {}
    for column = 1, columns do
      local contents = row.objects[column] and vim.trim(objects(row.objects[column], info, { in_table = true })) or ''
      table.insert(cells, '[' .. contents .. ']')
    end
    return table.concat(cells, ', ')
  end
  local header = {}
  for index, row in ipairs(rows) do
    if row.rule then
      if header_end and index == header_end + 1 and #header > 0 then
        table.insert(args, ('table.header(%s)'):format(table.concat(header, ', ')))
        header = {}
      end
      -- several rules in a row are one line
      if not (rows[index - 1] and rows[index - 1].rule) then
        table.insert(args, 'table.hline()')
      end
    elseif header_end and index <= header_end then
      table.insert(header, cells_of(row))
    else
      table.insert(args, cells_of(row))
    end
  end
  -- lines between groups of columns
  for column = 1, columns do
    if layout.left[column] and column == 1 then
      table.insert(args, 'table.vline(x: 0)')
    end
    if layout.right[column] then
      table.insert(args, ('table.vline(x: %d)'):format(column))
    end
  end
  local body = 'table(\n  ' .. table.concat(args, ',\n  ') .. ',\n)'
  return figure(node, body, info, attr)
end

--------------------------------------------------------------------------
-- Code

---A block of code: fenced, with a fence longer than any in the text.
local function raw_block(lines, lang)
  local longest = 2
  for _, line in ipairs(lines) do
    for run in line:gmatch('`+') do
      longest = math.max(longest, #run)
    end
  end
  local fence = ('`'):rep(longest + 1)
  return fence .. (lang or '') .. '\n' .. table.concat(lines, '\n') .. '\n' .. fence
end

---The lines of a block, numbered when it asks for that (`-n`, `+n`).
local function code_lines(node, info)
  local parameters = node.parameters
  local wanted = parameters and (parameters:match('^[%-%+]n') or parameters:match('%s[%-%+]n'))
  local lines = node.value
  if not wanted then
    return lines
  end
  local start = 0
  local plus = parameters:match('%+n%s*(%d*)')
  local minus = parameters:match('%-n%s+(%d+)')
  if plus then
    start = (info.line_count or 0) + (tonumber(plus) or 1) - 1
  elseif minus then
    start = tonumber(minus) - 1
  end
  info.line_count = start + #lines
  local width = #tostring(#lines + start)
  local out = {}
  for index, line in ipairs(lines) do
    table.insert(out, ('%' .. width .. 'd  '):format(start + index) .. line)
  end
  return out
end

-- names of languages that Typst knows under another name
local languages = { ['emacs-lisp'] = 'lisp', elisp = 'lisp', shell = 'sh', ['c++'] = 'cpp', conf = 'ini', typst = 'typ' }

--------------------------------------------------------------------------
-- Lists

local function plain_list(node, info, ctx)
  local out = {}
  for _, item in ipairs(node.items) do
    local contents = vim.trim(elements(item.children, info, { holder = 'item', in_footnote = ctx.in_footnote }))
    local box = ({ on = '☑ ', off = '☐ ', trans = '⊟ ' })[item.checkbox] or ''
    local marker
    if node.kind == 'descriptive' then
      local tag = item.tag and vim.trim(objects(item.tag, info, {})) or ''
      marker = '/ ' .. box .. tag:gsub(':', '\\:') .. ': '
      box = ''
    elseif node.kind == 'ordered' then
      marker = item.counter and (item.counter .. '. ') or '+ '
    else
      marker = '- '
    end
    table.insert(out, close(marker .. hang(box .. contents, 2), item.post_blank))
  end
  return with_label(node, table.concat(out), info)
end

--------------------------------------------------------------------------
-- Elements

local function element(node, info, ctx)
  local kind = node.type
  local options = info.options
  if kind == 'paragraph' then
    local picture = Ox.standalone_image and Ox.standalone_image(node) or nil
    if picture and is_image(picture) then
      local attr = attributes(node)
      local call = image_call(picture, info, attr)
      if node.caption then
        return figure(node, call, info, attr)
      end
      return with_label(node, ('#align(center, %s)'):format(call), info, true)
    end
    local only_timestamps = true
    for _, object in ipairs(node.children) do
      if object.type ~= 'timestamp' and not (object.type == 'text' and object.value:match('^%s*$')) then
        only_timestamps = false
        break
      end
    end
    local contents = objects(node.children, info, { paragraph = node, only_timestamps = only_timestamps, in_footnote = ctx.in_footnote })
    if options['\\n'] then
      contents = contents:gsub('([^\n])\n([^\n])', '%1 \\\n%2')
    end
    -- the first line must not read as a heading, a list or a term
    contents = contents:gsub('^([ \t]*)([%-%+/=])', '%1\\%2'):gsub('^([ \t]*%d+)%.', '%1\\.')
    return with_label(node, contents, info)
  elseif kind == 'plain_list' then
    return plain_list(node, info, ctx)
  elseif kind == 'table' then
    return org_table(node, info)
  elseif kind == 'src_block' or kind == 'example_block' then
    local lines = code_lines(node, info)
    if #lines == 0 or not nonblank(table.concat(lines, '\n')) then
      return nil
    end
    local lang = kind == 'src_block' and node.lang and (languages[node.lang:lower()] or node.lang:lower()) or nil
    if lang and not lang:match('^[%w_%-%+#]+$') then
      lang = nil
    end
    local block = raw_block(lines, lang)
    if node.caption then
      return figure(node, block, info, attributes(node))
    end
    return with_label(node, block, info, true)
  elseif kind == 'fixed_width' then
    if not options[':'] then
      return nil
    end
    return with_label(node, raw_block(node.value), info, true)
  elseif kind == 'quote_block' then
    local attr = attributes(node)
    local args = { 'block: true' }
    vim.list_extend(args, arguments(attr, { 'attribution', 'quotes' }))
    return with_label(node, ('#quote(%s)[\n%s]'):format(table.concat(args, ', '), close(vim.trim(elements(node.children, info, ctx)), 0)), info, true)
  elseif kind == 'center_block' then
    return with_label(node, ('#align(center)[\n%s]'):format(close(vim.trim(elements(node.children, info, ctx)), 0)), info, true)
  elseif kind == 'verse_block' then
    local function verse(text)
      -- a line ends with a break; the blanks that start one are kept
      text = text:gsub('\n([ \t]+)', function(space)
        return ('\n#h(%dem)'):format(math.ceil(#space / 2))
      end)
      return (text:gsub('([^\n])\n', '%1 \\\n'))
    end
    local contents = vim.trim(objects(node.children, info, { verse = verse })):gsub(' \\$', ''):gsub(' \\\n\n', '\n\n')
    return with_label(node, ('#block(inset: (left: 2em))[\n%s\n]'):format(contents), info, true)
  elseif kind == 'special_block' then
    info.typst_blocks = true
    local body = close(vim.trim(elements(node.children, info, ctx)), 0)
    return with_label(node, ('#org-block(%s)[\n%s]'):format(str(node.kind), body), info, true)
  elseif kind == 'dynamic_block' then
    return elements(node.children, info, ctx)
  elseif kind == 'drawer' then
    if not Ox.with_drawer(info, node.name) then
      return nil
    end
    return elements(node.children, info, ctx)
  elseif kind == 'horizontal_rule' then
    return '#line(length: 100%)'
  elseif kind == 'export_block' then
    return node.backend == 'typst' and table.concat(node.value, '\n') or nil
  elseif kind == 'keyword' then
    if node.key == 'typst' then
      return node.value
    elseif node.key == 'toc' then
      local depth = tonumber(node.value:match('%d+'))
      if node.value:match('headlines') then
        return depth and ('#outline(depth: %d)'):format(depth) or '#outline()'
      elseif node.value:match('tables') then
        return '#outline(title: [List of Tables], target: figure.where(kind: table))'
      elseif node.value:match('listings') then
        return '#outline(title: [List of Listings], target: figure.where(kind: raw))'
      end
    end
    return nil
  elseif kind == 'latex_environment' then
    if options.tex == false then
      return nil
    end
    if info.typst_math == 'latex' and options.tex ~= 'verbatim' then
      info.typst_mitex = true
      return '#mitex(' .. raw_block(node.value) .. ')'
    end
    table.insert(info.typst_notes, ('A LaTeX environment is written as code: %s'):format(vim.trim(node.value[1] or '')))
    return raw_block(node.value, 'latex')
  elseif kind == 'planning' then
    if not options.p then
      return nil
    end
    local parts = {}
    for _, word in ipairs({ 'CLOSED', 'DEADLINE', 'SCHEDULED' }) do
      local stamp = node.value:match(word .. ':%s*([<%[][^>%]]*[>%]])')
      if stamp then
        table.insert(parts, ('*%s:* #emph[%s]'):format(word, plain_text(stamp, info)))
      end
    end
    -- what follows starts on a line of its own
    return table.concat(parts, ' ') .. (ctx.index < ctx.count and ' \\' or '')
  elseif kind == 'clock' then
    if not options.c then
      return nil
    end
    local stamp = node.value:match('(%[[^%]]*%]%-%-%[[^%]]*%])') or node.value:match('(%[[^%]]*%])') or ''
    local duration = node.value:match('=>%s*(%S+)')
    return ('*CLOCK:* #emph[%s%s]'):format(plain_text(stamp, info), duration and (' (%s)'):format(duration) or '') .. (ctx.index < ctx.count and ' \\' or '')
  end
  return nil
end

elements = function(list, info, ctx)
  local out = {}
  for index, node in ipairs(list) do
    local text = element(node, info, vim.tbl_extend('force', ctx, { index = index, count = #list }))
    local written = close(text, node.post_blank)
    -- two paragraphs, or a list and what follows it, need an empty line
    -- between them to stay apart
    local following = list[index + 1]
    if written ~= '' and following and (node.post_blank or 0) == 0 then
      if
        node.type == 'plain_list'
        or node.type == 'export_block'
        or node.type == 'keyword'
        or (node.type == 'paragraph' and following.type == 'paragraph')
      then
        written = written .. '\n'
      end
    end
    table.insert(out, written)
  end
  return table.concat(out)
end
M.elements = elements

--------------------------------------------------------------------------
-- Entries

local headlines

local function format_title(headline, info, title)
  local options = info.options
  local parts = {}
  if options.todo and headline.todo then
    table.insert(parts, ('#text(fill: %s)[%s] '):format(headline.done and 'olive' or 'maroon', plain_text(headline.todo, info)))
  end
  if options.pri and headline.priority then
    table.insert(parts, ('\\[\\#%s\\] '):format(headline.priority))
  end
  table.insert(parts, title)
  if options.tags and #headline.tags > 0 then
    local tags = {}
    for _, tag in ipairs(headline.tags) do
      table.insert(tags, plain_text(tag, info))
    end
    table.insert(parts, (' #h(1fr) #text(size: 0.8em, weight: "regular")[#smallcaps[%s]]'):format(table.concat(tags, ':')))
  end
  return table.concat(parts)
end

local function headline_typst(headline, info)
  local level = headline.rel_level
  local title = vim.trim(objects(headline.title, info, {}))
  local full = format_title(headline, info, title)
  local body = ''
  if headline.has_section then
    body = close(elements(headline.section or {}, info, { headline = headline }), 0)
  end
  local below = headlines(headline, info)
  local contents = (nonblank(body) and nonblank(below)) and (body .. '\n' .. below) or (body .. below)
  local label = wants_label(headline, info) and (' <' .. label_of(headline, info) .. '>') or ''
  if headline.low_level and info.typst_slides then
    -- on a slide, an entry below the frames is a block
    local anchor = label ~= '' and ('#metadata(none)' .. label .. '\n') or ''
    return anchor .. ('#org-slide-block[%s][\n%s]\n'):format(full, close(vim.trim(contents), 0))
  end
  if headline.low_level then
    -- an entry below the levels that are headings is an item of a list
    local marker = headline.numbers and '+ ' or '- '
    local anchor = label ~= '' and ('#metadata(none)' .. label .. ' ') or ''
    return marker .. hang(anchor .. full .. (nonblank(contents) and ('\n\n' .. vim.trim(contents)) or ''), 2) .. '\n'
  end
  local unnumbered = headline.properties and headline.properties.UNNUMBERED
  local head
  if info.options.num and not headline.numbers and not info.typst_slides then
    local args = { ('level: %d'):format(level), 'numbering: none' }
    if unnumbered == 'notoc' then
      table.insert(args, 'outlined: false')
    end
    head = ('#heading(%s)[%s]%s'):format(table.concat(args, ', '), full, label)
  else
    head = ('='):rep(level) .. ' ' .. full .. label
  end
  return head .. '\n' .. (nonblank(contents) and ('\n' .. contents) or '')
end

headlines = function(node, info)
  local out = {}
  for _, child in ipairs(node.children) do
    table.insert(out, close(headline_typst(child, info), 1))
  end
  return table.concat(out)
end

---@param doc table
---@param info table
---@return string
function M.body(doc, info)
  info.typst_labels = info.typst_labels or {}
  info.typst_targets = info.typst_targets or {}
  info.typst_notes = info.typst_notes or {}
  info.footnote_uses = {}
  -- what the links of the document point to, and how often a footnote is used
  local function visit(element)
    if element.type == 'footnote_reference' and element.label then
      info.footnote_uses[element.label] = (info.footnote_uses[element.label] or 0) + 1
    elseif element.type == 'link' and (element.kind == 'custom-id' or element.kind == 'fuzzy' or element.kind == 'id' or element.kind == 'radio') then
      local destination = info.resolve(element)
      if destination then
        info.typst_targets[destination] = true
      end
    end
  end
  local function count(node)
    Ox.walk(node, visit)
    for _, child in ipairs(node.children) do
      count(child)
    end
  end
  count(doc)
  for _, definition in pairs(doc.footnotes) do
    Ox.walk(definition, visit)
  end
  local body = close(elements(doc.section or {}, info, {}), 1) .. headlines(doc, info)
  -- citations need a bibliography in the document
  if info.cite and info.cite.typst and not info.cite.typst_printed then
    body = close(body, 1) .. require('orgmode.export.cite_typst').bibliography(info.cite, '', info) .. '\n'
  end
  return (body:gsub('\n\n\n+', '\n\n'):gsub('\n+$', '\n'))
end

--------------------------------------------------------------------------
-- The document

---Which math a document is written in: 'typst' or 'latex'.
local function math_syntax(info)
  local wanted = info.keywords.TYPST_MATH
  if not wanted then
    local ok, config = pcall(require, 'orgmode.config')
    wanted = ok and config.org_typst_math or nil
  end
  return tostring(wanted or 'typst'):lower() == 'latex' and 'latex' or 'typst'
end

---The lines every document starts with (`org_typst_header`).
local function configured_header()
  local ok, config = pcall(require, 'orgmode.config')
  local header = ok and config.org_typst_header or nil
  if type(header) == 'table' then
    return table.concat(header, '\n')
  end
  return type(header) == 'string' and header ~= '' and header or nil
end

---@param lines string[]
---@param opts? table see Ox.prepare
---@return string typst, table info
function M.export(lines, opts)
  opts = vim.tbl_extend('force', { backend = 'typst' }, opts or {})
  local doc, info = Ox.prepare(lines, opts)
  local keywords = info.keywords
  local options = info.options
  info.typst_math = math_syntax(info)
  info.typst_slides = opts.slides and true or false
  info.typst_labels, info.typst_targets, info.typst_notes = {}, {}, {}
  local body = M.body(doc, info)
  local function imports()
    local out = {}
    if info.typst_mitex then
      local ok, config = pcall(require, 'orgmode.config')
      table.insert(out, ('#import "@preview/mitex:%s": mi, mitex'):format(ok and config.org_typst_mitex_version or '0.2.7'))
    end
    if info.typst_blocks then
      table.insert(out, '// A block such as #+begin_note: define org-block again to change how it looks')
      table.insert(out, '#let org-block(kind, body) = block(inset: (left: 1em), stroke: (left: 1pt + gray), body)')
    end
    return out
  end
  if opts.body_only then
    local head = imports()
    return (#head > 0 and (table.concat(head, '\n') .. '\n\n') or '') .. body, info
  end
  local title = vim.trim(objects(info.title, info, { no_footnote = true }))
  local subtitle = keywords.SUBTITLE and vim.trim(objects(Parse.inline(keywords.SUBTITLE), info, {})) or ''
  local author = options.author and info.author or ''
  local date = options.date and info.date and vim.trim(objects(Parse.inline(info.date), info, {})) or ''
  local email = options.email and keywords.EMAIL or ''
  local out = {
    '// What the org file says about itself, for the lines below and for a template',
    ('#let org-title = [%s]'):format(title),
    ('#let org-subtitle = [%s]'):format(subtitle),
    ('#let org-author = %s'):format(str(author)),
    ('#let org-email = %s'):format(str(email)),
    ('#let org-date = [%s]'):format(date),
    '',
  }
  local document = {}
  if nonblank(title) then
    table.insert(document, 'title: org-title')
  end
  if nonblank(author) then
    table.insert(document, 'author: org-author')
  end
  if keywords.KEYWORDS then
    local words = {}
    for word in keywords.KEYWORDS:gmatch('[^,]+') do
      table.insert(words, str(vim.trim(word)))
    end
    table.insert(document, ('keywords: (%s,)'):format(table.concat(words, ', ')))
  end
  if keywords.DESCRIPTION then
    table.insert(document, ('description: %s'):format(str(keywords.DESCRIPTION)))
  end
  if #document > 0 then
    table.insert(out, ('#set document(%s)'):format(table.concat(document, ', ')))
  end
  if info.language and info.language ~= 'en' and info.language:match('^%a%a%a?$') then
    table.insert(out, ('#set text(lang: %s)'):format(str(info.language)))
  end
  if info.typst_slides then
    local frame = type(options.H) == 'number' and options.H or 1
    table.insert(out, '#set page(paper: "presentation-16-9", margin: (x: 2cm, y: 1.5cm))')
    table.insert(out, '#set text(size: 22pt)')
    table.insert(out, '// a block: an entry below the frames')
    table.insert(out, '#let org-slide-block(title, body) = block(width: 100%, inset: (left: 0.8em, y: 0.4em), stroke: (left: 2pt + gray))[#strong(title) #linebreak() #body]')
    for level = 1, frame - 1 do
      table.insert(out, ('#show heading.where(level: %d): it => { pagebreak(weak: true); align(center + horizon, text(size: 1.4em, it)) }'):format(level))
    end
    table.insert(out, ('#show heading.where(level: %d): it => { pagebreak(weak: true); it; v(0.5em) }'):format(frame))
  elseif options.num then
    table.insert(out, '#set heading(numbering: "1.1")')
  end
  -- quotes are written as org decides them (`':t`), not by Typst
  table.insert(out, '#set smartquote(enabled: false)')
  vim.list_extend(out, imports())
  local header = configured_header()
  if header then
    table.insert(out, header)
  end
  if keywords.TYPST_HEADER then
    table.insert(out, keywords.TYPST_HEADER)
  end
  table.insert(out, '')
  if options.title and nonblank(title) then
    local block = { '#align(center)[', '  #text(size: 1.7em, weight: "bold")[#org-title]' }
    if nonblank(subtitle) then
      table.insert(block, '  #linebreak() #text(size: 1.2em)[#org-subtitle]')
    end
    if nonblank(author) then
      table.insert(block, '  #linebreak() #org-author')
    end
    if nonblank(email) then
      table.insert(block, '  #linebreak() #link("mailto:" + org-email)')
    end
    if nonblank(date) then
      table.insert(block, '  #linebreak() #org-date')
    end
    table.insert(block, ']')
    if info.typst_slides then
      -- the title has a slide of its own
      block[1] = '#align(center + horizon)['
    end
    table.insert(out, table.concat(block, '\n'))
    table.insert(out, '')
  end
  if options.toc and info.typst_slides then
    table.insert(out, '#pagebreak(weak: true)')
  end
  if options.toc then
    table.insert(out, type(options.toc) == 'number' and ('#outline(depth: %d)'):format(options.toc) or '#outline()')
    table.insert(out, '')
  end
  return table.concat(out, '\n') .. '\n' .. body, info
end

return M
