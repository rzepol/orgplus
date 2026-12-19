-- Publishing (Emacs: ox-publish): the files of a project exported into a
-- directory, each only when it changed since it was last published.
--
--   org_publish_project_alist = {
--     site = {
--       base_directory = '~/site',
--       publishing_directory = '~/public_html',
--       recursive = true,
--       publishing_function = 'html',
--       auto_sitemap = true,
--     },
--     pictures = {
--       base_directory = '~/site/img',
--       base_extension = 'png|jpg',
--       publishing_directory = '~/public_html/img',
--       publishing_function = 'attachment',
--     },
--     all = { components = { 'site', 'pictures' } },
--   }
local config = require('orgmode.config')

local Target = require('orgmode.export.publish_target')
local M = {}

-- what a publishing function writes: the exporter and the file ending
M.functions = {
  org = { backend = 'org', extension = 'org' },
  odt = { backend = 'odt', extension = 'odt' },
  man = { backend = 'man', extension = 'man' },
  texinfo = { backend = 'texinfo', extension = 'texi' },
  pdf = { backend = 'latex', extension = 'pdf' },
  html = { backend = 'html', extension = 'html' },
  md = { backend = 'md', extension = 'md' },
  latex = { backend = 'latex', extension = 'tex' },
  beamer = { backend = 'beamer', extension = 'tex' },
  ascii = { backend = 'ascii', extension = 'txt' },
  typst = { backend = 'typst', extension = 'typ' },
  ['typst-slides'] = { backend = 'typst_slides', extension = 'typ' },
}

local function expand(path)
  return vim.fs.normalize(vim.fn.fnamemodify(vim.fn.expand(path), ':p'))
end

---@return table<string, table>
function M.projects()
  return config.org_publish_project_alist or {}
end

---@param name string
---@return table? project with its `name`
function M.project(name)
  local project = M.projects()[name]
  if not project then
    return nil
  end
  local out = vim.tbl_extend('force', {}, project)
  out.name = name
  return out
end

--- The names of the projects NAME stands for: itself, or its components,
--- each once, in order.
---@param name string
---@return string[]
function M.expand(name)
  local out, seen = {}, {}
  local function visit(n)
    if seen[n] then
      return
    end
    seen[n] = true
    local project = M.projects()[n]
    if not project then
      return
    end
    if project.components then
      for _, component in ipairs(project.components) do
        visit(component)
      end
    else
      table.insert(out, n)
    end
  end
  visit(name)
  return out
end

local function sitemap_name(project)
  return project.sitemap_filename or 'sitemap.org'
end

--- Whether the file name ends as the project asks.
local function has_extension(project, name)
  local wanted = project.base_extension or 'org'
  if wanted == 'any' then
    return true
  end
  local ending = name:match('%.([^./]+)$')
  if not ending then
    return false
  end
  for _, one in ipairs(vim.split(wanted, '|', { plain = true })) do
    if vim.trim(one):lower() == ending:lower() then
      return true
    end
  end
  return false
end

---The files of a project, as full paths, sorted.
---@param project table
---@return string[]
function M.files(project)
  local base = expand(project.base_directory)
  local exclude = project.exclude and vim.regex(project.exclude) or nil
  local out, seen = {}, {}
  local function add(path)
    if not seen[path] then
      seen[path] = true
      table.insert(out, path)
    end
  end
  local visited = {}
  local output = project.publishing_directory and not Target.remote(project) and expand(project.publishing_directory)
  local function scan(dir)
    local real = vim.uv.fs_realpath(dir)
    if not real or visited[real] or (dir ~= base and dir == output) then
      return
    end
    visited[real] = true
    local names = {}
    for name, kind in vim.fs.dir(dir) do
      table.insert(names, { name, kind })
    end
    table.sort(names, function(a, b)
      return a[1] < b[1]
    end)
    for _, entry in ipairs(names) do
      local name, kind = entry[1], entry[2]
      local path = dir .. '/' .. name
      if kind == 'link' then
        local stat = vim.uv.fs_stat(path)
        kind = stat and stat.type or kind
      end
      local relative = path:sub(#base + 2)
      if kind == 'directory' then
        if project.recursive and not name:match('^%.') then
          scan(path)
        end
      elseif kind == 'file' and has_extension(project, name) and not name:match('^%.') and not name:match('~$') then
        if not (exclude and exclude:match_str(relative)) then
          add(path)
        end
      end
    end
  end
  if vim.uv.fs_stat(base) then
    scan(base)
  end
  for _, name in ipairs(project.include or {}) do
    local path = expand(base .. '/' .. name)
    if vim.uv.fs_stat(path) then
      add(path)
    end
  end
  table.sort(out)
  return out
end

---The project a file belongs to.
---@param file string
---@return table? project
function M.project_of(file)
  file = expand(file)
  local names = vim.tbl_keys(M.projects())
  table.sort(names)
  for _, name in ipairs(names) do
    local project = M.project(name)
    if project and project.base_directory and not project.components then
      if vim.tbl_contains(M.files(project), file) then
        return project
      end
    end
  end
  return nil
end

-- what was published when ------------------------------------------------

function M.cache_dir()
  return vim.fn.stdpath('cache') .. '/orgplus/publish'
end

local function cache_file(project)
  return ('%s/%s.json'):format(M.cache_dir(), (project.name:gsub('[^%w_%-]', '_')))
end

local function read_cache(project)
  local ok, lines = pcall(vim.fn.readfile, cache_file(project))
  if not ok then
    return {}
  end
  local decoded
  ok, decoded = pcall(vim.json.decode, table.concat(lines, '\n'))
  return ok and type(decoded) == 'table' and decoded or {}
end

local function write_cache(project, cache)
  vim.fn.mkdir(M.cache_dir(), 'p')
  vim.fn.writefile({ vim.json.encode(cache) }, cache_file(project))
end

--- Forget what was published, so that everything is published again.
---@param name? string a project; every project when nil
function M.forget(name)
  if name then
    os.remove(cache_file({ name = name }))
    return
  end
  for file in vim.fs.dir(M.cache_dir()) do
    os.remove(M.cache_dir() .. '/' .. file)
  end
end

--- When FILE or a file it includes was last changed.
local function stamp_of(file)
  local stat = vim.uv.fs_stat(file)
  if not stat then
    return nil
  end
  local stamp = { stat.mtime.sec, stat.size, stat.mtime.nsec, {} }
  local function dependency(path)
    if not path:match('^[/~]') then
      path = vim.fs.dirname(file) .. '/' .. path
    end
    path = vim.fs.normalize(path)
    local other = vim.uv.fs_stat(path)
    if other then
      table.insert(stamp[4], { path, other.mtime.sec, other.mtime.nsec, other.size })
    end
  end
  if file:match('%.org$') then
    local ok, lines = pcall(vim.fn.readfile, file)
    for _, line in ipairs(ok and lines or {}) do
      local included = line:match('^%s*#%+[Ii][Nn][Cc][Ll][Uu][Dd][Ee]:%s*"([^"]+)"') or line:match('^%s*#%+[Ii][Nn][Cc][Ll][Uu][Dd][Ee]:%s*(%S+)')
      if included then
        dependency((included:gsub('::.*$', '')))
      end
      local key, value = line:match('^#%+([%w_]+):%s*(.-)%s*$')
      if key and key:upper() == 'BIBLIOGRAPHY' then
        dependency((value:gsub('^"(.*)"$', '%1')))
      end
      if key and key:upper() == 'CITE_EXPORT' then
        local style = value:match('^csl%s+(%S+)')
        if style then
          dependency(style)
        end
      end
    end
  end
  return stamp
end

-- publishing one file -----------------------------------------------------

local function target_dir(project, file)
  local base = expand(project.base_directory)
  local inside = assert(vim.fs.relpath(base, file), 'Source outside publishing project')
  local relative = inside:match('^(.*)/') or ''
  local dir = expand(project.publishing_directory)
  return relative ~= '' and (dir .. '/' .. relative) or dir
end

--- Publish FILE with one publishing function. Returns the file written.
local function run(project, file, how)
  local dir = target_dir(project, file)
  vim.fn.mkdir(dir, 'p')
  if type(how) == 'function' then
    return how(project, file, dir)
  end
  if how == 'attachment' then
    local target = dir .. '/' .. vim.fn.fnamemodify(file, ':t')
    if target ~= file then
      local ok, err = vim.uv.fs_copyfile(file, target)
      if not ok then
        error(err, 0)
      end
    end
    return target
  end
  local known = M.functions[how]
  if not known then
    error(('unknown publishing function "%s"'):format(tostring(how)), 0)
  end
  local Export = require('orgmode.export')
  local lines = vim.fn.readfile(file)
  local text = Export.to_string(known.backend, lines, {
    filename = file, defaults = project.options, filters = project.filters, evaluate = project.evaluate == true,
  })
  local target = ('%s/%s.%s'):format(dir, vim.fn.fnamemodify(file, ':t:r'), known.extension)
  local source, existing = vim.uv.fs_stat(file), vim.uv.fs_stat(target)
  if existing and source.dev == existing.dev and source.ino == existing.ino then
    error('Publishing would overwrite the source file', 0)
  end
  if how == 'pdf' then
    return Target.pdf(file, target, text)
  end
  return Target.write(target, text)
end

local function functions_of(project)
  local how = project.publishing_function or 'html'
  if type(how) ~= 'table' then
    how = { how }
  end
  return how
end

---Publish one file of a project.
---@param project table
---@param file string
---@param opts? { force?: boolean, cache?: table }
---@return string[]? targets nil when it was up to date
function M.publish_file(project, file, opts)
  opts = opts or {}
  file = expand(file)
  local cache = opts.cache or read_cache(project)
  local stamp = stamp_of(file)
  local targets = {}
  local skipped = true
  for index, how in ipairs(functions_of(project)) do
    local key = ('%s::%s::%s'):format(project.publishing_directory, file, type(how) == 'function' and ('function' .. index) or how)
    local kept = cache[key]
    local fresh = not opts.force
      and kept
      and stamp
      and (kept.evaluate == true) == (project.evaluate == true)
      and kept.mtime == stamp[1]
      and kept.size == stamp[2]
      and kept.nsec == stamp[3]
      and vim.deep_equal(kept.dependencies, stamp[4])
      and kept.target
      and (Target.remote(project) or vim.uv.fs_stat(kept.target) ~= nil)
    if not fresh then
      skipped = false
      local target = Target.run(project, file, how, run)
      cache[key] = {
        evaluate = project.evaluate == true,
        mtime = stamp and stamp[1],
        nsec = stamp and stamp[3],
        dependencies = stamp and stamp[4],
        size = stamp and stamp[2],
        target = target,
      }
      table.insert(targets, target)
    end
  end
  if not opts.cache then
    write_cache(project, cache)
  end
  return not skipped and targets or nil
end

-- sitemap -----------------------------------------------------------------

local function title_of(file)
  local ok, lines = pcall(vim.fn.readfile, file, '', 50)
  for _, line in ipairs(ok and lines or {}) do
    local title = line:match('^#%+[Tt][Ii][Tt][Ll][Ee]:%s*(.-)%s*$')
    if title and title ~= '' then
      return title
    end
  end
  return vim.fn.fnamemodify(file, ':t:r')
end

---The lines of the sitemap of a project.
---@param project table
---@return string[]
function M.sitemap_lines(project)
  local base = expand(project.base_directory)
  local own = expand(base .. '/' .. sitemap_name(project))
  -- Emacs compares directory + title using the current locale. Keep files
  -- with the same key in path order, including when their titles coincide.
  local groups, keys = {}, {}
  for _, file in ipairs(M.files(project)) do
    if file ~= own and file:match('%.org$') then
      local relative, title = file:sub(#base + 2), title_of(file)
      local key = (relative:match('^(.*/)') or '') .. title
      if not groups[key] then
        table.insert(keys, key)
        groups[key] = {}
      end
      table.insert(groups[key], { relative = relative, title = title })
    end
  end
  local entries = {}
  for _, key in ipairs(vim.fn.sort(keys, 'l')) do
    vim.list_extend(entries, groups[key])
  end
  local sort = project.sitemap_sort_files
  if sort == 'chronologically' or sort == 'anti-chronologically' then
    for _, entry in ipairs(entries) do
      local path = base .. '/' .. entry.relative
      for _, line in ipairs(vim.fn.readfile(path, '', 50)) do
        entry.date = line:lower():match('^#%+date:%s*[<%[]?(%d%d%d%d%-%d%d%-%d%d)')
        if entry.date then
          break
        end
      end
      entry.date = entry.date or os.date('%Y-%m-%d', vim.uv.fs_stat(path).mtime.sec)
    end
    table.sort(entries, function(a, b)
      if a.date == b.date then
        return a.relative < b.relative
      end
      if sort == 'chronologically' then
        return a.date < b.date
      end
      return a.date > b.date
    end)
  elseif sort == false or sort == 'path' then
    table.sort(entries, function(a, b)
      return a.relative < b.relative
    end)
  elseif sort and sort ~= 'alphabetically' then
    error('Unknown sitemap_sort_files: ' .. tostring(sort), 0)
  end
  local function link(entry)
    if project.sitemap_format_entry then
      return project.sitemap_format_entry(entry.relative, entry.title, project)
    end
    return ('[[file:%s][%s]]'):format(entry.relative, entry.title)
  end
  local lines = { '#+TITLE: ' .. (project.sitemap_title or ('Sitemap for project ' .. project.name)), '' }
  if (project.sitemap_style or 'tree') == 'list' then
    for _, entry in ipairs(entries) do
      table.insert(lines, '- '..link(entry))
    end
    return lines
  end
  -- a tree: the files of a directory, then its directories
  local root = { files = {}, dirs = {} }
  for _, entry in ipairs(entries) do
    local node = root
    local parts = vim.split(entry.relative, '/', { plain = true })
    for index = 1, #parts - 1 do
      -- The trailing slash participates in collation (e.g. sub/ and sub-2/).
      local dir = parts[index] .. '/'
      node.dirs[dir] = node.dirs[dir] or { files = {}, dirs = {} }
      node = node.dirs[dir]
    end
    table.insert(node.files, entry)
  end
  local function write(node, depth)
    local indent = ('  '):rep(depth)
    local function files()
      for _, entry in ipairs(node.files) do
        table.insert(lines, indent .. '- ' .. link(entry))
      end
    end
    if project.sitemap_sort_folders ~= 'first' then files() end
    for _, name in ipairs(vim.fn.sort(vim.tbl_keys(node.dirs), 'l')) do
      table.insert(lines, ('%s- %s'):format(indent, name:sub(1, -2)))
      write(node.dirs[name], depth + 1)
    end
    if project.sitemap_sort_folders == 'first' then files() end
  end
  write(root, 0)
  return lines
end

--- Write the sitemap of a project into its base directory when it changed.
---@return string path
function M.write_sitemap(project)
  local path = expand(expand(project.base_directory) .. '/' .. sitemap_name(project))
  local lines = M.sitemap_lines(project)
  local ok, old = pcall(vim.fn.readfile, path)
  if not ok or table.concat(old, '\n') ~= table.concat(lines, '\n') then
    vim.fn.writefile(lines, path)
  end
  return path
end

-- Group #+INDEX entries by term. Each link points at the original
-- document or the nearest enclosing headline.
function M.write_index(project)
  local base = expand(project.base_directory)
  local path = expand(base .. '/' .. (project.index_filename or 'theindex.org'))
  local terms = {}
  for _, file in ipairs(M.files(project)) do
    if file ~= path and file:match('%.org$') then
      local lines = vim.fn.readfile(file)
      -- Index the pruned document, never literal blocks or excluded entries.
      local doc, info = require('orgmode.export.ox').prepare(lines, {
        filename = file,
        backend = 'org',
        defaults = project.options,
        filters = project.filters,
        todo_keywords = require('orgmode.export')._todo_keywords(),
      })
      local function collect(node)
        for _, element in ipairs(node.section) do
          if element.type == 'keyword' and element.key == 'index' and element.value ~= '' then
            local term = element.value
            local id = node.properties and node.properties.CUSTOM_ID
            local search = id and '::#' .. id or (node.raw_title and '::*' .. node.raw_title or '')
            local target = file:sub(#base + 2) .. search
            terms[term] = terms[term] or {}
            terms[term][target] = node.raw_title or title_of(file)
          end
        end
        for _, child in ipairs(node.children) do
          collect(child)
        end
      end
      collect(doc)
    end
  end
  local marker = '# Generated by Orgplus makeindex'
  local out = { '#+TITLE: ' .. (project.index_title or 'Index'), marker, '' }
  for _, term in ipairs(vim.fn.sort(vim.tbl_keys(terms), 'l')) do
    table.insert(out, '* ' .. term)
    for _, target in ipairs(vim.fn.sort(vim.tbl_keys(terms[term]))) do
      table.insert(out, ('- [[file:%s][%s]]'):format(target, terms[term][target]))
    end
  end
  local old = vim.fn.filereadable(path) == 1 and vim.fn.readfile(path)
  if old and old[2] ~= marker then
    error('Refusing to overwrite existing index: ' .. path, 0)
  end
  if not vim.deep_equal(old, out) then
    assert(vim.fn.writefile(out, path) == 0)
  end
  return path
end

local function hooks(callbacks, project)
  if type(callbacks) == 'function' then
    callbacks = { callbacks }
  end
  for _, callback in ipairs(callbacks or {}) do
    callback(project)
  end
end

-- publishing projects -----------------------------------------------------

---Publish a project (or the projects it is made of).
---@param name string
---@param opts? { force?: boolean }
---@return { published: string[], skipped: integer, errors: string[] }
function M.publish(name, opts)
  opts = opts or {}
  local result = { published = {}, skipped = 0, errors = {} }
  local names = M.expand(name)
  if #names == 0 then
    table.insert(result.errors, ('no publishing project named "%s"'):format(name))
    return result
  end
  for _, one in ipairs(names) do
    local project = M.project(one)
    if not project.base_directory or not project.publishing_directory then
      table.insert(result.errors, ('%s: base_directory and publishing_directory are needed'):format(one))
    else
      local success, problem = pcall(function()
        hooks(project.preparation_function, project)
        if project.makeindex then
          M.write_index(project)
        end
        if project.auto_sitemap then
          M.write_sitemap(project)
        end
        local cache = read_cache(project)
        for _, file in ipairs(M.files(project)) do
          local ok, targets = pcall(M.publish_file, project, file, { force = opts.force, cache = cache })
          if not ok then
            table.insert(result.errors, ('%s: %s'):format(file, tostring(targets)))
          elseif targets then
            vim.list_extend(result.published, targets)
          else
            result.skipped = result.skipped + 1
          end
        end
        write_cache(project, cache)
        hooks(project.completion_function, project)
      end)
      if not success then
        table.insert(result.errors, one .. ': ' .. tostring(problem))
      end
    end
  end
  return result
end

---@param opts? { force?: boolean }
function M.publish_all(opts)
  local total = { published = {}, skipped = 0, errors = {} }
  local names = vim.tbl_keys(M.projects())
  table.sort(names)
  local done = {}
  for _, name in ipairs(names) do
    for _, one in ipairs(M.expand(name)) do
      if not done[one] then
        done[one] = true
        local result = M.publish(one, opts)
        vim.list_extend(total.published, result.published)
        vim.list_extend(total.errors, result.errors)
        total.skipped = total.skipped + result.skipped
      end
    end
  end
  return total
end

-- commands ----------------------------------------------------------------

function M.report(result)
  local message = ('[orgplus] published %d file%s, %d up to date'):format(#result.published, #result.published == 1 and '' or 's', result.skipped)
  if #result.errors > 0 then
    vim.notify(message .. '\nNot published:\n' .. table.concat(result.errors, '\n'), vim.log.levels.ERROR)
  else
    vim.notify(message)
  end
  return result
end

--- Publish the file of the current buffer (Emacs: C-c C-e P f).
function M.current_file(opts)
  local file = vim.api.nvim_buf_get_name(0)
  local project = file ~= '' and M.project_of(file) or nil
  if not project then
    return vim.notify('[orgplus] this file is not in a publishing project (org_publish_project_alist)', vim.log.levels.WARN)
  end
  if vim.bo.modified then
    vim.cmd('silent write')
  end
  local result = { published = {}, skipped = 0, errors = {} }
  local ok, targets = pcall(M.publish_file, project, file, opts)
  if not ok then
    table.insert(result.errors, tostring(targets))
  elseif targets then
    result.published = targets
  else
    result.skipped = 1
  end
  return M.report(result)
end

--- Publish the project of the current buffer (Emacs: C-c C-e P p).
function M.current_project(opts)
  local file = vim.api.nvim_buf_get_name(0)
  local project = file ~= '' and M.project_of(file) or nil
  if not project then
    return vim.notify('[orgplus] this file is not in a publishing project (org_publish_project_alist)', vim.log.levels.WARN)
  end
  return M.report(M.publish(project.name, opts))
end

--- Asks which project; replaced in tests.
M._select = function(items, opts, on_choice)
  vim.ui.select(items, opts, on_choice)
end

--- Choose a project and publish it (Emacs: C-c C-e P x).
function M.choose(opts)
  local names = vim.tbl_keys(M.projects())
  table.sort(names)
  if #names == 0 then
    return vim.notify('[orgplus] no publishing projects: set org_publish_project_alist', vim.log.levels.WARN)
  end
  M._select(names, { prompt = 'Publish project: ' }, function(name)
    if name then
      M.report(M.publish(name, opts))
    end
  end)
end

--- Publish every project (Emacs: C-c C-e P a).
function M.all(opts)
  if not next(M.projects()) then
    return vim.notify('[orgplus] no publishing projects: set org_publish_project_alist', vim.log.levels.WARN)
  end
  return M.report(M.publish_all(opts))
end

return M
