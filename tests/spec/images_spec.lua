-- Inline images: which links count, sizes, and where pictures are drawn.
-- The drawing itself is replaced by a recorder; no terminal is involved.
local H = require('helpers')
local images = require('orgmode.org.structure.images')
local config = require('orgmode.config')

--- The first bytes of a PNG file of the given size (no pixel data).
local function png(width, height)
  local function u32(n)
    return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256)
  end
  return '\137PNG\r\n\26\n' .. u32(13) .. 'IHDR' .. u32(width) .. u32(height) .. '\8\6\0\0\0' .. u32(0)
end

local function write_bytes(path, bytes)
  local f = assert(io.open(path, 'wb'))
  f:write(bytes)
  f:close()
end

--- A backend that records what is drawn.
local function recorder()
  local r = { next = 1, drawn = {}, calls = {} }
  r.set = function(data_or_id, opts)
    table.insert(r.calls, { type(data_or_id), vim.deepcopy(opts) })
    if type(data_or_id) == 'string' then
      local id = r.next
      r.next = id + 1
      r.drawn[id] = vim.deepcopy(opts)
      return id
    end
    r.drawn[data_or_id] = vim.deepcopy(opts)
    return data_or_id
  end
  r.del = function(id)
    r.drawn[id] = nil
    return true
  end
  r.count = function()
    return vim.tbl_count(r.drawn)
  end
  return r
end

describe('inline images: reading', function()
  it('reads the size of a PNG from its header', function()
    local w, h = images.png_size(png(640, 480))
    H.eq(640, w)
    H.eq(480, h)
    H.eq(nil, (images.png_size('GIF89a' .. ('x'):rep(40))))
    H.eq(nil, (images.png_size('')))
    H.eq(nil, (images.png_size(nil)))
  end)

  it('finds image links without a description', function()
    local links = images.links({
      'See [[file:a.png]] and [[./b.JPG]] and [[~/c.gif]].',
      '[[file:shot.png][with a description]] is an ordinary link',
      '[[https://example.com/x.png]] is on the web',
      '[[file:notes.org]] is no picture',
      '[[/abs/d.webp]]',
      '[[attachment:scan.png]]',
    })
    local found = {}
    for _, l in ipairs(links) do
      table.insert(found, l.line .. ':' .. l.path)
    end
    H.eq('1:a.png 1:./b.JPG 1:~/c.gif 5:/abs/d.webp 6:attachment:scan.png', table.concat(found, ' '))
  end)

  it('#+ATTR_ORG: :width applies to the link below it, also past a caption', function()
    local links = images.links({
      '#+ATTR_ORG: :width 300',
      '#+CAPTION: A picture',
      '[[file:a.png]]',
      '[[file:b.png]]',
    })
    H.eq(300, links[1].width)
    H.eq(nil, links[2].width)
  end)

  it('links in a source block are not pictures', function()
    H.eq(0, #images.links({ '#+begin_src org', '[[file:a.png]]', '#+end_src' }))
  end)

  it('sizes in cells: own width, a wanted width, the window, the row limit', function()
    local cols, rows = images.cells(400, 200, 80)
    H.eq(40, cols)
    H.eq(10, rows)
    cols, rows = images.cells(400, 200, 80, 200)
    H.eq(20, cols)
    H.eq(5, rows)
    cols, rows = images.cells(2000, 1000, 60)
    H.eq(60, cols)
    H.eq(15, rows)
    cols, rows = images.cells(400, 1600, 80, nil, 20)
    H.eq(20, rows)
    H.eq(10, cols)
    cols, rows = images.cells(3, 3, 80)
    H.eq(1, cols)
    H.eq(1, rows)
  end)

  it('org_image_actual_width sets the width for every picture', function()
    local before = config.org_image_actual_width
    config.org_image_actual_width = 100
    local cols = images.cells(400, 200, 80)
    config.org_image_actual_width = before
    H.eq(10, cols)
  end)

  it('resolves a relative path against the file of the buffer', function()
    local path = H.tmp_org('x\n')
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    local dir = vim.fs.dirname(path)
    H.eq(vim.fs.normalize(dir .. '/pics/a.png'), images.resolve('pics/a.png', 0 + vim.api.nvim_get_current_buf(), 1))
    H.eq('/abs/a.png', images.resolve('/abs/a.png', vim.api.nvim_get_current_buf(), 1))
  end)

  it('a missing file and a file that is no picture are reported, not shown', function()
    local bytes, problem = images.read('/nonexistent/x.png')
    H.eq(nil, bytes)
    H.eq('no such file', problem)
  end)
end)

describe('inline images: display', function()
  local function setup(body)
    vim.cmd('silent! %bwipeout!')
    vim.cmd('silent! only')
    local path = H.tmp_org('x\n')
    local dir = vim.fs.dirname(path)
    write_bytes(dir .. '/small.png', png(200, 100))
    write_bytes(dir .. '/tall.png', png(100, 4000))
    write_bytes(dir .. '/broken.png', 'not a png at all, just text of some length')
    H.write(path, body)
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    vim.wo.wrap = false
    vim.cmd('silent! normal! zR')
    local r = recorder()
    images.backend = r
    return vim.api.nvim_get_current_buf(), r
  end

  local function finish(buf)
    images.disable(buf)
    images.backend = nil
  end

  it('reserves lines below the link and draws the picture there', function()
    local buf, r = setup('* Heading\n[[file:small.png]]\nafter\n')
    images.enable(buf)
    local shown = images.shown(buf)
    H.eq(1, #shown)
    H.eq(2, shown[1].line)
    H.eq(20, shown[1].cols)
    H.eq(5, shown[1].rows)
    H.eq(1, r.count())
    local opts = r.drawn[shown[1].id]
    -- line 2 is on screen row 2; the picture starts on the row below it
    H.eq(3, opts.row)
    H.eq(20, opts.width)
    H.eq(5, opts.height)
    -- the text after it has moved down by the reserved lines
    H.eq(8, vim.fn.screenpos(0, 3, 1).row)
    H.eq('* Heading\n[[file:small.png]]\nafter\n', table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n') .. '\n')
    H.ok(not vim.bo[buf].modified)
    finish(buf)
    H.eq(0, r.count())
  end)

  it('the picture starts at the text column of the window', function()
    local buf, r = setup('[[file:small.png]]\n')
    vim.wo.number = true
    vim.wo.numberwidth = 6
    images.enable(buf)
    local opts = r.drawn[images.shown(buf)[1].id]
    H.eq(1 + vim.fn.getwininfo(vim.api.nvim_get_current_win())[1].textoff, opts.col)
    H.ok(opts.col > 1)
    vim.wo.number = false
    finish(buf)
  end)

  it('a picture is limited in height', function()
    local buf, r = setup('[[file:tall.png]]\n')
    images.enable(buf)
    H.eq(config.org_image_max_rows, images.shown(buf)[1].rows)
    finish(buf)
    H.eq(0, r.count())
  end)

  it('a broken or missing file is reported and nothing is reserved for it', function()
    local buf, r = setup('[[file:broken.png]]\n[[file:missing.png]]\n[[file:small.png]]\n')
    images.enable(buf)
    H.eq(1, #images.shown(buf))
    H.eq(2, #images.problems(buf))
    H.ok(images.problems(buf)[2]:find('no such file', 1, true))
    H.eq(1, r.count())
    finish(buf)
  end)

  it('scrolling moves the picture, and hides it when its lines leave the window', function()
    local lines = {}
    for i = 1, 200 do
      lines[i] = 'line ' .. i
    end
    lines[10] = '[[file:small.png]]'
    local buf, r = setup(table.concat(lines, '\n') .. '\n')
    images.enable(buf)
    local id = images.shown(buf)[1].id
    H.eq(11, r.drawn[id].row)
    vim.cmd('normal! 4\5')
    images.place(buf)
    H.eq(7, r.drawn[id].row)
    H.eq(id, images.shown(buf)[1].id)
    vim.cmd('normal! 100G')
    images.place(buf)
    H.eq(0, r.count())
    vim.cmd('normal! gg')
    images.place(buf)
    H.eq(1, r.count())
    finish(buf)
  end)

  it('a picture that does not fit above the bottom of the window is not drawn', function()
    local lines = {}
    for i = 1, 200 do
      lines[i] = 'line ' .. i
    end
    local height = vim.api.nvim_win_get_height(0)
    lines[height - 1] = '[[file:small.png]]'
    local buf, r = setup(table.concat(lines, '\n') .. '\n')
    images.enable(buf)
    H.eq(0, r.count())
    finish(buf)
  end)

  it('a picture inside a closed fold is hidden', function()
    local buf, r = setup('* Heading\n[[file:small.png]]\n* Next\n')
    images.enable(buf)
    H.eq(1, r.count())
    vim.wo.foldmethod = 'manual'
    vim.cmd('1,2fold')
    images.place(buf)
    H.eq(0, r.count())
    vim.cmd('normal! zR')
    images.place(buf)
    H.eq(1, r.count())
    finish(buf)
  end)

  it('follows edits: a new link gets its picture, a removed one loses it', function()
    local buf, r = setup('text\n')
    images.enable(buf)
    H.eq(0, r.count())
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { '[[file:small.png]]' })
    images.scan(buf)
    images.place(buf)
    H.eq(1, r.count())
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { 'text again' })
    images.scan(buf)
    images.place(buf)
    H.eq(0, r.count())
    H.eq(0, #images.shown(buf))
    finish(buf)
  end)

  it('leaving the buffer hides its pictures', function()
    local buf, r = setup('[[file:small.png]]\n')
    images.enable(buf)
    H.eq(1, r.count())
    vim.cmd('enew')
    H.eq(0, r.count())
    vim.cmd('buffer ' .. buf)
    images.place(buf)
    H.eq(1, r.count())
    finish(buf)
  end)

  it('the key is mapped; the toggle reports and switches', function()
    local buf, r = setup('[[file:small.png]]\n')
    local found = false
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, 'n')) do
      if (map.desc or '') == 'org toggle inline images' then
        found = true
      end
    end
    H.ok(found)
    require('orgmode.org.structure').toggle_inline_images()
    H.ok(images.is_enabled(buf))
    H.eq(1, r.count())
    require('orgmode.org.structure').toggle_inline_images()
    H.ok(not images.is_enabled(buf))
    H.eq(0, r.count())
    images.backend = nil
  end)
end)
