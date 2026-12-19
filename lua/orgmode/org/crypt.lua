-- Encrypted entries (Emacs: org-crypt).
--
-- The text of an entry, with the entries below it, is replaced by a PGP
-- message made by GnuPG, and put back by decrypting it:
--
--   * Passwords                                                   :crypt:
--   -----BEGIN PGP MESSAGE-----
--   ...
--   -----END PGP MESSAGE-----
--
-- The heading, its planning line, property drawer, clock lines and logbook
-- stay readable. The key is the entry's CRYPTKEY property, else
-- `org_crypt_key`; without a key the text is encrypted with a passphrase.
-- With `org_crypt_use_before_save` every entry that has the tag
-- `org_crypt_tag_matcher` is encrypted when the file is written.
local config = require('orgmode.config')

local M = {}

local BEGIN = '-----BEGIN PGP MESSAGE-----'
local END = '-----END PGP MESSAGE-----'

--- Run gpg; replaced in tests. Returns the output, or nil and the error.
---@param args string[]
---@param input string
---@return string? output, string? err
M._gpg = function(args, input)
  if vim.fn.executable('gpg') ~= 1 then
    return nil, 'gpg (GnuPG) is not installed'
  end
  local command = { 'gpg', '--batch', '--yes', '--quiet', '--no-tty' }
  vim.list_extend(command, args)
  local result = vim.system(command, { stdin = input, text = true }):wait(120000)
  if result.code ~= 0 then
    return nil, vim.trim(result.stderr or '') ~= '' and vim.trim(result.stderr) or ('gpg failed (%s)'):format(result.code)
  end
  return result.stdout
end

--- Ask for a passphrase; replaced in tests. CONFIRM asks twice.
---@param confirm boolean
---@return string? passphrase
M._passphrase = function(confirm)
  local first = vim.fn.inputsecret('Passphrase: ')
  if first == '' then
    return nil
  end
  if confirm and vim.fn.inputsecret('Passphrase again: ') ~= first then
    vim.notify('[orgplus] the passphrases differ', vim.log.levels.WARN)
    return nil
  end
  return first
end

local function level_of(line)
  local stars = line:match('^(%*+)%s')
  return stars and #stars or nil
end

--- The entry of ROW: its heading row, the first row after its planning
--- line and drawers, and the row after its last line that is not empty.
---@param lines string[]
---@param row integer 1-based
---@return { heading: integer, level: integer, from: integer, to: integer }?
function M.entry(lines, row)
  local heading = row
  while heading >= 1 and not level_of(lines[heading]) do
    heading = heading - 1
  end
  if heading < 1 then
    return nil
  end
  local level = level_of(lines[heading])
  local from = heading + 1
  while from <= #lines do
    local line = lines[from]
    if line:match('^%s*[A-Z]+:%s') and (line:match('SCHEDULED:') or line:match('DEADLINE:') or line:match('CLOSED:')) then
      from = from + 1
    elseif line:match('^%s*CLOCK:') then
      from = from + 1
    elseif line:match('^%s*:PROPERTIES:%s*$') or line:match('^%s*:LOGBOOK:%s*$') then
      local stop = from + 1
      while stop <= #lines and not lines[stop]:match('^%s*:END:%s*$') and not level_of(lines[stop]) do
        stop = stop + 1
      end
      if stop > #lines or level_of(lines[stop]) then
        break
      end
      from = stop + 1
    else
      break
    end
  end
  local to = heading + 1
  while to <= #lines do
    local other = level_of(lines[to])
    if other and other <= level then
      break
    end
    to = to + 1
  end
  -- back over the empty lines at the end
  while to > from and lines[to - 1]:match('^%s*$') do
    to = to - 1
  end
  return { heading = heading, level = level, from = from, to = math.max(to, from) }
end

--- The rows of the PGP message of an entry, when it is encrypted.
---@return integer? first, integer? last
function M.message(lines, entry)
  if not lines[entry.from] or vim.trim(lines[entry.from]) ~= BEGIN then
    return nil
  end
  for row = entry.from + 1, #lines do
    if vim.trim(lines[row]) == END then
      return entry.from, row
    end
    if level_of(lines[row]) then
      return nil
    end
  end
  return nil
end

local function tags_of(line)
  local tags = line:match('%s(:[%w_@#%%:]+:)%s*$')
  return tags and vim.split(tags:sub(2, -2), ':', { plain = true }) or {}
end

--- The key an entry is encrypted for: its CRYPTKEY, else the configured
--- one. nil means a passphrase.
local function key_for(lines, entry)
  for row = entry.heading + 1, entry.from - 1 do
    local value = lines[row]:match('^%s*:CRYPTKEY:%s*(.-)%s*$')
    if value then
      return (value ~= '' and value ~= 'nil') and value or nil
    end
  end
  local key = config.org_crypt_key
  return (type(key) == 'string' and key ~= '') and key or nil
end

M._kept = {} -- buffer -> { digest of the text and key -> the message it came from }

local function digest(text, key)
  return vim.fn.sha256(text .. '\0' .. tostring(key))
end

--- Keep decrypted text out of the swap and undo files of the buffer.
local function guard(buf)
  if config.org_crypt_disable_auto_save == false then
    return
  end
  if vim.bo[buf].swapfile or vim.bo[buf].undofile then
    vim.bo[buf].swapfile = false
    vim.bo[buf].undofile = false
    vim.notify('[orgplus] decrypted text: the swap file and the undo file are off for this buffer')
  end
end

---Encrypt the entry of ROW in a buffer.
---@param buf integer
---@param row integer 1-based
---@return boolean? changed nil and an error when it failed
---@return string? err
function M.encrypt_at(buf, row)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local entry = M.entry(lines, row)
  if not entry then
    return nil, 'not in an entry'
  end
  local _, last = M.message(lines, entry)
  if last and last < entry.to - 1 then
    return nil, 'text follows the encrypted message. Decrypt the entry before editing it'
  end
  if last or entry.to <= entry.from then
    return false
  end
  local text = table.concat(vim.list_slice(lines, entry.from, entry.to - 1), '\n') .. '\n'
  local key = key_for(lines, entry)
  local kept = (M._kept[buf] or {})[digest(text, key)]
  local message
  if kept then
    -- unchanged since it was decrypted: the same message again
    message = kept
  else
    local err
    if key then
      message, err = M._gpg({ '--armor', '--encrypt', '--recipient', key }, text)
    else
      local passphrase = M._passphrase(true)
      if not passphrase then
        return nil, 'no passphrase given'
      end
      message, err = M._gpg({ '--armor', '--symmetric', '--pinentry-mode', 'loopback', '--passphrase-fd', '0' }, passphrase .. '\n' .. text)
    end
    if not message then
      return nil, err
    end
  end
  local new = vim.split((message:gsub('\n+$', '')), '\n', { plain = true })
  vim.api.nvim_buf_set_lines(buf, entry.from - 1, entry.to - 1, false, new)
  return true
end

---Decrypt the entry of ROW in a buffer.
---@return boolean? changed, string? err
function M.decrypt_at(buf, row)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local entry = M.entry(lines, row)
  if not entry then
    return nil, 'not in an entry'
  end
  local first, last = M.message(lines, entry)
  if not first then
    return false
  end
  local message = {}
  for index = first, last do
    table.insert(message, (lines[index]:gsub('^[ \t]*', '')))
  end
  local armored = table.concat(message, '\n') .. '\n'
  local text, err = M._gpg({ '--decrypt' }, armored)
  if not text then
    -- no agent could ask: ask here
    local passphrase = M._passphrase(false)
    if not passphrase then
      return nil, err
    end
    local again
    text, again = M._gpg({ '--decrypt', '--pinentry-mode', 'loopback', '--passphrase-fd', '0' }, passphrase .. '\n' .. armored)
    if not text then
      return nil, again or err
    end
  end
  guard(buf)
  M._kept[buf] = M._kept[buf] or {}
  M._kept[buf][digest(text, key_for(lines, entry))] = armored
  local new = vim.split((text:gsub('\n$', '')), '\n', { plain = true })
  vim.api.nvim_buf_set_lines(buf, first - 1, last, false, new)
  return true
end

local function has_crypt_tag(line)
  local wanted = config.org_crypt_tag_matcher or 'crypt'
  return vim.tbl_contains(tags_of(line), wanted)
end

---Encrypt every entry of the buffer that has the tag.
---@return integer encrypted, string[] errors
function M.encrypt_entries(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local count, errors = 0, {}
  -- from the end, so that rows above stay where they are
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for row = #lines, 1, -1 do
    if level_of(lines[row]) and has_crypt_tag(lines[row]) then
      local changed, err = M.encrypt_at(buf, row)
      if changed then
        count = count + 1
      elseif changed == nil then
        table.insert(errors, ('line %d: %s'):format(row, err))
      end
    end
  end
  return count, errors
end

---Decrypt every encrypted entry of the buffer that has the tag.
---@return integer decrypted, string[] errors
function M.decrypt_entries(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local count, errors = 0, {}
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for row = #lines, 1, -1 do
    if level_of(lines[row]) and has_crypt_tag(lines[row]) then
      local changed, err = M.decrypt_at(buf, row)
      if changed then
        count = count + 1
      elseif changed == nil then
        table.insert(errors, ('line %d: %s'):format(row, err))
      end
    end
  end
  return count, errors
end

local function report(what, count, errors)
  if #errors > 0 then
    vim.notify(('[orgplus] %s %d; failed:\n%s'):format(what, count, table.concat(errors, '\n')), vim.log.levels.ERROR)
  else
    vim.notify(('[orgplus] %s %d entr%s'):format(what, count, count == 1 and 'y' or 'ies'))
  end
end

--- Encrypt the entry at the cursor (Emacs: org-encrypt-entry).
function M.encrypt_entry()
  local changed, err = M.encrypt_at(0, vim.api.nvim_win_get_cursor(0)[1])
  if changed == nil then
    vim.notify('[orgplus] not encrypted: ' .. tostring(err), vim.log.levels.ERROR)
  elseif not changed then
    vim.notify('[orgplus] nothing to encrypt here')
  end
end

--- Decrypt the entry at the cursor (Emacs: org-decrypt-entry).
function M.decrypt_entry()
  local changed, err = M.decrypt_at(0, vim.api.nvim_win_get_cursor(0)[1])
  if changed == nil then
    vim.notify('[orgplus] not decrypted: ' .. tostring(err), vim.log.levels.ERROR)
  elseif not changed then
    vim.notify('[orgplus] this entry is not encrypted')
  end
end

function M.encrypt_all()
  report('encrypted', M.encrypt_entries(0))
end

function M.decrypt_all()
  report('decrypted', M.decrypt_entries(0))
end

--- Before a file is written: encrypt what has the tag (Emacs:
--- org-crypt-use-before-save-magic). Propagate failures to the writer.
function M.before_save(buf)
  if not config.org_crypt_use_before_save then
    return
  end
  local view = vim.api.nvim_get_current_buf() == buf and vim.fn.winsaveview() or nil
  local _, errors = M.encrypt_entries(buf)
  if view then
    pcall(vim.fn.winrestview, view)
  end
  if #errors > 0 then
    error('[orgplus] Write aborted. Encryption failed:\n' .. table.concat(errors, '\n'), 0)
  end
end

return M
