# Switching to orgplus

[orgplus](../README.md) · [Installation](setup.md) · [User guides](../README.md#user-guides)

Start with [Emacs Org](#from-emacs-org), [nvim-orgmode](#from-nvim-orgmode)
or [an earlier orgplus setup](#from-earlier-orgplus-defaults).

## Try a copy first

From the checkout, run `bin/trial --copy ~/notes` with your Org directory.
The launcher prints the scratch directory and copies the top-level `*.org`
files there. It leaves subdirectories, archives, attachments and external
setup files in place. The copy stays under `.xdg-trial/` after exit.

The launcher isolates the Neovim configuration. Absolute file links and
archive destinations can still point at the originals. Check paths before
refiling, archiving, executing code or publishing. For a first comparison,
open `:Org agenda n`, check a recurring task and a deadline, and try
`:Org capture t`. Press `Esc` then `Ctrl-C` to file the task. Use `<Leader>ok`
in Normal mode to cancel a capture.

## From Emacs Org

Use the same Org files. Settings in `init.el`, hooks and installed Emacs
packages stay in Emacs. Start with file selection and TODO keywords,
then add the workflow settings you need. After [loading the plugin](setup.md#installing-and-updating),
use one setup call in `init.lua`.

```lua
require('orgplus').setup({
  org_dir = '~/notes',
  agenda_files = { 'inbox.org', 'projects/*.org' },
  notes_file = 'inbox.org',
  orgmode = {
    org_todo_keywords = { 'TODO', 'NEXT', 'WAITING', '|', 'DONE', 'CANCELLED' },
    org_log_done = 'time',
    org_log_into_drawer = 'LOGBOOK',
    org_enforce_todo_dependencies = true,
  },
})
```

`agenda_files` accepts a list of names or globs. Use `{ '**/*.org' }` to
include subdirectories or `{}` to edit individual files with an empty
agenda. The default `*.org` covers only the top level. Include your
capture file in the agenda if you want to see its tasks there.

| Emacs setting or habit | orgplus equivalent |
|---|---|
| `org-agenda-files` | `org_dir` and `agenda_files` |
| `org-default-notes-file` | `notes_file` |
| `org-todo-keywords` | `orgmode.org_todo_keywords` or `#+TODO:` in a file |
| `org-capture-templates` | `orgmode.org_capture_templates` using [Lua templates](capture.md) |
| `org-agenda-custom-commands` | `orgmode.org_agenda_custom_commands`. The built-in `n` combines the week and TODO list. |
| `org-agenda` / `org-capture` | `<Leader>oa` / `<Leader>oc` |
| `C-c C-t` | `<Leader>oT` or `t` in the agenda |
| `C-c C-s` / `C-c C-d` | `<Leader>ois` / `<Leader>oid` |
| `C-c C-c` in capture | `Esc` then `Ctrl-C` |

A file can supply its own keyword sequence, for example
`#+TODO: TODO NEXT WAITING | DONE CANCELLED`. Check these before editing
states. An undeclared keyword such as `WAITING` is treated as title text.
The default task template inserts `TODO`. If your first open state uses a
different name, change the `t` template too.

### Compatibility and limits

- Repeating events without a TODO keyword appear on each occurrence.
  An event nested under an older event appears on its own day. Rescheduling
  keeps the order of scheduling and deadline fields on the planning line.
- [Time zones](calendar.md) use `TIMEZONE` and `TIMEZONE_END` properties.
  To treat all times as local, set `orgmode.org_use_timezone_property = false`.
  Clock-change holidays use historical rules for each year.
- [Diary expressions](agenda.md#diary-style-entries-and-timestamps) and
  [spreadsheet formulas](tables.md#formula-reference) support subsets of
  Emacs syntax. Symbolic Calc, Lisp table formulas and arbitrary Lisp
  configuration are outside that scope. Capture expressions use Lua.
  Running an Emacs Lisp source block through [Babel](babel.md) requires Emacs.
- [Export](export.md) supports common Org options. Compare a representative
  document before replacing a publishing workflow. Review includes, output
  paths and custom filters.
- [Google Calendar](calendar.md#google-calendar) is optional. Fetch defaults
  to one child per occurrence. Series mode, exceptions and incremental sync
  have separate options. Use a test calendar and review `:OrgplusGcalFetch dry`
  before allowing writes. A fetch can update entries across agenda files.

When sharing files across editors, save and close one copy before editing
another. [Disk monitoring](setup.md#files-that-change-on-disk) can reload
unmodified buffers and report conflicts. It does not merge edits.

## From nvim-orgmode

1. Remove the upstream plugin from your active configuration, including
   any dependency that loads it. Both plugins provide `require('orgmode')`,
   Org queries and filetype plugins. Restart Neovim after switching.
2. [Load orgplus](setup.md#installing-and-updating) and replace the old
   `require('orgmode').setup(...)` call. Move file paths to the top level
   and place the other core options under `orgmode`.
3. Run `:checkhealth orgplus` and press `g?` in an Org file and in the
   agenda. Check integrations that use upstream internals individually.

For example, a setup with two files, a daily agenda and a custom prefix
can use the following configuration.

```lua
require('orgplus').setup({
  org_dir = '~/org',
  agenda_files = { 'work.org', 'home.org' },
  notes_file = 'home.org',
  orgmode = {
    org_agenda_span = 'day',
    mappings = { prefix = '<Leader>x' },
  },
})
```

In this example `<Leader>xa` opens the agenda and `<Leader>xc` opens
capture. Existing global mappings take precedence. The commands
`:Org agenda n` and `:Org capture t` also work without a prefix.

Most core option names carry over. The preset supplies capture keys
`t`, `n` and `e` and agenda command `n`. Explicit settings override preset
values. Set `orgmode.org_log_done = 'time'` to keep writing `CLOSED:`
timestamps. Check [parser selection](setup.md#org-parser-and-offline-installation)
if you already manage an Org parser elsewhere.

## From earlier orgplus defaults

Add `preset = 'extended'` to your existing setup call and restart Neovim.
Keep your current file paths and any explicit feature settings.

| Setting | Default | Extended |
|---|---|---|
| Open states | TODO | NEXT, TODO, WAITING, SOMEDAY, WORKING, DELEGATED |
| Closed states | DONE | DONE, CANCELLED |
| Capture | `t` task, `n` note, `e` event | `t` single time, `T` time range, `F` flight |
| Logging | No automatic state log or reschedule note | State changes in LOGBOOK and a note on rescheduling |
| Task dependencies | Off | Enforced |
| Agenda | Core sorting | Urgency sorting and filtering of past events |
| Splits | Horizontal | Vertical |
| Headline colours, bullets, word wrapping | Off | On |
| Holidays, disk monitoring, Google Calendar | Off | On |

To keep the extended task workflow while leaving integrations disabled,
use explicit overrides.

```lua
require('orgplus').setup({
  preset = 'extended',
  org_dir = '~/org',
  gcal = false,
  disk = false,
  holidays = false,
})
```

Both presets support the combined agenda (`n`), display local times beside
zoned timestamps and use the same file selection rules. See the
[setup options](setup.md#using-it-from-your-own-config) and
[preset definitions](../lua/orgmode/config/preset.lua) for details.
