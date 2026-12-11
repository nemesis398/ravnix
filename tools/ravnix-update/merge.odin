// Step 5: push the bump branch, open its pull request (or find the open
// one), wait for the gate's status ravnix/gate on the pushed tip, merge,
// and bring main up to the merge. The gate is the detached one pre-push
// starts (scripts/README.md, "The detached gate"); when none has posted a
// status 10 minutes after the push, it is started here, once, as the same
// transient unit pre-push would have used.
package ravnix_update

import "core:fmt"
import "core:path/filepath"
import "core:strconv"
import "core:strings"
import "core:time"

GATE_CONTEXT :: "ravnix/gate"
GATE_GRACE :: 10 * time.Minute
GATE_POLL :: time.Minute

gh :: proc(dir: string, args: ..string) -> Cmd {
	argv := make([]string, len(args) + 1, context.temp_allocator)
	argv[0] = "gh"
	copy(argv[1:], args)
	return {argv = argv, dir = dir}
}

// gate_unit is the user unit of the gate of sha, as pre-push names it.
gate_unit :: proc(sha: string) -> string {
	return fmt.tprintf("ravnix-gate-%s", sha[:min(12, len(sha))])
}

// keep_state saves the state, so a resume finds the push and the pull
// request; a failure is said and changes nothing else.
keep_state :: proc(r: ^Runner) {
	if !save_state(r.dir, r.state) {
		hwrite(r.hooks, fmt.tprintf("ravnix-update: cannot save the state in %s\n", r.dir))
	}
}

// merge brings the bump branch into main through its pull request once the
// gate passed on the branch's tip, and sets the state to Pin. False is a
// stop.
merge :: proc(r: ^Runner) -> bool {
	dir := r.cfg.ravnix_checkout
	branch := r.state.branch
	if branch == "" {
		r.state.step = .Pin
		return true
	}
	res, ok := step_run(r, "find the branch's tip", git(dir, "rev-parse", "HEAD"))
	sha := strings.trim_space(string(res.stdout))
	if !ok || sha == "" {
		stop(r, .Merge, fmt.tprintf("cannot read the tip of %s in %s", branch, dir), res)
		return false
	}
	short := sha[:min(12, len(sha))]
	host := remote_host(r, dir)

	// A resume whose tip is pushed already does not push again; a fix
	// committed since moves the tip, and then the new tip is pushed and
	// waited on.
	if r.state.pushed_sha != sha {
		key_line(r, "push of the bump branch", host)
		if res, ok = step_run(r, "push the bump branch", git(dir, "push", "-u", "origin", branch)); !ok {
			stop(r, .Merge, fmt.tprintf("git push -u origin %s fails", branch), res)
			return false
		}
		r.state.pushed_sha = strings.clone(sha)
		r.state.pushed_at = time.to_unix_seconds(hnow(r.hooks))
		keep_state(r)
	}

	if !find_or_open_pr(r, dir, branch) {
		return false
	}
	if !wait_for_gate(r, dir, sha, short) {
		return false
	}

	pr := fmt.tprintf("%d", r.state.pr) if r.state.pr > 0 else branch
	if res, ok = step_run(r, "merge the pull request", gh(dir, "pr", "merge", pr, "--merge", "--match-head-commit", sha)); !ok {
		stop(r, .Merge, fmt.tprintf("gh pr merge %s fails", pr), res)
		return false
	}
	key_line(r, "fetch of the merged main", host)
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
	if _, ok = step_run(r, "drop the bump branch", git(dir, "branch", "-d", branch)); !ok {
		hwrite(r.hooks, fmt.tprintf("ravnix-update: the merged branch %s stays in %s; delete it by hand\n", branch, dir))
	}
	ref := strings.concatenate({"repos/{owner}/{repo}/git/refs/heads/", branch}, context.temp_allocator)
	if _, ok = step_run(r, "drop the remote bump branch", gh(dir, "api", "-X", "DELETE", ref)); !ok {
		hwrite(r.hooks, fmt.tprintf("ravnix-update: the merged branch %s stays on GitHub; delete it by hand\n", branch))
	}
	r.state.branch = ""
	r.state.pr = 0
	r.state.pushed_sha = ""
	r.state.pushed_at = 0
	r.state.step = .Pin
	keep_state(r)
	return true
}

// find_or_open_pr keeps the branch's open pull request, or opens one with
// the bump commit's subject and body.
find_or_open_pr :: proc(r: ^Runner, dir, branch: string) -> bool {
	res, ok := step_run(r, "find the open pull request", gh(dir, "pr", "view", branch, "--json", "number,state", "--jq", `select(.state=="OPEN") | .number`))
	if ok {
		if n, nok := strconv.parse_int(strings.trim_space(string(res.stdout)), 10); nok && n > 0 {
			r.state.pr = n
			keep_state(r)
			return true
		}
	}
	res, ok = step_run(r, "open the pull request", gh(dir, "pr", "create", "--base", "main", "--head", branch, "--fill-first"))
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

// wait_for_gate looks at the gate's status on sha each minute until it is
// success, a failure (a stop with the gate's journal) or the configured
// timeout (a stop). No status at all 10 minutes after the push means no
// gate started; it is started by hand, once.
wait_for_gate :: proc(r: ^Runner, dir, sha, short: string) -> bool {
	timeout := r.cfg.gate_timeout_minutes if r.cfg.gate_timeout_minutes > 0 else DEFAULT_GATE_TIMEOUT_MINUTES
	start := hnow(r.hooks)
	deadline := time.time_add(start, time.Duration(timeout) * time.Minute)
	pushed := time.unix(r.state.pushed_at, 0)
	unit := gate_unit(sha)
	endpoint := strings.concatenate({"repos/{owner}/{repo}/commits/", sha, "/status"}, context.temp_allocator)
	query := fmt.tprintf(`.statuses[] | select(.context=="%s") | .state`, GATE_CONTEXT)
	started_by_hand := false
	for {
		res, ok := step_run(r, "look at the gate's status", gh(dir, "api", endpoint, "--jq", query))
		state := strings.trim_space(string(res.stdout)) if ok else ""
		switch state {
		case "success":
			return true
		case "failure", "error":
			journal, _ := step_run(r, "read the gate's journal", {argv = {"journalctl", "--user", "-u", unit, "--no-pager", "-o", "cat", "-n", fmt.tprintf("%d", ERROR_TAIL)}})
			stop(r, .Merge, fmt.tprintf("the gate failed on %s (%s is %s); its log: journalctl --user -u %s", short, GATE_CONTEXT, state, unit), journal)
			return false
		}
		now := hnow(r.hooks)
		if ok && state == "" && !started_by_hand && time.diff(pushed, now) >= GATE_GRACE {
			started_by_hand = true
			start_gate(r, dir, sha, unit)
		}
		if time.diff(now, deadline) <= 0 {
			stop(
				r,
				.Merge,
				fmt.tprintf("no result of %s on %s after %d minutes; watch it with journalctl --user -fu %s, or rerun scripts/gate-run.sh %s", GATE_CONTEXT, short, timeout, unit, sha),
				res,
			)
			return false
		}
		waited := int(time.duration_minutes(time.diff(start, now)))
		hwrite(r.hooks, fmt.tprintf("ravnix-update: waiting for %s on %s: %s, %d of %d minutes\n", GATE_CONTEXT, short, state if state != "" else "no status yet", waited, timeout))
		hsleep(r.hooks, GATE_POLL)
	}
}

// start_gate starts scripts/gate-run.sh on sha as the transient user unit
// pre-push would have started. A start that fails is said; the wait goes
// on, and its timeout ends it.
start_gate :: proc(r: ^Runner, dir, sha, unit: string) {
	hwrite(r.hooks, fmt.tprintf("ravnix-update: no %s on %s 10 minutes after the push; starting the gate as %s\n", GATE_CONTEXT, sha[:min(12, len(sha))], unit))
	script, _ := filepath.join({dir, "scripts", "gate-run.sh"}, context.temp_allocator)
	cmd := Cmd {
		argv = {"systemd-run", "--user", "--quiet", "--collect", "--property=Type=exec", "--unit", unit, "--setenv=PATH", "--", script, sha},
		dir  = dir,
	}
	if _, ok := step_run(r, "start the gate", cmd); !ok {
		hwrite(r.hooks, fmt.tprintf("ravnix-update: the gate did not start; run it with: scripts/gate-run.sh %s\n", sha))
	}
}
