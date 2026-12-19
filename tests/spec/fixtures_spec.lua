-- The fixtures must load through nvim-orgmode with everything the workflow
-- relies on visible through its API.
local H = require('helpers')
local org = require('orgmode')
org.files:load(true):wait(20000)

local function file(name)
  for _, f in ipairs(org.files:all()) do
    if vim.fn.fnamemodify(f.filename, ':t') == name then return f end
  end
  error('fixture not loaded: ' .. name)
end

local function headline(f, title)
  for _, h in ipairs(f:get_headlines()) do
    if h:get_title() == title then return h end
  end
  error('headline not found: ' .. title)
end

describe('fixtures', function()
  it('loads all four agenda files', function()
    for _, name in ipairs({ 'personal.org', 'gcal.org', 'work.org', 'cantatas.org' }) do
      H.ok(file(name))
    end
  end)

  it('does not treat src block content as a headline', function()
    for _, h in ipairs(file('personal.org'):get_headlines()) do
      H.ok(h:get_title() ~= 'not a headline"')
    end
    H.eq(21, #file('personal.org'):get_headlines())
  end)

  it('recognises every custom TODO keyword', function()
    local seen = {}
    for _, name in ipairs({ 'personal.org', 'work.org' }) do
      for _, h in ipairs(file(name):get_headlines()) do
        local kw = h:get_todo()
        if kw then seen[kw] = true end
      end
    end
    for _, kw in ipairs({ 'NEXT', 'TODO', 'WAITING', 'SOMEDAY', 'WORKING', 'DELEGATED', 'DONE', 'CANCELLED' }) do
      H.ok(seen[kw], 'keyword not recognised: ' .. kw)
    end
  end)

  it('reads the TIMEZONE property', function()
    local f = file('personal.org')
    H.eq('US/Central', headline(f, 'XX1234: MDW=>LGA'):get_property('timezone'))
    H.eq('Europe/Lisbon', headline(f, 'Drinks in Lisbon'):get_property('timezone'))
    H.eq(nil, headline(f, 'Dentist'):get_property('timezone'))
  end)

  it('reads org-gcal properties, including padded values', function()
    local h = headline(file('personal.org'), 'XX1234: MDW=>LGA')
    H.eq('someone@example.com', h:get_property('calendar-id'))
    H.eq('org', h:get_property('org-gcal-managed'))
    H.eq('"3543785121548382"', h:get_property('etag'))
    H.eq('abcdefghijklmnop0123456789/someone@example.com', h:get_property('entry-id'))
    local g = headline(file('gcal.org'), 'Team sync')
    H.eq('zyxwvutsrqponmlk9876543210/someone@example.com', g:get_property('entry-id'))
  end)

  it('reads a scheduled time range', function()
    local d = headline(file('personal.org'), 'XX1234: MDW=>LGA'):get_scheduled_date()
    H.eq('2030-03-05', d:format('%Y-%m-%d'))
    H.eq('08:05', d:format('%H:%M'))
    H.ok(d.timestamp_end, 'range end missing')
    H.eq('10:15', os.date('%H:%M', d.timestamp_end))
  end)

  it('reads tags and the ORDERED property', function()
    H.eq({ 'PHONE' }, headline(file('personal.org'), 'Call parents'):get_own_tags())
    H.eq('t', headline(file('work.org'), 'Ship release'):get_property('ordered'))
  end)
end)
