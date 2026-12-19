-- Link abbreviations (Emacs: `#+LINK:` lines and org-link-abbrev-alist).
--
--   #+LINK: gh https://github.com/
--   #+LINK: wp https://en.wikipedia.org/wiki/%s
--
-- `[[gh:neovim/neovim]]` then stands for https://github.com/neovim/neovim.
-- `%s` in the replacement is where the rest of the link goes, `%h` the same
-- with the characters a URL cannot hold encoded; without either it is added
-- at the end.
local M = {}

---@param text string
---@return string
function M.url_encode(text)
  return (text:gsub('[^%w%-%._~]', function(char)
    return ('%%%02X'):format(char:byte())
  end))
end

---The abbreviations of `#+LINK:` lines, the last line for a word winning (as in Emacs).
---@param lines string[]
---@return table<string, string>
function M.from_lines(lines)
  local result = {}
  for _, line in ipairs(lines) do
    local key, replacement = line:match('^%s*#%+[Ll][Ii][Nn][Kk]:%s+(%S+)%s+(.-)%s*$')
    if key and replacement ~= '' then
      result[key] = replacement
    end
  end
  return result
end

---@param link string
---@param abbrevs table<string, string>
---@return string link, boolean expanded
function M.expand(link, abbrevs)
  local key, rest = link:match('^([^:]*)::?(.*)$')
  if not key then
    key, rest = link, nil
  end
  local replacement = abbrevs[key]
  if not replacement or type(replacement) ~= 'string' then
    return link, false
  end
  rest = rest or ''
  local name = replacement:match('%%%(([%w_%-]+)%)')
  if name then
    local fn = require('orgmode.config').org_link_abbrev_functions[name]
    if type(fn) ~= 'function' then
      return link, false
    end
    local ok, text = pcall(fn, rest)
    if not ok or type(text) ~= 'string' then
      return link, false
    end
    return (replacement:gsub('%%%(' .. vim.pesc(name) .. '%)', function()
      return text
    end)), true
  end
  if replacement:find('%%s') then
    return (replacement:gsub('%%s', (rest:gsub('%%', '%%%%')))), true
  end
  if replacement:find('%%h') then
    return (replacement:gsub('%%h', (M.url_encode(rest):gsub('%%', '%%%%')))), true
  end
  return replacement .. rest, true
end

-- Completion can ask on every keystroke. Scan only once for the current
-- buffer revision and merge configured names into a fresh result.
local cached

---The abbreviations in force in a buffer: its `#+LINK:` lines, then
---`org_link_abbrev_alist` of the configuration.
---@param bufnr? integer
---@return table<string, string>
function M.for_buffer(bufnr)
  local result = {}
  bufnr = (not bufnr or bufnr == 0) and vim.api.nvim_get_current_buf() or bufnr
  if vim.api.nvim_buf_is_loaded(bufnr) then
    local tick = vim.api.nvim_buf_get_changedtick(bufnr)
    if not cached or cached.buf ~= bufnr or cached.tick ~= tick then
      cached = { buf = bufnr, tick = tick, words = M.from_lines(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) }
    end
    result = vim.tbl_extend('force', result, cached.words)
  end
  for key, replacement in pairs(require('orgmode.config').org_link_abbrev_alist or {}) do
    if result[key] == nil then
      result[key] = replacement
    end
  end
  return result
end

return M
