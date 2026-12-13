# zinit-svn-patch

This plugin patches Zinit so `zinit ice svn` works without Subversion, by
redirecting those operations to `git sparse-checkout`.

- `.zinit-mirror-using-svn` — install, check, and update SVN snippets via git
- `.zinit-two-paths` — treat a `.git` directory as an SVN snippet so
  `zinit update` / `zinit status` keep `ICE[svn]`
- `.zinit-update-or-status-snippet` — git-based `zinit status` for SVN
  snippets

```sh
zinit ice svn
zinit snippet OMZP::fancy-ctrl-z
```

## Status patch

The status patch is on by default. Disable it with:

```sh
ZINIT_SVN_PATCH_STATUS=0
```

`ZINI_SVN_PATCH_STATUS=0` is still accepted as a legacy alias.

## Limitations

Install, update, and status of SVN snippets only — not full Subversion
compatibility.

- Snippet URLs must contain `/trunk/<subfolder>`. `/branches/...`,
  `/tags/...`, and repo-root `/trunk` are not supported.
- `ver` ice accepts a branch name only, not a tag or commit SHA.
- Nested paths that collide with the subfolder name (for example
  `a/b/a`) are not handled.

## Notes

- `zinit self-update` re-sources Zinit's `zinit*.zsh` files, which reverts these
  patches. On Zinit `main`, that reload happens only when `self-update` actually
  pulls new commits.
- `zinit status --all` and `zinit update --all` both run `self-update`
  first via `.zinit-update-or-status-all`. If Zinit is already up to date,
  the patches stay in place; if new commits are pulled, snippet status
  and update will not work as expected until the plugin is loaded again.
