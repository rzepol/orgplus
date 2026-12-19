# Security and privacy

## Reporting a security problem

Please keep sensitive reports out of public issues and pull requests.
If this repository offers **Security → Report a vulnerability**, use
[GitHub’s private reporting form](https://docs.github.com/en/code-security/security-advisories/guidance-on-reporting-and-writing-information-about-vulnerabilities/privately-reporting-a-security-vulnerability).
If the form is unavailable, open an issue requesting a private contact
method. Leave out the vulnerability details until a private channel is
available.

Include the orgplus and Neovim versions, operating system, affected
command, expected behavior and observed impact. Use a minimal synthetic
Org file. Remove private file paths, account addresses, calendar IDs,
tokens, keys and decrypted notes from logs or screenshots.

## Working with files from other people

Org files can contain instructions for other programs. Review the file
and its dependencies before acting on it. The trial launcher isolates
Neovim configuration, but programs and file operations still have access
to your account.

- **Source blocks and links.** Babel evaluation and shell links prompt
  by default. Review inherited arguments, referenced blocks, working
  directories and SSH destinations. Tangling writes source files to the
  selected paths. Check those paths before tangling.
- **Export and publishing.** Native export uses stored results by default.
  Check includes, setup files, custom filters, external compilers and
  output paths. A publishing project can enable evaluation separately.
  External Emacs export can load an Emacs configuration.
- **Network access.** A first installation may fetch the pinned parser.
  Web previews, remote images, feeds and calendar commands can contact
  external services. Automatic remote image downloads are off by default.
- **File changes.** Archive targets, attachments and absolute links can
  reach outside a copied directory. Save a backup before bulk edits,
  imports or synchronization. Calendar fetches can write to several
  files. Preview them with `:OrgplusGcalFetch dry`.
- **Private data.** Keep Google credentials, tokens and sync state outside
  the repository. Decrypted entries are readable in the buffer. Check
  what will be saved, exported or synced. Trial copies stay in
  `.xdg-trial/` after exit.

See the guides for [Babel](docs/babel.md), [links and encrypted entries](docs/files.md),
[export](docs/export.md), [calendars](docs/calendar.md) and
[offline installation](docs/setup.md#org-parser-and-offline-installation).
