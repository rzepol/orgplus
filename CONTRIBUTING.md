# Contributing to orgplus

By submitting a contribution, you agree to license your contribution under
the [GNU General Public License, version 3 or later](LICENSE)
(`GPL-3.0-or-later`). You keep your copyright.

For new Lua files, use `-- SPDX-License-Identifier: GPL-3.0-or-later`.
Keep existing copyright and license notices. If you incorporate third-party
material, identify its source and license, describe any changes and record
the date in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Include a regression test for a bug fix when possible. Use synthetic Org
files and credentials in examples and tests.

## Reporting a problem

For sensitive reports, follow the [security policy](SECURITY.md).

Open an issue in this repository. Include the operating system, Neovim
version, orgplus revision, minimal setup, steps to reproduce and expected
and actual results. Try to reproduce it with `bin/trial` and a small
sample file. Redact personal paths, calendar data and credentials from
logs and any relevant `:checkhealth orgplus` output.

## Development

Start with the [installation instructions](docs/setup.md). Use Make to run
the suites, Emacs for the reference comparisons and
[StyLua](https://github.com/JohnnyMorganz/StyLua) for formatting.

```sh
make test-fast                     # installation, editing and agenda smoke tests
make lint                          # Lua syntax, targeted formatting and help tags
make test                          # the suite (headless Neovim with Emacs comparisons)
ORGPLUS_TEST='pattern' make test   # tests whose name matches a Lua pattern
make test SPEC=todo_spec.lua       # use commas to select multiple files in tests/spec
make test JOBS=4                   # at most 4 files at a time (default: one per processor)
make test-serial                   # every file in one Neovim, one after another (slow)
make test-upstream                 # the suite inherited from nvim-orgmode (tests/plenary)
make check                         # both
make ci                            # both, treating pending tests as a failure
make dist                          # package the committed source at HEAD
make dist-check                    # package, extract, lint and run the quick suite
make helptags                      # refresh doc/tags after changing help tags
make bench                         # profile synthetic Org collections in fresh Neovim processes
make bench CASES=4x2500 RUNS=5 PROFILE=1  # four files, 2,500 headings each, plus a LuaJIT sampling run
make format                        # reformat with stylua (settings in stylua.toml)
make format-check                  # report files stylua would change
```

`git config core.hooksPath .githooks` makes every commit run `make check` first.

Tests run with the zone fixed to America/Chicago, on a temporary copy of
`tests/fixtures`. Tests named "vs Emacs" or "compared with Emacs" need Emacs.

Test workers share a parser prepared by the parent process. Set
`ORGPLUS_TEST_PARSER` to an absolute library path or `ORGPLUS_TEST_GRAMMAR`
to a local tree-sitter-org Git repository to run parser setup offline.
Include `doc/tags` when committing changes to the help index.

`tests/spec/parser_consistency_spec.lua` checks the same Org documents
with Tree-sitter, the exporter and the line parsers for outline operations,
calendar sync, encryption and Babel. When changing shared syntax, add an
example to the `parser_*.org` fixtures and compare the affected parsers there.

The [benchmark guide and baseline](tests/benchmark/README.md) cover plugin
startup, the first file, editing, time zone annotations and the week agenda.
Benchmarks run separately from `make check`.

## Continuous integration

The [Linux workflow](.github/workflows/ci.yml) runs on pull requests,
pushes to `master` or `main`, and manual dispatch. It has three checks.

- **Neovim 0.13.0** runs `make dist-check`. It builds the pinned parser
  from the unpacked archive and runs `make lint` and `make test-fast`.
  The quick tests need Make, Git,
  a C11 compiler, GNU date and time zone data. They work without Emacs.
- **Neovim nightly** runs the same quick tests. This job is advisory so
  changes in a development build do not block a pull request.
- **Integration** runs `make ci JOBS=4` on Arch Linux with the distribution’s
  current Neovim and Emacs. It covers the Emacs comparisons, Babel runtimes,
  document compilers, calendar and encryption tests, and the inherited
  Plenary suite. The workflow lists the packages and pins the Plenary
  revision. The OAuth tests use a local server and fake credentials.
  GnuPG generates disposable test keys. Neither needs account secrets.

For a local change, start with `make test-fast` and run the affected specs.
Use `make check` to run both suites. The project runner prints the name
and reason for pending tests when optional tools are missing. To require
all tests in a subset, use `ORGPLUS_STRICT=1 make test SPEC=plot_spec.lua`.
The upstream suite uses the `en_US.UTF-8` locale and Europe/London time.

For the full integration run, install the programs listed in the workflow.
The Typst math tests also need `@preview/mitex:0.2.7` in the package cache.
To populate it with Typst and share it across isolated test workers, run
the following in a shell with network access.

```sh
export TYPST_PACKAGE_CACHE_PATH="$HOME/.cache/typst/packages"
printf '%s\n' '#import "@preview/mitex:0.2.7": mi' | typst compile - - >/dev/null
make ci JOBS=4
```

`make lint` parses every project Lua file with Neovim, regenerates the help
index in a temporary directory and compares it with `doc/tags`. StyLua
2.7.0 checks the public `lua/orgplus` modules, the runner and setup tests.
`make format-check` reports formatting differences across the wider tree,
including existing differences outside the CI check.

## Preparing a release

Follow the [release checklist](docs/releasing.md) to review the public
snapshot, verify the source archive and test an installation before
tagging a version.

## Relation to nvim-orgmode

`lua/orgmode`, `queries`, `ftplugin`, `indent`, `syntax`, `lsp`, `doc`, `docs`
and `tests/plenary` come from [nvim-orgmode](https://github.com/nvim-orgmode/orgmode)
at commit `65eed3046dd599f20392bc8b1ec87e98f2eb492c`, under the MIT licence in
`LICENSE-nvim-orgmode`, and have been changed here since. To see what differs
from upstream, or to bring in a later upstream fix, compare against a clone at
that commit.

```sh
git clone https://github.com/nvim-orgmode/orgmode /tmp/orgmode
git -C /tmp/orgmode checkout 65eed3046dd599f20392bc8b1ec87e98f2eb492c
diff -ru /tmp/orgmode/lua/orgmode lua/orgmode | less     # local changes
```
