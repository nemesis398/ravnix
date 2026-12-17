# ravnix-mcp-bridge

Runs `mcp-proxy`'s streamable-HTTP client with a bearer token from the
environment or the Bitwarden vault, and keeps the token out of every argument
list. Bash, written for ravnix, carried by the Antigravity module: Antigravity
does not expand `${VAR}` in an HTTP MCP server's headers, so an HTTP server
with a bearer token becomes a stdio server running this bridge.

```
ravnix-mcp-bridge --token-var NAME --url URL [--header KEY VALUE]...
```

## What it does

1. **The token.** If the environment variable `NAME` is set and non-empty, its
   value is the token and `rbw` is not called. Otherwise `NAME` is looked up in
   the same table `ravnix.shell.secretEnv` writes for `with-secret-env`
   (`packages/with-secret-env/README.md`): `$RAVNIX_SECRET_ENV`, else
   `${XDG_CONFIG_HOME:-~/.config}/ravnix/secret-env`. A line is
   `NAME=item` (the item is the name or id of a Bitwarden item, never a
   value); the item is read with `rbw get -- ITEM`. A set-but-empty environment
   variable falls back to the table, as in `cm`. The vault must already be
   unlocked: a failed `rbw unlocked` is exit 75 with
   `the vault is locked; unlock it with ai-unlock`; the bridge never prompts
   for a password.
2. **`mcp-proxy`.** The token is exported as `API_ACCESS_TOKEN`, and the
   bridge `exec`s:

   ```
   mcp-proxy --transport streamablehttp [-H KEY VALUE]... URL
   ```

   headers go through `-H KEY VALUE` in the order given. `mcp-proxy` and
   `rbw` are this package's own: `RAVNIX_MCP_PROXY` and `RAVNIX_RBW` default
   to their store paths, so an MCP client started without the user's profile
   on its PATH still finds both. Either variable overrides the pinned path.
   The `rbw` must be the one whose agent runs: an `rbw` client that meets an
   agent of another version stops it, which locks the vault and takes the SSH
   agent away. The package's `rbwPackage` defaults to ravnix's `rbw-ng`, and
   the Antigravity module builds the bridge with `programs.rbw.package`.

## Errors and exit codes

`mcp-proxy` is not started on any error.

| Condition | Exit | Message on stderr |
| --- | --- | --- |
| no `NAME` in the environment, and no readable table | 1 | `ravnix-mcp-bridge: NAME is not set in the environment and there is no secret table at PATH; set ravnix.shell.secretEnv.NAME in your flake` |
| no `NAME=` line with a non-empty item in the table | 1 | `ravnix-mcp-bridge: NAME is not set in the environment and not mapped in PATH; set ravnix.shell.secretEnv.NAME in your flake` |
| `rbw` is missing (`RAVNIX_RBW` is not an executable path, or no `rbw` on the PATH) | 1 | `ravnix-mcp-bridge: rbw is not installed` |
| `rbw unlocked` fails | 75 | `ravnix-mcp-bridge: the vault is locked; unlock it with ai-unlock` |
| `rbw get` fails or prints an empty value | 1 | `ravnix-mcp-bridge: could not read NAME from rbw` or `ravnix-mcp-bridge: NAME is empty in rbw` |
| `RAVNIX_MCP_PROXY` is not executable | 127 | the shell's `exec: …: not found` |

Exit 75 is for a locked vault in a headless run (an MCP server started by an
agent, a cron job, a worker on the server): the bridge fails at once instead
of hanging on a pinentry prompt.

Usage errors (no `--token-var`, no `--url`, an option without its values, a
name that is no shell variable name, an empty URL, an unknown option) print
the usage on stderr and exit 2; `--help` prints it on stdout and exits 0.

## What it keeps out of reach

- **A command line.** The token is read into a shell variable and exported by
  `export`, a builtin; it is on no argument list, so `ps` and
  `/proc/<pid>/cmdline` do not show it. `API_ACCESS_TOKEN` is the only
  place it reaches `mcp-proxy`, which is where `mcp-proxy` reads it.
- **A trace.** Tracing is turned off first (`set +x +T`), whatever `bash -x`,
  `SHELLOPTS` or `PS4` say, before the token is read, so no trace line holds
  it.
- **An earlier `rbw` child.** The token is read before anything is exported,
  so the `rbw unlocked` and `rbw get` children see no token.
- **`rbw`'s error output.** What `rbw` writes to stderr is thrown away, so a
  failing read cannot spill the token.
- **An inherited `API_ACCESS_TOKEN`.** It is overwritten with the resolved
  token before `mcp-proxy` starts.

## Tests

`tests/ravnix-mcp-bridge.test.sh`, the check `bin-ravnix-mcp-bridge`: `rbw`
and `mcp-proxy` are stand-ins. Covers the environment variable winning over
the vault, the mapping through `rbw` (the default table,
`XDG_CONFIG_HOME`, `RAVNIX_SECRET_ENV`), a locked vault as exit 75 with no
`rbw get` and no prompt, an unmapped name, a missing or messy table, a
missing `rbw` or `mcp-proxy`, an absolute `RAVNIX_RBW` used without `rbw` on
the PATH and a missing absolute `RAVNIX_RBW` that does not fall back, a
failed or empty `rbw get` and its stderr, a set-but-empty environment
variable falling back, an item name that starts with a dash, an item with an
equals sign, a token with spaces, a dollar sign, backticks and a newline
reaching `mcp-proxy` byte for byte, extra headers in order with empty and
dash-leading values, the option order, the exit status of `mcp-proxy`,
inherited `API_ACCESS_TOKEN`, and that under `bash -x` and
`SHELLOPTS=xtrace`, from the vault and from the environment, the token is in
no trace line, no output, no argument vector, no `/proc` command line and no
`rbw` argument. The check also greps the built script for the pinned
`mcp-proxy` and `rbw` store paths.

## Findings not fixed

- `RAVNIX_MCP_PROXY` is not checked before `exec`: a missing one is the
  shell's 127. The package's own pinned path exists at build time.
- The vault can lock between `rbw unlocked` and `rbw get`, the same pattern
  as `with-secret-env` and `cm`: the unlocked check passes and the read that
  follows can still fail or ask for a password there.
- The newlines at the end of a token are dropped, as in `with-secret-env`:
  `rbw get` ends its output with one, and the shell's command substitution
  cannot tell it from the token's own. Newlines inside a token are kept.
- The token is in `mcp-proxy`'s environment, which the user can read in
  `/proc/<pid>/environ`; that is where `mcp-proxy` takes it from.
