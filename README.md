# orgplus

**Org mode for Neovim 0.13 and newer.** Keep notes, tasks and appointments
in plain-text `.org` files. Capture a thought from any buffer, plan the week
across multiple files, and jump from an agenda item to its original heading.

You can start with an empty directory or use files you already edit in
Emacs. orgplus also supports time zones, clocking, tables, source blocks,
document export and optional Google Calendar sync.

**Project origins.** orgplus is an independent fork of
[nvim-orgmode](https://github.com/nvim-orgmode/orgmode). Thank you to
Kristijan Husak and the nvim-orgmode contributors for the editor, agenda
and capture system that orgplus builds on.

**AI disclosure.** We used AI extensively to develop orgplus, including
writing code, tests and documentation for this fork.

**Preview status.** See the [changelog](CHANGELOG.md) for compatibility
limits. Try a copy of your files before switching an existing workflow.

[Try it](#try-it) · [Install](#install) · [User guides](#user-guides) · [Migration](docs/migration.md) · [License](#license)

![Neovim showing two open tasks in the agenda above their Org headings, tags and picnic checklist](docs/agenda.png)

*Run `:Org agenda t` to see all open tasks, as shown above.*

## Try it

From a checkout or unpacked source archive, run the following command
with Neovim 0.13+ on your path.
First use needs Git, a C11 compiler and GitHub access to build the Org
parser unless a compatible parser is already available.
[Offline setup](docs/setup.md#org-parser-and-offline-installation) is also available.

```sh
bin/trial
```

The trial opens a fresh copy of [Weekend plans](trial/example.org) with
an isolated Neovim configuration. It uses **Space** as the leader key.

1. On **Plan a picnic**, press `Tab` to unfold the checklist. Move to
   **Pack a blanket** and press `Ctrl-Space` to check it off. Save with `:write`.
2. Run `:Org capture t` and type `Bring sunscreen`. Press `Esc`, then
   `Ctrl-C` to save. Confirm creation of `refile.org` if prompted.
3. Run `:Org agenda n` to see the week and your open tasks. Move to the
   new task and press `Enter` to visit its heading. Press `g?` for more keys.

To try your own files, `bin/trial --copy DIR` copies the top-level `*.org`
files into `.xdg-trial/`. Copies remain there after exit. **`bin/trial DIR`
edits the originals.**

## Install

orgplus includes its own `orgmode` modules and parser queries. Disable
any separate nvim-orgmode installation and restart Neovim when switching.

For a checkout or unpacked release, point `init.lua` at the directory
containing `lua/` and call setup once.

```lua
vim.opt.rtp:prepend(vim.fn.expand('~/src/orgplus'))
require('orgplus').setup()
```

Run `:checkhealth orgplus` to see the version and verify the installation.
Open any `.org` file to edit it. The default agenda reads `~/org/*.org`, and captures
go to `~/org/refile.org`. To use a different directory, replace the
setup call with `require('orgplus').setup({ org_dir = '~/notes' })`.

See [installation and configuration](docs/setup.md) for `vim.pack`,
parser options, file selection and keybindings. Linux is the primary
tested platform. macOS and Windows remain unverified.

## Everyday keys

`<Leader>` is the backslash key unless you set `mapleader`. These keys
use the default preset. Existing global shortcuts are preserved.

| In | Keys | Action |
|---|---|---|
| Any buffer | `<Leader>oc` | Capture a task (`t`), note (`n`) or event (`e`) |
| Any buffer | `<Leader>oa` | Choose the week (`a`), all open tasks (`t`) or both (`n`) |
| Org file | `Tab` / `Shift-Tab` | Cycle one heading or the whole outline |
| Org file or agenda | `<Leader>oT` | Change the TODO state |
| Org file or agenda | `<Leader>ois` / `<Leader>oid` | Schedule a task or set a deadline |
| Agenda | `Enter` / `r` / `q` | Visit the source, refresh or quit |
| Org file or agenda | `g?` | Show the configured keys |

## User guides

| Start here | What you'll find |
|---|---|
| [Setup and keys](docs/setup.md) | Installation, offline use, configuration and shortcuts |
| [Switching to orgplus](docs/migration.md) | Emacs Org compatibility, nvim-orgmode settings and previous orgplus defaults |
| [Editing](docs/editing.md) | Outlines, checklists, tags, properties, dates and previews |
| [Capture and filing](docs/capture.md) | Templates, refiling, archiving and travel events |
| [Tasks and agenda](docs/agenda.md) | Views, dependencies, habits, time tracking and reports |
| [Calendars](docs/calendar.md) | Local time display, holidays and Google Calendar |
| [Tables](docs/tables.md) | Spreadsheets, formulas and plotting |
| [Links and files](docs/files.md) | Attachments, encryption, feeds and org-protocol |
| [Babel](docs/babel.md) | Running source blocks, sessions and results |
| [Export and publishing](docs/export.md) | Document formats, citations, websites and iCalendar |

Use `:help org` for the overview, `:help org-quickstart` for first steps,
or `:Org help` for the [tutorial](docs/tutorial.org) and guide index.

Review code before running source blocks or following shell links.
Both can run commands with your permissions. Native export uses stored
results by default. See [security and privacy](SECURITY.md) for handling
untrusted documents and reporting security problems.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for reporting issues, running
tests and comparing the fork with upstream.

## License

[GNU GPL version 3 or later](LICENSE). The original nvim-orgmode code
retains its [MIT notice](LICENSE-nvim-orgmode). See
[third-party notices](THIRD_PARTY_NOTICES.md) for credits and source history.
