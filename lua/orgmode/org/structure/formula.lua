-- Table formulas: the `#+TBLFM:` line below a table (Emacs: the spreadsheet,
-- org-table-recalculate).
--
-- Emacs hands formulas to Calc, a symbolic calculator. Here they are worked
-- out by a small evaluator of its own that knows numbers, vectors, the usual
-- operators with Calc's precedence (`*` binds tighter than `/`) and a list
-- of functions. What it cannot work out becomes `#ERROR`; Calc would leave a
-- symbolic expression in the field.
--
-- A number is `{ n = value, int = boolean }`: Calc keeps integers and floats
-- apart and writes a float with a point (`18.`), so the kind is carried
-- along. A vector is a list of numbers with `vec = true`.
local Names = require('orgmode.org.structure.formula_names')
local M = {}

---------------------------------------------------------------------------
-- Numbers

local function int(n)
  return { n = n, int = true }
end

--- A float. Calc keeps twelve digits of every result, and so does this:
--- (1/3)*3 is 0.999999999999 there, not 1.
local function float(n)
  if n ~= 0 and n == n and n ~= math.huge and n ~= -math.huge then
    n = tonumber(('%.11e'):format(n))
  end
  return { n = n, int = false }
end

local function number(n, whole)
  if whole then
    return { n = n, int = true }
  end
  return float(n)
end

local function is_whole(n)
  return n == math.floor(n) and math.abs(n) < 2 ^ 53
end

--- The number written in TEXT, or nil.
---@param text string
---@return { n: number, int: boolean } | nil
function M.parse_number(text)
  text = vim.trim(text)
  if text:match('^[+-]?%d+$') then
    return int(tonumber(text))
  end
  if text:match('^[+-]?%d+%.?%d*[eE][+-]?%d+$') or text:match('^[+-]?%d*%.%d+[eE][+-]?%d+$') then
    return float(tonumber(text))
  end
  if text:match('^[+-]?%d+%.%d*$') or text:match('^[+-]?%.%d+$') then
    return float(tonumber(text))
  end
  return nil
end

--- A number as Calc writes it in a table: an integer in full, a float with
--- eight significant digits and a point, very small and very large floats
--- with an exponent.
---@param value { n: number, int: boolean }
---@return string
function M.format_number(value, precision)
  precision = precision or 8
  local n = value.n
  if n ~= n or n == math.huge or n == -math.huge then
    return '#ERROR'
  end
  if value.int then
    return ('%.0f'):format(n)
  end
  if n == 0 then
    return '0.'
  end
  local sign = n < 0 and '-' or ''
  -- Calc works with twelve digits and shows eight. A number that needs no
  -- more than eight is shown as it is; one that is cut to eight keeps its
  -- zeros (1.6989700), and one more when the cut carried (1.00000000).
  local magnitude = math.abs(n)
  local lead, fraction, exponent = ('%.11e'):format(magnitude):match('^(%d)%.?(%d*)e([+-]%d+)$')
  local digits = lead .. fraction:gsub('0+$', '')
  if #digits > precision then
    local full = tonumber(exponent)
    lead, fraction, exponent = ('%.' .. (precision - 1) .. 'e'):format(tonumber(('%.11e'):format(magnitude))):match('^(%d)%.?(%d*)e([+-]%d+)$')
    digits = lead .. fraction
    if tonumber(exponent) > full then
      digits = digits .. '0'
    end
  end
  local e = tonumber(exponent) -- the value is d.ddd * 10^e
  if e > 11 or e <= -3 then
    local rest = digits:sub(2)
    return sign .. digits:sub(1, 1) .. (rest ~= '' and ('.' .. rest) or '') .. 'e' .. e
  end
  if e < 0 then
    return sign .. '0.' .. ('0'):rep(-e - 1) .. digits
  end
  if #digits <= e + 1 then
    return sign .. digits:sub(1, e + 1) .. ('0'):rep(e + 1 - #digits) .. '.'
  end
  return sign .. digits:sub(1, e + 1) .. '.' .. digits:sub(e + 2)
end

---------------------------------------------------------------------------
-- Durations (the T, t and U flags)

--- Seconds of `H:MM` or `H:MM:SS`, or nil.
local function duration_seconds(text)
  local sign, h, m, s = vim.trim(text):match('^(-?)(%d+):(%d%d):(%d%d)$')
  if not h then
    sign, h, m = vim.trim(text):match('^(-?)(%d+):(%d%d)$')
  end
  if not h then
    return nil
  end
  local seconds = tonumber(h) * 3600 + tonumber(m) * 60 + (tonumber(s) or 0)
  return sign == '-' and -seconds or seconds
end

local function format_duration(seconds, flag)
  if flag == 't' then
    return ('%.2f'):format(seconds / 3600)
  end
  local sign = seconds < 0 and '-' or ''
  seconds = math.floor(math.abs(seconds) + 0.5)
  local h, m, s = math.floor(seconds / 3600), math.floor(seconds % 3600 / 60), seconds % 60 -- U drops the seconds
  if flag == 'U' then
    return ('%s%02d:%02d'):format(sign, h, m)
  end
  return ('%s%02d:%02d:%02d'):format(sign, h, m, s)
end

---------------------------------------------------------------------------
-- The #+TBLFM: line

---@class OrgTableFormula
---@field lhs string
---@field rhs string
---@field format string | nil the part after `;`
---@field text string as written

--- The formulas of `#+TBLFM:` lines.
---@param lines string[]
---@return OrgTableFormula[]
function M.parse_tblfm(lines)
  local formulas = {}
  for _, line in ipairs(lines) do
    local body = line:match('^%s*#%+[Tt][Bb][Ll][Ff][Mm]:%s*(.-)%s*$')
    if body then
      for _, part in ipairs(vim.split(body, '::', { plain = true })) do
        local lhs, rest = vim.trim(part):match('^([^=]-)%s*=%s*(.*)$')
        if lhs and lhs ~= '' then
          local rhs, format = rest, nil
          local semicolon = rest:find(';', 1, true)
          if semicolon then
            rhs, format = rest:sub(1, semicolon - 1), rest:sub(semicolon + 1)
          end
          table.insert(formulas, { lhs = lhs, rhs = vim.trim(rhs), format = format, text = vim.trim(part) })
        end
      end
    end
  end
  return formulas
end

function M.is_tblfm_line(line)
  return line ~= nil and line:match('^%s*#%+[Tt][Bb][Ll][Ff][Mm]:') ~= nil
end

--- What the format part asks for.
---@return { printf?: string, numbers?: boolean, empty?: boolean, duration?: string, radians?: boolean, precision?: number, fixed?: number, scientific?: number }
local function parse_format(format)
  local out = {}
  if not format then
    return out
  end
  local printf = format:match('%%[-+ #0]*%d*%.?%d*[dieEfgGsxX]')
  if printf then
    out.printf = printf
    format = format:gsub(vim.pesc(printf), '', 1)
  end
  out.radians = format:find('R', 1, true) ~= nil
  out.precision = tonumber(format:match('p(%d+)'))
  out.fixed = tonumber(format:match('f(%d+)'))
  out.scientific = tonumber(format:match('s(%d+)'))
  out.numbers = format:find('N', 1, true) ~= nil
  out.empty = format:find('E', 1, true) ~= nil
  out.duration = format:match('[TtU]')
  return out
end

---------------------------------------------------------------------------
-- References

--- The table as the formulas see it.
---@param rows OrgTableRows
local function layout(rows)
  local data, hlines = {}, {}
  for i, row in ipairs(rows) do
    if row == 'hr' then
      table.insert(hlines, #data) -- number of data rows above this rule
    else
      table.insert(data, i)
    end
  end
  local width = 0
  for _, i in ipairs(data) do
    width = math.max(width, #rows[i])
  end
  return { rows = rows, data = data, hlines = hlines, width = width }
end

--- Read a row or column specification at the start of TEXT (after `@` or
--- `$`). Returns the specification and the rest.
local function read_spec(text, allow_hline)
  local spec, rest
  spec, rest = text:match('^([<>]+)(.*)$')
  if spec then
    return { edge = spec:sub(1, 1), count = #spec }, rest
  end
  spec, rest = text:match('^#(.*)$') and '#', text:sub(2)
  if text:sub(1, 1) == '#' then
    return { number_of = true }, rest
  end
  if allow_hline then
    local sign, roman, more = text:match('^([+-]?)(I+)(.*)$')
    if roman then
      local offset
      offset, rest = more:match('^([+-]%d+)(.*)$')
      return { hline = #roman, relative = sign ~= '' and sign or nil, offset = tonumber(offset) or 0 }, rest or more
    end
  end
  local sign, digits
  sign, digits, rest = text:match('^([+-]?)(%d+)(.*)$')
  if digits then
    if sign ~= '' then
      return { relative_by = tonumber(sign .. digits) }, rest
    end
    return { absolute = tonumber(digits) }, rest
  end
  return nil, text
end

--- A reference at the start of TEXT: `@2$3`, `$4`, `@-1`, `@I`, `@>$<`.
---@return { row?: table, col?: table } | nil, string
local function read_ref(text, t)
  local ref, rest = {}, text
  if rest:sub(1, 1) == '@' then
    ref.row, rest = read_spec(rest:sub(2), true)
    if not ref.row then
      return nil, text
    end
  end
  if rest:sub(1, 1) == '$' then
    local key = rest:match('^%$([%a][%w_]*)')
    local col
    if key and t and t.columns[key] then
      col, rest = { absolute = t.columns[key] }, rest:sub(#key + 2)
    else
      col, rest = read_spec(rest:sub(2), false)
    end
    if not col then
      if ref.row then
        return ref, '$' .. rest
      end
      return nil, text
    end
    ref.col = col
  end
  if not ref.row and not ref.col then
    return nil, text
  end
  return ref, rest
end

--- The data row a row specification names. ROLE is 'first' or 'last' for
--- the two ends of a range: a rule stands for the row below or above it.
local function resolve_row(t, spec, current, role)
  if not spec or spec.absolute == 0 then
    return current
  end
  local row
  if spec.absolute then
    row = spec.absolute
  elseif spec.relative_by then
    row = current + spec.relative_by
  elseif spec.edge then
    row = spec.edge == '<' and spec.count or (#t.data - spec.count + 1)
  elseif spec.hline then
    local index = spec.hline
    if spec.relative then
      -- the rules above (-) or below (+) the current row
      local above = 0
      for _, before in ipairs(t.hlines) do
        if before < current then
          above = above + 1
        end
      end
      index = spec.relative == '-' and (above - spec.hline + 1) or (above + spec.hline)
    end
    local before = t.hlines[index]
    if not before then
      error('no such rule', 0)
    end
    row = (role == 'last' and before or before + 1) + spec.offset
  end
  if not row or row < 1 or row > #t.data then
    error('row out of range', 0)
  end
  return row
end

local function resolve_col(t, spec, current)
  if not spec or spec.absolute == 0 then
    return current
  end
  local col
  if spec.absolute then
    col = spec.absolute
  elseif spec.relative_by then
    col = current + spec.relative_by
  elseif spec.edge then
    col = spec.edge == '<' and spec.count or (t.width - spec.count + 1)
  end
  if not col or col < 1 or col > t.width then
    error('column out of range', 0)
  end
  return col
end

local function cell(t, row, col)
  return t.rows[t.data[row]][col] or ''
end

---------------------------------------------------------------------------
-- Evaluation

local functions = {}

local function as_number(value)
  if type(value) ~= 'table' or value.vec then
    error('a number was expected', 0)
  end
  return value
end

local function divide(a, b)
  if b.n == 0 then
    error('division by zero', 0)
  end
  local q = a.n / b.n
  if a.int and b.int and is_whole(q) then
    return int(q)
  end
  return float(q)
end

local function flatten(args)
  local out = {}
  for _, arg in ipairs(args) do
    if arg.vec then
      for _, item in ipairs(arg) do
        table.insert(out, as_number(item))
      end
    else
      table.insert(out, as_number(arg))
    end
  end
  return out
end

local function sum(items)
  local total, whole = 0, true
  for _, item in ipairs(items) do
    total, whole = total + item.n, whole and item.int
  end
  return number(total, whole)
end

local function extreme(items, better)
  if #items == 0 then
    error('nothing to compare', 0)
  end
  local best = items[1]
  for _, item in ipairs(items) do
    if better(item.n, best.n) then
      best = item
    end
  end
  return best
end

functions.vsum = function(args)
  return sum(flatten(args))
end
functions.vcount = function(args)
  return int(#flatten(args))
end
functions.vmean = function(args)
  local items = flatten(args)
  if #items == 0 then
    error('mean of nothing', 0)
  end
  return divide(sum(items), int(#items))
end
functions.vprod = function(args)
  local total, whole = 1, true
  for _, item in ipairs(flatten(args)) do
    total, whole = total * item.n, whole and item.int
  end
  return number(total, whole)
end
functions.vmax = function(args)
  return extreme(flatten(args), function(a, b)
    return a > b
  end)
end
functions.vmin = function(args)
  return extreme(flatten(args), function(a, b)
    return a < b
  end)
end
functions.max = functions.vmax
functions.min = functions.vmin
functions.vmedian = function(args)
  local items = flatten(args)
  if #items == 0 then
    error('median of nothing', 0)
  end
  table.sort(items, function(a, b)
    return a.n < b.n
  end)
  local middle = math.floor((#items + 1) / 2)
  if #items % 2 == 1 then
    return items[middle]
  end
  return divide(sum({ items[middle], items[middle + 1] }), int(2))
end

local function whole_number(fn)
  return function(args)
    local value = as_number(args[1])
    local places = args[2] and as_number(args[2]).n or 0
    if places == 0 then
      return int(fn(value.n))
    end
    local scale = 10 ^ places
    return float(fn(value.n * scale) / scale)
  end
end

functions.round = whole_number(function(n)
  return n < 0 and -math.floor(-n + 0.5) or math.floor(n + 0.5)
end)
functions.floor = whole_number(math.floor)
functions.ceil = whole_number(math.ceil)
functions.trunc = whole_number(function(n)
  return n < 0 and math.ceil(n) or math.floor(n)
end)
functions.abs = function(args)
  local value = as_number(args[1])
  return number(math.abs(value.n), value.int)
end
functions.sqrt = function(args)
  local value = as_number(args[1])
  if value.n < 0 then
    error('square root of a negative number', 0)
  end
  local root = math.sqrt(value.n)
  return (value.int and is_whole(root)) and int(root) or float(root)
end

--- A function whose result is a whole number only when it happens to be
--- one for a whole argument (Calc: log10(1000) is 3).
local function real(fn)
  return function(args)
    local value = as_number(args[1])
    local result = fn(value.n)
    local nearest = math.floor(result + 0.5)
    if value.int and math.abs(result - nearest) < 1e-12 then
      return int(nearest)
    end
    return float(result)
  end
end

functions.exp = real(math.exp)
functions.ln = real(function(n)
  if n <= 0 then
    error('logarithm of a number that is not positive', 0)
  end
  return math.log(n)
end)
functions.log10 = real(function(n)
  if n <= 0 then
    error('logarithm of a number that is not positive', 0)
  end
  return math.log10(n)
end)
functions['if'] = function(args)
  if #args ~= 3 then
    error('if takes three arguments', 0)
  end
  return as_number(args[1]).n ~= 0 and args[2] or args[3]
end

-- Calc uses degrees unless the R mode is requested.
local function angle(fn, inverse)
  return function(args, flags)
    local x = as_number(args[1])
    local n = x.n
    if not flags.radians and not inverse then
      n = math.rad(n)
    end
    local result = fn(n)
    if inverse and not flags.radians then
      result = math.deg(result)
    end
    local nearest = math.floor(result + 0.5)
    if x.int and math.abs(nearest - result) < 1e-12 and (fn ~= math.tan or nearest == 0) then
      return int(nearest)
    end
    return float(result)
  end
end

functions.sin, functions.cos, functions.tan = angle(math.sin), angle(math.cos), angle(math.tan)
functions.arcsin, functions.arccos, functions.arctan =
  angle(math.asin, true), angle(math.acos, true), angle(math.atan, true)
functions.sinh, functions.cosh, functions.tanh = real(math.sinh), real(math.cosh), real(math.tanh)
functions.rad, functions.deg = real(math.rad), real(math.deg)
functions.sign = function(args)
  local n = as_number(args[1]).n
  return int(n > 0 and 1 or n < 0 and -1 or 0)
end
functions.sqr = function(args)
  local x = as_number(args[1])
  return number(x.n * x.n, x.int)
end
functions.hypot = function(args)
  local a, b = as_number(args[1]), as_number(args[2])
  return functions.sqrt({ number(a.n * a.n + b.n * b.n, a.int and b.int) })
end
functions.mod = function(args)
  local a, b = as_number(args[1]), as_number(args[2])
  if b.n == 0 then
    error('division by zero', 0)
  end
  return number(a.n % b.n, a.int and b.int)
end
functions.log = function(args)
  if not args[2] then
    return functions.ln(args)
  end
  local a, b = as_number(args[1]), as_number(args[2])
  if a.n <= 0 or b.n <= 0 or b.n == 1 then
    error('invalid logarithm', 0)
  end
  return real(function(n)
    return math.log(n) / math.log(b.n)
  end)(args)
end

local function integer(x)
  local n = as_number(x).n
  if not is_whole(n) then
    error('expected an integer', 0)
  end
  return n
end

functions.fact = function(args)
  local n = integer(args[1])
  if n < 0 or n > 170 then
    error('factorial outside numeric range', 0)
  end
  local v = 1
  for i = 2, n do
    v = v * i
  end
  return int(v)
end
functions.choose = function(args)
  local n, k = integer(args[1]), integer(args[2])
  if n < 0 then
    error('negative population', 0)
  end
  if k < 0 or k > n then
    return int(0)
  end
  local v = 1
  for i = 1, math.min(k, n - k) do
    v = v * (n - i + 1) / i
    if v == math.huge then
      error('combination outside numeric range', 0)
    end
  end
  return int(v)
end
functions.gcd = function(args)
  local a, b = math.abs(integer(args[1])), math.abs(integer(args[2]))
  while b ~= 0 do
    a, b = b, a % b
  end
  return int(a)
end
functions.lcm = function(args)
  local gcd = functions.gcd(args).n
  return int(gcd == 0 and 0 or math.abs(args[1].n / gcd * args[2].n))
end

local function variance(population, deviation)
  return function(args)
    local items = flatten(args)
    local divisor = #items - (population and 0 or 1)
    if divisor <= 0 then
      error('too few observations', 0)
    end
    local total = sum(items)
    local mean, squared = total.n / #items, 0
    for _, item in ipairs(items) do
      squared = squared + (item.n - mean) ^ 2
    end
    local result = squared / divisor
    if deviation then
      result = math.sqrt(result)
    end
    return number(result, total.int and is_whole(result))
  end
end

functions.vlen = functions.vcount
functions.vvar, functions.vpvar = variance(false, false), variance(true, false)
functions.vsdev, functions.vpsdev = variance(false, true), variance(true, true)

-- Calc adds vectors component by component and multiplies two vectors
-- as a dot product. A scalar on either side applies to every element.
local function arithmetic(op, a, b)
  if a.vec or b.vec then
    if a.vec and op == '^' and b.n == 2 then
      return arithmetic('*', a, a)
    end
    if op == '^' or (op == '/' and b.vec) then
      error('unsupported vector operation', 0)
    end
    if a.vec and b.vec and #a ~= #b then
      error('vector lengths differ', 0)
    end
    local out = { vec = true }
    for i = 1, a.vec and #a or #b do
      out[i] = arithmetic(op, a.vec and a[i] or a, b.vec and b[i] or b)
    end
    if op == '*' and a.vec and b.vec then
      return sum(out)
    end
    return out
  end
  if op == '/' then
    return divide(a, b)
  end
  if op == '%' then
    return functions.mod({ a, b })
  end
  if op == '^' then
    return number(a.n ^ b.n, a.int and b.int and b.n >= 0)
  end
  local result = op == '+' and a.n + b.n or op == '-' and a.n - b.n or a.n * b.n
  return number(result, a.int and b.int)
end

--- The names of the functions formulas may use.
function M.function_names()
  local names = vim.tbl_keys(functions)
  table.sort(names)
  return names
end

---@class OrgFormulaContext
---@field t table the layout
---@field row integer data row of the field being computed
---@field col integer
---@field flags table

--- The value of the field at ROW, COL for a formula.
local function field_value(context, row, col, in_range)
  local text = vim.trim(cell(context.t, row, col))
  local flags = context.flags
  if flags.duration then
    local seconds = duration_seconds(text)
    if seconds then
      return int(seconds)
    end
  end
  if text == '' then
    if in_range and not flags.empty then
      return nil
    end
    return int(0)
  end
  local number = M.parse_number(text)
  if number then
    return number
  end
  if flags.numbers then
    local prefix = text:match('^[+-]?%d+%.?%d*') or text:match('^[+-]?%.%d+')
    return prefix and (M.parse_number(prefix) or float(tonumber(prefix))) or int(0)
  end
  error(('"%s" is not a number'):format(text), 0)
end

local function range_value(context, first, last)
  local t = context.t
  local row_a = resolve_row(t, first.row, context.row, 'first')
  local row_b = resolve_row(t, last.row or (first.row and not last.col and first.row) or nil, context.row, 'last')
  local col_a = resolve_col(t, first.col, context.col)
  local col_b = resolve_col(t, last.col or first.col, context.col)
  if not last.row then
    row_b = first.row and row_a or context.row
    if not first.row then
      row_a = context.row
    end
  end
  local out = { vec = true }
  for row = math.min(row_a, row_b), math.max(row_a, row_b) do
    for col = math.min(col_a, col_b), math.max(col_a, col_b) do
      local value = field_value(context, row, col, true)
      if value then
        table.insert(out, value)
      end
    end
  end
  return out
end

--- Work out the expression TEXT.
---@param text string
---@param context OrgFormulaContext
---@return table value a number or a vector
function M.evaluate(text, context)
  local rest = text

  local function skip()
    rest = rest:gsub('^%s+', '')
  end

  local function take(pattern)
    skip()
    local found = rest:match('^' .. pattern)
    if found then
      rest = rest:sub(#found + 1)
    end
    return found
  end

  local expression

  local function primary()
    skip()
    if take('%(') then
      local value = expression()
      if not take('%)') then
        error('a ) is missing', 0)
      end
      return value
    end
    if take('%[') then
      local out = { vec = true }
      if not take('%]') then
        repeat
          table.insert(out, as_number(expression()))
        until not take(',')
        if not take('%]') then
          error('a ] is missing', 0)
        end
      end
      return out
    end
    local first = rest:sub(1, 1)
    if first == '@' or first == '$' then
      local key = rest:match('^%$([%a][%w_]*)')
      if key and not context.t.columns[key] then
        rest = rest:sub(#key + 2)
        local text = context.t.constant(key)
        local seconds = context.flags.duration and duration_seconds(text)
        if seconds then
          return int(seconds)
        end
        local value = M.parse_number(text)
        if not value then
          error(('invalid numeric constant $%s: %s'):format(key, text), 0)
        end
        return value
      end
      local ref, after = read_ref(rest, context.t)
      if not ref then
        error('a reference cannot be read: ' .. rest, 0)
      end
      rest = after
      if ref.row and ref.row.number_of and not ref.col then
        return int(context.row)
      end
      if ref.col and ref.col.number_of and not ref.row then
        return int(context.col)
      end
      if rest:match('^%.%.') then
        local last, after_last = read_ref(rest:sub(3), context.t)
        if not last then
          error('the end of a range cannot be read: ' .. rest, 0)
        end
        rest = after_last
        return range_value(context, ref, last)
      end
      if ref.row and ref.row.hline then
        error('a rule can only be the end of a range', 0)
      end
      local row = resolve_row(context.t, ref.row, context.row)
      local col = resolve_col(context.t, ref.col, context.col)
      return field_value(context, row, col, false)
    end
    local number = take('%d+%.?%d*[eE][+-]?%d+') or take('%.%d+[eE][+-]?%d+') or take('%d+%.%d*') or take('%.%d+')
    if number then
      return float(tonumber(number))
    end
    number = take('%d+')
    if number then
      return int(tonumber(number))
    end
    if rest:match('^remote%s*%(') then
      -- remote(NAME, REF): a field or a range of the table named NAME
      take('remote')
      take('%(')
      local table_name = vim.trim(take('[^,()]+') or '')
      if not take(',') then
        error('remote() needs a table and a reference', 0)
      end
      skip()
      local remote_rows = context.remote and context.remote(table_name)
      if not remote_rows then
        error(('the table "%s" was not found'):format(table_name), 0)
      end
      local remote_t = layout(remote_rows)
      Names.analyze(remote_t, {})
      local there = { t = remote_t, row = remote_t.data[1] or 1, col = 1, flags = context.flags, remote = context.remote }
      local ref, after = read_ref(rest, remote_t)
      if not ref then
        error('a reference cannot be read: ' .. rest, 0)
      end
      rest = after
      local value
      if rest:match('^%.%.') then
        local last, after_last = read_ref(rest:sub(3), remote_t)
        if not last then
          error('the end of a range cannot be read: ' .. rest, 0)
        end
        rest = after_last
        value = range_value(there, ref, last)
      else
        value = field_value(there, resolve_row(remote_t, ref.row, there.row), resolve_col(remote_t, ref.col, there.col), false)
      end
      if not take('%)') then
        error('a ) is missing', 0)
      end
      return value
    end
    local name = take('[%a_][%w_]*')
    if name then
      if not take('%(') then
        error(('"%s" is not known'):format(name), 0)
      end
      local fn = functions[name]
      if not fn then
        error(('the function "%s" is not known'):format(name), 0)
      end
      local args = {}
      if not take('%)') then
        repeat
          table.insert(args, expression())
        until not take(',')
        if not take('%)') then
          error('a ) is missing', 0)
        end
      end
      if #args == 0 then
        error(('"%s" needs an argument'):format(name), 0)
      end
      return fn(args, context.flags)
    end
    error(rest == '' and 'the formula ends too early' or ('cannot read: ' .. rest), 0)
  end

  local unary

  local function power()
    local base = primary()
    skip()
    if rest:sub(1, 2) ~= '!=' and take('!') then
      base = functions.fact({ base })
    end
    if take('%^') then
      return arithmetic('^', base, unary()) -- right associative, and 2^-1
    end
    return base
  end

  unary = function()
    if take('%-') then
      return arithmetic('*', int(-1), unary())
    end
    if take('%+') then
      return unary()
    end
    return power()
  end

  local function product()
    local value = unary()
    while take('%*') do
      value = arithmetic('*', value, unary())
    end
    return value
  end

  -- Calc: `/` and `%` bind less tightly than `*`: 2/3*4 is 2/(3*4)
  local function quotient()
    local value = product()
    while true do
      if take('/') then
        value = arithmetic('/', value, product())
      elseif take('%%') then
        value = arithmetic('%', value, product())
      else
        return value
      end
    end
  end

  local function total()
    local value = quotient()
    while true do
      skip()
      local op = rest:match('^[+-]')
      if not op then
        return value
      end
      rest = rest:sub(2)
      value = arithmetic(op, value, quotient())
    end
  end

  local compare = {
    ['=='] = function(a, b) return a == b end,
    ['!='] = function(a, b) return a ~= b end,
    ['<='] = function(a, b) return a <= b end,
    ['>='] = function(a, b) return a >= b end,
    ['<'] = function(a, b) return a < b end,
    ['>'] = function(a, b) return a > b end,
  }

  local function comparison()
    local value = total()
    while true do
      local op = take('[=!<>]=') or take('[<>]')
      if not op then
        return value
      end
      local right = as_number(total())
      value = int(compare[op](as_number(value).n, right.n) and 1 or 0)
    end
  end

  local function conjunction()
    local value = comparison()
    while take('&&') do
      local right = as_number(comparison())
      value = int((as_number(value).n ~= 0 and right.n ~= 0) and 1 or 0)
    end
    return value
  end

  expression = function()
    local value = conjunction()
    while take('||') do
      local right = as_number(conjunction())
      value = int((as_number(value).n ~= 0 or right.n ~= 0) and 1 or 0)
    end
    return value
  end

  local value = expression()
  skip()
  if rest ~= '' then
    error('cannot read: ' .. rest, 0)
  end
  return value
end

--- The text a result is written as.
---@param value table
---@param flags table from the format part
---@return string
function M.format_result(value, flags)
  if not value.vec and (value.n ~= value.n or math.abs(value.n) == math.huge) then
    error('result outside numeric range', 0)
  end
  if value.vec then
    local parts = {}
    for _, item in ipairs(value) do
      table.insert(parts, M.format_number(item))
    end
    return '[' .. table.concat(parts, ', ') .. ']'
  end
  if flags.duration then
    return format_duration(value.n, flags.duration)
  end
  if flags.printf then
    local conversion = flags.printf:sub(-1)
    if conversion == 's' then
      return flags.printf:format(M.format_number(value))
    end
    if conversion == 'd' or conversion == 'i' or conversion == 'x' or conversion == 'X' then
      return flags.printf:format(value.n < 0 and math.ceil(value.n) or math.floor(value.n))
    end
    return flags.printf:format(value.n)
  end
  if not value.int and flags.fixed then
    return ('%.' .. math.min(12, flags.fixed) .. 'f'):format(value.n) .. (flags.fixed == 0 and '.' or '')
  end
  if not value.int and flags.scientific then
    local places = math.max(1, math.min(12, flags.scientific)) - 1
    local mantissa, exp = ('%.' .. places .. 'e'):format(value.n):match('^(.+)e([+-]%d+)$')
    return mantissa:gsub('(%..-)0+$', '%1'):gsub('%.$', '') .. 'e' .. tonumber(exp)
  end
  return M.format_number(value, flags.precision and math.max(1, math.min(12, flags.precision)))
end

---------------------------------------------------------------------------
-- A whole table

--- A column index or a list of { row, col } in data rows.
--- Returns the kind too: 'column' formulas give way to 'field' formulas.
local function targets(t, lhs)
  local ref, rest = read_ref(lhs)
  if not ref then
    error('the left side cannot be read: ' .. lhs, 0)
  end
  local out = {}
  if rest:match('^%.%.') then
    local last, tail = read_ref(rest:sub(3))
    if not last or vim.trim(tail) ~= '' then
      error('the left side cannot be read: ' .. lhs, 0)
    end
    local row_a = resolve_row(t, ref.row, 1, 'first')
    local row_b = resolve_row(t, last.row or ref.row, 1, 'last')
    local col_a = resolve_col(t, ref.col, 1)
    local col_b = resolve_col(t, last.col or ref.col, 1)
    for row = math.min(row_a, row_b), math.max(row_a, row_b) do
      for col = math.min(col_a, col_b), math.max(col_a, col_b) do
        table.insert(out, { row, col })
      end
    end
    return out, 'field'
  end
  if vim.trim(rest) ~= '' then
    error('the left side cannot be read: ' .. lhs, 0)
  end
  for _, spec in ipairs({ ref.row or {}, ref.col or {} }) do
    if spec.relative_by or spec.relative or spec.number_of then
      error('the left side must name a fixed field: ' .. lhs, 0)
    end
  end
  if not ref.row then
    local col = resolve_col(t, ref.col, 1)
    -- A column job needs only its index. Do not allocate a target for
    -- every row when navigating one automatically calculated row.
    return col, 'column'
  end
  local row = resolve_row(t, ref.row, 1, 'first')
  if not ref.col then
    for col = 1, t.width do
      table.insert(out, { row, col })
    end
    return out, 'field'
  end
  return { { row, resolve_col(t, ref.col, 1) } }, 'field'
end

--- Apply FORMULAS to ROWS. Column formulas run first, row by row, and leave
--- out the header (the rows above the first rule) and every field that has
--- a formula of its own; then the field formulas run in their order.
---@param rows OrgTableRows
---@param formulas OrgTableFormula[]
---@return OrgTableRows new_rows, string[] problems
---@param opts? { remote?: fun(name: string): table?, constants?: table, property?: fun(name: string): string?, only_row?: integer }
function M.calculate(rows, formulas, opts)
  opts = opts or {}
  local new_rows = {}
  for i, row in ipairs(rows) do
    new_rows[i] = row == 'hr' and 'hr' or vim.deepcopy(row)
  end
  local t = layout(new_rows)
  -- a column formula for a column past the last one adds columns (as Emacs does)
  local wanted = t.width
  for _, formula in ipairs(formulas) do
    local column = tonumber((formula.lhs or ''):match('^%$(%d+)$'))
    if column and column > wanted and column <= t.width + 20 then
      wanted = column
    end
  end
  for _, i in ipairs(t.data) do
    for col = #new_rows[i] + 1, wanted do
      new_rows[i][col] = ''
    end
  end
  if wanted > t.width then
    t = layout(new_rows)
  end
  Names.analyze(t, opts)
  local problems = {}
  local first_row = t.marked and 1 or (t.hlines[1] or 0) + 1

  -- Emacs sorts the formulas by their left sides as text before it runs them
  local ordered = {}
  for i, formula in ipairs(formulas) do
    ordered[i] = { formula = formula, index = i }
  end
  table.sort(ordered, function(a, b)
    if a.formula.lhs ~= b.formula.lhs then
      return a.formula.lhs < b.formula.lhs
    end
    return a.index < b.index
  end)

  local column_jobs, field_jobs, own = {}, {}, {}
  for _, entry in ipairs(ordered) do
    local formula = entry.formula
    local ok, fields, kind = pcall(targets, t, Names.destination(t, formula.lhs))
    if not ok then
      table.insert(problems, ('%s: %s'):format(formula.text, fields))
    elseif kind == 'column' then
      table.insert(column_jobs, { formula = formula, col = fields })
    else
      table.insert(field_jobs, { formula = formula, fields = fields })
      for _, field in ipairs(fields) do
        own[field[1] .. ',' .. field[2]] = true
      end
    end
  end

  local function compute(formula, row, col)
    if opts.only_row and t.data[row] ~= opts.only_row then
      return
    end
    local flags = parse_format(formula.format or t.values['%'])
    local ok, text = pcall(function()
      local value = M.evaluate(formula.rhs, { t = t, row = row, col = col, flags = flags, remote = opts.remote })
      local result = M.format_result(value, flags)
      if result == '#ERROR' then
        error('result outside numeric range', 0)
      end
      return result
    end)
    if not ok then
      table.insert(problems, ('%s at @%d$%d: %s'):format(formula.text, row, col, text))
      text = '#ERROR'
    end
    new_rows[t.data[row]][col] = text
  end

  for row = first_row, #t.data do
    if (not opts.only_row or t.data[row] == opts.only_row) and Names.selected(t, row) then
      for _, job in ipairs(column_jobs) do
        local col = job.col
        if col and not own[row .. ',' .. col] then
          compute(job.formula, row, col)
        end
      end
    end
  end
  for _, job in ipairs(field_jobs) do
    for _, field in ipairs(job.fields) do
      compute(job.formula, field[1], field[2])
    end
  end
  return new_rows, problems
end

---------------------------------------------------------------------------
-- Keeping formulas right when rows and columns move

--- Rewrite the fixed references of a `#+TBLFM:` line. KEY is `$` for
--- columns or `@` for rows; MAP gives the new number of an old one, or
--- 'INVALID' for one that is gone. A formula whose left side is gone is
--- dropped. Relative references (`$-1`) are left alone.
---@param line string
---@param key '$' | '@'
---@param map fun(n: integer): integer | 'INVALID'
---@return string | nil line nil when no formula is left
function M.fix_references(line, key, map)
  local head, body = line:match('^(%s*#%+[Tt][Bb][Ll][Ff][Mm]:%s*)(.-)%s*$')
  if not head then
    return line
  end
  local kept = {}
  for _, part in ipairs(vim.split(body, '::', { plain = true })) do
    local fixed = part:gsub(vim.pesc(key) .. '(%d+)', function(digits)
      return key .. tostring(map(tonumber(digits)))
    end)
    local lhs = fixed:match('^([^=]*)=') or ''
    if not lhs:find('INVALID', 1, true) and vim.trim(fixed) ~= '' then
      table.insert(kept, fixed)
    end
  end
  if #kept == 0 then
    return nil
  end
  return head .. table.concat(kept, '::')
end

--- The map for one structure command, or nil when references stay as they
--- are. OLD_ROWS is the table before, R and C the cursor then, NEW_R the row
--- of the cursor afterwards.
---@return '$' | '@' | nil key, (fun(n: integer): integer | 'INVALID') | nil map
function M.reference_map(operation, old_rows, r, c, new_rows, new_r, args)
  local function data_index(rows, row)
    local count = 0
    for i = 1, row do
      if rows[i] ~= 'hr' then
        count = count + 1
      end
    end
    return count
  end
  local function swap(a, b)
    return function(n)
      return n == a and b or (n == b and a or n)
    end
  end
  if operation == 'move_column' then
    return '$', swap(c, c + args[1])
  elseif operation == 'delete_column' then
    return '$', function(n)
      return n == c and 'INVALID' or (n > c and n - 1 or n)
    end
  elseif operation == 'insert_column' then
    return '$', function(n)
      return n >= c and n + 1 or n
    end
  elseif operation == 'move_row' then
    if old_rows[r] == 'hr' then
      return nil
    end
    local before, after = data_index(old_rows, r), data_index(new_rows, new_r)
    if before == after then
      return nil -- it changed places with a rule
    end
    return '@', swap(before, after)
  elseif operation == 'delete_row' then
    if old_rows[r] == 'hr' then
      return nil
    end
    local d = data_index(old_rows, r)
    return '@', function(n)
      return n == d and 'INVALID' or (n > d and n - 1 or n)
    end
  elseif operation == 'insert_row' then
    local d = data_index(old_rows, r - 1) + 1
    return '@', function(n)
      return n >= d and n + 1 or n
    end
  end
  return nil
end

---------------------------------------------------------------------------
-- At the cursor

--- The table the cursor is in or whose `#+TBLFM:` line it is on: first and
--- last line of the table and the last of the formula lines after it.
---@return integer | nil first, integer | nil last, integer | nil last_formula
function M.find(lines, lnum)
  local tables = require('orgmode.org.structure.table')
  local at = lnum
  while M.is_tblfm_line(lines[at]) do
    at = at - 1
  end
  local first, last = tables.bounds(lines, at)
  if not first then
    return nil
  end
  local last_formula = last
  while M.is_tblfm_line(lines[last_formula + 1]) do
    last_formula = last_formula + 1
  end
  return first, last, last_formula
end

--- The rows of the table named NAME in LINES: the table after a line
--- `#+NAME: NAME`, or the first table of the entry whose ID is NAME.
function M.named_table(lines, name)
  local tables = require('orgmode.org.structure.table')
  local start
  for row, line in ipairs(lines) do
    local found = line:match('^%s*#%+[Nn][Aa][Mm][Ee]:%s*(.-)%s*$') or line:match('^%s*#%+[Tt][Bb][Ll][Nn][Aa][Mm][Ee]:%s*(.-)%s*$')
    if found == name then
      start = row + 1
      break
    end
  end
  if not start then
    for row, line in ipairs(lines) do
      if line:match('^%s*:ID:%s*(.-)%s*$') == name then
        start = row + 1
        break
      end
    end
  end
  if not start then
    return nil
  end
  -- keywords between the name and the table are passed over; for an ID
  -- the table may stand anywhere in the entry
  local by_id = not (lines[start - 1] or ''):match('^%s*#%+')
  local first
  for row = start, #lines do
    local line = lines[row]
    if line:match('^%s*|') then
      first = row
      break
    end
    if line:match('^%*+%s') or (not by_id and not line:match('^%s*#%+')) then
      break
    end
  end
  if not first then
    return nil
  end
  local last = first
  while lines[last + 1] and lines[last + 1]:match('^%s*|') do
    last = last + 1
  end
  return (tables.parse(vim.list_slice(lines, first, last)))
end

-- Resolve file-local names in the source buffer. Both direct commands
-- and the formula editor use this path, before writing any changes.
function M.render(lines, first, last, formulas, only_row)
  local tables = require('orgmode.org.structure.table')
  local rows, indent = tables.parse(vim.list_slice(lines, first, last))
  local properties, remote = {}, {}
  local new_rows, problems = M.calculate(rows, formulas, {
    constants = Names.constants(lines),
    only_row = only_row,
    property = function(key)
      if properties[key] == nil then
        local headline = require('orgmode').files:get_closest_headline_or_nil({ first, 0 })
        properties[key] = headline and headline:get_property(key, true) or false
      end
      return properties[key] or nil
    end,
    remote = function(name)
      if remote[name] == nil then
        remote[name] = M.named_table(lines, name) or false
      end
      return remote[name] or nil
    end,
  })
  return tables.render(new_rows, indent), problems
end

--- Recalculate a whole table, or just the current # row during navigation.
---@param automatic? boolean
---@return boolean
function M.recalculate(automatic)
  if automatic then
    if
      not require('orgmode.config').org_table_allow_automatic_line_recalculation
      or not vim.api.nvim_get_current_line():match('^%s*|%s*#%s*|')
    then
      return false
    end
  end
  local tables = require('orgmode.org.structure.table')
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local first, last, last_formula = M.find(lines, cursor[1])
  if not first then
    return false
  end
  local formulas = M.parse_tblfm(vim.list_slice(lines, last + 1, last_formula))
  if #formulas == 0 then
    if automatic then return false end
    vim.notify('[orgplus] this table has no #+TBLFM: line', vim.log.levels.WARN)
    return true
  end
  local column = cursor[1] <= last and tables.column_at(lines[cursor[1]], cursor[2]) or nil
  local new_lines, problems = M.render(lines, first, last, formulas, automatic and cursor[1] - first + 1 or nil)
  if #problems > 0 then
    vim.notify('[orgplus] table formulas:\n' .. table.concat(problems, '\n'), vim.log.levels.WARN)
    -- A navigation key must not replace a saved value with an error.
    if automatic then
      return false
    end
  end
  if not vim.deep_equal(new_lines, vim.list_slice(lines, first, last)) then
    vim.api.nvim_buf_set_lines(0, first - 1, last, false, new_lines)
  end
  if column then
    local line = new_lines[cursor[1] - first + 1]
    local at_end = cursor[2] == #lines[cursor[1]]
    vim.api.nvim_win_set_cursor(0, { cursor[1], at_end and #line or tables.cell_col(line, column) })
  end
  return true
end

M._read_text = function(prompt, default)
  local ok, text = pcall(vim.fn.input, { prompt = prompt, default = default or '', cancelreturn = vim.NIL })
  if not ok or text == vim.NIL then
    return nil
  end
  return text
end

--- Ask for the formula of the column ('column') or the field ('field') at
--- the cursor, store it on the `#+TBLFM:` line and work the table out. An
--- empty answer removes the formula.
---@param kind 'column' | 'field'
---@param text? string the formula; asked for when nil
---@return boolean done
function M.set_formula(kind, text)
  local tables = require('orgmode.org.structure.table')
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local first, last = tables.bounds(lines, cursor[1])
  if not first then
    return false
  end
  local rows = tables.parse(vim.list_slice(lines, first, last))
  local r = cursor[1] - first + 1
  if rows[r] == 'hr' then
    vim.notify('[orgplus] the cursor is on a rule', vim.log.levels.WARN)
    return true
  end
  local c = math.min(tables.column_at(lines[cursor[1]], cursor[2]), math.max(tables.width(rows), 1))
  local data_row = 0
  for i = 1, r do
    data_row = data_row + (rows[i] ~= 'hr' and 1 or 0)
  end
  local lhs = kind == 'field' and ('@%d$%d'):format(data_row, c) or ('$%d'):format(c)

  local _, _, last_formula = M.find(lines, cursor[1])
  local formulas = M.parse_tblfm(vim.list_slice(lines, last + 1, last_formula))
  local current
  for _, formula in ipairs(formulas) do
    if formula.lhs == lhs then
      current = formula.text:match('^[^=]*=%s*(.*)$')
    end
  end
  text = text or M._read_text(lhs .. '=', current)
  if not text then
    return true
  end
  text = vim.trim(text):gsub('^=', '')

  local parts, replaced = {}, false
  for _, formula in ipairs(formulas) do
    if formula.lhs == lhs then
      if text ~= '' and not replaced then
        table.insert(parts, lhs .. '=' .. text)
      end
      replaced = true
    else
      table.insert(parts, formula.text)
    end
  end
  if not replaced and text ~= '' then
    table.insert(parts, lhs .. '=' .. text)
  end
  local indent = lines[first]:match('^%s*')
  local new_formula_lines = #parts > 0 and { indent .. '#+TBLFM: ' .. table.concat(parts, '::') } or {}
  vim.api.nvim_buf_set_lines(0, last, last_formula, false, new_formula_lines)
  if #parts > 0 then
    M.recalculate()
  end
  return true
end

return M
