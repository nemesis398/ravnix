// The whole run on real repositories (git_world.odin): what a stop leaves
// in the two checkouts, and that the next run goes on from there.
package ravnix_update_tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import ru ".."

PIN_PREFIX :: "chore(flake): pin ravnix"

// How a push of the private main starts; the commit it sends follows.
PUSH :: "git push origin "

// expect_done runs the tool and wants it to go through.
expect_done :: proc(t: ^testing.T, e: ^Env, loc := #caller_location) {
	clear(&e.w.out)
	status := run_of(e)
	testing.expectf(t, status == 0, "the run stops: %s", output(e.w), loc = loc)
}

// expect_stop runs the tool and wants a stop that says each text.
expect_stop :: proc(t: ^testing.T, e: ^Env, texts: ..string, loc := #caller_location) {
	clear(&e.w.out)
	testing.expect_value(t, run_of(e), 1, loc = loc)
	out := output(e.w)
	for text in texts {
		testing.expectf(t, strings.contains(out, text), "%q is not in: %s", text, out, loc = loc)
	}
}

// pins counts the pin commits on the private remote's main.
pins :: proc(w: ^Fake_World) -> string {
	return remote_git(w, "private", "rev-list", "--count", "--fixed-strings", join("--grep=", PIN_PREFIX), "main")
}

timer_pushes :: proc(w: ^Fake_World) {
	others_push(w, "private", "claude.nix", fmt.aprintf("{{ run = %d; }}\n", len(w.calls)))
}

edit_huginn :: proc(w: ^Fake_World) {
	put(w, join(w.git.private, "/huginn.nix"), "{ edited = true; }\n")
}

@(test)
git_full_run :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	expect_done(t, e)
	testing.expect_value(t, pins(e.w), "1")
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.lock"), new_lock())
	testing.expect_value(t, must_git(e.w, g.ravnix, "branch", "--format=%(refname:short)"), "main")
	testing.expect_value(t, remote_git(e.w, "ravnix", "branch", "--format=%(refname:short)"), "main")
}

@(test)
private_edits_survive_the_retry :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	save_of(t, e, {step = .Pin})
	append(&g.during, During{prefix = "nix build", act = edit_huginn}, During{prefix = PUSH, act = timer_pushes})
	expect_done(t, e)
	testing.expect_value(t, read(e.w, join(g.private, "/huginn.nix")), "{ edited = true; }\n")
	testing.expect_value(t, pins(e.w), "1")
	testing.expect_value(t, remote_git(e.w, "private", "rev-list", "--count", "main"), "3")
}

// What is edited beside a lock that did not move is no pin.
@(test)
private_edit_is_no_moved_lock :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	save_of(t, e, {step = .Pin})
	push_same_pin :: proc(w: ^Fake_World) {
		others_push(w, "private", "flake.lock", read(w, join(w.git.private, "/flake.lock")))
	}
	append(&g.during, During{prefix = "nix build", act = edit_huginn}, During{prefix = PUSH, act = push_same_pin})
	expect_done(t, e)
	testing.expect_value(t, changes(e.w, g.private), "M huginn.nix")
	testing.expect_value(t, pins(e.w), "0")
}

@(test)
edited_private_lock_is_never_reset :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	save_of(t, e, {step = .Pin})
	edit_lock_then_timer :: proc(w: ^Fake_World) {
		put(w, join(w.git.private, "/flake.lock"), "edited\n")
		timer_pushes(w)
	}
	append(&g.during, During{prefix = PUSH, act = edit_lock_then_timer})
	expect_stop(t, e, "stopped at Pin", "cannot drop the pin commit")
	testing.expect_value(t, read(e.w, join(g.private, "/flake.lock")), "edited\n")
}

@(test)
second_refused_push_drops_our_pin :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	save_of(t, e, {step = .Pin})
	append(&g.during, During{prefix = PUSH, act = timer_pushes}, During{prefix = PUSH, act = timer_pushes})
	expect_stop(t, e, "stopped at Pin", "moved again")
	testing.expect_value(t, must_git(e.w, g.private, "rev-list", "--count", "origin/main..main"), "0")
	testing.expect_value(t, changes(e.w, g.private), "")
	expect_done(t, e)
	testing.expect_value(t, pins(e.w), "1")
}

@(test)
resume_after_a_failed_fetch_of_the_merge :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	// The first two are preflight's, one for each checkout.
	append(&g.fails, Fail{prefix = "git fetch origin", skip = 2})
	expect_stop(t, e, "stopped at Merge", "git fetch origin fails after the merge")
	testing.expect_value(t, must_git(e.w, g.ravnix, "symbolic-ref", "--short", "HEAD"), "main")
	expect_done(t, e)
	testing.expect_value(t, count(e.w, "gh pr merge"), 1)
	testing.expect_value(t, must_git(e.w, g.ravnix, "rev-parse", "main"), remote_git(e.w, "ravnix", "rev-parse", "main"))
	testing.expect_value(t, must_git(e.w, g.ravnix, "branch", "--format=%(refname:short)"), "main")
	testing.expect_value(t, pins(e.w), "1")
}

// A stop before the branch is checked out again leaves ravnix on it.
@(test)
resume_of_a_merge_still_on_the_branch :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.git.fails, Fail{prefix = "git checkout main"})
	expect_stop(t, e, "stopped at Merge", "cannot go back to main")
	expect_done(t, e)
	testing.expect_value(t, count(e.w, "gh pr merge"), 1)
	testing.expect_value(t, pins(e.w), "1")
}

// Whatever step fails once the tool has written a file: the checkouts are
// clean at the stop, and the next run goes through.
@(test)
a_stop_takes_back_what_the_tool_wrote :: proc(t: ^testing.T) {
	Case :: struct {
		fail: Fail,
		step: string,
		says: string,
	}
	cases := []Case {
		{{prefix = "git commit -m build(flake)"}, "Bump", "cannot commit flake.lock"},
		{{prefix = "nix build --no-link --print-out-paths .#checks.x86_64-linux.b-bench.measure"}, "Baselines", "the measurement of b-bench fails"},
		{{prefix = "install", skip = 1}, "Baselines", "cannot install tools/b/bench/baseline.json"},
		{{prefix = "git commit -m perf(tools)"}, "Baselines", "cannot commit the baselines"},
		{{prefix = "nix build --no-link .#nixosConfigurations.muninn"}, "Pin", "the pin was taken back; nix flake update ravnix brings it back"},
		{{prefix = "git show :flake.lock", skip = 1}, "Pin", "cannot read the staged flake.lock"},
		{{prefix = "git commit -m " + PIN_PREFIX}, "Pin", "cannot commit flake.lock in the private checkout"},
	}
	base := context.allocator
	for c in cases {
		context.allocator = base
		e := git_env(t)
		context.allocator = e.a
		g := e.w.git
		append(&g.fails, c.fail)
		expect_stop(t, e, join("stopped at ", c.step), c.says)
		testing.expectf(t, changes(e.w, g.ravnix) == "", "%s: ravnix has changes: %s", c.says, changes(e.w, g.ravnix))
		testing.expectf(t, changes(e.w, g.private) == "", "%s: private has changes: %s", c.says, changes(e.w, g.private))
		expect_done(t, e)
		testing.expect_value(t, pins(e.w), "1")
		testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.lock"), new_lock())
		testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:tools/b/bench/baseline.json"), `{"instructions": 2}`)
		context.allocator = base
		env_destroy(e)
	}
}

// Only what the tool wrote goes: an edit beside it stays.
@(test)
taking_back_leaves_other_edits :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	save_of(t, e, {step = .Pin})
	append(&g.during, During{prefix = "nix build", act = edit_huginn})
	append(&g.fails, Fail{prefix = "nix build"})
	expect_stop(t, e, "stopped at Pin", "the pin was taken back")
	testing.expect_value(t, changes(e.w, g.private), "M huginn.nix")
}

@(test)
failed_restore_is_named :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	save_of(t, e, {step = .Pin})
	append(&g.fails, Fail{prefix = "nix build"}, Fail{prefix = "git restore"})
	expect_stop(t, e, "huginn does not build on the pinned ravnix", join("cannot take back flake.lock in ", g.private))
	testing.expect(t, !strings.contains(output(e.w), "was taken back"), output(e.w))
}

@(test)
private_main_ahead_is_built_before_its_push :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	// Claude pinned and fixed the private flake during a stop.
	save_of(t, e, {step = .Pin})
	commit_file(e.w, g.private, "flake.lock", private_lock(must_git(e.w, g.ravnix, "rev-parse", "main")), "fix: pin and fix")
	before := remote_git(e.w, "private", "rev-parse", "main")
	append(&g.fails, Fail{prefix = "nix build --no-link .#nixosConfigurations.muninn"})
	expect_stop(t, e, "stopped at Pin", "muninn does not build")
	testing.expect(t, !strings.contains(output(e.w), "taken back"), output(e.w))
	testing.expect_value(t, remote_git(e.w, "private", "rev-parse", "main"), before)
	append(&e.w.lines, "y")
	expect_done(t, e)
	testing.expect_value(t, remote_git(e.w, "private", "rev-parse", "main"), must_git(e.w, g.private, "rev-parse", "main"))
	testing.expect(t, remote_git(e.w, "private", "rev-parse", "main") != before)
}

// Ctrl-C during the update must find the branch in the state.
@(test)
branch_is_saved_before_the_update :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	look :: proc(w: ^Fake_World) {
		st, found, _ := ru.load_state(w.git.root[:len(w.git.root) - len("/repos")])
		testing.expect(w.git.t, found)
		testing.expect_value(w.git.t, st.step, ru.Step.Bump)
		testing.expect_value(w.git.t, st.branch, TODAY_BRANCH)
	}
	append(&e.w.git.during, During{prefix = "nix flake update nixpkgs", act = look})
	expect_done(t, e)
	testing.expect(t, e.w.git.during[0].done)
}

@(test)
resume_goes_on_after_claude_committed_the_lock :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	save_of(t, e, {step = .Bump, branch = BUMP})
	must_git(e.w, g.ravnix, "checkout", "-q", "-b", BUMP)
	commit_file(e.w, g.ravnix, "flake.lock", new_lock(), "build(flake): bump by hand")
	expect_done(t, e)
	testing.expect_value(t, count(e.w, "git commit -m build(flake)"), 0)
	testing.expect_value(t, count(e.w, "gh pr merge"), 1)
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.lock"), new_lock())
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:tools/a/bench/baseline.json"), `{"instructions": 2}`)
}

@(test)
nothing_new_keeps_a_branch_with_commits :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	g.moves = false
	save_of(t, e, {step = .Bump, branch = BUMP})
	must_git(e.w, g.ravnix, "checkout", "-q", "-b", BUMP)
	commit_file(e.w, g.ravnix, "flake.nix", "{ fixed = true; }\n", "fix: something")
	expect_done(t, e)
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.nix"), "{ fixed = true; }")
}

@(test)
nothing_new_drops_an_empty_branch :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	g.moves = false
	expect_done(t, e)
	testing.expect(t, strings.contains(output(e.w), "nothing new"))
	testing.expect_value(t, must_git(e.w, g.ravnix, "branch", "--format=%(refname:short)"), "main")
	testing.expect_value(t, count(e.w, "gh"), 0)
	testing.expect_value(t, pins(e.w), "1")
}

@(test)
refused_first_run_is_no_resume :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	commit_file(e.w, g.private, "huginn.nix", "{ mine = true; }\n", "feat: not for the remote yet")
	for _ in 0 ..< 2 {
		expect_stop(t, e, "stopped at Preflight", "main is 1 commits ahead")
	}
	testing.expect_value(t, count(e.w, "git push"), 0)
	testing.expect_value(t, count(e.w, "nix"), 0)
}

// The tool may be killed while Claude, or the question, has the terminal:
// the state must say by then where a resume stands.
@(test)
refused_resume_keeps_its_step_on_disk :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	save_of(t, e, {step = .Merge, branch = BUMP})
	look :: proc(w: ^Fake_World) {
		st, _, _ := ru.load_state(w.git.root[:len(w.git.root) - len("/repos")])
		testing.expect_value(w.git.t, st.step, ru.Step.Merge)
		testing.expect_value(w.git.t, st.branch, BUMP)
	}
	append(&g.during, During{prefix = "claude", act = look})
	append(&e.w.lines, "2")
	expect_stop(t, e, "stopped at Preflight", "is on main, it must be on " + BUMP)
	testing.expect(t, g.during[0].done)
}

@(test)
claude_is_told_where_a_fix_goes :: proc(t: ^testing.T) {
	told :: proc(t: ^testing.T, e: ^Env, fail, yes: string, texts: ..string, loc := #caller_location) {
		append(&e.w.git.fails, Fail{prefix = fail})
		append(&e.w.lines, yes)
		expect_stop(t, e, "stopped at", loc = loc)
		prompt := e.w.calls[len(e.w.calls) - 1]
		testing.expect(t, strings.has_prefix(prompt, "claude "), prompt, loc = loc)
		for text in texts {
			testing.expectf(t, strings.contains(prompt, text), "%q is not in: %s", text, prompt, loc = loc)
		}
	}
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	ravnix := join("the ravnix checkout ", g.ravnix)
	private := join("the private checkout ", g.private)
	// Before the merge each fix has its own branch.
	told(t, e, "nix build --no-link --print-out-paths --override-input", "2", ravnix, private, "A fix in ravnix goes on the branch " + TODAY_BRANCH, "a fix in the private flake goes on its main")
	// Merged, but not yet back on main: the branch is spent.
	told(t, e, "git checkout main", "y", ravnix, private, "commit the fix on the main of the private flake", "ravnix's main takes no commit")
	testing.expect(t, !strings.contains(e.w.calls[len(e.w.calls) - 1], "goes on the branch"))
	// No branch any more.
	told(t, e, "nix build --no-link .#nixosConfigurations", "y", ravnix, private, "commit the fix on the main of the private flake", "ravnix's main takes no commit")
}

@(test)
commits_take_only_their_own_files :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	stage :: proc(w: ^Fake_World) {
		put(w, join(w.git.ravnix, "/notes.txt"), "mine\n")
		must_git(w, w.git.ravnix, "add", "notes.txt")
	}
	append(&g.during, During{prefix = "nix flake update nixpkgs", act = stage})
	expect_done(t, e)
	testing.expect_value(t, must_git(e.w, g.ravnix, "log", "--all", "--format=%s", "--", "notes.txt"), "")
	testing.expect_value(t, changes(e.w, g.ravnix), "A  notes.txt")
}

HOST_BUILD :: "nix build --no-link --print-out-paths --override-input"

// state_dir_of is the state directory of the run in w (git_env).
state_dir_of :: proc(w: ^Fake_World) -> string {
	return w.git.root[:len(w.git.root) - len("/repos")]
}

@(test)
goes_on_after_claude :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	fix :: proc(w: ^Fake_World) {
		commit_file(w, w.git.ravnix, "flake.nix", "{ fixed = true; }\n", "fix: what broke")
	}
	append(&g.fails, Fail{prefix = HOST_BUILD})
	append(&g.during, During{prefix = "claude", act = fix})
	append(&e.w.lines, "2", "y")
	expect_done(t, e)
	testing.expect_value(t, count(e.w, "claude"), 1)
	testing.expect_value(t, count_in(e.w, g.ravnix, "git symbolic-ref --short HEAD"), 2)
	testing.expect_value(t, count(e.w, "nix flake update nixpkgs"), 1)
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.nix"), "{ fixed = true; }")
	testing.expect_value(t, pins(e.w), "1")
	_, found, _ := ru.load_state(e.dir)
	testing.expect(t, !found)
}

// The private checkout is shared, so what leads there may be somebody else's:
// going on after a refused first run is refused again, as a new run would be.
@(test)
going_on_after_a_refused_first_run_pushes_nothing :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	edit_huginn(e.w)
	commit :: proc(w: ^Fake_World) {
		must_git(w, w.git.private, "commit", "-q", "-m", "feat: edit huginn", "--", "huginn.nix")
	}
	append(&e.w.git.during, During{prefix = "claude", act = commit})
	append(&e.w.lines, "y", "y", "n")
	expect_stop(t, e, "stopped at Preflight", "main is 1 commits ahead")
	testing.expect_value(t, count(e.w, "git push"), 0)
}

// A second yes drops the branch, it does not resume it.
@(test)
goes_on_with_a_failed_fresh :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	save_of(t, e, {step = .Merge, branch = BUMP})
	must_git(e.w, g.ravnix, "checkout", "-q", "-b", BUMP)
	commit_file(e.w, g.ravnix, "flake.nix", "{ old = true; }\n", "fix: of the last run")
	append(&g.fails, Fail{prefix = "git branch -D"})
	append(&e.w.lines, "y", "y", "y", "y")
	testing.expect_value(t, run_of(e, true), 0)
	out := output(e.w)
	testing.expect_value(t, strings.count(out, "Throw away"), 2)
	testing.expect(t, !strings.contains(out, "resuming"), out)
	testing.expect_value(t, count(e.w, "git branch -D"), 2)
	testing.expect_value(t, must_git(e.w, g.ravnix, "branch", "--format=%(refname:short)"), "main")
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.nix"), "{ }")
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:flake.lock"), new_lock())
}

// Claude may have committed on the branch since the first yes.
@(test)
going_on_after_a_failed_fresh_asks_again :: proc(t: ^testing.T) {
	e := waiting_env(t, HOUR)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	fix :: proc(w: ^Fake_World) {
		must_git(w, w.git.ravnix, "checkout", "-q", BUMP)
		commit_file(w, w.git.ravnix, "claude.nix", "{ }\n", "fix: by Claude")
		must_git(w, w.git.ravnix, "checkout", "-q", "main")
	}
	append(&g.fails, Fail{prefix = "git branch -D"})
	append(&g.during, During{prefix = "claude", act = fix})
	// Start over, Claude, go on, and no second start.
	append(&e.w.lines, "y", "y", "y", "n")
	testing.expect_value(t, run_of(e, true), 0)
	out := output(e.w)
	testing.expect_value(t, strings.count(out, "Throw away the branch " + BUMP), 2)
	testing.expect(t, strings.contains(out, "resuming at Merge on " + BUMP), out)
	testing.expect_value(t, count(e.w, "git branch -D"), 1)
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:claude.nix"), "{ }")
	testing.expect_value(t, remote_git(e.w, "ravnix", "show", "main:fix.nix"), "{ fixed = true; }")
	testing.expect_value(t, pins(e.w), "1")
}

// Nobody answered, so nobody chose the branch. Enter is an answer.
@(test)
end_of_input_at_the_second_fresh_question_ends_the_run :: proc(t: ^testing.T) {
	base := context.allocator
	for enter in ([]bool{false, true}) {
		context.allocator = base
		e := waiting_env(t, HOUR)
		context.allocator = e.a
		g := e.w.git
		append(&g.fails, Fail{prefix = "git branch -D"})
		append(&e.w.lines, "y", "y", "y")
		if enter {
			append(&e.w.lines, "")
		}
		before, _, _ := ru.load_state(e.dir)
		testing.expect_value(t, run_of(e, true), 0 if enter else 1)
		out := output(e.w)
		testing.expect_value(t, strings.count(out, "Throw away the branch " + BUMP), 2)
		testing.expect_value(t, strings.contains(out, "resuming at Merge on " + BUMP), enter)
		testing.expect_value(t, count(e.w, "gh pr merge"), 1 if enter else 0)
		if !enter {
			testing.expect_value(t, count(e.w, "git branch -D"), 1)
			testing.expect_value(t, must_git(e.w, g.ravnix, "rev-parse", BUMP), before.pushed_sha)
			st, found, _ := ru.load_state(e.dir)
			testing.expect(t, found)
			testing.expect_value(t, st.step, ru.Step.Merge)
			testing.expect_value(t, st.branch, BUMP)
			testing.expect_value(t, st.pushed_sha, before.pushed_sha)
		}
		context.allocator = base
		env_destroy(e)
	}
}

@(test)
the_lock_holds_between_two_passes :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	locked :: proc(w: ^Fake_World) {
		held, status := ru.take_run_lock(state_dir_of(w))
		testing.expect_value(w.git.t, status, 75)
		if held != nil {
			os.close(held)
		}
	}
	locked_with_claude :: proc(w: ^Fake_World) {
		locked(w)
		// The next pass begins with this command.
		append(&w.git.during, During{prefix = "git symbolic-ref", act = locked})
	}
	append(&g.fails, Fail{prefix = HOST_BUILD})
	append(&g.during, During{prefix = "claude", act = locked_with_claude})
	append(&e.w.lines, "2", "y")
	expect_done(t, e)
	testing.expect_value(t, len(g.during), 2)
	for d in g.during {
		testing.expectf(t, d.done, "%s did not run", d.prefix)
	}
}

// The clock of the fake world stands still: all passes begin in one second.
@(test)
each_pass_has_its_own_log :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.git.fails, Fail{prefix = HOST_BUILD}, Fail{prefix = HOST_BUILD})
	append(&e.w.lines, "2", "", "2", "")
	expect_done(t, e)
	testing.expect_value(t, count(e.w, "claude"), 2)
	told := make([dynamic]string)
	for c in e.w.calls {
		if !strings.has_prefix(c, "claude ") {
			continue
		}
		rest := c[strings.index(c, "Read the log ") + len("Read the log "):]
		append(&told, rest[:strings.index(rest, ",")])
	}
	if len(told) != 2 {
		return
	}
	testing.expect(t, told[0] != told[1], told[0])
	for path in told {
		text := read(e.w, path)
		testing.expect_value(t, strings.count(text, "it failed"), 1)
		testing.expect_value(t, strings.count(text, "(fetch, in "), 2)
	}
	files, err := os.read_all_directory_by_path(e.dir, e.a)
	testing.expect_value(t, err, nil)
	logs := 0
	for f in files {
		if strings.has_prefix(f.name, "run-") {
			logs += 1
		}
	}
	testing.expect_value(t, logs, 3)
}

@(test)
claude_is_told_to_leave_the_gate :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.git.fails, Fail{prefix = HOST_BUILD})
	append(&e.w.lines, "2")
	expect_stop(t, e, "stopped at Build")
	prompt := e.w.calls[len(e.w.calls) - 1]
	for text in ([]string{"Test only the checks that failed", "Do not run the full gate", "do not push", "tell the user to close this session"}) {
		testing.expectf(t, strings.contains(prompt, text), "%q is not in: %s", text, prompt)
	}
	testing.expect(t, !strings.contains(prompt, "ravnix-update again"), prompt)
}
