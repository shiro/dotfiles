# opencode-claude-quota (vendored, patched)

Vendored copy of [opencode-claude-quota](https://github.com/Caio2a7/opencode-claude-quota)
0.1.1 (MIT, see `LICENSE`), the Claude usage sidebar in the OpenCode TUI. `cli.json`
loads it from here by relative path, so no npm fetch happens and a fresh clone gets the
patched version.

## Patch

Only `resolveAccessToken` in `dist/tui.js` changed (search for `PATCHED`). Upstream
uses `CLAUDE_CODE_OAUTH_TOKEN` whenever it is set and never reads the login file. That
setup-token gets rate limited (HTTP 429) on the usage endpoint almost right away, so
the sidebar went stale for up to 30 minutes at a time.

Token order now matches `config/waybar/claude-usage`:

1. the `claude auth login` file (`~/.claude/.credentials.json`). If it has expired or
   expires within 2 minutes, `claude auth status` runs first with the setup-token
   unset, which refreshes the file without spending usage
2. `CLAUDE_CODE_OAUTH_TOKEN`
3. the login file's error (expired, malformed), or "not found"

## Updating

Download the new tarball, replace `dist/tui.js`, and port the `PATCHED` block:

```sh
curl -fsSL https://registry.npmjs.org/opencode-claude-quota/-/opencode-claude-quota-<version>.tgz | tar xz
```
