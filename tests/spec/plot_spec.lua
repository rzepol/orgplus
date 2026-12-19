-- Org Plot: the gnuplot script and data file for a table, compared with
-- what Emacs builds. When installed, gnuplot also renders the SVG fixtures below.
local H = require('helpers')
local plot = require('orgmode.org.structure.plot')

--- Script and data as Emacs builds them, the data file named DATA.
local function emacs(path)
  local out = H.emacs({ path, '--eval', [[(progn (provide 'gnuplot) (defun gnuplot-mode ()) (defun gnuplot-send-buffer-to-gnuplot () (princ "@@SCRIPT@@\n") (princ (buffer-string)) (let ((s (buffer-string))) (when (string-match "'\\([^']*org-plot[^']*\\)'" s) (princ "\n@@DATA@@\n") (princ (with-temp-buffer (insert-file-contents (match-string 1 s)) (buffer-string))) (princ "\n@@END@@")))) (require 'org-plot) (goto-char (point-min)) (org-plot/gnuplot))]] })
  local script = out:match('@@SCRIPT@@\n(.-)\n@@DATA@@') or out:match('@@SCRIPT@@\n(.*)$') or ''
  local data = out:match('@@DATA@@\n(.-)\n@@END@@') or ''
  script = script:gsub("'[^']*org%-plot[^']*'", "'DATA'")
  return script, data
end

local function ours(text)
  local lines = vim.split(text, '\n')
  local table_lines, option_lines = plot.find(lines, 1)
  local params, rows, columns = plot.prepare(table_lines, option_lines)
  return plot.script(params, 'DATA', columns), table.concat(plot.data(rows, params), '\n')
end

local cases = {
  { 'histogram with a text column and labels', [[
#+PLOT: title:"Citas" ind:1 deps:(3) type:2d with:histograms set:"yrange [0:]"
| Sede      | Max cites | H-index |
|-----------+-----------+---------|
| Chile     |    257.72 |   21.39 |
| Leeds     |    165.77 |   19.68 |
| Sao Paolo |     71.00 |   11.50 |
]] },
  { 'two dependent columns, several set lines', [[
#+PLOT: title:"Run" ind:1 deps:(2 3) with:linespoints set:"xlabel 'day'" set:"key left"
| 1 | 10 | 5 |
| 2 | 12 | 7 |
| 3 |  9 | 8 |
]] },
  { 'no options at all', [[
| 1 | 3 |
| 2 | 5 |
]] },
  { 'timestamps without an independent column', [[
| <2031-05-06 Tue> | 3 |
| <2031-05-07 Wed> | 5 |
]] },
  { 'timestamps as the independent column', [[
#+PLOT: ind:1 with:points
| <2031-05-06 Tue 09:30> | 3 |
| <2031-05-07 Wed 10:00> | 5 |
]] },
  { 'a text independent column', [[
#+PLOT: ind:1
| a | 3 | 1 |
| b | 5 | 2 |
]] },
  { '3d with a map', [[
#+PLOT: type:3d with:pm3d map:t
| 1 | 2 |
| 3 | 4 |
]] },
  { 'options on two lines, the nearer first', [[
#+PLOT: title:"Far" ind:1
#+PLOT: title:"Near" with:boxes
| 1 | 2 |
| 2 | 4 |
]] },
  { 'extra lines and quotes in a field', [[
#+PLOT: ind:1 line:"set grid" line:"set border 3"
| x        | y |
|----------+---|
| say "hi" | 1 |
| plain    | 2 |
]] },
  { 'header labels with deps', [[
#+PLOT: ind:1 deps:(2)
| day | apples | pears |
|-----+--------+-------|
|   1 |      3 |     4 |
|   2 |      5 |     6 |
]] },
  { 'the cursor above the table: other keyword lines are passed over', [[
#+NAME: results
#+PLOT: ind:1 with:impulses
| 1 | 2 |
| 2 | 3 |
]] },
}

describe('org plot (compared with Emacs)', function()
  for _, case in ipairs(cases) do
    it(case[1], function()
      local text = case[2]
      local e_script, e_data = emacs(H.tmp_org(text))
      H.ok(e_script:find('plot', 1, true), 'the oracle wrote no script')
      local script, data = ours(text)
      H.eq(e_script, script)
      H.eq(e_data, data)
    end)
  end
end)

describe('org plot', function()
  it('an output file sets the terminal from its ending', function()
    local script = ours('#+PLOT: file:"/tmp/out.png"\n| 1 | 2 |\n')
    H.ok(script:find('set term png \nset output \'/tmp/out.png\'', 1, true), script)
  end)

  it('reads options: strings, lists, words and numbers', function()
    local p = plot.add_options({}, 'title:"A b" ind:2 deps:(3 4) with:lines set:"a" set:"b" type:3d')
    H.eq('A b', p.title)
    H.eq(2, p.ind)
    H.eq(3, p.deps[1])
    H.eq(4, p.deps[2])
    H.eq('lines', p.with)
    H.eq('b', p.set[1])
    H.eq('a', p.set[2])
    H.eq('3d', p.plot_type)
  end)

  it('transposes on request', function()
    local lines = vim.split('#+PLOT: trans:y\n| 1 | 2 | 3 |\n| 4 | 5 | 6 |', '\n')
    local t, o = plot.find(lines, 1)
    local _, rows, columns = plot.prepare(t, o)
    H.eq(2, columns)
    H.eq(3, #rows)
    H.eq('4', rows[1][2])
  end)

  it('a radar plot with too few axes is refused', function()
    local ok, err = pcall(ours, '#+PLOT: type:radar\n| 1 | 2 |\n')
    H.ok(not ok)
    H.ok(tostring(err):find('radar', 1, true))
  end)

  it('finds the table below the cursor, and none past the end', function()
    local lines = { 'text', '', '| 1 |', '| 2 |', 'after' }
    local t = plot.find(lines, 1)
    H.eq(2, #t)
    H.eq(nil, (plot.find(lines, 5)))
  end)

  it('runs gnuplot on a script file, with the user script appended', function()
    local own = vim.fn.tempname()
    vim.fn.writefile({ "plot '$datafile' using 1:2" }, own)
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org(('#+PLOT: script:"%s" title:"T"\n| 1 | 2 |\n'):format(own))))
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    local run, ran = plot._run, nil
    plot._forced = true
    plot._run = function(script_file, done)
      ran = script_file
      done({ code = 0 })
    end
    local started = plot.plot()
    plot._run, plot._forced = run, nil
    H.ok(started)
    local script = table.concat(vim.fn.readfile(ran), '\n')
    H.ok(script:find("set title 'T'", 1, true), script)
    H.ok(script:find("plot '" .. plot.last.data_file .. "' using 1:2", 1, true), script)
    H.eq('1\t2', vim.fn.readfile(plot.last.data_file)[1])
  end)

  it('without a table nothing is run; the key is mapped', function()
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org('just text\n')))
    H.eq(false, plot.plot())
    local found = false
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, 'n')) do
      if (map.desc or '') == 'org table plot' then
        found = true
      end
    end
    H.ok(found)
  end)
end)

local matrix = [[
| Axis | Alpha | Beta | C |
|------+-------+------+---|
| North | 10 | 5 | 3 |
| East | 2 | 9 | 7 |
| South | 7 | 3 | 5 |
| West | 8 | 6 | 2 |
]]

describe('grid and radar charts', function()
  it('writes the same grid scans as Emacs and selects the axis labels', function()
    local text = '#+PLOT: type:grid ind:1 deps:(2 4) map:t\n' .. matrix
    local script, data = ours(text)
    local expected, scans = emacs(H.tmp_org(text))
    H.eq(scans, data .. '\n')
    H.eq(expected:gsub('set datafile separator "[^"]+"', 'set datafile separator whitespace'):gsub('"', "'"), script)
    H.ok(script:find('set pm3d map', 1, true))
  end)

  it('normalizes radar spokes and closes each series', function()
    local script, data = ours('#+PLOT: type:radar deps:(2 4) min:0 max:10 ticks:0\n' .. matrix)
    local lines = vim.split(data, '\n')
    H.eq(5, #lines)
    H.eq(lines[1], lines[5])
    H.eq('0\t1\t0\t0.3', lines[1])
    H.ok(script:find("title 'Alpha'", 1, true) and script:find("title 'C'", 1, true))
    H.ok(not script:find('Beta'))
    H.ok(script:find("set label 'North'", 1, true))
  end)

  it('rejects invalid radar charts', function()
    for _, options in ipairs({ 'ticks:-1', 'ticks:101', 'min:3 max:2', 'ind:7', 'deps:(7)' }) do
      H.eq(false, (pcall(ours, '#+PLOT: type:radar ' .. options .. '\n' .. matrix)))
    end
    H.eq(false, (pcall(ours, '#+PLOT: type:radar\n' .. matrix:gsub('10', 'oops'))))
  end)
end)

if vim.fn.executable('gnuplot') == 0 then
  pending('gnuplot SVG output', 'needs gnuplot')
else
  describe('gnuplot SVG output', function()
    for _, kind in ipairs({ '2d', '3d', 'grid', 'radar' }) do
      it('renders ' .. kind .. ' data with the real executable', function()
        local base = vim.fn.tempname()
        local file = base .. '.svg'
        local body = kind == '3d' and '| 1 | 2 | 3 |\n| 4 | 5 | 6 |\n| 6 | 3 | 1 |\n' or matrix
        local lines = vim.split(('#+PLOT: type:%s file:"%s" ind:1 title:"Chart"\n'):format(kind, file) .. body, '\n')
        local params, rows, cols = plot.prepare(plot.find(lines, 1))
        local script = plot.script(params, base .. '.dat', cols)
        vim.fn.writefile(plot.data(rows, params), base .. '.dat')
        vim.fn.writefile(vim.split(script, '\n'), base .. '.gp')
        local result = vim.system({ 'gnuplot', base .. '.gp' }):wait(10000)
        H.eq(0, result.code, result.stderr .. '\n' .. script)
        local svg = H.read(file)
        H.ok(svg:find('<svg') and svg:find('Chart') and svg:find('</svg>'), result.stderr)
        if kind == 'radar' then
          H.ok(svg:find('North') and svg:find('Beta'))
        end
        if kind == 'grid' then
          H.ok(svg:find('polygon') and svg:find('West'))
        end
      end)
    end
  end)
end

describe('plot labels', function()
  it('quotes apostrophes in titles and dependent headers', function()
    local script = ours([[#+PLOT: title:"Alice's score" ind:1
| year | team's average |
|------+----------------|
| 2026 | 3 |
]])
    H.ok(script:find("set title 'Alice''s score'", 1, true))
    H.ok(script:find("title 'team''s average'", 1, true))
  end)
end)
