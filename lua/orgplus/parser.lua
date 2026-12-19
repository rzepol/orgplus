-- SPDX-License-Identifier: GPL-3.0-or-later
local runtime = require('orgplus.runtime')
local uv = vim.uv
local join = vim.fs.joinpath
local M = {
  version = '2.1.0',
  revision = '500fef8b0793cb533484dd51e61abce4856b30fb',
  repository = 'https://github.com/nvim-orgmode/tree-sitter-org',
  compilers = { 'cc', 'gcc', 'clang', 'cl', 'zig' },
}
if vim.env.CC and vim.env.CC ~= '' then
  table.insert(M.compilers, 1, vim.env.CC)
end
local options = {}
local active
local restart = false
local load_error

-- language.add() and inspect() both load a language as a side effect.
local function loaded()
  return active ~= nil or (vim._ts_has_language and vim._ts_has_language('org')) or false
end

function M.configure(opts)
  options = opts
end

function M.get_parser_path()
  return join(vim.fn.stdpath('data'), 'orgplus', 'parser', M.revision, 'org.so')
end

local function legacy_version()
  local ok, lock = pcall(function()
    local lines = vim.fn.readfile(join(runtime.root, '.org-ts-lock.json'))
    return vim.json.decode(table.concat(lines, '\n'))
  end)
  if ok and type(lock) == 'table' then
    return lock.version
  end
end

-- Discovery must not load a parser. Neovim keeps the first language loaded
-- for the lifetime of the process, even if add() is called with another path.
function M.status()
  local managed = M.get_parser_path()
  local legacy = runtime.canonical(join(runtime.root, 'parser', 'org.so'))
  local paths = runtime.files('parser/org.*')
  local info = {
    managed = managed,
    locations = paths,
    auto_install = options.auto_install ~= false,
    restart = restart,
    loaded = loaded(),
    load_error = load_error,
    source = options.source,
  }
  if active then
    info.path, info.kind = active.path, active.kind
  elseif info.loaded then
    info.kind = 'preloaded'
  elseif options.path then
    info.path, info.kind = options.path, 'explicit'
  elseif vim.fn.filereadable(managed) == 1 then
    info.path, info.kind = managed, 'managed'
  else
    for _, path in ipairs(paths) do
      if runtime.canonical(path) ~= legacy then
        info.path, info.kind = path, 'external'
        break
      elseif legacy_version() == M.version then
        info.path, info.kind = path, 'legacy'
        break
      end
    end
  end
  return info
end

function M.compiler()
  for _, compiler in ipairs(M.compilers) do
    if vim.fn.executable(compiler) == 1 then
      return compiler
    end
  end
end

local function compile_command(compiler)
  local name = vim.fs.basename(compiler):lower():gsub('%.exe$', '')
  if name == 'cl' then
    return { compiler, '/Fe:org.so', '/Isrc', 'src/parser.c', 'src/scanner.c', '/O1', '/std:c11', '/utf-8', '/LD' }
  end
  local cmd = { compiler }
  if name == 'zig' then
    table.insert(cmd, 'cc')
  end
  vim.list_extend(cmd, { '-o', 'org.so', '-Isrc', 'src/parser.c', 'src/scanner.c', '-Os', '-std=c11' })
  table.insert(cmd, vim.fn.has('mac') == 1 and '-bundle' or '-shared')
  if vim.fn.has('win32') == 0 then
    table.insert(cmd, '-fPIC')
  end
  return cmd
end

local function run(dir, stage, cmd, stdin)
  -- A Neovim started by a Git hook can inherit the parent repository's
  -- index and worktree. Keep all Git operations inside the staging area.
  local env = vim.fn.environ()
  for _, key in ipairs({
    'GIT_DIR',
    'GIT_WORK_TREE',
    'GIT_INDEX_FILE',
    'GIT_COMMON_DIR',
    'GIT_OBJECT_DIRECTORY',
    'GIT_ALTERNATE_OBJECT_DIRECTORIES',
    'GIT_NAMESPACE',
    'GIT_PREFIX',
  }) do
    env[key] = nil
  end
  env.GIT_TERMINAL_PROMPT = '0'
  local result = vim
    .system(cmd, {
      cwd = dir,
      text = true,
      stdin = stdin,
      timeout = 60000,
      clear_env = true,
      env = env,
    })
    :wait()
  if result.code ~= 0 or result.signal ~= 0 then
    local details = vim.trim(result.stderr .. '\n' .. result.stdout)
    error(('%s failed (exit %d) %s'):format(stage, result.code, details), 0)
  end
end

-- Validate in a separate process. Never pin a failed build in the editor or
-- replace a working binary until the new one actually parses an Org heading.
local probe = [[
assert(vim.treesitter.language.add('org', { path = vim.fs.abspath('org.so') }))
local tree = vim.treesitter.get_string_parser('* Test\n', 'org'):parse()[1]
assert(tree and not tree:root():has_error(), 'invalid Org syntax tree')
assert(vim.treesitter.query.parse('org', '(headline (stars) (item)) @heading'))
]]

-- mkdir(..., 'p') can raise E739 if another Neovim creates an intermediate
-- directory between the existence check and mkdir. Accept only directories.
local function ensure_directory(path)
  local ok, err, code = uv.fs_mkdir(path, 448)
  if code == 'ENOENT' then
    local parent = vim.fs.dirname(path)
    if parent and parent ~= path then
      ensure_directory(parent)
      ok, err, code = uv.fs_mkdir(path, 448)
    end
  end
  if not ok and not (code == 'EEXIST' and vim.fn.isdirectory(path) == 1) then
    error(err, 0)
  end
end

local function build(destination, source)
  local compiler = M.compiler()
  if not compiler then
    error('No C compiler found. Install a C11 compiler or set CC.', 0)
  end
  if vim.fn.executable('git') ~= 1 then
    error('Git is required to install the Org parser.', 0)
  end
  if source and vim.fn.isdirectory(source) ~= 1 then
    error('parser.source must name a local Git repository: ' .. source, 0)
  end
  local parent = vim.fs.dirname(destination)
  ensure_directory(parent)
  local dir = assert(uv.fs_mkdtemp(join(parent, '.build-XXXXXX')))
  local ok, err = pcall(function()
    run(dir, 'Git initialization', { 'git', 'init', '--quiet' })
    run(dir, 'Fetching tree-sitter-org', { 'git', 'fetch', '--quiet', '--depth=1', source or M.repository, M.revision })
    run(dir, 'Checking out tree-sitter-org', { 'git', 'checkout', '--quiet', '--detach', M.revision })
    run(dir, 'Compiling tree-sitter-org', compile_command(compiler))
    run(
      dir,
      'Testing tree-sitter-org',
      { vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', '-' },
      probe
    )
    -- Same filesystem, atomic publication. Concurrent installers build in
    -- independent directories and can only publish the same pinned revision.
    assert(uv.fs_rename(join(dir, 'org.so'), destination))
  end)
  vim.fn.delete(dir, 'rf')
  if not ok then
    error(err, 0)
  end
end

local function checked_build(source)
  local path = M.get_parser_path()
  local ok, err = pcall(build, path, source)
  if not ok then
    error(
      ('[orgplus] Cannot install the Org parser at %s. %s\nSee :checkhealth orgplus or set parser.path to a prebuilt parser.'):format(
        path,
        err
      ),
      0
    )
  end
  restart = loaded()
  load_error = nil
  if restart then
    vim.notify('[orgplus] Parser installed. Restart Neovim to load it.')
  end
  return true
end

function M.reinstall()
  if options.path then
    error('[orgplus] parser.path is managed externally. Update that parser or remove the option.', 0)
  end
  return checked_build(options.source)
end

local function load(info)
  if info.kind ~= 'preloaded' then
    assert(vim.treesitter.language.add('org', { path = info.path }))
  end
  -- Catch incompatible grammars early, but leave the full highlighting
  -- query to the first Org buffer (or an explicit health check).
  local symbols = vim.treesitter.language.inspect('org').symbols
  assert(symbols.headline and symbols.citation_reference, 'Expected tree-sitter-org ' .. M.version)
end

-- Setup and :Org install_treesitter_grammar both use this path. Only an
-- explicit request may start a build when automatic installation is disabled.
function M.install(manual)
  local info = M.status()
  if options.path and info.loaded and info.path ~= options.path then
    error('[orgplus] An Org parser is already loaded. Restart and set parser.path before opening Org files.', 0)
  end
  local installed = false
  if not info.kind then
    if not manual and not info.auto_install then
      error('[orgplus] No Org parser found. Run :lua require("orgplus").install_parser() or set parser.path.', 0)
    end
    installed = M.reinstall()
    info = M.status()
  end
  local ok, err = pcall(load, info)
  if not ok then
    load_error = ('Cannot use Org parser %s. %s'):format(info.path or info.kind, err)
    error('[orgplus] ' .. load_error .. '\nRun :checkhealth orgplus.', 0)
  end
  load_error = nil
  active = { path = info.path, kind = info.kind }
  return installed
end

return M
