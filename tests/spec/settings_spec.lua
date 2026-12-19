-- The one-call setup: nvim-orgmode options built from a directory, and colours.
local H = require('helpers')
local settings = require('orgmode.config.preset')
local colors = require('orgmode.colors.headlines')

describe('settings.build', function()
  it('agenda files are relative to the directory; the first one takes captures', function()
    local s = settings.build('/data/org/', { agenda_files = { 'personal.org', 'work.org', '/else/x.org' } })
    H.eq({ '/data/org/personal.org', '/data/org/work.org', '/else/x.org' }, s.org_agenda_files)
    H.eq('/data/org/personal.org', s.org_default_notes_file)
    H.eq('/data/org/personal.org', s.org_capture_templates.t.target)
  end)

  it('without a list: every org file, captures to refile.org', function()
    local s = settings.build('/data/org')
    H.eq({ '/data/org/*.org' }, s.org_agenda_files)
    H.eq('/data/org/refile.org', s.org_default_notes_file)
  end)

  it('notes_file overrides the capture target; ~ is expanded', function()
    local s = settings.build('~/org', { preset = 'extended', agenda_files = { 'a.org' }, notes_file = 'inbox.org' })
    H.eq(vim.fn.expand('~') .. '/org/a.org', s.org_agenda_files[1])
    H.eq(vim.fn.expand('~') .. '/org/inbox.org', s.org_capture_templates.F.target)
  end)

  it('the extended preset skips past events and lists holidays', function()
    local s = settings.build('/data/org', { preset = 'extended' })
    H.eq('function', type(s.org_agenda_skip_function))
    H.eq(true, s.org_agenda_include_holidays)
  end)
end)

describe('colors', function()
  local function fg(group)
    return vim.api.nvim_get_hl(0, { name = group }).fg
  end

  it('a colour per headline level, following background, plus user groups', function()
    local saved = {}
    for level = 1, 8 do
      saved[level] = vim.api.nvim_get_hl(0, { name = '@org.headline.level' .. level })
    end
    local background = vim.o.background
    local opts = { headline_colors = true, highlights = { OrgplusSpecTest = { fg = '#123456' } } }

    vim.o.background = 'dark'
    colors.apply(opts)
    H.eq(0x87cefa, fg('@org.headline.level1'))
    H.eq(0xffa07a, fg('@org.headline.level8'))
    H.eq(true, vim.api.nvim_get_hl(0, { name = '@org.headline.level1' }).bold)
    H.eq(0x123456, fg('OrgplusSpecTest'))
    vim.o.background = 'light'
    colors.apply(opts)
    H.eq(0x0000ff, fg('@org.headline.level1'))

    colors.apply({ headline_colors = { { '#010203', '#040506', 1 } } })
    H.eq(0x040506, fg('@org.headline.level1'))

    vim.o.background = background
    for level = 1, 8 do
      vim.api.nvim_set_hl(0, '@org.headline.level' .. level, saved[level])
    end
  end)

  it('headline_colors = false leaves the groups alone', function()
    local before = vim.api.nvim_get_hl(0, { name = '@org.headline.level2' })
    colors.apply({ headline_colors = false })
    H.eq(before, vim.api.nvim_get_hl(0, { name = '@org.headline.level2' }))
  end)
end)
