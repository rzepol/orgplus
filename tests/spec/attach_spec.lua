-- Attachments: the directory of an entry, attaching, the ATTACH tag, links.
local H = require('helpers')
local attach = require('orgmode.org.attach')

local doc = [[
* Uuid
:PROPERTIES:
:ID: 0f1e2d3c-aaaa-bbbb-cccc-1234567890ab
:END:
** Child of uuid
* Timestamp id
:PROPERTIES:
:ID: 20300305T101112.123456
:END:
* Short
:PROPERTIES:
:ID: x
:END:
* With dir
:PROPERTIES:
:DIR: sub/my files
:ID: zzzzzz
:END:
** Child of dir
* No id
* Six
:PROPERTIES:
:ID: abcdef
:END:
]]

local rows = { 1, 5, 6, 10, 14, 19, 20, 21 }

--- A directory of its own holding the org file, so `data/` does not collide.
local function setup(text)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  dir = vim.uv.fs_realpath(dir)
  local path = dir .. '/a.org'
  H.write(path, text or doc)
  vim.cmd('silent edit ' .. vim.fn.fnameescape(path))
  vim.bo.filetype = 'org'
  return dir, path
end

local function at(row)
  vim.api.nvim_win_set_cursor(0, { row, 0 })
  return require('orgmode').files:get_closest_headline()
end

local function lines()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

local function close()
  vim.cmd('silent! bwipeout!')
end

describe('attachments: the directory of an entry (compared with Emacs)', function()
  it('from the ID or the DIR property', function()
    local dir, path = setup()
    local emacs = H.emacs({ path, '--eval', ([[(progn (require 'org-attach) (dolist (l '(%s)) (goto-char (point-min)) (forward-line (1- l)) (princ (format "%%d %%s\n" l (org-attach-dir nil t)))))]]):format(table.concat(rows, ' ')) })
    local ours = {}
    for _, row in ipairs(rows) do
      local found = attach.dir(at(row))
      -- Emacs leaves a DIR as written
      if found and found:sub(1, #dir) == dir and row == 14 then
        found = found:sub(#dir + 2)
      end
      table.insert(ours, ('%d %s'):format(row, found or 'nil'))
    end
    H.eq(vim.trim(emacs), table.concat(ours, '\n'))
    close()
  end)

  it('with inheritance, a child uses the directory of its parent', function()
    local dir, path = setup()
    local emacs = H.emacs({ path, '--eval', [[(progn (require 'org-attach) (setq org-attach-use-inheritance t) (dolist (l '(5 19)) (goto-char (point-min)) (forward-line (1- l)) (princ (format "%d %s\n" l (org-attach-dir nil t)))))]] })
    local config = require('orgmode.config').opts
    config.org_attach_use_inheritance = true
    local a, b = attach.dir(at(5)), attach.dir(at(19))
    config.org_attach_use_inheritance = 'selective'
    H.eq(vim.trim(emacs), ('5 %s\n19 %s'):format(a, b:sub(#dir + 2)))
    close()
  end)

  it('a directory that exists wins over the first form', function()
    local dir = setup()
    H.eq(dir .. '/data/20/300305T101112.123456', attach.dir(at(6)))
    vim.fn.mkdir(dir .. '/data/203003/05T101112.123456', 'p')
    H.eq(dir .. '/data/203003/05T101112.123456', attach.dir(at(6)))
    close()
  end)

  it('the forms an ID can take', function()
    H.eq({ 'ab/cdefg', 'abcdef/g', '__/a/abcdefg' }, attach.id_paths('abcdefg'))
    H.eq({ 'ab/c', '__/a/abc' }, attach.id_paths('abc'))
    H.eq({ '__/a/ab' }, attach.id_paths('ab'))
  end)

  it('org_attach_id_dir moves the directories', function()
    local dir = setup()
    local config = require('orgmode.config').opts
    config.org_attach_id_dir = '.attach'
    local found = attach.dir(at(21))
    config.org_attach_id_dir = 'data/'
    H.eq(dir .. '/.attach/ab/cdef', found)
    close()
  end)
end)

describe('attachments: attaching', function()
  it('copies the file, tags the entry (compared with Emacs)', function()
    local dir, path = setup()
    local source = dir .. '/src.txt'
    H.write(source, 'hello\n')
    local emacs_dir = vim.fn.tempname()
    vim.fn.mkdir(emacs_dir, 'p')
    H.write(emacs_dir .. '/a.org', doc)
    local emacs = H.emacs({ emacs_dir .. '/a.org', '--eval', ([[(progn (require 'org-attach) (goto-char (point-min)) (org-attach-attach "%s" nil 'cp) (princ (buffer-string)))]]):format(source) })
    local target = attach.attach(at(1), source)
    H.eq(dir .. '/data/0f/1e2d3c-aaaa-bbbb-cccc-1234567890ab/src.txt', target)
    H.eq('hello\n', H.read(target))
    H.ok(vim.uv.fs_stat(source), 'a copy leaves the file')
    H.eq(vim.split(vim.trim(emacs), '\n')[1], lines()[1])
    H.eq(vim.trim(emacs), vim.trim(table.concat(lines(), '\n')))
    H.eq({ 'src.txt' }, attach.files(attach.dir(at(1))))
    close()
  end)

  it('an entry without an ID gets one', function()
    local dir = setup()
    local source = dir .. '/src.txt'
    H.write(source, 'x')
    local target = assert(attach.attach(at(20), source))
    local id
    for _, line in ipairs(lines()) do
      id = id or line:match('^%s*:ID:%s+(%S+)')
    end
    local own
    for i, line in ipairs(lines()) do
      if line:match('^%* No id') then
        H.ok(line:match(':ATTACH:$'))
        own = lines()[i + 2]:match(':ID:%s+(%S+)')
      end
    end
    H.ok(own and #own > 6)
    H.eq(dir .. '/data/' .. own:sub(1, 2) .. '/' .. own:sub(3) .. '/src.txt', target)
    close()
  end)

  it('moves, links and symlinks', function()
    local dir = setup()
    local function make(name)
      H.write(dir .. '/' .. name, name)
      return dir .. '/' .. name
    end
    local headline = at(21)
    local moved = assert(attach.attach(headline, make('m.txt'), 'mv'))
    H.eq(nil, vim.uv.fs_stat(dir .. '/m.txt'))
    H.eq('m.txt', H.read(moved))
    local linked = assert(attach.attach(at(21), make('l.txt'), 'ln'))
    H.eq(vim.uv.fs_stat(dir .. '/l.txt').ino, vim.uv.fs_stat(linked).ino)
    local sym = assert(attach.attach(at(21), make('s.txt'), 'lns'))
    H.eq('link', vim.uv.fs_lstat(sym).type)
    H.eq(dir .. '/s.txt', vim.uv.fs_readlink(sym))
    H.eq({ 'l.txt', 'm.txt', 's.txt' }, attach.files(attach.dir(at(21))))
    close()
  end)

  it('a DIR property with a blank in it is used as written', function()
    local dir = setup()
    H.write(dir .. '/f.txt', 'f')
    local target = assert(attach.attach(at(14), dir .. '/f.txt'))
    H.eq(dir .. '/sub/my files/f.txt', target)
    close()
  end)

  it('a missing file or a directory is refused, and nothing changes', function()
    local dir = setup()
    local before = lines()
    local target, err = attach.attach(at(20), dir .. '/nope.txt')
    H.eq(nil, target)
    H.ok(err:find('No such file'))
    target, err = attach.attach(at(20), dir)
    H.eq(nil, target)
    H.ok(err:find('Not a file'))
    H.eq(before, lines())
    H.eq(nil, vim.uv.fs_stat(dir .. '/data'))
    close()
  end)

  it('keeps the other tags of the entry', function()
    local dir = setup('* Entry :a:b:\n:PROPERTIES:\n:ID: abcdef\n:END:\n')
    H.write(dir .. '/f.txt', 'f')
    assert(attach.attach(at(1), dir .. '/f.txt'))
    H.ok(lines()[1]:match(':a:b:ATTACH:$'), lines()[1])
    -- a second file does not add the tag again
    H.write(dir .. '/g.txt', 'g')
    assert(attach.attach(at(1), dir .. '/g.txt'))
    H.ok(lines()[1]:match(':a:b:ATTACH:$'), lines()[1])
    H.eq(nil, lines()[1]:match('ATTACH.*ATTACH'))
    close()
  end)

  it('no tag when org_attach_auto_tag is off', function()
    local dir = setup()
    local config = require('orgmode.config').opts
    config.org_attach_auto_tag = false
    H.write(dir .. '/f.txt', 'f')
    local ok, err = pcall(function()
      assert(attach.attach(at(21), dir .. '/f.txt'))
      H.eq('* Six', lines()[21])
    end)
    config.org_attach_auto_tag = 'ATTACH'
    close()
    if not ok then
      error(err, 0)
    end
  end)
end)

describe('attachments: deleting and syncing', function()
  local function with_files()
    local dir = setup()
    for _, name in ipairs({ 'a.txt', 'b.txt' }) do
      H.write(dir .. '/' .. name, name)
      assert(attach.attach(at(21), dir .. '/' .. name, 'mv'))
    end
    return dir, dir .. '/data/ab/cdef'
  end

  it('deleting one keeps the tag while files remain', function()
    local _, store = with_files()
    H.eq(true, attach.delete_one(at(21), 'a.txt'))
    H.eq(1, attach.sync(at(21)))
    H.ok(lines()[21]:match(':ATTACH:$'))
    H.eq({ 'b.txt' }, attach.files(store))
    -- not a name: refused
    H.eq(false, attach.delete_one(at(21), '../a.org'))
    H.eq(false, attach.delete_one(at(21), 'missing.txt'))
    close()
  end)

  it('deleting the last one removes tag and directory on sync', function()
    local _, store = with_files()
    attach.delete_one(at(21), 'a.txt')
    attach.delete_one(at(21), 'b.txt')
    H.eq(0, attach.sync(at(21)))
    H.eq('* Six', lines()[21])
    H.eq(nil, vim.uv.fs_stat(store))
    close()
  end)

  it('deleting all removes the directory and the tag', function()
    local dir, store = with_files()
    H.eq(2, attach.delete_all(at(21)))
    H.eq(nil, vim.uv.fs_stat(store))
    H.eq('* Six', lines()[21])
    H.ok(vim.uv.fs_stat(dir .. '/a.org'))
    H.eq(0, attach.delete_all(at(21)))
    close()
  end)

  it('sync adds the tag for files put there by hand', function()
    local dir = setup()
    vim.fn.mkdir(dir .. '/data/ab/cdef', 'p')
    H.write(dir .. '/data/ab/cdef/byhand.pdf', 'x')
    H.write(dir .. '/data/ab/cdef/.hidden', 'x')
    H.write(dir .. '/data/ab/cdef/old.txt~', 'x')
    H.eq(1, attach.sync(at(21)))
    H.ok(lines()[21]:match(':ATTACH:$'))
    H.eq({ 'byhand.pdf' }, attach.files(dir .. '/data/ab/cdef'))
    close()
  end)

  it('an entry without ID or DIR has no attachments, and stays as it is', function()
    setup()
    local before = lines()
    H.eq(nil, attach.dir(at(20)))
    H.eq({}, attach.files(nil))
    H.eq(0, attach.sync(at(20)))
    H.eq(before, lines())
    close()
  end)
end)

describe('attachments: naming the directory', function()
  it('files move to the new directory, and back when it is forgotten', function()
    local dir = setup()
    H.write(dir .. '/f.txt', 'f')
    assert(attach.attach(at(21), dir .. '/f.txt', 'mv'))
    local new = attach.set_directory(at(21), 'papers')
    H.eq(dir .. '/papers', new)
    H.eq({ 'f.txt' }, attach.files(new))
    H.eq(nil, vim.uv.fs_stat(dir .. '/data/ab/cdef'))
    H.ok(table.concat(vim.list_slice(lines(), 21), '\n'):find(':DIR:%s+papers'))
    local back = attach.set_directory(at(21), nil)
    H.eq(dir .. '/data/ab/cdef', back)
    H.eq({ 'f.txt' }, attach.files(back))
    H.eq(nil, table.concat(vim.list_slice(lines(), 21), '\n'):find(':DIR:'))
    close()
  end)
end)

describe('attachments: links and the menu', function()
  it('an attachment link opens the file of the entry it is in', function()
    local dir = setup('* Entry\n:PROPERTIES:\n:ID: abcdef\n:END:\nSee [[attachment:note.txt]] and [[attachment:scan.pdf]] and [[attachment:gone.txt]].\n')
    vim.fn.mkdir(dir .. '/data/ab/cdef', 'p')
    H.write(dir .. '/data/ab/cdef/note.txt', 'the note\n')
    H.write(dir .. '/data/ab/cdef/scan.pdf', 'x')
    local opened = {}
    local saved = attach._open
    attach._open = function(path)
      table.insert(opened, path)
    end
    local ok, err = pcall(function()
      H.eq(dir .. '/data/ab/cdef/note.txt', attach.expand(at(5), 'note.txt'))
      H.eq(true, attach.link:follow('attachment:scan.pdf'))
      H.eq({ dir .. '/data/ab/cdef/scan.pdf' }, opened)
      H.eq(true, attach.link:follow('attachment:gone.txt'))
      H.eq(1, #opened)
      H.eq(false, attach.link:follow('file:note.txt'))
      H.eq({ 'attachment:note.txt' }, attach.link:autocomplete('attachment:n'))
      H.eq({ 'attachment:note.txt' }, attach.link:autocomplete({ base = 'attachment:n' }))
      H.eq({}, attach.link:autocomplete({ base = 'file:n' }))
      H.eq({}, attach.link:autocomplete({}))
      H.eq(true, attach.link:follow('attachment:note.txt'))
      H.eq('the note', vim.api.nvim_buf_get_lines(0, 0, 1, false)[1])
    end)
    attach._open = saved
    vim.cmd('silent! %bwipeout!')
    if not ok then
      error(err, 0)
    end
  end)

  it('every menu key has a command, and the key is mapped', function()
    local keys = {}
    for _, item in ipairs(attach.menu) do
      H.eq('function', type(attach.commands[item[2]]))
      H.eq(nil, keys[item[1]])
      keys[item[1]] = true
    end
    H.eq(17, #attach.menu)
    H.ok(keys.u)
    setup()
    H.ok(vim.fn.maparg('<Leader>oxa', 'n') ~= '')
    close()
  end)

  it('revealing makes the directory and hands it to the system', function()
    local dir = setup()
    local opened
    local saved = attach._open
    attach._open = function(path)
      opened = path
    end
    at(21)
    attach.run('reveal')
    attach._open = saved
    H.eq(dir .. '/data/ab/cdef', opened)
    H.eq('directory', vim.uv.fs_stat(opened).type)
    close()
  end)
end)
