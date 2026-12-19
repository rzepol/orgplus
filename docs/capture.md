# Capture, refile and archive

[orgplus](../README.md) · [User guides](../README.md#user-guides)

Use `<Leader>oc` to choose a template from any buffer. To capture a task
with the default preset, run `:Org capture t`, type the title, press `Esc`
and then `Ctrl-C` in Normal mode. Confirm creation if prompted. Use
`<Leader>ok` in Normal mode to cancel or `<Leader>or` to choose another
destination. [Setup](setup.md) explains how the default target is selected.

[Capture templates](#capture-templates) · [Travel templates](#travel-templates) · [Refiling](#refiling) · [Archiving](#archiving)

## Capture templates

Use `<Leader>oc`, then `t` for a TODO, `n` for a timestamped note with
the selected text, or `e` for an event with an active timestamp.

For a journal template, put the following settings in your setup call.
Run `:Org capture j` to insert a timestamp and start typing at `%?`.

```lua
require('orgplus').setup({
  orgmode = {
    org_capture_templates = {
      j = { description = 'Journal', template = '* %U %?\n  %i', target = '~/org/journal.org' },
    },
  },
})
```

Use trusted templates. Expressions in `%(...)` execute Lua.

### Template placeholders

| In a template | Stands for |
|---|---|
| `%i` | The text that was selected when the capture key was pressed. What is before `%i` on its line (indentation, `> `) is put before every line of that text. |
| `%c` | What was last yanked or deleted. |
| `%l` | A link to the place the capture began at (the same as `%a`). |
| `%\1`, `%\2` | What was typed at the first, second `%^{...}` prompt. |

### Template options

Set options in the template’s `properties` table.

```lua
n = { description = 'Note', template = '* %?\n  %i', properties = { immediate_finish = true, jump_to_captured = true } }
```

- `immediate_finish` files the entry at once, without showing the capture window.
- `time_prompt` asks for a date first; `%t`, `%T`, `%u`, `%U` and a date
  tree then use that date instead of now.
- `kill_buffer` closes the buffer of the target file again when the capture
  was what opened it.
- `jump_to_captured` goes to the entry in its file after it is filed.
- `clock_in` clocks the new entry from the moment the capture opens. The
  clock line is written when the entry is filed and is closed then. A clock
  running in another entry is stopped when the capture opens, as in Emacs.
- `clock_keep` leaves that clock running in the filed entry.
- `clock_resume` starts the interrupted clock again when the capture ends
  (also when it is abandoned). `clock_keep` wins over it.

`%A` is `%a` after asking for the description of the link.

A template can be offered only in some places (Emacs:
`org-capture-templates-contexts`):

```lua
orgmode = {
  org_capture_templates_contexts = {
    b = { { in_file = '\\.bib$' }, { in_mode = 'tex' } },  -- either rule is enough
    j = { not_in_mode = 'gitcommit' },
  },
},
```

A rule may name `in_file`, `not_in_file`, `in_buffer`, `not_in_buffer`,
`in_mode`, `not_in_mode` (Vim patterns against the file path, the buffer
name and the filetype where the capture began) and `when` (a function). All
conditions of one rule must hold; a rule may also be a function. A template
without rules is always offered. Set `template` in a rule to show and open
another template on that menu key. For example,
`j = { { in_mode = 'tex', template = 'bj' }, { not_in_mode = 'tex' } }`
opens `bj` in TeX buffers and `j` elsewhere. The first matching rule wins.

Selecting a closed fold selects all of it, so `%i` then holds the whole entry.

A template can capture something other than an entry, with `type`:

```lua
s = { description = 'Shopping', type = 'checkitem', target = '~/org/lists.org', headline = 'Shopping' },
l = { description = 'Log line', type = 'table-line', template = '| %U | %? |', target = '~/org/log.org', headline = 'Log' },
```

| `type` | What is captured, and where it goes |
|---|---|
| `'item'` | A list item, at the end of the first list under the target heading (`prepend = true`: at its start). Default template `- %?`. |
| `'checkitem'` | The same with a checkbox. Default template `- [ ] %?`. |
| `'table-line'` | A line at the end of the first table under the target (`prepend = true`: below its first rule). The table is realigned. |
| `'plain'` | Text, after the text of the target (`prepend = true`: before it). |

Without a list or table under the target, the text goes after the target's
own text, before its child entries.

## Travel templates

The `extended` preset replaces the default templates with three that prompt for the date,
times and zone (with completion): `t` (single time), `T` (time range) and `F`
(flight, two zones).

The start date is picked in nvim-orgmode's calendar window, the one the date
commands use: move to a day and press `<CR>`, and the time is asked for next.
Pressing `t` in the calendar sets the time there instead; `i` types a date;
`q` or `<Esc>` cancels. The date and time are in the zone just entered.

With `capture_calendar = false` in `require('orgplus').setup` the start is typed instead, as a date
followed by `HH:MM`:

| Typed | Meaning |
|---|---|
| `20:00` | today |
| `tomorrow 20:00`, `+3 20:00` | tomorrow, in three days |
| `fri 20:00` | the next Friday, today included |
| `12-05 20:00`, `12/5 20:00` | that day this year, or next year if it has passed |
| `2027-12-05 20:00` | an exact date, any year |

## Refiling

Use `<Leader>or` on a heading or agenda entry to move its subtree.
Choose a file or a destination heading in the prompt. Use `<Leader>oR`
to copy the subtree and keep the original. Moving a subtree between
files can write both files. See [file changes on disk](setup.md#files-that-change-on-disk).

## Archiving

`<Leader>o$` archives the entry at the cursor. Where it goes is the archive
location, `FILE::HEADING`:

| Location | Where the entry goes |
|---|---|
| `%s_archive::` (the default) | The end of the file named like this one with `_archive` added. |
| `::* Archive` | Below the heading `* Archive` of this file, which is made at the end when missing. |
| `archive.org::* From %s` | Below that heading of another file; `%s` is this file's name. |
| `%s_archive::datetree/` | In a date tree (year, month, day), by the day the entry was closed, or today. |
| `%s_archive::datetree/* Done` | Below a heading `Done` of that day. |

The location is the entry's `ARCHIVE` property (or that of an entry above
it), else the first `#+ARCHIVE:` line of the file, else
`org_archive_location`. The archive may be any file, not only one ending in
`.org`. All of these are compared with Emacs in the tests.

Set `org_archive_reversed_order = true` to put new entries before earlier
ones. `org_archive_mark_done = true` changes the archived entry's open
keyword to the first done keyword. You can also specify a done keyword
such as `'FINISHED'`. The original keyword stays in `ARCHIVE_TODO`.
This state change applies to archive locations, leaving children and
sibling archiving unchanged.

Refile offers open, unarchived headings in agenda files by default.
To change the list, set these options inside `orgmode`.

```lua
org_refile_targets = {
  { file = 'agenda', maxlevel = 2 },
  { file = 'current', level = 3, tag = 'project' },
  { files = { '~/notes/work.org', '~/notes/home.org' }, todo = 'TODO', regexp = '^Inbox' },
},
org_refile_use_cache = true,
```

A heading must satisfy every condition in at least one rule. `regexp`
matches the title with Vim syntax. File roots remain available.
Completion and typed destinations use the same filters. The optional
cache refreshes when the file or rules change.

When archiving, refiling or capturing into another file, save any pending
edits in the destination first. The operation stops if the destination
has unsaved changes or the write fails. The source entry stays in place.
If a capture fails while closing its window, it reopens for another try.
Finish captures before exiting Neovim, since a window cannot reopen during
shutdown.

`<Leader>oxA` moves the entry below an entry `Archive` beside it, tagged
`ARCHIVE` and made when missing (Emacs: `C-c C-x A`).

One difference from Emacs: when the entry stands right after the heading it
is archived under, Emacs removes its own copy and archives nothing; here the
entry is archived.
