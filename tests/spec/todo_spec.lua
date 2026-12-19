-- Differential tests: a TODO state change in nvim-orgmode must leave the file
-- exactly as Emacs would (timestamps stamped "now" are masked).
local H = require('helpers')

--- Apply the same state change in both editors to copies of TEXT.
local function both(text, line, state, key)
  local a, b = H.tmp_org(text), H.tmp_org(text)
  return H.emacs_set_todo(a, line, state), H.nvim_set_todo(b, line, key)
end

local repeater = table.concat({
  '* TODO Weekly thing',
  '  SCHEDULED: <2026-11-23 Mon 07:00 ++1w>',
  '  :PROPERTIES:',
  '  :LAST_REPEAT: [2026-11-16 Mon 12:42]',
  '  :END:',
  '  :LOGBOOK:',
  '  - State "DONE"       from "TODO"       [2026-11-16 Mon 12:42]',
  '  :END:',
  '* TODO Other',
  '',
}, '\n')

local plain = table.concat({
  '* Tasks',
  '** TODO Plain task',
  '  SCHEDULED: <2026-11-30 Mon>',
  '** NEXT Another',
  '',
}, '\n')

describe('todo state change (vs Emacs)', function()
  it('mask_now masks only timestamps stamped today', function()
    local today = os.date('[%Y-%m-%d %a %H:%M]')
    H.eq('a [NOW] b [2001-01-01 Mon 10:00]', H.mask_now('a ' .. today .. ' b [2001-01-01 Mon 10:00]'))
  end)

  it('DONE on a ++1w repeater: shifts date, logs, resets keyword', function()
    local emacs, nvim = both(repeater, 1, 'DONE', 'd')
    H.ok(emacs:find('[NOW]', 1, true), 'oracle did not log')
    H.ok(not emacs:find('2026-11-23', 1, true), 'oracle did not shift the date')
    H.eq(emacs, nvim)
  end)

  it('DONE on a repeater leaves other headlines untouched', function()
    local _, nvim = both(repeater, 1, 'DONE', 'd')
    H.ok(nvim:find('\n* TODO Other\n', 1, true))
  end)

  it('DONE on a .+ repeater with no LOGBOOK yet: creates the drawers', function()
    local text = '* TODO Monthly\n  SCHEDULED: <2026-10-01 Thu .+1m>\n'
    local emacs, nvim = both(text, 1, 'DONE', 'd')
    H.eq(emacs, nvim)
  end)

  -- A ++ repeater in days moves past today, whether or not today's time has
  -- passed; 00:00 and 23:59 cover both whenever the suite runs.
  for _, clock in ipairs({ '00:00', '07:00', '23:59' }) do
    it('++ repeater with a time moves past today (' .. clock .. ')', function()
      -- Three days back: Emacs asks for confirmation beyond ten repeats.
      local day = os.date('%Y-%m-%d %a', os.time() - 3 * 86400)
      local text = ('* TODO Daily\n  SCHEDULED: <%s %s ++1d>\n'):format(day, clock)
      local emacs, nvim = both(text, 1, 'DONE', 'd')
      H.eq(emacs, nvim)
      H.ok(nvim:find('SCHEDULED: <' .. os.date('%Y-%m-%d', os.time() + 86400), 1, true), nvim)
    end)
  end

  it('++ repeater in hours moves past now', function()
    -- from noon yesterday: at most 8 steps of 5 hours. Past 10 steps Emacs
    -- asks whether to go on, which a batch run cannot answer (from
    -- midnight that happened late in the evening).
    local day = os.date('%Y-%m-%d %a', os.time() - 86400)
    local text = ('* TODO Pills\n  SCHEDULED: <%s 12:00 ++5h>\n'):format(day)
    local emacs, nvim = both(text, 1, 'DONE', 'd')
    H.eq(emacs, nvim)
  end)

  it('+1y repeater with a warning period keeps the warning period', function()
    local text = '* TODO Birthday\n  DEADLINE: <2026-03-02 Mon +1y -3d>\n'
    local emacs, nvim = both(text, 1, 'DONE', 'd')
    H.ok(emacs:find('<2027-03-02 Tue +1y -3d>', 1, true), 'oracle output unexpected:\n' .. emacs)
    H.eq(emacs, nvim)
  end)
end)

-- Every keyword is configured as KEYWORD(k/!): log a timestamp when leaving it.
describe('per-keyword state logging (vs Emacs)', function()
  local doc = table.concat({
    '* Tasks',                                  -- 1
    '** TODO Planned task',                     -- 2
    '  SCHEDULED: <2026-11-30 Mon>',
    '  Body text',
    '** NEXT Bare task',                        -- 5
    '** TODO With body only',                   -- 6
    'Unindented body',
    '** WAITING With properties',               -- 8
    '  :PROPERTIES:',
    '  :LOCATION: Somewhere',
    '  :END:',
    '** TODO With logbook',                     -- 12
    '  :LOGBOOK:',
    '  - State "TODO"       from "NEXT"       [2026-01-05 Mon 09:00]',
    '  :END:',
    '** DONE Finished',                         -- 16
    '** No keyword',                            -- 17
    '*** Deeper',                               -- 18
    '**** TODO Deep event',                     -- 19
    '  SCHEDULED: <2026-12-01 Tue 08:05-10:15>',
    '  :PROPERTIES:',
    '  :TIMEZONE: US/Central',
    '  :END:',
    '** TODO Last one',                         -- 24
    '',
  }, '\n')

  local cases = {
    { 'TODO -> DONE with a planning line', 2, 'DONE', 'd' },
    { 'TODO -> WAITING with a planning line', 2, 'WAITING', 'w' },
    { 'NEXT -> CANCELLED on a bare headline', 5, 'CANCELLED', 'c' },
    { 'NEXT -> TODO on a bare headline', 5, 'TODO', 't' },
    { 'TODO -> SOMEDAY with unindented body', 6, 'SOMEDAY', 's' },
    { 'WAITING -> WORKING with a property drawer', 8, 'WORKING', 'p' },
    { 'TODO -> DELEGATED prepends to an existing LOGBOOK', 12, 'DELEGATED', 'l' },
    { 'DONE -> TODO (reopening) is logged', 16, 'TODO', 't' },
    { 'DONE -> CANCELLED is logged', 16, 'CANCELLED', 'c' },
    { 'no keyword -> TODO is not logged', 17, 'TODO', 't' },
    { 'TODO -> DONE on a level 4 event with properties', 19, 'DONE', 'd' },
    { 'TODO -> NEXT on the last headline of the file', 24, 'NEXT', 'n' },
  }
  for _, c in ipairs(cases) do
    it(c[1], function()
      local emacs, nvim = both(doc, c[2], c[3], c[4])
      H.ok(emacs ~= doc, 'oracle did not change the file')
      H.eq(emacs, nvim)
    end)
  end

  it('choosing the current state changes nothing', function()
    local b = H.tmp_org(doc)
    H.eq(doc, H.nvim_set_todo(b, 2, 't'))
  end)

  it('two consecutive changes stack newest first', function()
    local a, b = H.tmp_org(doc), H.tmp_org(doc)
    H.emacs_set_todo(a, 5, 'TODO')
    H.nvim_set_todo(b, 5, 't')
    H.eq(H.emacs_set_todo(a, 5, 'DONE'), H.nvim_set_todo(b, 5, 'd'))
  end)
end)

describe('todo dependencies (vs Emacs)', function()
  local doc = table.concat({
    '* TODO Parent',                 -- 1
    '** TODO Child',                 -- 2
    '* TODO Parent of done',         -- 3
    '** DONE Child',                 -- 4
    '** Plain child',                -- 5
    '* TODO Grandparent',            -- 6
    '** Plain middle',               -- 7
    '*** NEXT Grandchild',           -- 8
    '* TODO Ordered',                -- 9
    '  :PROPERTIES:',
    '  :ORDERED:  t',
    '  :END:',
    '** TODO One',                   -- 13
    '** TODO Two',                   -- 14
    '*** TODO Two A',                -- 15
    '** Three (no keyword)',         -- 16
    '** TODO Four',                  -- 17
    '* TODO Not ordered',            -- 18
    '  :PROPERTIES:',
    '  :ORDERED:  nil',
    '  :END:',
    '** TODO One',                   -- 22
    '** TODO Two',                   -- 23
    '* Ordered without keyword',     -- 24
    '  :PROPERTIES:',
    '  :ORDERED:  t',
    '  :END:',
    '** DONE One',                   -- 28
    '** TODO Two',                   -- 29
    '',
  }, '\n')

  local cases = {
    -- name, line, state, key, expect_blocked
    { 'parent with an open child is blocked', 1, 'DONE', 'd', true },
    { 'parent with an open child can still move to a non-done state', 1, 'WAITING', 'w', false },
    { 'parent can be cancelled only when children are closed', 1, 'CANCELLED', 'c', true },
    { 'child itself is not blocked', 2, 'DONE', 'd', false },
    { 'parent whose children are done is not blocked', 3, 'DONE', 'd', false },
    { 'open grandchild under a plain headline blocks the grandparent', 6, 'DONE', 'd', true },
    { 'ORDERED: first child is free', 13, 'DONE', 'd', false },
    { 'ORDERED: second child is blocked by the first', 14, 'DONE', 'd', true },
    { 'ORDERED: second child can move to a non-done state', 14, 'NEXT', 'n', false },
    { 'ORDERED: nested child is blocked through its blocked parent', 15, 'DONE', 'd', true },
    { 'ORDERED: later child is blocked', 17, 'DONE', 'd', true },
    { 'ORDERED set to nil does not block', 23, 'DONE', 'd', false },
    { 'ORDERED parent without keyword: free once earlier siblings are done', 29, 'DONE', 'd', false },
  }
  for _, c in ipairs(cases) do
    it(c[1], function()
      local emacs, nvim = both(doc, c[2], c[3], c[4])
      H.eq(c[5], emacs == doc, 'oracle disagrees with the expectation written in the test')
      H.eq(emacs, nvim)
    end)
  end
end)

describe('NOBLOCKING and checkbox dependencies (vs Emacs)', function()
  local config = require('orgmode.config')
  local doc = table.concat({
    '* TODO Parent that may close',     -- 1
    '  :PROPERTIES:',
    '  :NOBLOCKING: t',
    '  :END:',
    '** TODO Child',                    -- 5
    '* TODO Ordered',                   -- 6
    '  :PROPERTIES:',
    '  :ORDERED:  t',
    '  :END:',
    '** TODO One',                      -- 10
    '** TODO Two, free',                -- 11
    '   :PROPERTIES:',
    '   :NOBLOCKING: t',
    '   :END:',
    '** TODO Three',                    -- 15
    '* TODO With an open box',          -- 16
    '  - [X] done',
    '  - [ ] open',
    '* TODO With a partial box',        -- 19
    '  1. [-] half',
    '* TODO All boxes ticked',          -- 21
    '  - [X] one',
    '  + [X] two',
    '* TODO Box only in a child',       -- 24
    '** Notes',                         -- 25
    '   - [ ] open in the child',
    '* TODO Open box but NOBLOCKING',   -- 27
    '  :PROPERTIES:',
    '  :NOBLOCKING: t',
    '  :END:',
    '  - [ ] open',
    '* TODO Counter cookie [@3] box',   -- 32
    '  3. [@3] [ ] open',
    '* TODO Brackets in text',          -- 34
    '  Not a list [ ] here',
    '  - item with [ ] later',
    '',
  }, '\n')

  local function both_boxes(line, state, key)
    local a, b = H.tmp_org(doc), H.tmp_org(doc)
    H.emacs({ a, '--eval', ('(oracle-set-todo-checkboxes %d "%s")'):format(line, state) })
    local before = config.org_enforce_todo_checkbox_dependencies
    config.org_enforce_todo_checkbox_dependencies = true
    local nvim = H.nvim_set_todo(b, line, key)
    config.org_enforce_todo_checkbox_dependencies = before
    return H.mask_now(H.read(a)), nvim
  end

  local cases = {
    -- name, line, state, key, expect_blocked
    { 'NOBLOCKING lets a parent close over an open child', 1, 'DONE', 'd', false },
    { 'NOBLOCKING lets an ordered child close out of turn', 11, 'DONE', 'd', false },
    { 'its sibling without the property stays blocked', 15, 'DONE', 'd', true },
    { 'an unticked box blocks', 16, 'DONE', 'd', true },
    { 'an unticked box does not block a non-done state', 16, 'WAITING', 'w', false },
    { 'a partial box blocks', 19, 'DONE', 'd', true },
    { 'ticked boxes do not block', 21, 'DONE', 'd', false },
    { 'a box under a child heading does not block', 24, 'DONE', 'd', false },
    { 'NOBLOCKING overrides an unticked box', 27, 'DONE', 'd', false },
    { 'a box after a counter cookie blocks', 32, 'DONE', 'd', true },
    { 'brackets that are not a checkbox do not block', 34, 'DONE', 'd', false },
  }
  for _, c in ipairs(cases) do
    it(c[1], function()
      local emacs, nvim = both_boxes(c[2], c[3], c[4])
      H.eq(c[5], emacs == doc, 'oracle disagrees with the expectation written in the test')
      H.eq(emacs, nvim)
    end)
  end

  it('boxes do not block when the option is off', function()
    local b = H.tmp_org(doc)
    H.ok(H.nvim_set_todo(b, 16, 'd') ~= doc)
  end)

  local function toggle(text, line)
    local a, b = H.tmp_org(text), H.tmp_org(text)
    H.emacs({ a, '--eval', ('(oracle-toggle-ordered %d)'):format(line) })
    vim.cmd('edit ' .. vim.fn.fnameescape(b))
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    require('orgmode').action('org_mappings.toggle_ordered_property')
    vim.cmd('silent write')
    return H.read(a), H.read(b)
  end

  it('toggling ORDERED adds the property', function()
    local emacs, nvim = toggle('* TODO A\n** TODO B\n', 1)
    H.eq(emacs, nvim)
    H.ok(nvim:find(':ORDERED:', 1, true))
  end)

  it('toggling ORDERED again removes it', function()
    local emacs, nvim = toggle('* TODO A\n:PROPERTIES:\n:ORDERED:  t\n:END:\n** TODO B\n', 1)
    H.eq(emacs, nvim)
    H.ok(not nvim:find(':ORDERED:', 1, true))
  end)

  it('toggling from inside the entry text acts on that entry', function()
    local emacs, nvim = toggle('* TODO A\nsome text\n** TODO B\n', 2)
    H.eq(emacs, nvim)
  end)

  it('the toggle key is mapped', function()
    vim.cmd('edit ' .. vim.fn.fnameescape(H.tmp_org('* A\n')))
    local found = false
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, 'n')) do
      if (map.desc or '') == 'org toggle ordered' then
        found = true
      end
    end
    H.ok(found)
  end)
end)

describe('blocked tasks in the agenda', function()
  local config = require('orgmode.config')
  local doc = table.concat({
    '* TODO Parent',
    '  SCHEDULED: <2031-05-06 Tue>',
    '** TODO Child',
    '   SCHEDULED: <2031-05-06 Tue>',
    '* TODO Boxes',
    '  SCHEDULED: <2031-05-06 Tue>',
    '  - [ ] open',
    '* TODO Free parent',
    '  SCHEDULED: <2031-05-06 Tue>',
    '  :PROPERTIES:',
    '  :NOBLOCKING: t',
    '  :END:',
    '** TODO Its child',
    '',
  }, '\n')

  --- Run BODY with dependencies enforced; settings are put back afterwards.
  local function case(name, body)
    it(name, function()
      local saved = {
        config.org_agenda_dim_blocked_tasks,
        config.org_enforce_todo_checkbox_dependencies,
        config.org_enforce_todo_dependencies,
      }
      config.org_enforce_todo_dependencies = true
      local ok, err = pcall(body)
      config.org_agenda_dim_blocked_tasks = saved[1]
      config.org_enforce_todo_checkbox_dependencies = saved[2]
      config.org_enforce_todo_dependencies = saved[3]
      H.close_agenda()
      if not ok then
        error(err, 0)
      end
    end)
  end

  local function agenda(kind)
    local path = H.tmp_org(doc)
    local api = require('orgmode.api.agenda')
    if kind == 'todos' then
      api.todos({ org_agenda_files = { path } })
    else
      api.agenda({ span = 'day', from = '2031-05-06', org_agenda_files = { path } })
    end
    vim.wait(2000, function()
      return vim.bo.filetype == 'orgagenda'
    end)
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
  end

  --- Names of the highlight groups on the buffer line holding TEXT
  local function groups_on(lines, text)
    for row, l in ipairs(lines) do
      if l:find(text, 1, true) then
        local found = {}
        for _, ns in pairs(vim.api.nvim_get_namespaces()) do
          for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, { row - 1, 0 }, { row - 1, -1 }, { details = true })) do
            if mark[4].hl_group then
              found[mark[4].hl_group] = true
            end
          end
        end
        return found
      end
    end
    return nil
  end

  case('a blocked parent is dimmed in the day agenda, its child is not', function()
    local lines = agenda('day')
    H.ok(groups_on(lines, 'TODO Parent')['@org.agenda.dimmed'])
    H.ok(not groups_on(lines, 'TODO Child')['@org.agenda.dimmed'])
  end)

  case('a NOBLOCKING parent is not dimmed', function()
    H.ok(not groups_on(agenda('day'), 'Free parent')['@org.agenda.dimmed'])
  end)

  case('an entry with an open box is dimmed only with the checkbox option', function()
    H.ok(not groups_on(agenda('day'), 'TODO Boxes')['@org.agenda.dimmed'])
    H.close_agenda()
    config.org_enforce_todo_checkbox_dependencies = true
    H.ok(groups_on(agenda('day'), 'TODO Boxes')['@org.agenda.dimmed'])
  end)

  case('the TODO list dims the same entries', function()
    local lines = agenda('todos')
    H.ok(groups_on(lines, 'TODO Parent')['@org.agenda.dimmed'])
    H.ok(not groups_on(lines, 'TODO Its child')['@org.agenda.dimmed'])
  end)

  case("'invisible' leaves blocked entries out", function()
    config.org_agenda_dim_blocked_tasks = 'invisible'
    local text = table.concat(agenda('todos'), '\n')
    H.ok(not text:find('TODO Parent', 1, true))
    H.ok(text:find('TODO Child', 1, true))
    H.ok(text:find('Free parent', 1, true))
    H.close_agenda()
    text = table.concat(agenda('day'), '\n')
    H.ok(not text:find('TODO Parent', 1, true))
    H.ok(text:find('TODO Child', 1, true))
  end)

  case('nothing is dimmed when the option is off', function()
    config.org_agenda_dim_blocked_tasks = false
    H.ok(not groups_on(agenda('day'), 'TODO Parent')['@org.agenda.dimmed'])
  end)

  case('nothing is dimmed when dependencies are not enforced', function()
    config.org_enforce_todo_dependencies = false
    H.ok(not groups_on(agenda('day'), 'TODO Parent')['@org.agenda.dimmed'])
  end)
end)
