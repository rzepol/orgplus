# Babel and source blocks

[orgplus](../README.md) · [User guides](../README.md#user-guides)

Source blocks run with your account’s permissions. Review the code and
header arguments, including references to other blocks, before approving
execution. [Export](export.md) uses stored results by default.

## Evaluating source blocks

`<Leader>obe` evaluates the source block at the cursor and writes what it
produced below it, as Emacs does with `C-c C-c`:

```org
#+name: stock
| item  | qty |
|-------+-----|
| nuts  |   3 |
| bolts |   5 |

#+begin_src python :var t=stock
return sum(row[1] for row in t)
#+end_src

#+RESULTS:
: 8
```

**You are asked before any block runs**, because a block is a program with
your rights. `org_confirm_babel_evaluate = false` under `orgmode = { ... }`
turns the question off; a function `(lang, body)` can decide per block.

| Key | Action |
|---|---|
| `<Leader>obe` | Evaluate the block, `#+CALL:` line or inline code at the cursor. `<C-Space>` does the same on the first or last line of a block, a call or a `#+RESULTS:` line. |
| `<Leader>oba` | Run the block, call or inline expression at the cursor in the background. |
| `<Leader>obc` | Cancel background Babel jobs started in this buffer. |
| `<Leader>obb` / `<Leader>obs` | Evaluate every block of the file / of the entry. |
| `<Leader>obk` / `<Leader>obK` | Delete the result of the block / of every block. |
| `<Leader>obn` / `<Leader>obp` | Next / previous block. |
| `<Leader>obg` / `<Leader>obr` | Go to a block by name / to the result of the block. |
| `<Leader>obv` | Show the block as it would run, noweb references filled in. |
| `<Leader>obx` | End the sessions (`:session`). |

## Languages and header arguments

Supported languages include shell scripts (`sh`, `bash`, `zsh`, `fish`),
`python`, `ruby`, `perl`, `js`, `lua`, `C`, `C++`, `awk`, `sed`, `sqlite`,
`emacs-lisp`, `dot`, `typst` (with `:file`), `org`, `php` and `go`.
Install the interpreters or compilers you need. Add custom runners
under `orgmode` in your setup call.

```lua
orgmode = {
  org_babel_languages = {
    haskell = { command = { 'runghc' }, ext = 'hs' },     -- run a file
    upper = function(run, body) return body:upper() end,  -- or compute here
  },
}
```

Header arguments, on the block, on `#+HEADER:` lines above it, in a
`:header-args:` (or `:header-args:python:`) property of an entry above, or on
a `#+PROPERTY: header-args` line:

| Argument | Meaning |
|---|---|
| `:results` | `output` (what was printed) or `value` (what was returned); `table` `list` `scalar` `verbatim` `file`; `raw` `drawer` `code` `org` `html` `latex` `pp`; `replace` `append` `prepend` `silent` `none`. |
| `:var name=value` | A number, a `"string"`, a `'(list)`, the name of a table, list or block (`name`, `name[0,1]`, `name(arg=1)`, `file.org:name`). |
| `:dir` | Local working directory or SSH destination, e.g. `/ssh:me@lab:/srv/work`. `:mkdirp yes` creates the directory if needed. |
| `:async yes` | Run in the background with the usual evaluation keys. |
| `:file`, `:file-ext`, `:output-dir`, `:file-desc` | With `:results file`: write the result to a file and link it. |
| `:wrap` | Put the result in a block: `:wrap quote`, `:wrap src json`. |
| `:colnames`, `:rownames`, `:hlines` | How the header, first column and rules of a table variable are treated. |
| `:noweb yes` | Replace `<<name>>` by the block of that name, `<<name()>>` by its result. `:noweb-ref` gives several blocks one name. |
| `:post` | Pass the result through another block (`:post tidy(data=*this*)`). |
| `:cache yes` | Do not run again while the block is unchanged. |
| `:eval` | `no` or `never` disables execution. `query` always asks. `no-export`, `never-export` and `query-export` apply only during export. |
| `:prologue`, `:epilogue`, `:stdin`, `:cmdline` | Code before and after, input, arguments. |

A named block can be called: `#+CALL: double(n=5)` on a line of its own, or
`call_double(n=5)` and `src_python{return 1 + 1}` inside text, where the
result is written after the code as `{{{results(=2=)}}}`. Files listed in
`org_babel_library` make their named blocks callable from every file.

## Sessions

With `:session name`, blocks share one running process, so a later block
sees the variables of an earlier one. This works for the shells, Python,
Ruby, JavaScript (Node), Lua, Perl and SQLite. Sessions run until Neovim exits or
`<Leader>obx` ends them.

- **Python, Ruby, JavaScript:** the value of a block is its last
  expression (no `return`), as in Emacs. JavaScript code that uses `return`
  still works.
- **Lua:** each block is a chunk of its own, so global variables and
  functions stay and `local` ones do not.
- **Perl** keeps package variables and subroutines. Lexical `my` variables
  belong to a single block.
- **SQLite** keeps the database connection, including temporary tables
  and open transactions. Use another session name to change `:db`.
- Other languages run in a separate process with a warning.

## Background execution

Use `<Leader>oba` once or add `:async yes` to a
block. You can switch buffers or edit unrelated text. Changing the block,
its inherited headers or its result discards the pending reply. If any block
in a file or entry requests background execution, the whole command runs
in order. Editing that buffer during the batch discards its pending results.
Concurrent requests to a busy session are rejected. Custom Lua functions
still run inside Neovim.

`org_babel_timeout` limits execution in seconds. Cancelling a running session
block or hitting its timeout ends that session. Unloading the buffer cancels
its background jobs. Cancellation cannot undo side effects of code already run.

## SSH directories

`:dir /ssh:me@lab:/srv/work` and `:dir me@lab:/srv/work`
run the interpreter over SSH. The confirmation prompt names the destination.
SSH uses batch mode, so set up authentication and host trust first. The host
needs a POSIX shell, the interpreter and `mktemp` for temporary scripts or
values. Quote paths containing spaces.

```org
#+begin_src sh :dir "/ssh:me@lab:/srv/my project" :async yes :results output
pwd
#+end_src
```

Remote text results work with shells, Python (`python3`), Ruby, Perl, Lua,
JavaScript, SQLite, awk, sed, PHP, Go and Emacs Lisp. Remote sessions work
with shells and SQLite and are separate for each destination directory.
Remote `:file` results, C/C++ builds and custom runners are unsupported.
Stopping the SSH client cannot guarantee that remote children have exited.

## Differences from Emacs

The tests compare output with Emacs for shells, Python, Ruby, Perl,
JavaScript, Lua, awk, sed and Emacs Lisp. Some results differ.

- **Cached results:** the hash after `#+RESULTS` is not the one Emacs
  computes, so each editor runs a cached block once after the other.
- **Tables:** a `|` in a cell is written as `\vert{}`; Emacs lets it split
  the cell.
- **C and C++:** `stdio.h` (or `iostream`) is included when the block has no
  `#include`; Emacs needs `:includes`.
- **Long output:** the empty line after a `#+end_example` result is kept;
  Emacs removes it.
