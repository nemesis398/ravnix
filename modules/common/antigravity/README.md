# modules/common/antigravity

The home-manager module of Google's Antigravity (`agy`), off by default and
turned on by `ravnix.antigravity.enable`. `default.nix` is the entry and
imports its siblings: `permissions.nix` (this note), `mcp.nix`, `rules.nix`
and `hooks.nix`. The options are in `modules/options/antigravity.nix`. The
settings merge, the `0700` on `~/.gemini` and the auto-updater switch are
described in the header of `default.nix`.

## Command guard and the hooks file

Antigravity's permission rules are a prefix match and miss `bash -c`, a full
path and git global options (see "A deny rule is a first layer, not a guard"
below). `hooks.nix` installs ravnix's PreToolUse guard through
Antigravity's user-level hooks file, `~/.gemini/config/hooks.json`, unless
`ravnix.antigravity.commandGuard.enable = false` (the default follows
`ravnix.antigravity.enable`). The group `ravnix` holds one PreToolUse entry
with matcher `run_command` and one command hook:

```
<store shim> PreToolUse <store ravnix-command-guard>
```

with `timeout` 70, above the shim's 55 s. Both are named by store paths
because Antigravity runs a hook command through `sh -c` without the user's
profile on PATH. `scripts/hooks/shim/agent-hook-shim` translates Antigravity's
hook input to Claude's and the answer back; `tools/ravnix-command-guard`
reads the whole command line and answers allow, ask or deny, denying
`git push` when the shim sets `AGENT_HARNESS=antigravity`.

The merge works like the settings merge: an activation step uses
`claude/settings/cas.sh`, sets only the top-level group `ravnix`, and leaves
every other group as the user left it. A missing file is created with mode
600 in `~/.gemini/config`, made 700 when missing. A file that is not a JSON
object is left untouched with one warning line on stderr. The step records
the group ravnix wrote in `$XDG_STATE_HOME/ravnix/antigravity-hooks.json`
(mode 0600), and a second switch changes nothing. With the command guard or
the module off, only the group `ravnix` is removed, the user's groups stay,
and the state file is deleted. `DRY_RUN` writes nothing.

## Permissions

The default lists live in `permissions.json`; the `${HOME}` placeholder in
their paths is expanded from `config.home.homeDirectory` by
`permissions.nix`, so the repository carries no user's home path. Rules set in
`ravnix.antigravity.permissions` are added after the defaults for each
decision (`allow`, `ask`, `deny`) and are taken verbatim. `permissions.nix`
puts the three lists into `ravnix.antigravity.settings.permissions`, and the
settings merge writes them into `~/.gemini/antigravity-cli/settings.json`.
Antigravity's own "always allow" writes into these lists, so the merge keeps
the user's rules: ravnix records what it declared last in
`$XDG_STATE_HOME/ravnix/antigravity-settings.json` (mode 0600), and on a
switch drops ravnix's old rules from each list, adds ravnix's new ones
without duplicates, and keeps the user's own rules in their order. With
`ravnix.antigravity.enable = false` no permissions are set, and the cleanup
step removes the rules the state file says ravnix added while keeping the
user's rules and deletes the state file.

### Rule syntax

Verified against `agy` 1.5.21 by headless probes (Task 2.0 and Task 2.4
Step 1; the hub's Findings, "Permission rules"). A rule in
`permissions.{allow,ask,deny}` has one of six kinds:

| Kind | Argument | Example |
| --- | --- | --- |
| `command(<prefix>)` | the binary and a subcommand prefix | `command(git push)` |
| `read_file(<absolute path>)` | an absolute path prefix | `read_file(/home/user/.ssh/id_ed25519)` |
| `write_file(<absolute path>)` | an absolute path prefix | `write_file(/home/user/.gnupg)` |
| `mcp(<server>/<tool>)` | server and tool name | `mcp(example/read)` |
| `read_url(<domain>)` | a domain | `read_url(example.test)` |
| `execute_url(<domain>)` | a domain | `execute_url(example.test)` |

`unsandboxed(...)` is deprecated and unused here. A `command(...)` rule is a
prefix that also matches after `&&`, `;` and `env`: with
`deny: ["command(touch)"]`, `cd . && touch a2`, `env touch a4` and
`echo x; touch a6` were denied. It does **not** match through `bash -c` or a
full path: `bash -c "touch a3"` and `/run/current-system/sw/bin/touch a5`
ran. `agy` also has its own safety pre-filter in front of the rules.

A worked example of `~/.gemini/antigravity-cli/settings.json`:

```json
{
  "toolPermission": "always-proceed",
  "permissions": {
    "allow": [ "write_file(/home/user/Git)" ],
    "ask": [ "command(git push)", "command(ssh git@)" ],
    "deny": [
      "command(git push --no-verify)",
      "write_file(/home/user/.ssh)",
      "write_file(/home/user/.gemini/antigravity-cli)",
      "read_file(/home/user/.gemini/antigravity-cli/jetski_state.pbtxt)"
    ]
  }
}
```

### Defaults

`toolPermission = "always-proceed"` already runs commands without asking, so
`allow` stays minimal: it holds only `write_file(<home>/Git)`, the write area
the spec names. Reading, `read_url` and MCP tools have no confirmed wildcard
syntax (Step 1 probed prefixes and paths, not `*`), so they are not listed;
a user adds any they want through `ravnix.antigravity.permissions.allow`.

`ask` holds `command(git push)` (every push) and `command(ssh git@)` (the
YubiKey rule for git hosts reached as `git@`). `execute_url(*)` is left out
because a wildcard domain was not confirmed as valid; for the same reason no
`read_url(*)` or `mcp(*/*)` rule is present.

`deny` holds the rules the spec names that a rule can express:

- `command(git push --no-verify)`, `command(git commit --no-verify)` and
  `command(git -c core.hooksPath)`;
- `command(sudo)`, `command(pkill)`, `command(killall)`;
- the disk writers `command(disko)`, `command(nixos-install)`,
  `command(mkfs)`, `command(wipefs)`, `command(sgdisk)`, `command(parted)`;
- `write_file` of `<home>/.ssh`, `<home>/.claude`, `<home>/.gemini/config`
  and `<home>/.gemini/antigravity-cli` (the settings file that holds the
  rules themselves);
- `read_file` of `<home>/.gemini/antigravity-cli/jetski_state.pbtxt` and
  `<home>/.gemini/config/config.json`.

### A deny rule is a first layer, not a guard

A prefix, path or domain rule cannot read the whole command line or see
through a shell. The following are **not** covered by the default rules and
must be carried by the Phase 5 PreToolUse guard hook, which sees the complete
command:

- `rm -rf` on a variable (`rm -rf "$x"`) or any other expansion that hides the
  target;
- `source` of a secrets file (the file name is not a command prefix);
- `dd` to a device (`dd of=/dev/...`, the argument sits mid-command);
- `--no-verify` anywhere but immediately after the subcommand, such as
  `git commit -m msg --no-verify` or `git push origin main --no-verify`, and
  `git config core.hooksPath` / `git config --global core.hooksPath`
  (`-c` is the only override a prefix catches; `--add`, `--system` and
  shortened flags escape too);
- anything behind `bash -c` (or another shell wrapper) or called by its full
  path (`/run/current-system/sw/bin/sudo`, ...), which the Step 1 probe
  showed to run past a prefix rule;
- `write_file` outside the workspace, `<home>/Git` and the scratch
  directory: rules have no negation, and the workspace path is not known to a
  public module;
- `git fetch`, `git pull`, `git clone` and `git ls-remote` to the git hosts:
  the host is an argument, and the hosts are private values of the user's
  flake, while `command(ssh git@)` covers only `ssh`;
- `execute_url` to any domain while no wildcard rule is confirmed, and any
  `read_url` or `mcp` rule the user has not named.

### Live matrix

Task 2.4 Step 4 (lead) probes each default deny and ask rule live in a
headless `agy` session and records the result per rule here.

## Known findings

- **Rule 4 of AGENTS.md:** the state-tracked settings merge in `default.nix`,
  the hooks merge in `hooks.nix` and the project handling of the MCP sync in
  `mcp.nix` are logic in Bash and jq, not thin glue. The maintainer accepted
  them for now; their port to an Odin tool, behind the existing tests
  `tests/antigravity/settings.nix`, `tests/antigravity/hooks.nix` and
  `tests/antigravity/mcp-module.nix`, is open.
- **Project server names:** a project's servers are named `project-NAME`, which
  can collide with a global server of that very name; Antigravity refuses
  duplicate names.
