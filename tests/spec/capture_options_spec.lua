-- Capture template options: time_prompt and kill_buffer.
local H = require('helpers')
local Template = require('orgmode.capture.template')
local Date = require('orgmode.objects.date')

local function capture(doc, opts)
  local path = H.tmp_org(doc)
  local org = require('orgmode')
  vim.cmd('silent! %bwipeout!')
  vim.cmd('enew')
  opts.target = path
  opts.properties = vim.tbl_extend('force', { immediate_finish = true }, opts.properties or {})
  org.capture:open_template(Template:new(opts))
  vim.wait(3000, function()
    return H.read(path):find('Marker', 1, true) ~= nil
  end, 20)
  vim.wait(100)
  return path
end

local function loaded(path)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.api.nvim_buf_get_name(buf) == path then
      return true
    end
  end
  return false
end

describe('capture options: time_prompt', function()
  local function with_date(date, run)
    local ask = Template._ask_time
    local asked = 0
    Template._ask_time = function()
      asked = asked + 1
      return date
    end
    local ok, err = pcall(run)
    Template._ask_time = ask
    vim.cmd('silent! %bwipeout!')
    if not ok then
      error(err, 0)
    end
    return asked
  end

  it('the date asked for is used by %t, %T, %u and %U; it is asked once', function()
    local date = Date.from_string('2031-05-06 Tue 14:30')
    local asked = with_date(date, function()
      local path = capture('* Inbox\n', {
        template = '* Marker %t %u\n%T %U',
        properties = { time_prompt = true },
      })
      local text = H.read(path)
      H.ok(text:find('* Marker <2031-05-06 Tue> [2031-05-06 Tue]', 1, true), text)
      H.ok(text:find('<2031-05-06 Tue 14:30> [2031-05-06 Tue 14:30]', 1, true), text)
    end)
    H.eq(1, asked)
  end)

  it('a date tree is filed under that day', function()
    with_date(Date.from_string('2031-05-06 Tue'), function()
      local path = capture('', { template = '* Marker', datetree = true, properties = { time_prompt = true } })
      local text = H.read(path)
      H.ok(text:find('* 2031\n** 2031-05 May\n*** 2031-05-06 Tuesday\n**** Marker', 1, true), text)
    end)
  end)

  it('without the option nothing is asked and today is written', function()
    local asked = with_date(Date.from_string('2031-05-06 Tue'), function()
      local path = capture('* Inbox\n', { template = '* Marker %t' })
      H.ok(H.read(path):find('* Marker <' .. os.date('%Y-%m-%d'), 1, true), H.read(path))
    end)
    H.eq(0, asked)
  end)

  it('cancelling the question files nothing', function()
    local path = H.tmp_org('* Inbox\n')
    with_date(nil, function()
      local org = require('orgmode')
      vim.cmd('enew')
      org.capture:open_template(Template:new({
        template = '* Marker',
        target = path,
        properties = { immediate_finish = true, time_prompt = true },
      }))
      vim.wait(300)
    end)
    H.eq('* Inbox\n', H.read(path))
  end)
end)

describe('capture options: kill_buffer', function()
  it('closes the buffer of a target the capture opened', function()
    local path = capture('* Inbox\n', { template = '* Marker', properties = { kill_buffer = true } })
    local is_loaded = loaded(path)
    vim.cmd('silent! %bwipeout!')
    H.eq(false, is_loaded)
    H.ok(H.read(path):find('* Marker', 1, true))
  end)

  it('a target that was open before stays open', function()
    local path = H.tmp_org('* Inbox\n')
    vim.cmd('silent! %bwipeout!')
    vim.cmd('edit ' .. vim.fn.fnameescape(path))
    vim.cmd('enew')
    require('orgmode').capture:open_template(Template:new({
      template = '* Marker',
      target = path,
      properties = { immediate_finish = true, kill_buffer = true },
    }))
    vim.wait(3000, function()
      return H.read(path):find('Marker', 1, true) ~= nil
    end, 20)
    vim.wait(100)
    local is_loaded = loaded(path)
    vim.cmd('silent! %bwipeout!')
    H.eq(true, is_loaded)
  end)

  it('with jump_to_captured the buffer is the one jumped to', function()
    local path = capture('* Inbox\n', { template = '* Marker', properties = { kill_buffer = true, jump_to_captured = true } })
    local name = vim.api.nvim_buf_get_name(0)
    vim.cmd('silent! %bwipeout!')
    H.eq(path, name)
  end)
end)
