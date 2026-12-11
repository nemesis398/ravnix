# ravnix-update

Brings the flake inputs of huginn and muninn up to date through a bump
branch, the gate and the private flake, and asks at the end whether to
switch.

```
ravnix-update [--fresh] [--config FILE]
ravnix-update --check-config FILE
```

`--config` defaults to `/etc/ravnix/update.json`, which
`modules/workbench/update.nix` writes (`ravnixCheckout`, `privateCheckout`,
`hosts`, `inputs`, `applyCommands`, `gateTimeoutMinutes`; see the options
`ravnix.update.*`). `--check-config FILE` parses a config and exits 0, or 64
with the error; it needs no terminal (the module's check uses it). Without a
terminal on standard input a run exits 64 before anything runs.

## The seven steps

1. Preflight: both checkouts are clean, on their main branch and in step with
   their remotes, and nothing else runs (it asks before it touches the key).
2. Bump: a branch `chore/bump-inputs-YYYY-MM-DD`, `nix flake update` of the
   inputs; an unchanged lock ends the run with "nothing new".
3. Baselines: each `*-bench` check is measured again on the new nixpkgs and
   its baseline committed when it moved.
4. Build: each host is built against the branch (`--override-input ravnix
   git+file:<checkout>`) and the summary compares old and new closures.
5. Merge: the branch is pushed, the gate (`scripts/gate-run.sh`) runs for it
   and the pull request is merged when the gate is green (90 minutes by
   default).
6. Pin: the private flake is locked on the merged ravnix and pushed.
7. Ask and apply: `Update the systems now? [y/N]`, then each apply command,
   each after a `Next:` line that says what it asks for.

## A stop and the resume

A failing step stops the run with status 1, shows the last 30 lines of the
error and offers `Start Claude Code to fix this? [Y/n]`. The step, branch,
pull request and pushed commit are kept in `state.json` under
`$XDG_STATE_HOME/ravnix/update/`, each run's log is `run-<UTC>.log` there.
The next run resumes: a branch that is not merged yet starts again at the
baselines (fix commits stay), and one that GitHub already merged goes on
to the pin. `--fresh` asks, then drops the branch and the state.

## Exit statuses

0 done (also "nothing new" and declining `--fresh`), 1 a stop, 64 bad usage,
a bad config or no terminal, 75 another `ravnix-update` runs (a lock in the
state directory).

`child.odin` is a copy of claude-roll's (itself ravnix-notify's); a shared
library is out of scope. Keep the copies in step by hand.

The bench runs `ravnix-update lock-diff bench/old.lock bench/new.lock`,
the difference of two hand-made locks; it prints one line per top-level
input that moved.

## Not fixed

- Apply commands are split at spaces and run without a shell: no quotes, no
  pipes.
- A failing apply command offers Claude with an empty error tail.
- `push_ahead` stops on a refused push instead of retrying.
- The apply key line is one text for every command ("it may ask for a password
  or a PIN first"), since the config names no per-command prompt.
- The test `gate_started_by_hand_after_grace` sets `RAVNIX_CHECK_JOBS` but
  does not assert the `--setenv` that forwards it.
- On a resume without a new push the gate's 90 minutes count from the resume.
- `modules/workbench/update.nix` is imported by the server module only;
  `hosts/laptop/default.nix` imports `claude-update.nix` on its own and has
  to import `update.nix` too before a laptop can turn `ravnix.update` on.
