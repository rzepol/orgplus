-- Formulas shown as pictures below their lines (Emacs: org-latex-preview,
-- C-c C-x C-l).
--
-- The formulas of a line are typeset by Typst into one PNG, which is drawn
-- through the inline image display. What stands between `$...$` is Typst
-- math or LaTeX math, as for the Typst export (`org_typst_math`,
-- `#+TYPST_MATH:`); LaTeX math and `\begin{...}` environments are rendered
-- by the Typst package mitex, so no LaTeX is needed. Display only.
local config = require('orgmode.config')
local images = require('orgmode.org.structure.images')

local M = {}

--- Pixels per inch the pictures are made with; 144 gives text the height
--- of a cell of 20 pixels.
M.ppi = 288

---@class OrgPreviewPart
---@field text string the math, without its delimiters
---@field display boolean
---@field latex? boolean always LaTeX (an environment)

---The formulas of LINES, by the line each ends on.
---@param lines string[]
---@return { line: integer, parts: OrgPreviewPart[] }[]
function M.fragments(lines)
  local literal = require('orgmode.org.structure.pretty').literal_lines(lines)
  local by_line, order = {}, {}
  local function add(line, part)
    if not by_line[line] then
      by_line[line] = { line = line, parts = {} }
      table.insert(order, by_line[line])
    end
    table.insert(by_line[line].parts, part)
  end
  local i = 1
  while i <= #lines do
    local line = lines[i]
    if literal[i] or line:match('^%s*#') or line:match('^%s*:') then
      i = i + 1
    else
      -- an environment: \begin{name} ... \end{name} on lines of their own
      local name = line:match('^%s*\\begin{([%a%*]+)}')
      local last
      if name then
        for j = i, math.min(#lines, i + 200) do
          if lines[j]:find('\\end{' .. name .. '}', 1, true) then
            last = j
            break
          end
        end
      end
      if last then
        add(last, { text = table.concat(vim.list_slice(lines, i, last), '\n'), display = true, latex = true })
        i = last + 1
      else
        -- displayed math that runs over lines
        local opener = line:match('^%s*(%$%$)') or line:match('^%s*(\\%[)')
        local closer = opener == '$$' and '$$' or '\\]'
        local from = opener and select(2, line:find(opener, 1, true))
        if opener and not line:find(closer, from + 1, true) then
          for j = i + 1, math.min(#lines, i + 200) do
            if lines[j]:find(closer, 1, true) then
              last = j
              break
            elseif lines[j]:match('^%*+%s') then
              break
            end
          end
        end
        if last then
          local text = table.concat(vim.list_slice(lines, i, last), '\n')
          local inner = text:sub(from + 1, text:find(closer, from + 1, true) - 1)
          add(last, { text = vim.trim(inner), display = true })
          i = last + 1
        else
          -- what one line holds
          local pos = 1
          while pos <= #line do
            local s1, e1, a = line:find('%$%$(.-)%$%$', pos)
            local s2, e2, b = line:find('\\%[(.-)\\%]', pos)
            local s3, e3, c = line:find('\\%((.-)\\%)', pos)
            -- $x$: no blank inside the dollars, and no word character after
            local s4, e4, d = line:find('%$([^%s%$][^%$]-)%$', pos)
            while s4 do
              local before = s4 > 1 and line:sub(s4 - 1, s4 - 1) or ''
              local after = line:sub(e4 + 1, e4 + 1)
              if d:match('%s$') or after:match('[%w%$]') or before == '$' or before == '\\' then
                s4, e4, d = line:find('%$([^%s%$][^%$]-)%$', s4 + 1)
              else
                break
              end
            end
            if s4 and #d == 1 and not d:match('[%w]') then
              s4 = nil
            end
            local best, stop, part
            local function take(s, e, text, display)
              if s and text ~= '' and (not best or s < best) then
                best, stop, part = s, e, { text = vim.trim(text), display = display }
              end
            end
            take(s1, e1, a, true)
            take(s2, e2, b, true)
            take(s3, e3, c, false)
            if not (s1 and s4 and s4 == s1) then
              take(s4, e4, d, false)
            end
            if not best then
              break
            end
            add(i, part)
            pos = stop + 1
          end
          i = i + 1
        end
      end
    end
  end
  return order
end

---Which math the buffer is written in: 'typst' or 'latex'.
---@param lines string[]
function M.syntax(lines)
  local wanted
  for index = 1, math.min(#lines, 200) do
    local value = lines[index]:match('^#%+[Tt][Yy][Pp][Ss][Tt]_[Mm][Aa][Tt][Hh]:%s*(%S+)')
    if value then
      wanted = value
      break
    end
  end
  return tostring(wanted or config.org_typst_math or 'typst'):lower() == 'latex' and 'latex' or 'typst'
end

---The colour formulas are drawn in: that of the text.
local function foreground()
  local ok, normal = pcall(vim.api.nvim_get_hl, 0, { name = 'Normal', link = false })
  if ok and normal and normal.fg then
    return ('#%06x'):format(normal.fg)
  end
  return vim.o.background == 'light' and '#000000' or '#ffffff'
end
M.foreground = foreground

local function fence(text)
  local longest = 0
  for run in text:gmatch('`+') do
    longest = math.max(longest, #run)
  end
  local ticks = ('`'):rep(longest < 1 and 1 or math.max(3, longest + 1))
  return #ticks == 1 and (ticks .. text .. ticks) or (ticks .. ' ' .. text .. ' ' .. ticks)
end

---The Typst that draws the formulas of one line.
---@param parts OrgPreviewPart[]
---@param syntax 'typst'|'latex'
---@return string body, boolean uses_mitex
function M.body(parts, syntax)
  local out, mitex = {}, false
  for _, part in ipairs(parts) do
    if part.latex or syntax == 'latex' then
      mitex = true
      table.insert(out, ('#%s(%s)'):format(part.display and 'mitex' or 'mi', fence(part.text)))
    else
      table.insert(out, part.display and ('$ ' .. part.text .. ' $') or ('$' .. part.text .. '$'))
    end
  end
  return table.concat(out, ' #h(1.5em) '), mitex
end

---A whole document: one page for each body.
---@param bodies string[]
---@param opts { mitex: boolean, colour: string }
function M.document(bodies, opts)
  local out = {}
  if opts.mitex then
    table.insert(out, ('#import "@preview/mitex:%s": mi, mitex'):format(config.org_typst_mitex_version or '0.2.7'))
  end
  table.insert(out, '#set page(width: auto, height: auto, margin: 3pt, fill: none)')
  table.insert(out, ('#set text(size: 11pt, fill: rgb("%s"))'):format(opts.colour))
  local header = config.org_preview_typst_header
  if type(header) == 'table' then
    header = table.concat(header, '\n')
  end
  if type(header) == 'string' and header ~= '' then
    table.insert(out, header)
  end
  for index, body in ipairs(bodies) do
    table.insert(out, (index > 1 and '#pagebreak()\n' or '') .. body)
  end
  return table.concat(out, '\n') .. '\n'
end

function M.cache_dir()
  local dir = vim.fn.stdpath('cache') .. '/orgplus/preview'
  vim.fn.mkdir(dir, 'p')
  return dir
end

local function read_bytes(path)
  local handle = io.open(path, 'rb')
  if not handle then
    return nil
  end
  local bytes = handle:read('*a')
  handle:close()
  return bytes
end

---Run Typst on a document; pages go to files made of TEMPLATE.
---@return boolean ok, string? error
function M.compile(document, template)
  local program = config.org_typst_command or 'typst'
  if vim.fn.executable(program) ~= 1 then
    return false, program .. ' is not installed'
  end
  local result = vim
    .system({ program, 'compile', '--format', 'png', '--ppi', tostring(M.ppi), '-', template }, { stdin = document, text = true })
    :wait(60000)
  if result.code ~= 0 then
    local reason = (result.stderr or ''):match('error: ([^\n]*)') or 'typst failed'
    return false, reason
  end
  return true
end

---The pictures for bodies of Typst, from the cache or made now. One run of
---Typst makes all that are missing; when it fails each is tried alone, so
---that one mistake does not hide the other formulas.
---@param bodies { body: string, mitex: boolean }[]
---@return table<integer, string> bytes by index, table<integer, string> errors by index
function M.render(bodies)
  local dir = M.cache_dir()
  local colour = foreground()
  local bytes, errors, missing = {}, {}, {}
  local paths = {}
  for index, item in ipairs(bodies) do
    local key = vim.fn.sha256(table.concat({ item.body, colour, tostring(M.ppi), tostring(config.org_typst_mitex_version), vim.inspect(config.org_preview_typst_header) }, '\0'))
    paths[index] = ('%s/%s.png'):format(dir, key:sub(1, 32))
    bytes[index] = read_bytes(paths[index])
    if not bytes[index] then
      table.insert(missing, index)
    end
  end
  if #missing == 0 then
    return bytes, errors
  end
  local function make(indexes)
    local texts, mitex = {}, false
    for _, index in ipairs(indexes) do
      table.insert(texts, bodies[index].body)
      mitex = mitex or bodies[index].mitex
    end
    local stem = ('%s/tmp-%d-%d'):format(dir, vim.uv.os_getpid(), vim.uv.hrtime())
    -- a document of one page takes the name as it is
    local template = #indexes > 1 and (stem .. '-{p}.png') or (stem .. '-1.png')
    local ok, reason = M.compile(M.document(texts, { mitex = mitex, colour = colour }), template)
    if ok then
      for page, index in ipairs(indexes) do
        local made = ('%s-%d.png'):format(stem, page)
        os.rename(made, paths[index])
        bytes[index] = read_bytes(paths[index])
      end
    end
    return ok, reason
  end
  local ok, reason = make(missing)
  if not ok then
    if #missing == 1 then
      errors[missing[1]] = reason
    else
      for _, index in ipairs(missing) do
        local fine, why = make({ index })
        if not fine then
          errors[index] = why
        end
      end
    end
  end
  return bytes, errors
end

---What the inline image display asks for.
local function provide(_, lines)
  local syntax = M.syntax(lines)
  local found = M.fragments(lines)
  local bodies = {}
  for index, entry in ipairs(found) do
    local body, mitex = M.body(entry.parts, syntax)
    bodies[index] = { body = body, mitex = mitex }
  end
  local bytes, errors = M.render(bodies)
  local items, problems = {}, {}
  local scale = (tonumber(config.org_preview_scale) or 1) * 144 / M.ppi
  for index, entry in ipairs(found) do
    if bytes[index] then
      local width = images.png_size(bytes[index])
      table.insert(items, {
        line = entry.line,
        bytes = bytes[index],
        name = 'formula:' .. entry.line,
        width = width and math.max(1, math.floor(width * scale + 0.5)) or nil,
      })
    else
      table.insert(problems, ('line %d: %s'):format(entry.line, errors[index] or 'not drawn'))
    end
  end
  return items, problems
end
images.providers.preview = provide

function M.is_enabled(buf)
  return images.is_enabled(buf, 'preview')
end

function M.enable(buf)
  images.enable(buf, 'preview')
end

function M.disable(buf)
  images.disable(buf, 'preview')
end

---Show the formulas of the buffer as pictures, or stop.
function M.toggle(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  if M.is_enabled(buf) then
    M.disable(buf)
    return vim.api.nvim_echo({ { 'Formula preview turned off' } }, false, {})
  end
  if not images.available() then
    return vim.api.nvim_echo({ { 'This Neovim cannot display images (vim.ui.img is missing)', 'WarningMsg' } }, true, {})
  end
  M.enable(buf)
  local count = 0
  for _, image in ipairs(images.shown(buf)) do
    if tostring(image.path):match('^formula:') then
      count = count + 1
    end
  end
  local problems = {}
  for _, problem in ipairs(images.problems(buf)) do
    if problem:match('^line %d') then
      table.insert(problems, problem)
    end
  end
  local message = count == 0 and 'No formulas to preview' or ('%d line%s of formulas shown'):format(count, count == 1 and '' or 's')
  if #problems > 0 then
    message = message .. '; not drawn: ' .. table.concat(problems, '; ')
  end
  vim.api.nvim_echo({ { message } }, #problems > 0, {})
  return message
end

---Forget the pictures made so far.
function M.clear_cache()
  local dir = M.cache_dir()
  for name in vim.fs.dir(dir) do
    if name:match('%.png$') then
      os.remove(dir .. '/' .. name)
    end
  end
end

return M
