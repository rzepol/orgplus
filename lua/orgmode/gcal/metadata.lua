-- The editable properties are scalar values. Don't echo an unchanged
-- attendee list in PATCH: Google replaces the entire array, including RSVP
-- state, when that field is supplied.
local M = {}

function M.read(event, set)
  set('TRANSPARENCY', type(event.transparency) == 'string' and event.transparency or nil)
  set('COLOR_ID', type(event.colorId) == 'string' and event.colorId or nil)
  if not event.attendeesOmitted then
    local addresses = {}
    for _, attendee in ipairs(type(event.attendees) == 'table' and event.attendees or {}) do
      if type(attendee) == 'table' and type(attendee.email) == 'string' and not attendee.email:find('%s') then
        table.insert(addresses, attendee.email)
      end
    end
    local list = #addresses > 0 and table.concat(addresses, ' ') or nil
    set('ATTENDEES', list)
    set('GCAL_ATTENDEES_HASH', list and vim.fn.sha256(list))
  end
  local reminders = event.reminders
  local text
  if type(reminders) == 'table' then
    if reminders.useDefault then
      text = 'default'
    else
      local values = {}
      for _, reminder in ipairs(type(reminders.overrides) == 'table' and reminders.overrides or {}) do
        if type(reminder) == 'table' and type(reminder.minutes) == 'number' then
          table.insert(values, (reminder.method == 'email' and 'email=' or '') .. reminder.minutes)
        end
      end
      text = #values > 0 and table.concat(values, ' ') or 'none'
    end
  end
  set('REMINDERS', text)
end

function M.write(entry, body)
  local attendees = vim.trim(entry.attendees or '')
  if attendees ~= '' and entry.attendees_hash ~= vim.fn.sha256(attendees) then
    body.attendees = {}
    if attendees:lower() ~= 'none' then
      for address in attendees:gmatch('[^%s,;]+') do
        if not address:match('^[^@%s]+@[^@%s]+%.[^@%s]+$') then
          return nil, ('ATTENDEES: "%s" is not an e-mail address'):format(address)
        end
        table.insert(body.attendees, { email = address })
      end
      if #body.attendees == 0 then
        return nil, 'ATTENDEES: use none to remove guests'
      end
    end
  end
  local text = vim.trim(entry.reminders or ''):lower()
  if text == 'default' then
    body.reminders = { useDefault = true }
  elseif text ~= '' then
    local overrides = {}
    if text ~= 'none' then
      for minutes in text:gmatch('[^%s,;]+') do
        local method = minutes:match('^(%a+)=') or 'popup'
        local number = tonumber((minutes:gsub('^%a+=', '')))
        if
          (method ~= 'email' and method ~= 'popup')
          or not number
          or number < 0
          or number > 40320
          or number % 1 ~= 0
        then
          return nil,
            ('REMINDERS: "%s" is not a number of minutes (0 to 40320), email=minutes, default or none'):format(minutes)
        end
        table.insert(overrides, { method = method, minutes = number })
      end
      if #overrides > 5 then
        return nil, 'REMINDERS: Google takes at most five'
      end
    end
    body.reminders = { useDefault = false, overrides = #overrides > 0 and overrides or nil }
  end
  local color = vim.trim(entry.color or '')
  if color == 'default' then
    body.colorId = vim.NIL
  elseif color ~= '' then
    local number = tonumber(color)
    if not number or number < 1 or number > 11 or number % 1 ~= 0 then
      return nil, ('COLOR_ID: "%s" is not one of Google\'s event colours, 1 to 11'):format(color)
    end
    body.colorId = tostring(number)
  end
  if entry.transparency and entry.transparency ~= '' then
    body.transparency = entry.transparency
  end
  return true
end

return M
