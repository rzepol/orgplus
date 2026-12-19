-- Compare the overlapping parts of the parsers on the same documents.
-- Row numbers are one-based. Export represents nesting with child nodes,
-- Tree-sitter includes trailing blank lines, and crypt leaves them outside.
local H = require('helpers')
local File = require('orgmode.files.file')
local Outline = require('orgmode.files.outline')
local Parse = require('orgmode.export.parse')
local Babel = require('orgmode.babel.core')
local Crypt = require('orgmode.org.crypt')
local Fetch = require('orgmode.gcal.fetch')

local function document(name)
  local file = File.load(H.fixtures .. '/' .. name .. '.org'):wait()
  local nodes = {}
  local function visit(parent)
    for _, child in ipairs(parent.children) do
      table.insert(nodes, child)
      visit(child)
    end
  end
  visit(Parse.document(file.lines))
  return file, nodes
end

for name, rows in pairs({
  parser_outline = { 3, 14, 22, 25 },
  parser_blocks = { 2, 17, 23 },
}) do
  describe('parser agreement on ' .. name, function()
    it('finds the same headings, levels, titles, TODO keywords, priorities and tags', function()
      local file, nodes = document(name)
      local headlines = file:get_headlines()
      local found = {}
      for row, line in ipairs(file.lines) do
        if Outline.level(line) then
          table.insert(found, row)
        end
      end
      H.eq(rows, found)
      H.eq(#rows, #nodes)
      H.eq(#rows, #headlines)
      local keywords = { NEXT = true, TODO = true, DONE = true }
      for i, row in ipairs(rows) do
        local line, h, node = file.lines[row], headlines[i], nodes[i]
        local title, todo, priority, tags = Outline.parts(line, keywords)
        local expected = {
          title = title,
          level = Outline.level(line),
          todo = todo,
          priority = priority or '',
          tags = vim.split(tags or '', ':', { plain = true, trimempty = true }),
        }
        H.eq(row, h:get_range().start_line)
        H.eq(expected, {
          title = h:get_title(),
          level = h:get_level(),
          todo = h:get_todo(),
          priority = h:get_priority(),
          tags = h:get_own_tags(),
        })
        H.eq(expected, {
          title = node.raw_title,
          level = node.level,
          todo = node.todo,
          priority = node.priority or '',
          tags = node.tags,
        })
      end
    end)

    it('agrees on nesting and the last line of each subtree', function()
      local file, nodes = document(name)
      for i, h in ipairs(file:get_headlines()) do
        local range = h:get_range()
        local row = range.start_line
        H.eq(Outline.subtree_end(file.lines, row), range.end_line)
        local last = i
        while nodes[last + 1] and nodes[last + 1].level > nodes[i].level do
          last = last + 1
        end
        H.eq((rows[last + 1] or #file.lines + 1) - 1, range.end_line)
        local parent = h:get_parent_headline()
        H.eq(parent and parent:get_title() or nil, nodes[i].parent.raw_title)
        local entry = Crypt.entry(file.lines, row)
        H.eq(row, entry.heading)
        H.eq(h:get_level(), entry.level)
        H.eq(Outline.subtree_text_end(file.lines, row), entry.to - 1)
      end
    end)

    it('reads only the properties of the entry itself when indexing calendar IDs', function()
      local file, nodes = document(name)
      local ids = {}
      for i, h in ipairs(file:get_headlines()) do
        local row = h:get_range().start_line
        local properties = {}
        for key, value in pairs(h:get_own_properties()) do
          properties[key:upper()] = value
        end
        H.eq(properties, nodes[i].properties or {})
        H.eq(properties, (Outline.properties(file.lines, row)))
        local id = properties['ENTRY-ID']
        H.eq(id, (Fetch.get_property(h:get_lines(), 'entry-id')))
        if id then
          ids[id] = row
        end
      end
      H.ok(next(ids))
      H.eq(ids, Fetch.index(file.lines))
    end)
  end)
end

describe('syntax shared by editor and batch operations', function()
  it('preserves planning timestamps and keeps planning and drawers outside encrypted text', function()
    local file, nodes = document('parser_outline')
    for _, i in ipairs({ 1, 3 }) do
      local h = file:get_headlines()[i]
      local row = h:get_range().start_line
      local element = nodes[i].section[1]
      H.eq('planning', element.type)
      H.eq(vim.trim(file.lines[row + 1]), element.value)
      local dates, text = {}, {}
      for kind, values in pairs(h:get_plan_dates()) do
        dates[kind] = values[1]:to_string()
      end
      for kind, timestamp in pairs(Outline.planning(element.value)) do
        text[kind] = timestamp.text
      end
      H.eq(text, dates)
      H.eq(i == 1 and 12 or 24, Crypt.entry(file.lines, row).from)
    end
  end)

  it('recognizes named source blocks and treats embedded Org examples as literal text', function()
    local file, nodes = document('parser_blocks')
    local editor, babel, export = {}, {}, {}
    for _, block in ipairs(file:get_blocks()) do
      if block:is_src_block() then
        table.insert(editor, { block:get_name(), block:get_language() })
      end
    end
    for _, block in ipairs(Babel.blocks(file.lines)) do
      table.insert(babel, { block.name, block.lang, block.body })
    end
    for _, node in ipairs(nodes) do
      for _, block in ipairs(node.section) do
        if block.type == 'src_block' then
          table.insert(export, { block.name, block.lang, block.value })
        end
      end
    end
    H.eq({ { 'literal', 'org' }, { 'greeting', 'lua' } }, editor)
    H.eq({
      { 'literal', 'org', { '* Escaped heading', '#+end_src', ':entry-id: code/team@example.org' } },
      { 'greeting', 'lua', { 'print("hello")' } },
    }, babel)
    H.eq(babel, export)
  end)

  it('never schedules removal of an event for an ID quoted in its description', function()
    local file = document('parser_blocks')
    local ops = Fetch.plan({ calendar = file.lines }, {
      { id = 'team@example.org', file = 'calendar', events = { { id = 'description', status = 'cancelled' } } },
    })
    H.eq({}, ops)
  end)
end)
