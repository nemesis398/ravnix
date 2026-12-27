# claude-roll

Rolls the Claude Code sessions that run in herdr's panes on the server onto
the Claude Code that is installed now, so a new version reaches every
session without ending its work. Task 6.1's update timer runs it after a
switch that changed the Claude Code version; herdr itself is never updated
in the same run, because a restart of the herdr server resumes every pane at
once, whatever its state.

```sh
claude-roll [--dry-run] [--deadline 3h] [--state DIR] [--herdr PATH] [--ravnix-notify PATH]
claude-roll record              # Claude Code's SessionStart hook
claude-roll classify FILE...    # what claude-roll makes of a recorded screen
claude-roll update ...          # the update timer, root's step
claude-roll update-prepare ...  # the update, the user's first step
claude-roll update-finish ...   # the update, the user's last step
claude-roll remote-control      # restart Remote Control once no session is open
```

The update's three steps and the Remote Control restart are described in
"The update" below; `modules/workbench/claude-update.nix` runs them. The
same three steps take `--product antigravity` for Antigravity's CLI and App;
`modules/workbench/antigravity-update.nix` runs those. `--product` defaults
to `claude-code`, whose flow is the one below.

`claude-roll --help` has the options and the exit status: 0 done (sessions
left on their version included), 1 herdr could not be read or a session did
not come back, 64 bad usage, 75 another claude-roll or update runs, or an
update could not reach what it needs and tries again at the next run.

## What it does with each pane

`herdr agent list` gives every agent with its state and session. Only the
Claude Code panes of the first list are handled; a pane that appears later
already runs the new version.

| herdr says | claude-roll |
| --- | --- |
| `idle`, `done` | reads the screen; if it is ready (below), types `/exit`, waits for the pane's shell, and runs `herdr agent start NAME --kind claude --pane PANE --timeout 120000 -- --resume SESSION FLAGS` |
| `working`, `unknown` | tries again every 30 s until the deadline (3 h), then leaves it on its version until the next run |
| `blocked` | never touches it, and tells the user |

The session is herdr's `agent_session` when its kind is `id`, else the one
the pane's record holds; either must be a UUID, or nothing is sent. The
flags are what the pane's Claude Code was started with, from its record
(below). The record must be of that session and of the Claude Code process
that runs in the pane now: its pid is in the pane's foreground
(`herdr pane process-info`), and `/proc` gives the same start time for it.
A record of another session or process (a Claude Code started inside this
one, a pane moved here, a hook that failed and left an older record) is not
used: the pane is left, and the user is told. `NAME` is the agent's herdr
name when it had one, else `claude-<pane>`.

A session whose turn has ended can still run work: a command its Bash tool
started in the background (a dev server, a long build). Claude Code runs
each such command in a shell of its own
(`bash -c source ~/.claude/shell-snapshots/snapshot-… && eval …`), in a
process group of its own, while its MCP servers stay in its group
(`proc.odin`, seen on Claude Code 2.1.323). A pane whose Claude Code has a
child that is such a shell, or that leads another group, waits like a
working one, and so does a pane whose processes cannot be read: /exit would
end that work.

Before it types anything it reads the screen twice, 0.5 s apart
(`herdr agent read PANE --source visible --format ansi`), and types only
when both reads show the same empty input box (`screen.odin`):

- The input box of Claude Code is at the bottom: two rules, `❯` and a blank
  as the input line, and at most a status line and a mode line under it.
- Nothing is typed in it. A prompt suggestion, which Claude Code draws dim,
  is no input; text in a color is. Without the ANSI codes, any text is.
- No turn runs: no spinner line with `…` above the box, no
  `esc to interrupt`, no background agents waited for.
- Not vim's NORMAL mode, where letters are commands.
- No dialog anywhere on the screen: `Resume this conversation?`, a
  permission prompt, a question form, a menu (`DIALOG_WORDS`). herdr takes
  some of them for idle; claude-roll never types into one
  and tells the user.

The busy file that `claude/hooks/busy-state.sh` writes per session is a
second signal: while it says `busy`, the pane waits like a working one.

`/exit` goes through `herdr agent prompt`, which refuses, before it types
anything, an agent that is blocked, gone or not ready. Once it is sent, the
deadline no longer counts: the session has stopped, so claude-roll waits up
to 60 s for the shell (`herdr pane process-info` shows the shell in the
foreground, `herdr pane get` no agent, and `herdr agent get PANE` answers
`agent_not_found`) and starts it again. The last condition matters: herdr
notes the old agent's exit after the process table shows it, and that late
note clears the name of the agent the pane holds by then, so a start in
between resumes the session and still fails with `agent_name_not_found`
(seen once on a live server, 200 ms between the start and the note). If the shell
does not come, or the start fails, the user gets the session id to resume
by hand (`claude --resume SESSION`), and the run exits 1. A start that
herdr reports as `agent_not_ready` (the resumed session waits at a dialog)
is reported too.

`--dry-run` reads the list and the screens, and logs what it would type,
start and notify. It sends, types and notifies nothing, takes no lock, and
makes one pass without waiting. The tests check it against a fake herdr that
records every call, in the process and through real processes.

Two runs at once: the second finds the lock (`DIR/claude-roll.lock`, an
`flock`) and exits 75 without a call to herdr.

The messages go to `ravnix-notify --topic sessions`, once per pane and run;
a failing ravnix-notify is logged and the run goes on. The log goes to
standard error, which the timer's journal keeps.

## The record of a pane

Claude Code keeps a session's conversation, not the flags it was started
with: `--add-dir`, `--settings`, `--mcp-config` and the rest are gone after a
plain `claude --resume`. `claude-roll record`, Claude Code's SessionStart
hook (`claude-pane` in `modules/common/claude-skills.nix`), writes
`$XDG_STATE_HOME/ravnix/claude-panes/<pane>.json`:

```json
{"pane":"w1:p1","session_id":"…","cwd":"/home/user/project","source":"startup","argv":["--add-dir","/home/user/notes"],"pid":4242,"start_time":28511566}
```

It reads the session from the hook's input and `argv` from the command line
of the Claude Code process above the hook (`/proc`, up to eight parents; a
process named `claude` or `.claude-wrapped`), with that process's pid and
start time (field 22 of `/proc/PID/stat`). It runs again at `/clear`,
`/compact` and a resume, so the record follows the session the pane runs
now. Outside a herdr pane (no `HERDR_PANE_ID`), for an id it cannot vouch
for, or without a Claude Code above it, it writes nothing. Nor does a Claude
Code started inside another one, which inherits the pane's `HERDR_PANE_ID`:
one with `CLAUDECODE` in its own environment (Claude Code sets it for what
it runs), or with another Claude Code above it. It always exits 0
and prints nothing on standard output.

On a roll, `flags.odin` keeps from `argv` only flags it knows (those of
Claude Code 2.1.323), with the number of values each takes, and drops the
old session's (`--resume`, `--continue`, `--session-id`, `--fork-session`)
and a first prompt. A flag it does not know, one a resume must not repeat
(`--worktree`, `--print`, `--bg`, …), a value with a control character, or a
missing or broken record leaves the pane on its version, and the user is
told why.

## The update

The twice-daily Claude Code update (`modules/workbench/claude-update.nix`,
06:00 and 18:00, Persistent) is three steps, because two parties hold what
it needs: root may switch the system, and only the user's vault holds the
git tokens and the signing key. Root never reads the vault, and never builds
what the account wrote.

1. `claude-roll update` (root, `ravnix-claude-update.service`):
   - `--mode bump` (the server) reads `RELEASES/latest` with curl (https
     only, 30 s, 1 KiB) and stops when the host runs that version or a newer
     one. An answer that is no version, or none, ends the run with 75.
   - It starts the user's prepare unit (`systemctl --machine=USER@.host
     --user start`) and reads the lock it leaves as the user (`setpriv ...
     cat`). On the laptop (`--mode follow`) a prepare that exits 75 (the
     vault is locked) or a user manager that is not there ends the run with
     75 and outcome `Waiting`, and tells nobody.
   - `--mode follow` takes one thing from that lock: the input's
     `locked.rev`, the revision P the server pushed. The lock was written by
     the server's account, and GitHub serves a commit of any fork under the
     upstream's own URL, so P may be one only a fork has, whose package can
     name Anthropic's genuine download for claude-code-verify and install
     something else. So:
     - P equal to the deployed revision, or to the last push a follow
       handled (`STATE/followed`), ends the run (nothing to follow). P that
       is no revision (40 or 64 hex digits) is refused, and told.
     - Root fetches the input's branch itself, anonymously, into a
       repository of its own (`STATE/upstream.git`, which the account
       cannot write): `https://github.com/OWNER/REPO.git` for a GitHub
       input, the https URL for a git one, the branch the deployed lock
       names or `HEAD`. A fetch that fails ends the run with 75.
     - P must be on that branch (`git merge-base --is-ancestor P
       refs/upstream/head`). If it is not, nothing is taken, and the user
       is told once for the push: that is the fork case.
     - Root copies the deployed flake to `STATE/work` and runs `nix flake
       lock --override-input INPUT PIN` there, PIN being P as a flake
       reference (`github:OWNER/REPO/P`, `git+URL?ref=REF&rev=P`), and
       puts the deployed `original` of the input back in case Nix wrote the
       override there. The lock must hold P, pass the same rules as the
       server's candidate, and leave every other node as it was.
     - So both hosts run the server's revision, however far upstream has
       moved on since.
     - A version at P that is not newer than the running one ends the run
       without a word.
     - A push is handled for good once it is switched to or refused
       (refused, not newer, a manifest mismatch). After a wait, a failed
       build or a failed switch it stays, and the hourly retry takes it
       again; a failed build or switch is told once per push.
   - It compares the new lock's input nodes with the deployed flake's
     (`lockfile.odin`): the input's node and the nodes only it reaches, with
     the same names, inputs and `original`, and in `locked` nothing but
     `rev`, `narHash`, `lastModified` and `revCount` changed. Anything else
     is refused. A lock that moved nothing ends the run (claude-code-nix has
     not caught up).
   - It copies the deployed flake (`--flake`, a store path) to
     `STATE/work` (the server; the laptop has already), puts the new input
     nodes into its lock (the other nodes stay the deployed ones), and
     evaluates the package's version with the
     `--override` inputs (the ravnix the host runs). A version that is not
     newer than `--running` is waited for on the server and passed over on
     the laptop.
   - It builds the host's toplevel and the package's download, runs
     `claude-code-verify --releases RELEASES DOWNLOAD VERSION` (exit 3, an
     unreachable manifest, ends the run with 75 and switches nothing), sets
     the system profile and runs `switch-to-configuration switch`.
   - It writes `STATE/result.json` (status `switched`, `build-failed`,
     `verify-failed`, `switch-failed` or `refused`, the versions, the
     candidate's sha256 and a message) and starts the user's finish unit.
     On the laptop the message of a switch names the revision it took.
   - On the laptop it leaves `STATE/pending` after a run that ended with 75
     for want of the vault, the user's manager, the input's repository, the
     manifest or the shared lock (another update running), or after a failed
     build or switch, and removes it after any other run.
     `ravnix-claude-update-retry.timer` starts the update every hour while
     the file is there.
2. `claude-roll update-prepare` (the user): fetches `--branch` of
   `--remote` into a bare repository of its own (`STATE/flake.git`) over
   HTTPS, where git asks the token helper of `ravnix.secrets.gitTokens`. On
   the server it checks the fetched tree out into `STATE/tree` and runs `nix
   flake update INPUT` there, and refuses a result that changed any other
   node. It leaves the lock in `STATE/candidate.lock` and the commit in
   `STATE/base`. A failed fetch or update is told to the user. On the
   laptop it first asks `rbw unlocked`, and with the vault locked exits 75
   without a word: the token for the private remote is in the vault.
3. `claude-roll update-finish` (the user): reads root's result once (by its
   id). A failure is told to the user, and on the laptop a switch with
   root's message. On the server a switch is committed
   without a working tree: the candidate becomes `flake.lock` of a tree made
   from `base`, `git commit-tree -S` signs it through rbw's agent, and `git
   push REMOTE COMMIT:refs/heads/BRANCH` sends it (never forced, so a branch
   that moved meanwhile refuses it). Then it starts the roll units
   (`--roll-unit`, `claude-roll.service` and
   `claude-remote-control-roll.service`) and tells the user. It publishes
   only the candidate whose sha256 root built.

The messages go to the `updates` topic of ravnix-notify; the roll's and
Remote Control's to `sessions`.

### Antigravity (`--product antigravity`)

Antigravity has no flake input: its versions live in one pin file in the
private flake (`{ "cli": { "version", "url", "sha512" }, "app": { … } }`,
`--pins`, default `antigravity-pins.json`), and ravnix's packages read it
through `ravnix.antigravity.pins`. The two releases come from Google's
manifests, which root fetches itself over HTTPS: the CLI's
`manifests/linux_amd64.json` (`version`, `url`, `sha512` hex) and the App's
electron-updater `manifest/latest-x64-linux.yml` (its `version` and the
AppImage entry of `files[]`, with `url` and `sha512` base64). A manifest that
cannot be reached or read ends the root run with 75, as an unreachable
Claude Code manifest does.

core:encoding/json parses without a depth limit of its own, so the pin file
and the CLI manifest are scanned before parsing for bracket nesting outside
strings and refused above 16 levels (`parse_lock` in `lockfile.odin` bounds
the lock it reads the same way, at 64).

Antigravity's timer defaults to 06:30 and 18:30, half an hour after Claude
Code's. Root's update takes the one lock both products' update flows share
(`/run/ravnix-update.lock`): while another ravnix update holds it (its pid
marker is alive) the run waits up to 30 minutes for it to finish, since
after a boot both Persistent timers fire together; then it exits 75, and on
the laptop the follow writes its pending marker so the hourly retry takes it
again, as for any other 75. A lock held by anything else is not waited for.

1. `claude-roll update --product antigravity` (root):
   - It reads the running pins from the deployed flake's pin file. In bump
     mode it fetches both manifests first and stops when the running pins
     are current; the CLI manifest and the App's manifest are fetched by
     root itself.
   - It starts the user's prepare unit, which fetches the private flake and
     leaves the candidate. On the server, prepare writes the newer pin into
     the pin file of the fetched flake and leaves a tree holding only that
     change; on the laptop, prepare leaves the pin the server pushed and the
     range of that pushed commit.
   - Root reads the candidate pin file as the user and takes it only when
     the candidate's change (`candidate.range`, compared with `git
     diff-tree`) touches no file other than the pin file, the candidate
     bytes equal `format_pins` of the parsed pins (the canonical form
     prepare writes, six fields and no other key or spelling), the pin file
     parses both pins, at least one component changed, and `validate_pins`
     accepts it: each component is either identical to the running one or
     newer, with a URL that is a plain path under
     `https://storage.googleapis.com/antigravity-public/`; a changed CLI
     pin equals the CLI manifest's version, URL and sha512; a changed App
     pin equals the AppImage entry of the App manifest in version, URL and
     sha512. Anything else is refused, recorded in `result.json` and told.
     On the laptop, when the tip's pin file already equals the deployed
     pins (a merge commit or a commit after the pin commit can leave them
     unchanged), the run ends quietly before the range check: nothing to
     follow. Otherwise the range is the commit that last touched the pin
     file (not the branch tip), so a merge tip and a commit on top of the
     pin commit follow as long as that pin commit changed only the pin
     file. The same checks run against the manifests root fetches itself,
     with one difference: when every changed pin is newer than the running
     one and older than the manifest now names (Google released again since
     the server's push), the run ends with 75 and tells nobody, without
     marking the push followed, so the next run takes the newer pin the
     server pushes then. A changed pin that is neither the manifest's nor
     older is refused. A push is handled once.
   - It copies the deployed flake, writes only the candidate pin file into
     the copy, builds the host's toplevel with it, checks that its closure
     carries `antigravity-cli-<cli version>` (and `antigravity-app-<app
     version>` when the closure carries an App path), and only then sets the
     profile and switches. A build, closure or switch failure leaves the
     host on the old pins and tells the user.
2. `claude-roll update-prepare --product antigravity` (the user): fetches
   the private flake over HTTPS (on the laptop only after `rbw unlocked`, a
   locked vault being a quiet 75). In bump mode it fetches the manifests and
   writes each component whose manifest version is newer into the pin file,
   leaving the candidate pin file, the candidate range, the base commit and
   the bare repository in its state directory. In follow mode it leaves the
   pin file of the fetched branch and the range of the commit that last
   touched the pin file (`git log -1 -- <pins>`: its parent to its tree),
   not the branch tip's, so a merge tip or a later commit on top still
   follows.
3. `claude-roll update-finish --product antigravity` (the user): on the
   server it commits the candidate pin file alone onto the base commit with
   `git commit-tree -S`, subject `chore: update Antigravity to <cli>/<app>`,
   pushes it, and tells the user; it publishes only the candidate root
   built (its sha256). On the laptop it only tells the user what root did.

The units are `ravnix-antigravity-update.{service,timer}`, the user units
`ravnix-antigravity-update-{prepare,finish}.service`, and the laptop's
retry `ravnix-antigravity-update-retry.{service,timer}`.

The messages go to the `updates` topic of ravnix-notify.

`claude-roll remote-control` restarts Claude Code's Remote Control unit
(`--unit`, by default `claude-remote-control.service`) once its control
group holds its main process alone; each phone session is a process beside
it, and a restart ends them all. It looks every minute until the deadline,
then leaves the unit on its version and tells the user how to restart it. A
group it cannot read counts as busy; a unit that stopped or restarted by
itself meanwhile is left alone.

## Tests

`claude-roll-tests` runs `tests/`:

- `screen_test.odin`: every screen in `testdata/screens` against its verdict,
  the dim tell, the true-color `2` that is no dim, prompts that are not
  Claude Code's, malformed and huge input.
- `flags_test.odin`: the flags kept and dropped, the ids accepted.
- `record_test.odin`: the hook against a fake `/proc`: wrappers, `/clear`,
  loops in the tree, odd ids, no Claude Code above it.
- `roll_test.odin`: the roll against a herdr in the test
  (`fake_herdr.odin`) that records every call and keeps a clock that only
  sleeps move: idle, working until idle, working past the deadline, a record
  of another session or process, a background task, unreadable processes, the
  deadline in a wait and during a roll, blocked, a dialog that herdr calls
  idle (every dialog screen), a new session after `/clear`, a failed resume,
  a shell that never comes, a start that waits at a dialog, `--dry-run`,
  herdr not running, missing or dying, a list that is no list, a pane gone
  between list and read, a screen that changes between the reads, odd
  session ids, missing and broken records, the busy file, a refused and an
  unanswered `/exit`, a failing ravnix-notify, the lock.
- `lockfile_test.odin`: which nodes an input owns (follows paths, a node
  another input shares, a dangling node), what a new revision may change
  (another owner, `original`, type, field, node, input or `flake` is
  refused), locks that are none, too large or nested 200 000 deep (root
  parses what the user wrote, so the nesting is bounded before the
  parser recurses), and the splice, escapes included.
- `pin_test.odin`: Antigravity's pin file parser (including the JSON
  nesting bound) and `validate_pins`.
- `antigravity_test.odin`: the CLI and App manifests, `format_pins`, root's
  bump and follow against the fake world (the valid bump, each lying pin:
  old or equal version, foreign URL, hash or URL the manifest does not
  give, a non-canonical pin candidate, a change beside the pin file,
  malformed, empty, missing `app`; an unreachable manifest; build failure;
  a build whose closure lacks the candidate version; a refusal told once;
  the follow waiting quietly on a pin older than the manifest; a merge tip
  with unchanged pins stopping quietly, a merge tip with changed pins
  following, and an ordinary commit on top of the pin commit following; the
  two products sharing one lock, antigravity waiting for a peer's lock, and
  a locked follow writing the retry marker), prepare
  (bump, follow, locked vault, unreadable pin or manifest) and finish
  (signed commit of the pin file alone, push failures, same result twice,
  candidate root did not build), and the command lines.
- `update_test.odin`: the update against a world in the test
  (`fake_update.odin`) that answers and records every program: an equal or
  older version, an unreachable or garbled `latest`, the whole bump in
  order (the overrides, the input nodes taken, the others kept), a failed
  evaluation, build and download, a manifest mismatch and an unreachable
  manifest, a failed profile and switch, claude-code-nix not caught up, a
  lock that points elsewhere or is none or is huge, a failed prepare and a
  missing candidate, two runs at once (the shared lock path), a run waiting
  for another update's lock and its bound, the lock's owner marker, and a
  locked follow writing the retry marker, following the pushed revision after
  root's own fetch and ancestry check (each push once), a fork's revision
  refused and told once, a lock that names no revision, root's lock moving
  more, elsewhere or to another revision, a Nix that writes the override
  into `original`, upstream or the lock out of reach (and the push kept for
  the retry), following back to an older or the same version without a
  word, a failed build or switch retried and told once, a locked vault or
  no user manager on the laptop (a quiet 75, the pending marker, and the
  run after the unlock); prepare's bump, a bump that moved more, a locked
  vault (told on the
  server, a quiet 75 on the laptop) and a refused token, a failed `nix
  flake update`, a branch without a lock, the lock; finish's signed commit
  and push, the same result twice, a refused push, a failed signature, a
  candidate root did not build, a failure, the laptop and root's message
  there, results that are none; versions, and the command lines.
- `remote_control_test.odin`: Remote Control against a fake
  `/sys/fs/cgroup`: idle, a session until the deadline, a session that ends,
  a session in a group below, an unreadable or foreign group, a stopped unit,
  a unit that restarted by itself, a failed restart.
- `cli_test.odin`: the command line, durations, and the runner through real
  processes (`testdata/fake-herdr`): `--dry-run`, a herdr that is not there,
  one whose server is gone, one that hangs, one that prints without end.

`claude/hooks/tests/busy-state.test.sh` tests the busy hook, and
`tests/claude/home.nix` both hooks as a home wires them.
`tests/workbench/claude-update.nix` runs the update in three VMs: the server,
the laptop, and a forge that stands in for Forgejo and for
downloads.claude.ai. `tests/workbench/antigravity-update.nix` does the same
for `--product antigravity`: a stand-in manifest server, the timer's bump,
build and switch, the laptop's follow, and tampered pins refused.

The bench classifies six screens (`bench/`), a full viewport among them.

### Where the test data comes from

- `testdata/herdr/*.json`: what herdr 0.9.5 printed on a live server
  (`agent list`, `agent get`, `pane process-info`, `pane get`, the errors
  `server_not_running`, `agent_not_found`, `pane_not_found`), with paths,
  titles and ids replaced; the replies that need a real roll (`agent start`,
  `agent prompt`, `agent_blocked`, the start errors, `agent_name_not_found`
  among them) are built from herdr's
  source (`src/api/schema`, `src/app/agents.rs`, `src/cli/agent.rs`).
- `testdata/screens/idle-suggestion.txt` and `working-spinner.txt`: recorded
  from live Claude Code 2.1.323 panes, with the transcript text replaced; the
  box, its rules, the dim suggestion and the spinner line are as recorded.
- The other screens are rebuilt from Claude Code 2.1.323's own strings (the
  `Resume this conversation?` dialog, its options and its `Enter to
  confirm`), herdr's Claude detection rules (the permission prompts, the
  forms, the transcript viewer), and the shape of a question form seen on a
  live pane, with made-up text.

## Unverified, for the end-to-end run on the server (Task 6.2, step 5)

- That `/exit` sent through `herdr agent prompt` (a bracketed paste, then
  Enter) runs the command and returns the pane to its shell.
- The whole `herdr agent start … -- --resume` round trip, and whether a
  resumed session stops at `Resume this conversation?` on startup (then it
  is reported as waiting at a dialog).
- Where Claude Code draws `Resume this conversation?` in its idle variant,
  and how often an idle session shows it. Record a real screen of it and of
  a permission prompt into `testdata/screens` and check them with
  `claude-roll classify`.
- Whether an older Claude Code reads a transcript a newer one wrote, which
  the rollback (pin the previous version and switch) relies on.
- The background-work check on the server's Claude Code: that its Bash tool
  shells still carry `shell-snapshots/snapshot-` and their own process
  group, and that its MCP servers stay in its group. Record the footer a
  session shows while a background task runs; a screen check on it would be
  a second signal beside the process check.

## Unverified, for the first unattended update on the hosts (Task 6.1)

- That `claude remote-control --spawn worktree` runs each phone session as a
  process of its own in the unit's control group, and nothing else beside
  its main process while idle. If it ran sessions inside the main process,
  the restart would end them; if it kept a helper process, it would never
  restart and the user is told after the deadline.
- That `switch-to-configuration switch`, run from root's update unit, leaves
  that unit running (restartIfChanged is off, as for system.autoUpgrade),
  and the real build and switch time of a Claude Code bump on the server.
- That `systemctl --machine=USER@.host --user start` reaches the user's
  manager on the real hosts as it does in the VMs.
- That root on the laptop fetches `https://github.com/sadjow/claude-code-nix.git`
  anonymously and locks `github:sadjow/claude-code-nix/REV` with no token
  (the VM's upstream is a git URL on the forge, so the GitHub form of the
  pin is tested by the unit tests alone).

## Known gaps

Findings the tests turned up or the design leaves, not fixed:

- The update: a refused push (the branch moved, the forge is down) leaves
  the server switched and the laptop behind until a later update pushes;
  nothing retries the push before then.
- The update: the laptop runs at the same 06:00 and 18:00 as the server, so
  a laptop awake at 18:00 sees the server's push only at the next run
  (`ravnix.claudeUpdate.times` sets other times per host).
- The update: going back to an older Claude Code is a deploy by hand; the
  timer refuses a lock with an older version on the laptop, and waits on the
  server.
- The update: on the server root still builds the revision the account's
  `nix flake update` chose, so a compromised account there can have root
  install a fork's revision. ravnix takes only the input's package, which
  runs as that same account, so it gains nothing it lacked; the laptop,
  whose user is another, takes no revision from the server's lock.
- The update: on the laptop a fetch that fails for want of the network is
  told, as on the server, and not retried before the next timer; only a
  locked vault, a missing user manager, an unreachable input repository or
  manifest wait for the hourly retry.
- The update: a failed build or switch on the laptop is retried every hour
  until it works or the server pushes again; one that fails for good keeps
  building every hour (told once).
- The update: a revision upstream rewrote out of its branch (a force push)
  is refused on the laptop like a fork's.
- The update: a run that stops between prepare and finish (a reboot) leaves
  a candidate behind, which the next prepare replaces; nothing is lost, and
  nothing is committed for it.
- The update: the manifest's signature is not checked
  (`tools/claude-code-verify/README.md`).

- A session that shows `Resume this conversation?` while idle is never
  rolled, and the user is told on every run. Escape would dismiss the idle
  variant, but in the variant shown after a submitted prompt Escape resumes
  the conversation, so claude-roll presses nothing.
- A pane in vim's NORMAL mode is never rolled; it waits until the deadline.
- A turn interrupted with Esc ends without Stop, so the busy file says busy
  until the next prompt's Stop, and the pane waits until the deadline.
- A dialog word that only appears in the transcript (a session that talks
  about permission prompts) makes claude-roll leave the pane and report a
  dialog. That costs a roll, never a keystroke.
- Sessions started before the hook was installed have no record; they are
  left and reported on every run until they are started again. So is a pane
  moved to another workspace, whose id changes while its Claude Code keeps
  the old one in `HERDR_PANE_ID`.
- The flags table is that of Claude Code 2.1.323; a flag added later leaves
  its panes on their version until it is added to `flag_of`.
- Between the second read of a screen and the `/exit` there are a few
  milliseconds in which a dialog could come up; herdr's own refusal of a
  blocked agent narrows it, nothing closes it.
- The resumed session starts in the shell's working directory. A session
  whose Claude Code ran elsewhere than the shell (`--worktree` is refused for
  this reason) fails to resume, and the user gets its id.
- A pane without a herdr name gets `claude-<pane>` as its name after the
  roll, which herdr shows.
- The background-work check reads how Claude Code 2.1.323 starts its
  processes. A version that starts an MCP server in a process group of its
  own holds every pane with that server back until the deadline (safe, and
  visible in the log); one that starts Bash tool shells in its own group
  without the snapshot line would let a background task through.
- A pane whose shell has `CLAUDECODE` in its environment (herdr started
  from inside a Claude Code session) writes no record, so its sessions are
  left and reported on every run.
