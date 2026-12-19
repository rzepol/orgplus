-- LaTeX export, as Emacs writes it (ox-latex.el) with its default settings.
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

---`#+ATTR_LATEX: :width 5cm :float t` as a table.
local function attributes(element, backend)
  local text = element and element.attr and element.attr[backend or 'latex']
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

local function protect(text)
  return (text:gsub('[\\{}%$%%&_#~%^]', '\\%0'))
end

local function plain_text(text, info)
  local special = info.options['-']
  local out = {}
  local pos = 1
  while pos <= #text do
    local char = text:sub(pos, pos)
    if char == '\\' then
      local following = text:sub(pos + 1, pos + 1)
      if special and following == '-' then
        table.insert(out, '\\')
      elseif special then
        -- the character after the backslash is written as it is
        table.insert(out, '$\\backslash$' .. following)
        pos = pos + 1
      else
        table.insert(out, '$\\backslash$')
      end
    elseif char == '~' then
      table.insert(out, '\\textasciitilde{}')
    elseif char == '^' then
      table.insert(out, '\\^{}')
    elseif char:match('[%%%$#&{}_]') then
      table.insert(out, '\\' .. char)
    else
      table.insert(out, char)
    end
    pos = pos + 1
  end
  local result = table.concat(out)
  result = (' ' .. result .. ' '):gsub('(%W)(L?a?TeX)(%W)', function(before, word, after)
    if word == 'TeX' or word == 'LaTeX' then
      return before .. '\\' .. word .. '{}' .. after
    end
  end):sub(2, -2)
  if special then
    result = result:gsub('%.%.%.', '\\ldots{}')
  end
  if info.options['\\n'] then
    result = result:gsub('[ \t]*\n', '\\\\\n')
  end
  result = result:gsub('^(%s*)%[', '%1{[}'):gsub('(\n%s*)%[', '%1{[}')
  return result
end
M.plain_text = plain_text

local function texttt(text)
  local out = text:gsub('[\\{}%$%%&_#~%^]', function(char)
    if char == '\\' then
      return '\\textbackslash{}'
    elseif char == '~' then
      return '\\textasciitilde{}'
    elseif char == '^' then
      return '\\textasciicircum{}'
    end
    return '\\' .. char
  end)
  out = out:gsub('%-%-', '-{}-{}'):gsub('<<', '<{}<{}'):gsub('>>', '>{}>{}')
  return '\\texttt{' .. out .. '}'
end

local function label_of(node, info, force)
  local user
  if node.type == 'headline' then
    user = node.properties and node.properties.CUSTOM_ID
  elseif node.type == 'target' then
    user = node.value
  elseif node.type ~= 'drawer' then
    -- what a block wrote counts as named, even without a name (as in Emacs)
    user = node.name or node.results
  end
  if not user and not force then
    return nil
  end
  local prefix = ''
  if node.type == 'headline' then
    prefix = 'sec:'
  elseif node.type == 'table' then
    prefix = 'tab:'
  elseif node.type == 'src_block' then
    prefix = 'lst:'
  elseif node.type == 'paragraph' and node.caption then
    prefix = 'fig:'
  end
  -- the generated reference, not the custom id (as Emacs by default)
  local saved = node.properties and node.properties.CUSTOM_ID
  if saved then
    node._latex_ref = node._latex_ref or ('org' .. vim.fn.sha256('latex:' .. saved):sub(1, 7))
    return prefix .. node._latex_ref
  end
  return prefix .. info.ref(node)
end

local function wrap_label(node, output, info)
  local label = label_of(node, info)
  if not label or not nonblank(output) then
    return output
  end
  return ('\\phantomsection\n\\label{%s}\n'):format(label) .. output
end

local objects, elements

--- Beamer: "<1->" when LIST starts with the snippet @@beamer:<1->@@.
local function overlay_of(list)
  local first = list and list[1]
  if first and first.type == 'export_snippet' and first.backend == 'beamer' and first.value:match('^<.*>$') then
    return first.value
  end
  return nil
end

--- Beamer: an argument between its brackets. KIND is 'action' (<x>),
--- 'defaction' ([<x>]) or 'option' ([x]).
local function beamer_argument(argument, kind)
  if not argument or not argument:match('%S') then
    return ''
  end
  local function unbracket(open, shut, text)
    local inner = text:match('^' .. vim.pesc(open) .. '(.*)' .. vim.pesc(shut) .. '$')
    return inner or text
  end
  if kind == 'action' then
    return ('<%s>'):format(unbracket('<', '>', argument))
  elseif kind == 'defaction' then
    return ('[<%s>]'):format(unbracket('<', '>', unbracket('[', ']', argument)))
  end
  return ('[%s]'):format(unbracket('[', ']', argument))
end

local function beamer_action(action)
  if not action then
    return ''
  end
  return beamer_argument(action, action:match('^%[.*%]$') and 'defaction' or 'action')
end

---`\caption{\label{...}text}` for a float.
local function caption_string(node, info)
  local label = label_of(node, info)
  local label_text = label and ('\\label{%s}'):format(label) or ''
  if not node.caption then
    return label and (label_text .. '\n') or ''
  end
  return ('\\caption{%s%s}\n'):format(label_text, objects(node.caption, info))
end

local image_extensions = { pdf = true, jpeg = true, jpg = true, png = true, ps = true, eps = true, tikz = true, pgf = true, svg = true }

local function is_image(node)
  if node.type ~= 'link' or node.children or node.kind ~= 'file' then
    return false
  end
  local extension = node.path:match('%.(%w+)$')
  return extension ~= nil and image_extensions[extension:lower()] == true
end

local function inline_image(node, info, ctx)
  local paragraph = ctx.paragraph
  local attr = attributes(paragraph)
  local path = node.path
  if path:match('^[/~]') then
    path = vim.fn.expand(path)
  end
  local extension = path:match('%.(%w+)$'):lower()
  -- a float only when the picture is alone in its paragraph
  local alone = true
  for _, object in ipairs(paragraph and paragraph.children or {}) do
    if object ~= node and not (object.type == 'text' and object.value:match('^%s*$')) then
      alone = false
    end
  end
  local float = 'nonfloat'
  if alone then
    local setting = attr.float
    if setting == 'wrap' or setting == 'sideways' or setting == 'multicolumn' then
      float = setting
    elseif setting == 't' then
      float = 'figure'
    elseif setting == false then
      float = 'nonfloat'
    elseif setting then
      float = setting
    elseif paragraph and (paragraph.caption or nonblank(attr.caption or '')) then
      float = 'figure'
    end
  end
  local placement = attr.placement or (float == 'wrap' and '{l}{0.5\\textwidth}') or (float == 'figure' and '[htbp]') or ''
  local center = not ctx.in_link
  if center and attr.center ~= nil then
    center = attr.center and attr.center ~= 'nil'
  end
  local scale = float ~= 'wrap' and attr.scale or ''
  local width, height = '', ''
  if not nonblank(scale or '') then
    width = attr.width or (attr.height and '') or (float == 'wrap' and '0.48\\textwidth') or '.9\\linewidth'
    height = attr.height or ''
  end
  local options = (attr.options or ''):gsub('^%[(.*)%]$', '%1')
  local code
  if extension == 'tikz' or extension == 'pgf' then
    code = ('\\input{%s}'):format(path)
    if nonblank(options) then
      code = ('\\begin{tikzpicture}[%s]\n%s\n\\end{tikzpicture}'):format(options, code)
    end
    if nonblank(scale or '') then
      code = ('\\scalebox{%s}{%s}'):format(scale, code)
    elseif nonblank(width) or nonblank(height) then
      code = ('\\resizebox{%s}{%s}{%s}'):format(nonblank(width) and width or '!', nonblank(height) and height or '!', code)
    end
  else
    if nonblank(scale or '') then
      options = options .. ',scale=' .. scale
    else
      if nonblank(width) then
        options = options .. ',width=' .. width
      end
      if nonblank(height) then
        options = options .. ',height=' .. height
      end
    end
    options = options:gsub('^,', '')
    code = ('\\includegraphics%s{%s}'):format(options ~= '' and ('[' .. options .. ']') or '', path)
    if extension == 'svg' then
      code = code:gsub('^\\includegraphics', '\\includesvg'):gsub('%.svg}', '}')
    end
  end
  local caption = paragraph and caption_string(paragraph, info) or ''
  local centering = center and '\\centering' or ''
  if float == 'wrap' then
    return ('\\begin{wrapfigure}%s\n%s\n%s\n%s\\end{wrapfigure}'):format(placement, centering, code, caption)
  elseif float == 'sideways' then
    return ('\\begin{sidewaysfigure}\n%s\n%s\n%s\\end{sidewaysfigure}'):format(centering, code, caption)
  elseif float == 'multicolumn' then
    return ('\\begin{figure*}%s\n%s\n%s\n%s\\end{figure*}'):format(placement, centering, code, caption)
  elseif float == 'figure' then
    return ('\\begin{figure}%s\n%s\n%s\n%s\\end{figure}'):format(placement, centering, code, caption)
  elseif float ~= 'nonfloat' then
    return ('\\begin{%s}%s\n%s\n%s\n%s\\end{%s}'):format(float, placement, centering, code, caption, float)
  elseif center then
    return ('\\begin{center}\n%s\n%s\\end{center}'):format(code, caption)
  end
  return code .. caption
end

local function link(node, info, ctx)
  local desc = node.children and objects(node.children, info, ctx) or nil
  -- a picture as the description
  local picture = node.children and #node.children == 1 and node.children[1].type == 'text' and node.children[1].value:match('^file:(%S+)$')
  if picture and is_image({ type = 'link', kind = 'file', path = picture }) then
    desc = inline_image({ type = 'link', kind = 'file', path = picture }, info, { in_link = true })
  end
  if desc == '' then
    desc = nil
  end
  local kind = node.kind
  if is_image(node) then
    return inline_image(node, info, ctx)
  end
  if kind == 'custom-id' or kind == 'fuzzy' or kind == 'id' then
    local destination = info.resolve(node)
    if not destination then
      table.insert(info.broken, node.raw)
      local setting = info.options['broken-links']
      if setting == 'mark' then
        return ('{[}BROKEN LINK: %s]'):format(plain_text(node.path, info))
      elseif setting then
        return ''
      end
      return ('\\texttt{%s}'):format(desc or plain_text(node.raw, info))
    end
    local label = label_of(destination, info, true)
    if destination.type == 'headline' then
      if not desc and destination.numbers then
        return ('\\ref{%s}'):format(label)
      end
      return ('\\hyperref[%s]{%s}'):format(label, desc or objects(destination.title, info, ctx))
    end
    if not desc then
      return ('\\ref{%s}'):format(label)
    end
    return ('\\hyperref[%s]{%s}'):format(label, desc)
  end
  if kind == 'coderef' then
    return desc or plain_text(node.path, info)
  end
  if kind == 'radio' then
    local destination = info.resolve(node)
    return destination and ('\\hyperref[%s]{%s}'):format(info.ref(destination), desc or '') or (desc or '')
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
  path = protect(path)
  if desc then
    return ('\\href{%s}{%s}'):format(path, desc)
  end
  return ('\\url{%s}'):format(path)
end

local function footnote_text(entry, info, ctx)
  local inner = { in_footnote = true, delayed = {} }
  local text
  if entry.inline then
    text = objects(entry.inline, info, inner)
  else
    text = elements(entry.definition or {}, info, inner)
  end
  -- no empty lines inside a footnote
  text = vim.trim(text):gsub('\n[ \t]*\n+', '\n')
  return text, inner.delayed
end

local function delayed_definitions(delayed, info)
  local out = {}
  for _, entry in ipairs(delayed) do
    local text, more = footnote_text(entry, info)
    table.insert(out, ('\\footnotetext[%d]{\\label{%s}%s}'):format(entry.n, info.ref(entry), text))
    table.insert(out, delayed_definitions(more, info))
  end
  return table.concat(out)
end

local function footnote_reference(node, info, ctx, previous)
  if not info.options.f then
    return ''
  end
  local separator = previous and previous.type == 'footnote_reference' and '\\textsuperscript{,}\\,' or ''
  local entry, first = info.footnote(node)
  entry.type = 'footnote'
  if not first then
    return separator .. ('\\textsuperscript{\\ref{%s}}'):format(info.ref(entry))
  end
  if ctx.in_footnote or ctx.in_table or ctx.in_item_tag then
    table.insert(ctx.delayed, entry)
    return separator .. '\\footnotemark'
  end
  local text, delayed = footnote_text(entry, info, ctx)
  local label = ''
  if entry.label and (info.footnote_uses[entry.label] or 0) > 1 then
    label = ('\\label{%s}'):format(info.ref(entry))
  end
  return separator .. ('\\footnote{%s%s}'):format(text, label) .. delayed_definitions(delayed, info)
end

local markup = { bold = '\\textbf{%s}', italic = '\\emph{%s}', underline = '\\uline{%s}', strike_through = '\\sout{%s}' }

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
      if ctx.verse then
        -- the blanks after an object are the object's, not the start of a line
        local blank = index > 1 and value:match('^[ \t]+') or ''
        text = blank .. ctx.verse(plain_text(value:sub(#blank + 1), info))
      else
        text = plain_text(value, info)
      end
      text = Ox.quotes(text, info, 'latex')
      swallow = false
    elseif markup[kind] then
      if options['*'] and kind == 'bold' and info.beamer then
        text = ('\\alert%s{%s}'):format(overlay_of(node.children) or '', objects(node.children, info, ctx))
      elseif options['*'] then
        text = markup[kind]:format(objects(node.children, info, ctx))
      else
        local marker = plain_text(({ bold = '*', italic = '/', underline = '_', strike_through = '+' })[kind], info)
        text = marker .. objects(node.children, info, ctx) .. marker
      end
    elseif kind == 'verbatim' or kind == 'code' then
      text = texttt(node.value)
    elseif kind == 'entity' then
      if options.e then
        local entity = entities[node.name]
        text = entity.math and ('\\(' .. entity.latex .. '\\)') or entity.latex
      else
        text = plain_text('\\' .. node.name, info)
      end
    elseif kind == 'line_break' then
      text = '\\\\\n'
    elseif kind == 'subscript' or kind == 'superscript' then
      local wanted = options['^'] == true or (options['^'] == '{}' and node.braces)
      local inner = objects(node.children, info, ctx)
      if wanted then
        text = (kind == 'subscript' and '\\textsubscript{%s}' or '\\textsuperscript{%s}'):format(inner)
      else
        text = plain_text(kind == 'subscript' and '_' or '^', info) .. (node.braces and ('\\{' .. inner .. '\\}') or inner)
      end
    elseif kind == 'link' then
      text = link(node, info, ctx)
      if info.beamer and text then
        local changed
        text, changed = text:gsub('^\\hyperref%[(.-)%]', function(label)
          return ('\\hyperlink%s{%s}'):format(overlay_of(node.children) or '', label)
        end, 1)
        local over = changed == 0 and ctx.paragraph and attributes(ctx.paragraph, 'beamer').overlay
        if over then
          text = text:gsub('\\include(graphics)', '\\include%1' .. over:gsub('%%', '%%%%'), 1)
        end
      end
      swallow = text == ''
    elseif kind == 'footnote_reference' then
      text = ctx.no_footnote and '' or footnote_reference(node, info, ctx, list[index - 1])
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
        -- the blanks after a date are also written inside it (as Emacs does)
        local following = list[index + 1]
        local blank = following and following.type == 'text' and following.value:match('^[ \t]+') or ''
        text = ('\\textit{%s}'):format(plain_text(node.value .. blank, info))
      else
        text = ''
        pruned = true
      end
    elseif kind == 'statistics_cookie' then
      text = options.stat and node.value:gsub('%%', '\\%%') or ''
      pruned = not options.stat
    elseif kind == 'target' then
      text = ('\\label{%s}'):format(label_of(node, info, true))
    elseif kind == 'radio_target' then
      if info.beamer then
        text = ('\\hypertarget%s{%s}{%s}'):format(overlay_of(node.children) or '', info.ref(node), objects(node.children, info, ctx))
      else
        text = ('\\label{%s}%s'):format(info.ref(node), objects(node.children, info, ctx))
      end
    elseif kind == 'latex_fragment' then
      local value = node.value
      -- $x$ becomes \\(x\\); $$x$$ stays
      local single = not value:match('^%$%$') and value:match('^%$(.*)%$$')
      text = single and ('\\(' .. single .. '\\)') or value
    elseif kind == 'export_snippet' then
      local shown = node.backend == 'latex'
      -- Beamer: an overlay that starts its paragraph or object belongs to
      -- what holds it (an item, bold text, a link) and is not written here
      if info.beamer and node.backend == 'beamer' and not (index == 1 and node.value:match('^<.*>$')) then
        shown = true
      end
      text = shown and node.value or ''
      swallow = not shown
    elseif kind == 'inline_src_block' or kind == 'inline_babel_call' then
      local exports = (node.header or ''):match(':exports%s+(%S+)') or 'results'
      local shown = {}
      if kind == 'inline_src_block' and (exports == 'code' or exports == 'both' or (exports == 'results' and not node.result)) then
        table.insert(shown, texttt(node.value))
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
    -- the indentation before an object that is left out stays as one blank
    if index == 1 and text == '' and kind ~= 'text' and ctx.paragraph and ctx.paragraph.indented and ctx.paragraph.children == list then
      text = ' '
    end
    table.insert(out, text)
  end
  return table.concat(out)
end
M.objects = objects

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
  local align = {}
  for column = 1, columns do
    if cookies[column] then
      align[column] = cookies[column]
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
      align[column] = (total > 0 and numbers / total >= 0.5) and 'r' or 'l'
    end
  end
  local environment = attr.environment or 'tabular'
  local long = environment == 'longtable' or environment == 'longtabu'
  -- the rows before the first rule are a header when rows follow it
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
  local header_start = header_end and ((rows[1].rule and 2) or 1)
  local delayed = {}
  local body, head = {}, {}
  -- the rules of the package booktabs (org-latex-tables-booktabs)
  local booktabs = require('orgmode.config').org_latex_tables_booktabs and true or false
  if attr.booktabs ~= nil then
    booktabs = attr.booktabs and true or false
  end
  if booktabs then
    info.latex_uses = info.latex_uses or {}
    info.latex_uses.booktabs = true
  end
  for index, row in ipairs(rows) do
    if row.rule then
      if booktabs then
        table.insert(body, index == 1 and '\\toprule' or (index == #rows and '\\bottomrule' or '\\midrule'))
      else
        table.insert(body, '\\hline')
      end
    else
      local cells = {}
      for column = 1, #row.cells do
        table.insert(cells, (objects(row.objects[column], info, { in_table = true, delayed = delayed })))
      end
      local line = table.concat(cells, ' & ')
      if header_end and index <= header_end then
        table.insert(head, line)
      end
      line = line .. '\\\\'
      if long and index == header_end then
        line = line
          .. ('\n\\hline\n\\endfirsthead\n\\multicolumn{%d}{l}{Continued from previous page} \\\\\n%s\n%s \\\\\n\n\\hline\n\\endhead\n\\hline\\multicolumn{%d}{r}{Continued on next page} \\\\\n\\endfoot\n\\endlastfoot'):format(
            columns,
            index == header_start and '\\hline\n' or '',
            table.concat(head, '\\\\\n'),
            columns
          )
      end
      if booktabs and index == 1 then
        line = '\\toprule\n' .. line
      end
      if booktabs and index == #rows then
        line = line .. '\n\\bottomrule'
      end
      table.insert(body, line)
    end
  end
  local bordered = {}
  for column = 1, columns do
    table.insert(bordered, ((column == 1 and layout.left[column]) and '|' or '') .. align[column] .. (layout.right[column] and '|' or ''))
  end
  local alignment = attr.align or table.concat(bordered)
  local contents = table.concat(body, '\n') .. '\n'
  local caption = caption_string(node, info)
  local notes = delayed_definitions(delayed, info)
  if long then
    return ('\\begin{%s}{%s}\n%s%s\\end{%s}'):format(environment, alignment, nonblank(caption) and (caption .. '\\\\\n') or '', contents, environment) .. notes
  end
  local width = ''
  if attr.width and environment ~= 'tabular' then
    width = (environment == 'tabu') and (' to %s '):format(attr.width) or ('{%s}'):format(attr.width)
  end
  local tabular = ('\\begin{%s}%s%s{%s}\n%s\\end{%s}'):format(environment, attr.options and ('[%s]'):format(attr.options) or '', width, alignment, contents, environment)
  local float
  if attr.float == false then
    float = nil
  elseif attr.float == 'sideways' or attr.float == 'sidewaystable' then
    float = 'sidewaystable'
  elseif attr.float == 'multicolumn' then
    float = 'table*'
  elseif attr.float == 't' then
    float = 'table'
  elseif attr.float then
    float = attr.float
  elseif nonblank(caption) then
    float = 'table'
  end
  local center = true
  if attr.center ~= nil then
    center = attr.center and true or false
  end
  if float then
    return ('\\begin{%s}%s\n%s%s%s\n\\end{%s}'):format(float, attr.placement or '[htbp]', caption, center and '\\centering\n' or '', tabular, float) .. notes
  end
  if center then
    return ('\\begin{center}\n%s%s\n\\end{center}'):format(caption, tabular) .. notes
  end
  return caption .. tabular .. notes
end

local function code(node, info)
  local parameters = node.parameters
  local numbered = parameters and (parameters:match('^[%-%+]n') or parameters:match('%s[%-%+]n'))
  local lines = node.value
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
    table.insert(out, (numbered and ('%' .. width .. 'd  '):format(start + index) or '') .. line .. '\n')
  end
  return table.concat(out)
end

-- names of languages for the packages listings and minted
local listings_languages = {
  ['emacs-lisp'] = 'Lisp', elisp = 'Lisp', lisp = 'Lisp', clojure = 'Lisp', c = 'C', cc = 'C++', ['c++'] = 'C++', fortran = 'fortran',
  perl = 'Perl', cperl = 'Perl', python = 'Python', ruby = 'Ruby', html = 'HTML', xml = 'XML', tex = 'TeX', latex = '[LaTeX]TeX',
  ['shell-script'] = 'bash', gnuplot = 'Gnuplot', ocaml = '[Objective]Caml', caml = 'Caml', sql = 'SQL', sqlite = 'sql',
  makefile = 'make', make = 'make', R = 'r',
}
local minted_languages = {
  ['emacs-lisp'] = 'common-lisp', elisp = 'common-lisp', cc = 'c++', cmake = 'cmake', cperl = 'perl', ['shell-script'] = 'bash', caml = 'ocaml',
}

---A source block for the package listings or minted (org-latex-src-block-backend).
local function highlighted_block(node, info, attr, backend)
  info.latex_uses = info.latex_uses or {}
  info.latex_uses[backend] = true
  local parameters = node.parameters or ''
  local numbered = parameters:match('^[%-%+]n') or parameters:match('%s[%-%+]n')
  local first = 1
  if numbered then
    local plus = parameters:match('%+n%s*(%d*)')
    local minus = parameters:match('%-n%s+(%d+)')
    if plus then
      first = (info.line_count or 0) + (tonumber(plus) or 1)
    elseif minus then
      first = tonumber(minus)
    end
    info.line_count = first - 1 + #node.value
  end
  local body = table.concat(node.value, '\n')
  local lang = node.lang or ''
  local label = (node.caption or node.name) and label_of(node, info) or nil
  if backend == 'listings' then
    local options = {}
    if lang ~= '' then
      table.insert(options, 'language=' .. (listings_languages[lang] or listings_languages[lang:lower()] or lang))
    end
    if label then
      table.insert(options, 'label=' .. label)
    end
    if node.caption then
      table.insert(options, ('caption={%s}'):format(objects(node.caption, info)))
      table.insert(options, 'captionpos=b')
    end
    if numbered then
      table.insert(options, ('firstnumber=%d'):format(first))
      table.insert(options, 'numbers=left')
    else
      table.insert(options, 'numbers=none')
    end
    if attr.options then
      table.insert(options, attr.options)
    end
    return ('\\begin{lstlisting}[%s]\n%s\n\\end{lstlisting}'):format(table.concat(options, ','), body)
  end
  local options = {}
  if numbered then
    table.insert(options, 'linenos')
    table.insert(options, ('firstnumber=%d'):format(first))
  end
  local written = table.concat(options, ',') .. (attr.options and (',' .. attr.options) or '')
  local block = ('\\begin{minted}[%s]{%s}\n%s\n\\end{minted}'):format(written, minted_languages[lang] or minted_languages[lang:lower()] or lang:lower(), body)
  if node.caption then
    return ('\\begin{listing}[htbp]\n%s\n\\caption{%s%s}\n\\end{listing}'):format(block, label and ('\\label{%s}'):format(label) or '', objects(node.caption, info))
  end
  return block
end

local function plain_list(node, info, ctx)
  local attr = attributes(node)
  if info.beamer then
    attr = vim.tbl_extend('force', attr, attributes(node, 'beamer'))
  end
  local environment = attr.environment or ({ ordered = 'enumerate', descriptive = 'description', unordered = 'itemize' })[node.kind]
  local depth = (ctx.ordered_depth or 0) + (node.kind == 'ordered' and 1 or 0)
  local out = {}
  for _, item in ipairs(node.items) do
    local contents = elements(item.children, info, { holder = 'item', ordered_depth = depth })
    local counter = ''
    if item.counter and depth < 5 then
      counter = ('\\setcounter{enum%s}{%d}\n'):format(({ 'i', 'ii', 'iii', 'iv' })[math.max(depth, 1)], item.counter - 1)
    end
    local box = ({ on = '$\\boxtimes$', off = '$\\square$', trans = '$\\boxminus$' })[item.checkbox]
    local delayed = {}
    local tag = item.tag and objects(item.tag, info, { in_item_tag = true, delayed = delayed }) or nil
    local notes = delayed_definitions(delayed, info)
    local ordered = node.kind == 'ordered'
    local head
    if box and tag then
      head = (ordered and '{%s %s} %s' or '[{%s %s}] %s'):format(box, tag, notes)
    elseif box or tag then
      head = (ordered and '{%s} %s' or '[{%s}] %s'):format(box or tag, notes)
    elseif contents:match('^[ \t]*%[') then
      head = '\\relax '
    else
      head = ' '
    end
    local action = ''
    if info.beamer then
      local first = item.children[1]
      action = first and first.type == 'paragraph' and overlay_of(first.children) or ''
    end
    table.insert(out, close(counter .. '\\item' .. action .. head .. vim.trim(contents), item.post_blank))
  end
  local arguments = attr.options or ''
  if info.beamer then
    arguments = beamer_argument(attr.overlay or '', 'defaction') .. beamer_argument(attr.options or '', 'option')
  end
  return wrap_label(node, ('\\begin{%s}%s\n%s\\end{%s}'):format(environment, arguments, table.concat(out), environment), info)
end

local function element(node, info, ctx)
  local kind = node.type
  local options = info.options
  if kind == 'paragraph' then
    local only_timestamps = true
    for _, object in ipairs(node.children) do
      if object.type ~= 'timestamp' and not (object.type == 'text' and object.value:match('^%s*$')) then
        only_timestamps = false
        break
      end
    end
    local contents = objects(node.children, info, { paragraph = node, only_timestamps = only_timestamps, in_footnote = ctx.in_footnote, delayed = ctx.delayed }) .. '\n'
    if options['\\n'] then
      contents = contents:gsub('\n$', '\\\\\n')
    end
    return contents
  elseif kind == 'plain_list' then
    return plain_list(node, info, ctx)
  elseif kind == 'table' then
    return org_table(node, info)
  elseif kind == 'src_block' or kind == 'example_block' then
    local attr = attributes(node)
    local backend = kind == 'src_block' and require('orgmode.config').org_latex_src_block_backend or 'verbatim'
    -- a block without a language stays verbatim
    if (backend == 'listings' or backend == 'minted') and nonblank(node.lang) and nonblank(table.concat(node.value, '\n')) then
      return highlighted_block(node, info, attr, backend)
    end
    local text = code(node, info)
    if not nonblank(text) then
      return nil
    end
    local environment = attr.environment or 'verbatim'
    local block = ('\\begin{%s}\n%s\\end{%s}'):format(environment, text, environment)
    if kind == 'src_block' then
      -- a caption goes below, as that of a figure; a name alone writes nothing
      if node.caption then
        local label = label_of(node, info)
        return ('%s\n\\captionof{figure}{%s%s}'):format(block, label and ('\\label{%s}'):format(label) or '', objects(node.caption, info))
      end
      return block
    end
    return wrap_label(node, block, info)
  elseif kind == 'fixed_width' then
    if not options[':'] then
      return nil
    end
    return wrap_label(node, ('\\begin{verbatim}\n%s\n\\end{verbatim}'):format(table.concat(node.value, '\n')), info)
  elseif kind == 'quote_block' then
    local attr = attributes(node)
    local environment = attr.environment or 'quote'
    return wrap_label(node, ('\\begin{%s}%s\n%s\\end{%s}'):format(environment, attr.options or '', elements(node.children, info, ctx), environment), info)
  elseif kind == 'center_block' then
    return wrap_label(node, ('\\begin{center}\n%s\\end{center}'):format(elements(node.children, info, ctx)), info)
  elseif kind == 'verse_block' then
    local function verse(text)
      -- an empty line is a gap; a line ends with \; leading blanks stay
      text = text:gsub('[ \t]*\n', '\\\\\n')
      -- empty lines, however many, are one empty line
      local count
      repeat
        text, count = text:gsub('\\\\\n[ \t]*\\\\\n[ \t]*\\\\\n', '\\\\\n\\\\\n')
      until count == 0
      text = text:gsub('\\\\\n[ \t]*\\\\\n', '\n\n')
      text = ('\n' .. text):gsub('\n([ \t]+)', function(space)
        return ('\n\\hspace*{%d\\fontdimen2\\font}'):format(#space)
      end):sub(2)
      return text
    end
    local contents = objects(node.children, info, { verse = verse })
    return wrap_label(node, ('\\begin{verse}\n%s\n\\end{verse}'):format(vim.trim(contents)), info)
  elseif kind == 'special_block' then
    local attr = attributes(node)
    return ('\\begin{%s}%s\n%s%s\\end{%s}'):format(node.kind, attr.options or '', elements(node.children, info, ctx), caption_string(node, info), node.kind)
  elseif kind == 'dynamic_block' then
    return elements(node.children, info, ctx)
  elseif kind == 'drawer' then
    if not Ox.with_drawer(info, node.name) then
      return nil
    end
    return wrap_label(node, elements(node.children, info, ctx), info)
  elseif kind == 'horizontal_rule' then
    return '\\noindent\\rule{\\textwidth}{0.5pt}'
  elseif kind == 'export_block' then
    return (node.backend == 'latex' or (info.beamer and node.backend == 'beamer')) and table.concat(node.value, '\n') or nil
  elseif kind == 'keyword' then
    if node.key == 'latex' or (info.beamer and node.key == 'beamer') then
      return node.value
    elseif node.key == 'toc' then
      if info.beamer and node.value:match('%f[%w]headlines%f[%W]') then
        local depth = tonumber(node.value:match('%d+')) or (type(info.options.toc) == 'number' and info.options.toc or nil)
        return (depth and ('\\setcounter{tocdepth}{%d}\n'):format(depth) or '') .. '\\tableofcontents' .. (node.value:match('%[.-%]') or '')
      end
      if node.value:match('headlines') then
        local depth = tonumber(node.value:match('%d+'))
        if node.value:match('local') and ctx.headline then
          local level = ctx.headline.rel_level
          info.latex_uses = info.latex_uses or {}
          info.latex_uses.titletoc = true
          return ('\\startcontents[level-%d]\n\\printcontents[level-%d]{}{0}{\\setcounter{tocdepth}{%d}}'):format(level, level, level + (depth or 0))
        end
        return (depth and ('\\setcounter{tocdepth}{%d}\n'):format(depth) or '') .. '\\tableofcontents'
      elseif node.value:match('tables') then
        return '\\listoftables'
      elseif node.value:match('listings') then
        return '\\lstlistoflistings'
      end
    end
    return nil
  elseif kind == 'latex_environment' then
    return table.concat(node.value, '\n')
  elseif kind == 'planning' then
    if not options.p then
      return nil
    end
    local parts = {}
    for _, word in ipairs({ 'CLOSED', 'DEADLINE', 'SCHEDULED' }) do
      local stamp, blank, more = node.value:match(word .. ':%s*([<%[][^>%]]*[>%]])(%s*)(.?)')
      if stamp then
        table.insert(parts, ('\\textbf{%s:} \\textit{%s}'):format(word, stamp .. (more ~= '' and blank or '')))
      end
    end
    return '\\noindent' .. table.concat(parts, ' ') .. '\\\\'
  elseif kind == 'clock' then
    if not options.c then
      return nil
    end
    local stamp, blank = node.value:match('(%[[^%]]*%]%-%-%[[^%]]*%])([ \t]?)')
    if not stamp then
      stamp, blank = node.value:match('(%[[^%]]*%])'), ''
    end
    local duration = node.value:match('=>%s*(%S+)')
    return ('\\noindent\\textbf{CLOCK:} \\textit{%s%s}\\\\'):format((stamp or '') .. blank, duration and (' (%s)'):format(duration) or '')
  end
  return nil
end

elements = function(list, info, ctx)
  local out = {}
  for index, node in ipairs(list) do
    local text = element(node, info, vim.tbl_extend('force', ctx, { index = index, count = #list }))
    table.insert(out, close(text, node.post_blank))
  end
  return table.concat(out)
end

local classes = {
  article = { 'section', 'subsection', 'subsubsection', 'paragraph', 'subparagraph' },
  report = { 'part', 'chapter', 'section', 'subsection', 'subsubsection' },
  book = { 'part', 'chapter', 'section', 'subsection', 'subsubsection' },
  beamer = { 'section', 'subsection', 'subsubsection' },
}

local headlines

local function format_title(headline, info, title, with_tags)
  local options = info.options
  local parts = {}
  if options.todo and headline.todo then
    table.insert(parts, ('{\\bfseries\\sffamily %s} '):format(headline.todo))
  end
  if options.pri and headline.priority then
    table.insert(parts, ('\\framebox{\\#%s} '):format(headline.priority))
  end
  table.insert(parts, title)
  if with_tags and #headline.tags > 0 then
    table.insert(parts, ('\\hfill{}\\textsc{%s}'):format(table.concat(vim.tbl_map(protect, headline.tags), ':')))
  end
  return table.concat(parts)
end

local beamer_headline

local function headline_latex(headline, info, index, siblings, as_section)
  if info.beamer and not as_section then
    return beamer_headline(headline, info, index, siblings)
  end
  local options = info.options
  local level = headline.rel_level
  local commands = classes[info.latex_class] or classes.article
  local command = commands[level]
  -- the title of a Beamer section is written as plain LaTeX (as in Emacs)
  local beamer = info.beamer
  local function title_objects(list, ctx)
    info.beamer = false
    local written = objects(list, info, ctx)
    info.beamer = beamer
    return written
  end
  local text = title_objects(headline.title, {})
  local full = format_title(headline, info, text, options.tags)
  local label = ('\\label{%s}\n'):format(label_of(headline, info, true))
  local body = ''
  if headline.has_section then
    body = close(elements(headline.section or {}, info, { headline = headline }), 0)
  end
  local contents = body .. headlines(headline, info)
  local pre_blank = ('\n'):rep(headline.has_section and headline.pre_blank or 0)
  if not command or (headline.low_level and not beamer) then
    local environment = headline.numbers and 'enumerate' or 'itemize'
    local out = (index == 1 and ('\\begin{%s}\n'):format(environment) or '')
      .. '\\item'
      .. (full:match('^[ \t]*%[') and '\\relax' or '')
      .. ' '
      .. full
      .. '\n'
      .. label
      .. pre_blank
      .. contents
    if index == #siblings then
      out = out:gsub('[ \t\n]*$', '') .. ('\n\\end{%s}'):format(environment)
    end
    return out
  end
  -- the end of a local table of contents
  for _, node in ipairs(headline.section or {}) do
    if node.type == 'keyword' and node.key == 'toc' and node.value:match('headlines') and node.value:match('local') then
      contents = contents .. ('\\stopcontents[level-%d]'):format(level)
      break
    end
  end
  local alt = headline.properties and headline.properties.ALT_TITLE
  local without_footnote = title_objects(headline.title, { no_footnote = true })
  local optional = format_title(headline, info, alt and title_objects(Parse.inline(alt), { no_footnote = true }) or without_footnote, options.tags == true)
  local full_without = format_title(headline, info, without_footnote, options.tags)
  local starred = not headline.numbers
  local unnumbered = headline.properties and headline.properties.UNNUMBERED
  if starred then
    local extra = unnumbered == 'toc' and ('\\addcontentsline{toc}{%s}{%s}\n'):format(command, optional) or ''
    return ('\\%s*{%s}\n%s%s%s%s'):format(command, full, label, extra, pre_blank, contents)
  end
  if full ~= full_without or full ~= optional then
    return ('\\%s[%s]{%s}\n%s%s%s'):format(command, (optional:gsub('%[', '('):gsub('%]', ')')), full, label, pre_blank, contents)
  end
  return ('\\%s{%s}\n%s%s%s'):format(command, full, label, pre_blank, contents)
end

local beamer_environments = {
  block = { '\\begin{block}%a{%h}', '\\end{block}' },
  alertblock = { '\\begin{alertblock}%a{%h}', '\\end{alertblock}' },
  verse = { '\\begin{verse}%a %% %h', '\\end{verse}' },
  quotation = { '\\begin{quotation}%a %% %h', '\\end{quotation}' },
  quote = { '\\begin{quote}%a %% %h', '\\end{quote}' },
  structureenv = { '\\begin{structureenv}%a %% %h', '\\end{structureenv}' },
  theorem = { '\\begin{theorem}%a[%h]%l', '\\end{theorem}' },
  definition = { '\\begin{definition}%a[%h]%l', '\\end{definition}' },
  example = { '\\begin{example}%a[%h]%l', '\\end{example}' },
  exampleblock = { '\\begin{exampleblock}%a{%h}%l', '\\end{exampleblock}' },
  proof = { '\\begin{proof}%a[%h]', '\\end{proof}' },
  onlyenv = { '\\begin{onlyenv}%a', '\\end{onlyenv}' },
  beamercolorbox = { '\\begin{beamercolorbox}%o{%h}', '\\end{beamercolorbox}' },
}

function M.beamer_environments()
  local names = vim.tbl_keys(beamer_environments)
  vim.list_extend(
    names,
    { 'frame', 'fullframe', 'columns', 'column', 'note', 'noteNH', 'appendix', 'ignoreheading', 'againframe' }
  )
  vim.list_extend(names, vim.tbl_keys(require('orgmode.config').org_beamer_environments_extra))
  return vim.fn.sort(names)
end

local function beamer_property(headline, name)
  local properties = headline.properties or {}
  local value = properties['BEAMER_' .. name:upper()] or properties['BEAMER_' .. name] or properties['BEAMER_' .. name:lower()]
  if value == nil then
    for key, found in pairs(properties) do
      if key:upper() == 'BEAMER_' .. name:upper() then
        value = found
      end
    end
  end
  return value ~= '' and value or nil
end

local function is_frame_env(headline)
  local env = beamer_property(headline, 'env')
  env = env and env:lower()
  return env == 'frame' or env == 'fullframe'
end

--- The level at which the entries around HEADLINE are frames.
local function beamer_frame_level(headline, info)
  local top
  local parent = headline.parent
  while parent and parent.type == 'headline' do
    if is_frame_env(parent) then
      top = parent.rel_level
    end
    parent = parent.parent
  end
  if top then
    return top
  end
  if is_frame_env(headline) then
    return headline.rel_level
  end
  local function below(node)
    for _, child in ipairs(node.children or {}) do
      if child.type == 'headline' then
        if is_frame_env(child) then
          return child.rel_level
        end
        local found = below(child)
        if found then
          return found
        end
      end
    end
  end
  return below(headline) or (type(info.options.H) == 'number' and info.options.H or 1)
end

local verbatim_kinds = { code = true, example_block = true, fixed_width = true, inline_src_block = true, src_block = true, verbatim = true }

--- Whether anything in NODE writes verbatim text, which makes a frame fragile.
local function has_verbatim(node, seen)
  seen = seen or {}
  if type(node) ~= 'table' or seen[node] then
    return false
  end
  seen[node] = true
  if verbatim_kinds[node.type] then
    return true
  end
  for key, value in pairs(node) do
    if key ~= 'parent' and type(value) == 'table' and has_verbatim(value, seen) then
      return true
    end
  end
  return false
end

local function beamer_label(headline, info)
  local opt = beamer_property(headline, 'opt')
  local label = opt and (opt:match('^label=(.-),') or opt:match(',label=(.-),') or opt:match('^label=(.-)$') or opt:match(',label=(.-)$'))
  if label then
    return label:match('^{(.*)}$') or label
  end
  return label_of(headline, info, true)
end

local function beamer_contents(headline, info)
  local body = ''
  if headline.has_section then
    body = close(elements(headline.section or {}, info, { headline = headline }), 0)
  end
  return body .. headlines(headline, info)
end

local function beamer_frame(headline, info, contents)
  local fragile = has_verbatim({ headline.title, headline.section, headline.children })
  local frame = 'frame'
  if fragile and (contents:find('\\begin{frame}', 1, true) or contents:find('\\end{frame}', 1, true)) then
    frame = 'orgframe'
    info.beamer_define_frame = true
  end
  local options = {}
  local opt = beamer_property(headline, 'opt')
  for _, source in ipairs({ info.beamer_frame_default_options or '', opt and (opt:match('^%[?(.-)%]?$')) or '' }) do
    for _, piece in ipairs(vim.split(source, ',', { plain = true })) do
      if piece:match('%S') then
        table.insert(options, piece)
      end
    end
  end
  local all = {}
  local has_label = false
  for _, piece in ipairs(options) do
    has_label = has_label or piece:find('label=', 1, true) ~= nil
  end
  -- a frame that may break over slides cannot have a label
  if not has_label and not vim.tbl_contains(options, 'allowframebreaks') then
    local label = beamer_label(headline, info)
    table.insert(all, (label:find(':', 1, true) and 'label={%s}' or 'label=%s'):format(label))
  end
  if fragile and not vim.tbl_contains(options, 'fragile') then
    table.insert(all, 'fragile')
  end
  vim.list_extend(all, options)
  local env = beamer_property(headline, 'env')
  local title = (env and env:lower() == 'fullframe') and '' or objects(headline.title, info, {})
  local subtitle = beamer_property(headline, 'subtitle')
  if fragile then
    local blank = contents:match('^\n*')
    contents = blank .. ' ' .. contents:sub(#blank + 1)
  end
  return ('\\begin{%s}%s%s{%s}%s\n%s\\end{%s}'):format(
    frame,
    beamer_action(beamer_property(headline, 'act')),
    beamer_argument(table.concat(all, ','), 'option'),
    title,
    subtitle and ('{%s}'):format(objects(Parse.inline(subtitle), info, {})) or '',
    contents,
    frame
  )
end

local function beamer_block(headline, info, contents, index, siblings)
  local width = beamer_property(headline, 'col')
  local env = beamer_property(headline, 'env')
  local environment = env or (width and 'column' or 'block')
  local format
  if environment ~= 'column' and environment ~= 'columns' then
    format = beamer_environments[environment] or (info.beamer_environments_extra or {})[environment]
    if not format then
      error(('Wrong block type at a headline named "%s"'):format(headline.raw_title or ''), 0)
    end
  end
  local title = objects(headline.title, info, {})
  local raw_options = beamer_property(headline, 'opt')
  local options = raw_options and beamer_argument(raw_options, 'option') or ''
  local raw_action = beamer_property(headline, 'act')
  local action = beamer_action(raw_action)
  local parent_env = headline.parent and headline.parent.type == 'headline' and beamer_property(headline.parent, 'env')
  local in_columns = parent_env and parent_env:lower() == 'columns'
  local function has_col(sibling)
    return sibling and sibling.type == 'headline' and beamer_property(sibling, 'col') ~= nil
  end
  -- what stands before the first child entry is the previous element too
  local before = siblings[index - 1]
  local first = index == 1 and not (headline.parent and headline.parent.has_section and #(headline.parent.section or {}) > 0)
  local starts = environment == 'columns' or (width and not in_columns and (first or not has_col(before)))
  local ends = environment == 'columns' or (width and not in_columns and (index == #siblings or not has_col(siblings[index + 1])))
  local out = {}
  if starts then
    table.insert(out, environment == 'columns' and ('\\begin{columns}%s\n'):format(options) or '\\begin{columns}\n')
  end
  if width then
    table.insert(out, ('\\begin{column}%s%s{%s\\columnwidth}\n'):format(options, format and '' or action, width))
  end
  if format then
    local default_action = raw_action and raw_action:match('^%[.*%]$')
    local raw_title = headline.raw_title or ''
    local values = {
      a = (raw_action and not default_action) and action or '',
      A = default_action and beamer_argument(raw_action, 'defaction') or '',
      R = raw_action or '',
      o = options,
      O = raw_options or '',
      h = title,
      r = raw_title,
      l = ('\\label{%s}'):format(beamer_label(headline, info)),
      H = raw_title == '' and '' or ('{%s}'):format(raw_title),
      U = raw_title == '' and '' or ('[%s]'):format(raw_title),
    }
    local opening = format[1]:gsub('%%(.)', function(letter)
      -- "%%" stays as written, as in Emacs: it starts a comment either way
      return values[letter] or ('%' .. letter)
    end)
    table.insert(out, opening .. '\n')
  end
  table.insert(out, contents)
  if format and format[2] then
    table.insert(out, format[2] .. '\n')
  end
  if width then
    table.insert(out, '\\end{column}\n')
  end
  if ends then
    table.insert(out, '\\end{columns}')
  end
  return table.concat(out)
end

--- The frame another frame is shown again from: "#custom-id", "id:..." or
--- the words of a heading.
local function beamer_target(ref, info)
  local wanted_id = ref:match('^id:(.*)$') or ref:match('^#(.*)$')
  local title = ref:gsub('^%*', '')
  local found
  local function search(node)
    for _, child in ipairs(node.children or {}) do
      if child.type == 'headline' and not found then
        local properties = child.properties or {}
        if wanted_id then
          if properties.ID == wanted_id or properties.CUSTOM_ID == wanted_id then
            found = child
          end
        elseif vim.trim(child.raw_title or ''):lower() == vim.trim(title):lower() then
          found = child
        end
        search(child)
      end
    end
  end
  search(info.document or {})
  return found
end

beamer_headline = function(headline, info, index, siblings)
  local level = headline.rel_level
  local environment = beamer_property(headline, 'env') or 'block'
  local pre_blank = ('\n'):rep(headline.has_section and headline.pre_blank or 0)
  if environment == 'againframe' then
    local ref = beamer_property(headline, 'ref')
    if not ref then
      return ''
    end
    local target = beamer_target(ref, info)
    if not target then
      error(('Unable to resolve the frame "%s"'):format(ref), 0)
    end
    local options = beamer_property(headline, 'opt')
    return ('\\againframe%s%s{%s}'):format(beamer_action(beamer_property(headline, 'act')), options and beamer_argument(options, 'option') or '', beamer_label(target, info))
  elseif environment == 'appendix' then
    return '\\appendix' .. (beamer_property(headline, 'act') or '') .. '\n' .. pre_blank .. beamer_contents(headline, info)
  elseif environment == 'ignoreheading' then
    return pre_blank .. beamer_contents(headline, info)
  elseif environment == 'note' or environment == 'noteNH' then
    local title = environment == 'note' and (objects(headline.title, info, {}) .. '\n') or ''
    return ('\\note%s{%s}'):format(beamer_action(beamer_property(headline, 'act')), title .. vim.trim(beamer_contents(headline, info)))
  end
  local frame_level = beamer_frame_level(headline, info)
  if level == frame_level then
    return beamer_frame(headline, info, beamer_contents(headline, info))
  elseif level < frame_level then
    local section = headline_latex(headline, info, index, siblings, true)
    local specs = beamer_property(headline, 'act')
    if specs then
      section = section:gsub('^\\(%a+)', function(command)
        return '\\' .. command .. ('<%s>'):format(specs)
      end, 1)
    end
    return section
  end
  return beamer_block(headline, info, beamer_contents(headline, info), index, siblings)
end

headlines = function(node, info)
  local out = {}
  for index, child in ipairs(node.children) do
    table.insert(out, close(headline_latex(child, info, index, node.children), 0))
  end
  return table.concat(out)
end

---@param doc table
---@param info table
---@return string
function M.body(doc, info)
  -- how often each footnote is referred to decides whether it gets a label
  info.footnote_uses = {}
  local function count(node)
    Ox.walk(node, function(element)
      if element.type == 'footnote_reference' and element.label then
        info.footnote_uses[element.label] = (info.footnote_uses[element.label] or 0) + 1
      end
    end)
    for _, child in ipairs(node.children) do
      count(child)
    end
  end
  count(doc)
  for _, definition in pairs(doc.footnotes) do
    Ox.walk(definition, function(element)
      if element.type == 'footnote_reference' and element.label then
        info.footnote_uses[element.label] = (info.footnote_uses[element.label] or 0) + 1
      end
    end)
  end
  return close(elements(doc.section or {}, info, {}), 0) .. headlines(doc, info)
end

-- { options, name, the compilers it is for }
M.packages = {
  { '', 'amsmath', { lualatex = true, xelatex = true } },
  { '', 'fontspec', { lualatex = true, xelatex = true } },
  { 'utf8', 'inputenc', { pdflatex = true } },
  { 'T1', 'fontenc', { pdflatex = true } },
  { '', 'graphicx' },
  { '', 'longtable' },
  { '', 'wrapfig' },
  { '', 'rotating' },
  { 'normalem', 'ulem' },
  { '', 'amsmath', { pdflatex = true } },
  { '', 'amssymb', { pdflatex = true } },
  { '', 'capt-of' },
  { '', 'hyperref' },
}

local languages = {
  en = 'English', de = 'German', fr = 'French', es = 'Spanish', it = 'Italian', nl = 'Dutch', pt = 'Portuguese',
  sv = 'Swedish', da = 'Danish', fi = 'Finnish', pl = 'Polish', cs = 'Czech', ru = 'Russian', el = 'Greek',
}

---@param lines string[]
---@param opts? table see Ox.prepare
---@return string latex, table info
function M.export(lines, opts)
  opts = vim.tbl_extend('force', { backend = 'latex' }, opts or {})
  local doc, info = Ox.prepare(lines, opts)
  local keywords = info.keywords
  info.beamer = opts.beamer
  info.beamer_environments_extra = require('orgmode.config').org_beamer_environments_extra
  info.document = doc
  info.latex_class = keywords.LATEX_CLASS or (info.beamer and 'beamer' or 'article')
  local body = M.body(doc, info)
  if opts.body_only then
    return body, info
  end
  local options = info.options
  local compiler = keywords.LATEX_COMPILER or 'pdflatex'
  local title = objects(info.title, info, {})
  local author = options.author and info.author and objects(Parse.inline(info.author), info, {}) or nil
  local out = {
    ('%% Created %s'):format(os.date('%Y-%m-%d %a %H:%M')),
    '% Intended LaTeX compiler: ' .. compiler,
    ('\\documentclass%s{%s}'):format(keywords.LATEX_CLASS_OPTIONS or (info.latex_class == 'beamer' and '[presentation]' or '[11pt]'), info.latex_class),
    '',
  }
  for _, package in ipairs(M.packages) do
    if not package[3] or package[3][compiler] then
      table.insert(out, ('\\usepackage%s{%s}'):format(package[1] ~= '' and ('[' .. package[1] .. ']') or '', package[2]))
    end
  end
  -- Emacs leaves these to the user; a document that uses them needs them
  for _, name in ipairs({ 'booktabs', 'listings', 'minted', 'titletoc' }) do
    if info.latex_uses and info.latex_uses[name] and not ((keywords.LATEX_HEADER or '') .. (keywords.LATEX_HEADER_EXTRA or '')):find('{' .. name .. '}', 1, true) then
      table.insert(out, ('\\usepackage{%s}'):format(name))
    end
  end
  for _, key in ipairs({ 'LATEX_HEADER', 'LATEX_HEADER_EXTRA' }) do
    if keywords[key] then
      table.insert(out, keywords[key])
    end
  end
  if info.beamer then
    if info.beamer_define_frame then
      table.insert(out, '\\newenvironment<>{orgframe}[1][]{\\begin{frame}#2[environment=orgframe,#1]}{\\end{frame}}')
    end
    for _, theme in ipairs({
      { 'BEAMER_THEME', '\\usetheme', 'default' },
      { 'BEAMER_COLOR_THEME', '\\usecolortheme' },
      { 'BEAMER_FONT_THEME', '\\usefonttheme' },
      { 'BEAMER_INNER_THEME', '\\useinnertheme' },
      { 'BEAMER_OUTER_THEME', '\\useoutertheme' },
    }) do
      local value = keywords[theme[1]] or theme[3]
      if value then
        local arguments = value:match('%[.*%]')
        if arguments then
          value = vim.trim((value:gsub('%[.*%]', '', 1)))
        end
        table.insert(out, ('%s%s{%s}'):format(theme[2], arguments or '', value))
      end
    end
  end
  if type(options.num) == 'number' then
    table.insert(out, ('\\setcounter{secnumdepth}{%d}'):format(options.num))
  end
  if author and author ~= '' then
    table.insert(out, ('\\author{%s}'):format(author))
  end
  local date = options.date and (info.date and objects(Parse.inline(info.date), info, {}) or '\\today') or ''
  table.insert(out, ('\\date{%s}'):format(date))
  local subtitle = keywords.SUBTITLE and objects(Parse.inline(keywords.SUBTITLE), info, {})
  if info.beamer then
    table.insert(out, ('\\title{%s}'):format(title))
    if subtitle and nonblank(subtitle) then
      table.insert(out, ('\\subtitle{%s}'):format(subtitle))
    end
    if keywords.BEAMER_HEADER then
      table.insert(out, keywords.BEAMER_HEADER)
    end
  else
    table.insert(out, ('\\title{%s%s}'):format(title, subtitle and ('\\\\\\medskip\n\\large ' .. subtitle) or ''))
  end
  table.insert(out, ('\\hypersetup{\n pdfauthor={%s},\n pdftitle={%s},\n pdfkeywords={%s},\n pdfsubject={%s},\n pdfcreator={},\n pdflang={%s}}'):format(
    author or '',
    options.title and title or '',
    keywords.KEYWORDS and objects(Parse.inline(keywords.KEYWORDS), info, {}) or '',
    keywords.DESCRIPTION and objects(Parse.inline(keywords.DESCRIPTION), info, {}) or '',
    languages[info.language] or 'English'
  ))
  table.insert(out, '\\begin{document}')
  table.insert(out, '')
  if options.title and nonblank(title) then
    table.insert(out, '\\maketitle')
  end
  if options.toc and info.beamer then
    table.insert(out, '\\begin{frame}{Outline}')
    if type(options.toc) == 'number' then
      table.insert(out, ('\\setcounter{tocdepth}{%d}'):format(options.toc))
    end
    table.insert(out, '\\tableofcontents')
    table.insert(out, '\\end{frame}')
    table.insert(out, '')
  elseif options.toc then
    if type(options.toc) == 'number' then
      table.insert(out, ('\\setcounter{tocdepth}{%d}'):format(options.toc))
    end
    table.insert(out, '\\tableofcontents')
    table.insert(out, '')
  end
  local text = table.concat(out, '\n') .. '\n' .. body
  return require('orgmode.export.cite_latex').preamble(text .. '\\end{document}\n', info.cite), info
end

return M
