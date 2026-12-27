# cm

Runs Claude Code on the MiniMax plan, or with `--deepseek` on DeepSeek's
Anthropic-compatible API. Bash, written for ravnix, installed by
`modules/common/scripts.nix`.

```
cm [--deepseek] [CLAUDE ARGUMENTS...]
```

Everything after the optional first word `--deepseek` is passed to `claude`
verbatim: spaces, empty arguments and a later `--deepseek` included. Only a
first argument of `--deepseek` selects DeepSeek; anywhere else the word is
part of the prompt or a Claude Code option.

## What it does

- **MiniMax, the default mode.** The key comes from `MINIMAX_API_KEY` when it
  is set and non-empty, otherwise from the Bitwarden item named by
  `ravnix.scripts.cm.minimaxItem` (the session variable `CM_MINIMAX_ITEM`).
  `cm` exports `ANTHROPIC_BASE_URL=https://api.minimax.io/anthropic`,
  `ANTHROPIC_AUTH_TOKEN` with that key, `CLAUDE_CODE_AUTO_COMPACT_WINDOW=524288`
  and these models (the MiniMax plan serves DeepSeek V4.1 Flash too):

  | Variable | Model |
  | --- | --- |
  | `ANTHROPIC_MODEL` (the session's start) | `DeepSeek-Flash[1m]` |
  | `ANTHROPIC_DEFAULT_FABLE_MODEL` | `MiniMax-M4[1m]` |
  | `ANTHROPIC_DEFAULT_OPUS_MODEL` | `DeepSeek-Flash[1m]` |
  | `ANTHROPIC_DEFAULT_SONNET_MODEL` | `DeepSeek-Flash[1m]` |
  | `ANTHROPIC_DEFAULT_HAIKU_MODEL` | `MiniMax-M3.1-Flash[1m]` |

- **DeepSeek, with a first `--deepseek`.** The flag is dropped. The key comes
  from `DEEPSEEK_API_KEY` when it is set and non-empty, otherwise from the
  Bitwarden item named by `ravnix.scripts.cm.deepseekItem` (the session
  variable `CM_DEEPSEEK_ITEM`). `cm` exports
  `ANTHROPIC_BASE_URL=https://api.deepseek.com/anthropic`, `ANTHROPIC_AUTH_TOKEN`
  with that key, and all five model variables as `deepseek-flash`. No compact
  window is set, and an inherited `CLAUDE_CODE_AUTO_COMPACT_WINDOW` is removed.
- **Both modes set `CLAUDE_CODE_AUTO_MODE_SERVER=0`, for now.** Neither
  endpoint runs auto mode's server-side safety check, so without it auto mode
  refuses every action that needs the check. With it, Claude Code asks the
  session's own provider to judge the action, a weaker guard than Anthropic's.
  Claude Code ignores the `0` from 2027-02-16
  ([docs](https://code.claude.com/docs/en/auto-mode-classifier-billing)).
- **Both modes** remove an inherited `ANTHROPIC_API_KEY`, `MINIMAX_API_KEY`,
  `DEEPSEEK_API_KEY`, `CLAUDE_CODE_USE_BEDROCK`, `CLAUDE_CODE_USE_VERTEX`,
  `CLAUDE_CODE_USE_FOUNDRY`, `ANTHROPIC_CUSTOM_HEADERS` and
  `ANTHROPIC_SMALL_FAST_MODEL`: the session sees neither mode's key outside
  `ANTHROPIC_AUTH_TOKEN`, and nothing sends it to another provider, adds a
  header or names a model the endpoint lacks. An inherited
  `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_BASE_URL` and model variables are
  overridden. Both finish with `exec claude "$@"`.

## Errors and exit codes

`claude` is not run on any error, and `cm` does not prompt for a password
itself.

| Condition | Exit | Message on stderr |
| --- | --- | --- |
| item option is null and no environment key is set | 1 | `cm: set ravnix.scripts.cm.minimaxItem in your flake` (`.deepseekItem` with `--deepseek`) |
| `rbw` is not on the PATH | 1 | `cm: rbw is not installed` |
| `rbw unlocked` fails | 75 | `cm: the vault is locked or rbw is not logged in; unlock it with ai-unlock` |
| `rbw get` fails or prints nothing | 1 | `cm: could not read the key from rbw` |

Exit 75 is for a locked vault or a logged-out `rbw` in a headless run (a cron
job, a worker on muninn): `cm` fails at once instead of hanging on a pinentry
prompt.

## What it keeps out of reach

- **A command line.** The key is read into a shell variable and passed to
  `claude` by `export`, a builtin; it is on no argument list.
- **A trace.** Tracing is turned off first, whatever `bash -x`, `SHELLOPTS` or
  `PS4` say, before the key is read, so no trace line holds it.
- **An earlier `rbw` child.** The key is read before anything is exported, so
  the `rbw get` child and the `rbw unlocked` check see no token.
- **`rbw`'s error output.** What `rbw` writes to stderr is thrown away, so a
  failing read cannot spill the key.
- **A shell syntax in the item name.** The item options have the `rbwItem`
  type, which refuses a double quote, a dollar sign, a backtick, a backslash,
  a newline and the empty string, so home-manager can write `CM_MINIMAX_ITEM`
  and `CM_DEEPSEEK_ITEM` into the profile script without an item name becoming
  shell syntax.

## Tests

`tests/cm.test.sh`, the check `bin-cm`: `rbw` and `claude` are stand-ins.
Covers the nine MiniMax values and the key from the item, the DeepSeek mode
with its models and no compact window, `MINIMAX_API_KEY` and
`DEEPSEEK_API_KEY` winning over `rbw`, each mode ignoring the other mode's key
variable, a set-but-empty key variable falling back to the vault, the removal
of an inherited `ANTHROPIC_API_KEY`, both API key variables, and the provider,
header and small-fast variables, the override of inherited
`ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_BASE_URL` and `ANTHROPIC_MODEL`, argument
pass-through without touching a later `--deepseek`, an item name that starts
with a dash, the exit status of `claude`, the error cases (missing item,
missing `rbw`, locked vault with exit 75 and no prompt, a failed read, an
empty item, `rbw` stderr not passed on), and that under `bash -x` and
`SHELLOPTS=xtrace`, from the item and from `MINIMAX_API_KEY`, the key is in no
trace line, no argument vector and no `rbw` argument.

## Findings not fixed

- `cm` does not know whether `claude` is installed; a missing `claude` fails
  at `exec` with the shell's 127.
- The vault can lock between `rbw unlocked` and `rbw get`, the same pattern
  as `with-secret-env`: the unlocked check passes and the read that follows
  can still fail or ask for a password there.

## Names it takes for itself

`MINIMAX_API_KEY`, `DEEPSEEK_API_KEY` and the prefix `CM_` are refused in
`ravnix.shell.secretEnv` (`modules/options/shell.nix`): a secret there would
reach every Claude Code session and become the key of each `cm` it starts.
