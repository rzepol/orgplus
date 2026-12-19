-- Window settings for displays that put other text in place of what is
-- written (custom timestamps, pretty entities). The written form has to be
-- concealed, also on the cursor line; the settings are put back when the
-- last such display of a window is switched off.
local M = {}

local saved = {} -- winid -> { conceallevel, concealcursor }
local users = {} -- bufnr -> { key = true }

local function apply(buf)
  local on = users[buf] and next(users[buf]) ~= nil
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if on then
      if not saved[win] then
        saved[win] = { vim.wo[win].conceallevel, vim.wo[win].concealcursor }
      end
      if vim.wo[win].conceallevel == 0 or (users[buf].bodies and vim.wo[win].conceallevel < 2) then
        vim.wo[win].conceallevel = 2
      end
      vim.wo[win].concealcursor = 'nc'
    elseif saved[win] then
      vim.wo[win].conceallevel = saved[win][1]
      vim.wo[win].concealcursor = saved[win][2]
      saved[win] = nil
    end
  end
end

function M.acquire(buf, key)
  users[buf] = users[buf] or {}
  users[buf][key] = true
  apply(buf)
end

function M.release(buf, key)
  if users[buf] then
    users[buf][key] = nil
  end
  apply(buf)
end

return M
