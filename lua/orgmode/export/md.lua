-- Markdown export, as Emacs writes it (ox-md.el): built on the HTML
-- export, which it uses for what Markdown has no notation for (tables,
-- footnote references, underlined text ...).
local Ox = require('orgmode.export.ox')
local Parse = require('orgmode.export.parse')
local Html = require('orgmode.export.html')

local M = {}

local function nonblank(text)
  return text ~= nil and text:match('%S') ~= nil
end

---Four blanks before every line, also before the empty one a final
---newline leaves (as Emacs's replacement of "^" does).
local function indent(text)
  local out = ('\n' .. text):gsub('\n', '\n    '):sub(2)
  -- not after the last newline
  if text:sub(-1) == '\n' then
    out = out:sub(1, -5)
  end
  return out
end

local function plain_text(text, info)
  local out = text:gsub('[`%*_\\]', '\\%0'):gsub('\n#', '\n\\#'):gsub('!%[', '\\!%[')
  if info.options['-'] then
    out = out:gsub('\\%-', '&shy;'):gsub('%-%-%-([^%-])', '&mdash;%1'):gsub('%-%-([^%-])', '&ndash;%1'):gsub('%.%.%.', '&hellip;')
  end
  if info.options['\\n'] then
    out = out:gsub('[ \t]*\n', '  \n')
  end
  return out
end

local function verbatim(value)
  if not value:find('`', 1, true) then
    return '`' .. value .. '`'
  elseif value:sub(1, 1) == '`' or value:sub(-1) == '`' then
    return '`` ' .. value .. ' ``'
  end
  return '``' .. value .. '``'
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

---The place of an element among those of its kind, for a link without a
---description.
local function ordinal(destination, info)
  if not info.md_ordinals then
    info.md_ordinals = {}
    local counts = {}
    local function visit(node)
      Ox.walk(node, function(element)
        local kind = element.type
        if kind and kind ~= 'headline' and kind ~= 'document' and kind ~= 'text' then
          counts[kind] = (counts[kind] or 0) + 1
          info.md_ordinals[element] = counts[kind]
        end
      end)
      for _, child in ipairs(node.children) do
        visit(child)
      end
    end
    visit(info.doc)
  end
  if destination.type == 'target' then
    local holder = destination.inside
    if holder and holder.type == 'table' then
      return info.md_ordinals[holder]
    elseif holder and holder.type == 'headline' and holder.numbers then
      return table.concat(holder.numbers, '.')
    end
    return nil
  end
  return info.md_ordinals[destination]
end

local objects

local function link(node, info, ctx)
  local desc = node.children and objects(node.children, info, ctx) or nil
  if desc and not nonblank(desc) then
    desc = nil
  end
  local kind = node.kind
  if kind == 'radio' then
    local destination = info.resolve(node)
    return destination and ('<a href="#%s">%s</a>'):format(info.ref(destination), desc or '') or (desc or '')
  end
  if kind == 'custom-id' or kind == 'id' or kind == 'fuzzy' then
    local destination = info.resolve(node)
    if not destination then
      table.insert(info.broken, node.raw)
      local setting = info.options['broken-links']
      if setting == 'mark' then
        return ('[BROKEN LINK: %s]'):format(node.path)
      elseif setting then
        return ''
      end
      return desc or plain_text(node.raw, info)
    end
    if destination.type == 'headline' then
      local text = desc
      if not text then
        text = destination.numbers and table.concat(destination.numbers, '.') or objects(destination.title, info, ctx)
      end
      return ('[%s](#%s)'):format(text, info.ref(destination))
    end
    local text = desc or ordinal(destination, info)
    if not text then
      return ''
    end
    return ('[%s](#%s)'):format(text, info.ref(destination))
  end
  local function as_md(path)
    local base = path:match('^(.+)%.[oO][rR][gG]$')
    return base and (base .. '.md') or path
  end
  if Ox.is_image(node) then
    local path
    if kind ~= 'file' and kind ~= 'attachment' then
      path = kind .. ':' .. node.path
    elseif node.path:match('^[/~]') then
      path = vim.fn.expand(node.path)
    else
      path = node.path
    end
    local caption = ctx.paragraph and ctx.paragraph.caption and objects(ctx.paragraph.caption, info, {}) or ''
    return ('![img](%s)'):format(nonblank(caption) and ('%s "%s"'):format(path, caption) or path)
  end
  if kind == 'coderef' then
    return desc or node.path
  end
  local path
  if kind == 'file' or kind == 'attachment' then
    path = file_uri(as_md(node.path))
  elseif kind == 'doi' then
    path = 'https://doi.org/' .. node.path
    return desc and ('[%s](%s)'):format(desc, path) or path
  else
    path = kind .. ':' .. node.path
  end
  if not desc then
    return ('<%s>'):format(path)
  end
  return ('[%s](%s)'):format(desc, path)
end

---@param list table[]
---@param info table
---@param ctx? table
---@return string
objects = function(list, info, ctx)
  ctx = ctx or {}
  local out = {}
  local swallow = false
  for index, node in ipairs(list) do
    local kind = node.type
    local text
    if kind == 'text' then
      local value = node.quoted or node.value
      text = Ox.quotes(plain_text(swallow and value:gsub('^[ \t]+', '') or value, info), info, 'html')
      swallow = false
    elseif kind == 'bold' and info.options['*'] then
      text = ('**%s**'):format(objects(node.children, info, ctx))
    elseif kind == 'italic' and info.options['*'] then
      text = ('*%s*'):format(objects(node.children, info, ctx))
    elseif kind == 'verbatim' or kind == 'code' then
      text = verbatim(node.value)
    elseif kind == 'inline_src_block' and not node.result then
      text = verbatim(node.value)
    elseif kind == 'line_break' then
      text = '  \n'
    elseif kind == 'link' then
      text = link(node, info, ctx)
      swallow = text == ''
    elseif kind == 'latex_fragment' then
      local value = node.value
      if value:match('^\\%(') then
        text = '$' .. value:sub(3, -3) .. '$'
      elseif value:match('^\\%[') then
        text = '$$' .. value:sub(3, -3) .. '$$'
      else
        text = value
      end
    else
      -- as in HTML, with the text inside written as Markdown
      local html_ctx = vim.tbl_extend('force', ctx, { objects = objects, plain_text = plain_text, previous = list[index - 1] })
      local pruned
      text, swallow, pruned = Html.objects({ node }, info, html_ctx)
      if pruned then
        swallow = Html.prune(list[index - 1], list[index + 1])
      end
    end
    table.insert(out, text)
  end
  return table.concat(out)
end
M.objects = objects

local elements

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
    table.insert(out, (numbered and ('%' .. width .. 'd  '):format(start + index) or '') .. line)
  end
  return indent(table.concat(out, '\n'))
end

local function plain_list(node, info)
  local out = {}
  local number = 0
  for _, item in ipairs(node.items) do
    number = item.counter or (number + 1)
    local bullet = node.kind == 'ordered' and (number .. '.') or '-'
    local box = ({ on = '[X] ', trans = '[-] ', off = '[ ] ' })[item.checkbox] or ''
    local tag = item.tag and ('**%s:** '):format(objects(item.tag, info)) or ''
    local contents = elements(item.children, info, { holder = 'item' })
    local text = bullet .. (' '):rep(math.max(1, 4 - #bullet)) .. box .. tag .. (contents ~= '' and vim.trim(indent(contents)) or '')
    table.insert(out, Html.close(text, item.post_blank))
  end
  return table.concat(out)
end

local function headline_title(level, title, anchor, tags)
  return '\n' .. (anchor and (anchor .. '\n\n') or '') .. ('#'):rep(level) .. ' ' .. title .. (tags or '') .. '\n\n'
end

local function tag_string(headline)
  return #headline.tags > 0 and (':' .. table.concat(headline.tags, ':') .. ':') or ''
end

local function toc(info, depth, scope, is_local)
  local entries = Ox.toc_headlines(info, depth, scope)
  local out = {}
  for _, headline in ipairs(entries) do
    local bullet = '-   '
    if headline.numbers then
      local prefix = headline.numbers[#headline.numbers] .. '.'
      bullet = prefix .. (' '):rep(math.max(1, 4 - #prefix))
    end
    local title = headline.title
    if headline.properties and headline.properties.ALT_TITLE then
      title = Parse.inline(headline.properties.ALT_TITLE)
    end
    local text = objects(title, info, { toc = true })
    local tags = info.options.tags and info.options.tags ~= 'not-in-toc' and tag_string(headline) or ''
    table.insert(out, (' '):rep(4 * (headline.rel_level - 1)) .. bullet .. ('[%s](#%s)'):format(text, info.ref(headline)) .. tags)
  end
  return (is_local and '' or headline_title(1, 'Table of Contents')) .. table.concat(out, '\n') .. '\n'
end

local function element(node, info, ctx)
  local kind = node.type
  if kind == 'paragraph' then
    local contents = objects(node.children, info, { paragraph = node }) .. '\n'
    contents = contents:gsub('\n[ \t]*\n', '\n'):gsub('^[ \t]*\n', '')
    local first = node.children[1]
    if first and first.type == 'text' and first.value:sub(1, 1) == '#' then
      contents = '\\' .. contents
    end
    if info.options['\\n'] then
      contents = contents:gsub('\n$', '  \n')
    end
    return contents
  elseif kind == 'plain_list' then
    return plain_list(node, info)
  elseif kind == 'src_block' or kind == 'example_block' then
    return code(node, info)
  elseif kind == 'fixed_width' then
    if not info.options[':'] then
      return nil
    end
    return code({ value = node.value }, info)
  elseif kind == 'quote_block' then
    local contents = elements(node.children, info, {}):gsub('\n$', '')
    return (('\n' .. contents):gsub('\n', '\n> '):sub(2))
  elseif kind == 'horizontal_rule' then
    return '---'
  elseif kind == 'drawer' then
    if not Ox.with_drawer(info, node.name) then
      return nil
    end
    return elements(node.children, info, {})
  elseif kind == 'dynamic_block' then
    return elements(node.children, info, {})
  elseif kind == 'export_block' then
    if node.backend == 'md' or node.backend == 'markdown' then
      return table.concat(node.value, '\n')
    end
    return node.backend == 'html' and table.concat(node.value, '\n') or nil
  elseif kind == 'keyword' then
    if node.key == 'md' or node.key == 'markdown' then
      return node.value
    elseif node.key == 'toc' then
      if node.value:match('headlines') then
        local scope = node.value:match('local') and ctx.headline or nil
        local text = toc(info, tonumber(node.value:match('%d+')) or true, scope, scope ~= nil)
        -- without the indentation its lines share
        local lines = vim.split(text, '\n', { plain = true })
        local shared
        for _, line in ipairs(lines) do
          if line:match('%S') then
            local width = #line:match('^ *')
            shared = shared and math.min(shared, width) or width
          end
        end
        for index, line in ipairs(lines) do
          lines[index] = line:sub((shared or 0) + 1)
        end
        return table.concat(lines, '\n')
      end
      return nil
    end
    return node.key == 'html' and node.value or nil
  elseif kind == 'latex_environment' then
    return table.concat(node.value, '\n')
  elseif kind == 'verse_block' then
    return Html.element(node, info, { objects = objects, plain_text = plain_text })
  end
  -- tables, centred text, special blocks, planning: as HTML
  return Html.element(node, info, ctx)
end

elements = function(list, info, ctx)
  local out = {}
  for index, node in ipairs(list) do
    local text = element(node, info, { holder = ctx.holder, headline = ctx.headline, index = index, count = #list, siblings = list })
    -- one empty line between elements, except between the first words of
    -- an item and the list that ends it
    local blank = 1
    if ctx.holder == 'item' and node.type == 'paragraph' and index == 1 and #list == 2 and list[2].type == 'plain_list' then
      blank = 0
    end
    table.insert(out, Html.close(text, blank))
  end
  -- what an element holds ends with one newline
  return Html.close(table.concat(out), 0)
end

---Is there something that points to this heading (a table of contents,
---a link by id)? Only then it gets an anchor.
local function referred(headline, info)
  if info.md_referred == nil then
    local set = {}
    if info.options.toc then
      for _, entry in ipairs(Ox.toc_headlines(info, info.options.toc)) do
        set[entry] = true
      end
    end
    local function visit(node)
      Ox.walk(node, function(element)
        if element.type == 'keyword' and element.key == 'toc' and element.value:match('headlines') then
          local scope = element.value:match('local') and node.type == 'headline' and node or nil
          for _, entry in ipairs(Ox.toc_headlines(info, tonumber(element.value:match('%d+')) or true, scope)) do
            set[entry] = true
          end
        elseif element.type == 'link' then
          local target = info.ids[element.path] or info.custom_ids[element.path]
          if target then
            set[target] = true
          end
        end
      end)
      for _, child in ipairs(node.children) do
        visit(child)
      end
    end
    visit(info.doc)
    info.md_referred = set
  end
  return info.md_referred[headline] == true
end

local headlines

local function headline_md(headline, info)
  local options = info.options
  local level = headline.rel_level
  local heading = (options.todo and headline.todo and (headline.todo .. ' ') or '')
    .. (options.pri and headline.priority and ('[#%s] '):format(headline.priority) or '')
    .. objects(headline.title, info)
  local tags = options.tags and #headline.tags > 0 and ('     ' .. tag_string(headline)) or ''
  local contents = ''
  if headline.has_section then
    -- a section is followed by an empty line, even one that writes nothing
    contents = elements(headline.section or {}, info, { headline = headline }) .. '\n'
  end
  contents = Html.close(contents .. headlines(headline, info), 0)
  if headline.low_level or level > 6 then
    local bullet = headline.numbers and (headline.numbers[#headline.numbers] .. '.') or '-'
    return bullet .. (' '):rep(4 - #bullet) .. heading .. tags .. '\n\n' .. (contents ~= '' and indent(contents) or '')
  end
  local anchor = referred(headline, info) and ('<a id="%s"></a>'):format(info.ref(headline)) or nil
  return headline_title(level, heading, anchor, tags) .. contents
end

headlines = function(node, info)
  local out = {}
  for _, child in ipairs(node.children) do
    table.insert(out, Html.close(headline_md(child, info), 1))
  end
  return table.concat(out)
end

local function footnote_section(info)
  if #info.footnotes == 0 then
    return ''
  end
  local parts = {}
  local index = 1
  while index <= #info.footnotes do
    local entry = info.footnotes[index]
    local text
    if entry.inline then
      text = vim.trim(objects(entry.inline, info))
    else
      text = vim.trim(elements(entry.definition or {}, info, { holder = 'footnote' }))
    end
    table.insert(parts, ('<sup><a id="fn.%d" href="#fnr.%d">%d</a></sup> %s\n'):format(entry.n, entry.n, entry.n, text))
    index = index + 1
  end
  return headline_title(1, 'Footnotes') .. table.concat(parts, '\n')
end

---@param doc table
---@param info table
---@return string
function M.body(doc, info)
  local contents = ''
  if doc.has_section then
    contents = elements(doc.section, info, {}) .. '\n'
  end
  contents = Html.close(contents .. headlines(doc, info), 0)
  local contents_toc = ''
  if info.options.toc then
    contents_toc = toc(info, info.options.toc) .. '\n'
  end
  return contents_toc .. contents .. '\n' .. footnote_section(info)
end

---@param lines string[]
---@param opts? table see Ox.prepare
---@return string markdown, table info
function M.export(lines, opts)
  opts = vim.tbl_extend('force', { backend = 'md' }, opts or {})
  local doc, info = Ox.prepare(lines, opts)
  local body = M.body(doc, info)
  if opts.body_only then
    return body, info
  end
  -- Markdown has no header: the title becomes the first heading
  local title = objects(info.title, info)
  if info.options.title and nonblank(title) then
    body = '# ' .. title .. '\n' .. (body:sub(1, 1) == '\n' and '' or '\n') .. body
  end
  return (body:gsub('^\n+', ''):gsub('\n+$', '')) .. '\n', info
end

return M
