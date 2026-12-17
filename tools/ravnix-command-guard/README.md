# ravnix-command-guard

The PreToolUse command guard for ravnix's hard command rules. Antigravity's
permission rules are a prefix match and do not see through a full path, a
shell wrapper or a git global option (`modules/common/antigravity/README.md`,
"A deny rule is a first layer, not a guard"). This tool reads the whole
command line the way a shell does, and answers one of three decisions. In
Antigravity it runs behind the hook shim (`scripts/hooks/shim/agent-hook-shim`),
which gives it Claude Code's PreToolUse JSON.

## The hook contract

Input is Claude Code's PreToolUse JSON on standard input:

```json
{"tool_name": "Bash", "tool_input": {"command": "..."}}
```

Any tool other than `Bash` is allowed without output. The guard always exits
0 and writes to standard output only in the two decision cases:

- allow: nothing, exit 0;
- deny:
  `{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"<rule and why>"}}`
- ask: the same with `"permissionDecision":"ask"`.

The home directory comes from `$HOME`; there is no configuration file and no
private value in the tool. `AGENT_HARNESS` decides the one environment-dependent
rule: `git push` asks in Claude Code and is denied when
`AGENT_HARNESS=antigravity`, because `agy` may not push.

## Rules

Deny:

- `--no-verify` (or an unambiguous prefix of it) on `git commit`, `push`,
  `merge`, `pull`, `am` and `rebase`, and `-n` (or an option cluster
  containing it) on `git commit`. A message or quoted argument that only
  mentions the flag is data.
- `core.hooksPath` set for one command (`git -c`, `git --config-env`,
  `GIT_CONFIG_PARAMETERS`, `GIT_CONFIG_KEY_<n>`) or written, unset, renamed,
  removed or edited by `git config`. `include.path` and `includeIf.*` are
  covered too, since they can load a configuration that sets it.
- `sudo` and `doas`; `pkill` and `killall`.
- Disk writers: `disko`, `nixos-install`, `mkfs*`, `wipefs`, `sgdisk`,
  `parted`, `fdisk`, and `dd` with `of=/dev/...`.
- `rm` with `-r` (or `-R`) and `-f` (`--recursive`, `--force`) on an argument
  holding `$`, a backtick or a glob (`*`, `?`, `[`).
- Writes into `~/.ssh`, `~/.claude`, `~/.gemini/config` and
  `~/.gemini/antigravity-cli` by output redirection (`>`, `>>`, `>|`,
  `&>`, `&>>`, `<>`, fd-prefixed redirections), `tee`, `cp`, `mv`,
  `install`, `ln` (destination, or `-t`/`--target-directory`) and `sed -i`.
- Any line that names `jetski_state.pbtxt` or `.gemini/config/config.json`,
  so a shell `cat` cannot read what `read_file` rules forbid.

Ask:

- `git push` with any remote, including `-n` / `--dry-run`. It is denied
  instead when `AGENT_HARNESS=antigravity`. No other command asks: the ask
  scope is push only.

A deny outweighs an ask across the commands of one line. When the input is
not JSON or the command cannot be parsed (an unclosed quote or substitution,
or a nesting limit), the guard denies if the raw text mentions one of the
rule words (`--no-ver`, `hooksPath`, a protected path, a disk writer, `rm`,
`git`, and so on) and allows otherwise.

## Reading the command

The command is tokenized like a POSIX shell: single and double quotes,
backslash escapes, comments, `;` `&&` `||` `|` `&` and newlines, command
substitutions `$( )` and backticks, process substitutions `<()` `>()`,
redirections, heredocs and here-strings. The commands inside substitutions
and the `-c` text of `bash`, `sh`, `zsh`, `dash`, `ksh`, `mksh` and `ash` are
parsed too, as are `eval`, `nix-shell --run`, `script -c`, `su -c`, `flock -c`,
`git rebase --exec` and git aliases defined with `-c` or written by a
`git config` earlier in the command. A heredoc or here-string is data unless
a shell command already seen in that simple command reads standard input as
its script.

Command names are read by base name, so a full path such as
`/run/current-system/sw/bin/sudo` or `/usr/bin/git` matches, and a dashed git
builtin such as `git-commit` or `/usr/lib/git-core/git-push` is read as that
subcommand. Wrappers are stripped before the command is judged: `env`,
`sudo`, `doas`, `timeout`, `nice`, `nohup`, `xargs`, `command`, `exec`,
`time`, `stdbuf`, `setsid` and `flock` (with their own options and `NAME=VALUE`
assignments skipped). Git global options are skipped before the subcommand:
`-c k=v`, `-C dir`, `--git-dir`, `--work-tree`, `--no-pager`, `--config-env`,
`--namespace`, `--super-prefix`, `--attr-source`, `--list-cmds` and any
other `-...` option.

The protected-path check takes `~/`, `$HOME/`, `${HOME}/` and absolute paths
under `$HOME`, normalizes `.` and `..`, and matches a directory itself or a
path below it. A read of the same path is left alone: `cat ~/.ssh/config` is
not a write.

## Layout and checks

`main.odin` holds the contract, JSON input and output, `parser.odin` the
shell reader, `judge.odin` the rules, and `fallback.odin` the raw rule-word
match. `tests/` has a case for each rule and form in `core:testing`; the
bench reads `bench/input.json`, one safe command line that walks the reader
and every rule, and `bench/baseline.json` holds its callgrind count.

## Known gaps

These are deliberately open; the guard raises the cost of a mistake, not a
determined bypass.

- Commands built at run time are not resolved: a variable holding a command
  or path (`"$CMD"`, `echo x > "$TARGET"`), a shell function or alias,
  `find -exec`, `xargs` arguments appended from its input, or a script file
  given to `bash script.sh` or `sh` on standard input cannot be seen. An
  argument that is only a variable is flagged by the `rm` rule but not by
  the protected-path rule.
- A heredoc body read by a program other than a shell is data, so a command
  substitution inside an unquoted heredoc (`cat <<EOF` with `$(...)`) is
  not inspected, even though the shell expands it before the program sees
  it.
- Git aliases already stored in git config are not read; only ones given
  with `-c` or written by `git config` in the same command are followed.
- Relative paths and `~user` forms are not resolved against the current
  directory: `cd ~/.ssh && echo x > authorized_keys` gets past the
  protected-path rule.
- `${VAR}` expansions other than `${HOME}` are not expanded, and a command
  substitution inside a parameter expansion (`${x:-$(sudo ...)}`) is not
  inspected.
- `dd` is checked only for a literal `of=/dev/...`; `of=$DEV` is not.
- The `rm` rule follows its exact scope: a literal target such as `/` or
  `~/` without `$`, a backtick or a glob is not denied.
- Write tools other than the listed ones are not checked for the protected
  directories: `dd`, `rsync`, `curl -o`, `python`, editors and others.
- A heredoc registered before the shell command that reads it (for example
  `<<EOF bash`) is treated as data, because the shell is looked for in the
  words already read on that simple command.
- `command -v`/`-V` queries and `echo` arguments are treated as data, which is
  intended; a command name that happens to contain a rule word as a separate
  word (`echo git`) is also data, while in the raw fallback for malformed
  input any rule word denies.
- Inputs over 16 MiB, nesting deeper than 64 substitutions, or more than 64
  nested command texts take the raw-text fallback instead of being parsed.
- The fallback is conservative: a malformed input that merely mentions
  `git`, `cp` or another rule word is denied.
