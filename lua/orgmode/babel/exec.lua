-- Evaluating a source block or a call: header arguments, variables that
-- refer to tables and other blocks, noweb references, `:post`, `:file`,
-- `:cache`. Works on lines; babel/init.lua applies the outcome to a buffer.
local Core = require('orgmode.babel.core')
local Value = require('orgmode.babel.value')
local Lang = require('orgmode.babel.lang')

local Remote = require('orgmode.babel.remote')
local Async = require('orgmode.babel.async')
local M = {}

---@class OrgBabelContext
---@field lines string[]
---@field filename? string
---@field confirm? fun(block: OrgBabelBlock, lang: string, body: string, query?: boolean, remote?: table): boolean
---@field outer? { lines: string[], row: integer }
---@field errors string[]
---@field library? string[][] lines of the files of the library
---@field depth? integer
---@field exporting? boolean
---@field strict? boolean
---@field default_args? table
---@field allowed? fun(lines: string[], block: OrgBabelBlock): boolean
---@field check? fun()
---@field read_file? fun(path: string): string[] | nil

local max_depth = 30

local function fail(message, ...)
  error(select('#', ...) > 0 and message:format(...) or message, 0)
end

local function child(ctx, lines, filename)
  return setmetatable({ lines = lines, filename = filename or ctx.filename, depth = (ctx.depth or 0) + 1 }, { __index = ctx })
end

local function file_lines(ctx, path)
  local base = ctx.filename and vim.fn.fnamemodify(ctx.filename, ':h') or vim.fn.getcwd()
  local full = vim.fn.expand(path)
  if not full:match('^/') then
    full = base .. '/' .. full
  end
  if ctx.read_file then
    return ctx.read_file(full), full
  end
  if vim.fn.filereadable(full) ~= 1 then
    return nil, full
  end
  return vim.fn.readfile(full), full
end

--------------------------------------------------------------------------
-- Variables

---Tables given to a block lose their header and rules unless asked
---(org-babel-disassemble-tables).
local function disassemble(value, params)
  if not (Value.is_list(value) and (Value.is_list(value[1]) or value[1] == Value.hline)) then
    return value
  end
  local colnames = params.values[':colnames']
  local rows = vim.list_slice(value)
  if colnames == 'yes' or (colnames == nil and rows[2] == Value.hline and Value.is_list(rows[1])) then
    params.colnames = params.colnames or rows[1]
    table.remove(rows, 1)
    if rows[1] == Value.hline then
      table.remove(rows, 1)
    end
  end
  if params.values[':rownames'] == 'yes' then
    params.rownames = params.rownames or {}
    local keep = #params.rownames == 0
    for i, row in ipairs(rows) do
      if Value.is_list(row) then
        row = vim.list_slice(row)
        local name = table.remove(row, 1)
        if keep then
          table.insert(params.rownames, name)
        end
        rows[i] = row
      end
    end
  end
  if params.values[':hlines'] ~= 'yes' then
    rows = vim.tbl_filter(function(row)
      return row ~= Value.hline
    end, rows)
  end
  return rows
end

local function reassemble(value, params)
  if not (Value.is_list(value) and Value.is_list(value[1])) then
    return value
  end
  local rows = value
  if params.values[':rownames'] == 'yes' and params.rownames then
    rows = {}
    local index = 0
    for _, row in ipairs(value) do
      if Value.is_list(row) then
        index = index + 1
        local with_name = vim.list_slice(row)
        table.insert(with_name, 1, params.rownames[index] or '')
        table.insert(rows, with_name)
      else
        table.insert(rows, row)
      end
    end
  end
  if params.values[':colnames'] == 'yes' and params.colnames then
    rows = vim.list_slice(rows)
    local names = vim.list_slice(params.colnames)
    table.insert(rows, 1, Value.hline)
    table.insert(rows, 1, names)
  end
  return rows
end

---The value a reference stands for: a named table, list, block of text,
---result, or source block (which is evaluated), possibly in another file,
---with an index or arguments.
---@param ctx OrgBabelContext
---@param text string
---@return any
function M.resolve(ctx, text)
  if (ctx.depth or 0) > max_depth then
    fail('References nest too deeply (a block that refers to itself?)')
  end
  text = vim.trim(text)
  local index
  local base, inside = text:match('^(.-)%[([^%[%]]*)%]$')
  if base and base ~= '' then
    text, index = base, inside
  end
  local args
  local call = Core.parse_call(text)
  local name = text
  if call then
    name = call.name
    args = call.args
  end
  local lines, filename = ctx.lines, ctx.filename
  local file, remote = name:match('^(.+):([^:]+)$')
  if file and not name:match('^%a+:%s') then
    local other, full = file_lines(ctx, file)
    if not other then
      fail('File `%s` of the reference `%s` was not found', file, text)
    end
    lines, filename, name = other, full, remote
  end
  local found = Core.find_named(lines, name)
  if not found and ctx.library then
    for _, library in ipairs(ctx.library) do
      found = Core.find_named(library, name)
      if found then
        lines = library
        break
      end
    end
  end
  if not found then
    fail('Reference `%s` not found in this buffer', name)
  end
  local value
  if found.block then
    local sub = child(ctx, lines, filename)
    local extra = {}
    for _, arg in ipairs(Core.split_arguments(args or '')) do
      table.insert(extra, arg)
    end
    local outcome
    value, outcome = M.evaluate(sub, found.block, { args = extra, inside = call and call.inside or nil, for_value = true })
    if ctx.exporting and outcome.skipped then fail('%s', outcome.skipped) end
  else
    value = Core.read_element(lines, found.row)
  end
  if index then
    local ok, indexed = pcall(Core.index, value, index)
    if not ok then
      fail('%s (in `%s`)', indexed, text)
    end
    value = indexed
  end
  return value
end

---@param ctx OrgBabelContext
---@param raw string the text after `name=`
function M.var_value(ctx, raw)
  local literal, value = Core.literal(raw)
  if literal then
    return value
  end
  return M.resolve(ctx, raw)
end

--------------------------------------------------------------------------
-- Noweb

local function disabled(ctx, eval)
  return eval == 'no' or eval == 'never' or (ctx.exporting and (eval == 'no-export' or eval == 'never-export'))
end

local function check_snippet(ctx, block)
  if not ctx.exporting then return end
  if not ctx.allowed(ctx.lines, block) or disabled(ctx, M.params(ctx, block).values[':eval']) then
    fail('Noweb source is excluded from export')
  end
end

local function evaluates_noweb(params)
  local value = params.values[':noweb']
  return value == 'yes' or value == 'eval' or value == 'no-export' or value == 'strip-export' or value == 'strip-tangle'
end

---The body with `<<name>>` replaced by the block of that name, and
---`<<name(args)>>` by what it evaluates to.
---@param ctx OrgBabelContext
---@param body string[]
---@param depth? integer
---@return string[]
function M.expand_noweb(ctx, body, depth)
  depth = depth or 0
  if depth > max_depth then
    fail('Noweb references nest too deeply (a block that includes itself?)')
  end
  local blocks
  local out = {}
  for _, line in ipairs(body) do
    local prefix, ref = line:match('^(.-)<<([^<>\n]-)>>')
    if not ref or ref:match('^%s') or ref:match('%s$') or ref == '' then
      table.insert(out, line)
    else
      local rest = line:sub(#prefix + #ref + 5)
      local replacement
      if ref:match('%(.*%)$') then
        local value = M.resolve(ctx, ref)
        if Value.is_list(value) then
          replacement = Value.table_lines(Value.rows(value))
        else
          replacement = vim.split(tostring(value == nil and '' or value), '\n', { plain = true })
          if replacement[#replacement] == '' and #replacement > 1 then
            table.remove(replacement)
          end
        end
      else
        blocks = blocks or Core.blocks(ctx.lines)
        local parts = {}
        local separator = '\n'
        for _, block in ipairs(blocks) do
          if block.kind == 'src' then
            local matches = block.name == ref
            if not matches then
              local params = Core.params(ctx.lines, block)
              matches = params.values[':noweb-ref'] == ref
              if matches and params.values[':noweb-sep'] then
                separator = params.values[':noweb-sep']
              end
            end
            if matches then
              check_snippet(ctx, block)
              table.insert(parts, table.concat(M.expand_noweb(ctx, block.body, depth + 1), '\n'))
            end
          end
        end
        if #parts == 0 then
          for _, library in ipairs(ctx.library or {}) do
            for _, block in ipairs(Core.blocks(library)) do
              if block.kind == 'src' and block.name == ref then
                local sub = child(ctx, library)
                check_snippet(sub, block)
                table.insert(parts, table.concat(M.expand_noweb(sub, block.body, depth + 1), '\n'))
              end
            end
          end
        end
        replacement = #parts > 0 and vim.split(table.concat(parts, separator), '\n', { plain = true }) or nil
      end
      if not replacement then
        table.insert(out, line)
      else
        -- the text before the reference is repeated on each line
        for i, text in ipairs(replacement) do
          local last = i == #replacement
          table.insert(out, prefix .. text .. (last and rest or ''))
        end
        if rest:find('<<', 1, true) then
          local again = M.expand_noweb(ctx, { table.remove(out) }, depth + 1)
          vim.list_extend(out, again)
        end
      end
    end
  end
  return out
end

--------------------------------------------------------------------------
-- Evaluation

---@param params OrgBabelParams
---@param block OrgBabelBlock
---@param ctx OrgBabelContext
---@return string | nil path as written in the result
local function output_file(params, block, ctx)
  local values = params.values
  local file = values[':file']
  if not file and values[':file-ext'] and block.name then
    file = block.name .. '.' .. values[':file-ext']
  end
  if not file then
    return nil
  end
  if values[':output-dir'] and not file:match('^[/~]') then
    file = values[':output-dir']:gsub('/*$', '/') .. file
  end
  _ = ctx
  return file
end

local function absolute(path, dir)
  local full = vim.fn.expand(path)
  if not full:match('^/') then
    full = (dir or vim.fn.getcwd()) .. '/' .. full
  end
  return full
end

---@param ctx OrgBabelContext
---@param block OrgBabelBlock
---@param body string
---@param params OrgBabelParams
---@return string
function M.hash(ctx, block, body, params)
  local keys = vim.tbl_keys(params.values)
  table.sort(keys)
  local parts = { block.lang or '', body }
  for _, key in ipairs(keys) do
    if key ~= ':cache' then
      table.insert(parts, key .. ' ' .. params.values[key])
    end
  end
  table.insert(parts, table.concat(params.results, ' '))
  for _, var in ipairs(params.vars) do
    table.insert(parts, var.name .. '=' .. var.raw)
  end
  _ = ctx
  return vim.fn.sha256(table.concat(parts, '\n')):sub(1, 40)
end

---@class OrgBabelOutcome
---@field value any
---@field params OrgBabelParams
---@field lang? string
---@field skipped? string why nothing was run
---@field hash? string
---@field cached? boolean the stored result is still good

-- Resolve header options without executing references. On calls, outside
-- headers govern the displayed result, inside headers go to the callee.
function M.params(ctx, block)
  local implicit = (block.inline or block.kind == 'call') and { { ':exports', 'results' } } or {}
  local params = Core.params(ctx.lines, block, { implicit, ctx.default_args or {}, Lang.defaults[block.lang] or {} }, ctx.outer)
  if block.kind == 'call' then
    local call = Core.parse_call(block.call)
    if call then
      Core.merge(params, Core.parse_args(call.inside))
      Core.merge(params, Core.parse_args(call.outside))
    end
  end
  return params
end

---Evaluate a block or call. Returns the value (for a reference), or the
---whole outcome.
---@param ctx OrgBabelContext
---@param block OrgBabelBlock
---@param opts? { args?: { name?: string, raw: string }[], inside?: string, for_value?: boolean, this?: any }
---@return any value, OrgBabelOutcome outcome
function M.evaluate(ctx, block, opts)
  Async.check()
  if ctx.check then ctx.check() end
  opts = opts or {}
  if (ctx.depth or 0) > max_depth then fail('References nest too deeply') end
  if block.kind == 'call' then
    return M.evaluate_call(ctx, block, opts)
  end
  local lang = block.lang
  if not lang then
    fail('The block has no language')
  end
  local params = M.params(ctx, block)
  local original_eval = params.values[':eval']
  if opts.inside and opts.inside ~= '' then
    Core.merge(params, Core.parse_args(opts.inside))
  end
  -- arguments of a call: by name, or in the order of the block's variables
  local position = 0
  for _, arg in ipairs(opts.args or {}) do
    if arg.name then
      Core.merge(params, { { ':var', arg.name .. '=' .. arg.raw } })
    else
      position = position + 1
      local var = params.vars[position]
      if not var then
        fail('Too many arguments for `%s`', block.name or 'the block')
      end
      var.raw = arg.raw
    end
  end
  local outcome = { params = params, lang = lang }
  local eval = params.values[':eval']
  if disabled(ctx, eval) or (ctx.exporting and disabled(ctx, original_eval))
    or (ctx.allowed and not ctx.allowed(ctx.lines, block)) then
    outcome.skipped = ('Evaluation of this %s code block%s is disabled.'):format(lang, block.name and (' (' .. block.name .. ')') or '')
    return nil, outcome
  end

  local body_lines = block.body
  if evaluates_noweb(params) then
    body_lines = M.expand_noweb(ctx, body_lines)
  end
  local body = table.concat(body_lines, '\n')

  if params.values[':cache'] == 'yes' and not opts.for_value then
    outcome.hash = M.hash(ctx, block, body, params)
    local keyword, stored = Core.find_result(ctx.lines, block)
    if keyword and stored == outcome.hash then
      outcome.cached = true
      outcome.value = Core.read_element(ctx.lines, keyword + 1)
      return outcome.value, outcome
    end
  end

  if not Lang.languages[lang] then
    fail('No way to evaluate `%s` blocks. Known languages: see :help org-babel', lang)
  end
  local remote = Remote.parse(params.values[':dir'])
  local query = eval == 'query' or original_eval == 'query' or opts.query
    or (ctx.exporting and (eval == 'query-export' or original_eval == 'query-export'))
  if ctx.confirm and (query or ctx.confirm_all ~= false) then
    if not ctx.confirm(block, lang, body, query, remote) then
      outcome.skipped = ('Evaluation of this %s code block%s was not confirmed.'):format(lang, block.name and (' (' .. block.name .. ')') or '')
      return nil, outcome
    end
  end

  local vars = {}
  for _, var in ipairs(params.vars) do
    local value
    if var.raw == '*this*' then
      value = opts.this
    else
      value = M.var_value(ctx, var.raw)
    end
    table.insert(vars, { name = var.name, value = disassemble(value, params) })
  end

  local base = ctx.filename and vim.fn.fnamemodify(ctx.filename, ':h') or nil
  local dir = base
  if remote then
    dir = nil
    remote.mkdir = params.values[':mkdirp'] == 'yes'
  elseif params.values[':dir'] then
    dir = absolute(params.values[':dir'], base)
    if params.values[':mkdirp'] == 'yes' then
      vim.fn.mkdir(dir, 'p')
    end
    if vim.fn.isdirectory(dir) ~= 1 then
      fail('The directory `%s` of :dir does not exist', dir)
    end
  end
  local file = output_file(params, block, ctx)
  local run = {
    params = params, vars = vars, dir = dir, errors = ctx.errors, lang = lang,
    output_file = file and (remote and file or absolute(file, dir)) or nil,
    remote = remote, strict = ctx.strict,
  }
  local session = params.values[':session']
  if session and session ~= 'none' then
    if Lang.session_languages[lang] then
      run.session = session == '' and 'default' or session
    else
      outcome.no_session = true
    end
  end
  if params.values[':stdin'] then
    local stdin = M.resolve(ctx, params.values[':stdin'])
    run.stdin = Value.is_list(stdin) and Lang.sh_text(stdin, '\t') or tostring(stdin or '')
  end

  local value = Lang.execute(run, body)

  if not Core.has_result(params, 'output') and (Core.has_result(params, 'vector') or Core.has_result(params, 'table')) and value ~= nil and not Value.is_list(value) then
    value = { { value } }
  end
  value = reassemble(value, params)

  if params.values[':post'] then
    local post = params.values[':post']
    local sub = child(ctx, ctx.lines)
    local call = Core.parse_call(post)
    local target = Core.find_named(ctx.lines, call and call.name or post)
    if not (target and target.block) then
      fail('The block `%s` of :post was not found', post)
    end
    local args = {}
    for _, arg in ipairs(Core.split_arguments(call and call.args or '')) do
      if arg.raw == '*this*' then
        arg.this = true
      end
      table.insert(args, arg)
    end
    local outcome_post
    value, outcome_post = M.evaluate(sub, target.block, { args = args, for_value = true, this = value })
    if ctx.exporting and outcome_post.skipped then fail('%s', outcome_post.skipped) end
  end

  if Core.has_result(params, 'file') then
    if file then
      local link_only = Core.has_result(params, 'link') or Core.has_result(params, 'graphics')
      if not link_only and value ~= nil and value ~= '' then
        local text = Value.is_list(value) and (Lang.sh_text(value, '\t') .. '\n') or tostring(value)
        local handle = io.open(run.output_file, 'w')
        if not handle then
          fail('Could not write the result to `%s`', run.output_file)
        end
        handle:write(text)
        handle:close()
      end
      value = file
    elseif type(value) == 'string' then
      value = vim.trim(value)
    end
  end

  outcome.value = value
  return value, outcome
end

---`#+CALL: name[inside](args) outside`
function M.evaluate_call(ctx, block, opts)
  local call = Core.parse_call(block.call or '')
  if not call then
    fail('This call is not of the form name(arguments)')
  end
  local own_params = M.params(ctx, block)
  local eval = own_params.values[':eval']
  if disabled(ctx, eval) then
    return nil, { skipped = 'Evaluation of this call is disabled.', params = own_params }
  end
  local lines = ctx.lines
  local target = Core.find_named(lines, call.name)
  local sub = child(ctx, lines)
  if not (target and target.block) then
    target = nil
    for _, library in ipairs(ctx.library or {}) do
      local found = Core.find_named(library, call.name)
      if found and found.block then
        target = found
        sub = child(ctx, library)
        break
      end
    end
  end
  if not target then
    fail('Reference `%s` not found in this buffer', call.name)
  end
  local inside = call.inside
  if opts.inside and opts.inside ~= '' then
    inside = inside .. ' ' .. opts.inside
  end
  local value, outcome = M.evaluate(sub, target.block, {
    args = Core.split_arguments(call.args), inside = inside, for_value = true,
    query = eval == 'query' or (ctx.exporting and eval == 'query-export'),
  })
  -- how the result is written is decided by the call line alone
  local params = Core.new_params()
  Core.merge(params, { { ':results', 'replace' } })
  Core.merge(params, Core.parse_args(call.outside))
  local own = { params = params, lang = outcome.lang, value = value, skipped = outcome.skipped, no_session = outcome.no_session }
  return value, own
end

---The lines a result is written as.
---@param outcome OrgBabelOutcome
---@return string[]
function M.result_lines(outcome)
  local values = outcome.params.values
  local wrap = values[':wrap']
  if wrap == '' then
    wrap = true
  end
  local desc = values[':file-desc']
  if desc == '' then
    desc = true
  end
  return Value.result_lines(outcome.value, outcome.params.results, { lang = outcome.lang, wrap = wrap, file_desc = desc })
end

---Whether the result is written into the file at all.
---@param outcome OrgBabelOutcome
function M.is_silent(outcome)
  local params = outcome.params
  return Core.has_result(params, 'silent') or Core.has_result(params, 'none') or Core.has_result(params, 'discard')
end

---Evaluate a block and write its result into the lines.
---@param ctx OrgBabelContext
---@param block OrgBabelBlock
---@return string[] lines, OrgBabelOutcome outcome
function M.run(ctx, block)
  local _, outcome = M.evaluate(ctx, block)
  if outcome.skipped or outcome.cached or M.is_silent(outcome) then
    return ctx.lines, outcome
  end
  local lines = Core.put_result(ctx.lines, block, M.result_lines(outcome), outcome.params, outcome.hash)
  return lines, outcome
end

---Evaluate every block (and call) from one line to another, top to bottom.
---@param ctx OrgBabelContext
---@param first? integer
---@param last? integer
---@return string[] lines, OrgBabelOutcome[] outcomes
function M.run_all(ctx, first, last)
  local outcomes = {}
  local done = 0
  local from_end = last and (#ctx.lines - last) or 0
  while true do
    local blocks = Core.blocks(ctx.lines)
    local limit = #ctx.lines - from_end
    local next_block
    local seen = 0
    for _, block in ipairs(blocks) do
      if block.begin >= (first or 1) and block.begin <= limit and not block.is_result then
        seen = seen + 1
        if seen > done then
          next_block = block
          break
        end
      end
    end
    if not next_block then
      break
    end
    done = done + 1
    local lines, outcome = M.run(ctx, next_block)
    ctx.lines = lines
    table.insert(outcomes, outcome)
  end
  return ctx.lines, outcomes
end

return M
