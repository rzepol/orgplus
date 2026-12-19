-- A common traversal for backends which render sections in source order.
-- Backends receive escaped text and rendered children, except for code blocks.
local Ox = require('orgmode.export.ox')
local Parse = require('orgmode.export.parse')
local M = {}

function M.export(format, lines, opts)
  opts = vim.tbl_extend('force', opts or {}, { backend = format.name })
  local doc, info = Ox.prepare(lines, opts)
  local options, escape = info.options, format.escape
  local elements
  local function inline(nodes)
    local out = {}
    for _, node in ipairs(nodes or {}) do
      local kind = node.type
      local value = node.children and inline(node.children) or escape(Ox.quotes(Parse.plain({ node }), info, 'utf8'))
      if kind == 'export_snippet' then
        value = node.backend == format.name and node.value or ''
      elseif kind == 'link' then
        value = format.link(node, value, info)
      elseif kind == 'target' then
        value = format.target and format.target(node, info) or ''
      elseif kind == 'line_break' then
        value = format.break_line
      elseif kind == 'footnote_reference' then
        value = ''
        if options.f then
          local note, first = info.footnote(node)
          if first then
            note.body = note.inline and inline(note.inline) or elements(note.definition)
          end
          value = format.note(note, first)
        end
      elseif (kind == 'timestamp' and not options['<']) or (kind == 'statistics_cookie' and not options.stat) then
        value = ''
      elseif options['*'] and format.markup[kind] then
        local pair = format.markup[kind]
        value = pair[1] .. value .. (pair[2] or pair[1])
      end
      table.insert(out, value)
    end
    return table.concat(out)
  end

  local function element(node, in_item)
    local kind = node.type
    if kind == 'paragraph' or kind == 'verse_block' then
      return format.paragraph(inline(node.children), in_item)
    elseif kind == 'src_block' or kind == 'example_block' or (kind == 'fixed_width' and options[':']) then
      return format.code(table.concat(node.value, '\n'), node)
    elseif kind == 'plain_list' then
      local items = {}
      for i, item in ipairs(node.items) do
        local label = item.tag and inline(item.tag)
        local box = ({ on = '[X] ', off = '[ ] ', trans = '[-] ' })[item.checkbox] or ''
        table.insert(items, format.item(label, box, elements(item.children, true), item, i, node.kind))
      end
      return format.list(items, node.kind)
    elseif kind == 'table' and options['|'] then
      return format.table(node, inline)
    elseif kind == 'export_block' and node.backend == format.name then
      return table.concat(node.value, '\n')
    elseif kind == 'keyword' then
      if node.key == format.name then
        return node.value
      end
      if format.keyword then
        return format.keyword(node, info)
      end
    elseif (kind == 'planning' and options.p) or (kind == 'clock' and options.c) then
      return format.paragraph(escape(node.value))
    elseif kind == 'drawer' and not Ox.with_drawer(info, node.name) then
      return nil
    elseif node.children then
      local body = elements(node.children)
      return format.block and format.block(body, node) or body
    end
  end

  elements = function(nodes, in_item)
    local out = {}
    for _, node in ipairs(nodes or {}) do
      local rendered = element(node, in_item)
      if rendered and rendered ~= '' then
        if node.caption then
          table.insert(out, format.paragraph(inline(node.caption)))
        end
        table.insert(out, rendered)
      end
    end
    return table.concat(out, format.separator or '\n')
  end

  local out = {}
  local function section(node)
    if node.type == 'headline' then
      local title = (options.todo and node.todo and escape(node.todo) .. ' ' or '')
        .. (options.pri and node.priority and '[#' .. escape(node.priority) .. '] ' or '')
        .. inline(node.title)
      if options.tags and #node.tags > 0 then
        title = title .. ' :' .. escape(table.concat(node.tags, ':')) .. ':'
      end
      table.insert(out, format.heading(node, title, info))
    end
    local contents = elements(node.section)
    if contents ~= '' then
      table.insert(out, contents)
    end
    for _, child in ipairs(node.children) do
      section(child)
    end
  end
  section(doc)
  local title = options.title and inline(info.title) or ''
  return format.document(table.concat(out, format.separator or '\n'), title, info, opts), info
end
return M
