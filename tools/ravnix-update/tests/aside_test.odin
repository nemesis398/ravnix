// A bump whose new inputs fail is set aside, the systems are updated without
// it, and a later run takes it up again. On real repositories (git_world.odin).
package ravnix_update_tests

import "core:os"
import "core:strings"
import "core:testing"
import ru ".."

CHOICE :: "1  Keep the current package versions today, and update only what is already merged\n2  Start Claude Code to fix this\n3  Stop here\nYour choice [1]: "
OLD_QUESTION :: "Start Claude Code to fix this? [Y/n] "
WHY :: "the gate failed on Monday"
TAKE_UP :: "New inputs wait since 2027-01-14 (" + WHY + "). Try them again now? [Y/n] "
PIN_BUILD :: "nix build --no-link .#nixosConfigurations"

aside_of :: proc(t: ^testing.T, e: ^Env, loc := #caller_location) -> ru.Aside {
	aside, found, err := ru.load_aside(e.dir)
	testing.expectf(t, found && err == "", "no bump waits: %s", err, loc = loc)
	return aside
}

expect_no_aside :: proc(t: ^testing.T, e: ^Env, loc := #caller_location) {
	_, found, err := ru.load_aside(e.dir)
	testing.expectf(t, !found && err == "", "a bump waits: %s", err, loc = loc)
}

expect_says :: proc(t: ^testing.T, e: ^Env, texts: ..string, loc := #caller_location) {
	out := output(e.w)
	for text in texts {
		testing.expectf(t, strings.contains(out, text), "%q is not in: %s", text, out, loc = loc)
	}
}

expect_says_not :: proc(t: ^testing.T, e: ^Env, texts: ..string, loc := #caller_location) {
	out := output(e.w)
	for text in texts {
		testing.expectf(t, !strings.contains(out, text), "%q is in: %s", text, out, loc = loc)
	}
}

expect_no_state :: proc(t: ^testing.T, e: ^Env, loc := #caller_location) {
	_, found, _ := ru.load_state(e.dir)
	testing.expect(t, !found, "the state stays", loc = loc)
}

tip_of :: proc(w: ^Fake_World, branch: string) -> string {
	return must_git(w, w.git.ravnix, "rev-parse", join("refs/heads/", branch))
}

save_aside_of :: proc(t: ^testing.T, e: ^Env, aside: ru.Aside) {
	if !ru.save_aside(e.dir, aside) {
		testing.fail_now(t, "cannot save the bump that waits")
	}
}

// aside_env is waiting_env with its bump set aside a day ago, and no state.
aside_env :: proc(t: ^testing.T) -> ^Env {
	e := waiting_env(t, 24 * HOUR)
	context.allocator = e.a
	st, _, _ := ru.load_state(e.dir)
	save_aside_of(t, e, {state = st, what = WHY, at = now_of(e.w) - 24 * HOUR, tip = tip_of(e.w, BUMP)})
	testing.expect(t, ru.clear_state(e.dir))
	return e
}

@(test)
a_red_gate_can_be_set_aside :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	g.gate = "failure"
	e.r.cfg.apply_commands = APPLY[:]
	// Set aside, update, and an Enter for each command.
	append(&e.w.lines, "", "y", "", "")
	expect_done(t, e)
	expect_says(t, e, CHOICE)
	expect_says_not(t, e, OLD_QUESTION)
	testing.expect_value(t, count(e.w, "gh pr merge"), 0)
	testing.expect_value(t, count(e.w, "claude"), 0)
	testing.expect_value(t, pins(e.w), "1")
	expect_in_order(t, e.w, "Your choice [1]: ", "$ git push origin main", "The new inputs wait on " + TODAY_BRANCH, "Update the systems now? [y/N]", "$ update-huginn", "$ update-muninn --verbose")
	aside := aside_of(t, e)
	testing.expect_value(t, aside.state.branch, TODAY_BRANCH)
	testing.expect_value(t, aside.state.step, ru.Step.Merge)
	testing.expect_value(t, aside.state.pr, 12)
	testing.expect_value(t, aside.at, now_of(e.w))
	testing.expect_value(t, aside.tip, tip_of(e.w, TODAY_BRANCH))
	testing.expect(t, strings.has_prefix(aside.what, "the gate failed"), aside.what)
	expect_no_state(t, e)
	// Branch and pull request are untouched.
	testing.expect_value(t, remote_git(e.w, "ravnix", "rev-parse", TODAY_BRANCH), aside.tip)
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.lock"), old_lock())
	testing.expect_value(t, head_of(e.w), "main")
}

@(test)
a_host_that_does_not_build_can_be_set_aside :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.git.fails, Fail{prefix = HOST_BUILD})
	append(&e.w.lines, "1")
	expect_done(t, e)
	expect_says(t, e, CHOICE)
	testing.expect_value(t, count(e.w, "gh"), 0)
	testing.expect_value(t, pins(e.w), "1")
	aside := aside_of(t, e)
	testing.expect_value(t, aside.state.step, ru.Step.Build)
	testing.expect(t, strings.contains(aside.what, "does not build"), aside.what)
	testing.expect_value(t, aside.tip, tip_of(e.w, TODAY_BRANCH))
	expect_no_state(t, e)
}

@(test)
the_next_run_takes_the_bump_up_again :: proc(t: ^testing.T) {
	e := aside_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	others_push(e.w, "ravnix", "flake.nix", "{ moved = true; }\n")
	append(&e.w.lines, "")
	expect_done(t, e)
	expect_says(t, e, TAKE_UP, "resuming at Bump on " + BUMP)
	testing.expect_value(t, count(e.w, "git merge --no-edit origin/main"), 1)
	testing.expect_value(t, count(e.w, "git commit -m build(flake): bump"), 1)
	testing.expect_value(t, count(e.w, "gh pr merge 12"), 1)
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.lock"), new_lock())
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.nix"), "{ moved = true; }")
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:fix.nix"), "{ fixed = true; }")
	testing.expect_value(t, pins(e.w), "1")
	expect_no_aside(t, e)
	expect_no_state(t, e)
}

@(test)
an_aside_merged_meanwhile_goes_to_the_pin :: proc(t: ^testing.T) {
	base := context.allocator
	for gone in ([]bool{false, true}) {
		context.allocator = base
		e := aside_env(t)
		context.allocator = e.a
		merge_elsewhere(e.w)
		if gone {
			drop_local(e.w)
		}
		append(&e.w.lines, "")
		expect_done(t, e)
		testing.expect_value(t, count(e.w, "nix flake update nixpkgs"), 0)
		testing.expect_value(t, count(e.w, "gh pr merge"), 0)
		testing.expect_value(t, pins(e.w), "1")
		expect_no_aside(t, e)
		context.allocator = base
		env_destroy(e)
	}
}

// Nobody chose: the end of the input is a closed terminal. Neither did a word
// that is none of the three.
@(test)
end_of_input_sets_nothing_aside :: proc(t: ^testing.T) {
	base := context.allocator
	for typed in ([]string{"", "3", "y"}) {
		context.allocator = base
		e := git_env(t)
		context.allocator = e.a
		append(&e.w.git.fails, Fail{prefix = HOST_BUILD})
		if typed != "" {
			append(&e.w.lines, typed)
		}
		expect_stop(t, e, "stopped at Build", CHOICE)
		testing.expect_value(t, strings.count(output(e.w), "Your choice"), 2 if typed == "y" else 1)
		expect_no_aside(t, e)
		testing.expect_value(t, count(e.w, "claude"), 0)
		testing.expect_value(t, head_of(e.w), TODAY_BRANCH)
		st, found, _ := ru.load_state(e.dir)
		testing.expect(t, found)
		testing.expect_value(t, st.step, ru.Step.Build)
		testing.expect_value(t, st.branch, TODAY_BRANCH)
		expect_done(t, e)
		testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.lock"), new_lock())
		context.allocator = base
		env_destroy(e)
	}
}

// The end of the input is no answer to the question of the next run either.
@(test)
end_of_input_does_not_take_up :: proc(t: ^testing.T) {
	e := aside_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	expect_stop(t, e, TAKE_UP)
	testing.expect_value(t, len(e.w.calls), 0)
	testing.expect_value(t, aside_of(t, e).what, WHY)
	expect_no_state(t, e)
}

@(test)
a_private_fix_that_needs_the_bump_stops_at_the_pin :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	g.gate = "failure"
	fix :: proc(w: ^Fake_World) {
		commit_file(w, w.git.private, "huginn.nix", "{ new = true; }\n", "fix: for the new inputs")
	}
	append(&g.during, During{prefix = "nix flake update nixpkgs", act = fix})
	append(&g.fails, Fail{prefix = PIN_BUILD})
	before := remote_git(e.w, "private", "rev-parse", "main")
	append(&e.w.lines, "")
	expect_stop(t, e, "stopped at Pin", OLD_QUESTION)
	testing.expect_value(t, strings.count(output(e.w), "Your choice"), 1)
	testing.expect_value(t, remote_git(e.w, "private", "rev-parse", "main"), before)
	testing.expect_value(t, count_in(e.w, g.private, "git push"), 0)
	testing.expect_value(t, must_git(e.w, g.private, "show", "main:huginn.nix"), "{ new = true; }")
	testing.expect_value(t, changes(e.w, g.private), "")
	testing.expect_value(t, aside_of(t, e).state.branch, TODAY_BRANCH)
}

@(test)
the_age_of_nixpkgs_is_shown :: proc(t: ^testing.T) {
	base := context.allocator
	for red in ([]bool{false, true}) {
		context.allocator = base
		e := git_env(t)
		context.allocator = e.a
		if red {
			e.w.git.gate = "failure"
			append(&e.w.lines, "")
		}
		expect_done(t, e)
		// The bump of the first one is merged, so its nixpkgs is newer.
		AGE :: "nixpkgs is 410 days old. The new inputs wait on " + TODAY_BRANCH + " since 2027-01-15: the gate failed"
		expect_in_order(t, e.w, AGE if red else "nixpkgs is 401 days old.", "Update the systems now? [y/N]")
		if !red {
			expect_says_not(t, e, "wait on")
		}
		context.allocator = base
		env_destroy(e)
	}
}

@(test)
an_age_is_in_whole_days :: proc(t: ^testing.T) {
	testing.expect_value(t, ru.age_text(23 * HOUR), "less than a day")
	testing.expect_value(t, ru.age_text(47 * HOUR), "1 day")
	testing.expect_value(t, ru.age_text(15 * 24 * HOUR), "15 days")
}

@(test)
no_choice_after_the_merge :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	// The first two are preflight's, one for each checkout.
	append(&e.w.git.fails, Fail{prefix = "git fetch origin", skip = 2})
	expect_stop(t, e, "stopped at Merge", OLD_QUESTION)
	expect_says_not(t, e, "Your choice")
}

@(test)
no_leaves_the_bump_waiting :: proc(t: ^testing.T) {
	e := aside_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	tip := tip_of(e.w, BUMP)
	append(&e.w.lines, "n")
	expect_done(t, e)
	expect_says(t, e, TAKE_UP, "The new inputs wait on " + BUMP + " since 2027-01-14: " + WHY)
	testing.expect_value(t, count(e.w, "nix flake update nixpkgs"), 0)
	testing.expect_value(t, count(e.w, "gh"), 0)
	testing.expect_value(t, count(e.w, "git checkout"), 0)
	testing.expect_value(t, pins(e.w), "1")
	testing.expect_value(t, tip_of(e.w, BUMP), tip)
	aside := aside_of(t, e)
	testing.expect_value(t, aside.what, WHY)
	testing.expect_value(t, aside.tip, tip)
	expect_no_state(t, e)
}

// A no is no resume: a private main that leads may be somebody else's, and it
// is refused, also when the run goes on after Claude. The no holds.
@(test)
no_does_not_let_the_private_main_lead :: proc(t: ^testing.T) {
	e := aside_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	commit_file(e.w, e.w.git.private, "huginn.nix", "{ mine = true; }\n", "feat: not for the remote yet")
	append(&e.w.lines, "n", "y", "y")
	expect_stop(t, e, "stopped at Preflight", "main is 1 commits ahead")
	testing.expect_value(t, strings.count(output(e.w), "Try them again now?"), 1)
	testing.expect_value(t, count(e.w, "git push"), 0)
	testing.expect_value(t, aside_of(t, e).what, WHY)
}

@(test)
an_unchanged_bump_does_not_repeat_the_gate :: proc(t: ^testing.T) {
	e := aside_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	e.w.git.moves = false
	e.w.git.gate = "failure"
	before := aside_of(t, e)
	append(&e.w.lines, "")
	expect_done(t, e)
	expect_says(t, e, TAKE_UP, "resuming at Bump on " + BUMP, "nothing new since it was set aside")
	expect_says_not(t, e, "Your choice", "The gate was red")
	testing.expect_value(t, count(e.w, "gh api"), 0)
	testing.expect_value(t, count(e.w, HOST_BUILD), 0)
	testing.expect_value(t, count(e.w, "nix flake update nixpkgs"), 1)
	testing.expect_value(t, pins(e.w), "1")
	testing.expect_value(t, head_of(e.w), "main")
	after := aside_of(t, e)
	testing.expect_value(t, after.at, before.at)
	testing.expect_value(t, after.what, before.what)
	testing.expect_value(t, after.tip, before.tip)
	expect_no_state(t, e)
}

@(test)
the_aside_goes_after_the_merge :: proc(t: ^testing.T) {
	e := aside_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	look :: proc(w: ^Fake_World) {
		// Until GitHub took the merge the bump still waits.
		_, found, _ := ru.load_aside(state_dir_of(w))
		testing.expect(w.git.t, found)
	}
	append(&e.w.git.during, During{prefix = "gh pr merge", act = look})
	// The pin fails, so the run ends right after the merge.
	append(&e.w.git.fails, Fail{prefix = PIN_BUILD})
	append(&e.w.lines, "y")
	expect_stop(t, e, "stopped at Pin")
	testing.expect(t, e.w.git.during[0].done)
	expect_no_aside(t, e)
	expect_done(t, e)
	expect_says_not(t, e, "wait")
}

@(test)
a_conflict_with_main_can_be_set_aside :: proc(t: ^testing.T) {
	e := waiting_env(t, HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	others_push(e.w, "ravnix", "fix.nix", "{ fixed = false; }\n")
	tip := tip_of(e.w, BUMP)
	append(&e.w.lines, "")
	expect_done(t, e)
	expect_says(t, e, "stopped at Preflight", CHOICE)
	aside := aside_of(t, e)
	testing.expect(t, strings.contains(aside.what, "fix.nix"), aside.what)
	testing.expect_value(t, aside.tip, tip)
	testing.expect_value(t, tip_of(e.w, BUMP), tip)
	testing.expect_value(t, count(e.w, "gh pr merge"), 0)
	testing.expect_value(t, must_git(e.w, g.ravnix, "rev-parse", "main"), remote_git(e.w, "ravnix", "rev-parse", "main"))
	testing.expect_value(t, pins(e.w), "1")
}

// Preflight's own stops are about the checkouts, not about the bump.
@(test)
a_dirty_checkout_offers_no_choice :: proc(t: ^testing.T) {
	edit :: proc(w: ^Fake_World) {
		put(w, join(w.git.ravnix, "/flake.nix"), "{ mine = true; }\n")
	}
	base := context.allocator
	for at in ([]string{"settle", "preflight", "build"}) {
		context.allocator = base
		e := waiting_env(t, HOUR)
		context.allocator = e.a
		g := e.w.git
		if at == "build" {
			append(&g.during, During{prefix = HOST_BUILD, act = edit})
			append(&g.fails, Fail{prefix = HOST_BUILD})
		} else {
			if at == "preflight" {
				on_bump(e.w)
			}
			edit(e.w)
		}
		expect_stop(t, e, "stopped at", OLD_QUESTION)
		expect_says_not(t, e, "Your choice")
		testing.expect_value(t, changes(e.w, g.ravnix), "M flake.nix")
		context.allocator = base
		env_destroy(e)
	}
}

@(test)
a_state_without_a_branch_has_no_choice :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	save_of(t, e, {step = .Pin})
	append(&e.w.git.fails, Fail{prefix = PIN_BUILD})
	expect_stop(t, e, "stopped at Pin", OLD_QUESTION)
	expect_says_not(t, e, "Your choice")
}

// The branch of the day may exist without a file that names it.
@(test)
a_second_bump_of_the_day_takes_another_name :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	for name in ([]string{TODAY_BRANCH, TODAY_BRANCH + "-2"}) {
		must_git(e.w, g.ravnix, "branch", name)
	}
	tip := tip_of(e.w, TODAY_BRANCH)
	expect_done(t, e)
	testing.expect_value(t, count(e.w, "git push -u origin " + TODAY_BRANCH + "-3"), 1)
	testing.expect_value(t, tip_of(e.w, TODAY_BRANCH), tip)
	testing.expect_value(t, must_git(e.w, g.ravnix, "branch", "--format=%(refname:short)"), "chore/bump-inputs-2027-01-15\nchore/bump-inputs-2027-01-15-2\nmain")
}

// It stopped before it had a commit, and now there is nothing new: the branch
// goes, and so does the file.
@(test)
nothing_new_ends_an_empty_bump_that_waits :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	append(&g.fails, Fail{prefix = "nix flake update nixpkgs"})
	append(&e.w.lines, "")
	expect_done(t, e)
	testing.expect_value(t, aside_of(t, e).state.step, ru.Step.Bump)
	g.moves = false
	append(&e.w.lines, "")
	expect_done(t, e)
	expect_says(t, e, "nothing new")
	expect_no_aside(t, e)
	testing.expect_value(t, must_git(e.w, g.ravnix, "branch", "--format=%(refname:short)"), "main")
	testing.expect_value(t, pins(e.w), "1")
}

@(test)
fresh_names_the_bump_that_waits :: proc(t: ^testing.T) {
	base := context.allocator
	for at_pin in ([]bool{false, true}) {
		context.allocator = base
		e := aside_env(t)
		context.allocator = e.a
		g := e.w.git
		question := "Throw away the branch " + BUMP + ", which waits since 2027-01-14 (" + WHY + "), and start over? [y/N] "
		if at_pin {
			save_of(t, e, {step = .Pin})
			question = "Throw away the branch " + BUMP + ", which waits since 2027-01-14 (" + WHY + "), and the state of the last run (at Pin), and start over? [y/N] "
		}
		tip := tip_of(e.w, BUMP)
		append(&e.w.lines, "")
		testing.expect_value(t, run_of(e, true), 0)
		expect_says(t, e, question)
		testing.expect_value(t, len(e.w.calls), 0)
		testing.expect_value(t, tip_of(e.w, BUMP), tip)
		testing.expect_value(t, aside_of(t, e).tip, tip)

		g.pr = ""
		append(&e.w.lines, "y")
		testing.expect_value(t, run_of(e, true), 0)
		expect_says_not(t, e, "Try them again")
		expect_no_aside(t, e)
		testing.expect_value(t, must_git(e.w, g.ravnix, "branch", "--format=%(refname:short)"), "main")
		testing.expect_value(t, remote_git(e.w, "ravnix", "branch", "--format=%(refname:short)"), "main")
		testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.lock"), new_lock())
		testing.expect_value(t, pins(e.w), "1")
		context.allocator = base
		env_destroy(e)
	}
}

// What a Ctrl-C leaves after each step of setting aside: the file is written,
// main is checked out, the state is saved. The bump is merged or it waits, and
// nothing of it is lost.
@(test)
a_set_aside_cut_off_loses_nothing :: proc(t: ^testing.T) {
	base := context.allocator
	for done in 1 ..= 3 {
		context.allocator = base
		e := waiting_env(t, HOUR)
		context.allocator = e.a
		st, _, _ := ru.load_state(e.dir)
		save_aside_of(t, e, {state = st, what = WHY, at = now_of(e.w), tip = tip_of(e.w, BUMP)})
		if done == 1 {
			on_bump(e.w)
		}
		if done == 3 {
			save_of(t, e, {step = .Pin})
		}
		expect_done(t, e)
		testing.expect_value(t, pins(e.w), "1")
		if done == 3 {
			testing.expect_value(t, count(e.w, "gh"), 0)
			testing.expect_value(t, aside_of(t, e).tip, tip_of(e.w, BUMP))
		} else {
			expect_says(t, e, "resuming at Merge on " + BUMP)
			testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:fix.nix"), "{ fixed = true; }")
			expect_no_aside(t, e)
		}
		context.allocator = base
		env_destroy(e)
	}
}

// main cannot be checked out: the state stays, and the next run resumes.
@(test)
a_set_aside_that_fails_keeps_the_state :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.git.fails, Fail{prefix = HOST_BUILD}, Fail{prefix = "git checkout main"})
	append(&e.w.lines, "")
	expect_stop(t, e, "cannot go back to main")
	st, found, _ := ru.load_state(e.dir)
	testing.expect(t, found)
	testing.expect_value(t, st.step, ru.Step.Build)
	testing.expect_value(t, st.branch, TODAY_BRANCH)
	expect_done(t, e)
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.lock"), new_lock())
	expect_no_aside(t, e)
}

@(test)
a_damaged_aside_is_a_stop :: proc(t: ^testing.T) {
	base := context.allocator
	for text in ([]string{"{ \"state\": {", "{}", ""}) {
		for fresh in ([]bool{false, true}) {
			context.allocator = base
			e := aside_env(t)
			context.allocator = e.a
			path := join(e.dir, "/", ru.ASIDE_FILE)
			put(e.w, path, text)
			append(&e.w.lines, "y", "y")
			testing.expect_value(t, run_of(e, fresh), 1)
			expect_says(t, e, path, "move it away")
			testing.expect_value(t, len(e.w.calls), 0)
			testing.expect_value(t, read(e.w, path), text)
			testing.expect(t, os.exists(path))
			context.allocator = base
			env_destroy(e)
		}
	}
}

// Nobody merged it, and it is gone here: the run says so, and the systems can
// be updated all the same.
@(test)
a_waiting_branch_that_is_gone_can_wait_on :: proc(t: ^testing.T) {
	e := aside_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	e.w.git.pr = "CLOSED"
	drop_local(e.w)
	append(&e.w.lines, "", "")
	expect_done(t, e)
	expect_says(t, e, "which is gone there and not merged", "--fresh", CHOICE)
	testing.expect_value(t, count(e.w, "nix flake update nixpkgs"), 0)
	testing.expect_value(t, pins(e.w), "1")
	aside := aside_of(t, e)
	testing.expect_value(t, aside.state.branch, BUMP)
	testing.expect_value(t, aside.tip, "")
}

// A bump on another branch than the one that waits: its stop must not write
// over the file, and --fresh names and drops both.
@(test)
two_bumps_do_not_mix :: proc(t: ^testing.T) {
	e := aside_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	must_git(e.w, g.ravnix, "checkout", "-q", "-b", TODAY_BRANCH)
	save_of(t, e, {step = .Bump, branch = TODAY_BRANCH})
	append(&g.fails, Fail{prefix = "nix flake update nixpkgs"})
	expect_stop(t, e, "stopped at Bump", OLD_QUESTION)
	expect_says_not(t, e, "Your choice")
	testing.expect_value(t, aside_of(t, e).state.branch, BUMP)

	g.pr = ""
	append(&e.w.lines, "y")
	testing.expect_value(t, run_of(e, true), 0)
	expect_says(t, e, "(" + WHY + "), and the branch " + TODAY_BRANCH + " and the state of the last run (at Bump), and start over? [y/N] ")
	expect_no_aside(t, e)
	testing.expect_value(t, must_git(e.w, g.ravnix, "branch", "--format=%(refname:short)"), "main")
	testing.expect_value(t, pins(e.w), "1")
}
