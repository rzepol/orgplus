# Editing Org files

[orgplus](../README.md) · [User guides](../README.md#user-guides)

Press `g?` in an Org buffer for the keys in your configuration. The default
prefix is `<Leader>o`. See [setup](setup.md#keys-and-help) to change it.

[Document structure](#document-structure) · [Properties and tags](#properties-and-tags) · [Settings in the file](#settings-in-the-file) · [Typing a date](#typing-a-date) · [Custom timestamp format](#custom-timestamp-format) · [Entities, sub/superscripts and rules as characters](#entities-subsuperscripts-and-rules-as-characters) · [Link previews](#link-previews) · [Inline images](#inline-images) · [Formula preview](#formula-preview)

## Document structure

In an Org file, stars at the start of a line mark headings. Add a star
for each level of nesting. A heading, its text and its children make up
a subtree. A TODO keyword turns a heading into a task. Tags go at the end.

```org
* Weekend plans
** TODO Plan a picnic :home:
   - [X] Choose a park
   - [ ] Pack a blanket
   [[file:recipes.org][Lunch ideas]]
```

Press `Tab` on a heading to fold or unfold it. Use `Ctrl-Space` on a
checkbox, `<Leader>oT` to change a task’s state and `<Leader>oo` to
follow a link. Save with `:write`. To see tasks from this file in
`:Org agenda t`, include it in your [agenda files](setup.md#using-it-from-your-own-config).

| Key | Action |
|---|---|
| `<Leader>oih` / `<Leader>oit` | Insert a heading or task after the current subtree. |
| `<Leader><CR>` | Continue a heading, list or checklist. |
| `{` / `}` | Move to the previous or next heading. |
| `<<` / `>>` | Promote or demote the heading. Use `<s` / `>s` for the whole subtree. |
| `<Leader>oK` / `<Leader>oJ` | Move the subtree up or down. |

### Working with subtrees and lists

| Key | Action |
|---|---|
| `<Leader>osy` / `<Leader>osd` | Copy / cut the subtree (a count takes that many). |
| `<Leader>osp` / `<Leader>osP` / `<Leader>osc` | Paste a subtree after this one / before this entry / as a child. It is moved to the level of the place it lands in. |
| `<Leader>o^` | Sort the children of the entry, or the list when the cursor is on an item. Entries can be sorted by time clocked (`k`) among others. |
| `<Leader>osb` | Change the bullet of the list: `-` `+` `*` `1.` `1)`. |
| `<Leader>osi` | Turn the line, or the selected lines, into list items; items back into text (a checkbox stays); headings into items (a TODO keyword becomes a checkbox). |
| `<Leader>osx` | Give the list item, or the items among the selected lines, a checkbox `[ ]`; take it away when the first has one. Counts such as `[1/2]` above follow. |
| `<Leader>o#` | Count again for every heading in the buffer that has a counter (`[1/2]`, `[50%]`), without ticking anything. |
| `<Leader>oif` | New footnote: `[fn:N]` goes after the cursor with the lowest free number, and an empty definition first under the heading `Footnotes`, which is made at the end of the file when missing. The cursor goes to the definition; `<C-o>` goes back. |
| `<Leader>oiF` | Footnotes as a whole, by a second key: `s` sorts the definitions by first reference, `r` renumbers the numbered ones, `S` does both, `n` turns every footnote (named and inline too) into a numbered one with a definition, `d` deletes the footnote at the cursor with its definition. Sort, renumber and normalize are compared with Emacs. |
| `<Leader>oR` | Refile a copy: as `<Leader>or`, but the entry also stays where it is (also in the agenda). |
| `<Leader>oib` | Insert a block: asks `s` src, `e` example, `q` quote, `v` verse, `c` center, `C` comment, `E` export, `h` `l` `a` export html, latex, ascii. With lines selected the block goes around them. |
| `<Leader>oii` | Insert an inline task. |
| `<Leader>o/` | Sparse tree: fold the file down to the entries that match. |
| `<Leader>osn` | Narrow to this subtree; again to show the whole file. |
| `<Leader>osN` | Narrow to the block at the cursor (`#+begin_...`), or the drawer, table, list or paragraph; again to show the whole file. |
| `<Leader>os#` | Show or hide heading numbers. |
| `<Leader>os*` | Show or hide heading bullets. |

Set `org_footnote_section` to a heading name (default `'Footnotes'`) or
`false` to keep definitions at the end of the section that first refers to
them. Sorting and normalization use the same setting. For a new footnote,
`org_footnote_auto_label` can be `true` for the next number, `'confirm'` to
ask with the number offered, `'plain'` to ask, or `'random'` for four hex
digits. Set `org_footnote_define_inline = true` to write `[fn:1:text]`.

- **Sorting** asks by what: `a` title, `n` number, `p` priority, `o` TODO
  state, `t` first timestamp, `s` scheduled, `d` deadline, `c` creation date,
  `r` a property. Lists: `a`, `n`, `t`, `x` (checkbox). A capital letter
  reverses. Use `k` for clocked time. Sorting by a function or visual
  selection remains unsupported.
- **Checkbox counts on headings:** `[2/5]` on a heading counts the boxes in
  its own text. A heading with no boxes of its own counts those of the
  headings below it (Emacs writes `[0/0]` there), and ticking a box brings
  every heading above it up to date. `:COOKIE_DATA: recursive` on an entry,
  or `org_checkbox_hierarchical_statistics = false`, counts the whole tree
  at every depth, as in Emacs. A heading that counts its TODO entries is
  left alone.
- **Sparse trees** ask what to show: `r` regular expression (Vim syntax), `t`
  open TODO entries, `T` one keyword, `m` tags/property match, `p` property
  value, `d` deadlines that are due, `b` / `a` planned before / after a date, `D` all timestamps between two dates.
  Press `c` before choosing the search to cycle date types.
  Set `org_sparse_tree_default_date_type` to `'auto'` (default), `'both'`
  (scheduled and deadline), `'all'`, `'scheduled'`, `'deadline'`, `'active'`,
  `'inactive'` or `'closed'`.
  Matches are highlighted until the next edit and are in the location list.
- **Narrowing** hides the rest of the file; it does not protect it. `gg` and
  `G` stay inside the subtree, but `:%s` and `:g` still reach the hidden lines.
- **Heading numbers** are displayed, not written. `numbering = true` in the
  setup call turns them on everywhere; a table also takes `max_level`,
  `skip_tags`, `skip_commented`, `skip_unnumbered`, `skip_footnotes`.
- **Startup visibility:** `#+STARTUP:` with `overview`, `content`, `showall`,
  `showeverything`, `show2levels` … `show5levels`, `num` / `nonum`, `indent` /
  `noindent`; and a `:VISIBILITY:` property on an entry (`folded`,
  `children`, `content`, `all`).
- **Inline tasks:** a heading with 15 or more stars, closed by the same stars
  and `END`, is a task inside the text of its entry. It folds as one block and
  the text after it stays with the entry. `inline_tasks = false` turns this
  off. `org_inlinetask_default_state = 'TODO'` supplies an initial keyword.
  Promote or demote on the task heading or its `END` to change both lines
  together. Promotion stops at the minimum inline task level.

The `content` view shows headings at all levels. Sparse trees hide body
lines around the matches. Both use temporary line concealment alongside
folding. Editing or cycling folds with Tab restores ordinary text display.

## Properties and tags

`<Leader>oxp` asks for a property name and its value and writes it into the
entry's `:PROPERTIES:` drawer, creating the drawer when needed (Emacs:
`C-c C-x p`). `<Leader>oxP` deletes a property; the drawer goes with its last
one. Both work on an agenda line too.

- **Names offered** (`<Tab>`): those used in the file, as written, and the
  usual ones (`CATEGORY`, `LOCATION`, `TIMEZONE`, …).
- **Values offered:** the allowed values when `NAME_ALL` is set (on the
  entry, above it, or with `#+PROPERTY: NAME_ALL a b "c d"`), otherwise the
  values in use in the file.
- **Layout:** the drawer's place and the property line are written as Emacs
  writes them, so `:ID:` and `:ETag:` values start in the same column as in
  files Emacs wrote. This now also applies to properties written by a Google
  push or fetch.

Tags named on `#+TAGS:` lines are offered wherever a tag is asked for, with
the tags already in use.

### Tag menu

When a file declares tags with keys, setting tags (`<Leader>ot`, also on an
agenda line) opens a menu instead of the prompt, as Emacs's fast tag
selection does:

```
#+TAGS: @work(w) @home(h) { laptop(l) phone(p) } urgent
```

```
Tags: :phone:odd:
[w] @work  [h] @home  { [l] laptop  [p] phone  }  [u] urgent  [o] odd
<CR> done   <Space> clear   <Tab> another tag   <Esc> cancel
```

- **A key** turns its tag on or off; the first line shows the tags so far.
- **Braces** hold tags that exclude each other: turning one on turns the
  others of the group off.
- **Tags without a key** get their first letter, or the next free digit.
  Tags the entry has that are not declared are listed at the end.
- **`<Tab>`** asks for any tag by name, **`<Space>`** removes all tags,
  **`<CR>`** (or `q`) accepts, **`<Esc>`** cancels.

Options under `orgmode = { ... }`:

- `org_tag_alist = { '@work(w) @home(h)', '{ low(l) high(h) }' }` declares
  tags for every file that has no `#+TAGS:` line of its own.
- `org_use_fast_tag_selection`: `'auto'` (default) opens the menu when a
  declared tag has a key, `true` always (with the tags in use when none are
  declared), `false` never.

Not built: showing inherited tags in the menu.

### Group tags

A tag can stand for others in a search (Emacs: tag hierarchy):

```org
#+TAGS: [ GTD : Control Persp ]
#+TAGS: [ Control : Context Task ]
#+TAGS: { Context : @Home @Work }
#+TAGS: [ Project : {P@.+} ]
```

A tags search for `GTD` then also finds entries tagged `Control`, `Persp`,
`Context`, `Task`, `@Home` or `@Work`, and `-GTD` leaves them all out.
Braces make a group whose members also exclude each other in the tag menu.
A member between braces is a pattern: `Project` finds `P@2030`. This
applies to the agenda's tags searches and to sparse trees, per file: the
groups of a file hold for its own entries. `org_group_tags = false` under
`orgmode = { ... }` switches it off.

A search can itself use a pattern for whole tags, case ignored:
`+{work.*}-{.*old}`.

## Settings in the file

Besides `#+TODO:`, `#+TAGS:`, `#+CATEGORY:` and the others, a file can set:

- `#+PRIORITIES: A E C` — the highest, lowest and default priority for this
  file. Numbers work too (`#+PRIORITIES: 1 5 3`).
- `#+SETUPFILE: common.org` — the keyword lines of that file hold for this
  one as well (TODO keywords, tags, category, priorities, archive location).
  The file is looked for beside this one, and what this file says itself
  comes first. A setup file on the web is not fetched.

## Typing a date

Scheduling, deadlines and timestamps open the calendar window. There `i`
asks for a date in words, read as Emacs's date prompt reads it:

| Typed | Means |
|---|---|
| `+3d`, `+2w`, `+1m`, `+1y`, `-2d`, `+3` | From today. `++3d` counts from the date the calendar shows. |
| `+2h` | Two hours from now, with the time. |
| `fri`, `friday` | The next Friday; on a Friday, the one a week on. |
| `+2tue`, `-wed` | The second Tuesday from today; last Wednesday. |
| `17` | The 17th of this month, or of next month when it has passed. |
| `sep 15`, `15 sep`, `9/15`, `9-15` | That day this year, or next year when it has passed. |
| `sep 15 2031`, `9/15/31`, `2031-9-15` | That date. |
| `w4`, `2031 w4 fri` | Monday of ISO week 4; Friday of that week in 2031. |
| `3pm`, `15:00`, `fri 3pm`, `+1d 8:30` | With a time. A time alone is today. |
| `9:00-10:30`, `11am-1pm`, `11am+2:30` | With an end time. |
| `2031-01-02 Thu 08:00 +1w` | A timestamp in full. |

The calendar moves to that date; `<CR>` accepts it. A date typed without a
time keeps the time and the repeater the entry had. These readings are
compared with Emacs in the tests. Unlike Emacs, `tomorrow`, `today`, `now`
and `sept` are understood, and text that is no date is refused instead of
being read as today.

## Custom timestamp format

`<Leader>oxt` shows the timestamps of the buffer in another format, and as
written again (Emacs: `C-c C-x C-t`). Only the display changes: the file
keeps `<2031-05-06 Tue 09:30>`, the screen shows `<05/06/31 Tue 09:30>`.

```lua
orgmode = {
  org_display_custom_times = true,                                    -- on in every org buffer
  org_time_stamp_custom_formats = { '%d.%m.%Y', '%d.%m.%Y %H:%M' },   -- date, date with time
},
```

The formats are those of `strftime`. A repeater and the end of a time range
stay as written, as in Emacs. What is shown, and where, matches Emacs for
three pairs of formats in the tests. While it is on, the window hides
concealed text on the cursor line too, so to edit a timestamp by hand switch
it off first; the date commands work either way.

## Entities, sub/superscripts and rules as characters

`<Leader>ox\` shows these as characters, and as written again (Emacs:
`C-c C-x \`, `org-pretty-entities`). Only the display changes.

| Written | Shown |
|---|---|
| `\alpha`, `\to`, `\eacute{}` | α, →, é: the character of the entity |
| `x^2`, `x^{-1}`, `H_2O`, `a_{ij}` | x², x⁻¹, H₂O, aᵢⱼ |
| a line of five or more dashes | a line across the window |

- A sub- or superscript is shown only when every character of it exists in
  Unicode. Without braces it must be a number or a single letter, so
  `file_name` stays as it is (Emacs lowers `name` there).
- Nothing changes inside source and example blocks, keyword lines, code and
  verbatim.
- `org_pretty_entities = true` under `orgmode = { ... }` turns it on in
  every org buffer; `org_pretty_entities_include_sub_superscripts = false`
  leaves scripts alone; `org_use_sub_superscripts = '{}'` asks for braces.

Which entities are shown, and as which character, matches Emacs in the
tests. Formulas are shown as pictures by the formula preview, below.

## Link previews

Press `<Leader>oxL` on a bracket link to preview its target in a floating
window. Text files support `::42` for a line or `::*Heading` for a heading.
For a PDF page such as `[[file:manual.pdf::4]]`, install `pdftoppm`.
PDF pages and pictures use the same terminal graphics as inline images.
Previewing a web link explicitly fetches it with `curl` and shows a page
title, text excerpt or picture. Moving the cursor dismisses the preview.

## Inline images

`<Leader>oxV` shows the picture of every image link below its line, and
hides them again (Emacs: `C-c C-x C-v`). A link counts when it has no
description and names an image file: `[[file:plot.png]]`, `[[./a.jpg]]`,
`[[attachment:scan.png]]`.

- This uses Neovim's image interface (`vim.ui.img`, Neovim 0.13, marked
  experimental there), which draws PNG files in terminals with the Kitty
  graphics protocol (kitty, ghostty, WezTerm). Other formats are converted
  with ImageMagick when `magick` or `convert` is installed.
- `#+ATTR_ORG: :width 300` above a link sets its width in pixels;
  `org_image_actual_width` sets one for all. A picture takes at most
  `org_image_max_rows` (20) screen lines.
- `org_startup_with_inline_images = true` shows them in every org buffer.
- `org_display_remote_inline_images = true` allows automatic HTTP(S)
  downloads when images are enabled. Enable this only for trusted files.
  By default, no remote images are fetched automatically. The first 12
  distinct image URLs per buffer are fetched with `curl` (8 MiB each,
  20 seconds). PNG works directly. JPEG, GIF and WebP need ImageMagick.
  Toggle images off and back on to retry failed downloads.
- A picture is drawn only while all of it fits in the window, and only in
  the current window.

Automated tests cover image selection, sizing and placement. Rendering
in a graphical terminal remains unverified.

## Formula preview

`<Leader>oxl` shows the formulas of the buffer as pictures below their
lines, and hides them again (Emacs: `C-c C-x C-l`).
`org_startup_with_latex_preview = true` does it for every file opened.

- **What counts:** `$x$`, `\(x\)`, `$$x$$`, `\[x\]` (also over several
  lines) and `\begin{...}` environments. The formulas of one line share one
  picture. Text in blocks and on keyword lines is left alone.
- **Typesetting** requires the `typst` executable.
  The math is read as for the Typst export: Typst math by default, LaTeX
  math with `org_typst_math = 'latex'` or `#+TYPST_MATH: latex`.
  Environments are always LaTeX. LaTeX math is rendered by the Typst package
  mitex, which Typst downloads the first time.
- **Look:** the formulas take the colour of the text. `org_preview_scale`
  (default 1) sets their size; `org_preview_typst_header` adds Typst lines
  to every picture, a font for instance.
- **Mistakes:** a formula Typst cannot read is named with its line when the
  preview is turned on; the others are still shown.
- Pictures are kept in Neovim's cache directory (`orgplus/preview`), so a
  formula is typeset once.
- Drawing needs what inline images need: `vim.ui.img` and a terminal with
  the Kitty graphics protocol. The pictures stand below the line; Emacs puts
  them in place of the text.

Automated tests cover formula detection, typesetting and placement.
As with inline images, terminal rendering remains unverified.
