-- Standalone @multitable fragments for org-table-export.
local Parse = require('orgmode.export.parse')
local Ox = require('orgmode.export.ox')
local M = {}

local function escape(text)
  return (text:gsub('[@{}]', '@%0'):gsub(',', '@comma{}'))
end

local markup = { bold = 'strong', italic = 'emph', code = 'code', verbatim = 'samp' }
local function inline(objects)
  local out = {}
  for _, node in ipairs(objects or {}) do
    local content = node.children and inline(node.children) or escape(Parse.plain({ node }))
    if markup[node.type] then
      content = '@' .. markup[node.type] .. '{' .. content .. '}'
    elseif node.type == 'link' and node.raw:match('^https?://') then
      content = '@uref{' .. escape(node.raw) .. (node.children and ',' .. content or '') .. '}'
    end
    table.insert(out, content)
  end
  return table.concat(out)
end

function M.export(lines)
  local node = Parse.document(lines).section[1]
  if not node then
    return {}
  end
  return M.render(node)
end

function M.render(node)
  local layout = Ox.table_layout(node)
  local widths, header, count = {}, nil, 0
  for _, row in ipairs(layout.rows) do
    if row.rule then
      if count > 0 then
        header = header or count
      end
    else
      count = count + 1
      for c, text in ipairs(row.cells) do
        widths[c] = math.max(widths[c] or 0, vim.fn.strdisplaywidth(text))
      end
    end
  end
  local spec = vim.tbl_map(function(w)
    return '{' .. ('a'):rep(w) .. '}'
  end, widths)
  local out = { '@multitable ' .. table.concat(spec, ' ') }
  local index = 0
  for _, row in ipairs(layout.rows) do
    if not row.rule then
      index = index + 1
      local head = header and header < count and index <= header
      for c = 1, layout.columns do
        local prefix = c > 1 and '@tab ' or head and '@headitem ' or '@item '
        table.insert(out, prefix .. inline(row.objects[c]))
      end
    end
  end
  table.insert(out, '@end multitable')
  return out
end

return M
