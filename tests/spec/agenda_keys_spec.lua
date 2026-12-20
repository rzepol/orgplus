-- Emacs agenda keys added by orgplus.
local H = require('helpers')
local orgplus = require('orgplus')

local function text(bufnr)
  return table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), '\n') .. '\n'
end

local function open(path)
  vim.cmd('edit ' .. vim.fn.fnameescape(path))
  return vim.api.nvim_get_current_buf()
end

local function open_agenda(path)
  require('orgmode').files:load(true):wait(20000)
  require('orgmode.api.agenda').agenda({ span = 'week', from = '2027-01-04', org_agenda_files = { path } })
  H.ok(vim.wait(5000, function() return vim.bo.filetype == 'orgagenda' end, 20), 'agenda did not open')
end

local function press_save()
  local notify, message = vim.notify, nil
  vim.notify = function(msg) message = msg end
  local ok, err = pcall(vim.cmd, 'normal s')
  vim.notify = notify
  H.ok(ok, tostring(err))
  return message
end

local function complete_task(title)
  H.ok(vim.fn.search(title, 'w') > 0)
  vim.cmd('normal td')
  H.ok(vim.wait(5000, function()
    return vim.bo.filetype == 'orgagenda' and text(0):find('DONE ' .. title, 1, true) ~= nil
  end, 10), 'agenda did not show the completed task')
end

describe('agenda keys: save all org files', function()
  it('writes every modified org buffer and nothing else', function()
    local a, b, c = H.tmp_org('* A\n'), H.tmp_org('* B\n'), H.tmp_org('* C\n')
    local archive = H.tmp_org('* Z\n') .. '_archive'
    H.write(archive, '* Old\n')
    local txt = vim.fn.tempname() .. '.txt'
    H.write(txt, 'plain\n')
    local buf_a, buf_b, buf_c, buf_arch, buf_txt = open(a), open(b), open(c), open(archive), open(txt)
    vim.api.nvim_buf_set_lines(buf_a, -1, -1, false, { '* A2' })
    vim.api.nvim_buf_set_lines(buf_b, -1, -1, false, { '* B2' })
    vim.api.nvim_buf_set_lines(buf_arch, -1, -1, false, { '* Old2' })
    vim.api.nvim_buf_set_lines(buf_txt, -1, -1, false, { 'more' })
    local c_before = vim.uv.fs_stat(c).mtime
    local saved, errors = require('orgmode.files.disk').save_all()
    local txt_modified = vim.bo[buf_txt].modified
    local mods = { vim.bo[buf_a].modified, vim.bo[buf_b].modified, vim.bo[buf_c].modified, vim.bo[buf_arch].modified }
    vim.cmd('silent! %bwipeout!')
    H.eq(3, saved)
    H.eq({}, errors)
    H.eq('* A\n* A2\n', H.read(a))
    H.eq('* B\n* B2\n', H.read(b))
    H.eq('* Old\n* Old2\n', H.read(archive))
    H.eq('* C\n', H.read(c))
    H.eq(c_before, vim.uv.fs_stat(c).mtime) -- an unmodified file is not rewritten
    H.eq('plain\n', H.read(txt))
    H.eq(true, txt_modified)
    H.eq({ false, false, false, false }, mods)
  end)

  it('nothing modified saves nothing', function()
    open(H.tmp_org('* A\n'))
    local saved, errors = require('orgmode.files.disk').save_all()
    vim.cmd('silent! %bwipeout!')
    H.eq(0, saved)
    H.eq({}, errors)
  end)

  it('a buffer that cannot be written is reported; the others are still saved', function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    local gone, fine = dir .. '/gone.org', H.tmp_org('* Fine\n')
    H.write(gone, '* Gone\n')
    local buf_gone, buf_fine = open(gone), open(fine)
    vim.api.nvim_buf_set_lines(buf_gone, -1, -1, false, { '* edit' })
    vim.api.nvim_buf_set_lines(buf_fine, -1, -1, false, { '* edit' })
    vim.fn.delete(dir, 'rf') -- the directory disappears, so the write must fail
    local saved, errors = require('orgmode.files.disk').save_all()
    local still_modified = vim.bo[buf_gone].modified
    local kept = text(buf_gone)
    vim.cmd('silent! %bwipeout!')
    H.eq(1, saved)
    H.eq(1, #errors)
    H.ok(errors[1]:find('^gone.org: '), errors[1])
    H.eq(true, still_modified)
    H.eq('* Gone\n* edit\n', kept)
    H.eq('* Fine\n* edit\n', H.read(fine))
  end)

  for _, state in ipairs({ 'unloaded', 'unmodified', 'modified' }) do
    it('changes NEXT to DONE with `td` then `s` when the source buffer is ' .. state, function()
      local original = '* NEXT Dentist\n  SCHEDULED: <2027-01-05 Tue 09:00>\n'
      local path = H.tmp_org(original)
      local buf = state ~= 'unloaded' and open(path)
      if state == 'modified' then
        vim.api.nvim_buf_set_lines(buf, -1, -1, false, { '* Unsaved' })
      end
      open_agenda(path)
      complete_task('Dentist')
      local before = H.read(path)
      local stamp = require('orgmode.files.disk').current(path)
      local message = press_save()
      local after = H.read(path)
      local again = press_save()
      vim.cmd('silent! %bwipeout!')

      H.eq('[orgplus] saved 1 org file', message)
      H.eq('[orgplus] No unsaved Org changes.', again)
      H.ok(after:find('* DONE Dentist', 1, true), after)
      H.ok(after:find('State "DONE"', 1, true), after)
      if state == 'modified' then
        H.eq(original, before)
        H.ok(after:find('* Unsaved', 1, true), after)
      else
        H.eq(after, before)
        H.eq(stamp, require('orgmode.files.disk').current(path))
      end
    end)
  end

  it('counts repeated agenda edits once and includes a different modified file', function()
    local path = H.tmp_org('* NEXT Dentist\n  SCHEDULED: <2027-01-05 Tue>\n* NEXT Lunch\n  SCHEDULED: <2027-01-06 Wed>\n')
    local other = H.tmp_org('* Notes\n')
    local buf = open(other)
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, { 'New note' })
    open_agenda(path)
    complete_task('Dentist')
    complete_task('Lunch')
    local message = press_save()
    vim.cmd('silent! %bwipeout!')
    H.eq('[orgplus] saved 2 org files', message)
    H.ok(H.read(path):find('* DONE Dentist', 1, true))
    H.ok(H.read(path):find('* DONE Lunch', 1, true))
    H.eq('* Notes\nNew note\n', H.read(other))
  end)

  it('counts a file saved by an agenda action and then manually edited only once', function()
    local path = H.tmp_org('* NEXT Dentist\n  SCHEDULED: <2027-01-05 Tue>\n')
    local buf = open(path)
    open_agenda(path)
    complete_task('Dentist')
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, { '* More' })
    local message = press_save()
    vim.cmd('silent! %bwipeout!')
    H.eq('[orgplus] saved 1 org file', message)
    H.ok(H.read(path):find('* More', 1, true))
  end)

  it('reports a failed save even if the agenda saved that file earlier', function()
    local path = H.tmp_org('* NEXT Dentist\n  SCHEDULED: <2027-01-05 Tue>\n')
    local buf = open(path)
    open_agenda(path)
    complete_task('Dentist')
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, { '* More' })
    vim.bo[buf].readonly = true
    local message = press_save()
    local modified = vim.bo[buf].modified
    vim.cmd('silent! %bwipeout!')
    H.ok(message:find('[orgplus] not saved:', 1, true), message)
    H.ok(modified)
    H.ok(not H.read(path):find('* More', 1, true))
  end)

  it('does not confirm an earlier save after the file changed on disk', function()
    local path = H.tmp_org('* NEXT Dentist\n  SCHEDULED: <2027-01-05 Tue 09:00>\n')
    open_agenda(path)
    complete_task('Dentist')
    H.write(path, '* Changed elsewhere\n')
    local message = press_save()
    vim.cmd('silent! %bwipeout!')
    H.eq('[orgplus] No unsaved Org changes.', message)
    H.eq('* Changed elsewhere\n', H.read(path))
  end)

  it('`s` in the agenda saves, and leaves the agenda open and unchanged', function()
    local saved_config = vim.deepcopy(orgplus.config)
    orgplus.setup({ annotate = false, gcal = false, disk = false, holidays = false })
    local path = H.tmp_org('* Dentist\n  SCHEDULED: <2027-01-05 Tue 09:00>\n')
    local buf = open(path)
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, { '* Unsaved' })
    open_agenda(path)
    local agenda_before = text(0)
    local map = vim.fn.maparg('s', 'n', false, true)
    local message = press_save()
    local still_agenda, agenda_after = vim.bo.filetype == 'orgagenda', text(0)
    vim.cmd('silent! %bwipeout!')
    orgplus.config = saved_config
    H.eq(1, map.buffer)
    H.eq('* Dentist\n  SCHEDULED: <2027-01-05 Tue 09:00>\n* Unsaved\n', H.read(path))
    H.ok(still_agenda)
    H.eq(agenda_before, agenda_after)
    H.eq('[orgplus] saved 1 org file', message)
  end)

  it('the key is not mapped in ordinary org buffers', function()
    open(H.tmp_org('* A\n'))
    local map = vim.fn.maparg('s', 'n', false, true)
    vim.cmd('silent! %bwipeout!')
    H.ok(vim.tbl_isempty(map) or map.buffer ~= 1, 's is mapped in an org buffer')
  end)
end)
