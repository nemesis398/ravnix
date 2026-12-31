// What merges is what was gated, and what is pushed was seen: main that moves
// while the gate runs, a green gate that is used, commits of others in the
// private flake. On real repositories (git_world.odin).
package ravnix_update_tests

import "core:strings"
import "core:testing"
import ru ".."

GATE_LOOK :: "gh api repos/{owner}/{repo}/commits/"
COMPARE :: "gh api repos/{owner}/{repo}/compare/main..."
MAIN_MOVED :: "main moved during the gate"
PUSH_TOO :: "Push these commits too? [y/N] "

main_moves :: proc(w: ^Fake_World) {
	others_push(w, "ravnix", "other.nix", "{ }\n")
}

// expect_gated wants the merge on the remote's main to bring in a tip that had
// all of main.
expect_gated :: proc(w: ^Fake_World, loc := #caller_location) {
	must_git(w, join(w.git.root, "/ravnix.git"), "merge-base", "--is-ancestor", "main^1", "main^2", loc = loc)
}

@(test)
a_main_that_moved_during_the_gate_gates_once_more :: proc(t: ^testing.T) {
	base := context.allocator
	for taken_up in ([]bool{false, true}) {
		context.allocator = base
		e := aside_env(t) if taken_up else waiting_env(t, HOUR)
		context.allocator = e.a
		if taken_up {
			append(&e.w.lines, "")
		}
		append(&e.w.git.during, During{prefix = GATE_LOOK, act = main_moves})
		expect_done(t, e)
		expect_says(t, e, MAIN_MOVED, "main moved since the bump")
		expect_says_not(t, e, "Your choice", "Start Claude", "older than a day", "Nothing is newer", "stopped at")
		testing.expect_value(t, count(e.w, "gh pr merge"), 1)
		testing.expect_value(t, count(e.w, "nix flake update nixpkgs"), 1)
		// Without the green gate the first pass records the baselines and pushes.
		testing.expect_value(t, count(e.w, "git push -u origin " + BUMP), 1 if taken_up else 2)
		testing.expect_value(t, count(e.w, COMPARE), 2)
		expect_gated(e.w)
		testing.expect_value(t, pins(e.w), "1")
		expect_no_aside(t, e)
		context.allocator = base
		env_destroy(e)
	}
}

@(test)
a_refused_merge_with_a_moved_main_goes_again :: proc(t: ^testing.T) {
	e := waiting_env(t, HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.git.during, During{prefix = "gh pr merge", act = main_moves})
	append(&e.w.git.fails, Fail{prefix = "gh pr merge"})
	expect_done(t, e)
	expect_says(t, e, MAIN_MOVED)
	expect_says_not(t, e, "Your choice", "stopped at")
	testing.expect_value(t, count(e.w, "gh pr merge"), 2)
	expect_gated(e.w)
	testing.expect_value(t, pins(e.w), "1")
}

@(test)
a_refused_merge_with_main_unmoved_is_a_stop :: proc(t: ^testing.T) {
	e := waiting_env(t, HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.git.fails, Fail{prefix = "gh pr merge"})
	expect_stop(t, e, "stopped at Merge: gh pr merge 12 fails", "Your choice")
	expect_says_not(t, e, MAIN_MOVED)
	testing.expect_value(t, count(e.w, "gh pr merge"), 1)
	testing.expect_value(t, count(e.w, COMPARE), 2)
}

@(test)
no_answer_to_the_comparison_does_not_stop_the_merge :: proc(t: ^testing.T) {
	e := waiting_env(t, HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.git.fails, Fail{prefix = COMPARE})
	expect_done(t, e)
	expect_says_not(t, e, MAIN_MOVED)
	testing.expect_value(t, count(e.w, COMPARE), 1)
	testing.expect_value(t, count(e.w, "gh pr merge"), 1)
}

// GitHub says that main moved, and the fetch brings nothing: another pass would
// end in the same place, so it is one and then a stop.
@(test)
a_main_that_only_github_sees_ends_in_a_stop :: proc(t: ^testing.T) {
	e := waiting_env(t, HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	e.w.git.behind = "1"
	expect_stop(t, e, MAIN_MOVED, "stopped at Merge")
	expect_says_not(t, e, "Your choice")
	testing.expect_value(t, count(e.w, COMPARE), 2)
	testing.expect_value(t, count(e.w, "gh pr merge"), 0)
}

@(test)
an_old_bump_with_a_green_gate_is_merged :: proc(t: ^testing.T) {
	base := context.allocator
	for taken_up in ([]bool{false, true}) {
		context.allocator = base
		e := aside_env(t) if taken_up else waiting_env(t, 48 * HOUR)
		context.allocator = e.a
		if taken_up {
			append(&e.w.lines, "")
		}
		expect_done(t, e)
		expect_says_not(t, e, "older than a day", "Nothing is newer")
		testing.expect_value(t, count(e.w, "nix flake update nixpkgs"), 0)
		testing.expect_value(t, count(e.w, "git push -u"), 0)
		testing.expect_value(t, count(e.w, "gh pr merge 12"), 1)
		// The summary is of the inputs that merge.
		testing.expect(t, count(e.w, HOST_BUILD) > 0)
		testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.lock"), mid_lock())
		testing.expect_value(t, pins(e.w), "1")
		expect_no_aside(t, e)
		context.allocator = base
		env_destroy(e)
	}
}

@(test)
an_old_bump_with_a_red_gate_is_updated :: proc(t: ^testing.T) {
	e := waiting_env(t, 48 * HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	e.w.git.gate = "failure"
	expect_stop(t, e, "older than a day", "stopped at Merge: the gate failed")
	testing.expect_value(t, count(e.w, "nix flake update nixpkgs"), 1)
	testing.expect_value(t, count(e.w, "git push -u"), 1)
	testing.expect_value(t, count(e.w, "gh pr merge"), 0)
}

// private_ahead is a run at the pin whose private main has a commit that this
// tool did not make; line is how the tool lists it.
private_ahead :: proc(t: ^testing.T) -> (e: ^Env, line: string) {
	e = git_env(t)
	context.allocator = e.a
	commit_file(e.w, e.w.git.private, "huginn.nix", "{ new = true; }\n", "fix: the host")
	save_of(t, e, {step = .Pin})
	return e, must_git(e.w, e.w.git.private, "log", "-1", "--format=%h %s", "main")
}

@(test)
foreign_commits_are_listed_before_the_push :: proc(t: ^testing.T) {
	e, line := private_ahead(t)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.lines, "y")
	expect_done(t, e)
	expect_in_order(t, e.w, "$ git commit", line, PUSH_TOO, "$ " + PUSH)
	testing.expect_value(t, len(e.w.lines), 0)
	pin := must_git(e.w, e.w.git.private, "log", "-1", "--format=%h %s", "main")
	testing.expect(t, strings.contains(pin, PIN_PREFIX), pin)
	expect_says_not(t, e, pin)
	testing.expect_value(t, remote_git(e.w, "private", "show", "main:huginn.nix"), "{ new = true; }")
	testing.expect_value(t, pins(e.w), "1")
}

@(test)
enter_pushes_no_foreign_commit :: proc(t: ^testing.T) {
	base := context.allocator
	for typed in ([]string{"", "n", "end"}) {
		context.allocator = base
		e, line := private_ahead(t)
		context.allocator = e.a
		before := remote_git(e.w, "private", "rev-parse", "main")
		if typed != "end" {
			append(&e.w.lines, typed)
		}
		expect_stop(t, e, line, PUSH_TOO, "stopped at Pin: ", "nothing is pushed")
		testing.expect_value(t, count(e.w, "git push"), 0)
		testing.expect_value(t, remote_git(e.w, "private", "rev-parse", "main"), before)
		// The next run asks again, and still knows its own pin.
		append(&e.w.lines, "y")
		expect_done(t, e)
		expect_says(t, e, line, PUSH_TOO)
		pin := must_git(e.w, e.w.git.private, "log", "-1", "--format=%h %s", "main")
		expect_says_not(t, e, pin)
		testing.expect_value(t, pins(e.w), "1")
		context.allocator = base
		env_destroy(e)
	}
}

@(test)
a_pin_that_was_not_pushed_is_the_tools_own :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	save_of(t, e, {step = .Pin})
	append(&e.w.git.fails, Fail{prefix = PUSH})
	expect_stop(t, e, "stopped at Pin", "git push origin main fails")
	testing.expect_value(t, pins(e.w), "0")
	expect_done(t, e)
	expect_says_not(t, e, PUSH_TOO)
	testing.expect_value(t, pins(e.w), "1")
}

// The state at the pin gives way to the bump's, and the pin is still known.
@(test)
a_pin_that_was_not_pushed_is_known_after_a_bump :: proc(t: ^testing.T) {
	e := aside_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	save_of(t, e, {step = .Pin})
	append(&e.w.git.fails, Fail{prefix = PUSH})
	append(&e.w.lines, "n")
	expect_stop(t, e, "git push origin main fails")
	append(&e.w.lines, "")
	expect_done(t, e)
	expect_says_not(t, e, PUSH_TOO)
	testing.expect_value(t, count(e.w, "gh pr merge 12"), 1)
	testing.expect_value(t, pins(e.w), "2")
}

// squash_elsewhere brings what BUMP changed to the remote's main as one commit
// of its own, and leaves the branch and its pull request as they are.
squash_elsewhere :: proc(w: ^Fake_World) {
	other := join(w.git.root, "/other-ravnix")
	must_git(w, other, "fetch", "-q", "origin")
	must_git(w, other, "merge", "-q", "--squash", "origin/" + BUMP)
	must_git(w, other, "commit", "-q", "-m", "feat: the same by hand")
	must_git(w, other, "push", "-q", "origin", "main")
}

@(test)
an_overtaken_bump_is_nothing_new :: proc(t: ^testing.T) {
	Case :: struct {
		taken_up: bool,
		pr:       string,
	}
	base := context.allocator
	for c in ([]Case{{false, "OPEN"}, {true, "OPEN"}, {false, "CLOSED"}}) {
		context.allocator = base
		e := aside_env(t) if c.taken_up else waiting_env(t, HOUR)
		context.allocator = e.a
		g := e.w.git
		g.moves = false
		g.pr = c.pr
		squash_elsewhere(e.w)
		if c.taken_up {
			append(&e.w.lines, "")
		}
		expect_done(t, e)
		expect_says(t, e, "nothing new")
		expect_says_not(t, e, "Nothing is newer", "stopped at")
		testing.expect_value(t, strings.contains(output(e.w), "pull request 12"), c.pr == "OPEN")
		testing.expect_value(t, count(e.w, HOST_BUILD), 0)
		testing.expect_value(t, count(e.w, "git push -u"), 0)
		testing.expect_value(t, count(e.w, "gh pr create") + count(e.w, "gh pr merge"), 0)
		testing.expect_value(t, head_of(e.w), "main")
		testing.expect(t, tip_of(e.w, BUMP) != "")
		testing.expect_value(t, pins(e.w), "1")
		expect_no_aside(t, e)
		expect_no_state(t, e)
		context.allocator = base
		env_destroy(e)
	}
}

@(test)
a_late_commit_is_named_after_the_merge :: proc(t: ^testing.T) {
	e := waiting_env(t, HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	late :: proc(w: ^Fake_World) {
		commit_file(w, w.git.ravnix, "late.nix", "{ }\n", "fix: too late")
	}
	append(&e.w.git.during, During{prefix = GATE_LOOK, act = late})
	expect_done(t, e)
	expect_says(t, e, BUMP + " stays in ", "commits that main lacks")
	expect_says_not(t, e, "by hand")
	testing.expect_value(t, must_git(e.w, e.w.git.ravnix, "log", "-1", "--format=%s", BUMP), "fix: too late")
	testing.expect_value(t, pins(e.w), "1")
}

@(test)
a_private_main_that_went_apart_is_to_be_rebased :: proc(t: ^testing.T) {
	e, _ := private_ahead(t)
	defer env_destroy(e)
	context.allocator = e.a
	timer_pushes(e.w)
	expect_stop(t, e, "went apart in the private checkout", "rebase it onto origin/main")
}

// Another session commits on the private main while the key line of a push
// waits: the push takes what was listed, the new commit stays local.
@(test)
a_commit_made_at_the_key_line_is_not_pushed :: proc(t: ^testing.T) {
	late :: proc(w: ^Fake_World) {
		commit_file(w, w.git.private, "late.nix", "{ }\n", "fix: at the key line")
	}
	base := context.allocator
	// The push of the pin, then the push of a main that is only ahead.
	for ahead in ([]bool{false, true}) {
		context.allocator = base
		e := git_env(t)
		context.allocator = e.a
		g := e.w.git
		save_of(t, e, {step = .Pin})
		if ahead {
			expect_done(t, e)
			commit_file(e.w, g.private, "huginn.nix", "{ new = true; }\n", "fix: the host")
			save_of(t, e, {step = .Pin})
			append(&e.w.lines, "y")
		}
		listed := ahead ? must_git(e.w, g.private, "rev-parse", "main") : ""
		append(&g.during, During{prefix = PUSH, act = late})
		expect_done(t, e)
		if ahead {
			testing.expect_value(t, remote_git(e.w, "private", "rev-parse", "main"), listed)
		}
		testing.expect_value(t, pins(e.w), "1")
		testing.expect_value(t, remote_git(e.w, "private", "log", "--format=%s", "main", "--", "late.nix"), "")
		testing.expect_value(t, must_git(e.w, g.private, "log", "--format=%s", "origin/main..main"), "fix: at the key line")
		context.allocator = base
		env_destroy(e)
	}
}

// The same by hand in the local main, which nobody pushed: GitHub's main still
// lacks the bump, so it is not overtaken and waits on.
@(test)
an_unpushed_main_overtakes_nothing :: proc(t: ^testing.T) {
	e := aside_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	g.moves = false
	g.gate = "failure"
	must_git(e.w, g.ravnix, "merge", "-q", "--squash", BUMP)
	must_git(e.w, g.ravnix, "commit", "-q", "-m", "feat: the same by hand")
	// Try them again, and not when nothing is newer.
	append(&e.w.lines, "", "")
	expect_done(t, e)
	expect_says(t, e, "Nothing is newer", "The new inputs wait on " + BUMP)
	expect_says_not(t, e, "nothing new: main has all")
	testing.expect_value(t, aside_of(t, e).state.branch, BUMP)
}

// Only a stop at the merge uses the green gate. A host that failed to build on
// that tip would fail again, and newer inputs may fix it.
@(test)
a_green_tip_whose_host_failed_gets_newer_inputs :: proc(t: ^testing.T) {
	base := context.allocator
	for taken_up in ([]bool{false, true}) {
		context.allocator = base
		e := aside_env(t) if taken_up else waiting_env(t, 48 * HOUR)
		context.allocator = e.a
		if taken_up {
			aside := aside_of(t, e)
			aside.state.step = .Build
			save_aside_of(t, e, aside)
			append(&e.w.lines, "")
		} else {
			st, _, _ := ru.load_state(e.dir)
			st.step = .Build
			save_of(t, e, st)
		}
		expect_done(t, e)
		expect_says_not(t, e, "the gate is green on what is pushed")
		testing.expect_value(t, count(e.w, "nix flake update nixpkgs"), 1)
		testing.expect_value(t, count(e.w, "gh pr merge"), 1)
		context.allocator = base
		env_destroy(e)
	}
}

// Somebody commits on the private main and leaves for another branch while the
// hosts build: the pin lands there, and main's tip is not the tool's.
@(test)
a_foreign_tip_is_not_taken_for_the_pin :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	save_of(t, e, {step = .Pin})
	before := remote_git(e.w, "private", "rev-parse", "main")
	leaves :: proc(w: ^Fake_World) {
		commit_file(w, w.git.private, "theirs.nix", "{ }\n", "feat: theirs")
		must_git(w, w.git.private, "checkout", "-q", "-b", "elsewhere")
	}
	append(&e.w.git.during, During{prefix = "nix build --no-link .#nixosConfigurations", act = leaves})
	expect_stop(t, e, "feat: theirs", PUSH_TOO, "nothing is pushed")
	testing.expect_value(t, remote_git(e.w, "private", "rev-parse", "main"), before)
}
