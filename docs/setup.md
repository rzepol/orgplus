# Installation and configuration

[orgplus](../README.md) · [User guides](../README.md#user-guides)

Use Neovim 0.13 or newer. Linux is the primary test platform.
Run `:checkhealth orgplus` if the parser or a shortcut is missing.

[Trying it](#trying-it) · [Installing and updating](#installing-and-updating) · [Offline setup](#org-parser-and-offline-installation) · [Using it from your own config](#using-it-from-your-own-config) · [Keys and help](#keys-and-help) · [Files that change on disk](#files-that-change-on-disk)

## Trying it

```sh
bin/trial                 # a sample file with tasks and keyboard shortcuts
bin/trial --copy          # scratch copy of *.org from ~/org
bin/trial --copy DIR      # scratch copy of *.org from DIR
bin/trial DIR             # edit the original files in DIR
ORGPLUS_PRESET=extended bin/trial  # travel, calendars and more TODO states
```

The launcher uses an isolated Neovim config and data directories under
`.xdg-trial/`. Each sample or copy gets a fresh directory. Copies **remain
on disk** after exit. With `--copy` the launcher prints the location.
Check [file references](migration.md#try-a-copy-first) before archiving or
publishing from a copy.

## Installing and updating

Disable any separate nvim-orgmode installation and restart Neovim. Both
plugins provide the same `orgmode` modules, filetype plugins and queries.

**From a checkout or source archive**, put the directory on Neovim's
runtime path before calling setup. For an archive, extract it first.
Adjust the example path to the directory containing `lua/` and `doc/`.

```lua
vim.opt.rtp:prepend(vim.fn.expand('~/src/orgplus'))
```

**With Neovim's package manager**, use your clone URL as the source.
This example reads it from the `ORGPLUS_REPOSITORY` environment variable.

```lua
vim.pack.add({ { src = assert(vim.env.ORGPLUS_REPOSITORY), name = 'nvim_org' } })
```

Choose one method and call `require('orgplus').setup()` once.
For an archive, extract a new version into a separate directory and
update the path. For a checkout, update the clone with Git. For the package, use
`:packupdate nvim_org` and review the changes before writing the update
buffer. Restart Neovim after updating. Use `:checkhealth orgplus` to
confirm the version and plugin directory. Review the
[changelog](../CHANGELOG.md) for migration notes.

### Org parser and offline installation

A new build requires Git, a C11 compiler and access to GitHub or a local
grammar repository. See also `:help orgplus-parser`.

First setup reuses an available Org parser or fetches
[tree-sitter-org 2.1.0](https://github.com/nvim-orgmode/tree-sitter-org/tree/500fef8b0793cb533484dd51e61abce4856b30fb)
at the pinned commit and builds it. New builds go under
`stdpath('data')/orgplus/parser/<commit>/org.so`. The checkout can be
read-only. A matching parser and lock file from an older checkout still
work. New installations leave both files alone.

An already loaded language stays active for the session. Otherwise orgplus
tries an explicit `parser.path` first, then its pinned build, then a parser
on the runtime path. External parsers are maintained by their provider.
Use a trusted binary built for your platform and Neovim's Tree-sitter ABI.

For **offline use**, choose one of these setup calls.

```lua
-- Use a prebuilt library. No Git or compiler is needed.
require('orgplus').setup({ parser = { path = '~/parsers/org.so' } })

-- Build from a local Git repository containing the pinned commit.
require('orgplus').setup({ parser = { source = '~/src/tree-sitter-org' } })

-- Only reuse an installed parser. Setup reports an error if none is present.
require('orgplus').setup({ parser = { auto_install = false } })
```

To build or repair the managed parser explicitly, run
`:lua require('orgplus').install_parser()`. This works before setup, including
after a failed start. Pass `{ source = '~/src/tree-sitter-org' }` for a local
build. Set `CC` to a compiler executable to override compiler selection.
Restart if a parser was already loaded. Run `:checkhealth orgplus` to see
which parser is in use. The health check never installs anything.

## Using it from your own config

After loading the plugin, call setup once. It also configures the bundled
Org engine. All options are optional.

```lua
require('orgplus').setup()
```

Open any `.org` file. By default the agenda reads `~/org/*.org` and captures
go to `~/org/refile.org`. Setup leaves the directory untouched. The default
workflow uses `TODO` and `DONE`, horizontal splits, and three capture templates
for tasks (`t`), notes (`n`) and events (`e`).

Named time zones use the system zone database. Calendar sync needs `curl`
and service accounts also need `openssl`. Other tools depend on the
features you use. Run `:checkhealth orgplus` for a list.

See [migration](migration.md) for existing Emacs, nvim-orgmode and orgplus configurations.

To choose individual features, pass a table to the same setup call.

```lua
require('orgplus').setup({
  org_dir = '~/notes',
  agenda_files = { 'inbox.org', 'work/*.org' },
  holidays = true,
  disk = { interval = 30 },
  orgmode = { org_tags_column = -90, mappings = { prefix = '<Leader>x' } },
})
```

| Option | Default | Meaning |
|---|---|---|
| `preset` | `'default'` | See the [extended preset](migration.md#from-earlier-orgplus-defaults) for more TODO states and travel templates. |
| `parser` | `{}` | See [parser options](#org-parser-and-offline-installation). Automatic installation is enabled by default. |
| `zoneinfo_dir` | `TZDIR` or `/usr/share/zoneinfo` | Directory of TZif files for named time zones. |
| `org_dir` | `'~/org'` | Directory holding the Org files. |
| `agenda_files` | `{ '*.org' }` | Names or patterns relative to `org_dir`, or absolute paths. Use `{}` for an empty agenda file list. |
| `notes_file` | see below | Capture destination, relative to `org_dir` or absolute. |
| `orgmode` | `{}` | Core options that override the preset. See `:help orgmode-configuration`. |
| `calendar_id` | none | Default Google calendar for travel captures and pushes. |
| `gcal` | `false` | `true` or a table with `credentials_file`, `token_file`, `files` and other sync options. |
| `holidays` | `false` | `true` or a table with `categories`, `extra` and `zone`. |
| `disk` | `false` | `true` or a table with `interval`, `notify` and conflict options. |
| `zones` | built-in list | Zones offered first in travel templates. |
| `capture_calendar` | `true` | Use the calendar picker for travel templates. |
| `pdf_viewer` | detected | PDF viewer name or command such as `{ 'zathura', '-P', '{page}', '{file}' }`. |
| `numbering` | `false` | Numbers before heading titles. See [document structure](editing.md#document-structure). |
| `bullets` | `false` | Show bullets in place of stars. Use `true` for `◉ ○ ✸ ✿` or supply a list. |
| `linebreak` | `false` | Wrap between words and indent continuation lines when wrapping is on. |
| `inline_tasks` | `true` | Headings with 15 or more stars are inline tasks. |
| `annotate` | `true` | Show local time beside zoned timestamps. |
| `headline_colors` | `false` | Use `true` for Emacs colours or supply a list of colours by level. |
| `highlights` | `{}` | Extra highlight groups to keep across colourscheme changes. |

Without `notes_file`, capture uses the first agenda entry if it names a
specific file. A pattern, omitted list or empty list falls back to `refile.org`.
The core override `orgmode.org_default_notes_file` takes precedence.
See `lua/orgmode/config/preset.lua` for the settings in each preset.

## Keys and help

`:help org` is the overview: keys, commands and setup. `g?` in an org buffer
or in the agenda groups the available keys by purpose. Existing global
shortcuts are preserved. Change `orgmode.mappings.prefix` to move the prefix
or set `orgmode.mappings.disable_all = true` to skip the plugin's mappings,
markup text objects and date abbreviations.

Entry actions use the same prefix in Org files and the agenda. Google
Calendar keys require `gcal`. The conflict key requires `disk`.

| Key | Action | Older key, still works |
|---|---|---|
| `<Leader>oT` | Change TODO state | `cit` (agenda: `t`) |
| `<Leader>oP` | Previous TODO state | `ciT` |
| `<Leader>o+` / `<Leader>o-` | Raise / lower priority | `ciR` / `cir` (agenda: `+` / `-`) |
| `<Leader>odd` | Change the date at the cursor | `cid` |
| `<Leader>ogp` / `<Leader>ogd` / `<Leader>ogx` | Google: push / dry run / delete | |
| `<Leader>ogf` | Google: fetch | |
| `<Leader>ogl` | Google: log in | |
| `<Leader>oC` | List Syncthing conflict copies | |
| `<Leader>oxp` / `<Leader>oxP` | Set / delete a property of the entry | |

Keys that work like Vim's own motions and edits (`<Tab>`, `<<`, `>>`,
`<C-a>`, `<C-Space>`, …) and the agenda's single letters are not under the
prefix.

Going to an entry from the agenda (`<CR>`, `<Tab>`) opens all of its folds;
`orgmode = { org_agenda_show_subtree_on_jump = false }` opens only as far as
its heading.

`<Leader>oa` then `n` opens the agenda with the list of all TODO entries below
it, as Emacs's built-in "Agenda and all TODOs" command does. The view keys
(`vd`, `vw`, `f`, `b`, …) act on the block the cursor is in.

## Files that change on disk

Set `disk = true` or pass a `disk` options table to enable the watcher
and `:OrgplusConflicts`.

Orgplus tracks the last read or write of an Org buffer even when automatic
polling is disabled. It checks the full modification time, file size, device
and inode. This catches a sync tool replacing a file and preserving its
timestamp. An in-place edit that preserves all four can go undetected.

- On focus, buffer entry and every `disk.interval` seconds, the watcher
  reloads changed files whose buffers have no unsaved edits.
- Clock resolution, feeds and calendar fetches leave a previously modified
  buffer unsaved. If the file changes while the command is running, check
  both versions before retrying. The agenda's save-all command skips
  conflicting buffers and reports them. Manual writes use Neovim's usual
  checks.
- If the source changes while refiling or archiving to another file, the
  destination may already contain a copy. Check both files before retrying
  to avoid duplicates. These checks do not lock files against other editors.
- `:OrgplusConflicts` lists Syncthing conflict copies of org files in the
  quickfix list. A warning is shown once at start if any exist.
