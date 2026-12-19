-- Timestamps shown in a custom format, compared with what Emacs displays.
local H = require('helpers')
local custom = require('orgmode.org.structure.custom_time')
local config = require('orgmode.config')

local doc = table.concat({
  '* Meeting <2031-05-06 Tue 09:30>',
  'SCHEDULED: <2031-05-07 Wed +1w> DEADLINE: <2031-05-09 Fri 17:00-18:30 -2d>',
  'Text [2031-01-02 Thu] and [2031-01-02 Thu 08:05] and <2031-05-06 Tue>--<2031-05-08 Thu>.',
  'CLOCK: [2031-05-06 Tue 09:00]--[2031-05-06 Tue 10:15] =>  1:15',
  'Not a stamp <2031-13-99> or <nope>.',
  'Range in one <2031-05-06 Tue 10:00-11:30> and with a repeater <2031-05-06 Tue 10:00-11:30 ++2d>',
  'Repeaters <2031-05-06 Tue .+1m> <2031-05-06 Tue 08:00 +1w/2w> <2031-05-06 Tue +1y -3d>',
  'Mixed brackets <2031-05-06 Tue] are shown too, as in Emacs',
  '',
}, '\n')

--- What Emacs displays: "line from-to |text|" per timestamp
local function emacs(path, formats)
  local set = formats and ([[(setq org-time-stamp-custom-formats '("%s" . "%s"))]]):format(formats[1], formats[2]) or ''
  local out = H.emacs({ path, '--eval', ([[(progn %s (org-mode) (org-toggle-timestamp-overlays) (font-lock-ensure) (let ((p (point-min))) (while (< p (point-max)) (let ((d (get-text-property p 'display)) (n (next-single-property-change p 'display nil (point-max)))) (when (stringp d) (princ (format "@@%%d %%d-%%d |%%s|\n" (line-number-at-pos p) (- p (save-excursion (goto-char p) (line-beginning-position))) (- n (save-excursion (goto-char p) (line-beginning-position))) d))) (setq p n)))))]]):format(set) })
  local lines = {}
  for l in out:gmatch('@@([^\n]+)') do
    table.insert(lines, l)
  end
  return table.concat(lines, '\n')
end

local function ours(formats)
  local lines = {}
  for lnum, line in ipairs(vim.split(doc, '\n')) do
    for _, span in ipairs(custom.spans(line, formats)) do
      table.insert(lines, ('%d %d-%d |%s|'):format(lnum, span.from, span.to, span.text))
    end
  end
  return table.concat(lines, '\n')
end

describe('custom timestamp display', function()
  it('shows what Emacs shows, at the same columns, with the default formats', function()
    local e = emacs(H.tmp_org(doc))
    H.ok(#e > 100, 'the oracle displayed nothing')
    H.eq(e, ours({ '%m/%d/%y %a', '%m/%d/%y %a %H:%M' }))
  end)

  it('shows what Emacs shows with other formats', function()
    local formats = { '%d.%m.%Y', '%d.%m.%Y %H:%M' }
    H.eq(emacs(H.tmp_org(doc), formats), ours(formats))
  end)

  it('a longer format than the written one', function()
    local formats = { '%A, %d %B %Y', '%A, %d %B %Y at %H:%M' }
    H.eq(emacs(H.tmp_org(doc), formats), ours(formats))
  end)

  it('the default formats come from the configuration', function()
    local before = config.org_time_stamp_custom_formats
    config.org_time_stamp_custom_formats = { '%Y/%m/%d', '%Y/%m/%d %H.%M' }
    local spans = custom.spans('<2031-05-06 Tue> [2031-05-06 Tue 07:05]')
    config.org_time_stamp_custom_formats = before
    H.eq('2031/05/06', spans[1].text)
    H.eq('2031/05/06 07.05', spans[2].text)
  end)

  it('a line without a timestamp has nothing to show', function()
    H.eq(0, #custom.spans('Plain text with 2031-05-06 and <tag>'))
    H.eq(0, #custom.spans(''))
  end)

  local function open()
    vim.cmd('silent! %bwipeout!')
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(doc)))
    return vim.api.nvim_get_current_buf()
  end

  it('is off until switched on, and the file is never changed', function()
    local buf = open()
    H.eq(0, #custom.shown(buf))
    custom.enable(buf)
    H.ok(#custom.shown(buf) >= 10)
    H.eq(doc, table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n') .. '\n')
    H.ok(not vim.bo[buf].modified)
    custom.disable(buf)
    H.eq(0, #custom.shown(buf))
  end)

  it('hides exactly the part it replaces', function()
    local buf = open()
    custom.enable(buf)
    local first = custom.shown(buf)[1]
    H.eq(1, first.line)
    H.eq(11, first.from)
    H.eq(31, first.to)
    H.eq('05/06/31 Tue 09:30', first.text)
    custom.disable(buf)
  end)

  it('follows edits', function()
    local buf = open()
    custom.enable(buf)
    vim.api.nvim_buf_set_lines(buf, 0, 1, false, { '* Meeting <2032-01-15 Thu>' })
    vim.wait(300, function()
      return custom.shown(buf)[1] and custom.shown(buf)[1].text == '01/15/32 Thu'
    end)
    H.eq('01/15/32 Thu', custom.shown(buf)[1].text)
    custom.disable(buf)
    vim.cmd('silent! bwipeout!')
  end)

  it('switching on makes the window hide the written form, and off restores it', function()
    local buf = open()
    vim.wo.conceallevel = 0
    vim.wo.concealcursor = ''
    custom.enable(buf)
    H.ok(vim.wo.conceallevel > 0)
    H.eq('nc', vim.wo.concealcursor)
    custom.disable(buf)
    H.eq(0, vim.wo.conceallevel)
    H.eq('', vim.wo.concealcursor)
  end)

  it('the toggle key is mapped and toggles', function()
    local buf = open()
    local found
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, 'n')) do
      if (map.desc or '') == 'org toggle custom timestamps' then
        found = map
      end
    end
    H.ok(found)
    require('orgmode.org.structure').toggle_custom_time()
    H.ok(custom.is_enabled(buf))
    require('orgmode.org.structure').toggle_custom_time()
    H.ok(not custom.is_enabled(buf))
  end)

  it('org_display_custom_times turns it on for a newly opened buffer', function()
    local before = config.org_display_custom_times
    config.org_display_custom_times = true
    local buf = open()
    local on = custom.is_enabled(buf)
    config.org_display_custom_times = before
    custom.disable(buf)
    H.ok(on)
  end)
end)
