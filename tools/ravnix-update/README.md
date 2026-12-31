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
`ravnix.update.*`; the server module and the laptop both import it).
`--check-config FILE` parses a config and exits 0, or 64
with the error; it needs no terminal (the module's check uses it). Without a
terminal on standard input a run exits 64 before anything runs.

## The seven steps

1. Preflight: both checkouts are clean, on their main branch and in step with
   their remotes, and nothing else runs (it asks before it touches the key).
2. Bump: a branch `chore/bump-inputs-YYYY-MM-DD`, `nix flake update` of the
   inputs; an unchanged lock deletes a branch that has no commit of its own
   and goes on to the pin ("nothing new").
3. Baselines: each `*-bench` check is measured again on the new nixpkgs and
   its baseline committed when it moved.
4. Build: each host is built against the branch (`--override-input ravnix
   git+file:<checkout>`) and the summary compares old and new closures.
5. Merge: the branch is pushed, the gate (`scripts/gate-run.sh`) runs for it
   and the pull request is merged when the gate is green (90 minutes by
   default).
6. Pin: the private flake is locked on the merged ravnix and pushed.
7. Ask and apply: `Update the systems now? [y/N]`, then each apply command,
   each after a `Next:` line that waits for Enter and says what the command
   asks for. Before the question it says when the rescue system on the second
   disk is older than 90 days, or that there is none on a laptop with
   `ravnix.laptop.secondDisk` (`secondDisk` in the config).
   `ravnix-second-disk install-rescue` installs it
   ([instructions](../ravnix-rescue/README.md#a-private-flake)). The time of
   the installation is in `/var/lib/ravnix/rescue-installed` (`rescueStamp`
   in the config).

## What it shows

Each of the first six steps has one line, which is redrawn in place about once
a second while the step runs and stays with the result when it ends:

```
[3/7] Baselines   19 measured, 1 moved                                     31 s
[5/7] Merge       gate: 214 of 237 checks, run…             13 min (last gate 14)
```

While the gate runs, the line shows the newest `check.sh: progress` line from
the journal of the gate's unit, read every 10 seconds. "last gate" is how many
minutes the last green gate took that a run pushed and waited for
(`last-gate` in the state directory). Both are for the eye only: the status on
GitHub decides the merge. A line is cut to the terminal's width. When standard
output is no terminal, or `TERM` is `dumb`, each step writes a plain line when
it begins and when it ends, and the wait for the gate one line a minute.

The line stands still while a command runs that may ask a question on the
terminal: every `git fetch`, `git push` and `git commit` (an SSH key's PIN or
passphrase, an unknown host), `nix flake update ravnix` in the private checkout
and the first `nix eval` of the private flake in step 4. The line is ended
with a newline first, so the question has a row of its own, and it is drawn
again by the next text or the next command's tick. The gate wait, the
measurements and the builds keep ticking.

A notification (`notify-send`, which the module installs) calls you when the
tool waits for an answer and your last one is 30 seconds or more ago: before a
touch of the key, at a stop, at the final question, and before an apply
command. It stays until you dismiss it. One that cannot be sent is only
logged.

## A stop and the resume

A failing step stops the run with status 1, shows the last 30 lines of the
error and offers `Start Claude Code to fix this? [Y/n]`. When the session has
ended, it asks `Go on with the update? [Y/n]`. On a yes the same run goes on
as a resume, from preflight, with the lock kept; it stops and asks again as
often as something fails. On a no, or at the end of input, the run ends.
Claude is told to test only what failed and to leave the full gate and the
push to the tool.

The step, branch, pull request and pushed commit are kept in `state.json`
under `$XDG_STATE_HOME/ravnix/update/`. The log is `run-<UTC>.log` there, a
new one each time the run goes on (`run-<UTC>-2.log` when two begin in the
same second). The next run resumes in the same way: a branch that is not
merged yet starts again at the baselines (fix commits stay), a resume at Bump
updates the inputs again on the same branch, and one that GitHub already
merged goes on to the pin. A stop takes back the files the tool itself wrote
(`flake.lock`, the baselines) before it offers Claude; a resume never does,
since the edit could be Claude's.

When preflight refused a run before any step, the next run is not a
resume. The same run going on after Claude is one: commits on the private
`main` are then built and pushed at the pin, also those that were there before.
`--fresh` asks, then drops the branch and the state; when that fails and the
run goes on, it drops them without asking again.

## Exit statuses

0 done (also "nothing new" and declining `--fresh`), 1 a stop, 64 bad usage,
a bad config or no terminal, 75 another `ravnix-update` runs (a lock in the
state directory).

`child.odin` is a copy of claude-roll's (itself ravnix-notify's) with one
addition: `run_child` calls a procedure about once a second while the child
runs, which moves the live line. A shared library is out of scope. Keep the
copies in step by hand.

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
- On a resume without a new push the gate's 90 minutes count from the resume,
  and so does the time on the line.
- At 80 columns the names of the running checks are often cut.
- The live line does not move while `claude` or an apply command runs, since
  they have the terminal.
- A Ctrl-C after nix has written a lock leaves `flake.lock` changed; the next
  run refuses and names the file.
- When a commit of somebody else sits under the pin and the remote moved, or a
  push failed for another reason and the remote then moves, nothing is reset.
  Private `main` and its remote went apart and need a rebase by hand.
- After an apply command failed, a fix that Claude commits on the private
  `main` is not pushed: the resume, also in the same run, asks again and does
  not go back to the pin. Push it by hand, or the next fresh run refuses with
  "main is N commits ahead".
- On "nothing new", a Ctrl-C between going back to `main` and the next save
  leaves the bump branch in the state, and the resume refuses; `--fresh` gets
  out of it.
- `find_or_open_pr` takes any failure of `gh pr view` for "no PR". Then
  `gh pr create` refuses, so the run ends in a stop.
- `hread_line` reads one byte at a time on purpose: reading ahead would
  swallow input meant for `claude` and the apply commands.
