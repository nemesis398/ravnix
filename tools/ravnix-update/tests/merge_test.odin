// Step 5: the push, the pull request, the wait on the gate and the merge.
package ravnix_update_tests

import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:testing"
import "core:time"
import ru ".."

OLD_SHA :: "1111111111111111111111111111111111111111"
NEW_SHA :: "abcdef0123456789abcdef0123456789abcdef01"
GATE_UNIT :: "ravnix-gate-abcdef012345"
PR_VIEW :: "gh pr view " + BUMP + " --json number,state,headRefOid --jq \"\\(.number) \\(.state) \\(.headRefOid)\""
// The branches on GitHub whose names begin with BUMP.
REFS :: "gh api repos/{owner}/{repo}/git/matching-refs/heads/" + BUMP + " --jq .[].ref"

// Merge_World is the fake world with the gate's status in time: each look
// at a commit's status takes the next answer of its list, and the last one
// stays.
Merge_World :: struct {
	w:        ^Fake_World,
	statuses: map[string][dynamic]string,
	// status_fails makes every look at a status exit 1.
	status_fails: bool,
	// A gate run by hand holds this lock; it lets go at the look at a status
	// with this number, 0 for never.
	lock:         ^os.File,
	unlock_at:    int,
	looks:        int,
}

merge_world_run :: proc(data: rawptr, cmd: ru.Cmd) -> ru.Run_Result {
	m := (^Merge_World)(data)
	res := world_run(m.w, cmd)
	if len(cmd.argv) >= 3 && cmd.argv[0] == "gh" && cmd.argv[1] == "api" && strings.has_suffix(cmd.argv[2], "/status") {
		m.looks += 1
		if m.lock != nil && m.looks == m.unlock_at {
			gate_unlock(m.lock)
			m.lock = nil
		}
		if m.status_fails {
			return answer(m.w, 1, "", "HTTP 502: Bad Gateway\n")
		}
		path := cmd.argv[2]
		sha := path[strings.index(path, "/commits/") + len("/commits/"):len(path) - len("/status")]
		list, ok := &m.statuses[sha]
		if !ok || len(list) == 0 {
			return answer(m.w, 0, "", "")
		}
		state := list[0]
		if len(list) > 1 {
			ordered_remove(list, 0)
		}
		return answer(m.w, 0, strings.concatenate({state, "\n"}, m.w.a) if state != "" else "", "")
	}
	return res
}

merge_world_now :: proc(data: rawptr) -> time.Time {return world_now((^Merge_World)(data).w)}
merge_world_sleep :: proc(data: rawptr, d: time.Duration) {world_sleep((^Merge_World)(data).w, d)}
merge_world_read_line :: proc(data: rawptr) -> (string, bool) {return world_read_line((^Merge_World)(data).w)}
merge_world_write :: proc(data: rawptr, s: string) {world_write((^Merge_World)(data).w, s)}
merge_world_columns :: proc(data: rawptr) -> int {return world_columns((^Merge_World)(data).w)}

// gate_statuses sets what the gate's status of sha is at each look.
gate_statuses :: proc(m: ^Merge_World, sha: string, states: ..string) {
	list := make([dynamic]string, m.w.a)
	append(&list, ..states)
	m.statuses[sha] = list
}

// merge_env is a run on the bump branch whose tip is NEW_SHA, not pushed
// yet, with no pull request, the remote over HTTPS (no key lines) and a
// gate of 90 minutes.
merge_env :: proc(t: ^testing.T) -> (^Env, ^Merge_World) {
	e := env_make(t)
	m := new(Merge_World, e.a)
	m.w = e.w
	m.statuses = make(map[string][dynamic]string, e.a)
	e.r.hooks = {data = m, run = merge_world_run, now = merge_world_now, sleep = merge_world_sleep, read_line = merge_world_read_line, write = merge_world_write, is_terminal = world_terminal, columns = merge_world_columns}
	e.r.state.step = .Merge
	e.r.cfg.gate_timeout_minutes = 90
	answer_at(e.w, RAVNIX, "git rev-parse refs/heads/" + BUMP, 0, NEW_SHA + "\n")
	answer_at(e.w, RAVNIX, "git remote get-url origin", 0, "https://github.com/o/ravnix.git\n")
	answer_at(e.w, RAVNIX, PR_VIEW, 1, "", "no pull requests found\n")
	answer_at(e.w, RAVNIX, "gh pr create --base main --head " + BUMP + " --fill-first", 0, "https://github.com/o/ravnix/pull/12\n")
	answer_at(e.w, RAVNIX, REFS, 0, "refs/heads/" + BUMP + "\n")
	return e, m
}

// count_with says how many calls hold the text anywhere.
count_with :: proc(w: ^Fake_World, text: string) -> int {
	n := 0
	for c in w.calls {
		if strings.contains(c, text) {
			n += 1
		}
	}
	return n
}

status_call :: proc(sha: string) -> string {
	return strings.concatenate({"gh api repos/{owner}/{repo}/commits/", sha, "/status"})
}

minutes_since :: proc(w: ^Fake_World, start: time.Time) -> f64 {
	return time.duration_minutes(time.diff(start, w.clock))
}

@(test)
push_then_pr_then_merge :: proc(t: ^testing.T) {
	e, m := merge_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	answer_at(e.w, RAVNIX, "git remote get-url origin", 0, "git@github.com:o/ravnix.git\n")
	e.w.answers["ssh"] = answer(e.w, 255, "", "Control socket connect: No such file or directory\n")
	append(&e.w.lines, "", "")
	gate_statuses(m, NEW_SHA, "pending", "success")
	testing.expect(t, ru.merge(&e.r))
	out := output(e.w)
	testing.expect(t, strings.contains(out, "Next: push of the bump branch on github.com. Press Enter, then touch the key when it blinks: "))
	testing.expect(t, strings.contains(out, "Next: fetch of the merged main on github.com. Press Enter, then touch the key when it blinks: "))
	push := index_of(e.w, RAVNIX, "git push -u origin " + BUMP)
	view := index_of(e.w, RAVNIX, "gh pr view " + BUMP)
	create := index_of(e.w, RAVNIX, "gh pr create")
	status := index_of(e.w, RAVNIX, status_call(NEW_SHA))
	merge := index_of(e.w, RAVNIX, "gh pr merge 12 --merge --match-head-commit " + NEW_SHA)
	checkout := index_of(e.w, RAVNIX, "git checkout main")
	fetch := index_of(e.w, RAVNIX, "git fetch origin")
	ff := index_of(e.w, RAVNIX, "git merge --ff-only origin/main")
	local := index_of(e.w, RAVNIX, "git branch -d " + BUMP)
	remote := index_of(e.w, RAVNIX, "gh api -X DELETE repos/{owner}/{repo}/git/refs/heads/" + BUMP)
	testing.expect(t, push >= 0 && push < view && view < create && create < status && status < merge)
	testing.expect(t, merge < checkout && checkout < fetch && fetch < ff && ff < local && local < remote)
	testing.expect_value(t, count(e.w, "gh pr merge"), 1)
	expect_asks(t, e.w, "git push -u origin", true)
	expect_asks(t, e.w, "git fetch origin", true)
	expect_asks(t, e.w, "gh pr create", false)
	testing.expect_value(t, count_with(e.w, "gate-run.sh"), 0)
	testing.expect_value(t, e.r.state.step, ru.Step.Pin)
	testing.expect_value(t, e.r.state.branch, "")
	testing.expect_value(t, e.r.state.pr, 0)
}

@(test)
reuses_open_pr :: proc(t: ^testing.T) {
	e, m := merge_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	// A resume: the tip is pushed already and its pull request is open.
	e.r.state.pushed_sha = NEW_SHA
	e.r.state.pushed_at = time.to_unix_seconds(e.w.clock)
	e.r.state.pr = 7
	answer_at(e.w, RAVNIX, PR_VIEW, 0, "7 OPEN " + NEW_SHA + "\n")
	gate_statuses(m, NEW_SHA, "success")
	testing.expect(t, ru.merge(&e.r))
	testing.expect_value(t, count(e.w, "git push"), 0)
	testing.expect_value(t, count(e.w, "gh pr create"), 0)
	testing.expect_value(t, count(e.w, "gh pr merge 7 --merge --match-head-commit " + NEW_SHA), 1)
}

@(test)
waits_on_last_pushed_sha :: proc(t: ^testing.T) {
	e, m := merge_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	// The last run pushed OLD_SHA, whose gate passed; a fix moved the tip.
	e.r.state.pushed_sha = OLD_SHA
	e.r.state.pushed_at = time.to_unix_seconds(e.w.clock) - 3600
	gate_statuses(m, OLD_SHA, "success")
	gate_statuses(m, NEW_SHA, "pending", "pending", "success")
	start := e.w.clock
	testing.expect(t, ru.merge(&e.r))
	testing.expect_value(t, count(e.w, "git push -u origin " + BUMP), 1)
	testing.expect_value(t, count(e.w, status_call(OLD_SHA)), 0)
	testing.expect_value(t, count(e.w, status_call(NEW_SHA)), 3)
	testing.expect_value(t, minutes_since(e.w, start), 2)
	testing.expect_value(t, count(e.w, "gh pr merge 12 --merge --match-head-commit " + NEW_SHA), 1)
	saved, _, _ := ru.load_state(e.dir)
	testing.expect_value(t, saved.step, ru.Step.Pin)
}

@(test)
gate_started_by_hand_after_grace :: proc(t: ^testing.T) {
	e, m := merge_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	os.set_env("RAVNIX_CHECK_JOBS", "3")
	defer os.unset_env("RAVNIX_CHECK_JOBS")
	states := make([dynamic]string)
	for _ in 0 ..< 20 {
		append(&states, "")
	}
	append(&states, "pending", "success")
	gate_statuses(m, NEW_SHA, ..states[:])
	testing.expect(t, ru.merge(&e.r))
	testing.expect_value(t, count_with(e.w, "scripts/gate-run.sh " + NEW_SHA), 1)
	by_hand := -1
	for c, i in e.w.calls {
		if strings.contains(c, "scripts/gate-run.sh") {
			by_hand = i
			testing.expect(t, strings.has_prefix(c, "systemd-run --user "))
			testing.expect(t, strings.contains(c, "--unit " + GATE_UNIT))
			testing.expect(t, strings.contains(c, "--setenv=RAVNIX_CHECK_JOBS"))
			testing.expect(t, strings.contains(c, "/src/ravnix/scripts/gate-run.sh " + NEW_SHA))
		}
	}
	// Looks at minutes 0 to 10: the start comes at the eleventh.
	looks := 0
	for c, i in e.w.calls {
		if i < by_hand && strings.has_prefix(c, status_call(NEW_SHA)) {
			looks += 1
		}
	}
	testing.expect_value(t, looks, 11)
	testing.expect_value(t, count(e.w, "gh pr merge"), 1)
}

@(test)
gate_failure_is_a_stop_with_journal_tail :: proc(t: ^testing.T) {
	e, m := merge_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	gate_statuses(m, NEW_SHA, "pending", "failure")
	e.w.answers["journalctl"] = answer(e.w, 0, lines_of(1, 50), "")
	append(&e.w.lines, "")
	testing.expect(t, !ru.merge(&e.r))
	out := output(e.w)
	testing.expect(t, strings.contains(out, "line 21\n"))
	testing.expect(t, strings.contains(out, "line 50\n"))
	testing.expect(t, !strings.contains(out, "line 20\n"))
	testing.expect(t, strings.contains(out, GATE_UNIT))
	testing.expect(t, strings.contains(out, "ravnix-update, started again, offers to repeat it"), out)
	testing.expect(t, !strings.contains(out, "gate-run.sh"), out)
	testing.expect_value(t, count(e.w, "journalctl --user -u " + GATE_UNIT), 1)
	testing.expect_value(t, count(e.w, "gh pr merge"), 0)
	testing.expect_value(t, count(e.w, "claude"), 1)
	for c in e.w.calls {
		if strings.has_prefix(c, "claude ") {
			testing.expect(t, strings.contains(c, GATE_UNIT))
		}
	}
	saved, _, _ := ru.load_state(e.dir)
	testing.expect_value(t, saved.step, ru.Step.Merge)
	testing.expect_value(t, saved.pushed_sha, NEW_SHA)
	testing.expect_value(t, saved.pr, 12)
}

@(test)
gate_timeout_is_a_stop :: proc(t: ^testing.T) {
	e, m := merge_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	gate_statuses(m, NEW_SHA, "pending")
	append(&e.w.lines, "n")
	start := e.w.clock
	testing.expect(t, !ru.merge(&e.r))
	waited := minutes_since(e.w, start)
	testing.expect(t, waited >= 90 && waited < 91)
	testing.expect(t, strings.contains(output(e.w), "90 minutes"))
	testing.expect(t, strings.contains(output(e.w), "ravnix-update, started again, waits for it again"), output(e.w))
	testing.expect(t, !strings.contains(output(e.w), "gate-run.sh"), output(e.w))
	testing.expect_value(t, count(e.w, "gh pr merge"), 0)
	saved, _, _ := ru.load_state(e.dir)
	testing.expect_value(t, saved.step, ru.Step.Merge)
}

@(test)
status_query_failing_is_a_timeout :: proc(t: ^testing.T) {
	e, m := merge_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	// The status cannot be read at all: that is no sign that no gate runs.
	m.status_fails = true
	append(&e.w.lines, "n")
	start := e.w.clock
	testing.expect(t, !ru.merge(&e.r))
	waited := minutes_since(e.w, start)
	testing.expect(t, waited >= 90 && waited < 91)
	testing.expect(t, count(e.w, status_call(NEW_SHA)) > 11)
	testing.expect_value(t, count_with(e.w, "scripts/gate-run.sh"), 0)
	testing.expect_value(t, count(e.w, "systemd-run"), 0)
	testing.expect(t, strings.contains(output(e.w), "90 minutes"))
	testing.expect(t, strings.contains(output(e.w), "the status cannot be read"))
	testing.expect(t, !strings.contains(output(e.w), "no status yet"))
	testing.expect_value(t, count(e.w, "gh pr merge"), 0)
	saved, _, _ := ru.load_state(e.dir)
	testing.expect_value(t, saved.step, ru.Step.Merge)
}

// expect_main_brought_up checks a run that only brought main up to a merge
// GitHub took already: nothing pushed, opened, waited on or merged.
expect_main_brought_up :: proc(t: ^testing.T, e: ^Env) {
	testing.expect_value(t, count(e.w, "git push"), 0)
	testing.expect_value(t, count(e.w, "gh pr create"), 0)
	testing.expect_value(t, count(e.w, status_call(NEW_SHA)), 0)
	testing.expect_value(t, count(e.w, "gh pr merge"), 0)
	testing.expect_value(t, count(e.w, "git checkout main"), 1)
	testing.expect_value(t, count(e.w, "git fetch origin"), 1)
	testing.expect_value(t, count(e.w, "git merge --ff-only origin/main"), 1)
	testing.expect_value(t, count(e.w, "git branch -d " + BUMP), 1)
	testing.expect_value(t, count(e.w, "gh api -X DELETE repos/{owner}/{repo}/git/refs/heads/" + BUMP), 1)
	testing.expect_value(t, e.r.state.step, ru.Step.Pin)
	testing.expect_value(t, e.r.state.merged, false)
	saved, _, _ := ru.load_state(e.dir)
	testing.expect_value(t, saved.step, ru.Step.Pin)
	testing.expect_value(t, saved.merged, false)
	testing.expect_value(t, saved.branch, "")
}

@(test)
resume_after_merge_brings_main_up :: proc(t: ^testing.T) {
	e, m := merge_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	gate_statuses(m, NEW_SHA, "success")
	answer_at(e.w, RAVNIX, "git fetch origin", 1, "", "Connection reset by peer\n")
	append(&e.w.lines, "n")
	testing.expect(t, !ru.merge(&e.r))
	testing.expect_value(t, count(e.w, "gh pr merge 12 --merge --match-head-commit " + NEW_SHA), 1)
	saved, found, _ := ru.load_state(e.dir)
	testing.expect(t, found)
	testing.expect_value(t, saved.step, ru.Step.Merge)
	testing.expect_value(t, saved.merged, true)
	testing.expect_value(t, saved.pushed_sha, NEW_SHA)

	// The rerun, from the saved state: GitHub has the merge, so it only
	// brings main up.
	answer_at(e.w, RAVNIX, "git fetch origin", 0, "")
	answer_at(e.w, RAVNIX, PR_VIEW, 0, "12 MERGED " + NEW_SHA + "\n")
	clear(&e.w.calls)
	clear(&e.w.dirs)
	e.r.state = saved
	testing.expect(t, ru.merge(&e.r))
	testing.expect_value(t, count(e.w, "gh pr view"), 0)
	expect_main_brought_up(t, e)
}

@(test)
merged_pr_of_the_pushed_tip_is_merged :: proc(t: ^testing.T) {
	e, _ := merge_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	// The last run merged but stopped before it could save that.
	e.r.state.pushed_sha = NEW_SHA
	e.r.state.pushed_at = time.to_unix_seconds(e.w.clock)
	e.r.state.pr = 12
	answer_at(e.w, RAVNIX, PR_VIEW, 0, "12 MERGED " + NEW_SHA + "\n")
	testing.expect(t, ru.merge(&e.r))
	expect_main_brought_up(t, e)
}

@(test)
merged_pr_of_an_older_tip_is_not_this_merge :: proc(t: ^testing.T) {
	e, m := merge_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	// An earlier bump on the same branch name was merged; this tip is new.
	answer_at(e.w, RAVNIX, PR_VIEW, 0, "9 MERGED " + OLD_SHA + "\n")
	gate_statuses(m, NEW_SHA, "success")
	testing.expect(t, ru.merge(&e.r))
	testing.expect_value(t, count(e.w, "gh pr create"), 1)
	testing.expect_value(t, count(e.w, "gh pr merge 12 --merge --match-head-commit " + NEW_SHA), 1)
}

RUN_AGAIN :: "The gate was red on abcdef012345 and nothing has changed since. Run it again? [Y/n] "
IS_ACTIVE :: "systemctl --user is-active " + GATE_UNIT

// pushed_env is a resume whose tip was pushed an hour ago, with pull request
// 7 open.
pushed_env :: proc(t: ^testing.T) -> (^Env, ^Merge_World) {
	e, m := merge_env(t)
	e.r.state.pushed_sha = NEW_SHA
	e.r.state.pushed_at = time.to_unix_seconds(e.w.clock) - 3600
	e.r.state.pr = 7
	answer_at(e.w, RAVNIX, PR_VIEW, 0, "7 OPEN " + NEW_SHA + "\n")
	return e, m
}

@(test)
a_red_gate_runs_again_on_an_unchanged_tip :: proc(t: ^testing.T) {
	base := context.allocator
	for verdict in ([]string{"failure", "error"}) {
		context.allocator = base
		e, m := pushed_env(t)
		context.allocator = e.a
		gate_statuses(m, NEW_SHA, verdict, "pending", "success")
		append(&e.w.lines, "")
		// The minutes of the new gate count from its start, not from the question.
		e.w.thinks = 3 * time.Hour
		testing.expect(t, ru.merge(&e.r), output(e.w))
		testing.expect_value(t, strings.count(output(e.w), RUN_AGAIN), 1)
		testing.expect_value(t, count(e.w, "systemd-run --user "), 1)
		testing.expect_value(t, count_with(e.w, "--unit " + GATE_UNIT), 1)
		testing.expect_value(t, count_with(e.w, "/src/ravnix/scripts/gate-run.sh " + NEW_SHA), 1)
		testing.expect_value(t, count(e.w, "git push"), 0)
		testing.expect_value(t, count(e.w, "claude"), 0)
		testing.expect_value(t, count(e.w, "gh pr merge 7 --merge --match-head-commit " + NEW_SHA), 1)
		context.allocator = base
		env_destroy(e)
	}
}

@(test)
the_old_verdict_is_not_taken_for_the_new_one :: proc(t: ^testing.T) {
	Case :: struct {
		statuses: []string,
		merged:   bool,
		minutes:  f64,
	}
	cases := []Case {
		{{"failure", "failure", "failure", "pending", "success"}, true, 4},
		// Another state was seen: the next failure is the new gate's.
		{{"failure", "pending", "failure"}, false, 2},
		{{"failure", "error"}, false, 1},
		// No sign of the new gate: the verdict stands after 10 minutes.
		{{"failure"}, false, 10},
	}
	base := context.allocator
	for c in cases {
		context.allocator = base
		e, m := pushed_env(t)
		context.allocator = e.a
		gate_statuses(m, NEW_SHA, ..c.statuses)
		append(&e.w.lines, "y", "n")
		start := e.w.clock
		testing.expect_value(t, ru.merge(&e.r), c.merged)
		testing.expect_value(t, minutes_since(e.w, start), c.minutes)
		testing.expect_value(t, strings.count(output(e.w), RUN_AGAIN), 1)
		testing.expect_value(t, count(e.w, "systemd-run"), 1)
		testing.expect_value(t, count(e.w, "gh pr merge"), 1 if c.merged else 0)
		context.allocator = base
		env_destroy(e)
	}
}

@(test)
no_keeps_the_red_gate_a_stop :: proc(t: ^testing.T) {
	base := context.allocator
	for end_of_input in ([]bool{false, true}) {
		context.allocator = base
		e, m := pushed_env(t)
		context.allocator = e.a
		gate_statuses(m, NEW_SHA, "failure", "success")
		e.w.answers["journalctl"] = answer(e.w, 0, "check.sh: flake failed\n", "")
		if !end_of_input {
			append(&e.w.lines, "n", "n")
		}
		testing.expect(t, !ru.merge(&e.r))
		out := output(e.w)
		testing.expect_value(t, strings.count(out, RUN_AGAIN), 1)
		testing.expect(t, strings.contains(out, "stopped at Merge: the gate failed on abcdef012345"), out)
		testing.expect(t, strings.contains(out, "check.sh: flake failed\n"), out)
		testing.expect_value(t, count(e.w, "systemd-run"), 0)
		testing.expect_value(t, count(e.w, "gh pr merge"), 0)
		saved, _, _ := ru.load_state(e.dir)
		testing.expect_value(t, saved.step, ru.Step.Merge)
		testing.expect_value(t, saved.pushed_sha, NEW_SHA)
		context.allocator = base
		env_destroy(e)
	}
}

// Nothing to wait for when the new gate does not start.
@(test)
a_red_gate_that_cannot_start_is_a_stop :: proc(t: ^testing.T) {
	e, m := pushed_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	gate_statuses(m, NEW_SHA, "failure")
	e.w.answers["systemd-run"] = answer(e.w, 1, "", "Failed to connect to bus\n")
	append(&e.w.lines, "y", "n")
	start := e.w.clock
	testing.expect(t, !ru.merge(&e.r))
	testing.expect_value(t, minutes_since(e.w, start), 0)
	testing.expect(t, strings.contains(output(e.w), "the gate did not start"))
	testing.expect(t, strings.contains(output(e.w), "stopped at Merge: the gate failed"))
}

@(test)
a_moved_tip_asks_nothing :: proc(t: ^testing.T) {
	e, m := pushed_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	e.r.state.pushed_sha = OLD_SHA
	gate_statuses(m, OLD_SHA, "failure")
	gate_statuses(m, NEW_SHA, "failure")
	append(&e.w.lines, "n")
	testing.expect(t, !ru.merge(&e.r))
	testing.expect_value(t, count(e.w, "git push -u origin " + BUMP), 1)
	testing.expect(t, !strings.contains(output(e.w), "Run it again?"))
	testing.expect(t, strings.contains(output(e.w), "stopped at Merge: the gate failed"))
	testing.expect_value(t, count(e.w, "systemd-run"), 0)
}

// gate_lock opens the lock of the gates in cache, as gate-run.sh does, and
// takes it without waiting; nil when somebody holds it.
gate_lock :: proc(t: ^testing.T, cache: string) -> ^os.File {
	dir := join(cache, "/ravnix/gate")
	_ = os.make_directory_all(dir)
	f, err := os.open(join(dir, "/lock"), {.Write, .Create, .Append})
	if err != nil {
		testing.fail_now(t, "cannot open the gate's lock")
	}
	if linux.flock(linux.Fd(os.fd(f)), {.EX, .NB}) != .NONE {
		_ = os.close(f)
		return nil
	}
	return f
}

// gate_unlock lets go by name: a program that another test starts at this moment
// may hold a copy of the file, and with it the lock.
gate_unlock :: proc(lock: ^os.File) {
	_ = linux.flock(linux.Fd(os.fd(lock)), {.UN})
	_ = os.close(lock)
}

// A gate in a terminal has no unit, but it holds the lock, or waits for the
// one that does.
@(test)
a_gate_run_by_hand_is_waited_for :: proc(t: ^testing.T) {
	Case :: struct {
		statuses:  []string,
		unlock_at: int,
		merged:    bool,
		starts:    int,
		minutes:   f64,
	}
	cases := []Case {
		{{"pending", "pending", "pending", "success"}, 0, true, 0, 3},
		{{"pending", "pending", "failure"}, 0, false, 0, 2},
		// It let go and posted nothing: dead after all, seen by two looks.
		{{"pending", "pending", "pending", "pending", "success"}, 3, true, 1, 3},
	}
	base := context.allocator
	for c in cases {
		context.allocator = base
		e, m := pushed_env(t)
		context.allocator = e.a
		begin_cache(e.dir)
		m.lock = gate_lock(t, e.dir)
		testing.expect(t, m.lock != nil)
		m.unlock_at = c.unlock_at
		gate_statuses(m, NEW_SHA, ..c.statuses)
		answer_at(e.w, "", IS_ACTIVE, 3, "inactive\n")
		append(&e.w.lines, "n")
		start := e.w.clock
		testing.expect_value(t, ru.merge(&e.r), c.merged)
		testing.expect_value(t, minutes_since(e.w, start), c.minutes)
		testing.expect_value(t, count(e.w, "systemd-run"), c.starts)
		testing.expect(t, !strings.contains(output(e.w), RUN_AGAIN), output(e.w))
		testing.expect_value(t, count(e.w, "gh pr merge"), 1 if c.merged else 0)
		if m.lock != nil {
			gate_unlock(m.lock)
		}
		// The look at the lock did not keep it.
		again := gate_lock(t, e.dir)
		testing.expect(t, again != nil)
		if again != nil {
			gate_unlock(again)
		}
		end_cache()
		context.allocator = base
		env_destroy(e)
	}
}

// The first status of the gate at work did not reach GitHub, so the verdict
// there is the one before it.
@(test)
a_red_verdict_beside_a_running_gate_is_waited_out :: proc(t: ^testing.T) {
	Case :: struct {
		// What systemd says at each look at the unit; the last one stays.
		units:   []string,
		// How many looks see the old verdict, and what comes then.
		old:     int,
		then:    []string,
		merged:  bool,
		asked:   int,
		minutes: f64,
	}
	cases := []Case {
		{{"active"}, 16, {"pending", "success"}, true, 0, 17},
		{{"activating"}, 16, {"success"}, true, 0, 16},
		{{"active"}, 3, {"pending", "failure"}, false, 0, 4},
		// It ended as red as the one before, after 12 minutes.
		{{"active", "active", "active", "inactive"}, 1, {"failure"}, false, 0, 12},
		// It ended well between the look at the status and the one at the unit.
		{{"active", "active", "active", "inactive"}, 13, {"success"}, true, 0, 12},
		// The gate that a yes started, 15 minutes without a status.
		{{"inactive", "active"}, 15, {"pending", "success"}, true, 1, 16},
	}
	base := context.allocator
	for c in cases {
		context.allocator = base
		e, m := pushed_env(t)
		context.allocator = e.a
		states := make([dynamic]string)
		for _ in 0 ..< c.old {
			append(&states, "failure")
		}
		append(&states, ..c.then)
		gate_statuses(m, NEW_SHA, ..states[:])
		units := make([dynamic]ru.Run_Result)
		for unit in c.units {
			append(&units, answer(e.w, 0 if unit == "active" else 3, join(unit, "\n"), ""))
		}
		answer_seq(e.w, "", IS_ACTIVE, ..units[:])
		if c.asked > 0 {
			append(&e.w.lines, "y")
		}
		append(&e.w.lines, "n")
		start := e.w.clock
		testing.expect_value(t, ru.merge(&e.r), c.merged)
		testing.expect_value(t, minutes_since(e.w, start), c.minutes)
		testing.expect_value(t, strings.count(output(e.w), RUN_AGAIN), c.asked)
		testing.expect_value(t, count(e.w, "systemd-run"), c.asked)
		testing.expect_value(t, count(e.w, "gh pr merge"), 1 if c.merged else 0)
		context.allocator = base
		env_destroy(e)
	}
}

@(test)
a_dead_gate_is_started_again :: proc(t: ^testing.T) {
	// No gate holds the lock.
	begin_cache(NO_CACHE)
	defer end_cache()
	Case :: struct {
		pushed:   bool,
		unit:     string,
		statuses: []string,
		starts:   int,
	}
	cases := []Case {
		{true, "inactive", {"pending", "pending", "pending", "pending", "success"}, 1},
		{true, "failed", {"pending", "pending", "success"}, 1},
		{true, "active", {"pending", "pending", "success"}, 0},
		{true, "activating", {"pending", "pending", "success"}, 0},
		// No answer from systemd says nothing.
		{true, "", {"pending", "pending", "success"}, 0},
		// The gate ended well between the two looks.
		{true, "inactive", {"pending", "success"}, 0},
		{false, "inactive", {"pending", "pending", "success"}, 0},
	}
	base := context.allocator
	for c in cases {
		context.allocator = base
		e, m := pushed_env(t)
		context.allocator = e.a
		if !c.pushed {
			e.r.state.pushed_sha = OLD_SHA
		}
		gate_statuses(m, NEW_SHA, ..c.statuses)
		answer_at(e.w, "", IS_ACTIVE, 0 if c.unit == "active" else 3, join(c.unit, "\n"))
		testing.expect(t, ru.merge(&e.r), output(e.w))
		testing.expect_value(t, count(e.w, "systemd-run"), c.starts)
		testing.expect_value(t, count_with(e.w, "/src/ravnix/scripts/gate-run.sh " + NEW_SHA), c.starts)
		testing.expect(t, !strings.contains(output(e.w), "[Y/n]"), output(e.w))
		testing.expect_value(t, count(e.w, "gh pr merge"), 1)
		context.allocator = base
		env_destroy(e)
	}
}

// The pull request was closed: a new one needs the branch on GitHub.
@(test)
a_closed_pull_request_looks_for_the_branch :: proc(t: ^testing.T) {
	Case :: struct {
		code:   int,
		refs:   string,
		pushes: int,
	}
	cases := []Case {
		{0, "", 1},
		// Another branch whose name only begins the same.
		{0, "refs/heads/" + BUMP + "-2\n", 1},
		{0, "refs/heads/" + BUMP + "\nrefs/heads/" + BUMP + "-2\n", 0},
		// No answer says nothing.
		{1, "", 0},
	}
	base := context.allocator
	for c in cases {
		context.allocator = base
		e, m := pushed_env(t)
		context.allocator = e.a
		answer_at(e.w, RAVNIX, PR_VIEW, 0, "7 CLOSED " + NEW_SHA + "\n")
		answer_at(e.w, RAVNIX, REFS, c.code, c.refs)
		gate_statuses(m, NEW_SHA, "success")
		testing.expect(t, ru.merge(&e.r), output(e.w))
		testing.expect_value(t, count(e.w, "git push -u origin " + BUMP), c.pushes)
		testing.expect_value(t, count(e.w, "gh pr create"), 1)
		testing.expect(t, index_of(e.w, RAVNIX, "git push") < index_of(e.w, RAVNIX, "gh pr create"))
		testing.expect_value(t, count(e.w, "gh pr merge 12 --merge --match-head-commit " + NEW_SHA), 1)
		context.allocator = base
		env_destroy(e)
	}
}

// The second push has started a gate, so nothing is asked and none is started
// here. A verdict that stays red is a stop in the end.
@(test)
a_second_push_ignores_the_old_verdict :: proc(t: ^testing.T) {
	base := context.allocator
	for stays in ([]bool{false, true}) {
		context.allocator = base
		e, m := pushed_env(t)
		context.allocator = e.a
		answer_at(e.w, RAVNIX, PR_VIEW, 0, "7 CLOSED " + NEW_SHA + "\n")
		answer_at(e.w, RAVNIX, REFS, 0, "")
		if stays {
			gate_statuses(m, NEW_SHA, "failure")
		} else {
			gate_statuses(m, NEW_SHA, "failure", "failure", "pending", "success")
		}
		start := e.w.clock
		testing.expect_value(t, ru.merge(&e.r), !stays)
		testing.expect_value(t, minutes_since(e.w, start), 10 if stays else 3)
		testing.expect_value(t, count(e.w, "git push"), 1)
		testing.expect_value(t, count(e.w, "systemd-run"), 0)
		testing.expect(t, !strings.contains(output(e.w), RUN_AGAIN), output(e.w))
		testing.expect_value(t, count(e.w, "gh pr merge"), 0 if stays else 1)
		context.allocator = base
		env_destroy(e)
	}
}
