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
  `ANTHROPIC_AUTH_TOKEN` with that key, `ANTHROPIC_MODEL`,
  `ANTHROPIC_DEFAULT_SONNET_MODEL` and `ANTHROPIC_DEFAULT_HAIKU_MODEL` as
  `MiniMax-M3.1-Flash[1m]`, `ANTHROPIC_DEFAULT_OPUS_MODEL` as `MiniMax-M4[1m]`,
  and `CLAUDE_CODE_AUTO_COMPACT_WINDOW=524288`.
- **DeepSeek, with a first `--deepseek`.** The flag is dropped. The key comes
  from `DEEPSEEK_API_KEY` when it is set and non-empty, otherwise from the
  Bitwarden item named by `ravnix.scripts.cm.deepseekItem` (the session
  variable `CM_DEEPSEEK_ITEM`). `cm` exports
  `ANTHROPIC_BASE_URL=https://api.deepseek.com/anthropic`, `ANTHROPIC_AUTH_TOKEN`
  with that key, and all four model variables as `deepseek-flash`. No compact
  window is set, and an inherited `CLAUDE_CODE_AUTO_COMPACT_WINDOW` is removed.
- **Both modes** remove an inherited `ANTHROPIC_API_KEY` so it cannot override
  the plan's token, and finish with `exec claude "$@"`.

## Errors and exit codes

`claude` is not run on any error, and no error asks for a password.

| Condition | Exit | Message on stderr |
| --- | --- | --- |
| item option is null and no environment key is set | 1 | `cm: set ravnix.scripts.cm.minimaxItem in your flake` (`.deepseekItem` with `--deepseek`) |
| `rbw` is not on the PATH | 1 | `cm: rbw is not installed` |
| `rbw unlocked` fails | 75 | `cm: the vault is locked; unlock it with ai-unlock` |
| `rbw get` fails or prints nothing | 1 | `cm: could not read the key from rbw` |

Exit 75 is for a locked vault in a headless run (a cron job, a worker on
muninn): `cm` fails at once instead of hanging on a pinentry prompt.

## What it keeps out of reach

- **A command line.** The key is read into a shell variable and passed to
  `claude` by `export`, a builtin; it is on no argument list.
- **A trace.** Tracing is turned off first, whatever `bash -x`, `SHELLOPTS` or
  `PS4` say, before the key is read, so no trace line holds it.
- **An earlier `rbw` child.** The key is read before anything is exported, so
  the `rbw get` child and the `rbw unlocked` check see no token.
- **`rbw`'s error output.** What `rbw` writes to stderr is thrown away, so a
  failing read cannot spill the key.

## Tests

`tests/cm.test.sh`, the check `bin-cm`: `rbw` and `claude` are stand-ins.
Covers the seven MiniMax values and the key from the item, the DeepSeek mode
with its four models and no compact window, `MINIMAX_API_KEY` and
`DEEPSEEK_API_KEY` winning over `rbw`, the removal of an inherited
`ANTHROPIC_API_KEY`, argument pass-through without touching a later
`--deepseek`, an item name that starts with a dash, the exit status of
`claude`, the error cases (missing item, missing `rbw`, locked vault with exit
75 and no prompt, a failed read, an empty item, `rbw` stderr not passed on),
and that under `bash -x` the key is in no trace line, no argument vector and
no `rbw` argument.

## Findings not fixed

- `cm` does not know whether `claude` is installed; a missing `claude` fails
  at `exec` with the shell's 127.
- The item options are plain strings, as the plan specifies. An item name
  holding a double quote, `$`, backtick or backslash would break the profile
  script that home-manager writes from a session variable; keep such a name
  out of the flake and set the key environment variable instead.

## Names it takes for itself

`MINIMAX_API_KEY`, `DEEPSEEK_API_KEY` and the prefix `CM_` are refused in
`ravnix.shell.secretEnv` (`modules/options/shell.nix`): a secret there would
reach every Claude Code session and become the key of each `cm` it starts.
