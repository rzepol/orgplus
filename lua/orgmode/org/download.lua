-- Shared by explicit previews, opt-in remote images and URL attachments.
local Promise = require('orgmode.utils.promise')
local M = {}

function M.get(url, limit)
  if not url:match('^https?://[^/]+') or url:find('[%s%c]') then
    return Promise.reject('Expected an HTTP or HTTPS URL')
  end
  if vim.fn.executable('curl') ~= 1 then
    return Promise.reject('curl is required')
  end
  limit = limit or 8 * 1024 * 1024
  return Promise.new(function(resolve, reject)
    vim.system(
      {
        'curl',
        '-q',
        '--globoff',
        '--fail',
        '--silent',
        '--show-error',
        '--location',
        '--proto',
        '=http,https',
        '--proto-redir',
        '=http,https',
        '--max-time',
        '20',
        '--max-filesize',
        tostring(limit),
        '--',
        url,
      },
      { text = false },
      vim.schedule_wrap(function(result)
        if result.code ~= 0 then
          return reject(vim.trim(result.stderr or 'Download failed'))
        end
        if not result.stdout or #result.stdout > limit then
          return reject('Download exceeds size limit')
        end
        resolve(result.stdout)
      end)
    )
  end)
end

return M
