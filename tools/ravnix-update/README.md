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
`hosts`, `inputs`, `applyCommands`, `gateTimeoutMinutes`, `unlockCommand`; see
the options `ravnix.update.*`; the server module and the laptop both import it).
`--check-config FILE` parses a config and exits 0, or 64 with the error; it
needs no terminal (the module's check uses it). Without a terminal on standard
input a run exits 64 before anything runs.

## The seven steps

1. Preflight: both checkouts are clean, on their main branch and in step with
   their remotes, and nothing else runs (it asks before it touches the key).
2. Bump: a branch `chore/bump-inputs-YYYY-MM-DD`, `nix flake update` of the
   inputs; an unchanged lock deletes a branch that has no commit of its own
   and goes on to the pin ("nothing new"). A name that a local branch has
   already gets `-2`, `-3` and so on.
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
   asks for. Before the question it says how old the nixpkgs of ravnix's `main`
   is and which new inputs wait, and when the rescue system on the second
   disk is older than 90 days, or that there is none on a laptop with
   `ravnix.laptop.secondDisk` (`secondDisk` in the config).
   `ravnix-second-disk install-rescue` installs it
   ([instructions](../ravnix-rescue/README.md#a-private-flake)). The time of
   the installation is in `/var/lib/ravnix/rescue-installed` (`rescueStamp`
   in the config).

## The vault

The bump, the baselines, the merge of `main` into the branch and the pin are
commits. When the checkout signs them over SSH (`commit.gpgsign` true and
`gpg.format` ssh), the tool first looks for `user.signingkey` in `ssh-add -L`.
A locked vault cannot unlock itself for git, so when the key is missing the tool
asks `Next: unlock the vault for the signature. Press Enter, then type the
master password`, runs `unlockCommand` (`rbw unlock` by default) on the
terminal and looks again. A key that is still missing, or an empty
`unlockCommand`, stops the run before the commit; run `ai-unlock` and go on.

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
terminal: the unlock command, every `git fetch`, `git push` and `git commit` (an
SSH key's PIN or passphrase, an unknown host), `nix flake update ravnix` in the
private checkout and the first `nix eval` of the private flake in step 4. The
line is ended with a newline first, so the question has a row of its own, and it
is drawn again by the next text or the next command's tick. The gate wait, the
measurements and the builds keep ticking.

A notification (`notify-send`, which the module installs) calls you when the
tool waits for an answer and your last one is 30 seconds or more ago: before a
touch of the key, before the unlock of the vault, at a stop, at the final
question, and before an apply command. It stays until you dismiss it. One that
cannot be sent is only logged.

## A stop and the resume

A failing step stops the run with status 1, shows the last 30 lines of the error
and offers `Start Claude Code to fix this? [Y/n]`. When the session has ended,
it asks `Go on with the update? [Y/n]`. On a yes the same run goes on as a
resume, from preflight, with the bumped `flake.lock` kept unless `main` moved;
it stops and asks again as often as something fails. On a no, or at the end of
input, the run ends. Claude is told to test only what failed and to leave the
full gate and the push to the tool.

At a stop in Bump, Baselines, Build or Merge the new inputs are the problem, and
the systems can do without them. As long as nothing is merged, the question is:

```
1  Keep the current package versions today, and update only what is already merged
2  Start Claude Code to fix this
3  Stop here
Your choice [1]:
```

It is the same when a resume cannot settle its bump branch, or `main` cannot be
merged into it (below). The checkout must be clean and on the bump branch or on
`main`; otherwise the first question comes. Enter is 1, and the end of input is
3.

### Without the new inputs

Answer 1 sets the bump aside: the tool writes `aside.json` beside the state,
checks out `main` and goes on at the pin. The branch and its pull request stay
as they are. `aside.json` holds the state at the stop (`state`), the text of the
stop (`what`), its time (`at`) and the commit of the branch (`tip`). Before the
last question the run says what waits:

```
nixpkgs is 15 days old. The new inputs wait on <branch> since <date>: <what>
```

The next run that has nothing to resume, or that resumes at the pin, asks `New
inputs wait since <date> (<what>). Try them again now? [Y/n]`. On a no it makes
no bump and goes to the pin. At the end of input it ends and changes nothing. On
a yes it resumes the bump at step 2: `main` is merged into the branch and the
inputs are updated again, unless the gate is green on it already (below). When
neither brought a new commit, it asks `Nothing is newer than what failed on
<date>. Try it again all the same? [y/N]`. A yes is for a failure by chance, or
a fix in the private flake alone. The run then goes on, and a red gate brings
the question below. On a no, on Enter and at the end of input the bump is set
aside again, and the gate is not repeated.

The private `main` may hold a fix that only works with the new inputs. Without
them a host then does not build at the pin, and nothing is pushed. The stop names
both ways out: start `ravnix-update` again and try the new inputs, or revert that
commit.

The file goes away once the bump is merged, by the tool or by somebody else,
when it turns out to be empty or `main` has overtaken it, and with `--fresh`.
After its fetch each run looks whether `origin/main` contains `tip`, so a merge
ends the waiting after a no too; the local branch then stays, and the tool says
so. A Ctrl-C while the bump is set aside loses nothing: until the state is saved
the next run resumes the bump, and after that the bump waits. A file that cannot
be read, or that names no branch, stops every run until it is repaired or moved
away; the tool never deletes it. When the branch that waits is gone and was not
merged, the resume says so and offers the three answers again; `--fresh` ends
it.

### The state and the resume

The step, branch, pull request and pushed commit are kept in `state.json` under
`$XDG_STATE_HOME/ravnix/update/`. The log is `run-<UTC>.log` there, a new one
each time the run goes on (`run-<UTC>-2.log` when two begin in the same second).
In it a command starts with `[HH:MM:SSZ] $` and ends with `-> exit N (S s)`; a
question starts with `[HH:MM:SSZ] ?` and ends with `-> answered (S s)`, also at
the end of input. The next run resumes in the same way: a branch that is not
merged yet goes on at the baselines at the latest (fix commits stay), or back at
the inputs (below), and one that GitHub already merged goes on to the pin. A
resume at the last question goes back to the pin when the private `main` is
ahead, so a fix made after a failed switch is pushed.

A resume first looks for its bump branch. It asks GitHub only about a branch that
the tool pushed. When the state has no number for its pull request, a merged one
of that name counts only if its head is the pushed commit: a bump of the same day
that was merged before had the same name.

When the checkout is on the branch, the branch was pushed and `origin/main` has
all its commits, the resume asks GitHub: a merged pull request goes on after the
merge, and no answer is a stop. When the checkout is not on it:

- Its pull request is merged, whoever merged it and at whatever commit: the run
  goes on after the merge. A local branch must hold nothing that `origin/main`
  lacks.
- It is not merged, and the checkout is clean and on `main`: the branch is
  checked out.
- Everything else, also no answer from GitHub, is a stop that names the
  branch, the pull request and `--fresh`.

Then the branch takes in what `origin/main` has and it lacks, in a merge
commit, and the local `main` is brought up too. A conflict in files that the
tool records itself (`flake.lock` and `tools/*/bench/baseline.json`) takes them
as `main` has them, since they are written again right after; with one other
file in conflict the merge is taken back and the run stops. It also stops, and
names the input, when `flake.lock` is in conflict and the branch moved an input
that is not in `inputs`, since nobody would move that one again. A Ctrl-C while
the merge waits for its signature leaves it under way; the state says so
(`merging`), and the next run takes it back first. A merge without that mark is
left alone.

The inputs are updated again when `main` moved, when the run stood at Bump, and
when a new run begins more than 24 hours after they were last updated
(`bumped_at` in the state). After a stop at the merge a green gate is used,
however old the bump is: when the tip of the branch is the pushed commit,
`ravnix/gate` is green on it and `main` has not moved, the inputs stay, the hosts
are built for the summary, and the run goes on to the merge.

When the branch and `origin/main` hold the same files after the inputs are
updated, `main` has overtaken the bump, and there is nothing new, even if the
branch has commits of its own. Nothing is built or pushed, a bump that waits no
longer waits, and the run goes on to the pin. The branch stays. When its pull
request is open, the tool names it, to be closed by hand.

A Ctrl-C between the tool's write of `flake.lock` or of a baseline and its
commit, also at the unlock line, leaves the file changed. The state names these
files (`writing`), and the next run, or `--fresh`, takes them back first: the
pin's lock in the private checkout, the others in ravnix while the bump branch
is checked out. A change without that mark is left alone, since it could be
Claude's. A stop takes back the files the tool itself wrote (`flake.lock`, the
baselines) before it asks what to do.

What merges is what was gated. After a green gate, and when GitHub refuses the
merge, the tool asks GitHub whether `main` has commits that the gated tip lacks.
If so, `main` moved during the gate, and the run goes on by itself with another
pass: `main` is taken in, the inputs are updated, and the gate runs once more.
When GitHub gives no answer, the merge is tried. When GitHub still sees such
commits after that pass and `git fetch` brought none, the run stops.

After the merge the branch is deleted, here and on GitHub. When somebody pushed
commits to it that `main` lacks, the one on GitHub stays, and the tool says so.
It is the same for a commit made on the local branch during the gate: it is not
in the merge, and the branch stays.
Before the tool opens a pull request for a tip it has pushed before, it asks
whether GitHub still has the branch, and pushes it again when it is gone. That
push starts a new gate, so a red verdict from before is ignored as below.

When a run comes to the gate without a push, because the tip of the branch is
the one pushed before, it first looks at how that gate ended:

- Red: it asks `The gate was red on <commit> and nothing has changed since. Run
  it again? [Y/n]`. On a yes the gate starts again. On a no, or at the end of
  input, the run stops.
- Red, but the gate's unit runs: a new gate is at work whose first status did
  not reach GitHub. The run waits for it without a question.
- Pending, but the gate's unit does not run and nobody holds the lock of the
  gates (`ravnix/gate/lock` in the cache directory): that gate has died, and it
  is started again without a question, once. While somebody holds the lock, the
  run waits: a gate run by hand (`scripts/gate-run.sh`) has no unit. The lock
  does not say whose gate holds it, so the run also waits for the gate of
  another branch before it starts its own again.

An old red verdict on GitHub is ignored until another state was seen, for 10
minutes and for as long as the gate's unit runs. When a gate is started here,
the 90 minutes count from that start. The merge still needs a green status
on the pushed commit.

When preflight refused a run before any step, neither the next run nor the
same run going on is a resume: a private `main` that is ahead is refused again.
`--fresh` asks, then drops the branch, if it is still there, and the state, and
also a bump that waits, whose branch, day and reason the question names;
when that fails and the run goes on, it asks again, because Claude may have
committed on the branch since. A no or Enter then resumes that branch; the end
of input ends the run and keeps the state.

### Commits of others in the private flake

Before the pin pushes the private `main`, the tool lists the commits that go with
it and that it did not make, a fix of Claude's among them, each with its short
hash and subject, and asks `Push these commits too? [y/N]`. On a no, on Enter and
at the end of input nothing is pushed, and the run stops at the pin. The tool's
own pin commits are kept in the state until the run is done (`pins`), so a pin
that was committed and not pushed is not asked about. The push sends the commit
of `main` that the list ends at, so a commit that another session makes after the
list, while the key line waits, stays local.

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

- A run that resumes another bump, or the last question, does not ask about a
  bump that waits. The next run without such a state does.
- Apply commands are split at spaces and run without a shell: no quotes, no
  pipes.
- A failing apply command offers Claude with an empty error tail.
- `push_ahead` stops on a refused push instead of retrying.
- The apply key line is one text for every command ("It may ask for a password
  or a PIN, then touch the key when it blinks"), since the config names no
  per-command prompt.
- `main` can still move between the look at GitHub and the merge.
- On a resume without a new push the gate's 90 minutes count from the resume,
  and so does the time on the line.
- At 80 columns the names of the running checks are often cut.
- The live line does not move while `claude` or an apply command runs, since
  they have the terminal.
- The vault is only looked at for SSH signing. With `gpg.format` openpgp, or
  with `gpg.ssh.defaultKeyCommand` and no `user.signingkey`, nothing is checked.
- When a commit of somebody else sits under the pin and the remote moved, or a
  push failed for another reason and the remote then moves, nothing is reset.
  Private `main` and its remote went apart, and the next run stops and says to
  rebase it.
- On "nothing new", a Ctrl-C between the deletion of the bump branch and the
  next save leaves the branch in the state, and the resume refuses; `--fresh`
  gets out of it.
- An input of an input that the branch moved alone (`nix flake update a/b`) is
  not seen when `flake.lock` is in conflict: `main`'s lock takes its place.
- `find_pr` takes any failure of `gh pr view` for "no PR". Then `gh pr create`
  refuses, so the run ends in a stop.
- `hread_line` reads one byte at a time on purpose: reading ahead would
  swallow input meant for `claude` and the apply commands.
