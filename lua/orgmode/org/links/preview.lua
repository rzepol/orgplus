-- Preview a link without following it or running its handler.
local abbrev = require('orgmode.org.links.abbrev')
local images = require('orgmode.org.structure.images')
local Promise = require('orgmode.utils.promise')
local M = {}

local function excerpt(lines, target)
  local start = tonumber(target or '1')
  if target and not start then
    local wanted = target:gsub('^%*+', '')
    for i, line in ipairs(lines) do
      if
        (target:sub(1, 1) == '#' and line:match('^%s*:CUSTOM_ID:%s*(%S+)') == target:sub(2))
        or line:find('<<' .. target .. '>>', 1, true)
        or (line:match('^%*+%s+(.+)$') or ''):gsub('%s+:[%w_@#%%:]+:%s*$', '') == wanted
      then
        start = i
        break
      end
    end
  end
  if not start or start < 1 or start > #lines or start ~= math.floor(start) then
    error('No text at link target', 0)
  end
  local out = {}
  for i = start, math.min(#lines, start + 17) do
    if lines[i]:find('[%z\n]') then
      error('Cannot preview binary data as text', 0)
    end
    table.insert(out, vim.fn.strcharpart(lines[i], 0, 240))
  end
  return { lines = out }
end

local function pdf(doc)
  if vim.fn.executable('pdftoppm') ~= 1 then
    return Promise.reject('PDF previews require pdftoppm')
  end
  local page = tostring(doc.page or 1)
  return Promise.new(function(resolve, reject)
    vim.system(
      { 'pdftoppm', '-png', '-singlefile', '-scale-to', '1400', '-f', page, '-l', page, doc.file },
      { timeout = 10000 },
      vim.schedule_wrap(function(result)
        if result.code ~= 0 or not images.png_size(result.stdout) then
          return reject('Cannot render PDF page ' .. page)
        end
        resolve({ bytes = result.stdout })
      end)
    )
  end)
end

local function web(bytes, url)
  local ext = url:gsub('[?#].*$', ''):match('%.(%w+)$')
  if images.png_size(bytes) or (ext and images.extensions[ext:lower()]) then
    return Promise.resolve(images.remote_png(bytes)):next(function(png)
      return { bytes = png }
    end)
  end
  local text = bytes:sub(1, 65536)
  local title = text:match('<[Tt][Ii][Tt][Ll][Ee][^>]*>(.-)</[Tt][Ii][Tt][Ll][Ee]>')
  if title then
    return { lines = { vim.trim(title:gsub('%s+', ' ')), url } }
  end
  return excerpt(vim.split(text, '\n', { plain = true }), nil)
end

function M.read(link)
  link = abbrev.expand(link, abbrev.for_buffer(0))
  if link:match('^https?://') then
    return require('orgmode.org.download').get(link):next(function(bytes)
      return web(bytes, link)
    end)
  end
  local doc = require('orgmode.org.links.types.document').parse(link)
  if doc then
    if not doc.file:lower():match('%.pdf$') then
      error('Only PDF documents can be previewed', 0)
    end
    return pdf(doc)
  end
  local path, target = link:match('^(.-)::(.*)$')
  path = path or link
  if path:match('^file:') or path:match('^attachment:') or path:match('^%.?%.?/') or path:match('^~/') then
    path = images.resolve(path:gsub('^file:', ''), 0, vim.fn.line('.'))
    local ext = path:match('%.(%w+)$')
    if ext and ext:lower() == 'pdf' then
      return pdf({ file = path, page = tonumber(target) })
    end
    if ext and images.extensions[ext:lower()] then
      local bytes, err = images.read(path)
      if not bytes then
        error(err, 0)
      end
      return { bytes = bytes }
    end
    local buf = vim.fn.bufnr(path)
    if buf >= 0 and vim.api.nvim_buf_is_loaded(buf) then
      return excerpt(vim.api.nvim_buf_get_lines(buf, 0, -1, false), target)
    end
    local stat = vim.uv.fs_stat(path)
    if not stat or stat.type ~= 'file' or stat.size > 8 * 1024 * 1024 then
      error('File unavailable or too large', 0)
    end
    return excerpt(vim.fn.readfile(path), target)
  end
  if link:match('^[%w_-]+:') then
    error('No preview for this link type', 0)
  end
  return excerpt(vim.api.nvim_buf_get_lines(0, 0, -1, false), link)
end

function M.show()
  local link = require('orgmode.org.links.hyperlink').at_cursor()
  if not link then
    return vim.notify('[org] No link at cursor', vim.log.levels.INFO)
  end
  local win, buf, pos = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), vim.api.nvim_win_get_cursor(0)
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local ok, result = pcall(M.read, link.url:to_string())
  local function warn(err)
    vim.notify('[org] ' .. tostring(err), vim.log.levels.WARN)
  end
  if not ok then
    return warn(result)
  end
  return Promise.resolve(result)
    :next(function(item)
      if
        vim.api.nvim_get_current_win() ~= win
        or vim.api.nvim_get_current_buf() ~= buf
        or vim.api.nvim_buf_get_changedtick(buf) ~= tick
        or not vim.deep_equal(vim.api.nvim_win_get_cursor(win), pos)
      then
        return
      end
      if item.bytes then
        return images.preview(item.bytes)
      end
      local _, float =
        vim.lsp.util.open_floating_preview(item.lines, nil, { border = 'rounded', max_width = 90, max_height = 18 })
      return float
    end)
    :catch(warn)
end

return M
