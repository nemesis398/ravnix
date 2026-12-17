# ravnix-command-guard

The PreToolUse command guard for ravnix's hard command rules. Antigravity's
permission rules are a prefix match and do not see through a full path, a
shell wrapper or a git global option (`modules/common/antigravity/README.md`,
"A deny rule is a first layer, not a guard"). This tool reads the whole
command line the way a shell does, and answers one of three decisions. In
Antigravity it runs behind the hook shim (`scripts/hooks/shim/agent-hook-shim`),
which gives it Claude Code's PreToolUse JSON.

## Threat model

The guard stops an agent's mistakes and shortcuts, not a determined
adversary. It is a layer in front of `agy`'s own permission rules, not a
sandbox: it reads the command text it is given and does not run the command,
watch the filesystem or control what the process can reach. Every gap it
leaves open is named under "Known gaps" below.

## The hook contract

Input is Claude Code's PreToolUse JSON on standard input:

```json
{"tool_name": "Bash", "tool_input": {"command": "..."}}
```

A tool other than `Bash` is allowed without output, except agy's
`send_command_input` and any tool whose name contains `command_input` or
`terminal`: that tool feeds text into a running shell, so the guard judges
every string value in its `tool_input`, recursively, as a command line and
denies if any of them is denied. The guard always exits 0 and writes to
standard output only in the two decision cases:

- allow: nothing, exit 0;
- deny:
  `{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"<rule and why>"}}`
- ask: the same with `"permissionDecision":"ask"`.

An input that cannot be read at all is answered with a static deny and exit
0, so a failure at this layer is never an allow.

The home directory comes from `$HOME`; there is no configuration file and no
private value in the tool. `AGENT_HARNESS` decides the one environment-dependent
rule: a push (`git push`, `jj git push`) asks in Claude Code and is denied when
`AGENT_HARNESS=antigravity`, because `agy` may not push.

## Rules

Deny:

- `--no-verify` (or an unambiguous prefix of it) on `git commit`, `push`,
  `merge`, `pull`, `am` and `rebase`, and `-n` (or an option cluster
  containing it) on `git commit`. A message or quoted argument that only
  mentions the flag is data. `git rebase -x <cmd>`, `-x<cmd>` and
  `--exec=<cmd>` have `<cmd>` judged as a command.
- `core.hooksPath` set for one command (`git -c`, `git --config-env`,
  `GIT_CONFIG_PARAMETERS`, `GIT_CONFIG_KEY_<n>`, also when assigned through
  `export`, `declare`, `typeset`, `readonly` or `local`) or written, unset,
  renamed, removed or edited by `git config`. `include.path` and
  `includeIf.*` are covered too, since they can load a configuration that
  sets it.
- A write by output redirection (`>`, `>>`, `>|`, `&>`, `&>>`, `<>`,
  fd-prefixed redirections), `tee`, `sed -i`, or the destination of `cp`,
  `mv`, `install` or `ln` into `~/.ssh`, `~/.claude`, `~/.gemini/config`,
  `~/.gemini/antigravity-cli`, any `.git/config`, any `.git/hooks/` below
  it, `~/.gitconfig` or `~/.config/git/config`. For `mv`, every source is
  checked too (moving a protected directory away is a write to it); for
  `ln`, a source that is protected is denied (a link to a protected
  directory); for `cp`, `mv`, `install` and `ln` the path `dest/basename(src)`
  is checked too, since the destination may be a directory.
- Privilege escalation: `sudo`, `doas`, `su` (any form, including `su -c`),
  `pkexec`, `run0`, `sudoedit`, and `machinectl shell`; `pkill` and
  `killall`.
- Disk writers: `disko`, `nixos-install`, `mkfs*`, `wipefs`, `sgdisk`,
  `parted`, `fdisk`, and `dd` with `of=/dev/...`.
- `rm` with `-r` (or `-R`) and `-f` (`--recursive`, `--force`) on an argument
  holding `$`, a backtick or an unquoted glob (`*`, `?`, `[`).
- Any line whose words name `jetski_state.pbtxt` or
  `.gemini/config/config.json`, so a shell `cat` cannot read what `read_file`
  rules forbid. An unquoted glob in the path is matched against both names.
- A `git -c` setting whose value git runs as a command: `core.fsmonitor`,
  `core.sshCommand`, `core.editor`, `core.pager`, `sequence.editor`,
  `diff.external`, `credential.helper` starting with `!`, and `alias.*`
  starting with `!`. `git config` writing one of the same keys is judged the
  same way. `git -c help.autocorrect=<enabled>` asks like a push (denies under
  `AGENT_HARNESS=antigravity`), since git may then run a mistyped push.
- `git send-pack`, `git subtree push` and `jj git push`, which count as
  pushes.
- The command of `git submodule foreach`, and the command of
  `find ... -exec`, `-execdir`, `-ok` and `-okdir`.
- A command name, write target or protected-file word holding an unquoted
  glob is matched as a pattern against the guarded command names and the
  protected paths, and denied on a match (`sud[o] id`, `su?o id`,
  `~/.ss[h]/authorized_keys`, `~/.gemini/config/config.js?n`).
- The word after `function` and the optional name after `coproc` are skipped
  so the body after them is still read. `builtin` is treated as a wrapper.

Ask:

- `git push` with any remote, including `-n` / `--dry-run`, and `jj git
  push`. They are denied instead when `AGENT_HARNESS=antigravity`. No other
  command asks: the ask scope is push only.

A deny outweighs an ask across the commands of one line (or across the string
values of a `send_command_input` tool call). When the input is not JSON or
the command cannot be parsed (an unclosed quote or substitution), the guard
removes quotes and backslashes from the text, denies if the result mentions
one of the rule words (`--no-ver`, `hooksPath`, a protected path, a disk
writer, `rm`, `git`, and so on), and allows otherwise. Hitting one of the
guard's own limits (input over 16 MiB, JSON nesting over 64, shell nesting
over 64, more than 64 queued command texts, more than 32 wrapper frames, a
brace expansion past 256 words, or a case nesting past 64) denies outright
with the limit reason rather than taking the fallback.

## Reading the command

The command is tokenized like a POSIX shell: single and double quotes,
backslash escapes, comments, `;` `&&` `||` `|` `&` and newlines, command
substitutions `$( )` and backticks, process substitutions `<()` `>()`,
redirections, heredocs and here-strings. `$'...'` is decoded in full (`\xHH`,
octal `\NNN`, `\uHHHH`, `\UHHHHHHHH`, `\cX`, `\e`, `\a`, `\b`, `\f`, `\v`,
`\n`, `\r`, `\t`, `\\`, `\'`, `\"`). Unquoted brace lists `{a,b}` (nested
too) are expanded into the words they become before judging. Unquoted glob
characters are kept as pattern markers; quoted ones stay literal. A `case
WORD in PATTERN) LIST ;; ... esac` is read as shell grammar: the subject and
the patterns are data, while every command in a LIST is judged, so `case x
in *) echo ok;; esac` allows and `case x in *) sudo id;; esac` denies.
`$(( ))` and `(( ))` are arithmetic data; command substitutions inside them
are still scanned and judged. The commands inside substitutions and the `-c`
text of `bash`, `sh`, `zsh`, `dash`, `ksh`, `mksh` and `ash` are parsed too,
as are `eval`, `nix-shell --run`, `script -c`, `flock -c`, `git rebase
--exec` and git aliases defined with `-c` or written by `git config` earlier
in the command. A heredoc or here-string is data unless a shell command,
`source` or `.` already seen in that simple command reads standard input as
its script. `source` and `.` also judge the inner text of a process
substitution `<(...)` and, as an approximation of what `echo` or `printf`
prints, its arguments without the first word.

Command names are read by base name, so a full path such as
`/run/current-system/sw/bin/sudo` or `/usr/bin/git` matches, and a dashed git
builtin such as `git-commit` or `/usr/lib/git-core/git-push` is read as that
subcommand. Wrappers are stripped before the command is judged: `env`
(including clustered short options and `-S`), `timeout`, `nice`, `nohup`,
`xargs`, `command`, `exec`, `time`, `stdbuf`, `setsid`, `flock`, `builtin`,
`nix develop -c|--command`, `nix shell -c|--command`, `nix run INSTALLABLE
-- ARGS` (the installable's main program is read from the attribute after
`#`, so `nixpkgs#git -- push` is judged as `git push`, while other installables
have `ARGS` judged only as arguments), `direnv exec DIR`, `watch`, `strace`,
`ltrace`, `systemd-run`, and `trap 'CMD' SIGNALS` (which judges `CMD`).
Git global options are skipped before the subcommand: `-c k=v`,
`-C dir`, `--git-dir`, `--work-tree`, `--no-pager`, `--config-env`,
`--namespace`, `--super-prefix`, `--attr-source`, `--list-cmds` and any
other `-...` option.

The protected-path check resolves `~`, `$HOME`, `${HOME}` and absolute paths
to normalized segments (`//`, `.` and `..` resolved fully), matches a
directory itself or a path below it, and matches glob components as
patterns against the protected names. A read of the same path is left alone:
`cat ~/.ssh/config` is not a write.

## Layout and checks

`main.odin` holds the contract, JSON input and output, `parser.odin` the
shell reader, `judge.odin` the rules, word markers and glob matcher, and
`fallback.odin` the raw rule-word match.
`tests/` has a case for each rule and form in `core:testing`; every deny or
ask case names the reason it expects and fails if the parse fallback is what
denied, unless it is a fallback test. The bench reads `bench/input.json`, one
safe command line that walks the reader and every rule, and
`bench/baseline.json` holds its callgrind count.

## Known gaps

These are deliberately open; the guard raises the cost of a mistake, not a
determined bypass.

- Commands built at run time are not resolved: a variable holding a command
  or path (`"$CMD"`, `echo x > "$TARGET"`), a shell function or alias body
  called with arguments, `xargs` arguments appended from its input, and a
  pipeline into a shell (`echo sudo id | sh`, `base64 -d | bash`). A pipe
  into a shell is not followed because the shell reads standard input, which
  is not in the command line.
- Scripts read from files are not opened: `bash script.sh`, `source file.sh`
  and `sh < script.sh` are judged only as commands, not by reading the file.
  The guard has no filesystem access on purpose.
- `~user` paths are not resolved, and relative paths are not resolved against
  the current directory: `cd ~/.ssh && echo x > authorized_keys` gets past
  the protected-path rule. Relative `.git/config` and `.git/hooks/` paths are
  matched by their components, but other relative paths are not.
- `${VAR}` expansions other than `${HOME}` are not expanded, and a command
  substitution inside a parameter expansion (`${x:-$(sudo ...)}`) is not
  inspected, because `${...}` is only balanced, not parsed.
- A heredoc body read by a program other than a shell, `source` or `.` is
  data, so a command substitution inside an unquoted heredoc (`cat <<EOF`
  with `$(...)`) is not inspected, even though the shell expands it before
  the program sees it.
- `source <(...)` is judged by inspecting the inner command and, as a
  heuristic, its arguments without the first word; the actual output of a
  non-literal command such as `source <(cat script)` cannot be known without
  running it.
- Git aliases already stored in git config are not read; only ones given
  with `-c` or written by `git config` in the same command are followed.
  The same goes for other command-running configuration keys not listed in
  the rules (`filter.*`, `merge.*.driver`, `diff.*.command`, ...).
- Git's `--config-env` value and `GIT_CONFIG_KEY_<n>` / `GIT_CONFIG_VALUE_<n>`
  pairs do not have their value judged as a command when the value comes from
  the environment; only hooks-path keys are matched there.
- Writes to git's configuration through a worktree's `.git` file or a
  `$GIT_DIR` elsewhere are not resolved; only path components `.git/config`
  and `.git/hooks` are recognized.
- `find -exec` and `git submodule foreach` judge their command words
  statically; `{}` expansion and variables inside them are not evaluated.
- `dd` is checked only for a literal `of=/dev/...`; `of=$DEV` is not.
- The `rm` rule follows its exact scope: a literal target such as `/` or
  `~/` without `$`, a backtick or an unquoted glob is not denied.
- Write tools other than the listed ones are not checked for the protected
  directories: `dd`, `rsync`, `curl -o`, `python`, editors and others.
- A heredoc registered before the shell command that reads it (for example
  `<<EOF bash`) is treated as data, because the shell is looked for in the
  words already read on that simple command.
- `command -v`/`-V` queries and `echo` arguments are treated as data, which is
  intended; a command name that happens to contain a rule word as a separate
  word (`echo git`) is also data.
- `gh repo sync` and `gh pr merge` write through the GitHub API rather than
  git's local hooks and refs, so the guard does not treat them as pushes or
  deny them under `AGENT_HARNESS=antigravity`.
- `nix run` reads the program name from the attribute after `#`
  (`nixpkgs#git`, `pkgs.git`); an installable whose attribute differs from
  its main program, such as a store path or a local wrapper package, has its
  arguments judged only as arguments.
- A `send_command_input` value is judged as a command line on its own; text
  typed later at an interactive prompt there, or a command split across two
  values, is not joined with the earlier text.
- `ln -s ~/.ssh/config ./c` (like `mv ~/.ssh/config ./c`) is denied on
  purpose: a link or move out of a protected directory is treated as a write
  into it, which is stricter than checking only the destination.
- The fallback for unparseable input matches rule words literally after
  removing quotes and backslashes; a glob-split word such as `sud[o]` in an
  unparseable line is not pattern-matched there, though it is in a parsed
  one. The fallback is conservative: a malformed input that merely mentions
  `git`, `cp` or another rule word is denied.
- Inputs over 16 MiB, JSON nesting over 64, shell nesting over 64, more than
  64 queued command texts, more than 32 wrapper frames, a brace expansion
  past 256 words, or a case nesting past 64 are denied with the limit reason;
  the guard does not attempt to parse them.
