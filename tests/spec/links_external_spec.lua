-- Links to mail, DOIs, shell commands, help, man pages.
local H = require('helpers')
local external = require('orgmode.org.links.types.external')

describe('links: mail, doi, shell, help', function()
  local opened, asked, answer
  local saved_open, saved_confirm = external._open, external._confirm
  local function with(fn)
    opened, asked, answer = {}, {}, true
    external._open = function(target)
      table.insert(opened, target)
    end
    external._confirm = function(command)
      table.insert(asked, command)
      return answer
    end
    local ok, err = pcall(fn)
    external._open, external._confirm = saved_open, saved_confirm
    if not ok then
      error(err, 0)
    end
  end

  it('mail and doi links go to the system', function()
    with(function()
      H.eq(true, external.source:follow('mailto:someone@example.com'))
      H.eq(true, external.source:follow('doi:10.1000/182'))
      H.eq(true, external.source:follow('news:comp.editors'))
      H.eq({ 'mailto:someone@example.com', 'https://doi.org/10.1000/182', 'news:comp.editors' }, opened)
    end)
  end)

  it('a shell link asks first, and does nothing when refused', function()
    with(function()
      local marker = vim.fn.tempname()
      answer = false
      H.eq(true, external.source:follow('shell:touch ' .. marker))
      H.eq({ 'touch ' .. marker }, asked)
      H.eq(nil, vim.uv.fs_stat(marker))
      answer = true
      H.eq(true, external.source:follow('shell:touch ' .. marker))
      H.ok(vim.uv.fs_stat(marker))
      H.eq('a b', external.shell('echo a b'))
    end)
  end)

  it('a help link opens the help', function()
    with(function()
      H.eq(true, external.source:follow('help:quickfix'))
      H.eq('help', vim.bo.filetype)
      vim.cmd('helpclose')
      H.eq(true, external.source:follow('help:there-is-no-such-help-tag-xyz'))
    end)
  end)

  it('an elisp link is refused, other links are left to other types', function()
    with(function()
      H.eq(true, external.source:follow('elisp:(message "x")'))
      H.eq(false, external.source:follow('https://example.com'))
      H.eq(false, external.source:follow('file:x.org'))
      H.eq(false, external.source:follow('Some heading'))
      H.eq({}, opened)
    end)
  end)

  it('is reached from a link in a buffer', function()
    with(function()
      local path = H.tmp_org('See [[doi:10.1000/182][the paper]].\n')
      vim.cmd('silent edit ' .. vim.fn.fnameescape(path))
      vim.bo.filetype = 'org'
      vim.api.nvim_win_set_cursor(0, { 1, 8 })
      require('orgmode').org_mappings:open_at_point()
      vim.wait(200, function() return #opened > 0 end, 10)
      H.eq({ 'https://doi.org/10.1000/182' }, opened)
      vim.cmd('silent! bwipeout!')
    end)
  end)
end)
