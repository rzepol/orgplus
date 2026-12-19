# Export and publishing

[orgplus](../README.md) · [User guides](../README.md#user-guides)

Press `<Leader>oe` in an Org buffer to choose an output format.
Review file includes, external commands and publishing destinations
before exporting a document from someone else.

[Exporting](#exporting) · [Beamer](#presentations-beamer) · [Citations](#citations) · [Typst](#typst) · [Publishing](#publishing) · [iCalendar](#icalendar)

## Exporting

`<Leader>oe` opens the export menu. Visual mode captures the selection
for the built-in document writers. Normal mode also offers whole-file
actions, publishing and external exporters.

The built-in HTML exporter accepts style sheets made for Emacs Org. It
generates its own page header with a title, author, date and a short style
sheet. Markdown follows Emacs conventions. Code is indented by four
spaces, the title becomes the first heading, and tables, underlined text
and footnote marks use HTML.

| In the menu | Meaning |
|---|---|
| `h` `n` | Write `name.html` next to the file, then ask whether to open it. |
| `m` `n` | The same for `name.md`. |
| `l` `n` | The same for `name.tex`. |
| `t` `n` | The same for `name.txt`: text filled to 72 columns, headings underlined, links listed after each section, footnotes at the end. |
| `p` `n` | Write `name.tex`, then make `name.pdf` with the LaTeX installed on the machine: `latexmk` when there is one, otherwise the compiler twice. |
| `o` | Create `name.odt` with the built-in OpenDocument Text writer. Packaging requires `zip`. |
| `O` | Write the exported outline to `name.export.org`, keeping the source intact. |
| `x` | Write `name.texi` for GNU Texinfo. Use `makeinfo` to generate Info files. |
| `M` | Write `name.man` for `man -l` or `groff -man`. Set `#+MAN_SECTION:` to change section 1. |
| `v` | Toggle visible lines only. Keep the first line of a closed fold and omit concealed bodies and lines outside narrowing. |
| `s` | Switch between the whole file and the entry at the cursor. |
| `b` | Switch between a whole page and the body only. |

The four additional formats support headings, formatted text, links,
lists, tables, code and footnotes. ODT keeps pictures as links. Body-only
ODT still produces a complete package. Org export creates a cleaned
document and omits source settings and property drawers.

To customize output, add `org_export_filters` under `orgmode`.

```lua
org_export_filters = {
  options = function(options, backend)
    if backend == 'html' then options.toc = false end
  end,
  final_output = function(text, backend, info)
    if backend == 'md' then return text .. '\nPublished by ' .. (info.author or 'staff') .. '\n' end
  end,
},
```

Each stage takes a function or an ordered list. The first argument is
the line list for `before_parsing`, the settings table for `options`,
the pruned document for `parse_tree` and the output string for
`final_output`. Return a replacement or edit a table in place. The
second argument names the format. The third gives export arguments for
the first two stages and document information for the last two. ODT
output is binary. The menu, publishing and `require('orgmode.export').to_string`
run these filters. Pass `region = { first, last }` for an inclusive
one-based line range or `visible_only = true` for the current window.

- **Settings:** `#+TITLE:`, `#+SUBTITLE:`, `#+AUTHOR:`, `#+DATE:`,
  `#+EMAIL:`, `#+LANGUAGE:`, `#+DESCRIPTION:`, `#+KEYWORDS:`,
  `#+HTML_HEAD:`, `#+EXPORT_FILE_NAME:`, `#+SELECT_TAGS:`,
  `#+EXCLUDE_TAGS:`, and `#+OPTIONS:` with `toc` `num` `H` `todo` `tags`
  `pri` `^` `-` `*` `e` `f` `d` `p` `c` `<` `|` `:` `\n` `stat` `tasks`
  `arch` `title` `author` `date` `email` `timestamp` `broken-links`.
- **What is left out:** entries tagged `noexport`, `COMMENT` entries,
  comment lines and blocks, the `LOGBOOK` drawer, planning lines. With an
  `export` tag somewhere, only those trees are written.
- **Text:** emphasis, links, pictures (with `#+CAPTION:` and
  `#+ATTR_HTML:`), footnotes, tables with header and alignment, lists,
  all blocks, entities such as `\alpha`, sub- and superscripts, LaTeX
  fragments (shown with MathJax), `#+TOC:`, `#+HTML:` and `@@html:...@@`.
- **Macros:** `#+MACRO: name text with $1`, used as `{{{name(arg)}}}`, and
  the built-in `title`, `author`, `email`, `date`, `time`,
  `modification-time`, `input-file`, `keyword`, `property`, `n`.
- **`#+INCLUDE:`** of an org file (`:minlevel`, `:lines`, `::*Heading`,
  `:only-contents t`) or of any file as a `src`, `example` or `export`
  block.
- **One entry:** with scope "entry at the cursor", the entry is the
  document; `EXPORT_TITLE`, `EXPORT_OPTIONS`, `EXPORT_FILE_NAME` and the
  other `EXPORT_` properties apply.
- **Source blocks:** `:exports code` (the default), `results`, `both` and
  `none` decide what is shown.
- **LaTeX:** `#+LATEX_CLASS:` (`article`, `report`, `book`),
  `#+LATEX_CLASS_OPTIONS:`, `#+LATEX_HEADER:`, `#+LATEX_HEADER_EXTRA:`,
  `#+LATEX_COMPILER:` (`pdflatex`, `xelatex`, `lualatex`), `#+LATEX:` and
  `@@latex:...@@`, and `#+ATTR_LATEX:` on tables (`:environment`, `:align`,
  `:float`, `:placement`, `:center`, `:width`, `:options`), pictures
  (`:width`, `:height`, `:scale`, `:float`, `:placement`, `:center`,
  `:options`), lists, quotes and example blocks (`:environment`,
  `:options`). Code is written as `verbatim`; with
  `org_latex_src_block_backend = 'listings'` or `'minted'` (under
  `orgmode = { ... }`) source blocks use that package, with line numbers,
  captions and `#+ATTR_LATEX: :options`. `org_latex_tables_booktabs = true`
  writes `\toprule`, `\midrule` and `\bottomrule` in tables
  (`#+ATTR_LATEX: :booktabs t` or `nil` for one table). The document loads
  `booktabs`, `listings` or `minted` when it uses them, which Emacs leaves
  to you. All three are compared with Emacs.

From Lua: `require('orgmode.export').to_string('html', lines, { body_only = true })`.

Differences from Emacs:

- **Babel evaluation is opt-in.** Native document export uses stored results
  by default. For trusted files set `org_export_use_babel = true` under
  `orgmode`, or pass `evaluate = true` to `to_string` for one export.
  `evaluate = false` overrides the global setting. An Org file cannot turn
  this on. Code runs with your privileges and can change files or session
  state. The usual confirmation settings apply.
- Export waits for blocks with `:exports results` or `both`, call lines
  and inline expressions in ordinary paragraphs. Evaluation uses a copy,
  so the Org buffer stays unchanged. A disabled or declined block keeps
  its stored result. Evaluation failures and blocked dependencies stop
  export. Excluded headings, nested literal examples and included files
  do not supply executable code. Visual selections and visible-only
  exports always use existing results.
- **Links that point nowhere** do not stop the export. The text is written
  in italics and the menu names the links afterwards. `broken-links:mark`
  and `broken-links:t` work as in Emacs.
- **Ids** of headings without `CUSTOM_ID` are derived from the heading, so
  they stay the same from one export to the next; Emacs makes up new ones
  every time.
- **Code** is not coloured. (Emacs colours it only with htmlize installed.)
- **LaTeX:** a picture on the web is written as a link; Emacs downloads it.
  Not built: the `engraved` way of writing code and classes other than the
  three above. The LaTeX written is also compiled in the tests
  (pdflatex through latexmk): an article with every common construct, the
  classes report and book, pictures, booktabs, listings, minted, natbib
  with BibTeX, biblatex with biber, a Beamer talk and a PDF made from the
  export menu. The suite also tests XeLaTeX and LuaLaTeX when a working
  installation with `fontspec` is available. As in Emacs, a special block
  (`#+begin_note`) needs its environment defined in a `#+LATEX_HEADER:`
  line, and minted needs `-shell-escape`, which the PDF step does not pass.
  A local table of contents (`#+TOC: headlines 1 local`) loads `titletoc`
  itself.
- **Plain text:** `t` then `n` writes ASCII, `l` Latin-1 and `u` UTF-8
  (rules, bullets, checkboxes and table borders drawn with the characters
  of that set; in UTF-8 also `…`, `–` and `—`). `org_ascii_charset` sets
  what `n` writes. Centred text is indented with tabs, as Emacs does it.
- **`#+BIND:`:** with `org_export_allow_bind_keywords = true`, a line such
  as `#+BIND: org-export-with-toc nil` or `#+BIND: org-ascii-charset utf-8`
  changes that setting for the file. Only variables that have a setting
  here are used (the `org-export-with-...` ones, `org-export-headline-levels`
  and `org-ascii-charset`); any other is ignored. An `#+OPTIONS:` line wins.
- **Smart quotes:** `#+OPTIONS: ':t` writes `"..."` and `'...'` as the
  quotes of the document's language (16 languages, as in Emacs) and `'` as
  an apostrophe, in every format; plain text only in UTF-8. Which quote
  opens, closes or is an apostrophe is decided as Emacs does, and compared
  with it. In a Typst export the quotes are written as characters.
- **Not built:** macros written in Lisp (`(eval ...)`).

### Presentations (Beamer)

`<Leader>oe` `l` `B` writes a LaTeX presentation of the class `beamer`, and
`p` `B` makes its PDF. Entries at the frame level are frames; the level is 1
unless `#+OPTIONS: H:2` (or 3) says otherwise. Entries above it are sections,
entries below it are blocks.

```org
#+TITLE: A talk
#+BEAMER_THEME: Madrid
#+OPTIONS: H:2
* Section
** A frame
- @@beamer:<1->@@ shown first
- @@beamer:<2->@@ shown second
*** A block
Text with *an alert*.
*** Left column
:PROPERTIES:
:BEAMER_col: 0.4
:END:
```

| Property of an entry | Meaning |
|---|---|
| `BEAMER_env` | `frame`, `fullframe`, `block`, `alertblock`, `exampleblock`, `theorem`, `definition`, `example`, `proof`, `quote`, `quotation`, `verse`, `structureenv`, `onlyenv`, `beamercolorbox`, `columns`, `note`, `noteNH`, `appendix`, `ignoreheading`, `againframe` |
| `BEAMER_opt` | Options of the frame or block, such as `shrink` or `allowframebreaks`. |
| `BEAMER_act` | An overlay such as `<2->`, or `[<+->]` as the default for what is inside. |
| `BEAMER_col` | The entry is a column of that share of the width. |
| `BEAMER_subtitle` | The subtitle of a frame. |
| `BEAMER_ref` | For `againframe`: the frame to show again, `#custom-id`, `id:...` or its heading. |

Also understood: `#+BEAMER_THEME:` and the colour, font, inner and outer
theme lines, `#+BEAMER_HEADER:`, `#+BEAMER:` lines and `#+begin_export beamer`
blocks, `#+ATTR_BEAMER: :overlay <+-> :options ...` on a list or picture, and
`@@beamer:...@@`. Bold text is an alert. A frame with code or verbatim text
is made `fragile`.

Use `<Leader>oxB` to choose a Beamer environment for the current
entry. Add block types under `orgmode` with
`org_beamer_environments_extra = { question = { '\\begin{question}{%h}', '\\end{question}' } }`.
The opening template accepts `%h` for the title, `%a` for the action and
`%o` for options. The presentation must define the LaTeX environment.

The tests compare 23 presentations with Emacs and compile Beamer PDFs.
One difference remains in handling bracketed options such as `[t]`.

### Citations

```org
#+BIBLIOGRAPHY: refs.bib
Shown before [cite:@knuth84] and by others [cite/t:see @doe2020 p. 5; @lee19].

#+PRINT_BIBLIOGRAPHY:
```

`<Leader>ox@` inserts a citation, choosing among the entries of the
bibliography; inside a citation it adds a key to it. `<Leader>oo` on a
citation goes to its entry in a BibTeX or CSL JSON file. `org_cite_global_bibliography`
under `orgmode = { ... }` names files used for every document.

In an export a citation becomes text, as Emacs's `basic` processor writes it:

| Citation | Written as |
|---|---|
| `[cite:@key]` | (Author, Year) |
| `[cite/t:@key]` | Author (Year) |
| `[cite/a:@key]` | Author |
| `[cite/na:@key]` | (Year) |
| `[cite/n:@key]` | nothing; the entry is still listed |
| `[cite//b:@key]` | without the parentheses; `c` capitalises, `bc` both |

`#+PRINT_BIBLIOGRAPHY:` lists the cited entries, sorted by author.
`#+CITE_EXPORT: basic numeric numeric` (or `plain`) chooses the style of the
bibliography and of the citations. Two entries with the same author and year
get `a` and `b` after the year.

Compared with Emacs on 7 documents in each of the four formats.

In a LaTeX export `#+CITE_EXPORT: natbib` or `#+CITE_EXPORT: biblatex`
leaves the citations to LaTeX: `[cite:@key]` becomes `\citep{key}` or
`\autocite{key}` (each style and variant has its command), the document
loads the package, and `#+PRINT_BIBLIOGRAPHY:` becomes `\bibliography{...}`
or `\printbibliography`. A style after the processor
(`#+CITE_EXPORT: natbib plainnat`, `#+CITE_EXPORT: biblatex numeric`) is
passed on. In the other formats these two write text, as `basic` does.
Compared with Emacs on 8 setups of 40 citations each.

Tree-sitter highlights citation keys. Use `#+BIBLIOGRAPHY: refs.json`
for a CSL JSON array. For CSL formatting, install Pandoc with `--citeproc`
support and add `#+CITE_EXPORT: csl`. An optional local style file follows
`csl`, as in `#+CITE_EXPORT: csl styles/apa.csl`. Relative paths start
at the document directory. Pandoc receives citation clusters and
bibliography paths. The built-in writer still renders the document.
Textual, suppressed-author and hidden citations use `/t`, `/na` and `/n`.
The basic processor needs no Pandoc installation.

### Typst

`<Leader>oe` then `y` exports to [Typst](https://typst.app): `n` writes a
`.typ` file beside the org file, `p` writes it and has the `typst` program
on the machine make a PDF of it (`s` and `S` do the same as slides). Emacs has no Typst exporter, so this one is
this plugin's own; the file it writes is meant to read like Typst written by
hand.

| Org | Typst |
|---|---|
| `* Heading`, `** Sub` | `= Heading`, `== Sub`; numbered unless `num:nil` or `UNNUMBERED` |
| `*bold*` `/italic/` `_under_` `+gone+` `~code~` | `*bold*` `_italic_` `#underline[..]` `#strike[..]` `` `code` `` |
| Lists, checkboxes, descriptions | `-`, `+` (or `5.` after `[@5]`), `/ Term: text`, `☑` `☐` |
| Tables | `#table(...)`: the rows above the first rule are the header, rules are lines, number columns align right, `<l>` `<c>` `<r>` and column groups are followed |
| `#+CAPTION:` on a table, picture or source block | `#figure(..., caption: [...])`, numbered by Typst |
| `#+NAME:`, `CUSTOM_ID`, `<<target>>` | a label; `[[name]]` becomes `#ref(...)` (the number) or `#link(<name>)[text]` |
| Footnotes | `#footnote[...]` where they are referred to |
| Source and example blocks | fenced code, highlighted by Typst |
| Quote, center, verse blocks | `#quote(block: true)[..]`, `#align(center)[..]`, an indented block |
| `#+begin_note` and other special blocks | `#org-block("note")[..]`; define `org-block` again in a header line to change its look |
| `[cite:@key]`, `#+BIBLIOGRAPHY:`, `#+PRINT_BIBLIOGRAPHY:` | `#cite(<key>)` and `#bibliography("refs.bib")`: Typst reads the BibTeX file and formats both (`:style apa`, `:title Text`) |
| `#+TOC: headlines 2`, `toc:2` | `#outline(depth: 2)` |

Typst of your own goes in with:

```org
#+TYPST_HEADER: #set page(paper: "a5")
#+TYPST: #pagebreak()
#+ATTR_TYPST: :width 60%
[[file:plot.svg]]
Inline @@typst:#smallcaps[typst]@@ only.
#+begin_export typst
#rect[Anything]
#+end_export
```

`#+ATTR_TYPST:` passes `:width`, `:height`, `:fit` and `:alt` to a picture,
`:columns`, `:align`, `:stroke`, `:inset`, `:fill` and `:gutter` to a table,
`:placement` and `:scope` to a figure, and `:attribution` to a quote.

**Math.** What stands between `$...$`, `\(...\)`, `$$...$$` or `\[...\]`
is taken to be Typst math and is passed on as it is: `$x^2 + alpha$`,
`$$sum_(i=1)^n i$$`. For LaTeX math instead, set

```lua
orgmode = { org_typst_math = 'latex' }   -- every file; the default is 'typst'
```

or put `#+TYPST_MATH: latex` in one file (`#+TYPST_MATH: typst` goes the
other way). LaTeX math is rendered by the Typst package
[mitex](https://typst.app/universe/package/mitex), which Typst downloads the
first time it is used, so that first PDF needs a network connection.
`org_typst_mitex_version` names the version to import. A
`\begin{...}` environment is handed to mitex in LaTeX mode and written as
code otherwise.

**Templates.** The document starts by naming what the file says about
itself (`org-title`, `org-subtitle`, `org-author`, `org-email`, `org-date`),
so a template can take them:

```org
#+OPTIONS: title:nil toc:nil
#+TYPST_HEADER: #import "template.typ": article
#+TYPST_HEADER: #show: article.with(title: org-title, author: org-author)
```

`org_typst_header` (a string or a list of lines, under `orgmode = { ... }`)
writes such lines into every document, before the file's own.
`org_typst_command` names the program when it is not `typst`.

**Source blocks.** `#+begin_src typst :file figure.svg` is compiled by Typst
into that file (`.svg`, `.png` or `.pdf`) and linked as its result; the page
takes the size of what is drawn unless the block sets a page itself.

Tested by writing documents and compiling them with Typst 0.15 (102 tests),
since there is no Emacs output to compare with. LaTeX math through mitex
0.2.7 compiles too; 0.2.5 does not work with Typst 0.15. A PDF is compiled with
the whole file system as Typst's root, so that pictures and bibliographies
outside the document's directory can be read.

**Slides.** `<Leader>oe` `y` then `s` writes the file as slides, `S` makes
the PDF. It needs no slide package: the page is a 16:9 presentation page,
each entry at the frame level (`#+OPTIONS: H:2`; 1 unless set) starts a new
page, entries above it get a page with the title in its middle, and entries
below it are blocks on the slide (`org-slide-block`, which a header line can
define again). The title has a slide of its own; an outline only with
`toc:t`. There are no overlays or pauses; a package such as Touying can be
put on top with `#+TYPST_HEADER:` lines. `publishing_function =
'typst-slides'` publishes slides. Tags and TODO keywords of a heading also show
in the table of contents.

### Publishing

A project is a directory of files that is exported into another directory.
Publishing tracks the source, directly included files, declared
bibliographies and local CSL styles. Force a rebuild after changing
configuration, filters or a global bibliography.

Each publishing project uses stored Babel results unless it explicitly
sets `evaluate = true`. This is independent of `org_export_use_babel`.
A cached page skips evaluation until the page is rebuilt.

```lua
orgmode = {
  org_publish_project_alist = {
    site = {
      base_directory = '~/site',
      publishing_directory = '~/public_html',
      recursive = true,
      exclude = 'drafts/',          -- a Vim pattern, on the path below the base
      publishing_function = 'html', -- or 'md', 'latex', 'beamer', 'ascii', 'typst'
      auto_sitemap = true,
      options = { toc = false, num = false },
    },
    pictures = {
      base_directory = '~/site/img',
      base_extension = 'png|jpg',
      publishing_directory = '~/public_html/img',
      publishing_function = 'attachment', -- copied as it is
    },
    all = { components = { 'site', 'pictures' } },
  },
}
```

| Key or command | Action |
|---|---|
| `<Leader>oe` `P` `f` | Publish the file of the buffer. |
| `<Leader>oe` `P` `p` | Publish the project this file is in. |
| `<Leader>oe` `P` `x` | Choose a project. |
| `<Leader>oe` `P` `a` | Publish every project. |
| `F`, `R`, `A` in that menu | The same as `f`, `p`, `a`, for every file even when unchanged. |
| `:OrgplusPublish [name]` | Publish a project, or all; with `!` every file again. |

Other settings of a project: `include` (file names published although
excluded), `sitemap_filename` (`sitemap.org`), `sitemap_title`,
`sitemap_style` (`tree` or `list`), and a list or a Lua function as
`publishing_function` (`function(project, file, target_dir)` returning the
file it wrote). `options` are the defaults for `#+OPTIONS:`; a file's own
line wins. Links between the org files of a project become links between the
pages.

The additional publishing functions are `org`, `texinfo`, `man`, `odt`
and `pdf`. PDF builds use LaTeX in a temporary directory and copy the
finished PDF to the destination. Compile only trusted documents.

- `preparation_function` and `completion_function` take the project table.
  Each accepts one function or a list. Preparation runs before the index
  and sitemap are generated. Completion runs after the file loop.
- `makeindex = true` creates `theindex.org` from `#+INDEX:` terms.
  Set `index_title` and `index_filename` to customize it. A handwritten
  index with the same name stops the build.
- `sitemap_sort_files` accepts `'alphabetically'` (default),
  `'chronologically'`, `'anti-chronologically'` or `'path'`. Date sorting
  uses `#+DATE:` and falls back to file modification time. The tree style
  puts folders last unless `sitemap_sort_folders = 'first'`.
  `sitemap_format_entry(path, title, project)` returns custom Org text.
- For remote publishing, use a destination such as
  `publishing_directory = 'user@host:/srv/site'`. Each changed file is
  staged locally, then sent with `rsync` over SSH. Set up noninteractive
  SSH access and an rsync version supporting `--mkpath`. Only successful
  transfers enter the cache. Force a rebuild to replace files removed
  on the server. Publishing does not delete remote files.

### iCalendar

`:OrgplusIcalImport file.ics [target.org]` appends events and tasks to the
named file or the current Org file. Review changes in an open buffer before
saving. Import matches the calendar UID against the entry's `ID` and leaves
existing entries alone except for series exceptions.

- A `VEVENT` becomes a heading with an active timestamp, location and text.
  A single UTC event uses local time. A recurring UTC event keeps `Etc/UTC`
  so its time stays fixed across daylight saving changes.
- A `VTODO` becomes a TODO or DONE heading. Start, due and completion dates
  become `SCHEDULED`, `DEADLINE` and `CLOSED`. Undated tasks work too. The
  `ICAL_STATUS`, `ICAL_PRIORITY`, `ICAL_PERCENT` and `ICAL_COMPLETED` properties
  preserve calendar details. Set `org_icalendar_include_todo = 'all'` to
  export both open and finished tasks.
- A moved occurrence gets its own `ID` and keeps the original `ICAL_UID` and
  `ICAL_RECURRENCE_ID`. The master records the replaced slot in `ICAL_OVERRIDES`.
  Cancellations exclude the original date and hide an existing moved entry
  from the agenda. Import exceptions with their master or after it.
- `ICAL_RRULE` takes precedence over a simple Org repeater on the same entry.
  Edit the property to change an imported rule. `ICAL_EXDATE` and `ICAL_RDATE`
  hold comma-separated exclusions and extra dates (such as `20300304` or
  `20300304T150000Z`). The agenda expands daily through yearly rules with
  intervals, count or end bounds, and common weekday, month and month-day
  filters. More complex rules survive export. The agenda does not fully
  expand sub-day rules, `BYSETPOS`, yearly ordinal weekdays or multi-day
  repeating ranges.

`<Leader>oe` then `i` writes calendar files (`.ics`), which Google
Calendar, Outlook, Thunderbird and phone calendars can import or subscribe
to. It is a one-way export.

| Key after `i` | What is written |
|---|---|
| `f` | this file, as a file of the same name ending in `.ics` |
| `a` | every agenda file, each as its own `.ics` next to it |
| `c` | all agenda files as one calendar, `~/org.ics` unless set otherwise |

What becomes what, by default as in Emacs:

- **Events:** every active timestamp in a heading or in the text of an
  entry, and the deadline of an entry that is not a TODO (titled `DL: ...`).
  A time without an end lasts two hours, a date is an all-day event, and a
  repeater (`+1w`) becomes a repeating event.
- **Tasks:** none unless `org_icalendar_include_todo` is set. Then a TODO
  entry becomes a task that starts at its `SCHEDULED` date and is due at
  its `DEADLINE`.
- **The rest of the entry:** the text is the description (as the plain text
  exporter writes it), `LOCATION` the place, the tags and the category the
  categories. `SUMMARY` and `DESCRIPTION` properties replace the heading
  and the text.
- **Time zones:** times are written as they stand, and the calendar names
  the zone of the machine. An entry with a `TIMEZONE` property has its
  times marked with that zone, so a flight shows at the right time.

The settings are those of Emacs, under `orgmode = { ... }`:

```lua
org_icalendar_include_todo = true,           -- true: open tasks; 'all'; or { 'NEXT', 'WAITING' }
org_icalendar_use_deadline = { 'event-if-not-todo', 'todo-due' },
org_icalendar_use_scheduled = { 'todo-start' },   -- add 'event-if-todo' for events
org_icalendar_with_timestamps = 'active',    -- 'inactive', true (both), false
org_icalendar_include_body = true,           -- or false, or the most characters
org_icalendar_categories = { 'local-tags', 'category' },   -- also 'all-tags', 'todo-state'
org_icalendar_alarm_time = 0,                -- minutes before a timed event
org_icalendar_exclude_tags = {},             -- entries with these tags are left out
org_icalendar_timezone = nil,                -- e.g. 'America/Chicago'
org_icalendar_combined_agenda_file = '~/org.ics',
org_icalendar_combined_name = 'OrgMode',
```

Differences from Emacs:

- **Names of entries:** an entry without an `ID` gets a name (UID) made
  from the file and its headings, the same at every export, so importing
  again does not double it. Emacs makes up a new one each time.
- **Entries tagged `noexport`** are exported, as in Emacs; use
  `org_icalendar_exclude_tags` to leave entries out.
- **Not built:** diary entries (`<%%(...)>`), inline tasks, and tasks only
  when not blocked (`'unblocked'` is read as `true`).

Tests compare output with Emacs and, when libical is installed, parse
an exported task and a recurring series with exceptions. Import into
desktop and mobile calendar apps remains unverified.
