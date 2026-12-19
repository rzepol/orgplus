# Releasing orgplus

[orgplus](../README.md) · [Contributing](../CONTRIBUTING.md) · [Changelog](../CHANGELOG.md)

## First public snapshot

A working repository may include private planning notes and older commits
with personal paths. Review the public tree and its history separately.
Removing a file from the latest revision leaves previous copies in history.

For a first publication without development history, unpack the checked
source archive into an empty directory outside the working checkout.
Inspect the contents, including hidden files. Start the public repository
from those files with a new Git history. Preserve the author credits,
licenses and third-party notices. Check the name and email configured for
the first public commit. Leave the original repository and remotes intact.

The source archive includes the tests, fixtures, CI workflow, help, example
and build scripts. It excludes Git history, planning notes, locally built
parsers, test dependencies and trial data. The export rules only apply to
archives. Review the contents for private data even if all checks pass.

## Prepare a version

1. Choose a version in [version.lua](../lua/orgplus/version.lua). Use
   `MAJOR.MINOR.PATCH` with a suffix such as `-alpha.1` for previews.
   Use the same version with a leading `v` for the eventual Git tag.
2. Put that version first in the [changelog](../CHANGELOG.md). Keep it
   marked unreleased until the release date is set. Document changes to
   defaults, file writes, dependencies and migration steps.
3. Review [notices](../THIRD_PARTY_NOTICES.md) and [security reporting](../SECURITY.md).
   Before inviting reports, enable private vulnerability reporting or
   document a working private contact. Check the setup examples against
   the public clone URL once it is known.
4. Run `make lint`, `make ci` and `git diff --check`. Check that the
   reviewed revision contains all new files. Keep local credentials and
   genuine calendar data out of fixtures and history.

## Verify the artifact

Run `make dist-check` from a Git checkout of the reviewed commit. It uses
`HEAD` by default. Pass `REF=<commit>` to select another revision. Staged,
unstaged and untracked edits are excluded. The build uses Git with
`archive --mtime` support, tar, gzip and sha256sum. It writes a versioned
archive and checksum to `dist/` after lint and the fast tests pass in an
extracted copy. `make dist` only builds the files.

For example, verify the preview in a new temporary directory.

```sh
cd dist
name=orgplus-0.1.0-alpha.1
sha256sum -c "$name.tar.gz.sha256"
tar -tzf "$name.tar.gz"
scratch=$(mktemp -d)
tar -xzf "$name.tar.gz" -C "$scratch"
cd "$scratch/$name"
bin/trial
```

Check `:checkhealth orgplus` for the correct version and path. Open
`:help org-quickstart`, file a task with `:Org capture t`, and find it
with `:Org agenda n`. Verify that the original Org files are untouched.

## Publish

Verify the public checkout with GitHub Actions. Review the minimum-version
and integration jobs and investigate any nightly failures. Record platform
or integration limits in the release notes. Tag the exact reviewed public
commit and attach its verified archive and checksum. Mark preview versions
as prereleases. Check installation from the published source.

The build and CI jobs do not create commits, tags, repositories or releases.
