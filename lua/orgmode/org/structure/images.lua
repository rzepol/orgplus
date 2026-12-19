-- Inline images (Emacs: org-toggle-inline-images, C-c C-x C-v).
--
-- A link to an image file that has no description gets the picture shown
-- below its line. Empty lines are reserved there, and the picture is drawn
-- over them through Neovim's image interface (`vim.ui.img`: PNG, in a
-- terminal with the Kitty graphics protocol). Other formats are converted
-- with ImageMagick when it is installed. Display only.
local config = require('orgmode.config')

local M = {}

local ns = vim.api.nvim_create_namespace('orgplus_images')

--- What draws: replaced in tests.
M.backend = nil
local function backend()
  return M.backend or vim.ui.img
end

M.extensions = { png = true, jpg = true, jpeg = true, gif = true, webp = true, bmp = true, svg = true, tiff = true }

--- Cell size assumed when a width is given in pixels.
M.cell = { width = 10, height = 20 }

---@param bytes string
---@return integer? width, integer? height in pixels
function M.png_size(bytes)
  if type(bytes) ~= 'string' or #bytes < 24 or bytes:sub(1, 8) ~= '\137PNG\r\n\26\n' then
    return nil, nil
  end
  local function u32(at)
    local a, b, c, d = bytes:byte(at, at + 3)
    return ((a * 256 + b) * 256 + c) * 256 + d
  end
  return u32(17), u32(21)
end

---The image links of LINES.
---@param lines string[]
---@return { line: integer, path: string, width?: integer }[] `width` in pixels, from `#+ATTR_ORG: :width`
function M.links(lines)
  local out = {}
  local width
  local literal = require('orgmode.org.structure.pretty').literal_lines(lines)
  for i, line in ipairs(lines) do
    local attr = line:match('^%s*#%+[Aa][Tt][Tt][Rr]_[Oo][Rr][Gg]:%s*(.*)$')
    if attr then
      width = tonumber(attr:match(':width%s+(%d+)')) or width
    elseif line:match('^%s*#%+') then
      -- other keyword lines (a caption) keep the width for the link below
    else
      if not literal[i] then
        for target in line:gmatch('%[%[([^%]]+)%]%]') do
          local path = target:gsub('^file:', '')
          local is_file = target:match('^file:') or target:match('^%.?%.?/') or target:match('^~/') or target:match('^attachment:')
          if path:match('^https?://') then
            is_file = target == path and config.org_display_remote_inline_images
          end
          local ext = path:gsub('[?#].*$', ''):match('%.(%w+)$')
          if is_file and ext and M.extensions[ext:lower()] then
            table.insert(out, { line = i, path = path, width = width })
          end
        end
      end
      width = nil
    end
  end
  return out
end

---@param path string as written in the link
---@param buf integer
---@param line integer
---@return string absolute path
function M.resolve(path, buf, line)
  if path:match('^attachment:') then
    local ok, full = pcall(function()
      local file = require('orgmode').files:get(vim.api.nvim_buf_get_name(buf))
      local headline = file:get_closest_headline({ line, 0 })
      return require('orgmode.org.attach').expand(headline, (path:gsub('^attachment:', '')))
    end)
    return ok and full or path
  end
  path = vim.fs.normalize(path)
  if not path:match('^/') then
    path = vim.fs.joinpath(vim.fs.dirname(vim.api.nvim_buf_get_name(buf)), path)
  end
  return vim.fs.normalize(path)
end

local converted = {} -- path -> { mtime, bytes }

---The PNG bytes of the file, converting other formats when possible.
---@param path string
---@return string? bytes, string? problem
function M.read(path)
  local stat = vim.uv.fs_stat(path)
  if not stat or stat.type ~= 'file' then
    return nil, 'no such file'
  end
  if path:lower():match('%.png$') then
    local ok, bytes = pcall(vim.fn.readblob, path)
    if not ok then
      return nil, 'cannot be read'
    end
    return type(bytes) == 'string' and bytes or tostring(bytes)
  end
  local cached = converted[path]
  if cached and cached.mtime == stat.mtime.sec then
    return cached.bytes
  end
  local tool = vim.fn.executable('magick') == 1 and 'magick' or (vim.fn.executable('convert') == 1 and 'convert' or nil)
  if not tool then
    return nil, 'only PNG is shown without ImageMagick'
  end
  local result = vim.system({ tool, path .. '[0]', 'png:-' }, { text = false }):wait(10000)
  if result.code ~= 0 or not result.stdout or result.stdout == '' then
    return nil, 'could not be converted'
  end
  converted[path] = { mtime = stat.mtime.sec, bytes = result.stdout }
  return result.stdout
end

---The size in cells for a picture of WIDTH x HEIGHT pixels.
---@param width integer
---@param height integer
---@param available integer columns free in the window
---@param wanted? integer width in pixels asked for
---@param max_rows? integer
---@return integer columns, integer rows
function M.cells(width, height, available, wanted, max_rows)
  local px = wanted or config.org_image_actual_width or width
  if type(px) ~= 'number' then
    px = width
  end
  local cols = math.max(1, math.floor(px / M.cell.width + 0.5))
  cols = math.min(cols, math.max(1, available))
  local rows = math.max(1, math.floor(cols * M.cell.width * height / width / M.cell.height + 0.5))
  max_rows = max_rows or config.org_image_max_rows or 20
  if rows > max_rows then
    cols = math.max(1, math.floor(cols * max_rows / rows + 0.5))
    rows = max_rows
  end
  return cols, rows
end

---@class OrgInlineImage
---@field line integer
---@field path string
---@field cols integer
---@field rows integer
---@field bytes string
---@field mark integer
---@field id? integer id of the drawn picture
---@field at? string where it is drawn now

local state = {} -- bufnr -> { images: OrgInlineImage[], problems: string[], kinds: table<string, boolean> }
local pending = {}

--- Other things shown as pictures (formulas): kind -> function(buf, lines)
--- returning { { line, bytes, name, width? (pixels) } } and problems.
M.providers = {}

local function hide(image)
  if image.id then
    pcall(backend().del, image.id)
    image.id = nil
    image.at = nil
  end
end

local function clear(buf)
  local s = state[buf]
  if s then
    for _, image in ipairs(s.images) do
      hide(image)
    end
    s.images = {}
  end
  if vim.api.nvim_buf_is_valid(buf) then
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  end
end

-- Remote input goes through an explicit raster decoder. Never let a
-- downloaded file select ImageMagick delegates or refer to local files.
function M.remote_png(bytes)
  if M.png_size(bytes) then
    return bytes
  end
  local format
  if bytes:sub(1, 3) == '\255\216\255' then
    format = 'jpeg'
  elseif bytes:sub(1, 3) == 'GIF' then
    format = 'gif'
  elseif bytes:sub(1, 4) == 'RIFF' and bytes:sub(9, 12) == 'WEBP' then
    format = 'webp'
  end
  if not format then
    error('Unsupported remote image format', 0)
  end
  local tool = vim.fn.executable('magick') == 1 and 'magick' or 'convert'
  return require('orgmode.utils.promise').new(function(resolve, reject)
    vim.system(
      { tool, '-limit', 'memory', '128MiB', '-limit', 'disk', '0', format .. ':-[0]', '-resize', '2048x2048>', 'png:-' },
      { stdin = bytes, timeout = 10000 },
      vim.schedule_wrap(function(result)
        if result.code ~= 0 or not M.png_size(result.stdout) then
          return reject('Cannot convert remote image')
        end
        resolve(result.stdout)
      end)
    )
  end)
end

-- Cache only links still present in this buffer. Fetch each URL once,
-- including failures, until the image display is switched off.
local function fetch(buf, s, urls)
  if #urls == 0 then
    return
  end
  require('orgmode.utils.promise')
    .map(function(url)
      local item = s.remote[url]
      if not item or state[buf] ~= s or not s.kinds.links then
        return
      end
      return require('orgmode.org.download')
        .get(url)
        :next(M.remote_png)
        :next(function(bytes)
          item.bytes = bytes
        end)
        :catch(function(err)
          item.problem = tostring(err)
        end)
    end, urls, 3)
    :next(function()
      if state[buf] == s and s.kinds.links and vim.api.nvim_buf_is_loaded(buf) then
        M.refresh(buf)
      end
    end)
end

--- Read the links of BUF again and reserve the lines for each picture.
function M.scan(buf)
  local s = state[buf]
  if not s or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  clear(buf)
  s.problems = {}
  local win = vim.fn.bufwinid(buf)
  local available = win ~= -1 and (vim.api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff) or 80
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local function reserve(line, name, bytes, width, height, wanted)
    local cols, rows = M.cells(width, height, available, wanted)
    local virt = {}
    for _ = 1, rows do
      table.insert(virt, { { '', 'Normal' } })
    end
    local mark = vim.api.nvim_buf_set_extmark(buf, ns, line - 1, 0, { virt_lines = virt })
    table.insert(s.images, { line = line, path = name, cols = cols, rows = rows, bytes = bytes, mark = mark })
  end
  local urls, remote, count = {}, {}, 0
  for _, link in ipairs(s.kinds.links and M.links(lines) or {}) do
    local path, bytes, problem = link.path
    if config.org_display_remote_inline_images and path:match('^https?://') then
      if not remote[path] and count < 12 then
        count = count + 1
        if not s.remote[path] then
          table.insert(urls, path)
        end
        remote[path] = s.remote[path] or {}
      end
      local item = remote[path] or { problem = 'Remote image limit reached' }
      bytes, problem = item.bytes, item.problem
    else
      path = M.resolve(path, buf, link.line)
      bytes, problem = M.read(path)
    end
    local width, height = M.png_size(bytes)
    if bytes == nil and not problem then
      -- A download is still in progress.
    elseif not width or width == 0 or height == 0 then
      table.insert(s.problems, ('%s: %s'):format(link.path, problem or 'not a PNG image'))
    else
      reserve(link.line, path, bytes, width, height, link.width)
    end
  end
  s.remote = remote
  fetch(buf, s, urls)
  for kind, provider in pairs(M.providers) do
    if s.kinds[kind] then
      local items, problems = provider(buf, lines)
      for _, item in ipairs(items or {}) do
        local width, height = M.png_size(item.bytes)
        if width then
          reserve(item.line, item.name, item.bytes, width, height, item.width or width)
        end
      end
      vim.list_extend(s.problems, problems or {})
    end
  end
end

--- Draw every picture whose reserved lines are on the screen, at the place
--- they are now; hide the others.
function M.place(buf)
  local s = state[buf]
  if not s or not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local win = vim.fn.bufwinid(buf)
  local current = win ~= -1 and vim.api.nvim_get_current_win() == win
  local info = win ~= -1 and vim.fn.getwininfo(win)[1] or nil
  for _, image in ipairs(s.images) do
    local pos = vim.api.nvim_buf_get_extmark_by_id(buf, ns, image.mark, {})
    local lnum = pos[1] and pos[1] + 1
    local row, col
    if current and lnum and vim.fn.foldclosed(lnum) == -1 then
      local text = vim.api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1] or ''
      local at = vim.fn.screenpos(win, lnum, math.max(#text, 1))
      if at.row > 0 then
        row = at.row + 1
        col = info.wincol + info.textoff
        local bottom = info.winrow + info.height - 1
        if row + image.rows - 1 > bottom then
          row = nil
        end
      end
    end
    if not row then
      hide(image)
    else
      local where = ('%d:%d'):format(row, col)
      if image.at ~= where then
        local opts = { row = row, col = col, width = image.cols, height = image.rows }
        if image.id then
          pcall(backend().set, image.id, opts)
        else
          local ok, id = pcall(backend().set, image.bytes, opts)
          image.id = ok and id or nil
        end
        image.at = image.id and where or nil
      end
    end
  end
end

local function schedule(buf, rescan)
  pending[buf] = pending[buf] or {}
  pending[buf].rescan = pending[buf].rescan or rescan
  if pending[buf].queued then
    return
  end
  pending[buf].queued = true
  vim.schedule(function()
    local job = pending[buf]
    pending[buf] = nil
    if not state[buf] then
      return
    end
    if job.rescan then
      M.scan(buf)
    end
    M.place(buf)
  end)
end

---@param buf? integer
---@param kind? string 'links' (pictures of links, the default) or the name of a provider
function M.is_enabled(buf, kind)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  return state[buf] ~= nil and state[buf].kinds[kind or 'links'] == true
end

---@return boolean can pictures be drawn here at all
function M.available()
  return backend() ~= nil
end

function M.enable(buf, kind)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  kind = kind or 'links'
  if state[buf] then
    if not state[buf].kinds[kind] then
      state[buf].kinds[kind] = true
      M.scan(buf)
      M.place(buf)
    end
    return
  end
  local group = vim.api.nvim_create_augroup('orgplus_images_' .. buf, { clear = true })
  state[buf] = { remote = {}, images = {}, problems = {}, group = group, kinds = { [kind] = true } }
  vim.api.nvim_create_autocmd({ 'TextChanged', 'InsertLeave', 'BufWritePost' }, {
    group = group,
    buffer = buf,
    callback = function()
      schedule(buf, true)
    end,
  })
  vim.api.nvim_create_autocmd({ 'CursorMoved', 'BufWinEnter', 'WinEnter', 'BufEnter' }, {
    group = group,
    buffer = buf,
    callback = function()
      schedule(buf, false)
    end,
  })
  vim.api.nvim_create_autocmd({ 'WinScrolled', 'VimResized' }, {
    group = group,
    callback = function()
      schedule(buf, false)
    end,
  })
  vim.api.nvim_create_autocmd({ 'BufLeave', 'WinLeave', 'BufWinLeave', 'BufUnload' }, {
    group = group,
    buffer = buf,
    callback = function()
      for _, image in ipairs(state[buf] and state[buf].images or {}) do
        hide(image)
      end
    end,
  })
  vim.api.nvim_create_autocmd('BufWipeout', {
    group = group,
    buffer = buf,
    once = true,
    callback = function()
      clear(buf)
      state[buf] = nil
      pcall(vim.api.nvim_del_augroup_by_id, group)
    end,
  })
  M.scan(buf)
  M.place(buf)
end

function M.disable(buf, kind)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  local s = state[buf]
  if not s then
    return
  end
  s.kinds[kind or 'links'] = nil
  if next(s.kinds) then
    -- the other kind stays
    M.scan(buf)
    M.place(buf)
    return
  end
  clear(buf)
  pcall(vim.api.nvim_del_augroup_by_id, s.group)
  state[buf] = nil
end

function M.toggle(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  if M.is_enabled(buf) then
    M.disable(buf)
    return vim.api.nvim_echo({ { 'Inline image display turned off' } }, false, {})
  end
  if not M.available() then
    return vim.api.nvim_echo({ { 'This Neovim cannot display images (vim.ui.img is missing)', 'WarningMsg' } }, true, {})
  end
  M.enable(buf)
  local s = state[buf]
  local message = #s.images == 0 and 'No images to display inline' or ('%d images displayed inline'):format(#s.images)
  if #s.problems > 0 then
    message = message .. '; not shown: ' .. table.concat(s.problems, ', ')
  end
  vim.api.nvim_echo({ { message } }, #s.problems > 0, {})
end

function M.preview(bytes)
  local width, height = M.png_size(bytes)
  if not width or width == 0 or height == 0 then
    error('Invalid PNG', 0)
  end
  if not M.available() then
    error('Terminal image support is unavailable', 0)
  end
  local cols, rows = M.cells(width, height, math.max(1, vim.o.columns - 6), width, math.max(1, vim.o.lines - 8))
  local buf, win = vim.lsp.util.open_floating_preview({ ' ' }, nil, {
    width = cols,
    height = rows,
    border = 'rounded',
    focusable = false,
  })
  vim.cmd.redraw()
  local pos = vim.fn.screenpos(win, 1, 1)
  local id = backend().set(bytes, { row = pos.row, col = pos.col, width = cols, height = rows })
  vim.api.nvim_create_autocmd('BufWipeout', {
    buffer = buf,
    once = true,
    callback = function()
      if id then
        pcall(backend().del, id)
      end
    end,
  })
  return win
end

--- For tests: the pictures of BUF with where each is drawn.
function M.shown(buf)
  local out = {}
  for _, image in ipairs(state[buf or vim.api.nvim_get_current_buf()] and state[buf or vim.api.nvim_get_current_buf()].images or {}) do
    table.insert(out, { line = image.line, path = image.path, cols = image.cols, rows = image.rows, id = image.id, at = image.at })
  end
  return out
end

---Read the buffer again (after a change outside it, or of the settings).
function M.refresh(buf)
  buf = (buf == nil or buf == 0) and vim.api.nvim_get_current_buf() or buf
  if state[buf] then
    M.scan(buf)
    M.place(buf)
  end
end

function M.problems(buf)
  local s = state[buf or vim.api.nvim_get_current_buf()]
  return s and s.problems or {}
end

return M
