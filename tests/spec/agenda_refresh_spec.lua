local H = require('helpers')
local org = require('orgmode')
local File = require('orgmode.files.file')
local Date = require('orgmode.objects.date')

local function entries()
  local result = {}
  for _, line in ipairs(org.agenda.views[1]:get_lines()) do
    local item = line.metadata.agenda_item
    if item and item.headline then
      local headline = item.headline
      table.insert(result, { headline:get_title(), (headline:get_priority()) })
    end
  end
  return result
end

describe('priority settings during agenda refresh', function()
  it('reads each scale once per render and sees edits to local and nested settings', function()
    local settings = H.tmp_org('#+PRIORITIES: A E E\n')
    local middle = H.tmp_org('#+SETUPFILE: ' .. settings .. '\n')
    local letters =
      H.tmp_org('#+SETUPFILE: ' .. middle .. '\n* [#D] Letter <2030-03-04 Mon>\n* Plain <2030-03-04 Mon>\n')
    local numbers = H.tmp_org('#+PRIORITIES: 1 5 3\n* [#2] Number <2030-03-05 Tue>\n* Default <2030-03-05 Tue>\n')
    local read = File._read_priority_range
    local reads = {}
    function File:_read_priority_range()
      reads[self.filename] = (reads[self.filename] or 0) + 1
      return read(self)
    end
    local ok, err = pcall(function()
      org.agenda
        :agenda({
          agenda_files = { letters, numbers },
          from = Date.from_string('2030-03-04'),
          span = 'week',
          sorting_strategy = { 'priority-down' },
        })
        :wait(5000)
      H.eq({ [letters] = 1, [numbers] = 1 }, reads)
      local before = entries()
      H.eq('D', before[1][2])
      H.eq('2', before[3][2])
      H.write(settings, '#+PRIORITIES: A C A\n')
      H.write(numbers, (H.read(numbers):gsub('1 5 3', '1 5 1')))
      reads = {}
      org.agenda:redo('mapping'):wait(5000)
      H.eq({ [letters] = 1, [numbers] = 1 }, reads)
      local after = entries()
      H.eq('', after[1][2])
      H.ok(after[1][1]:find('[#D] Letter', 1, true))
      H.ok(after[3][1]:find('Default', 1, true))
      H.eq('2', after[4][2])
    end)
    File._read_priority_range = read
    H.close_agenda()
    if not ok then
      error(err)
    end
  end)

  it('restores the outer settings on nested reads and clears them after an error', function()
    local path = H.tmp_org('#+PRIORITIES: A E C\n')
    local file = org.files:get(H.tmp_org('#+SETUPFILE: ' .. path .. '\n* One\n'))
    local ok, err = pcall(File.with_priority_cache, function()
      H.eq('C', file:get_priority_range().default)
      H.write(path, '#+PRIORITIES: A E D\n')
      File.with_priority_cache(function()
        H.eq('D', file:get_priority_range().default)
      end)
      H.eq('C', file:get_priority_range().default)
      error('aborted render', 0)
    end)
    H.eq(false, ok)
    H.eq('aborted render', err)
    H.eq('D', file:get_priority_range().default)
  end)
end)
