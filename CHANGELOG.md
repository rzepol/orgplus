# orgplus changelog

## 0.1.0-alpha.1 (unreleased)

First public preview of orgplus for Neovim 0.13 and newer. Start with
[`bin/trial`](README.md#try-it) to explore a sample file. Back up existing
Org files and try a copy before using the preview on a shared collection.

### Highlights

- Capture tasks, notes and events from any buffer. View scheduled items,
  deadlines and open tasks across files, then jump to the source.
- Edit outlines, checklists, tags, properties, repeating dates and tables.
  Track habits and time, refile entries and archive completed work.
- Display local times for appointments with time zones. Exchange iCalendar
  files or enable Google Calendar sync explicitly.
- Run source blocks through Babel and export documents or publish a site.
  Native export uses stored results by default.
- Check the installation with `:checkhealth orgplus`. The managed Org
  parser builds in Neovim’s data directory and supports offline setup.

### Switching from another setup

Disable any separate nvim-orgmode installation. The two plugins share
module names. Use `require('orgplus').setup()` once and put core settings
under `orgmode`. Earlier orgplus users can select `preset = 'extended'`
to retain the travel templates, longer TODO sequence and integrations.
Review the [migration guide](docs/migration.md) before switching.

### Preview limits

Linux is the tested platform. macOS and Windows remain unverified.
Emacs Lisp configuration stays in Emacs. Diary expressions and table
formulas support subsets of Emacs syntax. Terminal image rendering,
live calendar services and third-party extensions need separate testing.

For the history before the fork, see the
[upstream changelog](docs/changelog.org).
