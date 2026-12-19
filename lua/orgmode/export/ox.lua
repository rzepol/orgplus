-- What every export format needs before it writes anything: the options of
-- the document, `#+INCLUDE:`, which entries are left out, the numbers of
-- the headings, where links point and the numbers of the footnotes.
-- (Emacs: ox.el.)
local Parse = require('orgmode.export.parse')

local M = {}

M.defaults = {
  toc = true, -- true, false or a depth
  num = true, -- true, false or a depth
  H = 3,
  todo = true,
  tags = true,
  pri = false,
  ['^'] = true, -- true, false or '{}'
  ['-'] = true,
  ['*'] = true,
  e = true,
  f = true,
  d = { 'not', 'LOGBOOK' },
  p = false,
  c = false,
  prop = false,
  ['<'] = true,
  ['|'] = true,
  ['\\n'] = false,
  title = true,
  author = true,
  date = true,
  email = false,
  creator = false,
  stat = true,
  tasks = true,
  arch = 'headline',
  ['broken-links'] = false,
  tex = true,
  timestamp = true,
  [':'] = true,
}

local function read_option(value)
  if value == 't' or value == 'yes' then
    return true
  elseif value == 'nil' or value == 'no' then
    return false
  elseif tonumber(value) then
    return tonumber(value)
  end
  local list = value:match('^%((.*)%)$')
  if list then
    local items = {}
    for word in list:gmatch('"([^"]*)"') do
      table.insert(items, word)
    end
    if list:match('^%s*not%s') then
      table.insert(items, 1, 'not')
    end
    return items
  end
  return value
end

---@param text string the value of an `#+OPTIONS:` line
---@param into table
function M.read_options(text, into)
  local pos = 1
  while true do
    pos = text:find('%S', pos)
    if not pos then
      break
    end
    local key
    if text:sub(pos, pos + 1) == '::' then
      -- the key for fixed-width lines is itself a colon
      key = ':'
    else
      key = text:match('^([^%s:]+):', pos)
    end
    if not key then
      pos = (text:find('%s', pos) or #text) + 1
    else
      local at = pos + #key + 1
      local value = text:match('^%b()', at) or text:match('^%S*', at)
      into[key] = read_option(value)
      pos = at + #value
    end
  end
  return into
end

--------------------------------------------------------------------------
-- #+BIND:

-- The Emacs variables that have a setting here: the name of the option on
-- an `#+OPTIONS:` line.
M.bind_options = {
  ['org-export-with-toc'] = 'toc',
  ['org-export-with-section-numbers'] = 'num',
  ['org-export-headline-levels'] = 'H',
  ['org-export-with-todo-keywords'] = 'todo',
  ['org-export-with-tags'] = 'tags',
  ['org-export-with-priority'] = 'pri',
  ['org-export-with-sub-superscripts'] = '^',
  ['org-export-with-special-strings'] = '-',
  ['org-export-with-emphasize'] = '*',
  ['org-export-with-entities'] = 'e',
  ['org-export-with-footnotes'] = 'f',
  ['org-export-with-drawers'] = 'd',
  ['org-export-with-planning'] = 'p',
  ['org-export-with-clocks'] = 'c',
  ['org-export-with-properties'] = 'prop',
  ['org-export-with-timestamps'] = '<',
  ['org-export-with-tables'] = '|',
  ['org-export-preserve-breaks'] = '\\n',
  ['org-export-with-title'] = 'title',
  ['org-export-with-author'] = 'author',
  ['org-export-with-date'] = 'date',
  ['org-export-with-email'] = 'email',
  ['org-export-with-creator'] = 'creator',
  ['org-export-with-statistics-cookies'] = 'stat',
  ['org-export-with-tasks'] = 'tasks',
  ['org-export-with-archived-trees'] = 'arch',
  ['org-export-with-broken-links'] = 'broken-links',
  ['org-export-with-latex'] = 'tex',
  ['org-export-time-stamp-file'] = 'timestamp',
  ['org-export-with-fixed-width'] = ':',
}

---Apply the `#+BIND: variable value` lines (Emacs: only when
---org-export-allow-bind-keywords is set). A variable with an option of its
---own sets that option; any other is kept by name for the exporter to ask.
---@param lines string[]
---@param options table changed in place
---@return table<string, any> bound every variable by name
function M.read_binds(lines, options)
  local bound = {}
  local ok, config = pcall(require, 'orgmode.config')
  if not (ok and config.org_export_allow_bind_keywords) then
    return bound
  end
  for _, line in ipairs(lines) do
    local name, value = line:match('^#%+[Bb][Ii][Nn][Dd]:%s*(%S+)%s+(.-)%s*$')
    if name then
      value = value:gsub("^'", '')
      local quoted = value:match('^"(.*)"$')
      local read = quoted or read_option(value)
      bound[name] = read
      if M.bind_options[name] then
        options[M.bind_options[name]] = read
      end
    end
  end
  return bound
end

--------------------------------------------------------------------------
-- #+INCLUDE:

local function include_lines(line, dir, depth)
  local rest = line:match('^%s*#%+[Ii][Nn][Cc][Ll][Uu][Dd][Ee]:%s*(.-)%s*$')
  local path, args = rest:match('^"([^"]+)"%s*(.*)$')
  if not path then
    path, args = rest:match('^(%S+)%s*(.*)$')
  end
  if not path then
    return {}
  end
  local search
  local file, option = path:match('^(.-)::(.+)$')
  if file then
    path, search = file, option
  end
  path = vim.fn.expand(path)
  if not path:match('^/') then
    path = dir .. '/' .. path
  end
  if vim.fn.filereadable(path) ~= 1 then
    error(('Cannot include file %s'):format(path), 0)
  end
  local lines = vim.fn.readfile(path)
  if search then
    -- an entry by its heading or CUSTOM_ID
    local first, last, level
    for index, text in ipairs(lines) do
      local stars, title = text:match('^(%*+)%s+(.-)%s*$')
      if first and stars and #stars <= level then
        last = index - 1
        break
      end
      if not first then
        local wanted = search:gsub('^%*', '')
        if stars and (title == wanted or title:gsub('%s+:[%w_@#%%:]+:$', '') == wanted) then
          first, level = index, #stars
        elseif search:sub(1, 1) == '#' and text:match('^%s*:CUSTOM_ID:%s*(.-)%s*$') == search:sub(2) then
          for back = index, 1, -1 do
            local back_stars = lines[back]:match('^(%*+)%s')
            if back_stars then
              first, level = back, #back_stars
              break
            end
          end
        end
      end
    end
    if not first then
      error(('Cannot find %s in %s'):format(search, path), 0)
    end
    lines = vim.list_slice(lines, first, last or #lines)
    if args:match(':only%-contents%s+t') then
      table.remove(lines, 1)
      while lines[1] and (lines[1]:match('^%s*:%S+:') or lines[1]:match('^%s*[A-Z]+:%s*[<%[]')) do
        local is_end = lines[1]:match('^%s*:END:%s*$')
        table.remove(lines, 1)
        if is_end then
          break
        end
      end
    end
  end
  local range = args:match(':lines%s+"([^"]*)"')
  if range then
    local from, to = range:match('^(%d*)%-(%d*)$')
    from = tonumber(from) or 1
    to = tonumber(to) or (#lines + 1)
    lines = vim.list_slice(lines, from, to - 1)
  end
  local wrap = args:match('^(%a+)')
  if wrap == 'src' or wrap == 'example' or wrap == 'export' then
    local param = args:match('^%a+%s+([^:%s]%S*)') or ''
    local out = { ('#+begin_%s%s'):format(wrap, param ~= '' and (' ' .. param) or '') }
    for _, text in ipairs(lines) do
      table.insert(out, (text:gsub('^(%s*)([%*#])', '%1,%2', 1)))
    end
    table.insert(out, '#+end_' .. wrap)
    return out
  elseif wrap and wrap ~= '' and not args:match('^:') then
    local out = { '#+begin_' .. wrap }
    vim.list_extend(out, lines)
    table.insert(out, '#+end_' .. wrap)
    return out
  end
  -- an org file: its own includes, and its headings below `:minlevel`
  lines = M.expand_includes(lines, vim.fn.fnamemodify(path, ':h'), depth + 1)
  local minlevel = tonumber(args:match(':minlevel%s+(%d+)'))
  if minlevel then
    local lowest
    for _, text in ipairs(lines) do
      local stars = text:match('^(%*+)%s')
      if stars then
        lowest = lowest and math.min(lowest, #stars) or #stars
      end
    end
    if lowest and lowest < minlevel then
      local extra = ('*'):rep(minlevel - lowest)
      for index, text in ipairs(lines) do
        if text:match('^%*+%s') then
          lines[index] = extra .. text
        end
      end
    end
  end
  return lines
end

---@param lines string[]
---@param dir string directory that relative names start from
---@param depth? integer
---@return string[]
function M.expand_includes(lines, dir, depth)
  depth = depth or 0
  if depth > 10 then
    error('Files include each other', 0)
  end
  local out = {}
  local in_block
  for _, line in ipairs(lines) do
    local low = line:lower()
    if in_block then
      if low:match('^%s*#%+end_' .. in_block) then
        in_block = nil
      end
      table.insert(out, line)
    elseif low:match('^%s*#%+begin_(%S+)') then
      in_block = vim.pesc(low:match('^%s*#%+begin_(%S+)'))
      table.insert(out, line)
    elseif low:match('^%s*#%+include:') then
      vim.list_extend(out, include_lines(line, dir, depth))
    else
      table.insert(out, line)
    end
  end
  return out
end

--------------------------------------------------------------------------
-- Source blocks: `:exports`

---Leave out the code or the results of source blocks, as `:exports` says.
---Evaluation, if opted into, has already finished on the export copy.
---@param lines string[]
---@return string[]
function M.apply_exports(lines, outer)
  local Core = require('orgmode.babel.core')
  local ok, blocks = pcall(Core.blocks, lines)
  if not ok then
    return lines
  end
  if #blocks == 0 then return lines end
  local Exec = require('orgmode.babel.exec')
  local ctx = { lines = lines, outer = outer, default_args = require('orgmode.babel').default_args() }
  local drop = {}
  for _, block in ipairs(blocks) do
    if not block.is_result then
      local is_call = block.kind == 'call'
      local params_ok, params = pcall(Exec.params, ctx, block)
      local exports = params_ok and params.values[':exports'] or (is_call and 'results' or 'code')
      if is_call or exports == 'results' or exports == 'none' then
        local last = block.finish
        while lines[last + 1] and lines[last + 1]:match('^%s*$') do
          last = last + 1
        end
        for row = block.first or block.begin, last do
          drop[row] = true
        end
      end
      if exports == 'code' or exports == 'none' then
        local row = Core.find_result(lines, block)
        if row then
          -- with the empty lines after it, as when Emacs removes a result
          local first, last = row, Core.result_end(lines, row)
          while lines[last + 1] and lines[last + 1]:match('^%s*$') do
            last = last + 1
          end
          for index = first, last do
            drop[index] = true
          end
        end
      end
    end
  end
  if not next(drop) then
    return lines
  end
  local out = {}
  for row, line in ipairs(lines) do
    if not drop[row] then
      table.insert(out, line)
    end
  end
  return out
end

--------------------------------------------------------------------------
-- Walking the tree

---Call `fn(node, parent)` for every element and object below a node.
function M.walk(node, fn, parent)
  if node.type then
    fn(node, parent)
  end
  if node.type == 'headline' or node.type == 'document' then
    for _, object in ipairs(node.title or {}) do
      M.walk(object, fn, node)
    end
    for _, element in ipairs(node.section or {}) do
      M.walk(element, fn, node)
    end
    -- the entries below are not part of this one's text
    return
  elseif node.type == 'plain_list' then
    for _, item in ipairs(node.items) do
      for _, object in ipairs(item.tag or {}) do
        M.walk(object, fn, node)
      end
      for _, element in ipairs(item.children) do
        M.walk(element, fn, item)
      end
    end
    return
  elseif node.type == 'table' then
    for _, row in ipairs(node.rows) do
      for _, objects in ipairs(row.objects or {}) do
        for _, object in ipairs(objects) do
          M.walk(object, fn, node)
        end
      end
    end
    return
  end
  for _, child in ipairs(node.caption or {}) do
    M.walk(child, fn, node)
  end
  for _, child in ipairs(node.definition or {}) do
    M.walk(child, fn, node)
  end
  for _, child in ipairs(node.children or {}) do
    M.walk(child, fn, node)
  end
end

--------------------------------------------------------------------------
-- Smart quotes (`#+OPTIONS: ':t`), as org-export--smart-quote-status
-- decides them.

local quote_codes = {
  ['primary-opening'] = '\14',
  ['primary-closing'] = '\15',
  ['secondary-opening'] = '\16',
  ['secondary-closing'] = '\17',
  apostrophe = '\18',
}
local quote_names = {}
for name, code in pairs(quote_codes) do
  quote_names[code] = name
end

local function is_blank(char)
  return char:match('^%s$') ~= nil
end

-- a word character, punctuation or a symbol
local function is_wordish(char)
  return not is_blank(char) and not char:match('^[%(%)%[%]{}"]$')
end

---The status of every quote in the texts of one paragraph, title or cell.
---The texts inside a link, bold text and the like are read again on
---their own: there the object is what holds them.
---@param list table[] objects
local function quote_statuses(list)
  local direct = {}
  for _, node in ipairs(list) do
    direct[node] = true
  end
  local texts = {} -- { node, statuses = { { value } } }
  local level1_open = false
  local function visit(objects)
    for index, node in ipairs(objects) do
      if node.type == 'text' then
        local text = node.value
        local statuses = {}
        local start = 1
        while true do
          start = text:find('[\'"]', start)
          if not start then
            break
          end
          local status
          if text:sub(start, start) == '"' then
            level1_open = not level1_open
            status = level1_open and 'primary-opening' or 'primary-closing'
          elseif not level1_open then
            status = 'apostrophe'
          else
            local previous, following
            if start > 1 then
              previous = text:sub(start - 1, start - 1)
            else
              local sibling = objects[index - 1]
              if sibling then
                previous = sibling.type == 'text' and sibling.value:sub(-1) or 'no-blank'
              end
            end
            if start < #text then
              following = text:sub(start + 1, start + 1)
            else
              local sibling = objects[index + 1]
              if sibling then
                following = sibling.type == 'text' and sibling.value:sub(1, 1) or 'no-blank'
              end
            end
            local function char(value)
              return value ~= nil and value ~= 'no-blank'
            end
            local allow_open = (previous == nil or (char(previous) and (previous == '"' or is_blank(previous) or previous:match('^[%(%[{]$'))))
              and (following == 'no-blank' or (char(following) and is_wordish(following)))
            local allow_close = (previous == 'no-blank' or (char(previous) and is_wordish(previous)))
              and (following == nil or (char(following) and (is_blank(following) or following:match('^[%)%]}]$') or following == '"' or following:match('^%p$'))))
            if allow_open and not allow_close then
              status = 'secondary-opening'
            elseif allow_close and not allow_open then
              status = 'secondary-closing'
            else
              status = 'apostrophe'
            end
          end
          table.insert(statuses, { status })
          start = start + 1
        end
        if #statuses > 0 then
          table.insert(texts, { node = node, statuses = statuses })
        end
      else
        if node.children then
          visit(node.children)
        end
        if node.type == 'footnote_reference' and node.definition then
          visit(node.definition)
        end
      end
    end
  end
  visit(list)
  -- quotes that are not balanced are apostrophes, or stay as they are
  local primary, secondary = {}, {}
  local flat = {}
  for _, entry in ipairs(texts) do
    for _, status in ipairs(entry.statuses) do
      table.insert(flat, status)
      local value = status[1]
      if value == 'primary-opening' then
        table.insert(primary, status)
      elseif value == 'secondary-opening' then
        table.insert(secondary, status)
      elseif value == 'secondary-closing' then
        if #secondary > 0 then
          table.remove(secondary)
        else
          status[1] = 'apostrophe'
        end
      elseif value == 'primary-closing' then
        for _, opening in ipairs(secondary) do
          opening[1] = 'apostrophe'
        end
        secondary = {}
        table.remove(primary)
      end
    end
  end
  if #primary > 0 then
    local unclosed = primary[#primary]
    local after = false
    for _, status in ipairs(flat) do
      if status == unclosed then
        after = true
      end
      if after and (status[1] == 'secondary-opening' or status[1] == 'secondary-closing') then
        status[1] = 'apostrophe'
      end
    end
    unclosed[1] = false
  end
  for _, entry in ipairs(texts) do
    if direct[entry.node] then
      local index = 0
      entry.node.quoted = entry.node.value:gsub('[\'"]', function(quote)
        index = index + 1
        local status = entry.statuses[index][1]
        return status and quote_codes[status] or quote
      end)
    end
  end
  for _, node in ipairs(list) do
    if node.type ~= 'text' then
      if node.children then
        quote_statuses(node.children)
      end
      if node.type == 'footnote_reference' and node.definition then
        quote_statuses(node.definition)
      end
    end
  end
end

---Mark the quotes of every text of the document (`node.quoted`).
function M.smart_quotes(doc, info)
  local elements
  local function parent(list)
    if list and #list > 0 then
      quote_statuses(list)
    end
  end
  local function element(node)
    parent(node.caption)
    if node.type == 'paragraph' or node.type == 'verse_block' then
      parent(node.children)
    elseif node.type == 'plain_list' then
      for _, item in ipairs(node.items) do
        parent(item.tag)
        elements(item.children)
      end
    elseif node.type == 'table' then
      for _, row in ipairs(node.rows) do
        for _, cell in ipairs(row.objects or {}) do
          parent(cell)
        end
      end
    elseif node.children and node.type ~= 'headline' then
      elements(node.children)
    end
  end
  elements = function(list)
    for _, node in ipairs(list or {}) do
      element(node)
    end
  end
  local function headline(node)
    parent(node.title)
    elements(node.section)
    for _, child in ipairs(node.children or {}) do
      headline(child)
    end
  end
  parent(info.title)
  elements(doc.section)
  for _, child in ipairs(doc.children or {}) do
    headline(child)
  end
  for _, definition in pairs(doc.footnotes or {}) do
    elements(definition.children)
  end
end

---Write the quotes that were marked in a text.
---@param text string what an exporter made of `node.quoted`
---@param info table
---@param encoding 'utf8'|'html'|'latex'
function M.quotes(text, info, encoding)
  if not text:find('[\14-\18]') then
    return text
  end
  local all = require('orgmode.export.quotes')
  local set = all[info.language or 'en'] or all.en
  return (text:gsub('[\14-\18]', function(code)
    local name = quote_names[code]
    return set[name][encoding] or (name:match('^primary') and '"' or "'")
  end))
end

local image_extensions = { jpeg = true, jpg = true, png = true, gif = true, svg = true, webp = true, avif = true }

---A link to a picture, without a description.
function M.is_image(link)
  if link.type ~= 'link' or link.children then
    return false
  end
  if link.kind ~= 'file' and link.kind ~= 'http' and link.kind ~= 'https' and link.kind ~= 'attachment' then
    return false
  end
  local extension = link.path:match('%.(%w+)$')
  return extension ~= nil and image_extensions[extension:lower()] == true
end

---A paragraph that holds one picture and nothing else.
function M.standalone_image(paragraph)
  if paragraph.type ~= 'paragraph' then
    return nil
  end
  local found
  for _, object in ipairs(paragraph.children) do
    if object.type == 'text' then
      if not object.value:match('^%s*$') then
        return nil
      end
    elseif M.is_image(object) and not found then
      found = object
    else
      return nil
    end
  end
  return found
end

--------------------------------------------------------------------------
-- Preparing a document

local function has_tag(headline, tag)
  return vim.tbl_contains(headline.tags, tag)
end

local function any_tag(headline, tags)
  for _, tag in ipairs(tags) do
    if has_tag(headline, tag) then
      return true
    end
  end
  return false
end

---The lines of one entry as a document of their own: the keywords of the
---file, then what is below the heading.
local function subtree_lines(lines, at)
  local level = #(lines[at]:match('^(%*+)%s') or '')
  if level == 0 then
    error('The cursor is not on an entry', 0)
  end
  local out = {}
  for _, line in ipairs(lines) do
    if line:match('^%*+%s') then
      break
    end
    if line:match('^#%+[%w_]+:') then
      table.insert(out, line)
    end
  end
  local last = #lines
  for index = at + 1, #lines do
    local stars = lines[index]:match('^(%*+)%s')
    if stars and #stars <= level then
      last = index - 1
      break
    end
  end
  local properties = {}
  local body_start = at + 1
  local index = at + 1
  if lines[index] and lines[index]:match('^%s*[A-Z]+:%s*[<%[]') then
    index = index + 1
  end
  if lines[index] and lines[index]:match('^%s*:PROPERTIES:%s*$') then
    for j = index + 1, last do
      if lines[j]:match('^%s*:END:%s*$') then
        body_start = j + 1
        break
      end
      local key, value = lines[j]:match('^%s*:(%S+):%s*(.-)%s*$')
      if key then
        properties[key:upper()] = value
      end
    end
  end
  -- the footnotes defined elsewhere in the file, before the text so that
  -- they do not become part of the last entry
  local in_definition, blanks = false, 0
  for index, line in ipairs(lines) do
    local outside = index < at or index > last
    if line:match('^%*+%s') then
      in_definition = false
    elseif line:match('^%[fn:[%w_%-]+%]') then
      in_definition = outside
      blanks = 0
      if outside then
        table.insert(out, '')
      end
    elseif in_definition then
      blanks = line:match('^%s*$') and (blanks + 1) or 0
      if blanks >= 2 then
        in_definition = false
      end
    end
    if in_definition then
      table.insert(out, line)
    end
  end
  table.insert(out, '')
  table.insert(out, '')
  for j = body_start, last do
    table.insert(out, lines[j])
  end
  local heading = lines[at]:gsub('^%*+%s+', '')
  return out, properties, heading
end

local function document_options(lines, keywords, opts, subtree_properties, subtree_heading, doc)
  local options = vim.deepcopy(M.defaults)
  for key, value in pairs(opts.defaults or {}) do
    options[key] = value
  end
  local bound = M.read_binds(lines, options)
  if keywords.OPTIONS then
    M.read_options(keywords.OPTIONS, options)
  end
  if subtree_properties then
    if subtree_properties.EXPORT_OPTIONS then
      M.read_options(subtree_properties.EXPORT_OPTIONS, options)
    end
    for _, key in ipairs({ 'TITLE', 'AUTHOR', 'DATE', 'EMAIL', 'FILE_NAME', 'LANGUAGE' }) do
      if subtree_properties['EXPORT_' .. key] then
        keywords[key == 'FILE_NAME' and 'EXPORT_FILE_NAME' or key] = subtree_properties['EXPORT_' .. key]
      end
    end
    if not subtree_properties.EXPORT_TITLE then
      local heading = Parse.document({ '* ' .. subtree_heading }, { todo_keywords = doc.todo_keywords }).children[1]
      keywords.TITLE = heading.raw_title
    end
  end
  for key, value in pairs(opts.options or {}) do
    options[key] = value
  end

  return options, bound
end

local function prune_document(doc, options, opts)
  local keywords = doc.keywords
  -- which entries are left out
  local exclude = opts.exclude_tags or vim.split(keywords.EXCLUDE_TAGS or 'noexport', '%s+', { trimempty = true })
  local select = vim.split(keywords.SELECT_TAGS or 'export', '%s+', { trimempty = true })
  local filetags = {}
  for tag in (keywords.FILETAGS or ''):gmatch('[^:%s]+') do
    table.insert(filetags, tag)
  end
  local selecting = false
  local function mark_selected(node)
    local found = false
    for _, child in ipairs(node.children) do
      if any_tag(child, select) then
        child.selected = true
        found = true
      elseif mark_selected(child) then
        child.on_path = true
        found = true
      end
    end
    return found
  end
  selecting = mark_selected(doc)
  local function keep(headline)
    if headline.commented or any_tag(headline, exclude) then
      return false
    end
    local tasks = options.tasks
    if headline.todo then
      if tasks == false then
        return false
      elseif tasks == 'todo' and headline.done then
        return false
      elseif tasks == 'done' and not headline.done then
        return false
      elseif type(tasks) == 'table' and not vim.tbl_contains(tasks, headline.todo) then
        return false
      end
    end
    if has_tag(headline, 'ARCHIVE') then
      if options.arch == false then
        return false
      elseif options.arch == 'headline' then
        headline.section = {}
        headline.has_section = false
        headline.children = {}
      end
    end
    return true
  end
  local function prune(node, inside_selected)
    local kept = {}
    for _, child in ipairs(node.children) do
      local wanted = keep(child)
      if wanted and selecting and not inside_selected and not child.selected and not child.on_path then
        wanted = false
      end
      if wanted then
        if selecting and child.on_path and not child.selected and not inside_selected then
          -- only the way to a selected entry: its own text is left out
          child.section = {}
          child.has_section = false
        end
        prune(child, inside_selected or child.selected)
        table.insert(kept, child)
      end
    end
    node.children = kept
  end
  prune(doc, false)
  if selecting then
    doc.section = {}
    doc.has_section = false
  end
  return filetags
end

-- Select only elements that survive the ordinary export rules. Inspect the
-- original document before slicing a subtree or expanding includes, so
-- inherited :eval restrictions survive and included text is never executed.
local function evaluate(lines, opts)
  local doc = Parse.document(lines, { todo_keywords = opts.todo_keywords, source_rows = true })
  local properties, heading
  if opts.subtree then
    local _
    _, properties, heading = subtree_lines(lines, opts.subtree)
  end
  local options = document_options(lines, doc.keywords, opts, properties, heading, doc)
  prune_document(doc, options, opts)
  return require('orgmode.babel').for_export(lines, doc, opts)
end

---@param lines string[]
---@param opts? { filename?: string, subtree?: integer, options?: table, backend?: string, todo_keywords?: table }
---@return table doc, table info
function M.prepare(lines, opts)
  opts = opts or {}
  local dir = opts.filename and vim.fn.fnamemodify(opts.filename, ':p:h') or vim.fn.getcwd()
  if opts.evaluate == true then
    lines = evaluate(lines, opts)
  end
  local subtree_properties, subtree_heading
  local outer = opts.subtree and { lines = lines, row = opts.subtree }
  if opts.subtree then
    lines, subtree_properties, subtree_heading = subtree_lines(lines, opts.subtree)
  end
  lines = M.expand_includes(lines, dir)
  lines = M.apply_exports(lines, outer)
  local filters = require('orgmode.export.filters')
  lines = filters.apply(opts, 'before_parsing', lines)
  local cite = require('orgmode.export.cite').state(lines, opts)
  local doc = Parse.document(lines, {
    filename = opts.filename,
    todo_keywords = opts.todo_keywords,
    cite = cite,
  })
  local keywords = doc.keywords

  local options, bound = document_options(lines, keywords, opts, subtree_properties, subtree_heading, doc)
  options = filters.apply(opts, 'options', options)
  local info = {
    options = options,
    keywords = keywords,
    filename = opts.filename,
    backend = opts.backend,
    bound = bound,
    cite = cite,
    doc = doc,
    title = Parse.inline(keywords.TITLE or ''),
    author = keywords.AUTHOR,
    email = keywords.EMAIL,
    date = keywords.DATE,
    language = keywords.LANGUAGE or 'en',
    footnotes = {},
    footnote_index = {},
    broken = {},
    targets = {},
    radio = {},
    names = {},
    custom_ids = {},
    ids = {},
    headlines = {},
  }

  info.filetags = prune_document(doc, options, opts)

  doc = filters.apply(opts, 'parse_tree', doc, info)
  info.doc = doc
  if cite and cite.csl then
    require('orgmode.export.csl').process(doc, info)
  end
  -- levels and numbers
  local min_level
  local function lowest(node)
    for _, child in ipairs(node.children) do
      min_level = min_level and math.min(min_level, child.level) or child.level
      lowest(child)
    end
  end
  lowest(doc)
  local numbering = {}
  local function unnumbered(headline)
    local node = headline
    while node and node.type == 'headline' do
      local value = node.properties and node.properties.UNNUMBERED
      if value and value ~= 'nil' then
        return true
      end
      node = node.parent
    end
    return false
  end
  local function number(node)
    for _, child in ipairs(node.children) do
      child.parent = node
      child.rel_level = child.level - min_level + 1
      local level = child.rel_level
      local numbered = not unnumbered(child)
      if numbered then
        if type(options.num) == 'number' then
          numbered = level <= options.num
        else
          numbered = options.num ~= false
        end
      end
      if numbered then
        local numbers = {}
        for index = 1, level - 1 do
          numbers[index] = numbering[index] or 0
        end
        numbering[level] = (numbering[level] or 0) + 1
        numbers[level] = numbering[level]
        for index = level + 1, #numbering do
          numbering[index] = 0
        end
        child.numbers = numbers
      end
      child.low_level = type(options.H) == 'number' and level > options.H
      local notoc = child.properties and child.properties.UNNUMBERED == 'notoc'
      child.in_toc = not notoc
      table.insert(info.headlines, child)
      number(child)
    end
  end
  number(doc)

  -- where links can point, and the numbers of captioned things
  local counts = { table = 0, figure = 0, listing = 0 }
  local function collect(node)
    M.walk(node, function(element, parent)
      if element.type == 'radio_target' then
        info.radio[Parse.radio_key(element.value)] = info.radio[Parse.radio_key(element.value)] or element
      end
      if element.type == 'target' then
        info.targets[element.value:lower()] = info.targets[element.value:lower()] or element
        element.inside = parent
      end
      if element.name and element.type ~= 'headline' and not info.names[element.name:lower()] then
        info.names[element.name:lower()] = element
      end
      if element.type == 'table' and element.caption then
        counts.table = counts.table + 1
        element.ordinal = counts.table
      elseif element.type == 'src_block' and element.caption then
        counts.listing = counts.listing + 1
        element.ordinal = counts.listing
      elseif element.type == 'paragraph' and element.caption and M.standalone_image(element) then
        counts.figure = counts.figure + 1
        element.ordinal = counts.figure
      end
    end)
    if node.type == 'headline' then
      local properties = node.properties or {}
      if properties.CUSTOM_ID then
        info.custom_ids[properties.CUSTOM_ID] = node
      end
      if properties.ID then
        info.ids[properties.ID] = node
      end
    end
    for _, child in ipairs(node.children) do
      collect(child)
    end
  end
  collect(doc)

  -- references: stable from one export to the next
  local used = {}
  local serial = 0
  function info.ref(node)
    if node._ref then
      return node._ref
    end
    if node.type == 'headline' and node.properties and node.properties.CUSTOM_ID then
      node._ref = node.properties.CUSTOM_ID
      return node._ref
    end
    serial = serial + 1
    local value = type(node.value) == 'table' and table.concat(node.value, '\n') or node.value
    local seed = (node.type or '') .. ':' .. (node.raw_title or node.name or value or '') .. ':'
    local attempt = 0
    local id
    repeat
      id = 'org' .. vim.fn.sha256(seed .. (node.raw_title and attempt or (serial + attempt))):sub(1, 7)
      attempt = attempt + 1
    until not used[id]
    used[id] = true
    node._ref = id
    return id
  end

  ---The entry, element or target a link inside the document points to.
  function info.resolve(link)
    if link.kind == 'radio' then
      return info.radio[Parse.radio_key(link.path)]
    elseif link.kind == 'custom-id' then
      return info.custom_ids[link.path]
    elseif link.kind == 'id' then
      return info.ids[link.path]
    elseif link.kind ~= 'fuzzy' then
      return nil
    end
    local path = link.path:lower():gsub('%s+', ' ')
    local function by_title(text)
      for _, headline in ipairs(info.headlines) do
        if headline.raw_title:lower():gsub('%s+', ' ') == text then
          return headline
        end
      end
    end
    if path:sub(1, 1) == '*' then
      return by_title(path:sub(2))
    end
    return info.targets[path] or info.names[path] or by_title(path)
  end

  ---The number of a footnote, given its reference.
  ---@return table entry { n, label, definition, inline }, boolean first, integer nth
  function info.footnote(reference)
    local key = reference.label
    local entry = key and info.footnote_index[key]
    local first = entry == nil
    if not entry then
      entry = { n = #info.footnotes + 1, label = key, count = 0 }
      if reference.definition then
        entry.inline = reference.definition
      elseif key and doc.footnotes[key] then
        entry.definition = doc.footnotes[key].children
        entry.owner = doc.footnotes[key].owner
      end
      table.insert(info.footnotes, entry)
      if key then
        info.footnote_index[key] = entry
      end
    end
    entry.count = entry.count + 1
    return entry, first, entry.count
  end

  if info.options["'"] then
    M.smart_quotes(doc, info)
  end
  return doc, info
end

---Should a drawer of this name be exported?
function M.with_drawer(info, name)
  local setting = info.options.d
  if setting == true then
    return name:upper() ~= 'PROPERTIES'
  elseif not setting then
    return false
  end
  local listed = false
  for index, item in ipairs(setting) do
    if not (index == 1 and item == 'not') and item:lower() == name:lower() then
      listed = true
    end
  end
  if setting[1] == 'not' then
    return not listed and name:upper() ~= 'PROPERTIES'
  end
  return listed
end

---The headings of a table of contents.
---@param info table
---@param depth boolean|integer
---@param scope? table a headline: only what is below it
function M.toc_headlines(info, depth, scope)
  local limit = type(info.options.H) == 'number' and info.options.H or 99
  local n = limit
  if type(depth) == 'number' then
    n = math.min(depth + (scope and scope.rel_level or 0), limit)
  end
  local out = {}
  local function gather(node)
    for _, child in ipairs(node.children) do
      if child.in_toc and child.rel_level <= n then
        table.insert(out, child)
      end
      gather(child)
    end
  end
  gather(scope or info.doc)
  return out
end

---The rows of a table as they are exported (Emacs: org-export-table-*).
---Left out are rows of alignment cookies, rows starting with `/` (column
---groups), and the first column when it only holds marking characters.
---@param node table a table element with `rows`
---@return { rows: table[], cookies: table<number, string>, columns: number, left: table<number, boolean>, right: table<number, boolean> }
function M.table_layout(node)
  local marks = { ['/'] = true, ['#'] = true, ['!'] = true, ['$'] = true, ['*'] = true, ['_'] = true, ['^'] = true }
  local special_column, any_mark = true, false
  for _, row in ipairs(node.rows) do
    if not row.rule then
      local first = row.cells[1] or ''
      if marks[first] then
        any_mark = true
      elseif first ~= '' then
        special_column = false
        break
      end
    end
  end
  special_column = special_column and any_mark
  local offset = special_column and 1 or 0
  local rows, cookies, columns, groups = {}, {}, 0, nil
  for _, row in ipairs(node.rows) do
    if row.rule then
      table.insert(rows, row)
    else
      local first = row.cells[1] or ''
      local only_cookies, any = true, false
      for _, cell in ipairs(row.cells) do
        if cell:match('^<[lrc]?%d*>$') then
          any = true
        elseif cell ~= '' then
          only_cookies = false
        end
      end
      if first == '/' then
        -- the last such row says where groups of columns start and end
        groups = {}
        for column = 1, #row.cells do
          local cell = row.cells[column]
          groups[column] = (cell == '<' or cell == '>' or cell == '<>') and cell or false
        end
        groups.n = #row.cells
      elseif only_cookies and any then
        for column, cell in ipairs(row.cells) do
          if column > offset then
            cookies[column - offset] = cell:match('^<([lrc])%d*>$') or cookies[column - offset]
          end
        end
      elseif special_column and (first == '^' or first == '_' or first == '$' or first == '!') then
        -- names of fields and columns for formulas
      else
        local cells, objects = {}, {}
        for column = 1 + offset, #row.cells do
          cells[column - offset] = row.cells[column]
          objects[column - offset] = row.objects[column]
        end
        table.insert(rows, vim.tbl_extend('force', row, { cells = cells, objects = objects }))
        columns = math.max(columns, #cells)
      end
    end
  end
  local left, right = {}, {}
  if groups then
    for column = 1, groups.n do
      local own, before, after = groups[column], groups[column - 1], groups[column + 1]
      if (column > 1 and (before == '>' or before == '<>')) or own == '<' or own == '<>' then
        left[column - offset] = true
      end
      if (column < groups.n and (after == '<' or after == '<>')) or own == '>' or own == '<>' then
        right[column - offset] = true
      end
    end
  end
  return { rows = rows, cookies = cookies, columns = columns, left = left, right = right }
end

return M
