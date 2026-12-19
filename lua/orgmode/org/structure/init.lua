-- Document structure commands: subtree copy and
-- paste, sorting, narrowing, sparse trees, list bullets, heading numbers,
-- startup visibility and inline tasks. The keys are in
-- lua/orgmode/config/defaults.lua; each command is a function here.
local M = {}

local outline = require('orgmode.files.outline')

--- Options, from require('orgplus').setup:
---   inline_tasks  false, true or the number of stars an inline task starts at
---   numbering     false, true (number every file) or a table for structure.num
---   bullets       true, false or the list of bullet characters, one per level
---   linebreak     wrap long lines between words, indented like their start
---@param opts? { inline_tasks?: boolean | integer, numbering?: boolean | table, tags_column?: integer, bullets?: boolean | string[], linebreak?: boolean }
function M.setup(opts)
  opts = opts or {}
  if opts.inline_tasks ~= nil then
    outline.config.inline_min_level = opts.inline_tasks == true and 15 or opts.inline_tasks
  end
  if opts.tags_column then
    outline.config.tags_column = opts.tags_column
  end
  local num = require('orgmode.org.structure.num')
  if type(opts.numbering) == 'table' then
    num.config = vim.tbl_extend('force', num.config, { startup = true }, opts.numbering)
  elseif opts.numbering ~= nil then
    num.config.startup = opts.numbering
  end
  local bullets = require('orgmode.org.structure.bullets')
  if type(opts.bullets) == 'table' then
    bullets.config = { startup = true, symbols = opts.bullets }
  elseif opts.bullets ~= nil then
    bullets.config.startup = opts.bullets
  end
  if opts.linebreak ~= nil then
    M.linebreak = opts.linebreak
  end
  vim.api.nvim_set_hl(0, 'OrgSparseMatch', { link = 'Search', default = true })
end

-- Break long lines between words and indent the continuation (Emacs:
-- visual-line-mode). Whether lines wrap at all stays the user's 'wrap'.
M.linebreak = false

--- Called for every org buffer once its options are set (ftplugin/org.lua).
function M.attach(buf)
  local ok, config = pcall(require, 'orgmode.config')
  if ok and config.org_tags_column then
    outline.config.tags_column = config.org_tags_column
  end
  vim.api.nvim_set_hl(0, 'OrgSparseMatch', { link = 'Search', default = true })
  vim.opt_local.foldexpr = 'v:lua.require("orgmode.org.structure.inlinetask").foldexpr()'
  local startup = require('orgmode.org.structure.visibility').apply(buf)
  local num = require('orgmode.org.structure.num')
  local numbered = startup.num
  if numbered == nil then
    numbered = num.config.startup
  end
  if numbered then
    num.enable(buf)
  end
  if vim.bo[buf].buftype == '' then
    require('orgmode.org.links.radio').attach(buf)
  end
  if require('orgmode.org.structure.bullets').config.startup and vim.bo[buf].buftype == '' then
    require('orgmode.org.structure.bullets').enable(buf)
  end
  if vim.bo[buf].buftype == '' and require('orgmode.org.structure.table_shrink').wanted_at_startup(buf) then
    require('orgmode.org.structure.table_shrink').shrink_all(buf)
  end
  if require('orgmode.config').org_startup_with_inline_images and vim.bo[buf].buftype == '' then
    local images = require('orgmode.org.structure.images')
    if images.available() then
      images.enable(buf)
    end
  end
  if require('orgmode.config').org_startup_with_latex_preview and vim.bo[buf].buftype == '' then
    if require('orgmode.org.structure.images').available() then
      require('orgmode.org.structure.preview').enable(buf)
    end
  end
  if require('orgmode.config').org_pretty_entities and vim.bo[buf].buftype == '' then
    require('orgmode.org.structure.pretty').enable(buf)
  end
  if require('orgmode.config').org_display_custom_times and vim.bo[buf].buftype == '' then
    require('orgmode.org.structure.custom_time').enable(buf)
  end
  if M.linebreak then
    vim.opt_local.linebreak = true
    vim.opt_local.breakindent = true
  end
  return startup
end

--- A table command at the cursor: 'move_column' -1, 'insert_row', ...
--- Does nothing outside a table.
function M.table(operation, ...)
  require('orgmode.org.structure.table').edit(operation, ...)
end

--- Work out the formulas of the table at the cursor (`#+TBLFM:`).
function M.table_recalculate()
  if not require('orgmode.org.structure.formula').recalculate() then
    vim.notify('[orgplus] the cursor is not at a table', vim.log.levels.WARN)
  end
end

--- Set the formula of the column or the field at the cursor.
---@param kind 'column' | 'field'
function M.table_formula(kind)
  if not require('orgmode.org.structure.formula').set_formula(kind) then
    vim.notify('[orgplus] the cursor is not in a table', vim.log.levels.WARN)
  end
end

function M.create_table(size)
  require('orgmode.org.structure.table').create(size)
end

function M.toggle_latex_preview()
  require('orgmode.org.structure.preview').toggle()
end

function M.toggle_inline_images()
  require('orgmode.org.structure.images').toggle()
end

function M.toggle_pretty_entities()
  require('orgmode.org.structure.pretty').toggle()
end

function M.toggle_custom_time()
  require('orgmode.org.structure.custom_time').toggle()
end

function M.toggle_bullets()
  require('orgmode.org.structure.bullets').toggle()
end

function M.copy_subtree()
  require('orgmode.org.structure.subtree').copy()
end

function M.cut_subtree()
  require('orgmode.org.structure.subtree').cut()
end

---@param mode 'before' | 'after' | 'child'
function M.paste_subtree(mode)
  require('orgmode.org.structure.subtree').put(mode or 'after')
end

function M.sort(type)
  local tables = require('orgmode.org.structure.table')
  if tables.at_cursor() then
    return tables.sort_at_cursor(type)
  end
  require('orgmode.org.structure.sort').sort(type)
end

function M.toggle_narrow()
  require('orgmode.org.structure.narrow').toggle()
end

function M.toggle_narrow_element()
  require('orgmode.org.structure.narrow').toggle_element()
end

function M.sparse_tree(kind, arg)
  require('orgmode.org.structure.sparse').sparse_tree(kind, arg)
end

--- Lines to list items and back.
function M.toggle_item()
  require('orgmode.org.structure.list').toggle_item()
end

--- Give list items a checkbox, or take it away.
function M.toggle_checkbox_presence()
  require('orgmode.org.structure.list').toggle_checkbox_presence()
end

--- Count again for every heading of the buffer that has a counter
-- (Emacs: C-u C-c #, org-update-statistics-cookies).
---@return integer changed how many headings got another count
function M.update_cookies()
  local files = require('orgmode').files
  local total = #files:get_current_file():get_headlines_including_archived()
  local changed = 0
  for index = 1, total do
    -- the file is read again each time: a changed line moves what follows
    local headline = files:get_current_file():get_headlines_including_archived()[index]
    if not headline then
      break
    end
    local row = headline:get_range().start_line
    local before = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1]
    -- a counter counts the TODO entries below when there are some and the
    -- entry has no boxes of its own, or when COOKIE_DATA says so
    local data = (headline:get_property('COOKIE_DATA') or ''):lower()
    local counts_todo = data:find('todo') ~= nil
    if not counts_todo and not data:find('checkbox') and select(2, headline:_count_checkboxes(false)) == 0 then
      for _, child in ipairs(headline:get_child_headlines()) do
        if child:get_todo() ~= nil then
          counts_todo = true
          break
        end
      end
    end
    if counts_todo then
      headline:update_todo_cookie()
    else
      headline:_update_own_cookie()
    end
    if vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] ~= before then
      changed = changed + 1
    end
  end
  require('orgmode.utils').echo_info(('%d heading counter%s updated'):format(changed, changed == 1 and '' or 's'))
  return changed
end

-- A block (`#+begin_src` ...) at the cursor or around the selection.
---@param kind? string
function M.insert_block(kind)
  require('orgmode.org.structure.block').insert(kind)
end

--- A new footnote after the cursor, with its definition in the Footnotes section.
function M.footnote_new()
  require('orgmode.org.structure.footnote').new()
end

--- Column view of the entry at the cursor, in a window below.
---@param global? boolean the whole file
function M.columns(global)
  require('orgmode.org.structure.columns').open(global)
end

--- A column view table as a dynamic block after the cursor line: of the
--- entry the cursor is in, or of the file (Emacs: org-columns-insert-dblock).
function M.columns_insert_dblock()
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local in_entry = false
  for i = row, 1, -1 do
    if lines[i]:match('^%*+%s') then
      in_entry = true
      break
    end
  end
  require('orgmode.org.dblock').insert('columnview', (':hlines 1 :id %s'):format(in_entry and 'local' or 'global'))
end

--- Write the dynamic block at the cursor again (clock table, column view).
function M.dblock_update()
  if not require('orgmode.org.dblock').update_at_cursor() then
    vim.notify('[orgplus] Not at a dynamic block', vim.log.levels.WARN)
  end
end

--- Write every dynamic block of the buffer again.
function M.dblock_update_all()
  local count = require('orgmode.org.dblock').update_all()
  vim.notify(('[orgplus] %d dynamic block%s updated'):format(count, count == 1 and '' or 's'))
end

--- The clock table at the cursor is written again; elsewhere a new one is
--- put after the cursor line: for the entry, or for the file when the cursor
--- is before the first heading (Emacs: org-clock-report).
function M.clock_report()
  local dblock = require('orgmode.org.dblock')
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local first = dblock.find(lines, row)
  if first and dblock.begin_of(lines[first]) == 'clocktable' then
    return dblock.update_at_cursor()
  end
  local in_entry = false
  for i = row, 1, -1 do
    if lines[i]:match('^%*+%s') then
      in_entry = true
      break
    end
  end
  dblock.insert('clocktable', (':scope %s :maxlevel 2'):format(in_entry and 'subtree' or 'file'))
end

function M.cycle_list_bullet()
  require('orgmode.org.structure.list').cycle_bullet()
end

function M.toggle_numbering()
  require('orgmode.org.structure.num').toggle()
end

function M.insert_inline_task()
  require('orgmode.org.structure.inlinetask').insert()
end

return M
