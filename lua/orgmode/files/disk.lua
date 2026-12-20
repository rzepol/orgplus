-- Org files that change underneath the editor (Syncthing, another editor).
--
--   * unmodified buffers are re-read soon after their file changes on disk
--   * `stale()` tells callers that write to a file (the Google Calendar push)
--     when the buffer no longer matches the disk
--   * `conflicts()` / :OrgplusConflicts list Syncthing conflict copies
local M = {}

M.config = {
  -- Seconds between checks while the editor sits idle (0: only on focus,
  -- buffer switch and cursor hold).
  interval = 10,
  -- Tell the user when a buffer was re-read from disk.
  notify = true,
  -- Directories searched for conflict copies (nil: the directories of the
  -- loaded org buffers).
  conflict_dirs = nil,
  -- Warn once, on opening the first org file, when conflict copies exist.
  warn_conflicts = true,
}

local group = 'orgplus_disk'
local timer
local warned = false

local function is_org(path)
  return path:match('%.org$') ~= nil or path:match('%.org_archive$') ~= nil
end

--- Use all of mtime and size. A sync program can replace a file while
--- preserving both, so also include the device and inode. '' means absent.
---@param stat? uv.fs_stat.result
---@return string
function M.stamp(stat)
  if not stat then
    return ''
  end
  return ('%d.%09d:%d:%d:%d'):format(stat.mtime.sec, stat.mtime.nsec, stat.size, stat.dev, stat.ino)
end

function M.stat(path)
  local stat, err, code = vim.uv.fs_stat(path)
  if not stat and code ~= 'ENOENT' then
    error(err, 0)
  end
  return stat
end

function M.current(path)
  return M.stamp(M.stat(path))
end

local function record(bufnr)
  if vim.api.nvim_buf_is_valid(bufnr) then
    local name = vim.api.nvim_buf_get_name(bufnr)
    if name ~= '' then
      vim.b[bufnr].orgplus_disk_stamp = M.current(name)
    end
  end
end

--- Whether the file of BUFNR changed on disk since the buffer last read or
--- wrote it. A deleted file counts as changed.
---@param bufnr integer
---@return boolean
function M.stale(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
    return false
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == '' or vim.bo[bufnr].buftype ~= '' then
    return false
  end
  local stamp = vim.b[bufnr].orgplus_disk_stamp
  if stamp ~= nil then
    return M.current(name) ~= stamp
  end
  -- No record (the buffer was opened before this module was enabled): an
  -- unmodified buffer must equal the file.
  if vim.bo[bufnr].modified then
    return false
  end
  local f = io.open(name, 'rb')
  if not f then
    return true
  end
  local text = f:read('*a')
  f:close()
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local eol = vim.bo[bufnr].fileformat == 'dos' and '\r\n' or '\n'
  local buffer = table.concat(lines, eol) .. (vim.bo[bufnr].endofline and eol or '')
  if vim.bo[bufnr].bomb then
    buffer = '\239\187\191' .. buffer
  end
  if #lines == 1 and lines[1] == '' and text == '' then
    return false
  end
  return buffer ~= text
end

--- A reload may run user autocmds, including another lookup of this file.
--- Keep the old stamp on errors so the next check can retry.
local reading = {}
function M.refresh(bufnr)
  if bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end
  if reading[bufnr] or vim.bo[bufnr].modified then
    return false
  end
  local previous = vim.b[bufnr].orgplus_disk_stamp
  local view = vim.api.nvim_get_current_buf() == bufnr and vim.fn.winsaveview() or nil
  local path = vim.api.nvim_buf_get_name(bufnr)
  local stamp = M.current(path)
  if stamp == '' then
    return false, path .. ' no longer exists'
  end
  reading[bufnr] = true
  local win
  local ok, err = pcall(function()
    -- A BufReadPost hook may wipe the buffer. For a hidden file use a
    -- real window because Neovim forbids closing its autocmd window (E813).
    local target = vim.fn.win_findbuf(bufnr)[1]
    if not target then
      win = vim.api.nvim_open_win(bufnr, false, {
        relative = 'editor', row = 0, col = 0, width = 1, height = 1, hide = true, noautocmd = true,
      })
      target = win
    end
    vim.api.nvim_win_call(target, function()
      vim.cmd('silent edit!')
    end)
    if M.current(path) ~= stamp then
      error(path .. ' changed during reload', 0)
    end
  end)
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, false)
  end
  reading[bufnr] = nil
  if not vim.api.nvim_buf_is_loaded(bufnr) then
    return false, 'buffer was closed during reload'
  end
  if view and vim.api.nvim_get_current_buf() == bufnr then
    vim.fn.winrestview(view)
  end
  if not ok then
    vim.b[bufnr].orgplus_disk_stamp = previous
    return false, tostring(err)
  end
  vim.b[bufnr].orgplus_disk_stamp = stamp
  return true
end

--- Check before writing into the buffer of an org file.
--- Returns true when it is safe; otherwise nil and a message. An unmodified
--- stale buffer is re-read first, so repeating the command then works.
---@param bufnr integer
---@return boolean | nil, string | nil
function M.guard(bufnr)
  if not M.stale(bufnr) then
    return true
  end
  local name = vim.fn.fnamemodify(vim.api.nvim_buf_get_name(bufnr), ':t')
  if vim.bo[bufnr].modified then
    return nil, ('%s changed on disk and has unsaved changes here; nothing was done (resolve that first)'):format(name)
  end
  if not vim.uv.fs_stat(vim.api.nvim_buf_get_name(bufnr)) then
    return nil, ('%s no longer exists on disk; nothing was done'):format(name)
  end
  local ok, err = M.refresh(bufnr)
  if not ok then
    return nil, ('Could not reload %s: %s'):format(name, err)
  end
  return nil, ('%s changed on disk and was re-read; nothing was done, check the entry and repeat the command'):format(name)
end

--- Re-read unmodified org buffers whose file changed. Modified ones are left
--- to the editor's own warning when they are written or focused.
---@return integer[] buffers that were re-read
function M.check()
  local reloaded = {}
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(bufnr) and vim.bo[bufnr].buftype == '' then
      local name = vim.api.nvim_buf_get_name(bufnr)
      if name ~= '' and is_org(name) and not vim.bo[bufnr].modified and vim.uv.fs_stat(name) and M.stale(bufnr) then
        local ok, err = M.refresh(bufnr)
        if ok then
          table.insert(reloaded, bufnr)
          if M.config.notify then
            vim.notify(('[orgplus] %s changed on disk; re-read'):format(vim.fn.fnamemodify(name, ':t')))
          end
        elseif err then
          vim.notify('[orgplus] ' .. err, vim.log.levels.WARN)
        end
      end
    end
  end
  return reloaded
end

---------------------------------------------------------------------------
-- Syncthing conflict copies
---------------------------------------------------------------------------

--- Split 'name.sync-conflict-20260908-203740-DMU25XQ.org' into its parts.
---@param filename string file name without directory
---@return { original: string, date: string, time: string, device: string } | nil
function M.parse_conflict_name(filename)
  local stem, date, time, device, ext =
    filename:match('^(.-)%.sync%-conflict%-(%d%d%d%d%d%d%d%d)%-(%d%d%d%d%d%d)%-(%w+)(%.[^.]*)$')
  if not stem then
    stem, date, time, device = filename:match('^(.-)%.sync%-conflict%-(%d%d%d%d%d%d%d%d)%-(%d%d%d%d%d%d)%-(%w+)$')
    ext = ''
  end
  if not stem then
    return nil
  end
  return {
    original = stem .. ext,
    date = ('%s-%s-%s'):format(date:sub(1, 4), date:sub(5, 6), date:sub(7, 8)),
    time = ('%s:%s:%s'):format(time:sub(1, 2), time:sub(3, 4), time:sub(5, 6)),
    device = device,
  }
end

local function default_dirs()
  local seen, dirs = {}, {}
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_get_name(bufnr)
    if name ~= '' and is_org(name) then
      local dir = vim.fn.fnamemodify(name, ':p:h')
      if not seen[dir] then
        seen[dir] = true
        table.insert(dirs, dir)
      end
    end
  end
  return dirs
end

--- Conflict copies of org files in DIRS (not recursive), oldest first.
--- Editor backup copies of conflict files (name ending in ~) are left out.
---@param dirs? string[]
---@return { path: string, original: string, date: string, time: string, device: string, original_exists: boolean }[]
function M.conflicts(dirs)
  dirs = dirs or M.config.conflict_dirs or default_dirs()
  local out = {}
  for _, dir in ipairs(dirs) do
    local handle = vim.uv.fs_scandir(dir)
    while handle do
      local name, kind = vim.uv.fs_scandir_next(handle)
      if not name then
        break
      end
      if kind ~= 'directory' and name:find('.sync-conflict-', 1, true) then
        local info = M.parse_conflict_name(name)
        if info and is_org(info.original) then
          info.path = dir .. '/' .. name
          info.original_exists = vim.uv.fs_stat(dir .. '/' .. info.original) ~= nil
          table.insert(out, info)
        end
      end
    end
  end
  table.sort(out, function(a, b)
    local ka, kb = a.date .. a.time, b.date .. b.time
    if ka ~= kb then
      return ka < kb
    end
    return a.path < b.path
  end)
  return out
end

--- Put the conflict copies into the quickfix list. Returns their number.
function M.show_conflicts(dirs)
  local list = M.conflicts(dirs)
  local items = {}
  for _, c in ipairs(list) do
    table.insert(items, {
      filename = c.path,
      lnum = 1,
      text = ('conflict copy of %s from %s %s (device %s)'):format(c.original, c.date, c.time, c.device),
    })
  end
  vim.fn.setqflist({}, ' ', { title = 'Syncthing conflict copies', items = items })
  return #list
end

---------------------------------------------------------------------------

local patterns = { '*.org', '*.org_archive' }

--- Keep the last actual read/write separate from the optional polling timer.
--- FileChangedShellPost can also mean the user declined a reload.
function M.track(group_id)
  vim.api.nvim_create_autocmd({ 'BufReadPost', 'BufWritePost', 'BufNewFile' }, {
    group = group_id,
    pattern = patterns,
    callback = function(ev)
      if not reading[ev.buf] then
        record(ev.buf)
      end
    end,
  })
end

---@param opts? table
function M.enable(opts)
  M.config = vim.tbl_extend('force', M.config, opts or {})
  local id = vim.api.nvim_create_augroup(group, { clear = true })
  vim.api.nvim_create_autocmd({ 'FocusGained', 'BufEnter', 'CursorHold' }, {
    group = id,
    pattern = patterns,
    callback = function()
      if vim.fn.getcmdwintype() == '' then
        M.check()
      end
    end,
  })
  vim.api.nvim_create_autocmd('BufReadPost', {
    group = id,
    pattern = patterns,
    callback = function()
      if warned or not M.config.warn_conflicts then
        return
      end
      warned = true
      vim.schedule(function()
        local n = #M.conflicts()
        if n > 0 then
          vim.notify(('[orgplus] %d Syncthing conflict cop%s of org files; :OrgplusConflicts lists them')
            :format(n, n == 1 and 'y' or 'ies'), vim.log.levels.WARN)
        end
      end)
    end,
  })

  -- Buffers that are already open
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_get_name(bufnr)
    if vim.api.nvim_buf_is_loaded(bufnr) and name ~= '' and is_org(name) and not vim.bo[bufnr].modified
      and vim.b[bufnr].orgplus_disk_stamp == nil and not M.stale(bufnr) then
      record(bufnr)
    end
  end

  if timer then
    timer:stop()
    timer:close()
    timer = nil
  end
  if M.config.interval and M.config.interval > 0 then
    timer = vim.uv.new_timer()
    timer:start(M.config.interval * 1000, M.config.interval * 1000, vim.schedule_wrap(function()
      -- Not while typing a command or in a prompt
      if vim.fn.mode():match('^[nvV\22]') and vim.fn.getcmdwintype() == '' then
        M.check()
      end
    end))
    timer:unref()
  end

  vim.api.nvim_create_user_command('OrgplusConflicts', function()
    local n = M.show_conflicts()
    if n == 0 then
      vim.notify('[orgplus] no Syncthing conflict copies of org files')
    else
      vim.cmd('copen')
    end
  end, { desc = 'List Syncthing conflict copies of org files' })
end

function M.disable()
  pcall(vim.api.nvim_del_augroup_by_name, group)
  if timer then
    timer:stop()
    timer:close()
    timer = nil
  end
end

-- Count a file once even when an agenda edit and a manual edit both saved it.
local function save_buffers(saved)
  local errors = {}
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_get_name(bufnr)
    if vim.api.nvim_buf_is_loaded(bufnr) and vim.bo[bufnr].modified and vim.bo[bufnr].buftype == ''
      and (name:match('%.org$') or name:match('%.org_archive$')) then
      local ok, err = pcall(require('orgmode.files.edit').write, bufnr)
      saved[vim.fn.resolve(name)] = ok or nil
      if not ok then
        table.insert(errors, ('%s: %s'):format(vim.fn.fnamemodify(name, ':t'), tostring(err):gsub('^.-:%s*(E%d+)', '%1')))
      end
    end
  end
  return vim.tbl_count(saved), errors
end

--- Write every org buffer that has unsaved changes (Emacs: org-save-all-org-buffers).
--- A buffer that cannot be written is reported and left as it is.
---@return integer saved, string[] errors
function M.save_all()
  return save_buffers({})
end

-- Keep the BufWritePost stamp in the originating agenda, since the source
-- buffer may be wiped as soon as the edit finishes.
function M.record_agenda_save(agenda, path, stamp)
  if not stamp or stamp == '' or not vim.api.nvim_buf_is_valid(agenda) then
    return
  end
  local writes = vim.b[agenda].orgplus_agenda_writes or {}
  writes[vim.fn.resolve(path)] = stamp
  vim.b[agenda].orgplus_agenda_writes = writes
end

--- `s` in the agenda (mapping org_agenda_save_all).
function M.agenda_save_all()
  local writes = vim.b.orgplus_agenda_writes or {}
  vim.b.orgplus_agenda_writes = nil
  local confirmed = {}
  for path, stamp in pairs(writes) do
    if M.stamp(vim.uv.fs_stat(path)) == stamp then
      confirmed[path] = true
    end
  end
  local saved, errors = save_buffers(confirmed)
  if #errors > 0 then
    vim.notify('[orgplus] not saved: ' .. table.concat(errors, '; '), vim.log.levels.ERROR)
  end
  if saved == 0 then
    if #errors == 0 then
      vim.notify('[orgplus] No unsaved Org changes.')
    end
    return
  end
  vim.notify(('[orgplus] saved %d org file%s'):format(saved, saved == 1 and '' or 's'))
end

return M
