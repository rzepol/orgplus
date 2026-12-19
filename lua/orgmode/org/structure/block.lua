-- Block templates: `#+begin_src` ... `#+end_src` and the like, inserted
-- empty or put around the selected lines (Emacs: C-c C-,
-- org-insert-structure-template).
local M = {}

--- The keys of the prompt and the block each stands for, as in Emacs.
M.templates = {
  { 's', 'src' },
  { 'e', 'example' },
  { 'q', 'quote' },
  { 'v', 'verse' },
  { 'c', 'center' },
  { 'C', 'comment' },
  { 'E', 'export' },
  { 'h', 'export html' },
  { 'l', 'export latex' },
  { 'a', 'export ascii' },
}

---@param key string
---@return string | nil
function M.kind_of(key)
  for _, template in ipairs(M.templates) do
    if template[1] == key then
      return template[2]
    end
  end
  return nil
end

--- A block of KIND around LINES, indented as INDENT. With no lines the
--- block holds one empty line to write in.
---@param kind string `src`, `quote`, `export html`, ...
---@param lines string[]
---@param indent string
---@return string[]
function M.wrap(kind, lines, indent)
  local name = kind:match('^(%S+)')
  -- `src` and `export` are followed by a language or a format, typed next
  local head = '#+begin_' .. kind .. ((kind == 'src' or kind == 'export') and ' ' or '')
  local out = { indent .. head }
  if #lines == 0 then
    table.insert(out, indent)
  end
  vim.list_extend(out, lines)
  table.insert(out, indent .. '#+end_' .. name)
  return out
end

M._read_key = function(prompt)
  vim.api.nvim_echo({ { prompt } }, false, {})
  local ok, key = pcall(vim.fn.getcharstr)
  vim.api.nvim_echo({ { '' } }, false, {})
  vim.cmd('redraw')
  return ok and key or nil
end

--- Insert a block at the cursor, or around the selected lines. KIND is
--- asked for by key when nil.
---@param kind? string
function M.insert(kind)
  local mode = vim.fn.mode()
  local first, last
  if mode == 'v' or mode == 'V' or mode == '\22' then
    first, last = vim.fn.line('v'), vim.fn.line('.')
    if first > last then
      first, last = last, first
    end
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
  end
  if not kind then
    -- short enough for one line of an 80 column window
    local key = M._read_key('Block: [s]rc [e]xample [q]uote [v]erse [c]enter [C]omment [E]xport [h]tml [l]atex [a]scii: ')
    kind = key and M.kind_of(key)
    if not kind then
      return
    end
  end
  local lnum = vim.fn.line('.')
  local needs_word = kind == 'src' or kind == 'export'
  if first then
    local lines = vim.api.nvim_buf_get_lines(0, first - 1, last, false)
    local indent = (lines[1] or ''):match('^%s*')
    vim.api.nvim_buf_set_lines(0, first - 1, last, false, M.wrap(kind, lines, indent))
    vim.api.nvim_win_set_cursor(0, { first, 0 })
    if needs_word then
      vim.cmd('startinsert!')
    end
    return
  end
  local current = vim.api.nvim_get_current_line()
  local indent = current:match('^%s*')
  local block = M.wrap(kind, {}, indent)
  if current:find('%S') then
    -- above the line, as in Emacs
    vim.api.nvim_buf_set_lines(0, lnum - 1, lnum - 1, false, block)
  else
    vim.api.nvim_buf_set_lines(0, lnum - 1, lnum, false, block)
  end
  -- to the language or format first, else into the block
  vim.api.nvim_win_set_cursor(0, { needs_word and lnum or lnum + 1, 0 })
  vim.cmd('startinsert!')
end

return M
