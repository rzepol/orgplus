-- Encrypted entries: what is encrypted, round trips with a key and with a
-- passphrase, the tag, saving, and exchange with Emacs's org-crypt.
local H = require('helpers')
local Crypt = require('orgmode.org.crypt')
local config = require('orgmode.config')

local home = vim.fn.tempname()
local have_gpg = vim.fn.executable('gpg') == 1
local key = 'orgplus-test@example.com'

local function setup_gpg()
  if vim.env.GNUPGHOME == home then
    return
  end
  vim.fn.mkdir(home, 'p', '0700')
  vim.env.GNUPGHOME = home
  local result = vim
    .system({ 'gpg', '--batch', '--quiet', '--pinentry-mode', 'loopback', '--passphrase', '', '--quick-gen-key', 'Orgplus Test <' .. key .. '>', 'default', 'default', 'never' }, { text = true })
    :wait(60000)
  assert(result.code == 0, result.stderr)
end

local function open(text)
  vim.cmd('silent! %bwipeout!')
  vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(text)))
  vim.cmd('normal! zR')
end

local function buffer()
  return table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n')
end

--- Run with settings and a passphrase, restoring both.
local function case(name, settings, run)
  it(name, function()
    if not have_gpg then
      return pending('needs gpg')
    end
    setup_gpg()
    local saved = {}
    for option, value in pairs(settings) do
      saved[option] = config[option]
      config[option] = value
    end
    local ask, notify = Crypt._passphrase, vim.notify
    vim.notify = function() end
    local ok, err = pcall(run)
    Crypt._passphrase, vim.notify = ask, notify
    for option in pairs(settings) do
      config[option] = saved[option]
    end
    if not ok then
      error(err, 0)
    end
  end)
end

local sample = table.concat({
  '* Before',
  'open text',
  '* Secret                                                             :crypt:',
  'SCHEDULED: <2031-05-06 Tue>',
  ':PROPERTIES:',
  ':Owner: me',
  ':END:',
  ':LOGBOOK:',
  'CLOCK: [2031-05-06 Tue 10:00]--[2031-05-06 Tue 11:00] =>  1:00',
  ':END:',
  'the password is hunter2',
  '',
  'second paragraph',
  '** Child',
  'child text',
  '',
  '* After',
  'more open text',
}, '\n') .. '\n'

describe('crypt: what belongs to an entry', function()
  local lines = vim.split(sample, '\n', { plain = true })

  it('the text starts after the planning line and the drawers', function()
    local entry = Crypt.entry(lines, 11)
    H.eq(3, entry.heading)
    H.eq(1, entry.level)
    H.eq(11, entry.from)
    H.eq(16, entry.to)
  end)

  it('from anywhere in the entry, also from a child', function()
    H.eq(3, Crypt.entry(lines, 3).heading)
    H.eq(14, Crypt.entry(lines, 15).heading)
    H.eq(15, Crypt.entry(lines, 15).from)
    H.eq(16, Crypt.entry(lines, 15).to)
  end)

  it('an entry without text, and before the first heading', function()
    local entry = Crypt.entry({ '* A', '* B' }, 1)
    H.eq(2, entry.from)
    H.eq(2, entry.to)
    H.eq(nil, Crypt.entry({ 'text', '* A' }, 1))
  end)

  it('clock lines outside a drawer are skipped too', function()
    local entry = Crypt.entry({ '* A', 'CLOCK: [2031-05-06 Tue 10:00]', 'text' }, 1)
    H.eq(3, entry.from)
  end)

  it('knows a PGP message', function()
    local encrypted = { '* A', '-----BEGIN PGP MESSAGE-----', '', 'abc', '-----END PGP MESSAGE-----', '* B' }
    local first, last = Crypt.message(encrypted, Crypt.entry(encrypted, 1))
    H.eq(2, first)
    H.eq(5, last)
    H.eq(nil, (Crypt.message(lines, Crypt.entry(lines, 3))))
    local broken = { '* A', '-----BEGIN PGP MESSAGE-----', 'abc', '* B' }
    H.eq(nil, (Crypt.message(broken, Crypt.entry(broken, 1))))
  end)
end)

describe('crypt: with a key', function()
  case('encrypts the text and what is below, and brings it back', { org_crypt_key = key }, function()
    open(sample)
    vim.api.nvim_win_set_cursor(0, { 11, 0 })
    Crypt.encrypt_entry()
    local text = buffer()
    H.ok(not text:find('hunter2', 1, true))
    H.ok(not text:find('child text', 1, true))
    H.ok(not text:find('** Child', 1, true))
    H.ok(text:find('open text\n* Secret', 1, true))
    H.ok(text:find(':Owner: me', 1, true))
    H.ok(text:find('SCHEDULED: <2031-05-06 Tue>', 1, true))
    H.ok(text:find('CLOCK: [2031-05-06 Tue 10:00]', 1, true))
    H.ok(text:find(':END:\n-----BEGIN PGP MESSAGE-----', 1, true))
    H.ok(text:find('-----END PGP MESSAGE-----\n\n* After\nmore open text', 1, true), text)
    vim.api.nvim_win_set_cursor(0, { 3, 0 })
    Crypt.decrypt_entry()
    H.eq(sample, buffer() .. '\n')
  end)

  case('doing it twice changes nothing', { org_crypt_key = key }, function()
    open(sample)
    H.eq(true, Crypt.encrypt_at(0, 3))
    local once = buffer()
    H.eq(false, Crypt.encrypt_at(0, 3))
    H.eq(once, buffer())
    H.eq(true, Crypt.decrypt_at(0, 3))
    H.eq(false, Crypt.decrypt_at(0, 3))
    H.eq(sample, buffer() .. '\n')
    H.eq(false, Crypt.encrypt_at(0, 17) == nil)
  end)

  case('text that was not changed gets the same message again', { org_crypt_key = key }, function()
    open(sample)
    Crypt.encrypt_at(0, 3)
    local first = buffer()
    Crypt.decrypt_at(0, 3)
    Crypt.encrypt_at(0, 3)
    H.eq(first, buffer())
    Crypt.decrypt_at(0, 3)
    vim.api.nvim_buf_set_lines(0, 10, 11, false, { 'the password is other' })
    Crypt.encrypt_at(0, 3)
    H.ok(first ~= buffer())
    Crypt.decrypt_at(0, 3)
    H.ok(buffer():find('the password is other', 1, true))
  end)

  case('the CRYPTKEY of the entry is used', { org_crypt_key = 'nobody-has-this-key@example.com' }, function()
    open('* A\n:PROPERTIES:\n:CRYPTKEY: ' .. key .. '\n:END:\nsecret\n* B\nsecret two\n')
    H.eq(true, Crypt.encrypt_at(0, 1))
    H.ok(not buffer():find('secret\n', 1, true))
    H.eq(true, Crypt.decrypt_at(0, 1))
    H.ok(buffer():find('secret\n', 1, true))
    -- the configured key does not exist: nothing is lost
    local changed, err = Crypt.encrypt_at(0, 6)
    H.eq(nil, changed)
    H.ok(err and err ~= '')
    H.ok(buffer():find('secret two', 1, true))
  end)

  case('decrypted text is kept out of the swap and undo files', { org_crypt_key = key }, function()
    open(sample)
    Crypt.encrypt_at(0, 3)
    vim.bo.swapfile = true
    vim.bo.undofile = true
    Crypt.decrypt_at(0, 3)
    H.eq(false, vim.bo.swapfile)
    H.eq(false, vim.bo.undofile)
  end)

  case('an indented message is read', { org_crypt_key = key }, function()
    open('* A\nsecret\n')
    Crypt.encrypt_at(0, 1)
    local lines = vim.api.nvim_buf_get_lines(0, 1, -1, false)
    for index, line in ipairs(lines) do
      lines[index] = line ~= '' and ('  ' .. line) or line
    end
    vim.api.nvim_buf_set_lines(0, 1, -1, false, lines)
    H.eq(true, Crypt.decrypt_at(0, 1))
    H.eq('* A\nsecret', buffer())
  end)
end)

describe('crypt: with a passphrase', function()
  case('without a key a passphrase is asked for', { org_crypt_key = '' }, function()
    open(sample)
    local asked = {}
    Crypt._passphrase = function(confirm)
      table.insert(asked, confirm)
      return 'correct horse'
    end
    H.eq(true, Crypt.encrypt_at(0, 3))
    H.ok(not buffer():find('hunter2', 1, true))
    H.eq(true, Crypt.decrypt_at(0, 3))
    H.eq(sample, buffer() .. '\n')
    H.eq(true, asked[1])
  end)

  case('a wrong passphrase leaves the entry as it is', { org_crypt_key = '' }, function()
    open('* A\nsecret\n')
    Crypt._passphrase = function()
      return 'right one'
    end
    Crypt.encrypt_at(0, 1)
    local encrypted = buffer()
    -- forget what the agent remembers
    vim.system({ 'gpgconf', '--kill', 'gpg-agent' }):wait(10000)
    Crypt._kept = {}
    Crypt._passphrase = function()
      return 'wrong one'
    end
    local changed, err = Crypt.decrypt_at(0, 1)
    H.eq(nil, changed)
    H.ok(err and err ~= '')
    H.eq(encrypted, buffer())
  end)

  case('no passphrase given: nothing happens', { org_crypt_key = '' }, function()
    open('* A\nsecret\n')
    Crypt._passphrase = function()
      return nil
    end
    local changed, err = Crypt.encrypt_at(0, 1)
    H.eq(nil, changed)
    H.eq('no passphrase given', err)
    H.eq('* A\nsecret', buffer())
  end)
end)

describe('crypt: entries with the tag', function()
  local tagged = table.concat({
    '* One                                                                :crypt:',
    'first secret',
    '* Two',
    'open',
    '** Three                                                       :work:crypt:',
    'third secret',
    '* Four                                                              :hidden:',
    'fourth',
  }, '\n') .. '\n'

  case('all of them are encrypted and decrypted', { org_crypt_key = key }, function()
    open(tagged)
    local count, errors = Crypt.encrypt_entries(0)
    H.eq(2, count)
    H.eq(0, #errors)
    local text = buffer()
    H.ok(not text:find('first secret', 1, true))
    H.ok(not text:find('third secret', 1, true))
    H.ok(text:find('open', 1, true))
    H.ok(text:find('fourth', 1, true))
    H.eq(0, (Crypt.encrypt_entries(0)))
    H.eq(2, (Crypt.decrypt_entries(0)))
    H.eq(tagged, buffer() .. '\n')
  end)

  case('another tag can be used', { org_crypt_key = key, org_crypt_tag_matcher = 'hidden' }, function()
    open(tagged)
    H.eq(1, (Crypt.encrypt_entries(0)))
    H.ok(not buffer():find('fourth', 1, true))
    H.ok(buffer():find('first secret', 1, true))
  end)

  case('when asked to, they are encrypted as the file is written', { org_crypt_key = key, org_crypt_use_before_save = true }, function()
    open(tagged)
    vim.api.nvim_buf_set_lines(0, 3, 4, false, { 'open and changed' })
    vim.cmd('silent write')
    local written = H.read(vim.api.nvim_buf_get_name(0))
    H.ok(not written:find('first secret', 1, true))
    H.ok(not written:find('third secret', 1, true))
    H.ok(written:find('open and changed', 1, true))
    H.ok(written:find('-----BEGIN PGP MESSAGE-----', 1, true))
  end)

  case('otherwise writing leaves them alone', { org_crypt_key = key, org_crypt_use_before_save = false }, function()
    open(tagged)
    vim.api.nvim_buf_set_lines(0, 3, 4, false, { 'open and changed' })
    vim.cmd('silent write')
    H.ok(H.read(vim.api.nvim_buf_get_name(0)):find('first secret', 1, true))
  end)
end)

describe('crypt: with Emacs', function()
  local elisp = [[(progn (require 'org-crypt) (setq org-crypt-key "%s" org-crypt-disable-auto-save nil) (goto-char (point-min)) (re-search-forward "^\\* Secret") (%s) (save-buffer))]]

  case('Emacs reads what was encrypted here', { org_crypt_key = key }, function()
    open(sample)
    Crypt.encrypt_at(0, 3)
    vim.cmd('silent write')
    local path = vim.api.nvim_buf_get_name(0)
    H.emacs({ path, '--eval', elisp:format(key, 'org-decrypt-entry') })
    H.eq(sample, H.read(path))
  end)

  case('what Emacs encrypted is read here, and it encrypts the same lines', { org_crypt_key = key }, function()
    local path = H.tmp_org(sample)
    H.emacs({ path, '--eval', elisp:format(key, 'org-encrypt-entry') })
    local theirs = H.read(path)
    H.ok(not theirs:find('hunter2', 1, true))
    open(sample)
    Crypt.encrypt_at(0, 3)
    -- the same lines stay readable around the message
    local function frame(text)
      return (text:gsub('%-%-%-%-%-BEGIN PGP MESSAGE.-END PGP MESSAGE%-%-%-%-%-', '<MESSAGE>'))
    end
    H.eq(frame(theirs), frame(buffer() .. '\n'))
    vim.cmd('silent! %bwipeout!')
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    H.eq(true, Crypt.decrypt_at(0, 3))
    H.eq(sample, buffer() .. '\n')
  end)

  it('the keys are mapped; the test keyring is removed', function()
    vim.cmd('silent! %bwipeout!')
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org('* x\n')))
    local found = {}
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, 'n')) do
      found[map.desc or ''] = true
    end
    H.ok(found['org encrypt entry'])
    H.ok(found['org decrypt entry'])
    if vim.env.GNUPGHOME == home then
      vim.system({ 'gpgconf', '--kill', 'gpg-agent' }):wait(10000)
      vim.env.GNUPGHOME = nil
      vim.fn.delete(home, 'rf')
    end
  end)
end)
