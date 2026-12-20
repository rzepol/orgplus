# Tasks and the agenda

[orgplus](../README.md) · [User guides](../README.md#user-guides)

Open the combined weekly agenda and task list with `:Org agenda n`.
See [setup](setup.md) for file selection and [calendar](calendar.md)
for time zones, holidays and Google Calendar.

[Agenda views](#agenda-views) · [TODO dependencies](#todo-dependencies) · [Habits](#habits) · [Column view](#column-view) · [Timers](#timers) · [Clocking](#clocking) · [Clock tables and dynamic blocks](#clock-tables-and-dynamic-blocks)

## Agenda views

Use `<Leader>oa` to choose a view, or enter a command directly.

| Command | View |
|---|---|
| `:Org agenda a` | Scheduled tasks, deadlines and active dates |
| `:Org agenda t` | Open tasks, including ones without dates |
| `:Org agenda n` | Agenda followed by open tasks |
| `:Org agenda m` | Tag and property search |
| `:Org agenda s` | Text search |

In the agenda press `<CR>` to visit an entry, `<Tab>` to keep the agenda
open alongside it, `t` to change its TODO state, `r` to refresh or `q` to
close. Press `g?` for the active mappings. Dates and tasks come from the
configured agenda files. Saving a file outside that list leaves it out
of the agenda.

**Saving changes.** Changing a TODO state in the agenda saves the source
file immediately unless its buffer already has unsaved edits. In that
case, the state change stays in the buffer with your other edits.

Press `s` in the agenda to save all modified Org buffers. The count
includes files this agenda saved automatically since the last `s`. Each
file counts once. For example, with the extended preset, use `td` to mark
two `NEXT` tasks in the same file as `DONE`. Pressing `s` reports one
saved file without writing it again.

### The start of each line

What stands in front of an entry can be set as in Emacs
(`org-agenda-prefix-format`), under `orgmode = { ... }`:

```lua
org_agenda_prefix_format = {
  agenda = ' %i %-12:c%?-12t% s',   -- these four are the defaults of Emacs
  todo = ' %i %-12:c',
  tags = ' %i %-12:c',
  search = ' %i %-12:c',
}
```

| Placeholder | Stands for |
|---|---|
| `%c` | the category |
| `%t` | the time of day, in the agenda |
| `%s` | the kind of date, in the agenda: `Scheduled:`, `Deadline:`, `In 3 d.:` |
| `%e` | the `Effort` property |
| `%l` | one blank per level of the heading |
| `%T` | the last tag |
| `%b` | the headings above the entry: `Area->Project->` |
| `%i` | an icon in Emacs; always empty here |

Between the `%` and the letter may stand a `?` (leave the field out when
empty), a width as in printf (`-12` pads on the right to 12 columns), and one
character that is added to a value that is not empty: `%-12:c` gives
`work:       `. A single string sets the same format for every view, and a
function `function(headline, agenda_item) return '...' end` may stand in
for a format. A view without a format keeps the lines of this plugin, whose
columns adapt to the entries shown. Holidays and the lines of the time grid
do not follow the format.

### Diary-style entries and timestamps

A line that starts with `%%(` is listed in the agenda on every day its
expression holds, with the text after it:

```org
* Birthdays
%%(org-anniversary 1956 5 14) Arthur Dent is %d years old
%%(diary-float t 4 2) Second Thursday of each month
%%(org-block 2030 7 1 2030 7 14) Summer holiday
%%(org-class 2030 9 1 2030 12 20 3 43) Class on Wednesdays, not in week 43
```

`%d` is the number of years (or of repeats) and `%s` its ending (`th`).
The same expressions work as a timestamp, which lists the entry itself:
`* Team meeting <%%(diary-float t 1 1)>`, also after `SCHEDULED:` or
`DEADLINE:`.

Understood are the date functions of Org and of the Emacs diary, not Lisp
in general: `org-anniversary`, `org-date`, `org-block`, `org-cyclic`,
`org-float`, `org-class`, and `diary-anniversary`, `diary-date`,
`diary-block`, `diary-cyclic`, `diary-float`. The `diary-` ones take a date
as month day year; `org_diary_date_style = 'european'` (day month year) or
`'iso'` under `orgmode = { ... }` changes that. A line with another
function is never listed.

You can combine expressions with `and`, `or` and `not`, or use
`%%(diary-remind (org-date 2030 3 6) 2) Review` for an advance reminder.
Recurring deadlines participate in warning days. The sparse-tree commands
`d` and `D` check the next deadlines and occurrences in a date range.

To include an external diary, set `org_agenda_include_diary = true` and
`org_diary_file = '~/diary'` or supply a list of paths. The reader handles
numeric dates, English month and weekday names, wildcards, indented
continuations and local `#include "other-file"` lines. For example,
`Monday 09:15 Team meeting` sorts into the day's appointments. Untimed
entries appear below them. Press Enter or Tab to visit the source line.
Diary expressions are read as data and cannot run Lisp.

### Follow mode

`vf` in the agenda turns follow mode on and off (Emacs: `F`): the other
window then shows the entry of the line the cursor moves to, and the cursor
stays in the agenda. `go` does that once, for the line of the cursor.
`org_agenda_start_with_follow_mode = true` under `orgmode = { ... }` starts
every agenda that way.

### Inactive timestamps

`v[` in the agenda lists entries on the days of their inactive timestamps
(`[2031-05-06 Tue]`) too, and leaves them out again (Emacs: `[`). Such a line
has `[` before its title. Clock lines and the times of logged state changes
count; `CLOSED:` does not. `org_agenda_include_inactive_timestamps = true`
under `orgmode = { ... }` starts that way. The entries listed are the same
as in Emacs on each of five days in the tests.

### Blocked tasks

With `org_enforce_todo_dependencies = true`, a task that cannot be closed
yet (it has open children, or an earlier sibling is open under an `ORDERED`
parent) is shown dimmed in the agenda and the TODO list.
`org_agenda_dim_blocked_tasks = 'invisible'` leaves such tasks out;
`false` shows them like any other. The colour is the highlight group
`@org.agenda.dimmed` (linked to `Comment`).

### Sticky agendas

With `org_agenda_sticky = true` under `orgmode = { ... }`, an agenda command
opened again from the menu comes back as it was left: the dates it had been
moved to, its span, filter, log mode and marks. Each command (`a`, `t`, a
custom key) keeps its own. The entries are read again from the files, so the
view is current; in Emacs a sticky agenda shows what it showed before until
`r` is pressed. `:lua require('orgmode').agenda:forget()` drops the kept
views, and `:lua require('orgmode').agenda:toggle_sticky()` switches the
option.

Press `<Leader>ov` in an agenda and choose another command to open it in
a vertical split. The two windows have independent dates, filters and marks.
In the `/` prompt, try `+top=Project+effort<=1:00` for entries under
Project with at most an hour of effort. A minus sign excludes matches.
`~` limits the number of entries per day or list after filtering and sorting.
Use zero to remove the limit. Set `org_agenda_max_entries` globally or
on an individual custom command block to choose a default.

### Writing the agenda to a file

`<Leader>ow` writes the current view. Choose a file extension for HTML
(`.html` or `.htm`), an Org fixed-width snapshot (`.org`), PDF (`.pdf`,
requires Typst) or PostScript (`.ps`, requires Typst and pdftops).
Other names default to plain text. A calendar file (`.ics`) contains
visible occurrences and list tasks. It omits log lines and recurrence
rules. Use the file exporter for recurring calendar series.

Under `orgmode = { ... }`, set per-extension options such as
`org_agenda_exporter_settings = { html = { title = 'Week', include_grid = false, include_entry_text = false } }`.
To write several custom commands without replacing the current agenda,
map their menu keys to output paths in Lua. Existing files prompt for confirmation.

```lua
require('orgmode').agenda:write_commands({ n = '~/agenda.html' }):wait()
```

### Entry text mode

`ve` in the agenda shows the first lines of each entry's text below its
line (Emacs: `E`), and hides them again. Planning lines, drawers and the
text of child entries are left out.

Options under `orgmode = { ... }`: `org_agenda_entry_text_maxlines` (default
5), `org_agenda_entry_text_leaders` (default `'    > '`) and
`org_agenda_start_with_entry_text_mode`. It applies to the day and week
agenda, not to the TODO, tags and search lists.

### Stuck projects

`#` in the agenda menu (`<Leader>oa`) lists the projects in which nothing
says what to do next. With the default setting a project is an entry of
level 2 that is not done, and it is stuck when no heading in it, its own
included, starts with `TODO`, `NEXT` or `NEXTACTION`. The setting is that
of Emacs's `org-stuck-projects`, under `orgmode = { ... }`:

```lua
org_stuck_projects = {
  '+LEVEL=2/-DONE',            -- which entries are projects (a tags search)
  { 'NEXT' },                  -- a heading with one of these keywords: not stuck
  { 'waiting' },               -- or with one of these tags
  'DELEGATED TO',              -- or text matching this pattern (a Vim regex)
}
```

`'*'` among the keywords stands for every keyword that is not a done
state, and among the tags for any tag. A custom agenda command may use
`type = 'stuck'`.

### Log mode

`vc` checks the visible clocks for overlaps, gaps, missing end times and
unusual durations. Use `org_agenda_clock_consistency_checks` to set
`max_gap`, `max_duration` and `min_duration` as minutes or `H:MM` strings.
By default a gap over five minutes is flagged unless it includes 04:00.
Use `gap_ok_around = { '4:00', '12:30' }` to allow overnight and lunch
breaks. Press `vc` again to restore the previous view.

`vl` in the agenda turns log mode on and off (Emacs: `l` or `v l`). In log
mode each day also lists what was done on it:

```
  work:       10:00-11:15 Clocked:   (1:15) DONE Write report
  work:       14:30 ┄┄┄┄┄ Closed:    DONE Write report
```

- **Closed:** entries with a `CLOSED:` date on that day.
- **Clocked:** every `CLOCK:` line that started on that day, with the time
  spent; a running clock shows `(-)`.

The lines, their times and their order match Emacs. Options, under
`orgmode = { ... }`: `org_agenda_start_with_log_mode = true` opens the agenda
in log mode, and `org_agenda_log_mode_items = { 'closed' }` lists only closed
entries.

`org_agenda_log_mode_items = { 'closed', 'clock', 'state' }` adds a line for
every logged state change (the `- State "DONE" from "TODO" [date]` lines
your keywords write), with the new state and the first line of its note:

```
  work:       09:15 ┄┄┄┄┄ State:     (WAITING) DONE Write report - Asked Sam for numbers.
```

As in Emacs, state changes are not listed unless asked for.

### Moving a date

`<S-Right>` and `<S-Left>` on an agenda line move the date that put the
entry there a day later or earlier: the scheduled date, the deadline or the
timestamp, whichever the line stands for. `]d` and `[d` do the same, for
terminals that do not pass Shift with arrows. A count gives the number of
days (`3]d`). The time and a repeater are kept.

`<M-Up>` and `<M-Down>` (also `<Leader>oK` and `<Leader>oJ`) move the line
up or down within its day. Only the view changes, until it is redrawn.
`<Leader>oxk` deletes the entry of the line from its file, after asking;
the text goes to the unnamed register.

### Several entries at once

Mark entries in the agenda, then do one thing to all of them (Emacs: `m`,
`u`, `U`, `B`). A marked line shows `>` in front.

| Key | Action |
|---|---|
| `m` | Mark the entry at the cursor and go to the next line. `3m` marks three lines; in visual mode it marks the selected lines. |
| `u` | Remove the mark, same forms as `m`. |
| `U` | Remove all marks. |
| `*` / `%` | Mark all listed entries or those matching a Vim regular expression. |
| `B` | Ask for an action and apply it to every marked entry. |

The actions after `B`:

| Key | Action | Asked once |
|---|---|---|
| `t` | Set the TODO state | The keyword (`<Tab>` completes; a unique beginning such as `wai` is enough; empty removes the keyword). |
| `+` / `-` | Add / remove a tag | The tag. |
| `s` / `d` | Schedule / set the deadline | The date, in the calendar; clearing it removes the date. |
| `$` | Archive | Nothing. |
| `r` | Refile | The destination. |
| `S` | Schedule each task on a random day starting tomorrow | Number of days. |
| `f` | Run a function on each headline | A name in `org_agenda_bulk_custom_functions`. |
| `p` | Toggle keeping marks after an action | Nothing. |

- **Same result as one by one:** each entry is changed the way its own key
  would change it, including state logging, repeaters and blocked parents.
  State, tag, date and archive results are compared with Emacs in the tests.
- **Order:** entries are handled in the order they were marked, which is the
  order they arrive in the archive or under a refile target.
- **Report:** afterwards a message says how many entries were changed, how
  many already were as asked, and which could not be done and why. Marks clear by default. Set
  `org_agenda_persistent_marks = true` to keep them.
- **Safety:** if an entry cannot be found again (its file changed and several
  entries share its title, or it went away with its parent), it is reported
  and left alone.
- **Marks last** through a reload and through moving to other dates; opening a
  new agenda starts without marks.

In the agenda `m` and `u` therefore do not set a Vim mark or undo. To change
the keys: `orgmode = { mappings = { agenda = { org_agenda_bulk_mark = 'M' } } }`
(also `org_agenda_bulk_unmark`, `org_agenda_bulk_unmark_all`,
`org_agenda_bulk_action`).

A custom function receives the headline with the cursor on its source
line. For example, `org_agenda_bulk_custom_functions = { review = function(h) h:set_property('REVIEW', 'yes') end }` adds a `review` action.

## TODO dependencies

These go under `orgmode = { ... }`:

- `org_enforce_todo_dependencies = true`: an entry cannot be closed while a
  child is open, nor, under a parent with the property `ORDERED`, while an
  earlier sibling is open.
- `org_enforce_todo_checkbox_dependencies = true`: an entry cannot be closed
  while its own text has an unticked checkbox (`[ ]` or `[-]`). Boxes under
  a child heading do not count.

`<Leader>oxO` sets or removes `ORDERED` on the entry at the cursor (Emacs:
`C-c C-x o`). An entry with the property `NOBLOCKING` is never blocked. All
of this is compared with Emacs in the tests.

Two properties tie entries together, as `org-depend` does in Emacs. They act
when an entry is closed with the TODO key, in entries of the same file:

| Property | Effect |
|---|---|
| `:TRIGGER: chain-siblings(NEXT)` | When the entry is done, the next entry of its level gets the keyword `NEXT` and the same trigger, so the chain goes on. |
| `:TRIGGER: chain-siblings-scheduled` | The next entry of its level gets this entry's `SCHEDULED` date. |
| `:TRIGGER: some-id(TODO)` | The entry whose `ID` is `some-id` gets the keyword `TODO`. |
| `:BLOCKER: previous-sibling` | The entry cannot be closed before the one above it at its level is. |
| `:BLOCKER: some-id other-id` | It cannot be closed before those entries are. |

Several values in one property are separated by blanks. `org_depend = false`
under `orgmode = { ... }` switches both off. These are tested on their own:
`org-depend` is not part of Emacs itself, so there is nothing to compare
with here.

## Habits

A habit is a TODO entry with a repeating `SCHEDULED` date and the property
`:STYLE: habit`:

```org
* TODO Shave
  SCHEDULED: <2026-12-14 Mon .+2d/4d>
  :PROPERTIES:
  :STYLE:    habit
  :END:
  - State "DONE"       from "TODO"       [2026-12-12 Sat 09:00]
```

`.+2d/4d` means: again two days after it was done, and at the latest after
four. Marking the entry done moves the date and adds the `State "DONE"` line
the graph is drawn from.

In the agenda a habit is listed on today only, after the other entries and
without the `Scheduled:` label. From window column 40 on, its line shows a
graph of the last 21 days and the next 7: `*` on a day it was done, `!` on
today. The colours are those of Emacs: blue is too early, green is the time
to do it, yellow is the last day, red is overdue. The graph covers the end of
a long heading, as in Emacs.

`vh` in the agenda hides and shows habits. Options, under `orgmode = { ... }`:

| Option | Default | Meaning |
|---|---|---|
| `org_habit_show_habits` | `true` | List habits in the agenda. |
| `org_habit_show_habits_only_for_today` | `true` | On today only. |
| `org_habit_show_all_today` | `false` | On today, also habits scheduled for a later day. |
| `org_habit_graph_column` | `40` | Window column of the graph. |
| `org_habit_preceding_days` / `org_habit_following_days` | `21` / `7` | Days in the graph. |
| `org_habit_completed_glyph` / `org_habit_today_glyph` | `*` / `!` | The marks. |
| `org_habit_show_done_always_green` | `false` | Green for a day it was done late. |

The colours are the groups `@org.habit.clear`, `.ready`, `.alert`, `.overdue`
and each with `_future`. Sort orders `habit-up` and `habit-down` exist for
`org_agenda_sorting_strategy`; the default starts with `habit-down`.

Differences from Emacs: a `:STYLE: habit` entry without a repeater is listed
as an ordinary entry (Emacs stops the agenda with an error), and
`- CLOSING NOTE` lines are not counted as done days.

## Column view

A column format lists properties to show side by side, one line per entry:

```org
#+COLUMNS: %25ITEM %TODO %Effort(Est){:} %Cost{+;%.2f} %Done{X/}
```

Each column is `%`, an optional width, a property name, an optional title in
parentheses and an optional summary type in braces. The format is taken from
a `:COLUMNS:` property of the entry or one above it, then from a `#+COLUMNS:`
line, and is `%25ITEM %TODO %3PRIORITY %TAGS` otherwise.

| Key | Action |
|---|---|
| `<Leader>oxc` | Column view of the entry at the cursor, in a window below the file. Before the first heading: of the whole file. |
| `<Leader>oxC` | Column view of the whole file. |
| `<Leader>oxv` | Insert the view as a table in a `columnview` dynamic block. |

In the view:

| Key | Action |
|---|---|
| `<CR>` | Go to the entry in the file. |
| `e` | Edit the value at the cursor. Works for properties, and for the TODO, PRIORITY and TAGS columns. |
| `n` / `p` | Next / previous allowed value: those of `NAME_ALL`, or `[ ]` and `[X]` in a checkbox column. |
| `f` | Edit the column format for this window, leaving `#+COLUMNS:` unchanged. |
| `r` | Read the file again. |
| `q` | Close the view. |

Summary types: `{+}` sum, `{$}` sum with two decimals, `{min}`, `{max}`,
`{mean}`, `{:}` `{:min}` `{:max}` `{:mean}` for times, `{X}` `{X/}` `{X%}` for
checkboxes, `{est+}` for low-high estimates. `{+;%.1f}` adds a number format.
The age summaries `{@min}`, `{@max}` and `{@mean}` accept timestamps or
durations. An entry with children shows the summary of their values.

**Summaries are written to the file.** As in Emacs, when an entry with
children has the property itself, opening the view or updating a block
replaces its value with the summary, and writes the name in capitals
(`:Effort: 9:00` becomes `:EFFORT:   3:15`). `u` in the file undoes it.

The block takes `:id` (`local`, `global`, an entry's ID, or `"file:path"`),
`:format`, `:maxlevel`, `:match`, `:exclude-tags ("a")`, `:skip-empty-rows t`,
`:hlines t` or a level, `:vlines t`, `:indent t` and `:link t`. Its table is
compared with Emacs for 31 parameter combinations in the tests.

The view opens in its own window. Use `f` to add, reorder or resize
columns by editing the format, for example `%30ITEM %Effort{:} %TODO`.

### In the agenda

`<Leader>oxc` in the agenda shows its entries in column view, in a window of
its own: one line per entry in the agenda's order, one column per property.
The format is `org_agenda_overriding_columns_format` if set, else the
`#+COLUMNS:` of the first entry's file, else the default. `<CR>` goes to the
entry, `r` reads the values again and `q` closes the view. Use `e` to edit a value,
`n` or `p` to cycle choices and `f` to change the format. If the source has
changed since the view was drawn, refresh with `r` before editing.

## Timers

A relative timer counts up from when it is started, for notes taken while
something runs (a meeting, a recording). A countdown counts down and tells
you when it is over.

| Key | Action |
|---|---|
| `<Leader>ox0` | Start the relative timer at `0:00:00`. With a count (`1<Leader>ox0`) the start value is asked for, and the time under the cursor is offered. |
| Visual `<Leader>ox0` | Shift selected timer strings by a signed offset such as `-0:01:30`. |
| `<Leader>ox.` | Write the value of the timer at the cursor, as `0:12:34`. |
| `<Leader>ox-` | Start a list item with the value: `- 0:12:34 :: `. In a timer list the new item goes after the one of the cursor. |
| `<Leader>ox,` | Pause the timer, or let it go on. |
| `<Leader>ox_` | Stop the timer. |
| `<Leader>ox;` | Start a countdown: for the `Effort` of the entry, else for a time asked for (minutes, or `H:MM:SS`). |

Writing a value starts the timer when none runs. When a countdown is over
a message names the entry it was started in ("Write the report: time
out"), also as a desktop notification where `notify-send` exists. The
status line function (`v:lua.orgmode.statusline()`) shows the timer as
`<0:12:34>` after the clock. A timer lives in the running Neovim only.

## Clocking

| Key | Action |
|---|---|
| `<Leader>oxi` / `<Leader>oxo` | Clock in to the entry / clock out. |
| `<Leader>oxq` | Cancel the running clock. |
| `<Leader>oxz` | Go through the clocks left running in the agenda files (after a crash, or a clock forgotten overnight). For each: `k` keep it, `K` keep some minutes and clock out, `o` clock out now, `c` remove the clock line, `s` leave it, `q` stop. |
| `<Leader>oxj` | Go to the entry the clock runs in. |
| `<Leader>oxx` | Clock in to the entry clocked last. |
| `<Leader>oxI` | Choose one of the entries clocked recently and clock in to it. |
| `<Leader>oxJ` | Choose one of them and go to it. |

The list of recent entries is read from the `CLOCK:` lines of the agenda
files, so it is the same after a restart and on another machine.

Options under `orgmode = { ... }`:

- `org_clock_persist = true` remembers recent file paths in Neovim's state
  directory. History and running clocks can then be recovered from saved
  `CLOCK:` lines even in files outside the agenda.
- `org_clock_history_length` (default 5): how many recent entries are offered.
- `org_clock_continuously = true`: a new clock starts at the time the last
  one stopped in this session, so no time falls between tasks.
- `org_clock_out_remove_zero_time_clocks = true`: clocking out within the
  minute removes the clock line.
- `org_clock_idle_time = 15`: after that many minutes without a key while a
  clock runs, the next key asks what to do with the time away: keep it,
  subtract it and stay clocked in, subtract it and clock out, or cancel the
  clock. Only keys typed in Neovim count; time in other programs looks idle.

In a capture template `%k` is the title of the entry the clock runs in and
`%K` a link to it.

## Clock tables and dynamic blocks

A dynamic block is a block the editor writes from the parameters on its first
line. The clock table adds up the `CLOCK:` lines per heading:

```org
#+BEGIN: clocktable :scope file :maxlevel 2 :block thisweek
#+CAPTION: Clock summary at [2030-03-08 Fri 12:00], for week 2030-W10.
| Headline     |   Time |      |
|--------------+--------+------|
| *Total time* | *8:10* |      |
|--------------+--------+------|
| Project A    |   6:00 |      |
| \_  Task one |        | 4:30 |
#+END:
```

| Key | Action |
|---|---|
| `<Leader>oxr` | Clock report: a new table for the entry at the cursor (for the file when before the first heading), or an update of the table the cursor is in. |
| `<Leader>oxu` | Write the block at the cursor again. `<C-Space>` on its first line does the same. |
| `<Leader>oxU` | Write every block of the file again. |

The table is the one Emacs writes: the test suite compares 67 parameter
combinations with Emacs, line for line. Parameters:

| Parameter | Meaning |
|---|---|
| `:scope` | `file` (default), `subtree`, `tree` (the top-level entry around the block), `tree2`, `agenda`, or a list of files `("a.org" "b.org")`. |
| `:maxlevel` | Deepest heading level listed. Default 2. |
| `:block` | `today`, `yesterday`, `thisweek`, `lastweek`, `thismonth`, `lastmonth`, `thisyear`, `lastyear`, `thisq`, `lastq`, `untilnow`; shifted as `thisweek-1`; or `2030-03-04`, `2030-W10`, `2030-03`, `2030-Q1`, `2030`. |
| `:tstart`, `:tend` | `"<2030-03-04 Mon>"`, `"<-2d>"`, `"<today>"`, `"<now>"`. A clock that crosses the limit is cut there. |
| `:step` | `day`, `week`, `semimonth`, `month`, `quarter`, `year`: one table per step. `:stepskip0 t` leaves out the empty ones. |
| `:match` | A tags/TODO match such as `"+work-meeting"`; only matching entries are counted. |
| `:link t`, `:indent nil`, `:level t`, `:compact t`, `:emphasize t` | Layout. |
| `:tags t`, `:timestamp t`, `:properties ("Effort")`, `:inherit-props t` | More columns. |
| `:narrow 30!`, `:narrow 30`, `:tcolumns 2` | Cut titles at 30 characters, a width line, fewer time columns. |
| `:formula %` | A column with each line's share. `:formula "$3=$2*2"` writes a `#+TBLFM:` line and works it out; a `#+TBLFM:` line already in the block is kept. |
| `:fileskip0 t`, `:hidefiles t`, `:filetitle t` | With several files. |
| `:header "text"`, `:wstart 0`, `:mstart 15` | Own first line; first day of the week and month. |
| `:lang de` | Report labels in `de`, `en`, `es`, `fr`, `nl`, `nn`, `pl`, `pt-br` or `sk`. |
| `:sort (1 . ?A)` | Sort a column within each file by text (`a`), number (`n`) or time (`t`). Uppercase reverses the order. |
| `:scope file-with-archives`, `:scope agenda-with-archives` | Include each archive file once. |
| `:formatter myreport` | Call `require('orgmode.org.dblock.clocktable').formatters.myreport` with the tables, parameters and caption. Return a list of lines. |

Set `org_clock_report_include_clocking_task = true` to include elapsed
time from running clocks up to the report boundary or the current time.
