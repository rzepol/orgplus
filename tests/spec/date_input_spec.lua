-- Dates typed at the date prompt, compared with Emacs's org-read-date for
-- the present moment.
local H = require('helpers')
local Input = require('orgmode.objects.date_input')

local function now()
  local t = os.date('*t')
  return { year = t.year, month = t.month, day = t.day, hour = t.hour, min = t.min }
end

describe('typed dates (vs Emacs)', function()
  local inputs = {
    '', '.', '+3d', '+3', '-2d', '+1w', '+2m', '+1y', '++3d', '-1y', '+10', '+0', '-1', '+12m', '-3w',
    'mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun', 'friday', 'Fri', 'Monday', 'wednesday',
    '+2fri', '-wed', '+2tue', '+1mon', '-2sat', '+sun',
    '1', '9', '17', '28', '31',
    'jan 15', 'feb 15', 'mar 1', 'jun 30', 'sep 15', 'oct 31', 'dec 25', 'dec 1', 'sep 15 9', '15 sep', 'may 5',
    '5 may 2031', 'jan', 'aug', 'December 24', 'march 3',
    '2/5', '12/25', '2/5/3', '2/5/2031', '1/1', '12/31',
    '2030-3-5', '2030-03-05', '30-3-5', '3-5', '12-25', '1-1',
    'w4', 'w52', '2031 w4 fri', '2031-w04-5', '2031-w01-1', '2032 w10 sun',
    '12:45', '8:05', '0:30', '3pm', '3:30pm', '12am', '12pm', '11am', '23:59',
    'fri 3pm', 'fri 15:00', '+3d 10:00', '+1d 3pm', '9:00 tue', 'dec 25 8am', '17 14:30', '2/5 9:15',
    '11:00-13:00', '11am-1pm', '11am+2:30', 'fri 9:00-10:30', '9:30am-1pm', '14:00+1', '+2d 8:00-9:15',
    '2030-03-05 Tue 14:00', '<2030-03-05 Tue>', '[2030-03-05 Tue 09:00]', '2031-11-30 16:20',
  }
  local emacs
  local function emacs_results()
    if not emacs then
      local quoted = vim.tbl_map(function(input)
        return ('"%s"'):format(input)
      end, inputs)
      local out = H.emacs({ '--eval', ('(oracle-read-dates (list %s))'):format(table.concat(quoted, ' ')) })
      emacs = {}
      for line in out:gmatch('[^\n]+') do
        local input, result, finish = line:match('^(.-)\t(.-)\t(.*)$')
        if input then
          emacs[input] = { result, (finish:gsub('^(%d):', '0%1:')) }
        end
      end
    end
    return emacs
  end
  local moment = now()
  for _, input in ipairs(inputs) do
    it(input == '' and '(nothing typed)' or input, function()
      local expected = emacs_results()[input]
      H.ok(expected, 'Emacs gave no line for ' .. input)
      local result = Input.parse(input, moment)
      H.ok(result, 'not read')
      H.eq(expected, { Input.to_string(result) })
    end)
  end
end)

describe('typed dates: a fixed moment', function()
  local friday = { year = 2026, month = 12, day = 11, hour = 13, min = 14 }
  local function read(text, default)
    local result = Input.parse(text, friday, default)
    if not result then
      return nil
    end
    local date, finish = Input.to_string(result)
    return finish ~= '' and (date .. '-' .. finish) or date
  end

  it('a weekday is the next such day; today\'s weekday is a week from now', function()
    H.eq('2026-12-12', read('sat'))
    H.eq('2026-12-18', read('fri'))
    H.eq('2026-12-17', read('thu'))
  end)

  it("today's weekday after a time is today; at the start it is a week from now (as in Emacs)", function()
    H.eq('2026-12-11 09:00', read('9:00 fri'))
    H.eq('2026-12-11 15:00', read('3pm fri'))
    H.eq('2026-12-11 23:00', read('23:00 Friday'))
    H.eq('2026-12-11 09:00-10:00', read('9:00-10:00 fri'))
    H.eq('2026-12-11 09:00', read('9:00 +fri'))
    H.eq('2026-12-18', read('+fri'))
    H.eq('2026-12-18 15:00', read('fri 3pm'))
    H.eq('2026-12-18 09:00-10:30', read('fri 9:00-10:30'))
    H.eq('2026-12-12 09:00', read('9:00 sat'))
  end)

  it('a day that has passed is next month, over the end of the year', function()
    H.eq('2027-01-05', read('5'))
    H.eq('2026-12-11', read('11'))
    H.eq('2026-12-30', read('30'))
  end)

  it('a month and day that have passed are next year', function()
    H.eq('2027-12-10', read('dec 10'))
    H.eq('2026-12-11', read('dec 11'))
    H.eq('2027-03-01', read('3/1'))
  end)

  it('months overflow as the calendar does', function()
    local end_of_january = { year = 2027, month = 1, day = 31, hour = 9, min = 0 }
    H.eq('2027-03-03', Input.to_string(Input.parse('+1m', end_of_january)))
    H.eq('2028-02-29', Input.to_string(Input.parse('+1y', { year = 2027, month = 2, day = 29, hour = 0, min = 0 })))
  end)

  it('++ counts from the date the prompt offers, + from today', function()
    local offered = { year = 2030, month = 3, day = 5 }
    H.eq('2030-03-08', read('++3d', offered))
    H.eq('2026-12-14', read('+3d', offered))
    H.eq('2030-03-12', read('++1tue', offered))
    H.eq('2030-03-05', read('', offered))
    H.eq('2026-12-11', read('.', offered))
  end)

  it('hours give a time, and cross midnight', function()
    H.eq('2026-12-11 15:14', read('+2h'))
    H.eq('2026-12-12 01:14', read('+12h'))
    H.eq('2026-12-10 23:14', read('-14h'))
  end)

  it('24:00 is the start of the next day', function()
    H.eq('2026-12-12 00:00', read('24:00'))
  end)

  it('words Emacs does not know: tomorrow, today, now, sept', function()
    H.eq('2026-12-12', read('tomorrow'))
    H.eq('2026-12-11', read('today'))
    H.eq('2026-12-11', read('now'))
    H.eq('2027-09-15', read('sept 15'))
  end)

  it('a time alone is today, even when it has passed', function()
    H.eq('2026-12-11 08:00', read('8am'))
    H.eq('2026-12-11 12:00-13:30', read('12:00+1:30'))
  end)

  it('ISO weeks at the turn of the year', function()
    H.eq('2026-12-28', read('2026 w53'))
    H.eq('2027-01-04', read('2027 w1'))
    H.eq('2024-12-30', read('2025 w1'))
    H.eq('2026-01-04', read('2026 w1 sun'))
  end)

  it('what is not a date gives nothing', function()
    H.eq(nil, read('garbage'))
    H.eq(nil, read('13/45'))
    H.eq(nil, read('febtober 3'))
    H.eq(nil, read('25:00'))
  end)

  it('case and brackets do not matter', function()
    H.eq('2026-12-25 15:00', read('DEC 25 3PM'))
    H.eq('2030-03-05', read('<2030-03-05 Tue>'))
  end)
end)

describe('typed dates in the calendar window', function()
  local Calendar = require('orgmode.objects.calendar')
  local Date = require('orgmode.objects.date')
  local friday = { year = 2026, month = 12, day = 11, hour = 13, min = 14 }

  local function typed(text, current)
    local date = Calendar.typed_date(text, Date.from_string(current), friday)
    return date and date:to_string() or nil
  end

  it('a date keeps the time the entry had', function()
    H.eq('2026-12-14 Mon 09:00', typed('+3d', '2030-03-05 Tue 09:00'))
    H.eq('2026-12-14 Mon', typed('+3d', '2030-03-05 Tue'))
    H.eq('2026-12-18 Fri', typed('fri', '2030-03-05 Tue'))
  end)

  it('a typed time is taken, with its end', function()
    H.eq('2026-12-12 Sat 15:00', typed('sat 3pm', '2030-03-05 Tue'))
    H.eq('2026-12-12 Sat 09:00-10:30', typed('sat 9:00-10:30', '2030-03-05 Tue 14:00'))
    H.eq('2026-12-11 Fri 16:45', typed('16:45', '2030-03-05 Tue'))
  end)

  it('++ counts from the date shown', function()
    H.eq('2030-03-12 Tue', typed('++1w', '2030-03-05 Tue'))
  end)

  it('a timestamp in full, with a repeater', function()
    H.eq('2031-01-02 Thu 08:00 +1w', typed('2031-01-02 Thu 08:00 +1w', '2030-03-05 Tue'))
  end)

  it('the repeater of the entry is kept when only the date is typed', function()
    H.eq('2026-12-25 Fri +1y', typed('dec 25', '2030-03-05 Tue +1y'))
  end)

  it('what is not a date gives nothing', function()
    H.eq(nil, typed('whenever', '2030-03-05 Tue'))
  end)

  it('the prompt is empty, names the date shown, and moves the calendar', function()
    local InputUi = require('orgmode.ui.input')
    local Promise = require('orgmode.utils.promise')
    local saved, seen = InputUi.open, nil
    InputUi.open = function(prompt, default)
      seen = { prompt, default }
      return Promise.resolve('2031-07-04')
    end
    local calendar = Calendar.new({ date = Date.from_string('2030-03-05 Tue') })
    local chosen
    calendar:open():next(function(date)
      chosen = date
    end)
    vim.wait(200)
    calendar:read_date()
    vim.wait(200)
    InputUi.open = saved
    H.eq('', seen[2])
    H.ok(seen[1]:find('[2030-03-05 Tue]', 1, true), seen[1])
    local title = table.concat(vim.api.nvim_buf_get_lines(0, 0, 1, false))
    H.ok(title:find('July 2031', 1, true), title)
    calendar:select()
    vim.wait(200)
    H.eq('2031-07-04 Fri', chosen and chosen:to_string())
  end)
end)
