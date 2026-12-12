# scripts

The local gate and the hooks around it. There is no CI, so these are the
only checks ravnix has; the reasons for each design choice are in the header
of each script.

| Script | Does |
| --- | --- |
| `check.sh` | the gate: `--fast` (boundary check, style check with `tools/check-style`, built from the index and cached in the git directory, shellcheck) on every commit and stop, the full gate (adds the flake step, which checks what `nix flake check` did with a nix process per check, then `claude-code-verify` on the Claude Code download against Anthropic's live release manifest, remembering what it verified) before a push to `main` and in the detached gate of a branch push |
| `gate-run.sh` | the full gate of one pushed commit, which `pre-push` starts detached for a branch push: a clean worktree of the commit, the result posted to GitHub as the commit status `ravnix/gate` and sent to Matrix; [The detached gate](#the-detached-gate) below |
| `check-public.sh` | the public-boundary check: no deny-list value in any file, file name or link target |
| `lib/flake-outputs.nix` | what the flake step checks of the outputs other than the checks (packages, overlays, modules, templates), in one evaluation that reads no check; an output it does not know fails the step |
| `lib/check-drv.nix` | what the flake step evaluates of each check: its derivation, or an error when the check is no derivation |
| `lib/git-snapshot.sh` | lays out the index or a commit as plain files, for the checks to read what git will commit or push |
| `hooks/stop-gate.sh` | the Claude Code Stop hook: the fast gate before the agent may stop |
| `hooks/no-verify-guard.sh` | the Claude Code PreToolUse hook: refuses commands that skip or redirect the git hooks |
| `style-parity.sh` | the config parity diff of the style acceptance: normalises generated configs and their stow sources (ini, toml, yaml, CSS, JSONC, Sway, shell and Python scripts) and prints the differences a config file does not allow; it takes the stow tree, the built trees and the config as arguments, and the config (with the personal values) lives in the private flake. Header of the script has the config format |
| `try-huginn.sh` | boots the installed laptop from its raw disk in QEMU, only after `ravnix-disk-guard` allows it; packaged as `packages/try-huginn`, which `packages/try-huginn/README.md` describes |
| `../.githooks/` | `pre-commit` (fast gate), `commit-msg` (boundary check on the message), `pre-push` (each pushed commit, message and ref name; then the full gate for a push to `main`, and otherwise the fast gate and a detached full gate per pushed branch tip) |

Tests: `tests/*.test.sh` and `hooks/test.sh`, run by the flake check
`scripts-tests`. `gate-run.test.sh` stubs `gh`, `ravnix-notify` and the
gate itself, and `githooks.test.sh` stubs `systemd-run`, so no test reaches
GitHub, Matrix or systemd. The gate's tests (`check.test.sh`,
`githooks.test.sh`) give their scratch repositories the style check through
a fake nix build, so they need the program: `scripts-tests` sets
`CHECK_STYLE`, and by hand it is
`CHECK_STYLE="$(nix build --no-link --print-out-paths .#check-style)/bin/check-style"`.
`tests/lib.sh` points `XDG_STATE_HOME` and `XDG_CACHE_HOME` into each test
file's scratch directory, so no test's gate records into your state or
waits for the lock of a real gate. The
flake checks `flake-gate-outputs` (`lib/flake-outputs.nix` on good and bad
outputs), `flake-gate-check-drv` (`lib/check-drv.nix` on a derivation and on
values that are none) and `flake-check-names` (the listing of the checks
evaluates none) cover the Nix side of the flake step.

## The flake step

`nix flake check` evaluates every check in one evaluator and keeps them all
alive: 15.6 GB at its peak without building and about 18 GB while building,
on a 27 GB laptop. The flake step checks the same things in a process per
check, all of them on one copy of the source that `nix flake prefetch`
makes at its start, so its verdict is about one tree even when the work
tree changes during the run: it lists the names of `checks.SYSTEM`, checks the other outputs with
`lib/flake-outputs.nix`, evaluates each check's derivation with its own
`nix eval` through `lib/check-drv.nix` (which refuses a check that is no
derivation, as `nix flake check` did) and builds it with `nix build DRV^*`,
and then names every check that failed and exits with the first failing
status. The header of `check.sh` has the details.

The flake step prints how far it is on its own line of standard output, once
when a check starts and once when it has a result (a failed one too):
`check.sh: progress <done> of <total>, running <name> <name>`, or
`check.sh: progress <done> of <total>` when none runs. The names are in the
order of the list. `ravnix-update` reads the newest such line from the
journal of the gate's unit; the line is a display and decides nothing.

`RAVNIX_CHECK_JOBS=N scripts/check.sh` runs N checks at once, each output
line marked with its check's name; N is any whole number from 1, and
anything else fails the full gate before its first step. Without it the
gate builds as many at once as the RAM and the CPUs allow: at most 85 % of
the available RAM in units of 4.3 GiB, since the largest check's evaluation
peaked at 4.3 GB (measured on 2026-11-08), and at most half the CPUs, since
each test VM takes 2; at least 1. The header of `check.sh` has the formula.

A Ctrl-C ends the gate in every phase of the flake step and in either mode.
The step runs every nix process as a background job, sends SIGTERM to the
ones still running, waits for them, and sends SIGKILL to any still running
after 10 s.

## The detached gate

A push to `main` runs the full gate before it goes out, as
`scripts/gate-run.sh --local SHA` for the commit pushed to `main`: it waits
for any detached gate (the lock below), checks that commit out into a clean
worktree, runs the gate there and posts nothing, and the push fails when the
gate does. A push of any other branch runs the fast gate and then starts the
full gate of each branch tip it pushes as a transient user unit,
`ravnix-gate-SHORT`, and returns. The maintainer approved this on
2026-12-10: the full gate runs before the merge instead of before the push.
The unit runs `scripts/gate-run.sh SHA`, which:

- waits until GitHub has SHA, since the hook runs before git sends it, with
  growing pauses for about 10 minutes; a commit that never appears means the
  push failed, so it runs no gate, posts nothing, says so on Matrix and
  exits 3;
- posts the commit status `ravnix/gate` as `pending` ("queued") on SHA;
- waits for any other gate on this machine (a lock under
  `${XDG_CACHE_HOME:-~/.cache}/ravnix/gate/`), so two full gates never share
  the RAM, and posts `pending` again ("running") once it holds the lock; a
  full `scripts/check.sh` run by hand takes the same lock and waits as well,
  while the gate's own `check.sh` is told it holds it
  (`RAVNIX_GATE_LOCK_HELD`);
- checks SHA out into a fresh detached worktree in that directory and runs
  that commit's `scripts/check.sh` there, so a working tree that moved on or
  holds uncommitted changes is never what the gate sees; a checkout that
  fails is posted as a `failure`;
- posts `success` or `failure` with the duration and what failed, sends one
  line to the Matrix topic `builds`, removes the worktree and exits with the
  gate's status. A status post that fails is tried again a few times.

A push of a commit whose unit `ravnix-gate-SHORT` is still active starts no
second gate; the hook says the gate already runs.

Each gate posts for its own commit only, so a gate that ends after a newer
push never overwrites the newer commit's status. Watch a gate with
`journalctl --user -fu ravnix-gate-SHORT`. With `ravnix/gate` required on
an up-to-date branch by the ruleset of `main`, what merges is what was
gated.

A gate that dies leaves its status `pending`, and pending blocks the merge.
A gate that is stopped (a reboot, `systemctl --user stop`) says so on
Matrix; one killed outright (the OOM killer) says nothing, and its status
stays pending for good. The pending status says the same. Either way, rerun
the gate of a branch's tip with:

```sh
scripts/gate-run.sh "$(git rev-parse BRANCH)"
```

It runs in the foreground; to run it detached as the hook does, under the
unit name the hook gives it:

```sh
sha="$(git rev-parse BRANCH)"
systemd-run --user --collect --unit "ravnix-gate-${sha:0:12}" --setenv=PATH \
  "$PWD/scripts/gate-run.sh" "$sha"
```

Add `--setenv=RAVNIX_GATE_REPO=OWNER/REPO` when gh cannot tell the
repository from the checkout's remotes. When the unit cannot start, the hook
says so and prints the same command, and the push goes on.

## Verified downloads

The full gate records each pair of Claude Code version and download store
path that `claude-code-verify` verified, one line `<version> <download>`
per pair, in `${XDG_STATE_HOME:-$HOME/.local/state}/ravnix/claude-code-verified`.
The file holds nothing secret. A store path names the download's bytes: the
download is a fixed-output derivation, so the same path is the same file.

| The verifier says | The gate |
| --- | --- |
| verified (exit 0) | passes, and records the pair |
| mismatch (exit 1) | fails, and removes the pair if it was recorded; the whole record when the pair cannot go alone, and when neither can, it names the file to delete |
| manifest unreachable (exit 3) | passes for a recorded pair and fails for any other, and says which case applied |
| anything else | fails, and leaves the record alone |

A record with any line of another shape (a NUL byte, a CR, a line of one
word, an empty line) counts as empty, and the next verified run replaces it.
A record the gate cannot write (a directory in its place, a read-only
state directory) does not fail a verified run; the gate says so, and a later
run with the manifest unreachable fails for that pair. Neither does a pair
the record could not hold as one line of its shape, such as a version with
a space in it: the gate does not record it. Delete the file to
make the gate check every download live again.

## Known gaps

Findings that are not fixed, so nobody mistakes them for covered.

- The flake step fails when this repository is checked out as a
  subdirectory of another git repository: `nix flake prefetch` copies the
  whole outer repository, the flake's directory survives only in
  `locked.dir`, and `path:` of the copy does not keep it, so nix finds no
  `flake.nix`. It fails closed; a normal clone is not affected.
- Only the flake step reads the one copy of the source. The claude-code
  step still reads the work tree, so a gate run during an edit can check
  two trees across its steps.
- The bounded stop (SIGTERM, then SIGKILL after 10 s) is tested for the
  per-check builds and the outputs check only; the system query, the copy,
  the listing and the JSON read have no test with a process that ignores
  SIGTERM.
- On the copy, `self.rev`, `self.shortRev` and `self.dirtyRev` are absent
  and `self.lastModified` is 0. Nothing in ravnix reads them.
- `check-public.sh` matches literals. It does not find a value that is
  compressed (a `.gz` file), encoded (base64, URL encoding), split across two
  lines, or written in another Unicode normal form (a decomposed `ö` against
  a composed entry).
- `check-public.sh` skips everything named `.git` at any depth, not only the
  top one. Git cannot track such a path, so through the gate this changes
  nothing; a directory checked outside git skips a nested repository's
  `.git` too.
- `check.sh` does not read untracked files: they are not part of any commit
  until staged, and pre-commit checks them then. A Stop hook therefore does
  not catch a value in a new file that was never staged.
- `check.sh` lays out the index with one `git cat-file` per file, which is
  fine for hundreds of files and slow for many thousands.
- Two full gates at once may each rewrite the record of verified downloads,
  and the last one wins, so a pair one of them recorded can be lost. That
  only makes a later run with the manifest unreachable fail for it.
- The record is per machine and per user: a pair verified on one host does
  not let the gate pass on another while the manifest is unreachable.
- Any program running as the user, an agent session included, can write
  the record. The match is exact, so malformed content cannot pass, but a
  forged line can: `<new version> <new download>` lets the gate pass for a
  binary nobody verified, while `downloads.claude.ai` is unreachable. That is
  all a forged line can do, since a reachable manifest is still checked
  live, and it is no larger than the user account itself, the gate's trust
  boundary: a program that can write the record can edit `check.sh` as well.
- The full gate that `check.sh` runs by hand builds the flake's checks from
  the work tree (the tracked files with their work-tree contents, copied
  once when the flake step starts), not from exactly one commit. The
  claude-code step reads the work tree again, on its own. The gate of a push
  runs `gate-run.sh` on a worktree of the pushed commit, for `main` and for
  a branch alike, and has neither gap.
- `git push --dry-run` runs pre-push as well, so a dry run of a branch push
  starts a detached gate of a commit GitHub never gets: it waits about 10
  minutes and then says on Matrix that the gate did not run. Stop it with
  `systemctl --user stop ravnix-gate-SHORT`, or let it end.
- A commit that GitHub makes itself, such as "Update branch" on a pull
  request, never meets pre-push, so no gate runs for it and the merge stays
  blocked. Fetch it and run its gate by hand: `git fetch`, then
  `scripts/gate-run.sh SHA`.
- `gate-run.sh` takes the GitHub repository from the URL pushed to when it is
  a `github.com` URL, and otherwise lets `gh` find it from the checkout's
  remotes, which fails with more than one GitHub remote and no
  `gh repo set-default`; the gate still runs and says on stderr that the
  status was not posted, and the merge stays blocked.
- A status that `gate-run.sh` posts is as trustworthy as the token `gh`
  holds: whoever has it can post `success` by hand. The model is mistakes,
  not malice.
- A detached gate waits for the lock without a time limit, so a gate that
  hangs holds up every later one; `systemctl --user stop` the hung unit.
- The copy is a source of type path, so the checks see no `self.rev`,
  `self.dirtyRev` or `self.shortRev`; nothing in ravnix reads them. A check
  that did would see them only under `nix build` by hand.
- The flake step evaluates the flake once for the listing, once for the other
  outputs and once per check, so it spends more CPU time on evaluation than
  `nix flake check` did; the RAM is what it saves.
- A check whose name holds a double quote, a control character or nothing
  cannot be named on nix's command line; the flake step fails it, by its name
  in JSON, rather than build it some other way.
- `lib/flake-outputs.nix` catches a value that throws and goes on to the next,
  as `nix flake check --keep-going` does, but `builtins.tryEval` sees only
  `throw` and `assert`. Any other evaluation error (a missing attribute, a
  type error) ends its evaluation with nix's message, so the step still fails,
  but the outputs after it are not reported in that run.
- An overlay's argument name is read from `builtins.toXML`, the one place the
  Nix language shows it. Like `nix flake check`, the step does not apply the
  overlay.
- With `RAVNIX_CHECK_JOBS` above 1, a check's stderr is merged into stdout,
  so its lines can be marked with the check's name, and the marking runs
  beside nix, so a check's last lines can come after the summary.
- A gate stopped by a signal to its process group, as Ctrl-C sends, stops the
  nix processes it started. A SIGTERM to the gate's own process alone, not
  its group, leaves its flake step running, as it did with `nix flake check`.
- Between a check's evaluation and its build, its derivation is not a GC
  root, so a garbage collection in that moment fails the check (falsely, and
  never falsely passes it); run the gate again.
- `commit-msg` stops reading at git's exact cut line, because under
  `--verbose` what follows is a diff that git drops. A message given with
  `-m` or `-F` that holds that line keeps the text below it, unchecked by
  `commit-msg`; `pre-push` reads every message in full and stops the push.
- `pre-push` checks only commits the remote's tracking refs do not have. When
  the deny list grows, older history is not checked again by itself; to check
  all of it, run `.githooks/pre-push` by hand with a URL as the remote name,
  which no tracking ref matches.
- `stop-gate.sh` blocks the first stop of every user turn while the gate is
  red for a reason the session cannot fix (a deny list that moved, a missing
  tool), since a new turn's first stop does not count as repeated. It is let
  through on the repeated stop; the behavior is phyllon's.
- Check discovery (`lib/discover-checks.nix`) refuses a `.nix` file directly
  in `tests/`, but a `.nix` file in a subdirectory of an area is silently no
  check, because helpers and fixtures go there. A discovered name that clashes
  with a check `flake.nix` defines itself (`scripts-tests`) throws, untested.
- `no-verify-guard.sh` reads the command text. It misses:
  - a command built at run time: an option held in a variable, base64,
    printf or `$'\x..'` escapes;
  - a script piped into a shell (`echo '...' | bash`, `cat <<EOF | sh`); a
    heredoc or here-string that the shell itself reads is judged;
  - a command run elsewhere (`ssh host '...'`), and runners other than
    `sh -c`, `eval`, `nix-shell --run`, `script`, `su` and `flock -c`, such
    as `watch` or `tmux send-keys`;
  - `$(...)` inside `${...}`, or in a heredoc no shell reads;
  - plumbing that makes commits without hooks (`git commit-tree`,
    `git update-ref`), `.git/config` edited by hand, and hooks deleted or
    made non-executable.

  It resolves git aliases from the configuration of the directory Claude
  Code runs it in. `pre-push` catches what such a commit would publish.

### The style step

The style check is the Odin program `tools/check-style` (the package
`check-style`, ported from the Bash script `scripts/check-style.sh`, which is
gone); its `README.md` says how it works and where it differs from the
script. The style step of `check.sh` runs the program that the index builds,
so a commit that changes the check is judged by the check it holds, and the
unstaged changes by the same program. Nix builds it from the index's
snapshot, once for each key: the SHA-256 of what the build reads, as that
snapshot holds it: `tools/check-style`, `lib/odin.nix`,
`lib/discover-tools.nix`, `flake.nix`, `flake.lock`, `docs/mermaid-theme.json`
and `docs/style.md`. The key comes from the snapshot and not from a second
read of the index, so an index staged while the gate runs cannot pair its
key with a build of the tree before it. The build is linked, as a garbage-collector root, at
`ravnix-gate/check-style-KEY` in the work tree's git directory
(`git rev-parse --absolute-git-dir`), so each linked worktree keeps its own
and loses it with the worktree; the link of an older key goes when a new one
is built. With the key unchanged the step calls no nix and costs the
program's run, a few hundredths of a second on this repository; after a
change to what the build reads it costs an evaluation and, when the
derivation changed, a build: about 0.5 s and 4 s, measured on 2026-11-16. A
second gate run at the same time, such as a commit while the Stop hook runs,
waits on `ravnix-gate/lock` and then uses the first one's build; a run that
builds also waits for the runs still using a cached program, so it never
removes a link one of them runs. Each of the two waits, for the shared lock
and for the exclusive one, gives up after 240 s and fails saying so; a run
that meets both in a row can pass the Stop hook's deadline of 300 s, and is
then killed and red, never green. Without nix and no build
for the key (exit 127), or when the build fails (nix's status), the step
fails and says why: there is no other style check to fall back to.

What it judges, and where:

- It judges styling sources by type and place: `*.nix`, CSS, `*.ini`,
  `*.conf`, `*.toml`, `*.jsonc`, `*.kdl`, `*.colors`, anything below a
  `modules/` or `hosts/` directory, and Markdown and Mermaid files (hex colors
  and init blocks only). A styling source of another kind outside those places
  (a Python script that draws, an SVG, Odin code) is not read, so "never write
  a hex color outside `modules/theme/`" (AGENTS.md) is wider than what the
  check enforces there.
- An exemption is a place at the root of the judged tree, never a directory
  name. Skipped whole: `.worktrees/`, `.superpowers/`, `tests/`,
  `scripts/tests/` and `tools/NAME/tests/` (fixtures that fail on purpose),
  and a directory named `.git` or `node_modules` at any depth. Hex colors are
  allowed in `modules/theme/` and `docs/style.md`, and in `vendor/`, the one
  root for vendored files, which every other rule still judges. A `themes/`,
  `tests/` or `vendor/` further down is judged like any other directory.
- The root is the current directory. A relative path, or an absolute one below
  the current directory, is placed by its path from there. A directory outside
  it is the root of its own tree. A file outside it is placed by its path as
  given, so it gets no exemption: run the check from the root of the checkout.

What it sees, and what it does not (the false negatives):

- Hex colors are `#` plus 6 or 8 digits, and a bare `rrggbb` or `rrggbbaa`
  value on a color key (`fuzzel` and `swaylock` write them), which is a
  hex-color hit outside `modules/theme/` and, with an alpha below `ff`, an
  opacity hit. A color key is one that holds `color` or `colour`, or has a
  dash or underscore separated part `background`, `foreground`, `bg`, `fg`,
  `border`, `selection`, `match`, `placeholder`, `prompt`, `counter`,
  `separator`, `frame`, `text` or `input`. Not seen: a bare color on another
  key, one that shares its line with other values, a six-digit color with
  no letter in it (`333333`), except Mocha's own Mantle and Surface0, and a
  value of the letters a to f only (`abcdef`, `facade`, `deadbeef`), which
  counts as a color only when every byte is one digit twice (`ffeedd`, as
  `#fed` expands).
- `#rgb` and `#rgba` are searched only in CSS files, in quotes and after a
  color property, because `#123` and `#add` are issue numbers and anchors
  everywhere else. Colors written as `rgb(...)`, a name, `0xRRGGBB` or a
  decimal triple (KDE) are not hex colors to it.
- An eight-digit hex color is read as `#rrggbbaa`. One written `#aarrggbb`
  (Qt, Android) is a hex-color hit anyway, and inside `modules/theme/` it is
  a false opacity hit unless it is fully opaque in both readings.
- An all-digit `#123456` is taken for an issue number in Markdown, on a comment
  line and in a trailing `#`, `//` or (Lua) `--` comment. The all-digit Mocha colors
  Mantle and Surface0 are still found, but another all-digit color in prose
  (`#333333`) is not. A link target, `](#facade)` or `href="#facade"`, is no
  color, which also hides a real color written as a link target.
- The lock ring's exemption is a key name: `inside-color` and
  `inside-*-color`, bare or with a `#`, when the key and the value are on one
  line. A translucent value on any other key is a hit.
- Opacity keys are every key that ends in `opacity` and the key `alpha` bare
  or led by a surface (`background`, `bg`, `window`, `inactive`, `border`,
  `text`, ... `_alpha`), so a `smoothing_alpha` is no hit. Another alpha key
  (`layer_alpha`) is not seen, nor an alpha spelled `fade(`, `color-mix(` or
  as a percentage word. Neovim's `winblend` and `pumblend` are hits above 0
  (`vim.o.pumblend = 10`, `set winblend=10`); not seen: the same option set
  from another option (`winblend = vim.o.pumblend`), a `blend` attribute of a
  highlight group, and a program's own default that the configuration never
  writes. LazyVim sets `pumblend = 10` itself, so a Neovim module has to write
  `vim.opt.pumblend = 0`; the check cannot tell that it did not. Sway's `opacity` command is a hit also inside a
  quoted string; prose in a string that starts `opacity 0.5` is a false hit.
- `transparent` is a hit as the value of a key set with `=`, as the last word of
  a CSS declaration on a color property (a name with `color`, `background`,
  `border`, `outline`, `fill`, `stroke`, `shadow` or `caret` in it), and in
  `@define-color name transparent`. After a colon on any other key it is prose
  (`Default: transparent`), so `"ui.menu": "transparent"` in JSON or YAML is not
  seen. It is not seen inside a function (`linear-gradient(to right,
  transparent, red)`). `rgba(0, 0, 0, 0)` is judged by its alpha.
- Radius: `border-radius` and its per-corner forms, every key that ends in
  `radius` or `-radius` (except the lock ring's `indicator-radius`,
  `ring-radius` and `lock-ring-radius`, which are gauge geometry; any other
  ring, such as `focus_ring_radius`, has a corner, and any other radius that is
  no corner is a false hit: widening the exemption needs the maintainer), a key with
  `border` in its name set to `rounded`, and `round_corners` or
  `rounded_corners` with any value but 0, false, off, no or none. Not seen:
  other spellings of the same thing (Hyprland's `rounding`, a `style` set to
  `rounded`, rounded box-drawing glyphs `╭╮╰╯` in a prompt or a border
  string), and a radius built by interpolation (`"border-${side}-radius"`),
  taken from a variable (`var(--r)` is a hit, `cfg.radius` is not) or set by a
  sibling rule.
- Motion is the keys `transition*`, `animation*` and `@keyframes`, and
  `enable-animations` and `gtk-enable-animations` set to anything but an
  off-value (`none`, `false`, `off`, `no`, `0`, `0s`, `0ms`). Other ways to
  move are not judged: a blinking cursor, smooth scrolling, a key such as
  `animations-enabled`. The key is judged also as the last part of a Nix
  attribute path (`gtk.gtk3.extraConfig.gtk-enable-animations = true`); a CSS
  class selector with a pseudo-class (`.animation-x:hover`) is no key, in a CSS
  file and in a stylesheet inside a Nix string, as long as its line ends in `,`
  or `{` or the rule opens right after it (a selector alone on its line, with
  the `{` on the next, is a false hit in a string).
  An attribute that is named like a key (`animation-nvim = ...` in a plugin
  set) is a false hit, as is prose that starts `transition:` or `animation:`
  (in a multi-line string, say).
- Comment lines (`#` and a space, `;`, `//`, `--` in Lua, `/*`, a leading `*`)
  are not searched for radius, opacity and motion. A `/* ... */` that ends
  before more code is cut out of the line. The body lines of a block comment
  that do not start with `*` are searched, so prose there can be a false
  positive; a comment that trails code on its line (`x = 1; # radius: 4`) is
  searched too. A hex color in a comment is a hit on purpose.
- The line of a hit is the line of the match; a declaration that spans lines
  (`border-radius:` on one, its value on the next) is judged by the first.
- Mermaid blocks (`%%{init: ...}%%` and `%%{initialize: ...}%%`, also with
  white space after the brace) are compared with the shared one without white
  space, so the key order counts. Theme settings given other than by an init
  block (front matter `config:`), directives other than init, and Mermaid
  shapes are not judged.
