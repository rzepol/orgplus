-- Refile completion and resolution use the same set of displayed paths.
local fs = require('orgmode.utils.fs')
local config = require('orgmode.config')
local M = {}
local filters = setmetatable({}, { __mode = 'k' })
local cache = setmetatable({}, { __mode = 'k' })

---@param files OrgFile[]
---@return table<string, OrgFile>
function M.choices(files)
  local destinations, names = {}, {}
  for _, file in ipairs(files) do
    if not file:is_archive_file() then
      table.insert(destinations, file)
      table.insert(names, file.filename)
    end
  end

  local choices = {}
  if #names > 0 then
    for i, name in ipairs(fs.trim_common_root(names)) do
      choices[name .. '/'] = destinations[i]
    end
  end
  return choices
end

-- Keep filters separate from the path keys exposed to completion.
function M.for_refile(files)
  local targets = config.org_refile_targets
  if not targets or #targets == 0 then
    return M.choices(files:all())
  end
  local selected, rules = {}, {}
  local function add(file, rule)
    if not file then
      return
    end
    if not rules[file] then
      table.insert(selected, file)
      rules[file] = {}
    end
    table.insert(rules[file], rule)
  end
  for _, rule in ipairs(targets) do
    for _, name in ipairs(rule.files or { rule.file or 'agenda' }) do
      if name == 'agenda' then
        for _, file in ipairs(files:all()) do
          add(file, rule)
        end
      else
        local path = name == 'current' and vim.api.nvim_buf_get_name(0) or vim.fn.expand(name)
        if path ~= '' then
          add(files:load_file_sync(path), rule)
        end
      end
    end
  end
  local choices = M.choices(selected)
  filters[choices] = rules
  return choices
end

local function accepts(h, rule)
  return (not rule.maxlevel or h:get_level() <= rule.maxlevel)
    and (not rule.level or h:get_level() == rule.level)
    and (not rule.todo or h:get_todo() == rule.todo)
    and (not rule.tag or vim.tbl_contains(h:get_tags(), rule.tag))
    and (not rule.regexp or vim.fn.match(h:get_title(), rule.regexp) >= 0)
end

local function candidates(files, file)
  local rules = filters[files] and filters[files][file]
  if not rules then
    return file:get_opened_unfinished_headlines()
  end
  if file:is_modified() then
    file:reload_sync()
  end
  local saved = cache[file]
  if config.org_refile_use_cache and saved and saved.version == file.version and vim.deep_equal(saved.rules, rules) then
    return saved.headlines
  end
  local headlines = vim.tbl_filter(function(h)
    for _, rule in ipairs(rules) do
      if accepts(h, rule) then
        return true
      end
    end
    return false
  end, file:get_opened_unfinished_headlines())
  if config.org_refile_use_cache then
    cache[file] = { version = file.version, rules = vim.deepcopy(rules), headlines = headlines }
  end
  return headlines
end

-- A title may contain slashes or even another .org file name. Only split
-- after an actual destination, preferring the longest matching path.
local function match_path(text, files)
  local match
  for path in pairs(files) do
    if vim.startswith(text, path) and (not match or #path > #match) then
      match = path
    end
  end
  return match
end

---@param text string
---@param files table<string, OrgFile>
---@return string[]
function M.complete(text, files)
  if not text or text == '' then
    return vim.tbl_keys(files)
  end
  local path = match_path(text, files)
  if not path then
    return vim.fn.matchfuzzy(vim.tbl_keys(files), text)
  end

  local result = {}
  for _, headline in ipairs(candidates(files, files[path])) do
    local item = path .. headline:get_title()
    if vim.startswith(item, text) then
      table.insert(result, item)
    end
  end
  return result
end

---@param text string
---@param files table<string, OrgFile>
---@return { file: OrgFile, headline?: OrgHeadline }? target, string? error
function M.resolve(text, files)
  local path = files[text .. '/'] and (text .. '/') or match_path(text, files)
  if not path then
    return nil, ('"%s" is not a file in "org_agenda_files". Refiling cancelled.'):format(text)
  end
  local file = files[path]
  local title = text:sub(#path + 1)
  if vim.trim(title) == '' then
    return { file = file }
  end

  for _, headline in ipairs(candidates(files, file)) do
    if headline:get_title():lower() == title:lower() then
      return { file = file, headline = headline }
    end
  end
  return nil, ("'%s' is not a valid headline in '%s'. Refiling cancelled."):format(title, file.filename)
end

return M
