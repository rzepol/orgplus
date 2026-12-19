-- Links handed to something outside the buffer (Emacs: mailto, doi, shell,
-- help, info, man, elisp, news links).
--
--   [[mailto:someone@example.com]]   the mail program
--   [[doi:10.1000/182]]              https://doi.org/10.1000/182
--   [[shell:ls -l]]                  run after a confirmation, output shown
--   [[help:quickfix]]                :help quickfix
--   [[man:printf(3)]]                :Man printf(3)
--   [[info:emacs#Top]]               `info` in a terminal split
--   [[elisp:(...)]]                  refused: there is no Lisp here
local config = require('orgmode.config')
local utils = require('orgmode.utils')

local M = {}

-- What opens an address with the system; replaced in tests.
M._open = function(target)
  vim.ui.open(target)
end

-- Asks before a shell link runs; replaced in tests.
M._confirm = function(command)
  return vim.fn.confirm(('Run the shell command "%s"?'):format(command), '&Yes\n&No', 2) == 1
end

---@param command string
---@return string output
function M.shell(command)
  local result = vim.system({ vim.o.shell, vim.o.shellcmdflag, command }, { text = true }):wait()
  local output = vim.trim((result.stdout or '') .. (result.stderr or ''))
  return output
end

---Handlers by protocol: each takes what follows the colon and returns
---true when the link was handled.
M.handlers = {
  mailto = function(rest)
    M._open('mailto:' .. rest)
    return true
  end,
  doi = function(rest)
    M._open('https://doi.org/' .. rest:gsub('^/+', ''))
    return true
  end,
  news = function(rest)
    M._open('news:' .. rest)
    return true
  end,
  shell = function(rest)
    local ask = config.org_link_shell_confirm_function
    if ask ~= false and not M._confirm(rest) then
      utils.echo_info('Not run')
      return true
    end
    local output = M.shell(rest)
    if output ~= '' then
      vim.api.nvim_echo({ { output } }, true, {})
    end
    return true
  end,
  help = function(rest)
    local ok = pcall(vim.cmd.help, rest)
    if not ok then
      utils.echo_warning('No help for ' .. rest)
    end
    return true
  end,
  man = function(rest)
    local ok, err = pcall(vim.cmd.Man, rest)
    if not ok then
      utils.echo_warning(tostring(err))
    end
    return true
  end,
  info = function(rest)
    if vim.fn.executable('info') ~= 1 then
      utils.echo_warning('The info program is not installed')
      return true
    end
    local file, node = rest:match('^([^#:]*)[#:]*(.*)$')
    local command = { 'info', file }
    if node and node ~= '' then
      table.insert(command, '--node=' .. node)
    end
    vim.cmd.split()
    vim.cmd.terminal(table.concat(vim.tbl_map(vim.fn.shellescape, command), ' '))
    return true
  end,
  elisp = function()
    utils.echo_warning('An elisp link runs Emacs Lisp, which Neovim cannot do')
    return true
  end,
}

local Link = {}
Link.__index = Link

function Link:get_name()
  return 'external'
end

---@param link string
---@return boolean
function Link:follow(link)
  local protocol, rest = link:match('^(%a+):(.+)$')
  local handler = protocol and M.handlers[protocol]
  if not handler then
    return false
  end
  return handler(rest)
end

function Link:autocomplete(_)
  return {}
end

M.source = setmetatable({}, Link)

return M
