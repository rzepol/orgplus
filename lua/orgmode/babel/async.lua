-- A background command is one coroutine. Yield only at process boundaries:
-- references, :post, compilers and sessions all use the ordinary evaluator.
local M = {}
local jobs = {}

local function current()
  return jobs[coroutine.running()]
end

function M.check()
  local job = current()
  if job and job.cancelled then
    error('Babel evaluation cancelled', 0)
  end
end

function M.start(buf, run, finish)
  local thread = coroutine.create(run)
  local job = { buf = buf }
  jobs[thread] = job
  local function resume(...)
    local ok, result = coroutine.resume(thread, ...)
    if not ok or coroutine.status(thread) == 'dead' then
      jobs[thread] = nil
      if vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_del_autocmd(job.autocmd)
      end
      finish(ok, result)
    end
  end
  job.resume = resume
  job.autocmd = vim.api.nvim_create_autocmd('BufUnload', {
    buffer = buf,
    callback = function()
      M.cancel(buf)
    end,
  })
  resume()
end

function M.cancel(buf)
  local count = 0
  for _, job in pairs(jobs) do
    if job.buf == buf and not job.cancelled then
      job.cancelled = true
      if job.stop then
        job.stop()
      end
      count = count + 1
    end
  end
  return count
end

-- Detached process groups need explicit shutdown when Neovim exits.
vim.api.nvim_create_autocmd('VimLeavePre', {
  callback = function()
    for _, job in pairs(jobs) do
      M.cancel(job.buf)
    end
  end,
})

function M.running(buf)
  for _, job in pairs(jobs) do
    if job.buf == buf then
      return true
    end
  end
  return false
end

-- Sessions are jobstart channels. Wait for the end marker without entering
-- a nested event loop when this command is running in the background.
function M.wait(ms, ready, stop)
  local job = current()
  if not job then
    return vim.wait(ms, ready, 10)
  end
  local deadline = vim.uv.now() + ms
  job.stop = stop
  while not ready() and vim.uv.now() < deadline and not job.cancelled do
    vim.defer_fn(job.resume, 10)
    coroutine.yield()
  end
  job.stop = nil
  M.check()
  return ready()
end

function M.system(cmd, opts, timeout)
  local job = current()
  if not job then
    return vim.system(cmd, opts):wait(timeout)
  end
  M.check()
  -- Give a shell and its children their own process group on Unix.
  opts.detach = vim.fn.has('unix') == 1
  local process = vim.system(cmd, opts, vim.schedule_wrap(job.resume))
  local timed_out, timer
  local function stop()
    if opts.detach then
      vim.uv.kill(-process.pid, 9)
    else
      process:kill(9)
    end
  end
  job.stop = stop
  if timeout then
    timer = vim.defer_fn(function()
      if job.stop ~= stop or job.cancelled then
        return
      end
      timed_out = true
      stop()
    end, timeout)
  end
  local result = coroutine.yield()
  job.stop = nil
  if timer and not timer:is_closing() then
    timer:close()
  end
  M.check()
  if timed_out then
    result.code = 124
  end
  return result
end

return M
