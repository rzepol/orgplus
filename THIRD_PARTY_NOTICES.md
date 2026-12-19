# Third-party notices

The [GNU General Public License, version 3 or later](LICENSE)
(`GPL-3.0-or-later`) covers orgplus as a whole. The notices below identify
the original sources and the terms that accompany them.

## nvim-orgmode

Copyright (c) 2021 Kristijan Husak

The fork is based on [nvim-orgmode at 65eed3046dd599f20392bc8b1ec87e98f2eb492c](https://github.com/nvim-orgmode/orgmode/tree/65eed3046dd599f20392bc8b1ec87e98f2eb492c).
The [original MIT license and permission notice](LICENSE-nvim-orgmode)
remain in this distribution.

The orgplus contributors incorporated the upstream tree on 2026-12-02
and subsequently modified the editor, agenda, runtime files, documentation
and tests. Upstream material appears in `lua/orgmode/`, `ftplugin/`, `indent/`,
`lsp/`, `queries/`, `syntax/`, `doc/`, `docs/` and `tests/plenary/`.

### Colour utilities

[`lua/orgmode/colors/colors.lua`](lua/orgmode/colors/colors.lua) comes through
nvim-orgmode and retains the original MIT/X notice for
[Sputnik's colour library](http://sputnik.freewisdom.org/lib/colors/).
Copyright (c) 2008 Yuri Takhteyev. Markus Fleck-Graffe contributed
`rgb_to_hsl()`.

## GNU Emacs

The following material comes from [GNU Emacs](https://www.gnu.org/software/emacs/).
The source files are under the GNU General Public License, version 3 or
later. The dates below record changes by the orgplus contributors.

| orgplus file | Emacs source under `lisp/` | Changes |
|---|---|---|
| [Babel wrappers](lua/orgmode/babel/wrappers.lua) | `org/ob-python.el`, `org/ob-lua.el`, `org/ob-perl.el`, `org/ob-ruby.el`, `org/ob-js.el` | Embedded the result wrappers as Lua strings on 2026-12-14. |
| [Astronomical holidays](lua/orgmode/agenda/holidays_astro.lua) | `calendar/solar.el`, `calendar/lunar.el`, `calendar/cal-china.el`, `calendar/cal-bahai.el` | Translated the calculations into Lua on 2026-11-30 and updated the integration on 2026-12-09. |
| [Export entities](lua/orgmode/export/entities.lua) | `org/org-entities.el` | Generated a Lua lookup table on 2026-12-14 and updated the character mappings on 2026-12-15. |
| [HTML export](lua/orgmode/export/html.lua) | `org/ox-html.el` | Included matching rules from the default stylesheet in the orgplus stylesheet on 2026-12-14. |

### Original copyright notices

| Source files | Copyright |
|---|---|
| `ob-python.el`, `ob-perl.el`, `ob-ruby.el` | Copyright (C) 2009-2026 Free Software Foundation, Inc. |
| `ob-js.el`, `org-entities.el` | Copyright (C) 2010-2026 Free Software Foundation, Inc. |
| `ob-lua.el` | Copyright (C) 2014, 2016-2026 Free Software Foundation, Inc. |
| `solar.el`, `lunar.el` | Copyright (C) 1992-1993, 1995, 1997, 2001-2026 Free Software Foundation, Inc. |
| `cal-china.el` | Copyright (C) 1995, 1997, 2001-2026 Free Software Foundation, Inc. |
| `cal-bahai.el` | Copyright (C) 2001-2026 Free Software Foundation, Inc. |
| `ox-html.el` | Copyright (C) 2011-2026 Free Software Foundation, Inc. |

GNU Emacs is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY, without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
[GNU General Public License](LICENSE) for details.
