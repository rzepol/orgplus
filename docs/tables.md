# Tables and spreadsheets

[orgplus](../README.md) · [User guides](../README.md#user-guides)

Start a line with `|` and type the first cell. Use `Tab` to move through
the cells. See [Babel](babel.md) for passing a table to a source block.

[Tables](#tables) · [Plotting](#plotting) · [Formulas](#formulas) · [Formula reference](#formula-reference)

## Tables

Rows and columns of the table at the cursor, as in Emacs. Each has an Alt
key, which is Emacs's own, and a key under the prefix for terminals that do
not pass Alt with arrows.

| Key | Action |
|---|---|
| `<Tab>` / `<S-Tab>` in normal mode | Move to the next or previous field and align the table. Tab in the last field adds a row. |
| `<M-Left>` / `<M-Right>`, `<Leader>o\|h` / `<Leader>o\|l` | Move the column left / right. |
| `<M-Up>` / `<M-Down>`, `<Leader>o\|k` / `<Leader>o\|j` | Move the row up / down. |
| `<M-S-Left>`, `<Leader>o\|dc` | Delete the column. |
| `<M-S-Right>`, `<Leader>o\|ic` | Insert a column to the left. |
| `<M-S-Up>`, `<Leader>o\|dr` | Delete the row. |
| `<M-S-Down>`, `<Leader>o\|ir` | Insert a row above. |
| `<Leader>o\|-` | Insert a rule below the row. |
| `<Leader>o^` | Sort the rows between the rules above and below, by the column of the cursor: `a` text, `n` number, `t` time; a capital reverses. |
| `<Leader>o\|I` | Insert a file as a table at the cursor: `.csv` (quoted fields understood), `.tsv`, or columns separated by blanks. |
| `<Leader>o\|E` | Write CSV (`.csv`), Org (`.org`), HTML (`.html`), LaTeX (`.tex`) or Texinfo (`.texi`). Other extensions default to tab-separated text. |
| `<Leader>o\|\|` | Make a table: from the selected lines (split at tabs, else commas, else blanks), or an empty one of a size asked for (`5x2`: columns by rows). |

Set the entry properties `TABLE_EXPORT_FILE` and `TABLE_EXPORT_FORMAT` to
reuse a destination and format. For example, `orgtbl-to-latex` writes a
`tabular` fragment. HTML and Texinfo similarly export just the table.
The tests compare all six output formats with Emacs.

A column is aligned to the right when at least half of its filled cells are
numbers, otherwise to the left. A row of cookies overrides that: `<l>`,
`<c>` and `<r>` for left, centre and right (a width may follow, as in
`<r10>`).

A column with a width cookie can be shown at that width (Emacs: `C-c TAB`).
Nothing in the file changes; the rest of each field is hidden behind `…`:

| Key | Action |
|---|---|
| `<Leader>o\|s` | Shrink the column at the cursor to its `<N>` width, or expand it. A column without a cookie shrinks to `…` alone. |
| `<Leader>o\|S` | Shrink every column of the table that has a cookie, or expand the table. |

`#+STARTUP: shrink`, or `org_startup_shrink_all_tables = true` under
`orgmode = { ... }`, shrinks the tables of a file when it is opened. In
insert mode the line of the cursor shows its fields in full.

A row that starts with `/` groups columns: `<` starts a group, `>` ends
one, `<>` is a group of one column. The exporters draw lines between the
groups (borders in plain text, `|` in LaTeX, `<colgroup>` in HTML), and
leave out that row, rows of cookies, and a first column that only holds
marks such as `/`, `#` and `!`. This matches Emacs on four tables in each
format.

### Plotting

`<Leader>o|g` plots the table at the cursor with gnuplot, which must be
installed. `#+PLOT:` lines above the table say how:

```org
#+PLOT: title:"Results" ind:1 deps:(2 3) type:2d with:lines file:"out.png"
| x | a | b |
|---+---+---|
| 1 | 2 | 3 |
```

Use `type:2d` for series, `type:3d` for a matrix, or `type:grid map:t`
for a heat map. For a grid, `ind:1` takes row labels from column 1 and
`deps:(2 3)` selects the values to plot. Grid coordinates match Org Plot.
The script explicitly selects whitespace for those coordinates.

A radar chart uses one axis per row and draws a polygon for each selected
series. The first column supplies axis names by default. Set `min` and
`max` to share a scale across axes, or omit them for per-axis scaling.
Use `ticks:0` to hide numeric tick labels.

```org
#+PLOT: type:radar min:0 max:10 ticks:5 file:"review.svg"
| Criterion | First | Second |
|-----------+-------+--------|
| Clarity   |     7 |      9 |
| Accuracy  |     9 |      8 |
| Brevity   |     6 |      7 |
```

Without `file:`, gnuplot uses its default terminal. Other options include
`labels`, `set`, `line`, `script`, `timeind`, `timefmt` and `transpose`.
Only run plots from trusted files because `line` and `script` can contain
gnuplot commands. All four plot types have been tested with SVG output.

### Formulas

A `#+TBLFM:` line below a table holds its formulas, as in Emacs:

```
| Item  | Qty | Price | Sum  |
|-------+-----+-------+------|
| pears | 12  | 1.5   | 18.  |
| fig   | 100 | 7     | 700  |
|-------+-----+-------+------|
| Total |     |       | 718. |
#+TBLFM: $4=$2*$3::@>$4=vsum(@I..@II)
```

| Key | Action |
|---|---|
| `<Leader>o\|*`, or `<C-Space>` on the `#+TBLFM:` line | Work the formulas out again. |
| `<Leader>o\|=` | Set the formula of the column at the cursor (`$4=`). An empty answer removes it. |
| `<Leader>o\|@` | Set the formula of the field at the cursor (`@3$4=`). |
| `<Leader>o\|e` | Edit all formulas in a separate window, one assignment per line. |

In the formula window, `:w` checks the formulas and updates the source
buffer in one edit. Save the Org file separately. Use `:q!` to discard
unsaved formula changes. If you edited the source while the window was
open, reopen the editor before applying your changes.

A table can name columns, define parameters and opt individual rows into
recalculation. For example, the first result below is 12 and the second
is 24.

```org
| ! | qty   | price | amount |
| $ | tax=2 |       |        |
| # |     2 |     3 |     12 |
| * |     3 |     4 |     24 |
|   |       | Total |     36 |
| ^ |       |       |  total |
#+TBLFM: $4=$qty*$price*$tax::$total=vsum(@3$amount..@4$amount)
```

- `!` names columns. A `^` row names fields immediately above it and
  `_` names fields immediately below it. Named fields supply their values
  from the start of the calculation. Use a range to total freshly computed
  values, as in the example.
- `$` defines parameters for this table. Numeric parameters override
  `#+CONSTANTS: tax=2` in the file and `org_table_formula_constants = { tax = 2 }`
  in your settings. Use `$PROP_RATE` to read an inherited `RATE` property.
- In a marked table, column formulas run on `#` and `*` rows during a full
  recalculation. Only `#` rows also recalculate on normal-mode Tab,
  Shift-Tab and insert-mode Enter. A failed automatic calculation keeps
  the previous values. Set `org_table_allow_automatic_line_recalculation = false`
  to turn this off. Explicit field formulas can still target other rows.

### Formula reference

- **Left sides:** a column `$4`, a field `@3$4`, a row `@3`, a block
  `@2$1..@4$3`. A column formula skips the rows above the first rule and
  any field that has a formula of its own.
- **References:** `$2`, `@3$2`, `$<` `$>` (first, last column), `@<` `@>`,
  relative `$-1` `@-1`, rules `@I` `@II` as the ends of a range, ranges
  `$1..$3`, `@I..@II`, `@2$1..@4$3`, and `@#` `$#` for the number of the
  row and column.
- **Arithmetic:** `+ - * / % ^`, brackets, comparisons, `&&`, `||`. As in
  Calc, `*` binds tighter than `/`: `2/3*4` is `2/(3*4)`.
- **Functions:** `vsum vmean vmedian vmin vmax vcount vprod min max abs
  sqrt round floor ceil trunc exp ln log10 if`. Also supported are
  `log sign sqr hypot mod fact choose gcd lcm`, factorial `!`, vector
  arithmetic, dot products, `vlen vvar vpvar vsdev vpsdev` and
  `sin cos tan arcsin arccos arctan sinh cosh tanh rad deg`.
  Trigonometric functions use degrees by default. Add `;R` for radians.
- **Formats** after a `;`: a printf format (`%.2f`), `N` (text counts as
  0), `E` (keep empty fields in ranges), and `T`, `U`, `t` for durations
  (`1:30` in, `HH:MM:SS`, `HH:MM` or decimal hours out). Floating-point
  results also support significant digits (`p4`), decimal places (`f2`)
  and scientific notation (`s4`).
- **Moving things:** when a row or column is moved, inserted or deleted
  with the keys above, the references in the formulas follow, as in Emacs.
  A reference to something deleted becomes `$INVALID`.

Results are compared with Emacs in the tests, including how Calc writes
numbers (`18.` for a float without a fraction, eight digits).

Differences from Emacs:

- **Text in a field** used by a formula gives `#ERROR` and a message naming
  the field. Emacs's Calc would write a symbolic result such as `abc + 1`.
- **Other tables:** `remote(NAME, REF)` reads a field or a range of the
  table that follows `#+NAME: NAME` in the same file, or of the first table
  of the entry with that `ID`: `vsum(remote(prices, @I$2..@>$2))`.
- **Limits** include Lisp formulas, symbolic algebra, units and date
  arithmetic. Numbers use Lua's floating-point range and precision.
