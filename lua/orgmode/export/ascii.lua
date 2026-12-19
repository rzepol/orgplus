-- Plain text export, as Emacs writes it (ox-ascii.el) with its default
-- settings and the ASCII character set.
local Ox = require('orgmode.export.ox')
local Parse = require('orgmode.export.parse')
local Html = require('orgmode.export.html')
local entities = require('orgmode.export.entities')

local M = {}

local TEXT_WIDTH = 72
local INNER_MARGIN = 2
local QUOTE_MARGIN = 6
-- a line break that filling must keep
local HARD = '\1'

local function nonblank(text)
  return text ~= nil and text:match('%S') ~= nil
end

local function width_of(text)
  return vim.fn.strdisplaywidth(text)
end

---Exactly one newline at the end; nothing stays nothing.
local function normalize(text)
  if text == nil or text == '' then
    return ''
  end
  return text:gsub('\n*$', '') .. '\n'
end

local function close(text, post_blank)
  if text == nil or text == '' then
    return ''
  end
  return normalize(text) .. ('\n'):rep(post_blank or 0)
end

---Indent every line that holds something.
local function indent(text, width)
  if width == 0 or text == '' then
    return text
  end
  local pad = (' '):rep(width)
  return (('\n' .. text):gsub('\n([ \t]*[^ \t\n])', '\n' .. pad .. '%1'):sub(2))
end

---White space as Emacs indents with: tabs, then blanks.
local function tabs(count)
  return ('\t'):rep(math.floor(count / 8)) .. (' '):rep(count % 8)
end

---Break one line of text at blanks so that no line is wider than `width`
---(Emacs: fill-region-as-paragraph).
local function fill_line(text, width)
  local lead = text:match('^[ \t]*')
  local rest = text:sub(#lead + 1):gsub('[ \t]+$', '')
  -- a run of blanks is one blank, or two after the end of a sentence
  rest = rest:gsub('(.?)([%]})"\']*)(  +)', function(before, closers, _)
    return before .. closers .. (before:match('[.?!]') and '  ' or ' ')
  end)
  local chars = vim.fn.split(lead .. rest, '\\zs')
  local count = #chars
  local floor = #vim.fn.split(lead, '\\zs') + 1
  local lines = {}
  local start = 1
  -- a blank where a line may end: not the single one after a period
  local function run_at(index)
    local first, last = index, index
    while first - 1 >= floor and chars[first - 1] == ' ' do
      first = first - 1
    end
    while chars[last + 1] == ' ' do
      last = last + 1
    end
    if first <= floor then
      return nil, first, last
    end
    if first == last and chars[first - 1] == '.' then
      return nil, first, last
    end
    return true, first, last
  end
  while start <= count do
    local used, index = 0, start
    while index <= count do
      local char_width = #chars[index] == 1 and 1 or width_of(chars[index])
      if used + char_width > width then
        break
      end
      used = used + char_width
      index = index + 1
    end
    if index > count then
      table.insert(lines, table.concat(chars, '', start, count))
      break
    end
    local first, last
    local at = index
    while at >= floor and at >= start do
      if chars[at] == ' ' then
        local ok, a, b = run_at(at)
        if ok and a > start then
          first, last = a, b
          break
        end
        at = a - 1
      else
        at = at - 1
      end
    end
    if not first then
      at = index + 1
      while at <= count do
        if chars[at] == ' ' then
          local ok, a, b = run_at(at)
          if ok and a > start then
            first, last = a, b
            break
          end
          at = b + 1
        else
          at = at + 1
        end
      end
    end
    if not first then
      table.insert(lines, table.concat(chars, '', start, count))
      break
    end
    table.insert(lines, table.concat(chars, '', start, first - 1))
    start = last + 1
    floor = start
  end
  return lines
end

---Fill a paragraph. Lines of the source are joined; a line break made on
---purpose stays.
---@param how? string 'left' (default), 'center' or 'right'
local function fill(text, width, info, how)
  local trailing = text:match('\n$') and '\n' or ''
  text = text:gsub('\n+$', '')
  if info.options['\\n'] then
    text = text:gsub('\n', HARD)
  end
  local out = {}
  for _, piece in ipairs(vim.split(text, HARD, { plain = true })) do
    -- a sentence that ends a line is followed by two blanks
    piece = piece:gsub('([.?!][%]})"\']*)\n', '%1 \n'):gsub('[ \t]*\n[ \t]*', function(found)
      return found:match('^ ') and '  ' or ' '
    end)
    local lines = fill_line(piece, width)
    if #lines == 0 then
      lines = { '' }
    end
    vim.list_extend(out, lines)
  end
  if how == 'center' or how == 'right' then
    for index, line in ipairs(out) do
      line = vim.trim(line)
      local space = width - width_of(line)
      space = how == 'center' and math.floor(space / 2) or space
      out[index] = (space > 0 and line ~= '') and (tabs(space) .. line) or line
    end
  end
  return table.concat(out, '\n') .. trailing
end
M.fill = fill

---Justify lines one by one, with blanks (Emacs: org-ascii--justify-lines).
local function justify_lines(text, width, how)
  local out = {}
  for _, line in ipairs(vim.split(text, '\n', { plain = true })) do
    local trimmed = vim.trim(line)
    local space = width - width_of(trimmed)
    if how == 'center' then
      space = math.floor(space / 2)
    elseif how ~= 'right' then
      space = 0
    end
    table.insert(out, (space > 0 and trimmed ~= '') and ((' '):rep(space) .. trimmed) or trimmed)
  end
  return table.concat(out, '\n')
end

---Move a block as a whole to the centre or the right.
local function justify_block(text, ctx)
  local how = ctx.justify
  if not how or how == 'left' or not nonblank(text) then
    return text
  end
  local widest = 0
  local lines = vim.split(text, '\n', { plain = true })
  for _, line in ipairs(lines) do
    if nonblank(line) then
      local line_width = width_of(line)
      if line_width >= ctx.width then
        return text
      end
      widest = math.max(widest, line_width)
    end
  end
  local offset = math.floor((ctx.width - widest) / (how == 'right' and 1 or 2))
  if offset == 0 then
    return text
  end
  for index, line in ipairs(lines) do
    if nonblank(line) then
      lines[index] = tabs(offset) .. line
    end
  end
  return table.concat(lines, '\n')
end

local objects, elements

local function plain_text(text, info)
  if info.options['-'] then
    text = text:gsub('\\%-', '')
    if info.charset == 'utf-8' then
      text = text:gsub('%-%-%-', '—'):gsub('%-%-', '–'):gsub('%.%.%.', '…')
    end
  end
  return text
end

---Whether the characters of UTF-8 may be used for rules and bullets.
local function utf8(info)
  return info.charset == 'utf-8'
end

local function numbers_of(headline)
  return table.concat(headline.numbers, '.')
end

---What a link to `destination` is said to point at.
local function describe(destination, info)
  if destination.type == 'headline' then
    return ('See section %s'):format(destination.numbers and numbers_of(destination) or vim.trim(objects(destination.title, info, { notes = false })))
  end
  local enumerable = destination
  local number = destination.ordinal
  if destination.type == 'target' then
    enumerable = destination.inside or destination
    if enumerable.type ~= 'paragraph' and enumerable.type ~= 'src_block' and enumerable.type ~= 'table' then
      enumerable = destination.headline or enumerable
    end
    -- the place of a target is a list of numbers, written as Emacs prints one
    local place = M.place(destination)
    number = place and ('(' .. table.concat(place, ' ') .. ')') or nil
  end
  if enumerable.type == 'headline' then
    return ('See section %s'):format(enumerable.numbers and numbers_of(enumerable) or vim.trim(objects(enumerable.title, info, { notes = false })))
  end
  if not number then
    return 'Unknown reference'
  elseif enumerable.type == 'paragraph' then
    return ('See figure %s'):format(number)
  elseif enumerable.type == 'src_block' then
    return ('See listing %s'):format(number)
  elseif enumerable.type == 'table' then
    return ('See table %s'):format(number)
  end
  return 'Unknown reference'
end

---Where a target is: the numbers of its list item, or of its entry.
function M.place(target)
  return target.item_path or (target.headline and target.headline.numbers) or nil
end

local function link(node, info, ctx)
  local desc = node.children and objects(node.children, info, ctx) or nil
  if desc == '' then
    desc = nil
  end
  node._ascii = true
  local kind = node.kind
  if kind == 'coderef' then
    return desc or node.path
  end
  if kind == 'radio' then
    node._ascii = false
    return desc or ''
  end
  if kind == 'custom-id' or kind == 'fuzzy' or kind == 'id' then
    local destination = info.resolve(node)
    if not destination then
      table.insert(info.broken, node.raw)
      local setting = info.options['broken-links']
      if setting == 'mark' then
        return ('[BROKEN LINK: %s]'):format(node.path)
      elseif setting then
        return ''
      end
      return desc and ('[%s]'):format(desc) or node.raw
    end
    if desc then
      return ctx.notes == false and ('[%s] (%s)'):format(desc, describe(destination, info)) or ('[%s]'):format(desc)
    end
    if destination.type == 'headline' then
      return destination.numbers and numbers_of(destination) or objects(destination.title, info, ctx)
    end
    if destination.ordinal then
      return tostring(destination.ordinal)
    end
    if destination.type == 'target' and M.place(destination) then
      return table.concat(M.place(destination), '.')
    end
    return '???'
  end
  if kind == 'doi' then
    local uri = 'https://doi.org/' .. node.path
    node._ascii = false
    if not desc then
      return ('<%s>'):format(uri)
    end
    -- no note is written for it after the text
    return ctx.notes == false and ('[%s] (<%s>)'):format(desc, uri) or ('[%s]'):format(desc)
  end
  if not desc then
    return ('<%s>'):format(node.raw)
  end
  return ('[%s]'):format(desc) .. (ctx.notes == false and (' (<%s>)'):format(node.raw) or '')
end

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
      local value = info.charset == 'utf-8' and node.quoted or node.value
      text = Ox.quotes(plain_text(swallow and value:gsub('^[ \t]+', '') or value, info), info, 'utf8')
      swallow = false
    elseif kind == 'bold' or kind == 'italic' or kind == 'underline' or kind == 'strike_through' then
      local marker = ({ bold = '*', italic = '/', underline = '_', strike_through = '+' })[kind]
      text = marker .. objects(node.children, info, ctx) .. marker
    elseif kind == 'verbatim' or kind == 'code' then
      text = ("`%s'"):format(node.value)
    elseif kind == 'entity' then
      text = options.e and entities[node.name][({ ['utf-8'] = 'utf8', latin1 = 'latin1' })[info.charset] or 'ascii'] or ('\\' .. node.name)
    elseif kind == 'line_break' then
      text = HARD
    elseif kind == 'subscript' or kind == 'superscript' then
      local marker = kind == 'subscript' and '_' or '^'
      local inner = objects(node.children, info, ctx)
      text = marker .. (node.braces and ('{' .. inner .. '}') or inner)
    elseif kind == 'link' then
      text = link(node, info, ctx)
      swallow = text == ''
    elseif kind == 'footnote_reference' then
      if options.f then
        node._footnote = node._footnote or info.footnote(node)
        text = ('[%d]'):format(node._footnote.n)
      else
        text = ''
        pruned = true
      end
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
      text = wanted and plain_text(node.value, info) or ''
      pruned = not wanted
    elseif kind == 'statistics_cookie' then
      text = options.stat and node.value or ''
      pruned = not options.stat
    elseif kind == 'radio_target' then
      text = objects(node.children, info, ctx)
    elseif kind == 'latex_fragment' then
      text = node.value
    elseif kind == 'export_snippet' then
      text = node.backend == 'ascii' and node.value or ''
      swallow = node.backend ~= 'ascii'
    elseif kind == 'inline_src_block' or kind == 'inline_babel_call' then
      local exports = (node.header or ''):match(':exports%s+(%S+)') or 'results'
      local shown = {}
      if kind == 'inline_src_block' and (exports == 'code' or exports == 'both' or (exports == 'results' and not node.result)) then
        table.insert(shown, ("`%s'"):format(node.value))
      end
      if node.result and (exports == 'results' or exports == 'both') then
        table.insert(shown, (objects(node.result, info, ctx)))
      end
      text = table.concat(shown, ' ')
      swallow = text == ''
    else
      -- a target writes nothing
      text = ''
      swallow = true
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

local function caption_of(node, info, ctx)
  if not node.caption then
    return nil
  end
  local word = node.type == 'table' and 'Table' or 'Listing'
  return fill(('%s %d: %s'):format(word, node.ordinal or 0, objects(node.caption, info, ctx)), ctx.width, info)
end

local function box(text, info)
  text = text:gsub('\n[ \t]*$', '')
  if utf8(info) then
    return ('┌────\n%s\n└────'):format((('\n' .. text):gsub('\n', '\n│ '):sub(2)))
  end
  return (',----\n%s\n`----'):format((('\n' .. text):gsub('\n', '\n| '):sub(2)))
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
  local digits = #tostring(#lines + start)
  local out = {}
  for index, line in ipairs(lines) do
    table.insert(out, (numbered and ('%' .. digits .. 'd  '):format(start + index) or '') .. line .. '\n')
  end
  return table.concat(out)
end

local function is_number(text)
  return text:match('^[<>]?[%-%+%^%.%d]*%d[%-%+%^%.%deEdDx%(%)%%:]*$') ~= nil
end

local function org_table(node, info, ctx)
  if not info.options['|'] then
    return nil
  end
  local layout = Ox.table_layout(node)
  local cookies, columns = layout.cookies, layout.columns
  local rows = {}
  for _, row in ipairs(layout.rows) do
    if row.rule then
      table.insert(rows, row)
    else
      local texts = {}
      for column = 1, #row.cells do
        texts[column] = objects(row.objects[column], info, ctx):gsub(HARD, '\n')
      end
      table.insert(rows, { texts = texts })
    end
  end
  local widths, align = {}, {}
  for column = 1, columns do
    local numbers, total, previous, widest = 0, 0, false, 0
    for _, row in ipairs(rows) do
      if not row.rule then
        local value = row.texts[column] or ''
        widest = math.max(widest, width_of(value))
        total = total + 1
        if is_number(value) or (value == '' and previous) then
          previous = true
          numbers = numbers + 1
        else
          previous = false
        end
      end
    end
    widths[column] = widest
    align[column] = cookies[column] or ((total > 0 and numbers / total >= 0.5) and 'r' or 'l')
  end
  local pretty = utf8(info)
  local left, right = layout.left, layout.right
  ---A line above, between or below rows, as wide as the cells of `row`.
  local function hline(row, lcorner, horiz, vert, rcorner)
    local parts = {}
    local count = #row.texts
    for column = 1, count do
      if column == 1 and left[1] then
        table.insert(parts, lcorner)
      end
      table.insert(parts, horiz:rep(widths[column] + 2))
      if right[column] then
        table.insert(parts, column == count and rcorner or vert)
      end
    end
    return table.concat(parts)
  end
  local first_row, last_row
  for index, row in ipairs(rows) do
    if not row.rule then
      first_row = first_row or index
      last_row = index
    end
  end
  local out = {}
  for index, row in ipairs(rows) do
    if not row.rule then
      local above = rows[index - 1] and rows[index - 1].rule
      local below = rows[index + 1] and rows[index + 1].rule
      if index == first_row and (pretty or above) then
        table.insert(out, pretty and hline(row, '┍', '━', '┯', '┑') or hline(row, '+', '-', '+', '+'))
      elseif above then
        table.insert(out, pretty and hline(row, '├', '─', '┼', '┤') or hline(row, '+', '-', '+', '+'))
      end
      local bar = pretty and '│' or '|'
      local cells = {}
      for column = 1, #row.texts do
        local data = justify_lines(row.texts[column], widths[column], ({ l = 'left', r = 'right', c = 'center' })[align[column]])
        table.insert(cells, ' ' .. data .. (' '):rep(math.max(0, widths[column] - width_of(data))) .. ' ' .. (right[column] and bar or ''))
      end
      table.insert(out, (left[1] and bar or '') .. table.concat(cells))
      if index == last_row and (pretty or below) then
        table.insert(out, pretty and hline(row, '┕', '━', '┷', '┙') or hline(row, '+', '-', '+', '+'))
      end
    end
  end
  local text = #out > 0 and (table.concat(out, '\n') .. '\n') or ''
  return justify_block(text .. (caption_of(node, info, ctx) or ''), ctx)
end

local function plain_list(node, info, ctx)
  local out = {}
  local number = 0
  for _, item in ipairs(node.items) do
    number = item.counter or (number + 1)
    local checkbox = ((utf8(info) and { on = '☑ ', off = '☐ ', trans = '☒ ' }) or { on = '[X] ', off = '[ ] ', trans = '[-] ' })[item.checkbox] or ''
    local bullet, margin
    local descriptive = node.kind == 'descriptive'
    if descriptive then
      -- the box is written before and after the term (as Emacs does)
      bullet = checkbox .. (item.tag and objects(item.tag, info, ctx) or '')
      margin = QUOTE_MARGIN
    elseif node.kind == 'ordered' then
      bullet = (item.bullet:gsub('[%w]+', tostring(number), 1)) .. ' '
      margin = width_of(bullet)
    else
      bullet = item.bullet .. ' '
      if utf8(info) then
        bullet = bullet:gsub('%*', '‣'):gsub('%+', '⁃'):gsub('%-', '•')
      end
      margin = width_of(bullet)
    end
    local inner = vim.tbl_extend('force', ctx, { width = ctx.width - (descriptive and QUOTE_MARGIN or (width_of(bullet) + width_of(checkbox))) })
    local parts = {}
    local first_kind
    for _, child in ipairs(item.children) do
      local text = M.element(child, info, inner)
      if nonblank(text) and not first_kind then
        first_kind = child.type
      end
      table.insert(parts, close(text, child.post_blank))
    end
    local contents = indent(normalize(table.concat(parts)), margin)
    local text
    if not descriptive and nonblank(contents) and first_kind == 'paragraph' then
      text = bullet .. checkbox .. vim.trim(contents)
    else
      text = bullet .. checkbox .. '\n' .. contents
    end
    table.insert(out, close(text, item.post_blank))
  end
  return table.concat(out)
end

local toc

function M.element(node, info, ctx)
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
    local contents = objects(node.children, info, vim.tbl_extend('force', ctx, { only_timestamps = only_timestamps, paragraph = node }))
    contents = contents:gsub('\n[ \t]*\n', '\n')
    if ctx.id then
      contents = ctx.id .. contents
      ctx.id = nil
    end
    if not nonblank(contents) then
      return contents
    end
    return (fill(contents .. '\n', ctx.width, info, ctx.justify):gsub(HARD, '\n'))
  elseif kind == 'plain_list' then
    return plain_list(node, info, ctx)
  elseif kind == 'table' then
    return org_table(node, info, ctx)
  elseif kind == 'src_block' or kind == 'example_block' then
    local text = code(node, info)
    if text == '' then
      return ''
    end
    local caption = kind == 'src_block' and caption_of(node, info, ctx) or nil
    return justify_block(box(text, info) .. (caption and ('\n' .. caption) or ''), ctx)
  elseif kind == 'fixed_width' then
    if not options[':'] then
      return nil
    end
    return justify_block(box(table.concat(node.value, '\n'), info), ctx)
  elseif kind == 'quote_block' then
    return indent(elements(node.children, info, vim.tbl_extend('force', ctx, { width = ctx.width - 2 * QUOTE_MARGIN })), QUOTE_MARGIN)
  elseif kind == 'verse_block' then
    local inner = vim.tbl_extend('force', ctx, { width = ctx.width - 2 * QUOTE_MARGIN })
    local contents = objects(node.children, info, inner):gsub(HARD, '\n')
    return indent(justify_block(contents, inner), QUOTE_MARGIN)
  elseif kind == 'center_block' then
    return elements(node.children, info, vim.tbl_extend('force', ctx, { justify = 'center' }))
  elseif kind == 'special_block' then
    local how = ({ JUSTIFYRIGHT = 'right', JUSTIFYLEFT = 'left' })[node.kind or '']
    return elements(node.children, info, how and vim.tbl_extend('force', ctx, { justify = how }) or ctx)
  elseif kind == 'dynamic_block' then
    return elements(node.children, info, ctx)
  elseif kind == 'drawer' then
    if not Ox.with_drawer(info, node.name) then
      return nil
    end
    return elements(node.children, info, ctx)
  elseif kind == 'horizontal_rule' then
    local wanted = node.attr and node.attr.ascii and node.attr.ascii:match(':width%s+(%d+)')
    return justify_lines((utf8(info) and '―' or '-'):rep(tonumber(wanted) or ctx.width), ctx.width, 'center')
  elseif kind == 'export_block' then
    return node.backend == 'ascii' and justify_block(table.concat(node.value, '\n'), ctx) or nil
  elseif kind == 'keyword' then
    if node.key == 'ascii' then
      return justify_block(node.value, ctx)
    elseif node.key == 'toc' and node.value:match('headlines') then
      local scope = node.value:match('local') and ctx.headline or nil
      return justify_block(toc(info, tonumber(node.value:match('%d+')), ctx.width, scope), ctx)
    elseif node.key == 'toc' and (node.value:match('listings') or node.value:match('tables')) then
      local listings = node.value:match('listings') ~= nil
      local title = listings and 'List of Listings' or 'List of Tables'
      local lines = {}
      local function gather(owner)
        Ox.walk(owner, function(element)
          if element.caption and element.ordinal and element.type == (listings and 'src_block' or 'table') then
            local initial = ('%s %d:'):format(listings and 'Listing' or 'Table', element.ordinal)
            local text = fill(objects(element.caption, info, ctx), ctx.width - #initial, info)
            table.insert(lines, initial .. ' ' .. vim.trim(indent(text, #initial)))
          end
        end)
        for _, child in ipairs(owner.children) do
          gather(child)
        end
      end
      gather(info.doc)
      return justify_block(title .. '\n' .. (utf8(info) and '─' or '_'):rep(#title) .. '\n\n' .. table.concat(lines, '\n'), ctx)
    end
    return nil
  elseif kind == 'latex_environment' then
    local lines = vim.deepcopy(node.value)
    local shared
    for _, line in ipairs(lines) do
      if nonblank(line) then
        local lead = #line:match('^ *')
        shared = shared and math.min(shared, lead) or lead
      end
    end
    for index, line in ipairs(lines) do
      lines[index] = line:sub((shared or 0) + 1)
    end
    return justify_block(table.concat(lines, '\n'), ctx)
  elseif kind == 'planning' then
    if not options.p then
      return nil
    end
    local parts = {}
    for _, word in ipairs({ 'CLOSED', 'DEADLINE', 'SCHEDULED' }) do
      local stamp, blank, more = node.value:match(word .. ':%s*([<%[][^>%]]*[>%]])(%s*)(.?)')
      if stamp then
        -- the blanks after a date are written with it (as Emacs does)
        table.insert(parts, word .. ': ' .. stamp .. (more ~= '' and blank or ''))
      end
    end
    return justify_block(table.concat(parts, ' '), ctx)
  elseif kind == 'clock' then
    if not options.c then
      return nil
    end
    local stamp, blank = node.value:match('(%[[^%]]*%]%-%-%[[^%]]*%])([ \t]?)')
    if not stamp then
      stamp, blank = node.value:match('(%[[^%]]*%])') or '', ''
    end
    local hours, minutes = node.value:match('=>%s*(%d+):(%d+)')
    return justify_block('CLOCK: ' .. stamp .. blank .. (hours and (' => %2s:%02d'):format(hours, tonumber(minutes)) or ''), ctx)
  end
  return nil
end

elements = function(list, info, ctx)
  local out = {}
  for _, node in ipairs(list) do
    table.insert(out, close(M.element(node, info, ctx), node.post_blank))
  end
  return table.concat(out)
end

---The line of a heading: number, keyword, priority, text, tags at the right.
local function build_title(headline, info, width, underline, notags, in_toc)
  local options = info.options
  local numbers = ''
  if headline.numbers then
    numbers = in_toc and ('%d. '):format(headline.numbers[#headline.numbers]) or (numbers_of(headline) .. ' ')
  end
  local title = headline.title
  if in_toc and headline.properties and headline.properties.ALT_TITLE then
    title = Parse.inline(headline.properties.ALT_TITLE)
  end
  local text = vim.trim(objects(title, info, { notes = in_toc and false or nil }):gsub(HARD, '\n'))
  local todo = options.todo and headline.todo and (headline.todo .. ' ') or ''
  local priority = options.pri and headline.priority and ('(#%s) '):format(headline.priority) or ''
  local first = numbers .. todo .. priority .. text
  local out = first
  if not notags and options.tags and #headline.tags > 0 then
    local tags = ':' .. table.concat(headline.tags, ':') .. ':'
    out = out .. ' ' .. (' '):rep(math.max(width - (1 + width_of(first)), width_of(tags)) - width_of(tags)) .. tags
  end
  if underline then
    local char = (utf8(info) and { '═', '─', '╌', '┄', '┈' } or { '=', '~', '-' })[headline.rel_level]
    if char then
      out = out .. '\n' .. char:rep(width_of(first))
    end
  end
  return out
end

toc = function(info, depth, width, scope)
  local out = {}
  for _, headline in ipairs(Ox.toc_headlines(info, depth, scope)) do
    local space = (headline.rel_level - 1) * 3
    local notags = not info.options.tags or info.options.tags == 'not-in-toc'
    table.insert(out, (space > 0 and (('.'):rep(space - 1) .. ' ') or '') .. build_title(headline, info, width - space, false, notags, true))
  end
  local head = scope and '' or ('Table of Contents\n' .. (utf8(info) and '─' or '_'):rep(17) .. '\n\n')
  return head .. table.concat(out, '\n')
end

---The links of an entry's own text, listed after it.
local function describe_links(owner, info, width)
  local out, seen = {}, {}
  Ox.walk(owner, function(node)
    if node.type ~= 'link' or not node._ascii or not node.children then
      return
    end
    local anchor = objects(node.children, info, {}):gsub(HARD, '\n')
    local print = node.raw .. '\0' .. vim.trim(anchor):gsub('%s+', ' ')
    if seen[print] then
      return
    end
    seen[print] = true
    local kind = node.kind
    if kind == 'coderef' or kind == 'radio' then
      return
    end
    local text
    if kind == 'custom-id' or kind == 'fuzzy' or kind == 'id' then
      local destination = info.resolve(node)
      if not destination then
        return
      end
      text = ('[%s] %s'):format(anchor, describe(destination, info))
    else
      text = ('[%s] <%s>'):format(anchor, node.raw)
    end
    table.insert(out, fill(text, width, info) .. '\n\n')
  end)
  return table.concat(out)
end

---Two empty lines after every entry and every text of an entry.
local function spaced(text)
  if text == '' or not text:match('\n$') then
    return text
  end
  return text:gsub('\n[ \t\n]*$', '') .. '\n\n\n'
end

local headlines

local function section_text(owner, info, width, margin)
  if not owner.has_section and not (owner.type ~= 'headline' and owner.section and #owner.section > 0) then
    return nil
  end
  local contents = normalize(elements(owner.section or {}, info, { width = width, headline = owner.type == 'headline' and owner or nil }))
  return indent(contents, margin)
end

---The text of an entry's own section, at the width it has in a document
---but not indented, with links written out in place (for iCalendar).
---@return string|nil
function M.section_plain(owner, info)
  if not owner.section or #owner.section == 0 then
    return nil
  end
  local rank = owner.low_level and (owner.rel_level - info.options.H) or nil
  local width = TEXT_WIDTH - (rank and rank * 2 or INNER_MARGIN)
  return normalize(elements(owner.section, info, { width = width, headline = owner, notes = false }))
end

local function headline_text(headline, info)
  local rank = headline.low_level and (headline.rel_level - info.options.H) or nil
  local width = TEXT_WIDTH - (rank and rank * 2 or 0)
  local title = build_title(headline, info, width, not rank)
  local section = section_text(headline, info, TEXT_WIDTH - (rank and rank * 2 or INNER_MARGIN), rank and 0 or INNER_MARGIN)
  local links = describe_links(headline, info, width)
  local children = headlines(headline, info)
  local body
  if nonblank(links) then
    body = (section and (normalize(section) .. '\n\n') or '') .. links .. children
  else
    body = (section and spaced(section) or '') .. children
  end
  body = normalize(body)
  if rank then
    local bullets = ({ ['utf-8'] = { '◊' }, latin1 = { '§', '¶' } })[info.charset] or { '*', '+', '-' }
    local bullet = bullets[(rank - 1) % #bullets + 1] .. ' '
    return bullet .. title .. '\n\n' .. indent(body, 2)
  end
  return title .. '\n\n' .. body
end

headlines = function(node, info)
  local out = {}
  for _, child in ipairs(node.children) do
    table.insert(out, spaced(normalize(headline_text(child, info))))
  end
  return table.concat(out)
end

local function footnotes(info)
  if #info.footnotes == 0 or not info.options.f then
    return ''
  end
  local parts = {}
  local index = 1
  while index <= #info.footnotes do
    local entry = info.footnotes[index]
    local id = ('[%d] '):format(entry.n)
    local ctx = { width = TEXT_WIDTH, notes = false }
    local text
    if entry.inline then
      text = fill(id .. objects(entry.inline, info, ctx), TEXT_WIDTH, info):gsub(HARD, '\n')
    else
      local definition = entry.definition or {}
      -- as wide as the text of the entry the definition is written in
      local owner = entry.owner
      if owner and owner.type == 'headline' and owner.rel_level then
        local rank = owner.low_level and (owner.rel_level - info.options.H) or nil
        ctx.width = TEXT_WIDTH - (rank and rank * 2 or INNER_MARGIN)
      end
      if definition[1] and definition[1].type == 'paragraph' then
        ctx.id = id
        text = elements(definition, info, ctx)
      else
        text = id .. '\n' .. elements(definition, info, ctx)
      end
    end
    table.insert(parts, vim.trim(text))
    index = index + 1
  end
  return '\n\n\nFootnotes\n' .. (utf8(info) and '─' or '_'):rep(9) .. '\n\n' .. table.concat(parts, '\n\n')
end

---@param doc table
---@param info table
---@return string
function M.body(doc, info)
  info.doc = doc
  -- a target is described by the list item or the entry it is in
  local function scan(list, path, headline)
    for _, element in ipairs(list) do
      if element.type == 'plain_list' then
        local number = 0
        for _, item in ipairs(element.items) do
          number = item.counter or (number + 1)
          local inner = vim.list_extend(vim.list_extend({}, path), { number })
          for _, object in ipairs(item.tag or {}) do
            if object.type == 'target' then
              object.item_path, object.headline = inner, headline
            end
          end
          scan(item.children, inner, headline)
        end
      else
        Ox.walk(element, function(node)
          if node.type == 'target' then
            node.item_path = #path > 0 and path or nil
            node.headline = headline
          end
        end)
      end
    end
  end
  local function mark(node)
    scan(node.section or {}, {}, node.type == 'headline' and node or nil)
    for _, object in ipairs(node.type == 'headline' and node.title or {}) do
      if object.type == 'target' then
        object.headline = node
      end
    end
    for _, child in ipairs(node.children) do
      mark(child)
    end
  end
  mark(doc)
  -- footnotes are numbered in the order of the text, written or not
  if info.options.f then
    local function number(node)
      Ox.walk(node, function(element)
        if element.type == 'footnote_reference' then
          local entry, first = info.footnote(element)
          element._footnote = entry
          if first then
            for _, part in ipairs(entry.inline or entry.definition or {}) do
              number(part)
            end
          end
        end
      end)
      for _, child in ipairs(node.type == 'headline' and node.children or node.type == 'document' and node.children or {}) do
        number(child)
      end
    end
    number(doc)
  end
  local section = section_text(doc, info, TEXT_WIDTH, 0)
  local first = ''
  if section then
    local links = describe_links(doc, info, TEXT_WIDTH)
    first = spaced(nonblank(links) and (normalize(section) .. '\n\n' .. links) or section)
  end
  local contents = normalize(first .. headlines(doc, info))
  return normalize(contents .. footnotes(info))
end

local function title_block(info)
  local options = info.options
  local ctx = { notes = false }
  local title = options.title and vim.trim(objects(info.title, info, ctx):gsub(HARD, '\n')) or ''
  local subtitle = options.title and info.keywords.SUBTITLE and objects(Parse.inline(info.keywords.SUBTITLE), info, ctx) or ''
  local author = options.author and info.author and objects(Parse.inline(info.author), info, ctx) or nil
  local email = options.email and info.keywords.EMAIL or nil
  local date = options.date and info.date and objects(Parse.inline(info.date), info, ctx) or nil
  if title == '' then
    if nonblank(date) and nonblank(author) then
      return author .. (' '):rep(TEXT_WIDTH - width_of(date) - width_of(author)) .. date .. (nonblank(email) and ('\n' .. email) or '') .. '\n\n\n'
    elseif nonblank(date) and nonblank(email) then
      return email .. (' '):rep(TEXT_WIDTH - width_of(date) - width_of(email)) .. date .. '\n\n\n'
    elseif nonblank(date) then
      return justify_lines(date, TEXT_WIDTH, 'right') .. '\n\n\n'
    elseif nonblank(author) and nonblank(email) then
      return author .. '\n' .. email .. '\n\n\n'
    elseif nonblank(author) then
      return author .. '\n\n\n'
    elseif nonblank(email) then
      return email .. '\n\n\n'
    end
    return ''
  end
  local widest = 0
  for _, line in ipairs(vim.split(title .. '\n' .. subtitle, '\n', { plain = true })) do
    widest = math.max(widest, width_of(line))
  end
  local title_width = math.min(widest, math.floor(2 * TEXT_WIDTH / 3))
  local line = (utf8(info) and '━' or '_'):rep(math.min(math.max(title_width, width_of(author or ''), width_of(email or '')) + 2, TEXT_WIDTH))
  local people = ''
  if nonblank(author) and nonblank(email) then
    people = '\n\n' .. author .. '\n' .. email
  elseif nonblank(author) then
    people = '\n\n' .. author
  elseif nonblank(email) then
    people = '\n\n' .. email
  end
  return justify_lines(
    line
      .. (utf8(info) and '\n' or '\n\n')
      .. vim.fn.toupper(fill(title, title_width, info))
      .. (nonblank(subtitle) and ('\n' .. fill(subtitle, title_width, info)) or '')
      .. people
      .. '\n'
      .. line
      .. (nonblank(date) and ('\n\n\n' .. date) or '')
      .. '\n\n\n',
    TEXT_WIDTH,
    'center'
  )
end

---The characters the export may use: 'ascii', 'latin1' or 'utf-8'
---(Emacs: org-ascii-charset).
---@param wanted? string
---@return string
function M.charset(wanted)
  local value = wanted
  if not value then
    local ok, config = pcall(require, 'orgmode.config')
    value = ok and config.org_ascii_charset or nil
  end
  value = tostring(value or 'ascii'):lower()
  if value == 'utf8' or value == 'utf-8' then
    return 'utf-8'
  end
  return (value == 'latin1' or value == 'latin-1') and 'latin1' or 'ascii'
end

---@param lines string[]
---@param opts? table see Ox.prepare; `charset` is 'ascii', 'latin1' or 'utf-8'
---@return string text, table info
function M.export(lines, opts)
  opts = vim.tbl_extend('force', { backend = 'ascii' }, opts or {})
  local doc, info = Ox.prepare(lines, opts)
  info.charset = M.charset(opts.charset or info.bound['org-ascii-charset'])
  local body = M.body(doc, info)
  if opts.body_only then
    return body, info
  end
  local head = title_block(info)
  if info.options.toc then
    head = head .. toc(info, type(info.options.toc) == 'number' and info.options.toc or nil, TEXT_WIDTH) .. '\n\n\n'
  end
  return head .. body, info
end

return M
