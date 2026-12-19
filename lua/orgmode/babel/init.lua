---@class OrgBabel
local Babel = {}
local Tangle = require('orgmode.babel.tangle')

---@param file OrgFile
function Babel.tangle(file)
  return Tangle:new({ file = file }):tangle()
end

--------------------------------------------------------------------------
-- Evaluating source blocks in a buffer (Emacs: org-babel-execute-*).

local function modules()
  return require('orgmode.babel.core'), require('orgmode.babel.exec'), require('orgmode.babel.lang')
end

local function config()
  return require('orgmode.config')
end

local function info(message)
  vim.notify('[orgplus] ' .. message, vim.log.levels.INFO)
end

local function warn(message)
  vim.notify('[orgplus] ' .. message, vim.log.levels.WARN)
end

---Lines of the files of the library (Emacs: Library of Babel).
---@type table<string, string[]>
Babel.library = {}

---Make the named blocks of a file callable from every file.
---@param path string
---@return integer | nil count of named blocks
function Babel.ingest(path)
  local full = vim.fn.fnamemodify(vim.fn.expand(path), ':p')
  if vim.fn.filereadable(full) ~= 1 then
    warn(('The library file %s cannot be read'):format(path))
    return nil
  end
  local Core = modules()
  local lines = vim.fn.readfile(full)
  Babel.library[full] = lines
  local count = 0
  for _, block in ipairs(Core.blocks(lines)) do
    if block.kind == 'src' and block.name then
      count = count + 1
    end
  end
  return count
end

local function library_lines()
  for _, path in ipairs(config().org_babel_library or {}) do
    local full = vim.fn.fnamemodify(vim.fn.expand(path), ':p')
    if not Babel.library[full] then
      Babel.ingest(path)
    end
  end
  return vim.tbl_values(Babel.library)
end

---Ask before a block runs, unless configured not to.
---@param answers? table remembers "all" for one command
local function confirmer(answers)
  answers = answers or {}
  return function(block, lang, body, query, remote)
    local setting = config().org_confirm_babel_evaluate
    if type(setting) == 'function' then
      setting = setting(lang, body)
    end
    if not query and (setting == false or (answers.all and not remote)) then
      return true
    end
    local name = block.name and (' (' .. block.name .. ')') or ''
    local target = remote and (' on ' .. remote.host .. ':' .. remote.path) or ''
    local many = answers.many and not query and not remote
    local choice = Babel._confirm(('Evaluate this %s code block%s%s?'):format(lang, name, target), many)
    if choice == 'all' then
      answers.all = true
      return true
    end
    return choice == 'yes'
  end
end

---@param question string
---@param many? boolean offer "all"
---@return 'yes' | 'no' | 'all'
Babel._confirm = function(question, many)
  local choice = vim.fn.confirm(question, many and '&Yes\n&No\n&All' or '&Yes\n&No', 2)
  return choice == 1 and 'yes' or choice == 3 and 'all' or 'no'
end

function Babel.default_args()
  local default_args = {}
  for key, value in pairs(config().org_babel_default_header_args or {}) do
    table.insert(default_args, { key, tostring(value) })
  end
  table.sort(default_args, function(a, b)
    return a[1] < b[1]
  end)
  return default_args
end

local function context(answers, document)
  local _, _, Lang = modules()
  Lang.timeout = config().org_babel_timeout
  Lang.python_command = config().org_babel_python_command
  for name, definition in pairs(config().org_babel_languages or {}) do
    Lang.register(name, definition)
  end
  local name = document and (document.filename or '') or vim.api.nvim_buf_get_name(0)
  return {
    default_args = Babel.default_args(),
    lines = document and document.lines or vim.api.nvim_buf_get_lines(0, 0, -1, false),
    filename = name ~= '' and name or nil,
    errors = {},
    confirm = confirmer(answers),
    library = library_lines(),
  }
end

---Write changed lines to the buffer, touching only what differs.
local function apply(before, after, buf)
  local first = 1
  while first <= #before and first <= #after and before[first] == after[first] do
    first = first + 1
  end
  local last_before, last_after = #before, #after
  while last_before >= first and last_after >= first and before[last_before] == after[last_after] do
    last_before = last_before - 1
    last_after = last_after - 1
  end
  if first > last_before and first > last_after then
    return false
  end
  vim.api.nvim_buf_set_lines(buf or 0, first - 1, last_before, false, vim.list_slice(after, first, last_after))
  return true
end

local function report(ctx, outcomes)
  local Core, Exec = modules()
  _ = Core
  for _, outcome in ipairs(outcomes) do
    if outcome.skipped then
      info(outcome.skipped)
    elseif outcome.cached then
      info('The stored result is up to date (:cache yes)')
    elseif Exec.is_silent(outcome) then
      local Value = require('orgmode.babel.value')
      local value = outcome.value
      local text = value == nil and 'nil' or (Value.is_list(value) and Value.text(value) or tostring(value))
      info('Result: ' .. (text:gsub('%s+$', '')))
    end
    if outcome.no_session then
      warn((':session is not supported for %s; the block ran in a process of its own'):format(outcome.lang))
    end
  end
  if #ctx.errors > 0 then
    warn(table.concat(ctx.errors, '\n'))
  end
end

---An inline `src_lang[args]{body}` or `call_name(args)` under the cursor.
---@return table | nil
local function inline_at(line, col)
  local pos = 1
  while true do
    local start, stop, lang = line:find('src_([%w_%-%+]+)', pos)
    if not start then
      break
    end
    local header = ''
    local bracket = line:match('^%b[]', stop + 1)
    if bracket then
      header = bracket:sub(2, -2)
      stop = stop + #bracket
    end
    if line:sub(stop + 1, stop + 1) ~= '{' then
      pos = stop + 1
      goto continue
    end
    stop = stop + 1
    local depth, finish = 1, nil
    for i = stop + 1, #line do
      local c = line:sub(i, i)
      if c == '{' then
        depth = depth + 1
      elseif c == '}' then
        depth = depth - 1
        if depth == 0 then
          finish = i
          break
        end
      end
    end
    if not finish then
      break
    end
    if col + 1 >= start and col + 1 <= finish then
      return { kind = 'src', lang = lang, header = header, body = line:sub(stop + 1, finish - 1), start = start, finish = finish }
    end
    pos = finish + 1
    ::continue::
  end
  pos = 1
  while true do
    local start, stop = line:find('call_[^%s%(%)%[%]]+%b()', pos)
    local inside_start = line:find('call_[^%s%(%)%[%]]+%b[]%b()', pos)
    if inside_start and (not start or inside_start <= start) then
      start, stop = line:find('call_[^%s%(%)%[%]]+%b[]%b()', pos)
    end
    if not start then
      break
    end
    local outside = line:match('^%b[]', stop + 1)
    local finish = stop + (outside and #outside or 0)
    if col + 1 >= start and col + 1 <= finish then
      return { kind = 'call', call = line:sub(start + 5, stop) .. (outside or ''), start = start, finish = finish }
    end
    pos = finish + 1
  end
  return nil
end
Babel._inline_at = inline_at

local function inline_block(row, found)
  local block
  if found.kind == 'src' then
    block = { kind = 'src', begin = row, finish = row, first = row, lang = found.lang, header = found.header, headers = {}, indent = '', body = { found.body } }
  else
    block = { kind = 'call', begin = row, finish = row, first = row, call = found.call, header = '', headers = {}, indent = '', body = {} }
  end
  block.inline = true
  return block
end

local function run_inline(ctx, block, found, original)
  local Core, Exec = modules()
  local Value = require('orgmode.babel.value')
  local row = block.begin
  local value, outcome = Exec.evaluate(ctx, block)
  if outcome.skipped or Exec.is_silent(outcome) then
    return outcome
  end
  if Value.is_list(value) then
    error('Inline error: list result cannot be used', 0)
  end
  local text = value == nil and '' or tostring(value):gsub('\n$', '')
  if text:find('\n') then
    error('Inline error: multiline result cannot be used', 0)
  end
  local shown
  if Core.has_result(outcome.params, 'file') then
    shown = ('{{{results([[file:%s]])}}}'):format(text)
  elseif Core.has_result(outcome.params, 'raw') then
    shown = text
  else
    shown = ('{{{results(=%s=)}}}'):format(text)
  end
  local line = original or ctx.lines[row]
  local after = line:sub(found.finish + 1)
  local old = after:match('^%s*{{{results%(.-%)}}}')
  if old then
    after = after:sub(#old + 1)
  end
  local new_line = line:sub(1, found.finish) .. ' ' .. shown .. after
  return outcome, new_line
end

function Babel.for_export(lines, doc, opts)
  local _, Exec = modules()
  local ctx = context({ many = true }, { lines = lines, filename = opts.filename })
  local out = require('orgmode.babel.export').run(ctx, doc, opts, function(_, row, column, line, shift)
    local found = inline_at(lines[row], column - 1)
    if not found or found.start ~= column then return end
    local block = inline_block(row, found)
    local exports = Exec.params(ctx, block).values[':exports']
    if exports ~= 'results' and exports ~= 'both' then return end
    found.finish = found.finish + shift
    local _, updated = run_inline(ctx, block, found, line)
    return updated
  end)
  report(ctx, {})
  return out
end

---The block the cursor is in: a source block with its keywords, a call
---line, or the result of one of them.
---@return OrgBabelBlock | nil
function Babel.block_at(lines, row)
  local Core = modules()
  local blocks = Core.blocks(lines)
  for _, block in ipairs(blocks) do
    if row >= block.first and row <= block.finish and not block.is_result then
      return block
    end
  end
  for _, block in ipairs(blocks) do
    if not block.is_result then
      local keyword = Core.find_result(lines, block)
      if keyword and row >= keyword and row <= Core.result_end(lines, keyword) then
        return block
      end
    end
  end
  return nil
end

local function background(ctx, block)
  local _, Exec = modules()
  local flag = Exec.params(ctx, block).values[':async']
  return flag == 'yes' or flag == 'true' or flag == 't' or flag == ''
end

local function snapshot(lines, block)
  local Core = modules()
  local result = Core.find_result(lines, block)
  return {
    source = vim.list_slice(lines, block.first, block.finish),
    inherited = Core.inherited_args(lines, block.begin, block.lang),
    result = result and vim.list_slice(lines, result, Core.result_end(lines, result)),
  }
end

-- Anchor to the source, not the current window or a line number. Rebuild
-- the result against the latest lines so unrelated edits are preserved.
local function execute_async(ctx, block, found)
  local Core, Exec = modules()
  local buf = vim.api.nvim_get_current_buf()
  local ns = vim.api.nvim_create_namespace('orgplus_babel')
  local mark = vim.api.nvim_buf_set_extmark(buf, ns, block.begin - 1, 0, {})
  local original = snapshot(ctx.lines, block)
  ctx.strict = true
  require('orgmode.babel.async').start(buf, function()
    local outcome, line
    if found then
      outcome, line = run_inline(ctx, block, found)
    else
      local _
      _, outcome = Exec.evaluate(ctx, block)
    end
    if not outcome.skipped and not outcome.cached and not Exec.is_silent(outcome) then
      local pos = vim.api.nvim_buf_get_extmark_by_id(buf, ns, mark, {})
      local before = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      local row = pos[1] and pos[1] + 1
      local target = row and (found and inline_block(row, found) or Babel.block_at(before, row))
      if not target or target.begin ~= row or not vim.deep_equal(original, snapshot(before, target)) then
        error('Babel source or result changed while running. Result discarded.', 0)
      end
      if found then
        vim.api.nvim_buf_set_lines(buf, row - 1, row, false, { line })
      else
        local after = Core.put_result(before, target, Exec.result_lines(outcome), outcome.params, outcome.hash)
        apply(before, after, buf)
      end
    end
    return outcome
  end, function(ok, outcome)
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_del_extmark(buf, ns, mark)
    end
    if not ok then warn(tostring(outcome)) end
    report(ctx, ok and { outcome } or {})
  end)
end

---Evaluate the block, call or inline code at the cursor.
---@param async? boolean
---@return boolean found
function Babel.execute(async)
  local _, Exec = modules()
  local ctx = context()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local block = Babel.block_at(ctx.lines, row)
  local found
  if not block then
    found = inline_at(ctx.lines[row] or '', col)
    if not found then return false end
    block = inline_block(row, found)
  end
  if async or background(ctx, block) then
    execute_async(ctx, block, found)
    return true
  end
  local ok, lines, outcome
  if found then
    ok, outcome, lines = pcall(run_inline, ctx, block, found)
    if ok and lines then
      vim.api.nvim_buf_set_lines(0, row - 1, row, false, { lines })
    end
    if not ok then lines = outcome end
  else
    ok, lines, outcome = pcall(Exec.run, ctx, block)
    if ok then apply(ctx.lines, lines) end
  end
  if not ok then warn(tostring(lines)) end
  report(ctx, ok and { outcome } or {})
  return true
end

function Babel.cancel()
  return require('orgmode.babel.async').cancel(vim.api.nvim_get_current_buf())
end

local function execute_range(first, last)
  local Core, Exec = modules()
  local ctx = context({ many = true })
  local buf = vim.api.nvim_get_current_buf()
  local before = ctx.lines
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local function run()
    local _, outcomes = Exec.run_all(ctx, first, last)
    return outcomes
  end
  local function finish(ok, outcomes)
    if not vim.api.nvim_buf_is_loaded(buf) or vim.api.nvim_buf_get_changedtick(buf) ~= tick then
      return warn('Buffer changed during Babel evaluation. Results discarded.')
    end
    -- Keep what ran before an error.
    apply(before, ctx.lines, buf)
    if not ok then
      warn(tostring(outcomes))
      return report(ctx, {})
    end
    report(ctx, outcomes)
    info(('%d block%s evaluated'):format(#outcomes, #outcomes == 1 and '' or 's'))
  end
  for _, block in ipairs(Core.blocks(before)) do
    if not block.is_result and block.begin >= (first or 1) and block.begin <= (last or #before) and background(ctx, block) then
      ctx.strict = true
      ctx.check = function()
        if vim.api.nvim_buf_get_changedtick(buf) ~= tick then error('Buffer changed', 0) end
      end
      return require('orgmode.babel.async').start(buf, run, finish)
    end
  end
  finish(pcall(run))
end

---Evaluate every block of the buffer, top to bottom.
function Babel.execute_buffer()
  execute_range(nil, nil)
end

---Evaluate every block of the entry at the cursor.
function Babel.execute_subtree()
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local first, level
  for i = row, 1, -1 do
    local stars = lines[i]:match('^(%*+)%s')
    if stars then
      first, level = i, #stars
      break
    end
  end
  if not first then
    return execute_range(nil, nil)
  end
  local last = #lines
  for i = first + 1, #lines do
    local stars = lines[i]:match('^(%*+)%s')
    if stars and #stars <= level then
      last = i - 1
      break
    end
  end
  execute_range(first, last)
end

---Delete the result of the block at the cursor.
function Babel.remove_result()
  local Core = modules()
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local block = Babel.block_at(lines, vim.api.nvim_win_get_cursor(0)[1])
  if not block then
    return warn('Not in a source block')
  end
  local out, removed = Core.remove_result(lines, block)
  if not removed then
    return info('The block has no result')
  end
  apply(lines, out)
end

---Delete the results of every block of the buffer.
function Babel.remove_all_results()
  local Core = modules()
  local before = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local lines = before
  local count = 0
  local index = 1
  while true do
    local blocks = vim.tbl_filter(function(block)
      return not block.is_result
    end, Core.blocks(lines))
    local block = blocks[index]
    if not block then
      break
    end
    local out, removed = Core.remove_result(lines, block)
    if removed then
      lines = out
      count = count + 1
    end
    index = index + 1
  end
  apply(before, lines)
  info(('%d result%s removed'):format(count, count == 1 and '' or 's'))
end

---@param direction 1 | -1
function Babel.goto_block(direction)
  local Core = modules()
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local row = vim.api.nvim_win_get_cursor(0)[1]
  local target
  for _, block in ipairs(Core.blocks(lines)) do
    if block.kind == 'src' and not block.is_result then
      if direction > 0 and block.begin > row and not target then
        target = block.begin
      elseif direction < 0 and block.begin < row then
        target = block.begin
      end
    end
  end
  if not target then
    return info(direction > 0 and 'No further source block' or 'No earlier source block')
  end
  vim.cmd("normal! m'")
  vim.api.nvim_win_set_cursor(0, { target, 0 })
  vim.cmd('normal! zv')
end

---Go to a named block, chosen from the names in the buffer.
function Babel.goto_named()
  local Core = modules()
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local names, rows = {}, {}
  for _, block in ipairs(Core.blocks(lines)) do
    if block.kind == 'src' and block.name then
      table.insert(names, block.name)
      rows[block.name] = block.begin
    end
  end
  if #names == 0 then
    return info('No named source blocks in this buffer')
  end
  Babel._complete_names = names
  local ok, name = pcall(vim.fn.input, {
    prompt = 'Source block: ',
    completion = "customlist,v:lua.require'orgmode.babel'._complete",
    cancelreturn = '',
  })
  if not ok or name == '' then
    return
  end
  if not rows[name] then
    return warn(('No source block named %s'):format(name))
  end
  vim.cmd("normal! m'")
  vim.api.nvim_win_set_cursor(0, { rows[name], 0 })
  vim.cmd('normal! zv')
end

function Babel._complete(lead)
  return vim.tbl_filter(function(name)
    return name:sub(1, #lead) == lead
  end, Babel._complete_names or {})
end

---End the sessions of source blocks (`:session`).
function Babel.kill_sessions()
  local count = require('orgmode.babel.session').kill_all()
  info(('%d session%s ended'):format(count, count == 1 and '' or 's'))
end

---Go to the result of the block at the cursor.
function Babel.goto_result()
  local Core = modules()
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local block = Babel.block_at(lines, vim.api.nvim_win_get_cursor(0)[1])
  if not block then
    return warn('Not in a source block')
  end
  local keyword = Core.find_result(lines, block)
  if not keyword then
    return info('The block has no result')
  end
  vim.cmd("normal! m'")
  vim.api.nvim_win_set_cursor(0, { keyword, 0 })
  vim.cmd('normal! zv')
end

---The body of the block at the cursor as it would be run: noweb
---references and variables filled in. Shown in a window below.
function Babel.expand()
  local Core, Exec = modules()
  local ctx = context()
  local block = Babel.block_at(ctx.lines, vim.api.nvim_win_get_cursor(0)[1])
  if not block or block.kind ~= 'src' then
    return warn('Not in a source block')
  end
  local ok, body = pcall(Exec.expand_noweb, ctx, block.body)
  if not ok then
    return warn(tostring(body))
  end
  local params = Core.params(ctx.lines, block)
  local header = {}
  for _, var in ipairs(params.vars) do
    table.insert(header, ('%s = %s'):format(var.name, var.raw))
  end
  vim.cmd(('botright %dnew'):format(math.min(#body + #header + 1, math.max(5, math.floor(vim.o.lines / 2)))))
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  local shown = {}
  if #header > 0 then
    local filetype = config():detect_filetype(block.lang or '', true) or block.lang
    local comment = vim.filetype.get_option(filetype or '', 'commentstring')
    comment = (type(comment) == 'string' and comment ~= '') and comment or '# %s'
    for _, text in ipairs(header) do
      table.insert(shown, (comment:gsub('%%s', function() return 'variable: ' .. text end)))
    end
  end
  vim.list_extend(shown, body)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, shown)
  vim.bo[buf].modifiable = false
  pcall(function()
    vim.bo[buf].filetype = config():detect_filetype(block.lang or '', true) or block.lang
  end)
  vim.keymap.set('n', 'q', '<Cmd>bwipeout!<CR>', { buffer = buf, nowait = true, silent = true })
end

return Babel
