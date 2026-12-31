// A bump branch that is not where the last run left it: merged elsewhere,
// closed, gone, not checked out, or behind main. On real repositories
// (git_world.odin).
package ravnix_update_tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import ru ".."

HOUR :: 60 * 60

mid_lock :: proc() -> string {
	return lock_json("9999999333333333333333333333333333333399", "ddddddd1111111111111111111111111111111dd", "ccccccc", "eeeeeee", DAY_OLD, DAY_OLD)
}

mains_lock :: proc() -> string {
	return lock_json("8888888444444444444444444444444444444488", "ddddddd1111111111111111111111111111111dd", "ccccccc", "eeeeeee", DAY_OLD, DAY_OLD)
}

now_of :: proc(w: ^Fake_World) -> i64 {
	return time.to_unix_seconds(w.clock)
}

// waiting_env is a bump that waits: BUMP holds a lock and a fix, is pushed
// with pull request 12 open, and the state stands at Merge. The bump is age
// seconds old, and the checkout is back on main.
waiting_env :: proc(t: ^testing.T, age: i64) -> ^Env {
	e := git_env(t)
	context.allocator = e.a
	g := e.w.git
	g.pr = "OPEN"
	must_git(e.w, g.ravnix, "checkout", "-q", "-b", BUMP)
	commit_file(e.w, g.ravnix, "flake.lock", mid_lock(), "build(flake): bump")
	commit_file(e.w, g.ravnix, "fix.nix", "{ fixed = true; }\n", "fix: what broke")
	must_git(e.w, g.ravnix, "push", "-q", "-u", "origin", BUMP)
	tip := must_git(e.w, g.ravnix, "rev-parse", "HEAD")
	must_git(e.w, g.ravnix, "checkout", "-q", "main")
	save_of(t, e, {step = .Merge, branch = BUMP, pr = 12, pushed_sha = tip, pushed_at = now_of(e.w) - age, bumped_at = now_of(e.w) - age})
	return e
}

// merge_elsewhere merges BUMP, with one more commit, into the remote's main
// and drops it there.
merge_elsewhere :: proc(w: ^Fake_World) {
	other := join(w.git.root, "/other-ravnix")
	must_git(w, other, "fetch", "-q", "origin")
	must_git(w, other, "checkout", "-q", BUMP)
	commit_file(w, other, "more.nix", "{ }\n", "fix: one more")
	must_git(w, other, "checkout", "-q", "main")
	must_git(w, other, "merge", "-q", "--no-ff", "-m", "Merge pull request 12", BUMP)
	must_git(w, other, "push", "-q", "origin", "main")
	must_git(w, other, "push", "-q", "origin", "--delete", BUMP)
	w.git.pr = "MERGED"
}

drop_local :: proc(w: ^Fake_World) {
	must_git(w, w.git.ravnix, "branch", "-q", "-D", BUMP)
}

head_of :: proc(w: ^Fake_World) -> string {
	return must_git(w, w.git.ravnix, "symbolic-ref", "--short", "HEAD")
}

expect_nothing_by_hand :: proc(t: ^testing.T, e: ^Env, loc := #caller_location) {
	testing.expect(t, !strings.contains(output(e.w), "by hand"), output(e.w), loc = loc)
}

@(test)
a_branch_merged_elsewhere_goes_on_to_the_pin :: proc(t: ^testing.T) {
	base := context.allocator
	for gone in ([]bool{true, false}) {
		context.allocator = base
		e := waiting_env(t, 48 * HOUR)
		context.allocator = e.a
		g := e.w.git
		merge_elsewhere(e.w)
		if gone {
			drop_local(e.w)
		}
		expect_done(t, e)
		testing.expect_value(t, count(e.w, "gh pr view 12 "), 1)
		testing.expect_value(t, count(e.w, "gh pr create") + count(e.w, "gh pr merge"), 0)
		testing.expect_value(t, count(e.w, "nix flake update nixpkgs"), 0)
		testing.expect_value(t, must_git(e.w, g.ravnix, "rev-parse", "main"), remote_git(e.w, "ravnix", "rev-parse", "main"))
		testing.expect_value(t, must_git(e.w, g.ravnix, "branch", "--format=%(refname:short)"), "main")
		testing.expect_value(t, pins(e.w), "1")
		expect_nothing_by_hand(t, e)
		context.allocator = base
		env_destroy(e)
	}
}

// Without a number the pull request is asked for by the branch's name.
@(test)
a_merge_is_found_by_the_branchs_name :: proc(t: ^testing.T) {
	e := waiting_env(t, HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	merge_elsewhere(e.w)
	drop_local(e.w)
	save_of(t, e, {step = .Build, branch = BUMP, bumped_at = now_of(e.w)})
	expect_done(t, e)
	testing.expect_value(t, count(e.w, "gh pr view " + BUMP + " "), 1)
	testing.expect_value(t, count(e.w, HOST_BUILD), 0)
	testing.expect_value(t, pins(e.w), "1")
}

@(test)
a_merged_branch_with_more_commits_is_a_stop :: proc(t: ^testing.T) {
	e := waiting_env(t, HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	merge_elsewhere(e.w)
	must_git(e.w, g.ravnix, "checkout", "-q", BUMP)
	commit_file(e.w, g.ravnix, "late.nix", "{ }\n", "fix: nobody merged this")
	must_git(e.w, g.ravnix, "checkout", "-q", "main")
	expect_stop(t, e, "stopped at Preflight", BUMP, "pull request 12", "--fresh")
	st, _, _ := ru.load_state(e.dir)
	testing.expect_value(t, st.merged, false)
	testing.expect_value(t, must_git(e.w, g.ravnix, "show", BUMP + ":late.nix"), "{ }")
}

@(test)
a_closed_pull_request_is_no_merge :: proc(t: ^testing.T) {
	e := waiting_env(t, HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	g.pr = "CLOSED"
	tip := must_git(e.w, g.ravnix, "rev-parse", BUMP)
	drop_local(e.w)
	expect_stop(t, e, "stopped at Preflight", BUMP, "pull request 12", "--fresh")
	st, _, _ := ru.load_state(e.dir)
	testing.expect_value(t, st.merged, false)
	testing.expect_value(t, st.step, ru.Step.Merge)
	testing.expect_value(t, st.branch, BUMP)
	testing.expect_value(t, count(e.w, "nix"), 0)
	// With the branch there it goes on, in a new pull request.
	must_git(e.w, g.ravnix, "branch", BUMP, tip)
	expect_done(t, e)
	testing.expect_value(t, count(e.w, "gh pr create"), 1)
	testing.expect_value(t, count(e.w, "gh pr merge"), 1)
}

@(test)
no_answer_from_github_is_a_stop :: proc(t: ^testing.T) {
	e := waiting_env(t, HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.git.fails, Fail{prefix = "gh pr view"})
	expect_stop(t, e, "stopped at Preflight", BUMP, "pull request 12", "--fresh")
	testing.expect_value(t, head_of(e.w), "main")
	testing.expect_value(t, count(e.w, "git fetch"), 0)
	st, _, _ := ru.load_state(e.dir)
	testing.expect_value(t, st.merged, false)
	testing.expect_value(t, st.step, ru.Step.Merge)
}

// A branch that was never pushed has no pull request: that is an answer.
@(test)
a_branch_without_a_pull_request_is_checked_out :: proc(t: ^testing.T) {
	e := waiting_env(t, HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	e.w.git.pr = ""
	save_of(t, e, {step = .Build, branch = BUMP, bumped_at = now_of(e.w)})
	expect_done(t, e)
	testing.expect_value(t, count(e.w, "git checkout " + BUMP), 1)
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:fix.nix"), "{ fixed = true; }")
}

// Another branch, or an edit on main, may be somebody's work.
@(test)
a_checkout_in_use_is_left_alone :: proc(t: ^testing.T) {
	base := context.allocator
	for dirty in ([]bool{true, false}) {
		context.allocator = base
		e := waiting_env(t, HOUR)
		context.allocator = e.a
		g := e.w.git
		on := "main"
		if dirty {
			put(e.w, join(g.ravnix, "/flake.nix"), "{ mine = true; }\n")
		} else {
			on = "feat/other"
			must_git(e.w, g.ravnix, "checkout", "-q", "-b", on)
		}
		expect_stop(t, e, "stopped at Preflight", BUMP, "pull request 12", "--fresh")
		testing.expect_value(t, head_of(e.w), on)
		testing.expect_value(t, changes(e.w, g.ravnix), "M flake.nix" if dirty else "")
		context.allocator = base
		env_destroy(e)
	}
}

@(test)
an_old_branch_takes_main_and_bumps_again :: proc(t: ^testing.T) {
	e := waiting_env(t, 4 * 24 * HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	others_push(e.w, "ravnix", "flake.nix", "{ moved = true; }\n")
	// Bump and Baselines compare with the local main.
	look :: proc(w: ^Fake_World) {
		testing.expect_value(w.git.t, must_git(w, w.git.ravnix, "rev-parse", "main"), remote_git(w, "ravnix", "rev-parse", "main"))
		testing.expect_value(w.git.t, read(w, join(w.git.ravnix, "/flake.nix")), "{ moved = true; }\n")
	}
	append(&g.during, During{prefix = "nix flake update nixpkgs", act = look})
	expect_done(t, e)
	testing.expect(t, g.during[0].done)
	may_ask, found := asks_of(e.w, "git merge --no-edit origin/main")
	testing.expect(t, found && may_ask)
	testing.expect_value(t, count(e.w, "git commit -m build(flake): bump"), 1)
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.lock"), new_lock())
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.nix"), "{ moved = true; }")
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:fix.nix"), "{ fixed = true; }")
	testing.expect_value(t, count(e.w, "gh pr create"), 0)
	testing.expect_value(t, count(e.w, "gh pr merge 12"), 1)
	testing.expect_value(t, pins(e.w), "1")
}

@(test)
a_lock_conflict_takes_mains_lock :: proc(t: ^testing.T) {
	e := waiting_env(t, HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	g.moves = false
	others_push(e.w, "ravnix", "flake.lock", mains_lock())
	expect_done(t, e)
	testing.expect_value(t, count(e.w, "git checkout origin/main -- flake.lock"), 1)
	testing.expect_value(t, count(e.w, "nix flake update nixpkgs"), 1)
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.lock"), mains_lock())
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:fix.nix"), "{ fixed = true; }")
	MERGES :: "--grep=^Merge remote-tracking branch"
	testing.expect_value(t, remote_git(e.w, "ravnix", "log", "--format=%b", MERGES, "main"), "")
	testing.expect_value(t, remote_git(e.w, "ravnix", "rev-list", "--count", MERGES, "main"), "1")
}

@(test)
another_conflict_leaves_the_branch_as_it_was :: proc(t: ^testing.T) {
	base := context.allocator
	for lock_too in ([]bool{false, true}) {
		context.allocator = base
		e := waiting_env(t, HOUR)
		context.allocator = e.a
		g := e.w.git
		others_push(e.w, "ravnix", "fix.nix", "{ fixed = false; }\n")
		if lock_too {
			others_push(e.w, "ravnix", "flake.lock", mains_lock())
		}
		tip := must_git(e.w, g.ravnix, "rev-parse", BUMP)
		expect_stop(t, e, "stopped at Preflight", "fix.nix", BUMP)
		testing.expect_value(t, must_git(e.w, g.ravnix, "rev-parse", BUMP), tip)
		testing.expect_value(t, head_of(e.w), BUMP)
		testing.expect_value(t, changes(e.w, g.ravnix), "")
		testing.expect(t, run_git(e.w, g.ravnix, "rev-parse", "--verify", "--quiet", "MERGE_HEAD").exit_code != 0)
		testing.expect_value(t, count(e.w, "nix"), 0)
		context.allocator = base
		env_destroy(e)
	}
}

baseline :: proc(count: int) -> string {
	return fmt.aprintf("{{\"instructions\": %d}}\n", count)
}

// record_on_bump commits a baseline on BUMP, as Baselines does, and goes back
// to main.
record_on_bump :: proc(w: ^Fake_World, file: string, count: int) {
	must_git(w, w.git.ravnix, "checkout", "-q", BUMP)
	commit_file(w, w.git.ravnix, file, baseline(count), "perf(tools): record the baselines")
	must_git(w, w.git.ravnix, "checkout", "-q", "main")
}

@(test)
a_baseline_conflict_takes_mains_baseline :: proc(t: ^testing.T) {
	base := context.allocator
	for lock_too in ([]bool{false, true}) {
		context.allocator = base
		e := waiting_env(t, HOUR)
		context.allocator = e.a
		record_on_bump(e.w, "tools/a/bench/baseline.json", 5)
		others_push(e.w, "ravnix", "tools/a/bench/baseline.json", baseline(3))
		if lock_too {
			others_push(e.w, "ravnix", "flake.lock", mains_lock())
		}
		look :: proc(w: ^Fake_World) {
			testing.expect_value(w.git.t, read(w, join(w.git.ravnix, "/tools/a/bench/baseline.json")), baseline(3))
			testing.expect_value(w.git.t, changes(w, w.git.ravnix), "")
		}
		append(&e.w.git.during, During{prefix = "nix flake update nixpkgs", act = look})
		expect_done(t, e)
		testing.expect(t, e.w.git.during[0].done)
		// Measured again after the bump.
		testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:tools/a/bench/baseline.json"), strings.trim_space(baseline(2)))
		testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.lock"), new_lock())
		testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:fix.nix"), "{ fixed = true; }")
		context.allocator = base
		env_destroy(e)
	}
}

// main dropped the tool whose baseline the branch recorded.
@(test)
a_baseline_gone_from_main_goes :: proc(t: ^testing.T) {
	e := waiting_env(t, HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	GONE :: "tools/c/bench/baseline.json"
	other := join(g.root, "/other-ravnix")
	_ = os.make_directory_all(join(other, "/tools/c/bench"))
	others_push(e.w, "ravnix", GONE, baseline(1))
	must_git(e.w, g.ravnix, "pull", "-q", "--ff-only", "origin", "main")
	must_git(e.w, g.ravnix, "checkout", "-q", BUMP)
	must_git(e.w, g.ravnix, "merge", "-q", "--no-edit", "main")
	record_on_bump(e.w, GONE, 5)
	must_git(e.w, other, "rm", "-q", GONE)
	must_git(e.w, other, "commit", "-q", "-m", "feat: drop c")
	must_git(e.w, other, "push", "-q", "origin", "main")
	others_push(e.w, "ravnix", "flake.lock", mains_lock())
	expect_done(t, e)
	testing.expect_value(t, remote_git(e.w, "ravnix", "ls-tree", "-r", "--name-only", "main", "--", "tools/c"), "")
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:fix.nix"), "{ fixed = true; }")
}

@(test)
a_baseline_and_another_conflict_is_taken_back :: proc(t: ^testing.T) {
	base := context.allocator
	// The second one only looks like a baseline of a tool.
	for file in ([]string{"fix.nix", "tools/a/b/bench/baseline.json"}) {
		context.allocator = base
		e := waiting_env(t, HOUR)
		context.allocator = e.a
		g := e.w.git
		other := join(g.root, "/other-ravnix")
		for dir in ([]string{g.ravnix, other}) {
			_ = os.make_directory_all(join(dir, "/tools/a/b/bench"))
		}
		record_on_bump(e.w, "tools/a/bench/baseline.json", 5)
		record_on_bump(e.w, file, 6)
		others_push(e.w, "ravnix", "tools/a/bench/baseline.json", baseline(3))
		others_push(e.w, "ravnix", file, baseline(4))
		tip := must_git(e.w, g.ravnix, "rev-parse", BUMP)
		expect_stop(t, e, "stopped at Preflight", file, BUMP, "the merge was taken back")
		testing.expect_value(t, must_git(e.w, g.ravnix, "rev-parse", BUMP), tip)
		testing.expect_value(t, changes(e.w, g.ravnix), "")
		testing.expect(t, run_git(e.w, g.ravnix, "rev-parse", "--verify", "--quiet", "MERGE_HEAD").exit_code != 0)
		testing.expect_value(t, count(e.w, "nix"), 0)
		context.allocator = base
		env_destroy(e)
	}
}

// A merge commit that fails, as with a locked vault, is taken back as well.
@(test)
a_failed_merge_commit_is_taken_back :: proc(t: ^testing.T) {
	e := waiting_env(t, HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	others_push(e.w, "ravnix", "flake.lock", mains_lock())
	append(&g.fails, Fail{prefix = "git commit"})
	tip := must_git(e.w, g.ravnix, "rev-parse", BUMP)
	expect_stop(t, e, "stopped at Preflight", BUMP)
	testing.expect_value(t, must_git(e.w, g.ravnix, "rev-parse", BUMP), tip)
	testing.expect_value(t, changes(e.w, g.ravnix), "")
	expect_done(t, e)
}

@(test)
a_bump_of_today_is_not_repeated :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	fail := Fail{prefix = HOST_BUILD}
	append(&e.w.git.fails, fail, fail)
	expect_stop(t, e, "stopped at Build")
	e.w.clock = time.time_add(e.w.clock, 23 * time.Hour)
	expect_stop(t, e, "stopped at Build")
	testing.expect_value(t, count(e.w, "nix flake update nixpkgs"), 1)
	e.w.clock = time.time_add(e.w.clock, 2 * time.Hour)
	expect_done(t, e)
	testing.expect_value(t, count(e.w, "nix flake update nixpkgs"), 2)
}

// The age counts at the start of the tool: a long fix is no new run.
@(test)
a_long_fix_does_not_bump_again :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	sleep_on_it :: proc(w: ^Fake_World) {
		w.clock = time.time_add(w.clock, 30 * time.Hour)
	}
	append(&e.w.git.fails, Fail{prefix = HOST_BUILD})
	append(&e.w.git.during, During{prefix = "claude", act = sleep_on_it})
	append(&e.w.lines, "y", "y")
	expect_done(t, e)
	testing.expect_value(t, count(e.w, "claude"), 1)
	testing.expect_value(t, count(e.w, "nix flake update nixpkgs"), 1)
}

// Then the branch lacks nothing, but the bump is still on the old main.
@(test)
main_merged_by_claude_bumps_again :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	take_main :: proc(w: ^Fake_World) {
		others_push(w, "ravnix", "flake.nix", "{ moved = true; }\n")
		must_git(w, w.git.ravnix, "fetch", "-q", "origin")
		must_git(w, w.git.ravnix, "merge", "-q", "--no-edit", "origin/main")
	}
	append(&e.w.git.fails, Fail{prefix = HOST_BUILD})
	append(&e.w.git.during, During{prefix = "claude", act = take_main})
	append(&e.w.lines, "y", "y")
	expect_done(t, e)
	testing.expect_value(t, count(e.w, "nix flake update nixpkgs"), 2)
	testing.expect_value(t, count(e.w, "git merge --no-edit"), 0)
}

@(test)
fresh_works_without_the_branch :: proc(t: ^testing.T) {
	e := waiting_env(t, HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	drop_local(e.w)
	must_git(e.w, join(e.w.git.root, "/other-ravnix"), "push", "-q", "origin", "--delete", BUMP)
	e.w.git.pr = ""
	append(&e.w.lines, "y")
	testing.expect_value(t, run_of(e, true), 0)
	expect_nothing_by_hand(t, e)
	testing.expect(t, !strings.contains(output(e.w), "stopped"), output(e.w))
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.lock"), new_lock())
	testing.expect_value(t, pins(e.w), "1")
}

@(test)
a_fix_after_a_failed_switch_is_pushed :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	e.r.cfg.apply_commands = APPLY[:]
	save_of(t, e, {step = .Ask, summary = SAVED_SUMMARY})
	fix :: proc(w: ^Fake_World) {
		commit_file(w, w.git.private, "huginn.nix", "{ fixed = true; }\n", "fix: the switch")
	}
	append(&g.fails, Fail{prefix = "update-huginn"})
	append(&g.during, During{prefix = "claude", act = fix})
	// Update, Enter, Claude, go on, update, Enter, Enter.
	append(&e.w.lines, "y", "", "y", "y", "y", "", "")
	expect_done(t, e)
	testing.expect_value(t, remote_git(e.w, "private", "show", "main:huginn.nix"), "{ fixed = true; }")
	expect_in_order(t, e.w, "$ update-huginn", "$ claude ", "$ git push origin main", "Update the systems now? [y/N]", "$ update-huginn", "$ update-muninn --verbose")
	testing.expect_value(t, len(e.w.lines), 0)
}
