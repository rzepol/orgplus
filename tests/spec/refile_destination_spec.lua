local H = require('helpers')
local Destination = require('orgmode.capture.destination')
local File = require('orgmode.files.file')

local function file(name, lines)
  return File:new({ filename = '/notes/' .. name, lines = lines or {} })
end

describe('refile destinations', function()
  it('offers only agenda files, relative to their common directory', function()
    local a = file('one/tasks.org')
    local b = file('two/tasks.org')
    local archive = file('past.org_archive')
    local choices = Destination.choices({ a, archive, b })
    H.eq({ 'one/tasks.org/', 'two/tasks.org/' }, vim.fn.sort(Destination.complete('', choices)))
    H.ok(Destination.resolve('one/tasks.org', choices).file == a)
    H.ok(Destination.resolve('two/tasks.org/', choices).file == b)
  end)

  it('handles an empty agenda or an agenda containing only archives', function()
    H.eq({}, Destination.choices({}))
    H.eq({}, Destination.choices({ file('tasks.org_archive') }))
  end)

  it('accepts the same literal title it completes even when it contains a file path', function()
    local tasks = file('tasks.org', { '* TODO Read draft.org/notes [1]', '* DONE Done', '* Old :ARCHIVE:' })
    local choices = Destination.choices({ tasks })
    local options = Destination.complete('tasks.org/Read draft.org/', choices)
    H.eq({ 'tasks.org/Read draft.org/notes [1]' }, options)
    H.eq(options, Destination.complete('tasks.org/', choices))
    local target = assert(Destination.resolve(options[1]:lower(), choices))
    H.eq('Read draft.org/notes [1]', target.headline:get_title())
  end)

  it('rejects missing files and headings instead of filing at the top level', function()
    local choices = Destination.choices({ file('tasks.org', { '* One' }) })
    for _, answer in ipairs({ '', 'missing', 'missing.org/', 'tasks.org/two' }) do
      local target, err = Destination.resolve(answer, choices)
      H.eq(nil, target)
      H.ok(err:find('cancelled', 1, true))
    end
  end)
end)
