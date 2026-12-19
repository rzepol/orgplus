---@class OrgCaptureTemplateProperties
---@field empty_lines { before: integer, after: integer } | number
---@field immediate_finish? boolean file the entry at once, without showing the capture window
---@field jump_to_captured? boolean go to the entry in its file after it is filed
---@field clock_in? boolean clock the captured entry from the moment the capture opens
---@field clock_keep? boolean leave that clock running after the entry is filed
---@field clock_resume? boolean afterwards restart the clock the capture interrupted
---@field kill_buffer? boolean close the buffer of the target file afterwards, when the capture opened it
---@field time_prompt? boolean ask for the date the capture is about: %t, %T, %u, %U and a date tree use it
local TemplateProperties = {}

function TemplateProperties:new(opts)
  opts = opts or {}

  vim.validate('empty_lines', opts.empty_lines, { 'table', 'number' }, true)
  vim.validate('immediate_finish', opts.immediate_finish, 'boolean', true)
  vim.validate('jump_to_captured', opts.jump_to_captured, 'boolean', true)
  vim.validate('clock_in', opts.clock_in, 'boolean', true)
  vim.validate('clock_keep', opts.clock_keep, 'boolean', true)
  vim.validate('clock_resume', opts.clock_resume, 'boolean', true)
  vim.validate('kill_buffer', opts.kill_buffer, 'boolean', true)
  vim.validate('time_prompt', opts.time_prompt, 'boolean', true)

  local empty_lines = opts.empty_lines or {}
  if type(empty_lines) == 'number' then
    empty_lines = { before = empty_lines, after = empty_lines }
  else
    empty_lines.before = empty_lines.before or 0
    empty_lines.after = empty_lines.after or 0
  end

  local this = {}
  this.empty_lines = empty_lines
  this.immediate_finish = opts.immediate_finish or false
  this.jump_to_captured = opts.jump_to_captured or false
  this.clock_in = opts.clock_in or false
  this.clock_keep = opts.clock_keep or false
  this.clock_resume = opts.clock_resume or false
  this.kill_buffer = opts.kill_buffer or false
  this.time_prompt = opts.time_prompt or false

  setmetatable(this, self)
  self.__index = self
  return this
end

return TemplateProperties
