-- The tag menu (Emacs: fast tag selection). Tags declared with keys on
-- `#+TAGS:` lines, or in `org_tag_alist`, are toggled with one key each:
--
--   #+TAGS: @work(w) @home(h) { laptop(l) phone(p) } urgent
--
-- Tags between braces exclude each other.
local M = {}

---@class OrgTagMenuItem
---@field tag? string
---@field key? string
---@field group? number tags with the same number exclude each other
---@field newline? boolean a line break in the menu (`\n` in the declaration)

---@param words string[]
---@return OrgTagMenuItem[]
local function from_words(words)
  local items, seen = {}, {}
  local group, groups = nil, 0
  for _, word in ipairs(words) do
    if word == '{' then
      groups = groups + 1
      group = groups
    elseif word == '}' then
      group = nil
    elseif word == '\\n' then
      table.insert(items, { newline = true })
    elseif word == '[' or word == ']' or word == ':' then
      -- group tags: in the menu their members are ordinary tags (M.groups
      -- reads what they stand for in a search)
    else
      local tag, key = word:match('^(.-)%((.)%)$')
      tag = tag or word
      if tag:match('^[%w_@#%%]+$') and not seen[tag] then
        seen[tag] = true
        table.insert(items, { tag = tag, key = key, group = group })
      end
    end
  end
  return items
end

---Group tags: `[ GTD : Control Persp ]` makes GTD stand for Control and
---Persp as well in a search; so does `{ Context : @Home @Work }`, whose
---members also exclude each other. A member written `{P@.+}` is a pattern.
---@param lines string[]
---@return table<string, { tags: string[], patterns: string[] }>
function M.groups(lines)
  local words = {}
  for _, line in ipairs(lines) do
    for word in line:gmatch('%S+') do
      table.insert(words, word)
    end
  end
  local groups = {}
  local index = 1
  while index <= #words do
    local word = words[index]
    if (word == '[' or word == '{') and words[index + 2] == ':' then
      local closing = word == '[' and ']' or '}'
      local name = words[index + 1]:match('^(.-)%(.%)$') or words[index + 1]
      local group = groups[name] or { tags = {}, patterns = {} }
      groups[name] = group
      index = index + 3
      while index <= #words and words[index] ~= closing do
        local member = words[index]
        local pattern = member:match('^{(.+)}$')
        if pattern then
          table.insert(group.patterns, pattern)
        else
          member = member:match('^(.-)%(.%)$') or member
          if member:match('^[%w_@#%%]+$') then
            table.insert(group.tags, member)
          end
        end
        index = index + 1
      end
    end
    index = index + 1
  end
  return groups
end

---All a tag stands for: itself, the members of its group, and theirs.
---@param groups table from M.groups
---@param tag string
---@return table<string, boolean> tags, string[] patterns
function M.expand(groups, tag)
  local tags, patterns = {}, {}
  local function add(name)
    if tags[name] then
      return
    end
    tags[name] = true
    local group = groups and groups[name]
    if group then
      for _, member in ipairs(group.tags) do
        add(member)
      end
      vim.list_extend(patterns, group.patterns)
    end
  end
  add(tag)
  return tags, patterns
end

---The tags of `#+TAGS:` lines (or of `org_tag_alist`), each line as written.
---@param lines string[]
---@return OrgTagMenuItem[]
function M.parse(lines)
  local words = {}
  for _, line in ipairs(lines) do
    for word in line:gmatch('%S+') do
      table.insert(words, word)
    end
  end
  return from_words(words)
end

---@param items OrgTagMenuItem[]
---@return boolean
function M.has_keys(items)
  for _, item in ipairs(items) do
    if item.key then
      return true
    end
  end
  return false
end

---The items of the menu: the declared tags, then the tags of the entry that
---are not declared. A tag without a key gets its first letter, or the next
---free digit or letter, as in Emacs.
---@param declared OrgTagMenuItem[]
---@param current string[] tags of the entry
---@return OrgTagMenuItem[]
function M.items(declared, current)
  local items, known, used = {}, {}, {}
  for _, item in ipairs(declared) do
    table.insert(items, vim.deepcopy(item))
    if item.tag then
      known[item.tag] = true
    end
    if item.key then
      used[item.key] = true
    end
  end
  for _, tag in ipairs(current) do
    if not known[tag] then
      known[tag] = true
      table.insert(items, { tag = tag })
    end
  end
  local spare = '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ'
  for _, item in ipairs(items) do
    if item.tag and not item.key then
      local first = item.tag:gsub('^@', ''):sub(1, 1):lower()
      if first:match('^%w$') and not used[first] then
        item.key = first
      else
        for i = 1, #spare do
          local candidate = spare:sub(i, i)
          if not used[candidate] then
            item.key = candidate
            break
          end
        end
      end
      if item.key then
        used[item.key] = true
      end
    end
  end
  return items
end

---Turn a tag on or off. Turning on a tag of a group turns the others of the
---group off. Tags keep their order; a new one goes to the end.
---@param selected string[]
---@param items OrgTagMenuItem[]
---@param tag string
---@return string[]
function M.toggle(selected, items, tag)
  local result, was_on = {}, false
  local group = nil
  for _, item in ipairs(items) do
    if item.tag == tag then
      group = item.group
    end
  end
  local excluded = {}
  if group then
    for _, item in ipairs(items) do
      if item.group == group and item.tag ~= tag then
        excluded[item.tag] = true
      end
    end
  end
  for _, current in ipairs(selected) do
    if current == tag then
      was_on = true
    elseif not excluded[current] then
      table.insert(result, current)
    end
  end
  if was_on then
    -- turning a tag off does not touch the others of its group
    result = vim.tbl_filter(function(current)
      return current ~= tag
    end, selected)
  else
    table.insert(result, tag)
  end
  return result
end

---What the menu shows, as chunks for `nvim_echo`.
---@param items OrgTagMenuItem[]
---@param selected string[]
---@return string[][]
function M.render(items, selected)
  local on = {}
  for _, tag in ipairs(selected) do
    on[tag] = true
  end
  local chunks = {
    { 'Tags: ' },
    { #selected > 0 and (':' .. table.concat(selected, ':') .. ':') or '(none)', '@org.tag' },
    { '\n' },
  }
  local group = nil
  local function close_group()
    if group then
      table.insert(chunks, { '}  ' })
      group = nil
    end
  end
  for _, item in ipairs(items) do
    if item.newline then
      close_group()
      table.insert(chunks, { '\n' })
    else
      if item.group ~= group then
        close_group()
        if item.group then
          table.insert(chunks, { '{ ' })
          group = item.group
        end
      end
      table.insert(chunks, { '[' })
      table.insert(chunks, { item.key or ' ', 'Title' })
      table.insert(chunks, { '] ' })
      table.insert(chunks, { item.tag, on[item.tag] and '@org.agenda.bulk_mark' or nil })
      table.insert(chunks, { '  ' })
    end
  end
  close_group()
  table.insert(chunks, { '\n' })
  table.insert(chunks, { '<CR> done   <Space> clear   <Tab> another tag   <Esc> cancel', 'Comment' })
  return chunks
end

---@class OrgTagMenuOpts
---@field getchar? fun(): string next key (tests)
---@field ask? fun(selected: string[]): string | nil a tag typed in full (tests)
---@field echo? fun(chunks: string[][]) (tests)

---Open the menu. Returns the tags chosen, or nil when cancelled.
---@param items OrgTagMenuItem[]
---@param current string[]
---@param opts? OrgTagMenuOpts
---@return string[] | nil
function M.open(items, current, opts)
  opts = opts or {}
  local getchar = opts.getchar or function()
    local ok, char = pcall(vim.fn.getcharstr)
    return ok and char or '\27'
  end
  -- A message taller than the command line makes Neovim ask for Enter, and
  -- that Enter would not reach the menu: the command line is made tall
  -- enough while the menu is open.
  local saved_cmdheight = vim.o.cmdheight
  local echo = opts.echo
    or function(chunks)
      local text = ''
      for _, chunk in ipairs(chunks) do
        text = text .. chunk[1]
      end
      local rows = 0
      for _, line in ipairs(vim.split(text, '\n')) do
        rows = rows + math.max(1, math.ceil(vim.api.nvim_strwidth(line) / vim.o.columns))
      end
      local wanted = math.min(rows + 1, math.max(1, vim.o.lines - 2))
      if vim.o.cmdheight < wanted then
        vim.o.cmdheight = wanted
      end
      vim.cmd('redraw')
      vim.api.nvim_echo(chunks, false, {})
    end
  local ask = opts.ask
    or function()
      local ok, value = pcall(vim.fn.input, {
        prompt = 'Tag: ',
        cancelreturn = '',
        completion = 'customlist,v:lua.orgmode.__tag_menu_completion',
      })
      return ok and value or nil
    end
  _G.orgmode = _G.orgmode or {}
  _G.orgmode.__tag_menu_completion = function(arg_lead)
    return vim.tbl_filter(function(tag)
      return tag:lower():find(arg_lead:lower(), 1, true) == 1
    end, require('orgmode').files:get_tags())
  end

  local by_key = {}
  for _, item in ipairs(items) do
    if item.key then
      by_key[item.key] = item.tag
    end
  end

  local selected = vim.deepcopy(current)
  local result = nil
  while true do
    echo(M.render(items, selected))
    local char = getchar()
    if char == '\r' or char == '\n' or (char == 'q' and not by_key.q) then
      result = selected
      break
    elseif char == '\27' or char == '\3' then
      break
    elseif char == ' ' then
      selected = {}
    elseif char == '\t' then
      local typed = ask(selected)
      typed = typed and vim.trim(typed):gsub('^:', ''):gsub(':$', '') or ''
      for tag in typed:gmatch('[^:%s]+') do
        if not by_key[tag] then
          local known = false
          for _, item in ipairs(items) do
            known = known or item.tag == tag
          end
          if not known then
            table.insert(items, { tag = tag })
          end
        end
        selected = M.toggle(selected, items, tag)
      end
    elseif by_key[char] then
      selected = M.toggle(selected, items, by_key[char])
    end
  end
  if not opts.echo then
    vim.api.nvim_echo({ { '' } }, false, {})
    vim.o.cmdheight = saved_cmdheight
    vim.cmd('redraw')
  end
  return result
end

return M
