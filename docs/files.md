# Links, attachments and external data

[orgplus](../README.md) · [User guides](../README.md#user-guides)

Use `<Leader>oo` to follow a link or `<Leader>oxL` to [preview it](editing.md#link-previews).
Review commands, destinations and remote URLs before opening them.

[Link abbreviations](#link-abbreviations) · [Radio targets](#radio-targets) · [Links to mail, DOIs, shell commands and help](#links-to-mail-dois-shell-commands-and-help) · [Links to PDF files](#links-to-pdf-files) · [Attachments](#attachments) · [Encrypted entries](#encrypted-entries) · [Feeds](#feeds) · [Org protocol](#org-protocol)

## Link abbreviations

A `#+LINK:` line gives a short word for the start of a link, as in Emacs:

```org
#+LINK: gh https://github.com/
#+LINK: wp https://en.wikipedia.org/wiki/%s
```

`[[gh:neovim/neovim]]` then opens `https://github.com/neovim/neovim`.

- `%s` in the replacement is where the rest of the link goes, and `%h` is the
  same with the characters a URL cannot hold encoded. Without either, the rest
  is added at the end.
- An abbreviation may stand for a file: `#+LINK: notes file:~/notes/` makes
  `[[notes:todo.org::*Heading]]` go to that heading.
- For every file: `orgmode = { org_link_abbrev_alist = { gh = 'https://github.com/' } }`.
  A `#+LINK:` line of the file comes first.

Link completion includes abbreviation names. A named function in a
replacement, such as `#+LINK: code https://example.org/%(upper)`, receives
the rest of the link. Register it with
`org_link_abbrev_functions = { upper = string.upper }`. Only registered
functions can run.

## Radio targets

`<<<words>>>` makes every later or earlier occurrence of the words in the
file a link to that place, without any brackets:

```org
A <<<work log>>> is kept per project.
...
See the work log for details.
```

The words are shown as links, whatever their case and however many blanks
separate them, and the key that follows a link (`<Leader>oo`) goes to the
target. The exporters write them as links too. Words broken over two lines
are a link in an export but not in the buffer.

## Links to mail, DOIs, shell commands and help

| Link | What following it does |
|---|---|
| `[[mailto:someone@example.com]]` | Opens the mail program. |
| `[[doi:10.1000/182]]` | Opens `https://doi.org/10.1000/182`. |
| `[[shell:ls -l]]` | Runs the command after asking, and shows its output. `org_link_shell_confirm_function = false` under `orgmode = { ... }` stops the question. |
| `[[help:quickfix]]` | `:help quickfix`. |
| `[[man:printf(3)]]` | The manual page, with `:Man`. |
| `[[info:emacs#Top]]` | The `info` program in a terminal split, when it is installed. |
| `[[elisp:(...)]]` | Refused: there is no Emacs Lisp here. |

## Links to PDF files

`<Leader>oo` on a link to a PDF (or PostScript, DjVu, EPUB) opens it in an
external viewer, at the page after `::` when there is one. Emacs' `docview:`
and `pdf:` links are understood, as are plain file links:

```org
[[docview:~/scores/texts.pdf::101][BWV 4]]
[[file:~/scores/texts.pdf::101]]
```

The viewer is the desktop's default PDF application when it is zathura,
okular, evince, sioyek or mupdf, otherwise the first of those installed; set
`pdf_viewer` to choose. With none of them the system opener is used, which
cannot go to a page. The document is not shown inside Neovim.

## Attachments

`<Leader>oxa` on an entry opens the attach menu (Emacs: `C-c C-a`). Files
attached to an entry are kept in a directory of their own, and the entry
gets the tag `ATTACH`.

| Key | Action |
|---|---|
| `a` | Attach a file (a copy, unless `org_attach_method` says otherwise). |
| `c` `m` `l` `y` | Attach by copying, moving, hard link, symbolic link. |
| `b` | Attach the file of another buffer. |
| `u` | Download from an HTTP or HTTPS URL and choose a filename. |
| `n` | Make a new attachment and edit it. |
| `o` / `O` | Open an attachment with the system / in Neovim. |
| `f` / `F` | Open the attachment directory with the system / in Neovim. |
| `d` / `D` | Delete one attachment / all of them (asks first). |
| `z` | Bring the `ATTACH` tag in line with what is in the directory. |
| `s` / `S` | Name a directory for the attachments (`DIR` property) / forget it. Files already attached move along. |

The directory is the one the entry's `DIR` property names, or else one made
from its `ID` below `data/` beside the org file: `data/0f/1e2d3c-...` for
the ID `0f1e2d3c-...`, the same place Emacs uses. An entry without an ID
gets one when a file is attached.

`[[attachment:scan.pdf]]` is a link to an attachment of the entry it is
written in; documents open with the system, other files in Neovim.

Options under `orgmode = { ... }`: `org_attach_id_dir` (default `'data/'`),
`org_attach_method` (`'cp'`, `'mv'`, `'ln'`, `'lns'`), `org_attach_auto_tag`
(`false` for no tag), `org_attach_use_inheritance` (`true` lets a child use
the directory of an entry above it).

URL attachments use `curl` and accept up to 32 MiB. The download stops
after 20 seconds. Existing attachments are never overwritten. Attaching
through git-annex remains unsupported.

## Encrypted entries

The text of an entry, with the entries below it, can be kept encrypted with
GnuPG. The heading, its planning line and its property drawer stay readable.

```org
* Passwords                                                          :crypt:
-----BEGIN PGP MESSAGE-----
...
-----END PGP MESSAGE-----
```

| Key | Action |
|---|---|
| `<Leader>oxE` | Encrypt the entry at the cursor. |
| `<Leader>oxD` | Decrypt it. |

```lua
orgmode = {
  org_crypt_key = 'you@example.org',   -- '' (the default) asks for a passphrase
  org_crypt_use_before_save = true,    -- encrypt entries tagged :crypt: on every save
}
```

- **Key:** a `CRYPTKEY` property of the entry names another key.
- **Tag:** `org_crypt_tag_matcher` names another tag than `crypt`. Only
  entries that carry the tag themselves are encrypted on save.
- **Failed encryption** aborts the write, including when you cancel a
  passphrase prompt. Correct the problem and save again. Entries that
  encrypted successfully may already appear encrypted in the buffer.
- **Unchanged text:** an entry that was decrypted and not changed gets the
  same message back, so the file does not change on disk.
- **Leaks:** when an entry is decrypted, the swap file and the undo file of
  that buffer are switched off (`org_crypt_disable_auto_save = false` leaves
  them on). Text that was decrypted is in the buffer until you encrypt or
  close it, and Syncthing would sync a file saved in that state.
- **With Emacs:** entries encrypted here are decrypted by org-crypt and the
  other way round; both are tested.

A key that needs a passphrase is asked for by your GnuPG agent; when that has
no window to ask in, Neovim asks.

## Feeds

New items of an RSS or Atom feed become entries below a heading.

```lua
orgmode = {
  org_feed_alist = {
    news = { url = 'https://example.org/feed.xml', file = '~/org/feeds.org', headline = 'News' },
  },
}
```

`<Leader>oxg` (or `:OrgplusFeedUpdate [name]`) fetches the feeds with `curl`
and `<Leader>oxG` goes to the heading of a feed. An item is added once: a
`FEEDSTATUS` drawer below the heading remembers what was added, also after
you delete the entry. `template` sets the entry (`%h` title, `%t %T %u %U`
date, `%a` link, `%description` and any other field of the item), and
`filter` is a Lua function that says which items to take.

The entries are the same as Emacs's org-feed writes, with two differences:
dates are converted to the time of this machine (Emacs keeps the clock time
of the feed), and text in `CDATA` is read (Emacs writes the markers out).

## Org protocol

`:OrgplusProtocol org-protocol://...` acts on a link of this kind:

| Link | Action |
|---|---|
| `org-protocol://store-link?url=URL&title=TITLE` | Store the link for `<Leader>oli`. |
| `org-protocol://capture?template=w&url=URL&title=TITLE&body=TEXT` | Capture with template `w`. |
| `org-protocol://open-source?url=URL` | Open the org file a published page was made from. |

In the capture template `%a` and `%:annotation` are the link, `%:link` its
address, `%:description` its title and `%i` the text; any other name in the
link is `%:name`. `org_protocol_default_template_key` names the template for
links without one, `org_protocol_project_alist` maps addresses to
directories for `open-source` (`{ base_url, working_directory }`), and
`org_protocol_protocol_alist` adds custom handlers.

Define a [capture template](capture.md) with key `w` before using the
capture example. Browser registration is separate. For a trusted link
in Lua, call `require('orgmode.org.protocol').handle(link)`. Avoid
interpolating URLs into shell commands or Neovim keystrokes.
