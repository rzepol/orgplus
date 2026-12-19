-- Local generation and optional remote transfer are separate steps. Only
-- a successful transfer is recorded in the publishing cache.
local M = {}

local function temporary(fn)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p', 448)
  local ok, result = pcall(fn, dir)
  vim.fn.delete(dir, 'rf')
  if not ok then
    error(result, 0)
  end
  return result
end

function M.write(path, bytes)
  local f = assert(io.open(path, 'wb'))
  local ok, err = f:write(bytes)
  assert(f:close())
  assert(ok, err)
  return path
end

function M.pdf(file, target, text)
  return temporary(function(dir)
    local compiler = text:match('^%% Intended LaTeX compiler: (%S+)') or 'pdflatex'
    if not ({ pdflatex = true, xelatex = true, lualatex = true })[compiler] then
      error('Unsupported PDF compiler: ' .. compiler, 0)
    end
    local tex = M.write(dir .. '/document.tex', text)
    local command, err = require('orgmode.export')._pdf_command(tex, compiler)
    if not command then
      error(err, 0)
    end
    if command[1] == 'latexmk' then
      table.insert(command, 2, '-norc')
    end
    local result = vim.system(command, { cwd = vim.fs.dirname(file), text = true }):wait(120000)
    if result.code ~= 0 then
      error('PDF compilation failed: ' .. ((result.stdout or '') .. (result.stderr or '')):sub(-800), 0)
    end
    assert(vim.uv.fs_copyfile(dir .. '/document.pdf', target))
    return target
  end)
end

function M.remote(project)
  local destination = project.publishing_directory
  if destination:match('^[%w_][%w_.@%-]*:/') then
    return destination:gsub('/+$', '')
  end
  if destination:match('^[^/]+:') then
    error('Expected a remote destination of the form user@host:/absolute/path', 0)
  end
end

function M.upload(path, destination)
  local result = vim
    .system({ 'rsync', '-rt', '--protect-args', '--mkpath', '--', path, destination }, { text = true })
    :wait(120000)
  if result.code ~= 0 then
    error('rsync failed: ' .. (result.stderr or ''), 0)
  end
end

function M.run(project, file, how, generate)
  local remote = M.remote(project)
  if not remote then
    return generate(project, file, how)
  end
  return temporary(function(dir)
    local staged = vim.tbl_extend('force', project, { publishing_directory = dir })
    local path = generate(staged, file, how)
    local relative = assert(vim.fs.relpath(dir, path), 'Publishing function wrote outside the staging directory')
    local destination = remote .. '/' .. relative
    M.upload(path, destination)
    return destination
  end)
end
return M
