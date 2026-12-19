-- Exclude first-time parser installation from setup timings.
dofile('tests/prepare_parser.lua')
local function number(text)
  local n = tonumber(text)
  assert(n and n > 0 and n < math.huge and n == math.floor(n), 'Expected a positive integer, got ' .. tostring(text))
  return n
end

local runs = number(vim.env.ORGPLUS_RUNS ~= '' and vim.env.ORGPLUS_RUNS or '3')
local cases = vim.env.ORGPLUS_CASES ~= '' and vim.env.ORGPLUS_CASES or '4x250,40x250,4x2500'
local phases = { 'setup', 'open', 'load', 'zones', 'week', 'redo', 'text', 'tags', 'rezones', 'changed' }

local function report(line)
  io.stdout:write(line, '\n')
  io.stdout:flush()
end

-- One project and nine children. Exactly three entries belong to the week.
local function generate(dir, files, headings)
  local days = { '04 Mon', '05 Tue', '06 Wed', '07 Thu', '08 Fri', '09 Sat', '10 Sun' }
  for i = 1, files do
    local lines = { '#+TITLE: Project notebook ' .. i }
    for j = 1, headings / 10 do
      local id = (i - 1) * (headings / 10) + j
      local date = '2030-03-' .. days[(id - 1) % 7 + 1]
      vim.list_extend(lines, {
        '* Project ' .. id .. ' :work:',
        '** TODO Review ' .. id .. ' :team:',
        'SCHEDULED: <' .. date .. ' 10:00 +1w>',
        'Notes on [[https://example.org][the proposal]].',
        '** Meeting ' .. id,
        ':PROPERTIES:',
        ':TIMEZONE: Europe/Paris',
        ':END:',
        '<' .. date .. ' 16:00-17:00>',
        '** NEXT [#A] Submit ' .. id,
        'DEADLINE: <' .. date .. '>',
        '** TODO Later ' .. id,
        'SCHEDULED: <2030-04-01 Mon>',
        '** DONE Finished ' .. id,
        'CLOSED: [2030-03-01 Fri 10:00]',
        '** Checklist [1/2]',
        '- [X] Draft',
        '- [ ] Send',
        '** WAITING Feedback',
        ':PROPERTIES:',
        ':Effort: 1:30',
        ':END:',
        '** Notes',
        'Summary of the discussion and links to related tasks.',
        '** Reference',
        'A past event <2029-05-01 Tue>.',
      })
    end
    assert(vim.fn.writefile(lines, dir .. '/' .. i .. '.org') == 0)
  end
end

local function worker(dir, files, headings, profile)
  local home = vim.fn.tempname()
  assert(vim.fn.mkdir(home) == 1)
  local res = vim
    .system({
      vim.v.progpath,
      '--headless',
      '-n',
      '-i',
      'NONE',
      '-u',
      'NONE',
      '-c',
      'luafile tests/benchmark/worker.lua',
      -- The worker quits on success. Fail promptly if it couldn't even load.
      '-c',
      'cquit 1',
    }, {
      text = true,
      env = {
        HOME = home,
        ORGPLUS_DOCS = dir,
        ORGPLUS_FILES = tostring(files),
        ORGPLUS_HEADINGS = tostring(headings),
        ORGPLUS_PROFILE = profile and '1' or '0',
        XDG_CONFIG_HOME = home .. '/config',
        XDG_DATA_HOME = home .. '/data',
        XDG_STATE_HOME = home .. '/state',
        XDG_CACHE_HOME = home .. '/cache',
      },
    })
    :wait(180000)
  vim.fn.delete(home, 'rf')
  assert(res.code == 0, ('Worker exited with code %d\n%s\n%s'):format(res.code, res.stderr, res.stdout))
  return vim.json.decode(res.stdout)
end

local function median(values)
  table.sort(values)
  return (values[math.floor((#values + 1) / 2)] + values[math.ceil((#values + 1) / 2)]) / 2
end

local version = vim.version()
report(
  ('Neovim %d.%d.%d, %s, medians in ms, runs=%d'):format(version.major, version.minor, version.patch, vim.env.TZ, runs)
)
local header = ('%14s %8s'):format('files×headings', 'entries')
for _, phase in ipairs(phases) do
  header = header .. (' %8s'):format(phase)
end
report(header .. '  RSS MiB')
for _, case in ipairs(vim.split(cases, ',', { plain = true })) do
  local files, headings = case:match('^(%d+)x(%d+)$')
  assert(files, 'Use files x headings, e.g. CASES=4x250,40x250')
  files, headings = number(files), number(headings)
  assert(headings % 10 == 0, 'Headings per file must be a multiple of 10')
  local dir = vim.fn.tempname()
  assert(vim.fn.mkdir(dir) == 1)
  generate(dir, files, headings)
  local results = {}
  for i = 1, runs do
    results[i] = worker(dir, files, headings, false)
  end
  local row = ('%14s %8d'):format(case, results[1].entries)
  for _, phase in ipairs(phases) do
    local values = {}
    for _, result in ipairs(results) do
      table.insert(values, result[phase])
    end
    row = row .. (' %8.2f'):format(median(values))
  end
  local sizes = vim.tbl_map(function(r)
    return r.rss
  end, results)
  report(row .. (' %8.1f'):format(median(sizes)))
  if vim.env.ORGPLUS_PROFILE == '1' then
    local samples = worker(dir, files, headings, true).samples
    for _, phase in ipairs(phases) do
      local counts = samples[phase] or {}
      local total = 0
      for _, n in pairs(counts) do
        total = total + n
      end
      local names = vim.tbl_keys(counts)
      table.sort(names, function(a, b)
        return counts[a] > counts[b]
      end)
      if total > 0 then
        local top = {}
        for _, name in ipairs(vim.list_slice(names, 1, 4)) do
          table.insert(top, ('%.0f%% %s'):format(100 * counts[name] / total, name))
        end
        report(('  %s (%d samples)  %s'):format(phase, total, table.concat(top, ', ')))
      end
    end
  end
  vim.fn.delete(dir, 'rf')
end
