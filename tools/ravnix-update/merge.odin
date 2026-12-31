// Step 5: push the bump branch, open its pull request (or find the open
// one), wait for the gate's status ravnix/gate on the pushed tip, merge,
// and bring main up to the merge. The gate is the detached one pre-push
// starts (scripts/README.md, "The detached gate"); when none has posted a
// status 10 minutes after the push, it is started here, once, as the same
// transient unit pre-push would have used, with the environment pre-push
// forwards to it. A run that pushed nothing starts it again when the gate of
// the last run died, or was red and the user wants it once more. What merges is
// what was gated: when main moved while the gate ran, the run takes it in and
// gates once more. Once GitHub took the merge, the state says so at once, and a
// resume only brings main up.
package ravnix_update

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "core:sys/linux"
import "core:time"

GATE_CONTEXT :: "ravnix/gate"
GATE_GRACE :: 10 * time.Minute
GATE_POLL :: time.Minute

gh :: proc(dir: string, args: ..string) -> Cmd {
	return program_in(dir, "gh", ..args)
}

// short_sha is a commit as the gate's unit and the messages name it, twelve
// characters.
short_sha :: proc(sha: string) -> string {
	return sha[:min(12, len(sha))]
}

// gate_unit is the user unit of the gate of sha, as pre-push names it.
gate_unit :: proc(sha: string) -> string {
	return fmt.tprintf("ravnix-gate-%s", short_sha(sha))
}

// keep_state saves the state, so a resume finds what is done; a failure is said
// and changes nothing else.
keep_state :: proc(r: ^Runner) {
	if !save_state(r.dir, r.state) {
		say(r, fmt.tprintf("ravnix-update: cannot save the state in %s\n", r.dir))
	}
}

// merge_begins is what step 5 does first, for its line: a run whose merge
// GitHub took already only brings main up, and one that pushed before may
// have nothing to push.
merge_begins :: proc(st: State) -> string {
	switch {
	case st.merged:
		return "bringing main up"
	case st.pushed_sha != "":
		return "looking for the pull request"
	}
	return "pushing the branch"
}

// merge brings the bump branch into main through its pull request once the
// gate passed on the branch's tip, sets the state to Pin and ends the
// step's line. False is a stop.
merge :: proc(r: ^Runner) -> bool {
	dir := r.cfg.ravnix_checkout
	branch := r.state.branch
	if branch == "" {
		r.state.step = .Pin
		progress_end(r, "nothing to merge")
		return true
	}
	remote := remote_url(r, dir)
	if !r.state.merged && !merge_pr(r, dir, branch, remote) {
		return false
	}
	// Bringing main up clears the number.
	pr := r.state.pr
	if !bring_main_up(r, dir, branch, remote) {
		return false
	}
	progress_end(r, fmt.tprintf("pull request %d merged", pr) if pr > 0 else "pull request merged")
	return true
}

// merge_pr pushes the branch's tip, finds or opens its pull request, waits
// for the gate and merges, and marks the state merged at once. It does not
// merge a tip that lacks commits of main (go_again). A pull
// request GitHub merged already at the pushed tip counts as this merge. A
// branch that was deleted on GitHub since its push is pushed again before a
// pull request is opened.
merge_pr :: proc(r: ^Runner, dir, branch, remote: string) -> bool {
	sha, res := branch_tip(r, dir, branch)
	if sha == "" {
		stop(r, .Merge, fmt.tprintf("cannot read the tip of %s in %s", branch, dir), res)
		return false
	}
	short := short_sha(sha)

	// A resume whose tip is pushed already does not push again; a fix
	// committed since moves the tip, and then the new tip is pushed and
	// waited on.
	pushed := r.state.pushed_sha != sha
	if pushed && !push_branch(r, dir, branch, sha, remote) {
		return false
	}

	merged, open := find_pr(r, dir, branch)
	if merged {
		say(r, fmt.tprintf("ravnix-update: pull request %d of %s is merged already\n", r.state.pr, short))
		r.state.merged = true
		keep_state(r)
		return true
	}
	again := false
	if !open {
		if again = !pushed && gone_on_github(r, dir, branch); again {
			say(r, fmt.tprintf("ravnix-update: the branch %s is gone on GitHub; it is pushed again\n", branch))
			if !push_branch(r, dir, branch, sha, remote) {
				return false
			}
		}
		if !open_pr(r, dir, branch) {
			return false
		}
	}
	if !wait_for_gate(r, dir, sha, short, pushed || again, again) {
		return false
	}
	// No answer is no reason to stop: GitHub may still take the merge.
	if behind := behind_main(r, dir, sha); behind > 0 {
		go_again(r, sha, behind)
		return false
	}

	progress_text(r, "merging")
	pr := fmt.tprintf("%d", r.state.pr) if r.state.pr > 0 else branch
	ok: bool
	if res, ok = step_run(r, "merge the pull request", gh(dir, "pr", "merge", pr, "--merge", "--match-head-commit", sha)); !ok {
		if behind := behind_main(r, dir, sha); behind > 0 {
			go_again(r, sha, behind)
			return false
		}
		stop(r, .Merge, fmt.tprintf("gh pr merge %s fails", pr), res)
		return false
	}
	// GitHub has the merge: a stop from here on must not merge again.
	r.state.merged = true
	keep_state(r)
	return true
}

// behind_main is how many commits of main GitHub says that sha lacks, 0 when it
// gives no answer.
behind_main :: proc(r: ^Runner, dir, sha: string) -> int {
	endpoint := strings.concatenate({"repos/{owner}/{repo}/compare/main...", sha}, context.temp_allocator)
	res, ok := step_run(r, "look whether main moved", gh(dir, "api", endpoint, "--jq", ".behind_by"))
	behind, is_number := strconv.parse_int(strings.trim_space(string(res.stdout)), 10)
	return behind if ok && is_number else 0
}

// go_again ends the pass at a tip that main has left behind, and the run goes
// on with another one, which takes main in, updates the inputs and gates once
// more. That pass gives the branch a new tip; when it did not, the fetch brings
// nothing of what GitHub sees, and one more pass would end here too: a stop.
go_again :: proc(r: ^Runner, sha: string, behind: int) {
	if r.overtaken == sha {
		stop(r, .Merge, fmt.tprintf("GitHub says that %s lacks %d commits of main, but git fetch brings none", short_sha(sha), behind), {})
		return
	}
	r.overtaken = strings.clone(sha)
	progress_end(r, "main moved during the gate")
	say(r, fmt.tprintf("ravnix-update: main moved during the gate (%d commits), and only what was gated may merge; going on with main taken in\n", behind))
	keep_state(r)
	r.again = true
}

// push_branch pushes the branch, whose tip is sha, and keeps that in the state.
// pre-push starts the gate. False is a stop.
push_branch :: proc(r: ^Runner, dir, branch, sha, remote: string) -> bool {
	progress_text(r, "pushing the branch")
	key_line(r, "push of the bump branch", remote)
	if res, ok := step_run(r, "push the bump branch", git(dir, "push", "-u", "origin", branch)); !ok {
		stop(r, .Merge, fmt.tprintf("git push -u origin %s fails", branch), res)
		return false
	}
	r.state.pushed_sha = strings.clone(sha)
	r.state.pushed_at = time.to_unix_seconds(hnow(r.hooks))
	keep_state(r)
	return true
}

// bring_main_up checks main out, fast-forwards it to the merge, drops the
// bump branch here and on GitHub, and sets the state to Pin; a bump of it that
// was set aside waits no longer. The one here stays when it got commits during
// the gate, and the one on GitHub when somebody pushed commits to it that main
// lacks.
bring_main_up :: proc(r: ^Runner, dir, branch, remote: string) -> bool {
	res: Run_Result
	ok: bool
	progress_text(r, "bringing main up")
	key_line(r, "fetch of the merged main", remote)
	if res, ok = step_run(r, "back to main", git(dir, "checkout", "main")); !ok {
		stop(r, .Merge, fmt.tprintf("cannot go back to main in %s", dir), res)
		return false
	}
	if res, ok = step_run(r, "fetch the merge", git(dir, "fetch", "origin")); !ok {
		stop(r, .Merge, "git fetch origin fails after the merge", res)
		return false
	}
	if res, ok = step_run(r, "fast-forward main", git(dir, "merge", "--ff-only", "origin/main")); !ok {
		stop(r, .Merge, "cannot fast-forward main to origin/main after the merge", res)
		return false
	}
	// The branch is merged; one left behind is untidy, not wrong.
	if has_branch(r, dir, branch) {
		if _, ok = step_run(r, "drop the bump branch", git(dir, "branch", "-d", branch)); !ok {
			if late, _, counted := count_commits(r, dir, fmt.tprintf("main..%s", branch)); counted && late > 0 {
				say(r, fmt.tprintf("ravnix-update: the branch %s stays in %s, because it holds %d commits that main lacks; they are not in the merge\n", branch, dir, late))
			} else {
				say(r, fmt.tprintf("ravnix-update: the merged branch %s stays in %s; delete it by hand\n", branch, dir))
			}
		}
	}
	// As the fetch has just seen it.
	remote_ref := strings.concatenate({"refs/remotes/origin/", branch}, context.temp_allocator)
	if _, ok = step_run(r, "look for the remote branch in main", git(dir, "merge-base", "--is-ancestor", remote_ref, "origin/main")); ok {
		drop_remote_branch(r, dir, branch, "merged branch")
	} else if !gone_on_github(r, dir, branch) {
		say(r, fmt.tprintf("ravnix-update: the merged branch %s stays on GitHub, because it has commits that main lacks\n", branch))
	}
	end_aside(r, branch)
	forget_branch(&r.state)
	r.state.step = .Pin
	keep_state(r)
	return true
}

// find_pr looks for the branch's pull request and keeps the number of one that
// is open, or merged at the pushed tip: a merge GitHub took before the state
// could say so. Any other one is neither.
find_pr :: proc(r: ^Runner, dir, branch: string) -> (merged, open: bool) {
	progress_text(r, "looking for the pull request")
	number, state, head, _, _ := view_pr(r, dir, branch)
	open = state == "OPEN"
	merged = state == "MERGED" && r.state.pushed_sha != "" && head == r.state.pushed_sha
	if open || merged {
		r.state.pr = number
		keep_state(r)
	}
	return
}

// open_pr opens a pull request with the bump commit's subject and body. False
// is a stop.
open_pr :: proc(r: ^Runner, dir, branch: string) -> bool {
	progress_text(r, "opening the pull request")
	res, ok := step_run(r, "open the pull request", gh(dir, "pr", "create", "--base", "main", "--head", branch, "--fill-first"))
	if !ok {
		stop(r, .Merge, fmt.tprintf("gh pr create fails for %s", branch), res)
		return false
	}
	// gh prints the pull request's URL, .../pull/N.
	url := strings.trim_space(string(res.stdout))
	if i := strings.last_index_byte(url, '\n'); i >= 0 {
		url = url[i + 1:]
	}
	r.state.pr = 0
	if i := strings.last_index_byte(url, '/'); i >= 0 {
		if n, nok := strconv.parse_int(url[i + 1:], 10); nok {
			r.state.pr = n
		}
	}
	keep_state(r)
	return true
}

// gate_status is the state of the gate's status on sha, "" for none; ok is false
// when GitHub gives no answer.
gate_status :: proc(r: ^Runner, dir, sha: string) -> (state: string, res: Run_Result, ok: bool) {
	endpoint := strings.concatenate({"repos/{owner}/{repo}/commits/", sha, "/status"}, context.temp_allocator)
	query := fmt.tprintf(`.statuses[] | select(.context=="%s") | .state`, GATE_CONTEXT)
	res, ok = step_run(r, "look at the gate's status", gh(dir, "api", endpoint, "--jq", query))
	if ok {
		state = strings.trim_space(string(res.stdout))
	}
	return
}

// wait_for_gate looks at the gate's status on sha each minute until it is
// success, a failure (a stop with the gate's journal) or the configured
// timeout (a stop). No status at all 10 minutes after the push means no
// gate started; it is started by hand, once. Between two looks the live line
// shows how far the gate is; without a terminal there is one line a minute.
// How long the gate took is kept for the next run when this run pushed sha
// and saw its gate at work: one that is green at the first look ran before.
//
// Without a push the gate of an earlier run is what the first look finds. A
// red one runs again if the user says so, or without a question when its unit
// runs: then a new gate is at work whose first status did not reach GitHub. The
// old verdict stays there until the new gate posts, so it is ignored until
// another state was seen, for 10 minutes and for as long as the unit runs. A
// pending one has died when its unit does not run and nobody holds the gates'
// lock, as a gate run by hand would; it is started again without a question.
// The timeout then counts from that start.
// When sha was pushed_before as well, the push of now has started another gate,
// and a red verdict of the first look is ignored in the same way.
wait_for_gate :: proc(r: ^Runner, dir, sha, short: string, pushed_now, pushed_before: bool) -> bool {
	timeout := r.cfg.gate_timeout_minutes
	start := hnow(r.hooks)
	deadline := time.time_add(start, time.Duration(timeout) * time.Minute)
	pushed := time.unix(r.state.pushed_at, 0)
	unit := gate_unit(sha)
	started_by_hand := false
	// The status was read before; the verdict that is ignored, "" for none;
	// no gate was at work while the status was pending.
	looked, dead := false, false
	old := ""
	gate_start := pushed
	seen_at_work := false
	hint := ""
	if minutes, known := load_last_gate(r.dir); known {
		hint = fmt.tprintf("(last gate %d)", minutes)
	}
	for {
		state, res, ok := gate_status(r, dir, sha)
		first := ok && !looked
		looked |= ok
		if state != "" && state != old {
			old = ""
		}
		again := false
		switch state {
		case "success":
			if pushed_now && seen_at_work {
				save_last_gate(r.dir, time.diff(gate_start, hnow(r.hooks)))
			}
			return true
		case "failure", "error":
			if state == old {
				if time.diff(start, hnow(r.hooks)) < GATE_GRACE || unit_runs(unit_state(r, unit)) {
					break
				}
				// A gate posts its result before it ends: look once more.
				old = ""
				continue
			}
			if first && (pushed_before || (!pushed_now && unit_runs(unit_state(r, unit)))) {
				old = strings.clone(state, context.temp_allocator)
				break
			}
			if first && !pushed_now && ask_gate_again(r, short) {
				again = start_gate(r, dir, sha, unit, fmt.tprintf("running the gate of %s again", short))
				if again {
					old = strings.clone(state, context.temp_allocator)
					break
				}
			}
			journal, _ := step_run(r, "read the gate's journal", {argv = {"journalctl", "--user", "-u", unit, "--no-pager", "-o", "cat", "-n", fmt.tprintf("%d", ERROR_TAIL)}})
			stop(
				r,
				.Merge,
				fmt.tprintf("the gate failed on %s", short),
				journal,
				fmt.tprintf("%s is %s; its log: journalctl --user -u %s; ravnix-update, started again, offers to repeat it if it failed for a passing reason", GATE_CONTEXT, state, unit),
			)
			return false
		case "pending":
			if pushed_now || started_by_hand {
				break
			}
			if !gate_is_gone(r, unit) {
				dead = false
				break
			}
			if !dead {
				// A gate posts its result before it ends: look once more.
				dead = true
				continue
			}
			started_by_hand = true
			again = start_gate(r, dir, sha, unit, fmt.tprintf("%s on %s is pending, but its gate no longer runs", GATE_CONTEXT, short))
		}
		now := hnow(r.hooks)
		if again {
			started_by_hand = true
			start = now
			deadline = time.time_add(start, time.Duration(timeout) * time.Minute)
			// The live line reads the unit's journal from here on, without
			// what the old gate wrote.
			r.state.pushed_at = time.to_unix_seconds(now)
			keep_state(r)
		}
		if old != "" || again {
			// What was read is the old gate's.
			state = ""
		}
		if ok && state == "" && old == "" && !started_by_hand && time.diff(pushed, now) >= GATE_GRACE {
			started_by_hand = true
			gate_start = now
			start_gate(r, dir, sha, unit, fmt.tprintf("no %s on %s 10 minutes after the push", GATE_CONTEXT, short))
		}
		if time.diff(now, deadline) <= 0 {
			stop(
				r,
				.Merge,
				fmt.tprintf("no result of %s on %s after %d minutes", GATE_CONTEXT, short, timeout),
				res,
				fmt.tprintf("watch it with journalctl --user -fu %s; ravnix-update, started again, waits for it again", unit),
			)
			return false
		}
		seen_at_work |= ok
		if hcolumns(r.hooks) > 0 {
			watch_gate(r, unit, state, ok, hint)
			continue
		}
		waited := int(time.duration_minutes(time.diff(start, now)))
		say(r, fmt.tprintf("ravnix-update: waiting for %s on %s: %s, %d of %d minutes\n", GATE_CONTEXT, short, status_text(state, ok), waited, timeout))
		hsleep(r.hooks, GATE_POLL)
	}
}

// ask_gate_again asks whether a gate that was red before this run, on the
// commit short, runs once more.
ask_gate_again :: proc(r: ^Runner, short: string) -> bool {
	yes, _ := ask_unless_no(
		r,
		fmt.tprintf("The gate was red on %s and nothing has changed since. Run it again? [Y/n] ", short),
		fmt.tprintf("the gate was red on %s, answer whether to run it again", short),
	)
	return yes
}

// unit_state is what systemd calls the state of unit, "" for no answer. A unit
// that ended is unloaded (--collect), and then it is inactive too.
unit_state :: proc(r: ^Runner, unit: string) -> string {
	res, _ := step_run(r, "look for the gate's unit", {argv = {"systemctl", "--user", "is-active", unit}})
	return strings.trim_space(string(res.stdout))
}

// unit_runs is whether state is one of a unit at work. No answer is not a yes.
unit_runs :: proc(state: string) -> bool {
	switch state {
	case "active", "activating", "reloading", "refreshing", "deactivating":
		return true
	}
	return false
}

// gate_is_gone is whether systemd says that unit does not run, and nobody holds
// the gates' lock either: a gate run by hand has no unit. Whose gate holds the
// lock cannot be seen, and one that waits for it is alive too. No answer is not
// a yes.
gate_is_gone :: proc(r: ^Runner, unit: string) -> bool {
	state := unit_state(r, unit)
	return (state == "inactive" || state == "failed") && !gate_lock_held()
}

// gate_lock_held is whether somebody holds the lock that scripts/gate-run.sh
// and scripts/check.sh take. It asks for a shared lock without waiting and lets
// go at once. A missing file is held by nobody; one that cannot be tried counts
// as held. take_run_lock does not fit: it makes the file, and keeps the lock.
gate_lock_held :: proc() -> bool {
	base := os.get_env("XDG_CACHE_HOME", context.temp_allocator)
	if base == "" {
		base, _ = filepath.join({os.get_env("HOME", context.temp_allocator), ".cache"}, context.temp_allocator)
	}
	path, _ := filepath.join({base, "ravnix", "gate", "lock"}, context.temp_allocator)
	f, err := os.open(path)
	if err != nil {
		return err != os.General_Error.Not_Exist
	}
	defer os.close(f)
	fd := linux.Fd(os.fd(f))
	for {
		#partial switch linux.flock(fd, {.SH, .NB}) {
		case .NONE:
			_ = linux.flock(fd, {.UN})
			return false
		case .EINTR:
			continue
		}
		return true
	}
}

// GATE_ENV is what pre-push forwards to the gate's unit when it is set
// (.githooks/pre-push); systemd-run takes each value from this process.
GATE_ENV :: [?]string{"PATH", "RAVNIX_CHECK_JOBS", "RAVNIX_CHECK_REMOTE", "XDG_CACHE_HOME", "XDG_STATE_HOME", "RAVNIX_GATE_REPO"}

// start_gate starts scripts/gate-run.sh on sha as the transient user unit
// pre-push would have started, with the environment pre-push forwards. A
// RAVNIX_GATE_REPO that is not set is left to gate-run.sh, which then posts
// to the checkout's own repository. why is said first. False is a start that
// failed, which is said too.
start_gate :: proc(r: ^Runner, dir, sha, unit, why: string) -> bool {
	say(r, fmt.tprintf("ravnix-update: %s; starting the gate as %s\n", why, unit))
	script, _ := filepath.join({dir, "scripts", "gate-run.sh"}, context.temp_allocator)
	argv := make([dynamic]string, context.temp_allocator)
	append(&argv, "systemd-run", "--user", "--quiet", "--collect", "--property=Type=exec", "--unit", unit)
	for name in GATE_ENV {
		if _, set := os.lookup_env(name, context.temp_allocator); set || name == "PATH" {
			append(&argv, strings.concatenate({"--setenv=", name}, context.temp_allocator))
		}
	}
	append(&argv, "--", script, sha)
	cmd := Cmd {
		argv = argv[:],
		dir  = dir,
	}
	_, ok := step_run(r, "start the gate", cmd)
	if !ok {
		say(r, fmt.tprintf("ravnix-update: the gate did not start; run it with: scripts/gate-run.sh %s\n", sha))
	}
	return ok
}
