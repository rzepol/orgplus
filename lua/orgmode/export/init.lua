local utils = require('orgmode.utils')
local config = require('orgmode.config')
local Menu = require('orgmode.ui.menu')

---@class OrgExport
local Export = {}

---@param cmd table
---@param on_success? function
---@param on_error? function
function Export._exporter(cmd, target, on_success, on_error)
  utils.echo_info('Exporting...')
  local output = {}
  local read_data = function(_, data, _)
    for _, i in ipairs(data) do
      if i and i ~= '' then
        table.insert(output, i)
      end
    end
  end
  vim.fn.jobstart(cmd, {
    on_stdout = read_data,
    on_stderr = read_data,
    on_exit = function(_, code, _)
      if code ~= 0 then
        if on_error then
          return on_error(output)
        end
        return utils.echo_error(string.format('Export error:\n%s', table.concat(output, '\n')))
      end

      if on_success then
        return on_success(output)
      end

      local menu = Menu:new({
        title = string.format('Exported to %s', target),
        prompt = 'Open?',
      })
      menu:add_separator({ length = 34 })
      menu:add_option({
        label = 'Yes',
        key = 'y',
        action = function()
          return vim.ui.open(target)
        end,
      })
      menu:add_option({ label = 'No', key = 'n' })
      return menu:open()
    end,
  })
end

---@param opts table
function Export.pandoc(opts)
  local file = utils.current_file_path()
  local target = vim.fn.fnamemodify(file, ':p:r') .. '.' .. opts.extension
  if vim.fn.executable('pandoc') ~= 1 then
    return utils.echo_error('pandoc executable not found. Make sure pandoc is in $PATH.')
  end

  local cmd = { 'pandoc', file, '-o', target }
  if opts.format then
    table.insert(cmd, '-t')
    table.insert(cmd, opts.format)
  end

  return Export._exporter(cmd, target)
end

---@param opts table
---@param skip_config? boolean
function Export.emacs(opts, skip_config)
  local file = utils.current_file_path()
  local target = vim.fn.fnamemodify(file, ':p:r') .. '.' .. opts.extension
  local emacs = config.emacs_config.executable_path
  local emacs_config_path = config.emacs_config.config_path
  if not emacs_config_path and not skip_config then
    local paths = {
      '~/.config/emacs/init.el',
      '~/.emacs.d/init.el',
      '~/.emacs.el',
    }
    for _, path in ipairs(paths) do
      if vim.uv.fs_stat(vim.fn.fnamemodify(path, ':p')) then
        emacs_config_path = vim.fn.fnamemodify(path, ':p')
        break
      end
    end
  end

  if vim.fn.executable(emacs) ~= 1 then
    return utils.echo_error('emacs executable not found. Make sure emacs is in $PATH.')
  end

  local cmd = {
    emacs,
    '-nw',
    '--batch',
  }

  if emacs_config_path and not skip_config then
    table.insert(cmd, '--load')
    table.insert(cmd, emacs_config_path)
  end

  table.insert(cmd, ('--visit=%s'):format(file))
  table.insert(cmd, ('--funcall=%s'):format(opts.command))

  return Export._exporter(cmd, target, nil, function(err)
    table.insert(err, '')
    table.insert(err, 'NOTE: Emacs export issues are most likely caused by bad or missing emacs configuration.')
    utils.echo_error(string.format('Export error:\n%s', table.concat(err, '\n')))
    if not skip_config then
      if vim.fn.input('Attempt to export again without a configuration file? [y/n]') == 'y' then
        return Export.emacs(opts, true)
      end
    end
  end)
end

Export.emacs_beamer = Export.emacs

---What the built-in exporter writes: the whole file or the entry at the
---cursor, a whole document or only its body. Changed from the export menu.
Export.scope = { subtree = false, body_only = false }

local backends = { org = 'org', odt = 'odt', texi = 'texinfo', man = 'man', html = 'html', md = 'md', tex = 'latex', txt = 'ascii', typ = 'typst' }

---Export lines with the built-in exporter.
---@param backend string Native document backend name
---@param lines string[]
---@param opts? table { filename, subtree (heading row), region (inclusive rows), visible_only, body_only, options, filters, evaluate }
---@return string text, table info
function Export.to_string(backend, lines, opts)
  opts = vim.tbl_extend('keep', opts or {}, { todo_keywords = Export._todo_keywords() })
  opts.format = backend
  -- A partial view may omit an inherited :eval restriction.
  if opts.region or opts.visible_only then
    opts.evaluate = false
  elseif opts.evaluate == nil then
    opts.evaluate = config.org_export_use_babel == true
  end
  if opts.region then
    opts.subtree = nil
  end
  if opts.visible_only then
    lines, opts.subtree = require('orgmode.export.filters').visible(lines, opts.subtree, opts.region)
  elseif opts.region then
    lines = vim.list_slice(lines, opts.region[1], opts.region[2])
  end
  local text, info = require('orgmode.export.' .. backend).export(lines, opts)
  return require('orgmode.export.filters').apply(opts, 'final_output', text, info), info
end

---The TODO keywords of the configuration, for files that declare none.
function Export._todo_keywords()
  local ok, keywords = pcall(function()
    local out = {}
    for _, keyword in ipairs(config:get_todo_keywords():all()) do
      out[keyword.value] = keyword.type == 'DONE'
    end
    return out
  end)
  return ok and next(keywords) and keywords or nil
end

---Ask whether to open a file that was written.
function Export._done(target, notes)
  local menu = Menu:new({
    title = string.format('Exported to %s%s', target, notes and ('\n' .. notes) or ''),
    prompt = 'Open?',
  })
  menu:add_separator({ length = 34 })
  menu:add_option({
    label = 'Yes',
    key = 'y',
    action = function()
      return vim.ui.open(target)
    end,
  })
  menu:add_option({ label = 'No', key = 'n' })
  return menu:open()
end

---Plain text with the characters of Latin-1 or of UTF-8 (Emacs: the `l`
---and `u` entries of the plain text menu).
function Export.native_latin1(opts)
  return Export.native(vim.tbl_extend('force', opts, { charset = 'latin1' }))
end

function Export.native_utf8(opts)
  return Export.native(vim.tbl_extend('force', opts, { charset = 'utf-8' }))
end

---Export the current buffer with the built-in exporter and write the file.
---@param opts { extension: string, backend?: string, quiet?: boolean, charset?: string }
---@return string|nil target
function Export.native(opts)
  local backend = opts.backend or backends[opts.extension]
  local file = vim.api.nvim_buf_get_name(0)
  if file == '' then
    return utils.echo_error('Save the buffer in a file before exporting it')
  end
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local subtree
  if Export.scope.subtree and not opts.selection then
    for row = vim.api.nvim_win_get_cursor(0)[1], 1, -1 do
      if lines[row]:match('^%*+%s') then
        subtree = row
        break
      end
    end
    if not subtree then
      return utils.echo_error('The cursor is not in an entry')
    end
  end
  if opts.selection then lines = opts.selection end
  local ok, text, info = pcall(Export.to_string, backend, lines, {
    visible_only = not opts.selection and Export.scope.visible_only,
    evaluate = not opts.selection and (opts.evaluate == true or (opts.evaluate == nil and config.org_export_use_babel == true)),
    filters = opts.filters,
    filename = file,
    subtree = subtree,
    body_only = Export.scope.body_only,
    charset = opts.charset,
  })
  if not ok then
    return utils.echo_error('Export error: ' .. tostring(text))
  end
  local name = info.keywords.EXPORT_FILE_NAME
  local target
  if name and name ~= '' then
    name = vim.fn.expand(name)
    if not name:match('^/') then
      name = vim.fn.fnamemodify(file, ':p:h') .. '/' .. name
    end
    target = name:match('%.' .. vim.pesc(opts.extension) .. '$') and name or (name .. '.' .. opts.extension)
  else
    local suffix = backend == 'org' and '.export.org' or ('.' .. opts.extension)
    target = vim.fn.fnamemodify(file, ':p:r') .. suffix
  end
  local source, existing = vim.uv.fs_stat(file), vim.uv.fs_stat(target)
  if
    vim.fs.normalize(target) == vim.fs.normalize(file)
    or (existing and source and source.dev == existing.dev and source.ino == existing.ino)
  then
    return utils.echo_error('Export would overwrite the source file')
  end
  local handle, err = io.open(target, 'wb')
  if not handle then
    return utils.echo_error('Export error: ' .. tostring(err))
  end
  local written, problem = handle:write(text)
  local closed, close_error = handle:close()
  if not written or not closed then
    return utils.echo_error('Export error: ' .. tostring(problem or close_error))
  end
  local notes
  if #info.broken > 0 and not info.options['broken-links'] then
    notes = ('%d link%s point nowhere: %s'):format(#info.broken, #info.broken == 1 and '' or 's', table.concat(info.broken, ', '))
  end
  -- what a Typst export could not carry over
  if info.typst_notes and #info.typst_notes > 0 then
    notes = (notes and (notes .. '\n') or '') .. table.concat(info.typst_notes, '\n')
  end
  if info.cite and info.cite.typst and info.cite.unknown then
    notes = (notes and (notes .. '\n') or '') .. 'No entry in the bibliography for: ' .. table.concat(info.cite.unknown, ', ')
  end
  if opts.quiet then
    return target, notes
  end
  Export._done(target, notes)
  return target
end

---The command that makes a PDF of a Typst file, or nil and why not.
---The root is the whole file system, so that a picture or bibliography
---outside the directory of the document can be read.
---@param typ string path of the .typ file
---@param target string path of the PDF
---@return string[]|nil command, string? reason
function Export._typst_command(typ, target)
  local program = config.org_typst_command or 'typst'
  if vim.fn.executable(program) ~= 1 then
    return nil, ('%s is not installed'):format(program)
  end
  return { program, 'compile', '--root', '/', typ, target }
end

---Write the Typst file with the built-in exporter, then make a PDF of it
---with the Typst installed on the machine.
function Export.native_typst_pdf(opts)
  local body_only = Export.scope.body_only
  Export.scope.body_only = false
  local typ, notes = Export.native({ extension = 'typ', quiet = true, selection = opts and opts.selection, backend = opts and opts.backend })
  Export.scope.body_only = body_only
  if not typ then
    return
  end
  local target = typ:gsub('%.typ$', '.pdf')
  local command, reason = Export._typst_command(typ, target)
  if not command then
    return utils.echo_error(('%s. The Typst file is %s'):format(reason, typ))
  end
  return Export._exporter(command, target, function()
    if opts and opts.on_done then
      return opts.on_done(target)
    end
    Export._done(target, notes)
  end, function(output)
    utils.echo_error(('Export error: typst failed on %s\n%s'):format(typ, table.concat(vim.list_slice(output, 1, 20), '\n')))
    if opts and opts.on_done then
      opts.on_done(nil)
    end
  end)
end

---The agenda files, as paths. Tests replace it.
Export._agenda_files = function()
  local out = {}
  for _, path in ipairs(require('orgmode').files:filenames()) do
    if not path:match('_archive$') then
      table.insert(out, path)
    end
  end
  return out
end

local function write_ics(target, text)
  local handle, err = io.open(target, 'wb')
  if not handle then
    return false, tostring(err)
  end
  handle:write(require('orgmode.export.icalendar').for_file(text))
  handle:close()
  return true
end

local function count_of(text)
  local _, events = text:gsub('\nBEGIN:VEVENT', '')
  local _, tasks = text:gsub('\nBEGIN:VTODO', '')
  return ('%d event%s, %d task%s'):format(events, events == 1 and '' or 's', tasks, tasks == 1 and '' or 's')
end

---Write the calendar of one org file next to it, as name.ics.
---@param file string path of the org file
---@param lines string[]
---@return string|nil target, string summary_or_error, string[] notes
function Export._ics_of(file, lines)
  local Ics = require('orgmode.export.icalendar')
  local ok, text, _, notes = pcall(Ics.export, lines, { filename = file, todo_keywords = Export._todo_keywords() })
  if not ok then
    return nil, tostring(text), {}
  end
  local target = vim.fn.fnamemodify(file, ':p:r') .. '.ics'
  local written, err = write_ics(target, text)
  if not written then
    return nil, err, {}
  end
  return target, count_of(text), notes or {}
end

---Export the current buffer to an iCalendar file (Emacs:
---org-icalendar-export-to-ics).
---@param opts? { quiet?: boolean }
---@return string|nil target
function Export.icalendar(opts)
  opts = opts or {}
  local file = vim.api.nvim_buf_get_name(0)
  if file == '' then
    return utils.echo_error('Save the buffer in a file before exporting it')
  end
  local target, summary, notes = Export._ics_of(file, vim.api.nvim_buf_get_lines(0, 0, -1, false))
  if not target then
    return utils.echo_error('Export error: ' .. summary)
  end
  local text = summary .. (#notes > 0 and ('\n' .. table.concat(notes, '\n')) or '')
  if opts.quiet then
    return target, text
  end
  Export._done(target, text)
  return target
end

---Export every agenda file to an iCalendar file of its own (Emacs:
---org-icalendar-export-agenda-files).
---@return string[] targets
function Export.icalendar_agenda_files()
  local targets, problems = {}, {}
  for _, file in ipairs(Export._agenda_files()) do
    local ok, lines = pcall(vim.fn.readfile, file)
    local target, summary = nil, 'cannot be read'
    if ok then
      target, summary = Export._ics_of(file, lines)
    end
    if target then
      table.insert(targets, target)
    else
      table.insert(problems, ('%s: %s'):format(file, summary))
    end
  end
  utils.echo_info(('%d iCalendar file%s written'):format(#targets, #targets == 1 and '' or 's'))
  if #problems > 0 then
    utils.echo_error('Not exported:\n' .. table.concat(problems, '\n'))
  end
  return targets
end

---Export all agenda files into one iCalendar file (Emacs:
---org-icalendar-combine-agenda-files). Where: `org_icalendar_combined_agenda_file`.
---@param opts? { quiet?: boolean }
---@return string|nil target
function Export.icalendar_combine(opts)
  opts = opts or {}
  local Ics = require('orgmode.export.icalendar')
  local settings = Ics.settings()
  local target = vim.fn.fnamemodify(vim.fn.expand(settings.combined_agenda_file), ':p')
  local ok, text, notes = pcall(Ics.combine, Export._agenda_files(), { todo_keywords = Export._todo_keywords() })
  if not ok then
    return utils.echo_error('Export error: ' .. tostring(text))
  end
  local written, err = write_ics(target, text)
  if not written then
    return utils.echo_error('Export error: ' .. err)
  end
  local summary = count_of(text) .. (#notes > 0 and ('\n' .. table.concat(notes, '\n')) or '')
  if opts.quiet then
    return target, summary
  end
  Export._done(target, summary)
  return target
end

---The command that makes a PDF of a LaTeX file, or nil and why not.
---@param tex string path of the .tex file
---@param compiler string pdflatex, xelatex or lualatex
---@return string[]|nil command, string? reason
function Export._pdf_command(tex, compiler)
  local dir = vim.fn.fnamemodify(tex, ':h')
  if vim.fn.executable('latexmk') == 1 then
    local flag = ({ pdflatex = '-pdf', xelatex = '-xelatex', lualatex = '-lualatex' })[compiler] or '-pdf'
    return { 'latexmk', flag, '-f', '-interaction=nonstopmode', '-output-directory=' .. dir, tex }
  end
  if vim.fn.executable(compiler) == 1 then
    -- twice, for the table of contents and the references
    local once = ('%s -interaction=nonstopmode -output-directory=%s %s'):format(compiler, vim.fn.shellescape(dir), vim.fn.shellescape(tex))
    return { 'sh', '-c', once .. ' && ' .. once }
  end
  return nil, ('Neither latexmk nor %s is installed'):format(compiler)
end

---Write the LaTeX file with the built-in exporter, then make a PDF of it
---with the LaTeX installed on the machine.
function Export.native_pdf(opts)
  local body_only = Export.scope.body_only
  Export.scope.body_only = false
  local tex, notes = Export.native({ extension = 'tex', quiet = true, selection = opts and opts.selection, backend = opts and opts.backend })
  Export.scope.body_only = body_only
  if not tex then
    return
  end
  local compiler = 'pdflatex'
  for _, line in ipairs(vim.fn.readfile(tex, '', 3)) do
    compiler = line:match('^%% Intended LaTeX compiler: (%S+)') or compiler
  end
  local command, reason = Export._pdf_command(tex, compiler)
  if not command then
    return utils.echo_error(('%s. The LaTeX file is %s'):format(reason, tex))
  end
  local target = tex:gsub('%.tex$', '.pdf')
  return Export._exporter(command, target, function()
    if opts and opts.on_done then
      return opts.on_done(target)
    end
    Export._done(target, notes)
  end, function(output)
    utils.echo_error(('Export error: %s failed. See %s\n%s'):format(command[1], (tex:gsub('%.tex$', '.log')), table.concat(vim.list_slice(output, math.max(#output - 8, 1)), '\n')))
    if opts and opts.on_done then
      opts.on_done(nil)
    end
  end)
end

---A presentation: the LaTeX file of the class beamer.
function Export.native_beamer(opts)
  return Export.native(vim.tbl_extend('force', opts or {}, { extension = 'tex', backend = 'beamer' }))
end

---A presentation as a PDF.
function Export.native_beamer_pdf(opts)
  return Export.native_pdf(vim.tbl_extend('force', opts or {}, { backend = 'beamer' }))
end

---Slides: a Typst file with a page for each frame.
function Export.native_typst_slides(opts)
  return Export.native(vim.tbl_extend('force', opts or {}, { extension = 'typ', backend = 'typst_slides' }))
end

---Slides as a PDF.
function Export.native_typst_slides_pdf(opts)
  return Export.native_typst_pdf(vim.tbl_extend('force', opts or {}, { backend = 'typst_slides' }))
end

function Export.prompt(selection)
  local keys = {
    native_beamer = 'B',
    native_beamer_pdf = 'B',
    emacs = 'e',
    emacs_beamer = 'b',
    pandoc = 'p',
    native = 'n',
    native_pdf = 'n',
    native_latin1 = 'l',
    native_utf8 = 'u',
    native_typst_pdf = 'p',
    native_typst_slides = 's',
    native_typst_slides_pdf = 'S',
  }

  local submenu = function(key, label, extension, exporters)
    local commands = {}

    local exporters_names = {}

    if selection then
      exporters.emacs, exporters.emacs_beamer, exporters.pandoc = nil, nil, nil
    end
    for name, opts in utils.sorted_pairs(exporters) do
      table.insert(exporters_names, name)

      opts.extension = extension
      if name:match('^native') then opts.selection = selection end

      local exporter_label = name
      if name == 'native_beamer' or name == 'native_beamer_pdf' then
        exporter_label = name == 'native_beamer' and 'native Beamer presentation (built in)' or 'native Beamer presentation (built in, then the LaTeX on this machine)'
      elseif name == 'native_latin1' or name == 'native_utf8' then
        exporter_label = name == 'native_utf8' and 'native, with UTF-8 characters (built in)' or 'native, with Latin-1 characters (built in)'
      elseif name == 'native_typst_slides' or name == 'native_typst_slides_pdf' then
        exporter_label = name == 'native_typst_slides' and 'slides (built in)' or 'slides as PDF (built in, then the Typst on this machine)'
      elseif name == 'native_typst_pdf' then
        exporter_label = 'PDF: native (built in, then the Typst on this machine)'
      elseif name == 'native' or name == 'native_pdf' then
        exporter_label = name == 'native' and 'native (built in)' or 'native (built in, then the LaTeX on this machine)'
      elseif opts.command then
        exporter_label = string.format('%s (%s)', name, opts.command)
      else
        exporter_label = name
      end

      table.insert(commands, {
        label = exporter_label,
        key = keys[name],
        action = function()
          return Export[name](opts)
        end,
      })
    end

    table.sort(commands, function(lhs, rhs)
      return lhs.label < rhs.label
    end)

    table.sort(exporters_names, function(lhs, rhs)
      return lhs < rhs
    end)

    local action
    if #commands > 1 then
      action = function()
        Menu:new({
          title = label .. ' via',
          items = commands,
          prompt = label .. ' via',
        }):open()
      end

      table.insert(commands, {
        label = 'quit',
        key = 'q',
      })
    else
      action = commands[1].action
    end

    return {
      label = string.format('%s (%s)', label, table.concat(exporters_names, '/')),
      key = key,
      action = action,
    }
  end

  local opts = {
    submenu('o', 'Export to OpenDocument Text', 'odt', { native = {} }),
    submenu('O', 'Export to Org', 'org', { native = {} }),
    submenu('x', 'Export to Texinfo', 'texi', { native = {} }),
    submenu('M', 'Export to a man page', 'man', { native = {} }),
    submenu('h', 'Export to HTML file', 'html', {
      native = {},
      emacs = {
        command = 'org-html-export-to-html',
      },
      pandoc = {},
    }),
    submenu('l', 'Export to LaTex file', 'tex', {
      native = {},
      native_beamer = {},
      emacs = {
        command = 'org-latex-export-to-latex',
      },
      emacs_beamer = {
        command = 'org-beamer-export-to-latex',
      },
      pandoc = {},
    }),
    submenu('p', 'Export to PDF file', 'pdf', {
      native_pdf = {},
      native_beamer_pdf = {},
      emacs = {
        command = 'org-latex-export-to-pdf',
      },
      emacs_beamer = {
        command = 'org-beamer-export-to-pdf',
      },
      pandoc = {},
    }),
    submenu('m', 'Export to Markdown file', 'md', {
      native = {},
      emacs = {
        command = 'org-md-export-to-markdown',
      },
      pandoc = {
        format = 'gfm',
      },
    }),
    submenu('t', 'Export to plain text file', 'txt', {
      native = {},
      native_latin1 = {},
      native_utf8 = {},
      emacs = {
        command = 'org-ascii-export-to-ascii',
      },
    }),
    submenu('y', 'Export to Typst file', 'typ', {
      native = {},
      native_typst_pdf = {},
      native_typst_slides = {},
      native_typst_slides_pdf = {},
    }),
    {
      label = 'Export to iCalendar file (native)',
      key = 'i',
      action = function()
        Menu:new({
          title = 'Export to iCalendar',
          prompt = 'Export to iCalendar',
          items = {
            { label = 'This file, to a file of the same name ending in .ics', key = 'f', action = function()
              return Export.icalendar()
            end },
            { label = 'Every agenda file, each to its own .ics', key = 'a', action = function()
              return Export.icalendar_agenda_files()
            end },
            { label = 'All agenda files into one calendar', key = 'c', action = function()
              return Export.icalendar_combine()
            end },
            { label = 'quit', key = 'q' },
          },
        }):open()
      end,
    },
  }

  table.insert(opts, {
    label = 'Publish (the projects of org_publish_project_alist)',
    key = 'P',
    action = function()
      local Publish = require('orgmode.export.publish')
      Menu:new({
        title = 'Publish',
        prompt = 'Publish',
        items = {
          { label = 'This file', key = 'f', action = function()
            return Publish.current_file()
          end },
          { label = 'The project of this file', key = 'p', action = function()
            return Publish.current_project()
          end },
          { label = 'Choose a project', key = 'x', action = function()
            return Publish.choose()
          end },
          { label = 'All projects', key = 'a', action = function()
            return Publish.all()
          end },
          { label = 'This file, even when it did not change', key = 'F', action = function()
            return Publish.current_file({ force = true })
          end },
          { label = 'The project of this file, every file again', key = 'R', action = function()
            return Publish.current_project({ force = true })
          end },
          { label = 'All projects, every file again', key = 'A', action = function()
            return Publish.all({ force = true })
          end },
          { label = 'quit', key = 'q' },
        },
      }):open()
    end,
  })

  if selection then
    opts = vim.tbl_filter(function(item)
      return item.key ~= 'i' and item.key ~= 'P'
    end, opts)
  end
  if not selection and not vim.tbl_isempty(config.org_custom_exports) then
    for key, data in utils.sorted_pairs(config.org_custom_exports) do
      table.insert(opts, {
        key = key,
        label = data.label,
        action = function()
          return data.action(Export._exporter)
        end,
      })
    end
  end

  if not selection then
    table.insert(opts, {
      label = ('Visible lines only (%s)'):format(Export.scope.visible_only and 'on' or 'off'),
      key = 'v',
      action = function()
        Export.scope.visible_only = not Export.scope.visible_only
        return Export.prompt(selection)
      end,
    })
    table.insert(opts, {
      label = ('Scope of the built-in exporter: %s (switch)'):format(Export.scope.subtree and 'the entry at the cursor' or 'the whole file'),
      key = 's',
      action = function()
        Export.scope.subtree = not Export.scope.subtree
        return Export.prompt(selection)
      end,
    })
  end
  table.insert(opts, {
    label = ('Built-in exporter writes: %s (switch)'):format(Export.scope.body_only and 'the body only' or 'a whole document'),
    key = 'b',
    action = function()
      Export.scope.body_only = not Export.scope.body_only
      return Export.prompt(selection)
    end,
  })
  table.insert(opts, { label = 'quit', key = 'q' })
  table.insert(opts, { icon = ' ', length = 1 })

  return Menu:new({
    title = selection and 'Export options (selection for native documents)' or 'Export options',
    items = opts,
    prompt = 'Export command',
  }):open()
end

return Export
