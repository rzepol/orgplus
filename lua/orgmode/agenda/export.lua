-- Agenda snapshots use only rows of the rendered view, never the full
-- source files (which may contain filtered entries and private notes).
local M = {}

local function calendar(rows, title)
  local ical = require('orgmode.export.icalendar')
  local out, seen = {}, {}
  local stamp = os.date('!%Y%m%dT%H%M%SZ')
  for _, row in ipairs(rows) do
    local meta, ref = row.metadata or {}, row.headline_ref
    local item, diary = meta.agenda_item, meta.diary
    local date = item and item.real_date or diary and (diary.time or meta.agenda_day_extra)
    local summary = diary and diary.shown or ref and ref.title
    if summary and (not item or not item.log or item.diary_kind) then
      local kind = date and 'VEVENT' or 'VTODO'
      local source = diary and { diary.filename, diary.line } or { ref.filename, ref.id or ref.start_line }
      local uid = vim.fn.sha256(vim.json.encode({ source, kind, date and date.timestamp })) .. '@orgplus'
      if not seen[uid] then
        seen[uid] = true
        table.insert(out, 'BEGIN:' .. kind)
        table.insert(out, 'UID:' .. uid)
        table.insert(out, 'DTSTAMP:' .. stamp)
        if date then
          if date:has_time() then
            table.insert(out, os.date('DTSTART:%Y%m%dT%H%M%S', date.timestamp))
            if date.timestamp_end and date.timestamp_end > date.timestamp then
              table.insert(out, os.date('DTEND:%Y%m%dT%H%M%S', date.timestamp_end))
            end
          else
            table.insert(out, os.date('DTSTART;VALUE=DATE:%Y%m%d', date.timestamp))
          end
        end
        table.insert(out, 'SUMMARY:' .. ical.cleanup(summary:gsub('\r', '')))
        table.insert(out, 'END:' .. kind)
      end
    end
  end
  return ical.calendar(title, 'Orgplus', ical.zone({}), '', table.concat(out, '\n')):gsub('\n', '\r\n')
end

local function print_view(lines, format, output)
  local dir = vim.fn.tempname()
  assert(vim.fn.mkdir(dir, '', 448) == 1, 'Could not create print directory')
  local function run(args)
    local result = vim.system(args, { cwd = dir }):wait(30000)
    assert(result.code == 0, result.stderr or (args[1] .. ' failed'))
  end
  local ok, err = pcall(function()
    -- Agenda text is input data, never part of the Typst program.
    assert(vim.fn.writefile(lines, dir .. '/agenda.txt') == 0)
    assert(vim.fn.writefile({
      '#set page(paper: "a4", flipped: true, margin: 12mm)',
      '#set text(size: 8pt)',
      '#raw(read("agenda.txt"), block: true)',
    }, dir .. '/agenda.typ') == 0)
    run({ 'typst', 'compile', 'agenda.typ', 'agenda.pdf' })
    if format == 'ps' then
      run({ 'pdftops', 'agenda.pdf', 'agenda.ps' })
    end
    assert(vim.uv.fs_copyfile(dir .. '/agenda.' .. format, output))
  end)
  vim.fn.delete(dir, 'rf')
  if not ok then
    error(err, 0)
  end
end

---Text, Org and HTML snapshots.
---@param lines string[]
---@param file string
---@param title? string
---@return string[]
function M.as_file_lines(lines, file, title)
  if file:lower():match('%.org$') then
    local out = { '#+TITLE: ' .. (title or 'Agenda'), '' }
    for _, line in ipairs(lines) do
      table.insert(out, ': ' .. line)
    end
    return out
  end
  if not file:lower():match('%.html?$') then
    return lines
  end
  local function escape(text)
    return (text:gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;'))
  end
  local out = {
    '<!DOCTYPE html>',
    '<html>',
    '<head>',
    '<meta charset="utf-8">',
    '<title>' .. escape(title or lines[1] or 'Agenda') .. '</title>',
    '</head>',
    '<body>',
    '<pre>',
  }
  for _, line in ipairs(lines) do
    table.insert(out, escape(line))
  end
  vim.list_extend(out, { '</pre>', '</body>', '</html>' })
  return out
end

function M.write(name, text, rows)
  local format = vim.fn.fnamemodify(name, ':e'):lower()
  local settings = require('orgmode.config').org_agenda_exporter_settings[format] or {}
  local title = (settings.title or 'Agenda'):gsub('[\r\n]', ' ')
  local lines, visible = {}, {}
  for i, line in ipairs(text) do
    local row = rows[i]
    local meta = row and row.metadata or {}
    if
      not (settings.include_grid == false and meta.date or settings.include_entry_text == false and meta.entry_text)
    then
      table.insert(lines, line)
      if row then
        table.insert(visible, row)
      end
    end
  end

  -- Stage in the destination directory so conversion errors leave an
  -- earlier export intact, even when the temp directory is on another disk.
  local fd, tmp = assert(vim.uv.fs_mkstemp(name .. '.XXXXXX'))
  vim.uv.fs_close(fd)
  local ok, err = pcall(function()
    if format == 'pdf' or format == 'ps' then
      print_view(lines, format, tmp)
    elseif format == 'ics' then
      local data = calendar(visible, title)
      assert(vim.fn.writefile(vim.split(data, '\n', { plain = true }), tmp, 'b') == 0)
    else
      assert(vim.fn.writefile(M.as_file_lines(lines, name, settings.title and title), tmp) == 0)
    end
    assert(vim.uv.fs_rename(tmp, name))
  end)
  if not ok then
    vim.uv.fs_unlink(tmp)
    error(err, 0)
  end
end

return M
