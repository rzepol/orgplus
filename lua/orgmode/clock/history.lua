-- CLOCK lines remain authoritative. Remember just the paths needed to
-- find recent clocks outside the agenda, never a copy of a heading.
local config = require('orgmode.config')
local M = {}

local function path()
  return vim.fs.joinpath(vim.fn.stdpath('state'), 'org-clock-files.json')
end

function M.paths()
  if not config.org_clock_persist then
    return {}
  end
  local ok, paths = pcall(function()
    return vim.json.decode(table.concat(vim.fn.readfile(path()), '\n'))
  end)
  if not ok or type(paths) ~= 'table' or not vim.islist(paths) then
    return {}
  end
  return vim.tbl_filter(function(name)
    return type(name) == 'string' and vim.fn.filereadable(name) == 1
  end, paths)
end

function M.remember(filename)
  if not config.org_clock_persist then
    return
  end
  local names = { filename }
  for _, name in ipairs(M.paths()) do
    if name ~= filename and #names < config.org_clock_history_length then
      table.insert(names, name)
    end
  end
  local ok, err = pcall(function()
    local file = path()
    vim.fn.mkdir(vim.fs.dirname(file), 'p')
    local fd, tmp = assert(vim.uv.fs_mkstemp(file .. '.XXXXXX'))
    local data = vim.json.encode(names)
    local written = vim.uv.fs_write(fd, data, 0)
    vim.uv.fs_close(fd)
    if written ~= #data or not vim.uv.fs_rename(tmp, file) then
      vim.uv.fs_unlink(tmp)
      error('Could not write ' .. file)
    end
  end)
  if not ok then
    require('orgmode.utils').echo_warning(tostring(err))
  end
end

function M.files(files)
  local entries, seen = files:all(), {}
  for _, file in ipairs(entries) do
    seen[file.filename] = true
  end
  for _, name in ipairs(M.paths()) do
    if not seen[name] then
      local ok, file = pcall(files.load_file_sync, files, name)
      if ok and file then
        table.insert(entries, file)
      end
    end
  end
  return entries
end

return M
