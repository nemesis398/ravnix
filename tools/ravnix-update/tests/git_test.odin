// The whole run on real repositories (git_world.odin): what a stop leaves
// in the two checkouts, and that the next run goes on from there.
package ravnix_update_tests

import "core:fmt"
import "core:strings"
import "core:testing"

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
// A stop before the branch is checked out again leaves ravnix on it.
// Whatever step fails once the tool has written a file: the checkouts are
// clean at the stop, and the next run goes through.
// Only what the tool wrote goes: an edit beside it stays.
// Ctrl-C during the update must find the branch in the state.
// The tool may be killed while Claude, or the question, has the terminal:
// the state must say by then where a resume stands.
