// The whole run on real repositories (git_world.odin): what a stop leaves
// in the two checkouts, and that the next run goes on from there.
package ravnix_update_tests

import "core:fmt"
import "core:strings"
import "core:testing"
import ru ".."

PIN_PREFIX :: "chore(flake): pin ravnix"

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

// What is edited beside a lock that did not move is no pin.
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
// Only what the tool wrote goes: an edit beside it stays.
// Ctrl-C during the update must find the branch in the state.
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
	append(&e.w.lines, "y")
	expect_stop(t, e, "stopped at Preflight", "is on main, it must be on " + BUMP)
	testing.expect(t, g.during[0].done)
}
