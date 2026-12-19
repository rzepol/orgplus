-- Normalize CSL JSON records for completion, following and basic citations.
local M = {}

local function names(items)
  if type(items) ~= 'table' then
    return nil
  end
  local out = {}
  for _, name in ipairs(items) do
    local full = name.literal or vim.trim((name.given or '') .. ' ' .. (name.family or ''))
    table.insert(out, full)
  end
  return table.concat(out, ' and ')
end

function M.read(path)
  if vim.fn.filereadable(path) ~= 1 then
    return nil
  end
  local text = table.concat(vim.fn.readfile(path), '\n')
  local records = vim.json.decode(text, { luanil = { object = true, array = true } })
  if type(records) ~= 'table' or not vim.islist(records) then
    error('Expected a CSL JSON array in ' .. path, 0)
  end
  local entries, keys, start, line = {}, {}, 1, 1
  for _, record in ipairs(records) do
    if type(record) ~= 'table' or not record.id then
      error('Missing CSL item id in ' .. path, 0)
    end
    local id = tostring(record.id)
    local at = text:find('"id"%s*:%s*' .. vim.pesc(vim.json.encode(record.id)), start)
    if at then
      local _, count = text:sub(start, at - 1):gsub('\n', '')
      line, start = line + count, at + 1
    end
    if not entries[id] then
      local issued = record.issued or {}
      local year = vim.tbl_get(issued, 'date-parts', 1, 1) or (issued.literal or issued.raw or ''):match('%d%d%d%d')
      entries[id] = {
        id = id,
        file = path,
        line = line,
        type = record.type,
        title = record.title,
        year = year and tostring(year),
        author = names(record.author),
        editor = names(record.editor),
        publisher = record.publisher,
        journal = record['container-title'],
        doi = record.DOI,
        url = record.URL,
      }
      table.insert(keys, id)
    end
  end
  return entries, keys
end
return M
