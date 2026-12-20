-- Edits of Org documents share buffer ownership, undo and guarded writes.
-- The public OrgFile methods also refresh their parser after a temporary edit.
local Disk = require('orgmode.files.disk')
local Promise = require('orgmode.utils.promise')
local M = {}

-- bufnr(string) accepts patterns, so verify the path before treating a match
-- as an open destination (in particular, x.org and x.org_archive).
local function buffer_for(path)
  local buf = vim.fn.bufnr(path)
  if buf > 0 and vim.fn.resolve(vim.api.nvim_buf_get_name(buf)) == vim.fn.resolve(vim.fn.fnamemodify(path, ':p')) then
    return buf
  end
  return -1
end

local function verify(path, stamp)
  if Disk.current(path) ~= stamp then
    error(path .. ' changed on disk. Check the file and repeat the command.', 0)
  end
end

--- Automatic writes may run inside a non-nested autocmd or target an
--- archive with a non-Org extension, where BufWritePre does not run.
function M.write(bufnr, expected)
  local path = vim.api.nvim_buf_get_name(bufnr)
  expected = expected or vim.b[bufnr].orgplus_disk_stamp or Disk.current(path)
  verify(path, expected)
  vim.api.nvim_buf_call(bufnr, function()
    if require('orgmode.config').org_crypt_use_before_save then
      require('orgmode.org.crypt').before_save(bufnr)
    end
    -- Encryption can run an external process or wait for a prompt.
    verify(path, expected)
    -- Run after existing save hooks, which may themselves wait or touch
    -- the file. Remove the check even if an earlier hook aborts the write.
    local check = vim.api.nvim_create_autocmd('BufWritePre', {
      buffer = bufnr,
      callback = function()
        verify(path, expected)
      end,
    })
    local ok, err = pcall(vim.cmd, 'silent write')
    pcall(vim.api.nvim_del_autocmd, check)
    if not ok then
      error(err, 0)
    end
    if vim.bo[bufnr].modified then
      error('Write did not save ' .. vim.api.nvim_buf_get_name(bufnr), 0)
    end
  end)
end

--- Capture both sides of the source's state before a cross-file move.
--- Never delete by an old row number after a save hook or a sync changed it.
function M.watch_source(buf)
  local path = vim.api.nvim_buf_get_name(buf)
  local ok, err = Disk.guard(buf)
  if not ok then
    error(err, 0)
  end
  local stamp = Disk.current(path)
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  return function()
    if
      not vim.api.nvim_buf_is_loaded(buf)
      or vim.api.nvim_buf_get_name(buf) ~= path
      or vim.api.nvim_buf_get_changedtick(buf) ~= tick
      or Disk.current(path) ~= stamp
    then
      error('Saved a copy but the source changed during the write. Check both files.', 0)
    end
  end
end

--- A transfer may discard its source only after saving the destination.
--- Never save unrelated user edits as a side effect of a transfer.
function M.check_destination(filename)
  local buf = buffer_for(filename)
  if buf > 0 and vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified then
    error('Save unsaved changes in ' .. filename .. ' before filing there', 0)
  end
end

---@param filename string
local function temporary_window(filename)
  local created = buffer_for(filename) == -1
  local cur_win = vim.api.nvim_get_current_win()
  local was_loaded = false
  local bufnr = -1
  local win = -1
  local bufhidden = ''

  return {
    open = function()
      bufnr = vim.fn.bufadd(filename) or -1
      was_loaded = vim.api.nvim_buf_is_loaded(bufnr)
      vim.api.nvim_buf_set_var(bufnr, 'org_tmp_edit_window', true)
      win = vim.api.nvim_open_win(bufnr, true, {
        relative = 'editor',
        width = 1,
        -- Use height of 2 to resolve winbar issues
        height = 2,
        row = 99999,
        col = 99999,
        zindex = 1,
        style = 'minimal',
        focusable = false,
        hide = true,
      })
      if was_loaded then
        -- Closing the window must not unload a buffer that was already loaded, which would discard its unsaved edits
        bufhidden = vim.bo[bufnr].bufhidden
        vim.bo[bufnr].bufhidden = 'hide'
      else
        vim.api.nvim_set_option_value('swapfile', false, { buf = bufnr })
      end
    end,
    close = function(keep)
      if keep and vim.api.nvim_buf_is_loaded(bufnr) then
        -- A later edit cannot be rolled back with ours. Leave it recoverable.
        vim.bo[bufnr].bufhidden = 'hide'
        vim.bo[bufnr].buflisted = true
      end
      pcall(vim.api.nvim_buf_del_var, bufnr, 'org_tmp_edit_window')
      -- Autocmds that run while the window closes can raise. Their errors must not replace the result of
      -- the change, so the window close, the unload and the return to the previous window are protected.
      if created and not keep then
        -- A buffer that did not exist before holds only the change, so wiping it loses nothing else.
        -- silent! already keeps autocmd errors from raising.
        vim.cmd('silent! bwipeout! ' .. bufnr)
      else
        pcall(vim.api.nvim_win_close, win, true)
      end
      if vim.api.nvim_win_is_valid(win) then
        pcall(vim.api.nvim_win_call, win, function()
          vim.cmd('noautocmd close!')
        end)
      end
      if not created then
        if was_loaded and vim.api.nvim_buf_is_valid(bufnr) then
          vim.bo[bufnr].bufhidden = bufhidden
        end
        -- Closing the last window of a buffer can already unload or wipe it, depending on 'bufhidden'
        if not was_loaded and vim.api.nvim_buf_is_loaded(bufnr) and not vim.bo[bufnr].modified then
          pcall(vim.api.nvim_buf_delete, bufnr, { unload = true })
        end
      end
      if vim.api.nvim_win_is_valid(cur_win) then
        if not pcall(vim.api.nvim_set_current_win, cur_win) and vim.api.nvim_get_current_win() ~= cur_win then
          vim.cmd('noautocmd call nvim_set_current_win(' .. cur_win .. ')')
        end
      end
    end,
  }
end

---The undo state of the current buffer to go back to, or nil when it cannot be reached. After a buffer
---was unloaded, changenr() still returns the number of the last change before, although the undo
---tree is empty, and undoing to it fails.
---@return number | nil
local function current_undo_seq()
  local tree = vim.fn.undotree()
  if #tree.entries == 0 then
    return 0
  end
  local function contains(entries)
    for _, entry in ipairs(entries) do
      if entry.seq == tree.seq_cur or (entry.alt and contains(entry.alt)) then
        return true
      end
    end
    return false
  end
  if tree.seq_cur == 0 or contains(tree.entries) then
    return tree.seq_cur
  end
end

---Run an action on the current buffer and return a function that undoes its change. The function
---undoes nothing once anything else changed the buffer after the action returned, because an edit
---made while the action was still pending cannot be told apart from the action's own. It also undoes
---nothing when the state before the change is not in the undo tree.
---@param action fun(bufnr:integer):any
---@return boolean ok, any result, fun():boolean? undo, integer? edited_tick
local function run_undoable(action)
  local bufnr = vim.api.nvim_get_current_buf()
  -- Start a new undo block, so undoing the change cannot also undo edits made before it
  vim.bo[bufnr].undolevels = vim.bo[bufnr].undolevels
  local undo_seq = current_undo_seq()
  local tick = vim.api.nvim_buf_get_changedtick(bufnr)
  local ok, result = pcall(action, bufnr)
  local changedtick = vim.api.nvim_buf_is_loaded(bufnr) and vim.api.nvim_buf_get_changedtick(bufnr)
  local undo = function()
    if not vim.api.nvim_buf_is_loaded(bufnr) then
      return
    end
    if vim.api.nvim_buf_get_changedtick(bufnr) ~= changedtick then
      return true
    end
    if undo_seq and tick ~= changedtick then
      vim.api.nvim_buf_call(bufnr, function()
        vim.cmd('silent! undo ' .. undo_seq)
      end)
    end
  end
  -- A callback may defer the entire edit (for example a date picker).
  -- Once it has actually changed text, later typing must not be auto-saved.
  return ok, result, undo, tick ~= changedtick and changedtick or nil
end

--- Run the action in its file. An already modified buffer stays unsaved.
--- Snapshot before opening the window: read/enter hooks may edit the buffer.
---@param path string
---@param action fun(bufnr:integer):any
---@param opts? {stamp?:string, leave_open_unsaved?:boolean, planned?:string[]}
function M.run(path, action, opts)
  opts = opts or {}
  local agenda = vim.bo.filetype == 'orgagenda' and vim.api.nvim_get_current_buf()
  local buf = buffer_for(path)
  local loaded = buf > 0 and vim.api.nvim_buf_is_loaded(buf)
  local dirty = loaded and vim.bo[buf].modified
  local save = not dirty and not (loaded and opts.leave_open_unsaved)
  local stamp = opts.stamp or Disk.current(path)
  if save or opts.planned then
    verify(path, stamp)
    if loaded and (stamp ~= '' or vim.b[buf].orgplus_disk_stamp) then
      local ok, err = Disk.guard(buf)
      if not ok then
        error(err, 0)
      end
    end
  end

  local window
  if not loaded or buf ~= vim.api.nvim_get_current_buf() then
    window = temporary_window(path)
    local opened, err = pcall(window.open)
    if not opened then
      window.close()
      error(err, 0)
    end
  end
  buf = vim.api.nvim_get_current_buf()
  if buffer_for(path) ~= buf then
    if window then
      window.close()
    end
    error('Buffer changed while opening ' .. path, 0)
  end
  local ok, value, undo, edited_tick = run_undoable(function(target)
    if save or opts.planned then
      verify(path, stamp)
    end
    if opts.planned and not vim.deep_equal(M.lines(target), opts.planned) then
      error(path .. ' changed in the editor. Repeat the command.', 0)
    end
    return action(target)
  end)

  local function fail(err)
    local keep = undo()
    if window then
      window.close(keep)
    end
    error(err, 0)
  end
  if not ok then
    return fail(value)
  end

  return Promise.resolve(value):next(function(result)
    if save then
      local saved, err = pcall(function()
        if not vim.api.nvim_buf_is_loaded(buf) or buffer_for(path) ~= buf then
          error('Buffer closed or renamed during edit of ' .. path, 0)
        end
        if edited_tick and vim.api.nvim_buf_get_changedtick(buf) ~= edited_tick and vim.bo[buf].modified then
          error('Buffer changed during edit of ' .. path .. '. Check the unsaved changes.', 0)
        end
        if vim.bo[buf].modified then
          M.write(buf, stamp)
          if agenda then
            Disk.record_agenda_save(agenda, path, vim.b[buf].orgplus_disk_stamp)
          end
        end
      end)
      if not saved then
        return fail(err)
      end
    end
    if window then
      window.close()
    end
    return result
  end, fail)
end

--- Normalize the single empty line Neovim uses for an empty buffer.
function M.lines(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  if #lines == 1 and lines[1] == '' then
    return {}
  end
  return lines
end

--- Keep the lines and disk identity used to plan a change together.
--- Planning should not load every agenda file into a buffer.
function M.snapshot(path)
  local stamp = Disk.current(path)
  local buf = buffer_for(path)
  local loaded = buf > 0 and vim.api.nvim_buf_is_loaded(buf)
  local lines = loaded and M.lines(buf) or (stamp ~= '' and vim.fn.readfile(path) or {})
  if #lines == 1 and lines[1] == '' then
    lines = {}
  end
  return { path = path, stamp = stamp, planned = lines }
end

--- Apply a line transformation only to the version it was computed from.
--- Keep marks outside the edited range intact.
function M.replace(snapshot, lines, leave_open_unsaved)
  local old = snapshot.planned
  local first = 1
  while old[first] and old[first] == lines[first] do
    first = first + 1
  end
  local last, stop = #old, #lines
  if first > last and first > stop then
    return
  end
  while last >= first and stop >= first and old[last] == lines[stop] do
    last, stop = last - 1, stop - 1
  end
  M.run(snapshot.path, function(buf)
    vim.api.nvim_buf_set_lines(buf, first - 1, #old == 0 and -1 or last, true, vim.list_slice(lines, first, stop))
  end, { planned = old, stamp = snapshot.stamp, leave_open_unsaved = leave_open_unsaved }):wait()
end

return M
