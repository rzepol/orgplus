-- An org document as a tree, for the exporters. Line based and pure: it
-- takes lines and returns tables. The names of the elements follow
-- org-element.el.
local entities = require('orgmode.export.entities')

local M = {}

--------------------------------------------------------------------------
-- Inline objects

local link_types = { 'https', 'http', 'ftp', 'mailto', 'file', 'id', 'news', 'shell', 'elisp', 'doi', 'attachment', 'help', 'info' }

local pre_emphasis = '[%s%-%(\'"{]'
local post_emphasis = '[%s%-%.,;:!%?\'"%)}%[\\]'
local emphasis = { ['*'] = 'bold', ['/'] = 'italic', ['_'] = 'underline', ['+'] = 'strike_through', ['='] = 'verbatim', ['~'] = 'code' }

local function text_node(value)
  return { type = 'text', value = value }
end

---The words of a radio target, for comparing: lower case, single blanks.
local function radio_key(text)
  return (vim.trim(text):lower():gsub('%s+', ' '))
end
M.radio_key = radio_key

---Text in which the words of a radio target are links to it (Emacs:
---org-target-link-regexp; whole words, any case, any white space between).
---@param text string
---@param radio string[] the keys of the targets, longest first
---@return table[] objects
local function radio_links(text, radio)
  local out = {}
  local lower = text:lower()
  local pos = 1
  while pos <= #text do
    local first, last
    for _, key in ipairs(radio) do
      local pattern = vim.pesc(key):gsub(' ', '%%s+')
      local from = pos
      while true do
        local a, b = lower:find(pattern, from)
        if not a then
          break
        end
        local before, after = lower:sub(a - 1, a - 1), lower:sub(b + 1, b + 1)
        if not before:match('[%w_]') and not after:match('[%w_]') then
          if not first or a < first then
            first, last = a, b
          end
          break
        end
        from = a + 1
      end
    end
    if not first then
      break
    end
    if first > pos then
      table.insert(out, text_node(text:sub(pos, first - 1)))
    end
    local words = text:sub(first, last)
    table.insert(out, { type = 'link', kind = 'radio', path = words, raw = words, children = { text_node(words) } })
    pos = last + 1
  end
  if pos <= #text then
    table.insert(out, text_node(text:sub(pos)))
  end
  return out
end

local timestamp_pattern = '%d%d%d%d%-%d%d%-%d%d[^%]>\n]*'

local day_names = { 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat' }

---A timestamp as Emacs writes it: with the name of its day.
local function canonical_timestamp(text)
  return (text:gsub('([<%[])(%d%d%d%d)%-(%d%d)%-(%d%d)( ?)(%a*)', function(open, year, month, day, space, name)
    local time = os.time({ year = tonumber(year), month = tonumber(month), day = tonumber(day), hour = 12 })
    local rest = ''
    if name ~= '' and not name:match('^%a%a%a?%.?$') then
      -- not a day name: a word that follows the date
      rest = space .. name
    end
    return ('%s%s-%s-%s %s%s'):format(open, year, month, day, day_names[os.date('*t', time).wday], rest)
  end))
end

---@param text string
---@param ctx? table what the parse is inside of (no links inside links)
---@return table[] objects
function M.inline(text, ctx)
  ctx = ctx or {}
  local out = {}
  local buffer = {}
  local function flush()
    if #buffer > 0 then
      local radio = M.context.radio
      if radio and #radio > 0 and not ctx.in_link then
        vim.list_extend(out, radio_links(table.concat(buffer), radio))
      else
        table.insert(out, text_node(table.concat(buffer)))
      end
      buffer = {}
    end
  end
  local function push(node)
    flush()
    table.insert(out, node)
  end
  local pos = 1
  local length = #text
  while pos <= length do
    local c = text:sub(pos, pos)
    local prev = pos > 1 and text:sub(pos - 1, pos - 1) or ''
    local matched = false

    if c == '\\' then
      -- line break, LaTeX fragment or entity
      if text:match('^\\\\[ \t]*\n', pos) or text:match('^\\\\[ \t]*$', pos) then
        local stop = select(2, text:find('^\\\\[ \t]*\n?', pos))
        push({ type = 'line_break' })
        pos = stop + 1
        matched = true
      else
        local open = text:sub(pos + 1, pos + 1)
        local close = open == '(' and '\\)' or open == '[' and '\\]' or nil
        local stop = close and text:find(close, pos + 2, true)
        if stop then
          push({ type = 'latex_fragment', value = text:sub(pos, stop + 1) })
          pos = stop + 2
          matched = true
        else
          local name = text:match('^\\(%a+%d*)', pos) or text:match('^\\(_ +)', pos)
          -- a LaTeX command: its name, then any arguments
          local fragment = text:match('^\\%a+%*?', pos)
          while fragment do
            local argument = text:match('^%b{}', pos + #fragment) or text:match('^%b[]', pos + #fragment)
            if not argument then
              break
            end
            fragment = fragment .. argument
          end
          -- the longest prefix that is an entity
          while name and not entities[name] and #name > 1 and not name:match('^_') do
            name = name:sub(1, -2)
          end
          if name and entities[name] then
            local stop_at = pos + #name
            local after = text:sub(stop_at + 1, stop_at + 2)
            if after == '{}' then
              stop_at = stop_at + 2
              push({ type = 'entity', name = name })
              pos = stop_at + 1
              matched = true
            elseif not text:sub(stop_at + 1, stop_at + 1):match('%a') then
              push({ type = 'entity', name = name })
              pos = stop_at + 1
              matched = true
            end
          end
          if not matched and fragment then
            push({ type = 'latex_fragment', value = fragment })
            pos = pos + #fragment
            matched = true
          end
        end
      end
    elseif c == '$' then
      local double = text:match('^%$%$.-%$%$', pos)
      if double then
        push({ type = 'latex_fragment', value = double })
        pos = pos + #double
        matched = true
      else
        local single = text:match('^%$[^%s%$,%.;][^%$\n]-%$', pos) or text:match('^%$[^%s%$,%.;]%$', pos)
        local after = single and text:sub(pos + #single, pos + #single) or ''
        if single and not single:match('%s%$$') and (after == '' or after:match('[%s%p]')) and (prev == '' or not prev:match('[%w%$]')) then
          push({ type = 'latex_fragment', value = single })
          pos = pos + #single
          matched = true
        end
      end
    elseif c == '@' then
      local backend, value = text:match('^@@([%w%-]+):(.-)@@', pos)
      if backend then
        push({ type = 'export_snippet', backend = backend:lower(), value = value })
        pos = pos + #backend + #value + 5
        matched = true
      end
    elseif c == '[' and M.context.cite and text:match('^%[cite[^%]:%s]*:[^%]]*%]', pos) then
      local head, body = text:match('^%[cite([^%]:%s]*):([^%]]*)%]', pos)
      local citation = require('orgmode.org.cite').parse(head, body)
      if citation then
        local nodes = require('orgmode.export.cite').citation(M.context.cite, citation, function(part)
          return M.inline(part, ctx)
        end)
        flush()
        for _, node in ipairs(nodes) do
          table.insert(out, node)
        end
        pos = pos + #head + #body + 7
        if #nodes == 0 then
          -- a citation that is not shown takes the blanks after it along
          pos = text:find('[^ \t]', pos) or (length + 1)
        end
        matched = true
      end
    elseif c == '[' then
      local label, definition = text:match('^%[fn:([%w_%-]*):(.-)%]', pos)
      local whole = label and text:match('^%[fn:[%w_%-]*:.-%]', pos)
      if label then
        -- an inline definition may contain brackets
        local depth = 0
        for i = pos, length do
          local d = text:sub(i, i)
          if d == '[' then
            depth = depth + 1
          elseif d == ']' then
            depth = depth - 1
            if depth == 0 then
              whole = text:sub(pos, i)
              definition = whole:match('^%[fn:[%w_%-]*:(.*)%]$')
              break
            end
          end
        end
        push({ type = 'footnote_reference', label = label ~= '' and label or nil, definition = M.inline(definition) })
        pos = pos + #whole
        matched = true
      else
        label = text:match('^%[fn:([%w_%-]+)%]', pos)
        if label then
          push({ type = 'footnote_reference', label = label })
          pos = pos + #label + 5
          matched = true
        end
      end
      if not matched and not ctx.in_link then
        local path, desc = text:match('^%[%[([^%]]+)%]%[(.-)%]%]', pos)
        local raw = path and text:match('^%[%[[^%]]+%]%[.-%]%]', pos)
        if not path then
          path = text:match('^%[%[([^%]]+)%]%]', pos)
          raw = path and text:match('^%[%[[^%]]+%]%]', pos)
        end
        if path and path ~= '' and not path:find('\n\n') then
          push(M.link(path:gsub('\n%s*', ' '), desc and M.inline(desc, { in_link = true }) or nil, 'bracket'))
          pos = pos + #raw
          matched = true
        end
      end
      if not matched then
        local stamp = text:match('^%[' .. timestamp_pattern .. '%]', pos)
        if stamp then
          local range = text:match('^%-%-%[' .. timestamp_pattern .. '%]', pos + #stamp)
          push({ type = 'timestamp', value = canonical_timestamp(stamp .. (range or '')), active = false })
          pos = pos + #stamp + #(range or '')
          matched = true
        else
          local cookie = text:match('^%[%d*/%d*%]', pos) or text:match('^%[%d*%%%]', pos)
          if cookie then
            push({ type = 'statistics_cookie', value = cookie })
            pos = pos + #cookie
            matched = true
          end
        end
      end
    elseif c == '<' then
      local radio = text:match('^<<<([^<>\n]+)>>>', pos)
      local target = not radio and text:match('^<<([^<>\n]+)>>', pos)
      local stamp = text:match('^<' .. timestamp_pattern .. '>', pos)
      if radio then
        push({ type = 'radio_target', value = radio, children = M.inline(radio, { in_link = true }) })
        pos = pos + #radio + 6
        matched = true
      elseif target then
        push({ type = 'target', value = target })
        pos = pos + #target + 4
        matched = true
      elseif stamp then
        local range = text:match('^%-%-<' .. timestamp_pattern .. '>', pos + #stamp)
        push({ type = 'timestamp', value = canonical_timestamp(stamp .. (range or '')), active = true })
        pos = pos + #stamp + #(range or '')
        matched = true
      elseif not ctx.in_link then
        local kind, rest = text:match('^<(%a+):([^>\n]+)>', pos)
        if kind and vim.tbl_contains(link_types, kind) then
          push(M.link(kind .. ':' .. rest, nil, 'angle'))
          pos = pos + #kind + #rest + 3
          matched = true
        end
      end
    elseif c == '{' then
      local name, args = text:match('^{{{([%a][%w_%-]*)%((.-)%)}}}', pos)
      local raw = name and text:match('^{{{[%a][%w_%-]*%(.-%)}}}', pos)
      if not name then
        name = text:match('^{{{([%a][%w_%-]*)}}}', pos)
        raw = name and ('{{{' .. name .. '}}}')
        args = ''
      end
      if name then
        local expansion = M.expand_macro(name:lower(), args)
        if expansion then
          flush()
          vim.list_extend(out, M.inline(expansion, ctx))
        else
          push(text_node(raw))
        end
        pos = pos + #raw
        matched = true
      end
    elseif emphasis[c] and (prev == '' or prev:match(pre_emphasis)) then
      local next_char = text:sub(pos + 1, pos + 1)
      if next_char ~= '' and not next_char:match('%s') then
        -- the closing marker: after a non-space, before a boundary, at most one line further
        local search = pos + 1
        while true do
          local stop = text:find(c, search, true)
          if not stop then
            break
          end
          local inside = text:sub(pos + 1, stop - 1)
          local before = text:sub(stop - 1, stop - 1)
          local after = text:sub(stop + 1, stop + 1)
          if stop > pos + 1 and not before:match('%s') and (after == '' or after:match(post_emphasis)) then
            local kind = emphasis[c]
            if kind == 'verbatim' or kind == 'code' then
              push({ type = kind, value = inside })
            else
              push({ type = kind, children = M.inline(inside, ctx) })
            end
            pos = stop + 1
            matched = true
            break
          end
          search = stop + 1
        end
      end
    elseif (c == '^' or c == '_') and prev ~= '' and not prev:match('%s') then
      local body = text:match('^%b{}', pos + 1)
      local plain = not body and (text:match('^%*', pos + 1) or text:match('^[+-]?[%w,%.\\]*%w', pos + 1))
      if body or plain then
        local kind = c == '^' and 'superscript' or 'subscript'
        local inner = body and body:sub(2, -2) or plain
        push({ type = kind, children = M.inline(inner, ctx), braces = body ~= nil })
        pos = pos + 1 + #(body or plain)
        matched = true
      end
    elseif c == 's' and text:match('^src_[%w_%-%+]+', pos) and (prev == '' or not prev:match('%w')) then
      local lang = text:match('^src_([%w_%-%+]+)', pos)
      local at = pos + 4 + #lang
      local header = text:match('^%b[]', at)
      at = at + (header and #header or 0)
      local body = text:match('^%b{}', at)
      if body then
        local node = { type = 'inline_src_block', lang = lang, header = header and header:sub(2, -2) or '', value = body:sub(2, -2) }
        if ctx.source == text then node.column = pos end
        pos = at + #body
        -- the result that evaluation wrote after the code
        local blank, result = text:match('^([ \t]*){{{results%((.-)%)}}}', pos)
        if result then
          node.result = M.inline(result, ctx)
          pos = pos + #blank + #result + 15
        end
        push(node)
        matched = true
      end
    elseif c == 'c' and text:match('^call_[^%s%(%)%[%]]+%b()', pos) and (prev == '' or not prev:match('%w')) then
      local raw = text:match('^call_[^%s%(%)%[%]]+%b()', pos)
      local outside = text:match('^%b[]', pos + #raw)
      local node = { type = 'inline_babel_call', value = raw .. (outside or '') }
      if ctx.source == text then node.column = pos end
      if outside then node.header = outside:sub(2, -2) end
      pos = pos + #raw + #(outside or '')
      local blank, result = text:match('^([ \t]*){{{results%((.-)%)}}}', pos)
      if result then
        node.result = M.inline(result, ctx)
        pos = pos + #blank + #result + 15
      end
      push(node)
      matched = true
    end

    if not matched and not ctx.in_link and c:match('%a') and (prev == '' or not prev:match('[%w]')) then
      local kind = text:match('^(%a+):', pos)
      if kind and vim.tbl_contains(link_types, kind) then
        local rest = text:match('^%a+:(//[^%s<>]+)', pos) or text:match('^%a+:([^%s<>%[%]]+)', pos)
        if rest then
          -- punctuation at the end belongs to the sentence
          rest = rest:gsub('[%.,;:!%?%)\'"]+$', '')
          if rest ~= '' and not (kind ~= 'mailto' and kind ~= 'file' and kind ~= 'id' and kind ~= 'doi' and not rest:match('^//') and kind:match('^https?$')) then
            push(M.link(kind .. ':' .. rest, nil, 'plain'))
            pos = pos + #kind + 1 + #rest
            matched = true
          end
        end
      end
    end

    if not matched then
      table.insert(buffer, c)
      pos = pos + 1
    end
  end
  flush()
  return out
end

---What the document being parsed defines: macros, keywords, the entry.
M.context = { macros = {}, keywords = {}, counters = {} }

---@param name string
---@param args string
---@return string|nil text, nil for a macro that is not defined
function M.expand_macro(name, args)
  local context = M.context
  local list = {}
  if args ~= '' then
    -- commas split the arguments; `\,` is a comma
    local protected = args:gsub('\\,', '\1')
    for _, arg in ipairs(vim.split(protected, ',', { plain = true })) do
      table.insert(list, (vim.trim(arg):gsub('\1', ',')))
    end
  end
  local keywords = context.keywords or {}
  if name == 'title' or name == 'author' or name == 'email' then
    return keywords[name:upper()] or ''
  elseif name == 'date' or name == 'time' or name == 'modification-time' then
    local format = list[1]
    if name == 'date' then
      local date = keywords.DATE or ''
      local y, m, d = date:match('(%d%d%d%d)%-(%d%d)%-(%d%d)')
      if format and y then
        return os.date(format, os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }))
      end
      return date
    end
    local stamp = os.time()
    if name == 'modification-time' and context.filename then
      local stat = vim.uv.fs_stat(context.filename)
      stamp = stat and stat.mtime.sec or stamp
    end
    return os.date(format or '%Y-%m-%d', stamp)
  elseif name == 'input-file' then
    return context.filename and vim.fn.fnamemodify(context.filename, ':t') or ''
  elseif name == 'keyword' then
    return keywords[(list[1] or ''):upper()] or ''
  elseif name == 'property' then
    return (context.properties or {})[(list[1] or ''):upper()] or ''
  elseif name == 'results' then
    return args
  elseif name == 'n' then
    local counter = list[1] or ''
    local action = list[2]
    local counters = context.counters
    if action == '-' then
      return tostring(counters[counter] or 1)
    elseif action and tonumber(action) then
      counters[counter] = tonumber(action)
    else
      counters[counter] = (counters[counter] or 0) + 1
    end
    return tostring(counters[counter])
  end
  local template = (context.macros or {})[name]
  if not template or template:match('^%(eval') then
    return nil
  end
  local result = template:gsub('%$(%d)', function(digit)
    local index = tonumber(digit)
    if index == 0 then
      return args
    end
    return list[index] or ''
  end)
  return result
end

---@param raw string what is between the brackets
---@param description? table[]
---@param format string
function M.link(raw, description, format)
  local kind, path = raw:match('^(%a[%w%+%-%.]*):(.*)$')
  if kind and not vim.tbl_contains(link_types, kind) then
    kind = nil
  end
  if not kind then
    path = raw
    if raw:match('^#') then
      kind, path = 'custom-id', raw:sub(2)
    elseif raw:match('^%(.*%)$') then
      kind, path = 'coderef', raw:sub(2, -2)
    elseif raw:match('^[/~]') or raw:match('^%.%.?/') then
      kind = 'file'
    else
      kind = 'fuzzy'
    end
  end
  local search
  if kind == 'file' then
    local file, option = path:match('^(.-)::(.*)$')
    if file then
      path, search = file, option
    end
  end
  return { type = 'link', kind = kind, path = path, raw = raw, search = search, children = description, format = format }
end

---The text of objects, without markup.
---@param objects table[]
---@return string
function M.plain(objects)
  local parts = {}
  for _, node in ipairs(objects or {}) do
    if node.type == 'text' then
      table.insert(parts, node.value)
    elseif node.type == 'verbatim' or node.type == 'code' then
      table.insert(parts, node.value)
    elseif node.type == 'entity' then
      table.insert(parts, entities[node.name].utf8)
    elseif node.type == 'link' then
      table.insert(parts, node.children and M.plain(node.children) or node.raw)
    elseif node.type == 'line_break' then
      table.insert(parts, '\n')
    elseif node.type == 'timestamp' or node.type == 'statistics_cookie' or node.type == 'latex_fragment' then
      table.insert(parts, node.value)
    elseif node.children then
      table.insert(parts, M.plain(node.children))
    end
  end
  return table.concat(parts)
end

--------------------------------------------------------------------------
-- Elements

local function is_blank(line)
  return line == nil or line:match('^%s*$') ~= nil
end

local function indent_of(line)
  return #line:match('^[ \t]*')
end

local affiliated = { caption = true, name = true, tblname = true, results = true, header = true, headers = true, plot = true }

local function keyword_of(line)
  local key, value = line:match('^%s*#%+([%w_]+)%[?.-%]?:%s*(.-)%s*$')
  if not key then
    return nil
  end
  return key:lower(), value
end

-- Inside an item the text is read without its indentation, so a `*` bullet
-- of a nested list stands at the margin there.
local in_item = 0
-- the text right after a bullet is never a nested item (`- * text`)
local first_is_text = false

local function item_start(line)
  local indent, bullet, rest = line:match('^(%s*)([-+])%s+(.*)$')
  if not indent then
    indent, bullet, rest = line:match('^(%s*)([-+])$')
  end
  if not indent then
    indent, bullet, rest = line:match(in_item > 0 and '^(%s*)(%*)%s+(.*)$' or '^(%s+)(%*)%s+(.*)$')
  end
  if not indent then
    indent, bullet, rest = line:match('^(%s*)(%d+[.)])%s+(.*)$')
  end
  if not indent then
    indent, bullet, rest = line:match('^(%s*)(%a[.)])%s+(.*)$')
    -- a single letter as a counter only when asked for; a sentence is not a list
    indent = nil
  end
  if not indent then
    return nil
  end
  return #indent, bullet, rest or ''
end

local function strip_indent(lines)
  local min
  for _, line in ipairs(lines) do
    if not is_blank(line) then
      local width = indent_of(line)
      min = min and math.min(min, width) or width
    end
  end
  local out = {}
  for _, line in ipairs(lines) do
    table.insert(out, (line:sub((min or 0) + 1)))
  end
  return out
end

local function unescape_code(lines)
  local out = {}
  for _, line in ipairs(lines) do
    table.insert(out, (line:gsub('^(%s*),(,*[%*#])', '%1%2', 1)))
  end
  return out
end

local function starts_element(line)
  if is_blank(line) then
    return true
  end
  local low = line:lower()
  return low:match('^%s*#%+begin') ~= nil
    or low:match('^%s*#%+[%w_]+%[?.-%]?:') ~= nil
    or line:match('^%s*|') ~= nil
    or line:match('^%s*:%s') ~= nil
    or line:match('^%s*:$') ~= nil
    or line:match('^%s*%-%-%-%-%-+%s*$') ~= nil
    or line:match('^%s*:[%w_%-]+:%s*$') ~= nil
    or line:match('^%[fn:[%w_%-]+%]') ~= nil
    or line:match('^%s*\\begin{') ~= nil
    or line:match('^%s*#%s') ~= nil
    or line:match('^%s*#$') ~= nil
    or item_start(line) ~= nil
end

---@param lines string[] lines of a section, or of the inside of a block or item
---@param opts? table
---@return table[] elements
function M.elements(lines, opts)
  opts = opts or {}
  local first_text = first_is_text
  first_is_text = false
  local out = {}
  local pending = {}
  local i = 1
  local count = #lines

  -- empty lines after an element are its `post_blank`; a comment that is
  -- left out leaves at least one
  local comment_before
  local function skipped_comment()
    local tail = out[#out]
    if tail and not comment_before then
      comment_before = tail.post_blank or 0
      tail.post_blank = 0
    end
  end
  local function settle()
    local tail = out[#out]
    if tail and comment_before then
      tail.post_blank = math.max(comment_before, tail.post_blank or 0, 1)
    end
    comment_before = nil
  end

  local function add(node, last)
    if opts.source_rows then
      node.first_row = opts.source_rows[i]
      node.last_row = opts.source_rows[last]
    end
    settle()
    node.post_blank = 0
    if next(pending) then
      node.affiliated = pending
      node.caption = pending.caption and M.inline(pending.caption) or nil
      node.name = pending.name or pending.tblname
      node.results = pending.results
      node.attr = pending.attr
      pending = {}
    end
    table.insert(out, node)
    i = last + 1
  end

  local function paragraph_at(first)
    local last = first
    while lines[last + 1] and not starts_element(lines[last + 1]) do
      last = last + 1
    end
    local text = {}
    for j = first, last do
      table.insert(text, vim.trim(lines[j]))
    end
    add({ type = 'paragraph', children = M.inline(table.concat(text, '\n')), indented = lines[first]:match('^[ \t]') ~= nil }, last)
  end

  while i <= count do
    local line = lines[i]
    local low = line:lower()
    if is_blank(line) then
      -- keywords above nothing are dropped
      pending = {}
      if out[#out] then
        out[#out].post_blank = out[#out].post_blank + 1
      end
      i = i + 1
    elseif low:match('^%s*#%+begin_') then
      local kind, rest = line:match('^%s*#%+[Bb][Ee][Gg][Ii][Nn]_(%S+)%s*(.-)%s*$')
      local closing = '^%s*#%+end_' .. vim.pesc(kind:lower()) .. '%s*$'
      local last
      for j = i + 1, count do
        if lines[j]:lower():match(closing) then
          last = j
          break
        end
      end
      if not last then
        -- no end: text
        paragraph_at(i)
      else
        local inner = vim.list_slice(lines, i + 1, last - 1)
        local low_kind = kind:lower()
        if low_kind == 'src' then
          local lang, switches = rest:match('^(%S+)%s*(.-)$')
          add({ type = 'src_block', lang = lang, parameters = switches or '', value = unescape_code(strip_indent(inner)) }, last)
        elseif low_kind == 'example' then
          add({ type = 'example_block', parameters = rest, value = unescape_code(strip_indent(inner)) }, last)
        elseif low_kind == 'export' then
          add({ type = 'export_block', backend = rest:match('^%S+') and rest:match('^%S+'):lower() or '', value = unescape_code(inner) }, last)
        elseif low_kind == 'comment' then
          pending = {}
          skipped_comment()
          i = last + 1
        elseif low_kind == 'verse' then
          add({ type = 'verse_block', children = M.inline(table.concat(strip_indent(inner), '\n') .. '\n') }, last)
        elseif low_kind == 'quote' or low_kind == 'center' then
          add({ type = low_kind .. '_block', children = M.elements(strip_indent(inner), opts) }, last)
        else
          add({ type = 'special_block', kind = kind, parameters = rest, children = M.elements(strip_indent(inner), opts) }, last)
        end
      end
    elseif low:match('^%s*#%+begin:') then
      local last
      for j = i + 1, count do
        if lines[j]:lower():match('^%s*#%+end:?%s*$') then
          last = j
          break
        end
      end
      if last then
        add({ type = 'dynamic_block', name = line:match(':%s*(%S+)'), children = M.elements(vim.list_slice(lines, i + 1, last - 1), opts) }, last)
      else
        i = i + 1
      end
    elseif keyword_of(line) then
      local key, value = keyword_of(line)
      if affiliated[key] then
        if key == 'caption' and pending.caption then
          pending.caption = pending.caption .. ' ' .. value
        else
          pending[key] = value
        end
        i = i + 1
      elseif key:match('^attr_') then
        pending.attr = pending.attr or {}
        local backend = key:sub(6)
        pending.attr[backend] = (pending.attr[backend] and (pending.attr[backend] .. ' ') or '') .. value
        i = i + 1
      elseif key == 'tblfm' then
        i = i + 1
      else
        local keep = pending
        pending = {}
        if key == 'print_bibliography' and M.context.cite and M.context.cite.typst then
          add({ type = 'export_block', backend = 'typst', value = { require('orgmode.export.cite_typst').bibliography(M.context.cite, value) } }, i)
        elseif key == 'print_bibliography' and M.context.cite and M.context.cite.latex then
          add({ type = 'export_block', backend = 'latex', value = vim.split(require('orgmode.export.cite_latex').bibliography(M.context.cite, value), '\n', { plain = true }) }, i)
        elseif key == 'print_bibliography' and M.context.cite then
          local style = value:match(':style%s+(%S+)')
          local at = i
          for _, nodes in ipairs(require('orgmode.export.cite').bibliography(M.context.cite, style)) do
            add({ type = 'paragraph', children = nodes, bibliography = true }, at)
            -- each entry is a paragraph of its own
            out[#out].post_blank = 1
          end
          i = at
        end
        add({ type = 'keyword', key = key, value = value }, i)
        _ = keep
      end
    elseif line:match('^%s*#%s') or line:match('^%s*#$') then
      skipped_comment()
      i = i + 1
    elseif line:match('^%s*%-%-%-%-%-+%s*$') then
      add({ type = 'horizontal_rule' }, i)
    elseif line:match('^%s*:[%w_%-]+:%s*$') and not low:match('^%s*:end:%s*$') then
      local last
      for j = i + 1, count do
        if lines[j]:lower():match('^%s*:end:%s*$') then
          last = j
          break
        elseif lines[j]:match('^%*+ ') then
          break
        end
      end
      if last then
        local name = line:match(':([%w_%-]+):')
        add({ type = 'drawer', name = name, children = M.elements(vim.list_slice(lines, i + 1, last - 1), opts), lines = vim.list_slice(lines, i + 1, last - 1) }, last)
      else
        add({ type = 'paragraph', children = M.inline(vim.trim(line)) }, i)
      end
    elseif line:match('^%s*|') then
      local last = i
      while lines[last + 1] and lines[last + 1]:match('^%s*|') do
        last = last + 1
      end
      local rows = {}
      for j = i, last do
        if lines[j]:match('^%s*|[-+]') then
          table.insert(rows, { rule = true })
        else
          local cells, objects = {}, {}
          local text = vim.trim(lines[j]):gsub('^|', ''):gsub('|$', '')
          for _, cell in ipairs(vim.split(text, '|', { plain = true })) do
            table.insert(cells, vim.trim(cell))
            table.insert(objects, M.inline(vim.trim(cell)))
          end
          table.insert(rows, { cells = cells, objects = objects })
        end
      end
      while lines[last + 1] and lines[last + 1]:lower():match('^%s*#%+tblfm:') do
        last = last + 1
      end
      add({ type = 'table', rows = rows }, last)
    elseif line:match('^%s*:%s') or line:match('^%s*:$') then
      local last = i
      while lines[last + 1] and (lines[last + 1]:match('^%s*:%s') or lines[last + 1]:match('^%s*:$')) do
        last = last + 1
      end
      local value = {}
      for j = i, last do
        table.insert(value, (lines[j]:gsub('^%s*: ?', '', 1)))
      end
      add({ type = 'fixed_width', value = value }, last)
    elseif line:match('^%[fn:[%w_%-]+%]') then
      local label, rest = line:match('^%[fn:([%w_%-]+)%]%s*(.*)$')
      local last = i
      local blanks = 0
      while lines[last + 1] do
        local next_line = lines[last + 1]
        if next_line:match('^%[fn:[%w_%-]+%]') then
          break
        end
        if is_blank(next_line) then
          blanks = blanks + 1
          if blanks == 2 then
            break
          end
        else
          blanks = 0
        end
        last = last + 1
      end
      local body = { rest }
      vim.list_extend(body, vim.list_slice(lines, i + 1, last))
      add({ type = 'footnote_definition', label = label, children = M.elements(body, opts) }, last)
    elseif line:match('^%s*\\begin{') then
      local env = line:match('\\begin{([^}]+)}')
      local last
      for j = i, count do
        if lines[j]:find('\\end{' .. env .. '}', 1, true) then
          last = j
          break
        end
      end
      if last then
        add({ type = 'latex_environment', value = vim.list_slice(lines, i, last) }, last)
      else
        add({ type = 'paragraph', children = M.inline(vim.trim(line)) }, i)
      end
    elseif low:match('^%s*clock:') then
      add({ type = 'clock', value = vim.trim(line) }, i)
    elseif opts.planning_at == i and (line:match('^%s*SCHEDULED:') or line:match('^%s*DEADLINE:') or line:match('^%s*CLOSED:')) then
      add({ type = 'planning', value = vim.trim(line) }, i)
    elseif item_start(line) and not (first_text and i == 1 and line:match('^%*')) then
      local node, last = M.list(lines, i, opts)
      add(node, last)
    else
      paragraph_at(i)
    end
  end
  settle()
  -- the empty lines at the end belong to what holds the elements
  if out[#out] then
    out[#out].post_blank = 0
  end
  return out
end

---@return table list, integer last
function M.list(lines, first, opts)
  local indent = item_start(lines[first])
  local items = {}
  local i = first
  local last = first
  while i <= #lines do
    local item_indent, bullet, rest = item_start(lines[i])
    if not item_indent or item_indent ~= indent then
      break
    end
    local body = { rest }
    local j = i + 1
    local blanks = 0
    while j <= #lines do
      local next_line = lines[j]
      if is_blank(next_line) then
        blanks = blanks + 1
        if blanks == 2 then
          break
        end
        table.insert(body, '')
      elseif indent_of(next_line) > indent then
        blanks = 0
        table.insert(body, next_line)
      else
        break
      end
      j = j + 1
    end
    local trailing = 0
    while #body > 0 and body[#body] == '' do
      table.remove(body)
      trailing = trailing + 1
    end
    local item = { bullet = bullet, post_blank = trailing }
    local first_line = body[1] or ''
    local counter = first_line:match('^%[@(%d+)%]%s*')
    if counter then
      item.counter = tonumber(counter)
      first_line = first_line:gsub('^%[@%d+%]%s*', '', 1)
    end
    local box = first_line:match('^%[([ Xx%-])%]%s') or first_line:match('^%[([ Xx%-])%]$')
    if box then
      item.checkbox = box == ' ' and 'off' or (box == '-' and 'trans' or 'on')
      first_line = first_line:gsub('^%[[ Xx%-]%]%s*', '', 1)
    end
    if bullet == '-' or bullet == '+' or bullet == '*' then
      local tag, desc = first_line:match('^(.-)%s+::%s+(.*)$')
      if not tag then
        tag = first_line:match('^(.-)%s+::$')
        desc = tag and '' or nil
      end
      if tag then
        item.tag = M.inline(tag)
        first_line = desc
      end
    end
    local rest_lines = strip_indent(vim.list_slice(body, 2))
    local content = { first_line }
    vim.list_extend(content, rest_lines)
    in_item = in_item + 1
    first_is_text = true
    local parsed, children = pcall(M.elements, content, opts)
    first_is_text = false
    in_item = in_item - 1
    if not parsed then
      error(children, 0)
    end
    item.children = children
    table.insert(items, item)
    last = j - 1
    while last > i and is_blank(lines[last]) do
      last = last - 1
    end
    i = j
    if blanks == 2 then
      break
    end
  end
  items[#items].post_blank = 0
  local first_item = items[1]
  local kind = 'unordered'
  if first_item.tag then
    kind = 'descriptive'
  elseif first_item.bullet:match('^%d') or first_item.bullet:match('^%a[.)]') then
    kind = 'ordered'
  end
  return { type = 'plain_list', kind = kind, items = items }, last
end

--------------------------------------------------------------------------
-- The document

M.default_todo = { 'TODO', 'DONE' }
M.default_done = { DONE = true }

---@param title string the rest of a heading line
---@param todo_keywords table<string, boolean> keyword → is a done keyword
local function parse_heading(title, todo_keywords)
  local node = { tags = {} }
  local word = title:match('^(%S+)')
  if word and todo_keywords[word] ~= nil and (title:match('^%S+%s') or title == word) then
    node.todo = word
    node.done = todo_keywords[word]
    title = title:gsub('^%S+%s*', '', 1)
  end
  local priority = title:match('^%[#(.)%]')
  if priority then
    node.priority = priority
    title = title:gsub('^%[#.%]%s*', '', 1)
  end
  local tags = title:match('%s+(:[%w_@#%%:]+:)%s*$') or title:match('^(:[%w_@#%%:]+:)%s*$')
  if tags then
    title = title:sub(1, #title - #title:match('%s*:[%w_@#%%:]+:%s*$'))
    for tag in tags:gmatch('[^:]+') do
      table.insert(node.tags, tag)
    end
  end
  if title:match('^COMMENT%s') or title == 'COMMENT' then
    node.commented = true
    title = title:gsub('^COMMENT%s*', '', 1)
  end
  node.raw_title = vim.trim(title)
  node.title = M.inline(node.raw_title)
  return node
end

---@param lines string[]
---@param opts? { todo_keywords?: table<string, boolean> }
---@return table document
function M.document(lines, opts)
  opts = opts or {}
  local doc = { type = 'document', keywords = {}, keyword_list = {}, children = {}, footnotes = {}, macros = {} }
  local todo = {}
  local declared = false
  for _, line in ipairs(lines) do
    local key, value = line:match('^#%+([%w_]+):%s*(.-)%s*$')
    if key then
      key = key:upper()
      table.insert(doc.keyword_list, { key = key, value = value })
      if key == 'TODO' or key == 'SEQ_TODO' or key == 'TYP_TODO' then
        declared = true
        local done = false
        local words = vim.split(value, '%s+', { trimempty = true })
        local has_bar = vim.tbl_contains(words, '|')
        for index, word in ipairs(words) do
          if word == '|' then
            done = true
          else
            local name = word:gsub('%(.*%)$', '')
            todo[name] = done or (not has_bar and index == #words)
          end
        end
      elseif key == 'MACRO' then
        local name, body = value:match('^(%S+)%s*(.*)$')
        if name then
          doc.macros[name:lower()] = body
        end
      elseif key == 'OPTIONS' or key == 'LATEX_HEADER' or key == 'TYPST_HEADER' or key == 'HTML_HEAD' or key == 'HTML_HEAD_EXTRA' or key == 'LATEX_HEADER_EXTRA' then
        doc.keywords[key] = doc.keywords[key] and (doc.keywords[key] .. (key == 'OPTIONS' and ' ' or '\n') .. value) or value
      elseif key == 'TITLE' or key == 'AUTHOR' or key == 'SUBTITLE' or key == 'DESCRIPTION' or key == 'KEYWORDS' then
        doc.keywords[key] = doc.keywords[key] and (doc.keywords[key] .. ' ' .. value) or value
      else
        doc.keywords[key] = value
      end
    end
  end
  if not declared then
    todo = opts.todo_keywords or { TODO = false, DONE = true }
  end
  doc.todo_keywords = todo
  M.context = { macros = doc.macros, keywords = doc.keywords, counters = {}, filename = opts.filename, cite = opts.cite }
  -- the radio targets of the whole document, before any text is read
  local radio, known = {}, {}
  for _, line in ipairs(lines) do
    for words in line:gmatch('<<<([^<>\n]+)>>>') do
      local key = radio_key(words)
      if key ~= '' and not known[key] then
        known[key] = true
        table.insert(radio, key)
      end
    end
  end
  table.sort(radio, function(a, b)
    return #a > #b
  end)
  M.context.radio = radio

  -- sections
  local stack = { doc }
  local section = {}
  local section_owner = doc
  local source_rows = opts.source_rows and {} or nil
  local function close_section()
    local planning_at
    if section_owner ~= doc then
      planning_at = 1
    end
    local body = section
    -- the empty lines between a heading and its text
    section_owner.pre_blank = 0
    for _, text in ipairs(body) do
      if not is_blank(text) then
        break
      end
      section_owner.pre_blank = section_owner.pre_blank + 1
    end
    section_owner.has_section = false
    for _, text in ipairs(body) do
      if not is_blank(text) then
        section_owner.has_section = true
        break
      end
    end
    -- the property drawer of an entry
    local at = 1
    if section_owner ~= doc and body[1] and (body[1]:match('^%s*SCHEDULED:') or body[1]:match('^%s*DEADLINE:') or body[1]:match('^%s*CLOSED:')) then
      at = 2
    end
    if body[at] and body[at]:match('^%s*:PROPERTIES:%s*$') then
      local stop
      for j = at + 1, #body do
        if body[j]:match('^%s*:END:%s*$') then
          stop = j
          break
        end
      end
      if stop then
        section_owner.properties = section_owner.properties or {}
        for j = at + 1, stop - 1 do
          local key, value = body[j]:match('^%s*:(%S+):%s*(.-)%s*$')
          if key then
            section_owner.properties[key:upper()] = value
          end
        end
        local without = vim.list_slice(body, 1, at - 1)
        vim.list_extend(without, vim.list_slice(body, stop + 1))
        body = without
        if source_rows then
          for _ = at, stop do table.remove(source_rows, at) end
        end
      end
    end
    M.context.properties = section_owner.properties
    local elements = M.elements(body, { planning_at = planning_at, source_rows = source_rows })
    local kept = {}
    for _, element in ipairs(elements) do
      if element.type == 'footnote_definition' then
        -- where it is written decides how wide plain text fills it
        element.owner = section_owner
        doc.footnotes[element.label] = element
      else
        table.insert(kept, element)
      end
    end
    section_owner.section = kept
    section = {}
    source_rows = opts.source_rows and {} or nil
  end
  for row, line in ipairs(lines) do
    local stars, title = line:match('^(%*+)%s+(.*)$')
    if not stars then
      stars = line:match('^(%*+)$')
      title = stars and '' or nil
    end
    if stars then
      close_section()
      local node = parse_heading(title, todo)
      node.type = 'headline'
      if source_rows then node.first_row = row end
      node.level = #stars
      node.children = {}
      while #stack > 1 and stack[#stack].level >= node.level do
        table.remove(stack)
      end
      table.insert(stack[#stack].children, node)
      node.parent = stack[#stack]
      table.insert(stack, node)
      section_owner = node
    else
      table.insert(section, line)
      if source_rows then table.insert(source_rows, row) end
    end
  end
  close_section()
  return doc
end

return M
