-- Evaluate a fixed list of original elements, in reading order. Only after
-- evaluation do we splice results into the private export copy. In particular,
-- :results raw cannot add a new block to the execution list.
local Core = require('orgmode.babel.core')
local Exec = require('orgmode.babel.exec')
local Parse = require('orgmode.export.parse')
local M = {}

local function candidates(doc, subtree)
  local blocks, prose = {}, {}
  local function visit(node, selected)
    selected = selected or node.first_row == subtree
    if selected then
      for _, element in ipairs(node.section) do
        if not element.results then
          if element.type == 'src_block' or (element.type == 'keyword' and element.key == 'call') then
            blocks[element.first_row] = true
          elseif element.type == 'paragraph' and element.first_row then
            for row = element.first_row, element.last_row do
              prose[row] = true
            end
          end
        end
      end
    end
    for _, child in ipairs(node.children) do
      visit(child, selected)
    end
  end
  visit(doc, not subtree)
  return blocks, prose
end

local function wants_result(ctx, block)
  local exports = Exec.params(ctx, block).values[':exports']
  return exports == 'both' or exports == 'results'
end

function M.run(ctx, doc, opts, inline)
  local lines = ctx.lines
  local visible, prose = candidates(doc, opts.subtree)
  local blocks, edits = {}, {}
  for _, block in ipairs(Core.blocks(lines)) do
    if not block.is_result and visible[block.begin] then
      blocks[block.begin] = block
    end
  end
  ctx.exporting = true
  ctx.strict = true
  ctx.allowed = function(source, block)
    if source == lines then
      return block.inline or blocks[block.begin] ~= nil
    end
    -- Only explicitly configured Library of Babel files may supply code.
    for _, library in ipairs(ctx.library) do
      if library == source then
        return true
      end
    end
    return false
  end
  local out = vim.list_slice(lines)
  for row, line in ipairs(lines) do
    local block = blocks[row]
    if block and wants_result(ctx, block) then
      local _, outcome = Exec.evaluate(ctx, block)
      if not outcome.skipped and not outcome.cached and not Exec.is_silent(outcome) then
        table.insert(edits, { block = block, outcome = outcome, row = Core.find_result(lines, block) or block.finish })
      end
    elseif prose[row] and (line:find('src_', 1, true) or line:find('call_', 1, true)) then
      -- Consult the inline parser so examples in code spans and links
      -- remain literal. Multiple evaluations on a line run left to right.
      local shift = 0
      for _, node in ipairs(Parse.inline(line, { source = line })) do
        if node.column then
          local updated = inline(ctx, row, node.column, out[row], shift)
          if updated then
            out[row] = updated
            shift = #updated - #line
          end
        end
      end
    end
  end
  table.sort(edits, function(a, b)
    return a.row > b.row
  end)
  for _, edit in ipairs(edits) do
    local result = edit.outcome
    out = Core.put_result(out, edit.block, Exec.result_lines(result), result.params, result.hash)
  end
  return out
end

return M
