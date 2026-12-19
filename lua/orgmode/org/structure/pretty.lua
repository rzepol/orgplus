-- Entities and sub/superscripts shown as characters (Emacs:
-- org-pretty-entities, C-c C-x \), and horizontal rules drawn as a line.
-- Display only: the file keeps what is written.
--
--   \alpha, \to{}     the UTF-8 character of the entity
--   x^2, a_{ij}       Unicode superscript and subscript characters, when
--                     every character has one; without braces only a
--                     number or a single letter
--   -----             a line across the window
local config = require('orgmode.config')

local M = {}

local ns = vim.api.nvim_create_namespace('orgplus_pretty')

local sup = {
  ['0'] = '⁰', ['1'] = '¹', ['2'] = '²', ['3'] = '³', ['4'] = '⁴', ['5'] = '⁵', ['6'] = '⁶', ['7'] = '⁷',
  ['8'] = '⁸', ['9'] = '⁹', ['+'] = '⁺', ['-'] = '⁻', ['='] = '⁼', ['('] = '⁽', [')'] = '⁾',
  a = 'ᵃ', b = 'ᵇ', c = 'ᶜ', d = 'ᵈ', e = 'ᵉ', f = 'ᶠ', g = 'ᵍ', h = 'ʰ', i = 'ⁱ', j = 'ʲ', k = 'ᵏ',
  l = 'ˡ', m = 'ᵐ', n = 'ⁿ', o = 'ᵒ', p = 'ᵖ', r = 'ʳ', s = 'ˢ', t = 'ᵗ', u = 'ᵘ', v = 'ᵛ', w = 'ʷ',
  x = 'ˣ', y = 'ʸ', z = 'ᶻ',
}
local sub = {
  ['0'] = '₀', ['1'] = '₁', ['2'] = '₂', ['3'] = '₃', ['4'] = '₄', ['5'] = '₅', ['6'] = '₆', ['7'] = '₇',
  ['8'] = '₈', ['9'] = '₉', ['+'] = '₊', ['-'] = '₋', ['='] = '₌', ['('] = '₍', [')'] = '₎',
  a = 'ₐ', e = 'ₑ', h = 'ₕ', i = 'ᵢ', j = 'ⱼ', k = 'ₖ', l = 'ₗ', m = 'ₘ', n = 'ₙ', o = 'ₒ', p = 'ₚ',
  r = 'ᵣ', s = 'ₛ', t = 'ₜ', u = 'ᵤ', v = 'ᵥ', x = 'ₓ',
}

--- TEXT in the characters of MAP, or nil when one of them has none.
local function script(text, map)
  local out = {}
  for ch in text:gmatch('.') do
    local to = map[ch]
    if not to then
      return nil
    end
    table.insert(out, to)
  end
  return #out > 0 and table.concat(out) or nil
end

--- Byte ranges of LINE that are code or verbatim: nothing is shown there.
local function literal_ranges(line)
  local ranges = {}
  local init = 1
  while true do
    local s, e = line:find('[=~][^%s=~][^=~]-[=~]', init)
    if not s then
      s, e = line:find('[=~][^%s=~][=~]', init)
    end
    if not s then
      break
    end
    table.insert(ranges, { s, e })
    init = e + 1
  end
  return ranges
end

local function inside(ranges, s, e)
  for _, r in ipairs(ranges) do
    if s <= r[2] and e >= r[1] then
      return true
    end
  end
  return false
end

---What is shown in place of parts of LINE.
---@param line string
---@param opts? { entities?: boolean, scripts?: boolean | '{}' }
---@return { from: integer, to: integer, text: string, kind: string }[] 0-based columns, `to` exclusive
function M.spans(line, opts)
  opts = opts or {}
  local entities = require('orgmode.export.entities')
  local out = {}
  local literal = literal_ranges(line)
  if opts.entities ~= false then
    local init = 1
    while true do
      local s, e, name = line:find('\\(%a+%d*)', init)
      if not s then
        break
      end
      init = e + 1
      local entity = entities[name]
      local after = line:sub(e + 1, e + 1)
      if entity and entity.utf8 and not after:match('%a') and not inside(literal, s, e) then
        local stop = e
        if line:sub(e + 1, e + 2) == '{}' then
          stop = e + 2
          init = stop + 1
        end
        table.insert(out, { from = s - 1, to = stop, text = entity.utf8, kind = 'entity' })
      end
    end
  end
  local scripts = opts.scripts
  if scripts == nil then
    scripts = true
  end
  if scripts then
    local init = 2
    while true do
      local s, _, op = line:find('([%^_])', init)
      if not s then
        break
      end
      init = s + 1
      local before = line:sub(s - 1, s - 1)
      -- as Emacs: directly after something that is not blank
      if before ~= '' and not before:match('[%s%^_]') then
        local body, stop
        local braced = line:match('^{([^{}]*)}', s + 1)
        if braced then
          body, stop = braced, s + #braced + 2
        elseif scripts ~= '{}' then
          -- Without braces only a number or a single letter: a word such
          -- as file_name would otherwise change its look (Emacs lowers it).
          local plain = line:match('^[+-]?%d+', s + 1)
          if not plain then
            local letter = line:match('^%a', s + 1)
            if letter and not line:sub(s + 2, s + 2):match('[%w_]') then
              plain = letter
            end
          end
          if plain then
            body, stop = plain, s + #plain
          end
        end
        local text = body and script(body, op == '^' and sup or sub)
        if text and not inside(literal, s, stop) then
          table.insert(out, { from = s - 1, to = stop, text = text, kind = op == '^' and 'superscript' or 'subscript' })
          init = stop + 1
        end
      end
    end
  end
  table.sort(out, function(a, b)
    return a.from < b.from
  end)
  -- nothing overlaps: an entity inside a script is left to the script
  local kept, last = {}, -1
  for _, span in ipairs(out) do
    if span.from >= last then
      table.insert(kept, span)
      last = span.to
    end
  end
  return kept
end

---@param line string
---@return boolean a horizontal rule: five or more dashes and nothing else
function M.is_rule(line)
  return line:match('^%s*%-%-%-%-%-+%s*$') ~= nil
end

---Lines of LINES (1-based) that are inside a block whose text is literal.
---@param lines string[]
---@return table<integer, boolean>
function M.literal_lines(lines)
  local out = {}
  local closing
  for i, line in ipairs(lines) do
    local low = line:lower()
    if closing then
      out[i] = true
      if low:match('^%s*#%+end_' .. closing) then
        closing = nil
      end
    else
      local name = low:match('^%s*#%+begin_(%a+)')
      if name == 'src' or name == 'example' or name == 'export' then
        closing = name
        out[i] = true
      elseif low:match('^%s*#%+') or low:match('^%s*:%s') or low:match('^%s*:$') then
        out[i] = true
      end
    end
  end
  return out
end

local function options()
  return {
    entities = true,
    scripts = config.org_pretty_entities_include_sub_superscripts ~= false and (config.org_use_sub_superscripts == nil and true or config.org_use_sub_superscripts),
  }
end

local attached = {}
local pending = {}

function M.render(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    attached[buf] = nil
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  if not attached[buf] then
    return
  end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local literal = M.literal_lines(lines)
  local opts = options()
  for lnum, line in ipairs(lines) do
    if not literal[lnum] then
      if M.is_rule(line) then
        vim.api.nvim_buf_set_extmark(buf, ns, lnum - 1, 0, {
          virt_text = { { ('─'):rep(300), '@org.rule' } },
          virt_text_pos = 'overlay',
        })
      elseif line:find('[\\%^_]') then
        for _, span in ipairs(M.spans(line, opts)) do
          vim.api.nvim_buf_set_extmark(buf, ns, lnum - 1, span.from, { end_col = span.to, conceal = '' })
          vim.api.nvim_buf_set_extmark(buf, ns, lnum - 1, span.from, {
            virt_text = { { span.text, '@org.entity' } },
            virt_text_pos = 'inline',
            hl_mode = 'combine',
          })
        end
      end
    end
  end
end

local function schedule(buf)
  if pending[buf] then
    return
  end
  pending[buf] = true
  vim.schedule(function()
    pending[buf] = nil
    M.render(buf)
  end)
end

function M.is_enabled(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  return attached[buf] == true
end

function M.enable(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  require('orgmode.org.structure.conceal_win').acquire(buf, 'pretty')
  if attached[buf] then
    return
  end
  attached[buf] = true
  vim.api.nvim_buf_attach(buf, false, {
    on_lines = function()
      if not attached[buf] then
        return true
      end
      schedule(buf)
    end,
    on_reload = function()
      schedule(buf)
    end,
    on_detach = function()
      attached[buf] = nil
    end,
  })
  M.render(buf)
end

function M.disable(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  attached[buf] = nil
  require('orgmode.org.structure.conceal_win').release(buf, 'pretty')
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  end
end

function M.toggle(buf)
  if M.is_enabled(buf) then
    M.disable(buf)
    vim.api.nvim_echo({ { 'Entities are displayed as plain text' } }, false, {})
  else
    M.enable(buf)
    vim.api.nvim_echo({ { 'Entities are now displayed as UTF8 characters' } }, false, {})
  end
end

--- What is shown in BUF, as a list of { line, from, text }; for tests.
function M.shown(buf)
  local out = {}
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf or 0, ns, 0, -1, { details = true })) do
    if mark[4].virt_text then
      table.insert(out, { line = mark[2] + 1, from = mark[3], text = mark[4].virt_text[1][1], pos = mark[4].virt_text_pos })
    end
  end
  return out
end

return M
