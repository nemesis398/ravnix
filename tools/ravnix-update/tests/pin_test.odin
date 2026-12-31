// Step 6: pin the private flake on the merged ravnix.
package ravnix_update_tests

import "core:fmt"
import "core:strings"
import "core:testing"
import ru ".."

PIN_REV :: "1234567890abcdef1234567890abcdef12345678"
// No lock to compare in the fakes: the subject names no input.
PIN_SUBJECT :: "chore(flake): pin ravnix 1234567 of 2027-01-15"
OLD_PIN_REV :: "0123456789abcdef0123456789abcdef01234567"
BASE :: "base0000000000000000000000000000000000000"
// The private main in the fakes, and the push of it.
PRIVATE_TIP :: "tip0000000000000000000000000000000000000"
PIN_PUSH :: PUSH + PRIVATE_TIP + ":main"

pin_env :: proc(t: ^testing.T) -> ^Env {
	e := env_make(t)
	e.r.cfg.inputs = INPUTS[:]
	e.r.state.step = .Pin
	e.r.state.branch = ""
	w := e.w
	answer_at(w, PRIVATE, "git remote get-url origin", 0, "ssh://git@forge.example:2222/o/private.git\n")
	answer_at(w, PRIVATE, "git rev-parse origin/main", 0, BASE + "\n")
	answer_at(w, PRIVATE, "git rev-parse refs/heads/main", 0, PRIVATE_TIP + "\n")
	answer_at(w, PRIVATE, "git status --porcelain --untracked-files=no -- flake.lock", 0, " M flake.lock\n")
	answer_at(w, PRIVATE, "git rev-list --count origin/main..main", 0, "0\n")
	answer_at(w, PRIVATE, "git show :flake.lock", 0, fmt.aprintf(`{{"nodes":{{"root":{{"inputs":{{"ravnix":"ravnix"}}}},"ravnix":{{"locked":{{"lastModified":1765324800,"rev":"%s","type":"github"}}}}}},"root":"root","version":7}}`, PIN_REV, allocator = e.a))
	// The key is not held, so a line comes before each touch.
	answer_at(w, "", "ssh -O check -p 2222 git@forge.example", 255, "")
	return e
}

@(test)
pin_updates_builds_commits_pushes :: proc(t: ^testing.T) {
	e := pin_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.lines, "", "")
	testing.expect(t, ru.pin(&e.r))
	update := index_of(e.w, PRIVATE, "nix flake update ravnix")
	build_huginn := index_of(e.w, PRIVATE, "nix build --no-link .#nixosConfigurations.huginn.config.system.build.toplevel")
	build_muninn := index_of(e.w, PRIVATE, "nix build --no-link .#nixosConfigurations.muninn.config.system.build.toplevel")
	commit := index_of(e.w, PRIVATE, "git commit -m " + PIN_SUBJECT)
	push := index_of(e.w, PRIVATE, PIN_PUSH)
	testing.expect(t, update >= 0 && update < build_huginn && build_huginn < build_muninn && build_muninn < commit && commit < push)
	testing.expect_value(t, count(e.w, "git push"), 1)
	expect_asks(t, e.w, "nix flake update ravnix", true)
	expect_asks(t, e.w, "git commit", true)
	expect_asks(t, e.w, "git push", true)
	expect_asks(t, e.w, "nix build", false)
	testing.expect_value(t, count(e.w, "git reset"), 0)
	// No build carries an override: the pin locks the merged ravnix.
	for c in e.w.calls {
		testing.expect(t, !strings.contains(c, "--override-input"), c)
	}
	testing.expect(t, strings.contains(output(e.w), "Next: push of the pin on forge.example. Press Enter, then touch the key when it blinks: "))
	testing.expect_value(t, len(e.w.lines), 0)
}

@(test)
pin_nothing_to_pin :: proc(t: ^testing.T) {
	e := pin_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	answer_at(e.w, PRIVATE, "git status --porcelain --untracked-files=no -- flake.lock", 0, "")
	append(&e.w.lines, "")
	testing.expect(t, ru.pin(&e.r))
	testing.expect_value(t, count(e.w, "git commit"), 0)
	testing.expect_value(t, count(e.w, "git push"), 0)
	testing.expect_value(t, count(e.w, "nix build"), 0)
	testing.expect(t, strings.contains(output(e.w), "already pins"))
}

// refuse_first_push makes the first push fail as a remote does that has
// moved on, and sets what the pin commit looks like to the checks.
refuse_push :: proc(e: ^Env, ours: bool) {
	w := e.w
	answer_at(w, PRIVATE, PIN_PUSH, 1, "", " ! [rejected]        main -> main (fetch first)\n")
	subject := PIN_SUBJECT if ours else "fix(huginn): something Claude did"
	parent := BASE if ours else "other00000000000000000000000000000000000"
	answer_at(w, PRIVATE, "git log -1 --format=%s%n%P", 0, fmt.aprintf("%s\n%s\n", subject, parent, allocator = e.a))
}

@(test)
pin_retries_once_after_non_fast_forward :: proc(t: ^testing.T) {
	e := pin_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	refuse_push(e, true)
	append(&e.w.lines, "", "", "", "", "")
	// The fake refuses every push, so the second refusal is the stop.
	testing.expect(t, !ru.pin(&e.r))
	testing.expect_value(t, count(e.w, "git push"), 2)
	testing.expect_value(t, count(e.w, "git reset --keep origin/main"), 2)
	testing.expect_value(t, count(e.w, "git commit -m " + PIN_SUBJECT), 2)
	reset := index_of(e.w, PRIVATE, "git reset --keep origin/main")
	fetch := index_of(e.w, PRIVATE, "git fetch origin")
	ff := index_of(e.w, PRIVATE, "git merge --ff-only origin/main")
	testing.expect(t, index_of(e.w, PRIVATE, "git push") < reset && reset < fetch && fetch < ff)
	testing.expect_value(t, e.r.state.step, ru.Step.Pin)
}

@(test)
pin_never_resets_a_foreign_commit :: proc(t: ^testing.T) {
	e := pin_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	refuse_push(e, false)
	append(&e.w.lines, "", "", "n")
	testing.expect(t, !ru.pin(&e.r))
	testing.expect_value(t, count(e.w, "git reset"), 0)
	testing.expect_value(t, count(e.w, "git push"), 1)
	testing.expect(t, strings.contains(output(e.w), "not the pin commit"))
}

@(test)
pin_pushes_a_private_main_that_is_ahead :: proc(t: ^testing.T) {
	// The lock pins this ravnix already, but Claude committed a fix on the
	// private main during a stop: it goes to the remote, after its key line.
	e := pin_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	answer_at(e.w, PRIVATE, "git status --porcelain --untracked-files=no -- flake.lock", 0, "")
	answer_at(e.w, PRIVATE, "git rev-list --count origin/main..main", 0, "1\n")
	append(&e.w.lines, "", "")
	testing.expect(t, ru.pin(&e.r))
	testing.expect_value(t, count(e.w, "git commit"), 0)
	testing.expect_value(t, count(e.w, PIN_PUSH), 1)
	line := trace_index(e.w, "Next: push of the private main on forge.example")
	testing.expect(t, line >= 0 && line < trace_index(e.w, "$ " + PIN_PUSH))
	testing.expect_value(t, len(e.w.lines), 0)
}

@(test)
pin_ahead_push_refused_is_a_stop :: proc(t: ^testing.T) {
	e := pin_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	answer_at(e.w, PRIVATE, "git status --porcelain --untracked-files=no -- flake.lock", 0, "")
	answer_at(e.w, PRIVATE, "git rev-list --count origin/main..main", 0, "1\n")
	answer_at(e.w, PRIVATE, PIN_PUSH, 1, "", " ! [rejected]        main -> main (fetch first)\n")
	append(&e.w.lines, "", "", "n")
	testing.expect(t, !ru.pin(&e.r))
	testing.expect_value(t, count(e.w, "git reset"), 0)
	testing.expect_value(t, count(e.w, "claude"), 0)
}

@(test)
pin_second_push_goes_through :: proc(t: ^testing.T) {
	e := pin_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	refuse_push(e, true)
	answer_seq(e.w, PRIVATE, PIN_PUSH, answer(e.w, 1, "", " ! [rejected]        main -> main (fetch first)\n"), answer(e.w, 0, "", ""))
	append(&e.w.lines, "", "", "", "", "")
	testing.expect(t, ru.pin(&e.r))
	testing.expect_value(t, count(e.w, PIN_PUSH), 2)
	testing.expect_value(t, count(e.w, "git reset --keep origin/main"), 1)
	testing.expect_value(t, count(e.w, "git commit -m " + PIN_SUBJECT), 2)
	testing.expect(t, !strings.contains(output(e.w), "stopped"))
}

// pin_lock is the private flake.lock that pins ravnix at rev.
pin_lock :: proc(rev: string) -> string {
	return fmt.aprintf(`{{"nodes":{{"root":{{"inputs":{{"ravnix":"ravnix"}}}},"ravnix":{{"locked":{{"lastModified":1765324800,"rev":"%s","type":"github"}}}}}},"root":"root","version":7}}`, rev)
}

@(test)
pin_subject_names_moved_inputs_only :: proc(t: ^testing.T) {
	e := pin_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.lines, "", "")
	answer_at(e.w, PRIVATE, "git show HEAD:flake.lock", 0, pin_lock(OLD_PIN_REV))
	answer_at(e.w, RAVNIX, "git show " + OLD_PIN_REV + ":flake.lock", 0, old_lock())
	answer_at(e.w, RAVNIX, "git show " + PIN_REV + ":flake.lock", 0, disko_only_lock())
	testing.expect(t, ru.pin(&e.r))
	testing.expect_value(t, count_in(e.w, PRIVATE, "git commit -m chore(flake): pin ravnix 1234567, disko of 2027-01-15"), 1)

	// Both locks the same: no input is named.
	f := pin_env(t)
	defer env_destroy(f)
	context.allocator = f.a
	append(&f.w.lines, "", "")
	answer_at(f.w, PRIVATE, "git show HEAD:flake.lock", 0, pin_lock(OLD_PIN_REV))
	answer_at(f.w, RAVNIX, "git show " + OLD_PIN_REV + ":flake.lock", 0, old_lock())
	answer_at(f.w, RAVNIX, "git show " + PIN_REV + ":flake.lock", 0, old_lock())
	testing.expect(t, ru.pin(&f.r))
	testing.expect_value(t, count_in(f.w, PRIVATE, "git commit -m chore(flake): pin ravnix 1234567 of 2027-01-15"), 1)

	// A revision that is not in the checkout: no input is named.
	g := pin_env(t)
	defer env_destroy(g)
	context.allocator = g.a
	append(&g.w.lines, "", "")
	answer_at(g.w, PRIVATE, "git show HEAD:flake.lock", 0, pin_lock(OLD_PIN_REV))
	answer_at(g.w, RAVNIX, "git show " + OLD_PIN_REV + ":flake.lock", 128, "", "fatal: bad object\n")
	answer_at(g.w, RAVNIX, "git show " + PIN_REV + ":flake.lock", 0, old_lock())
	testing.expect(t, ru.pin(&g.r))
	testing.expect_value(t, count_in(g.w, PRIVATE, "git commit -m chore(flake): pin ravnix 1234567 of 2027-01-15"), 1)
}

@(rodata)
ONLY_NIXPKGS := [?]string{"nixpkgs"}

@(test)
pin_subject_leaves_out_inputs_that_are_not_configured :: proc(t: ^testing.T) {
	// disko moved in ravnix, but this run does not bump it.
	e := pin_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	e.r.cfg.inputs = ONLY_NIXPKGS[:]
	append(&e.w.lines, "", "")
	answer_at(e.w, PRIVATE, "git show HEAD:flake.lock", 0, pin_lock(OLD_PIN_REV))
	answer_at(e.w, RAVNIX, "git show " + OLD_PIN_REV + ":flake.lock", 0, old_lock())
	answer_at(e.w, RAVNIX, "git show " + PIN_REV + ":flake.lock", 0, disko_only_lock())
	testing.expect(t, ru.pin(&e.r))
	testing.expect_value(t, count_in(e.w, PRIVATE, "git commit -m chore(flake): pin ravnix 1234567 of 2027-01-15"), 1)
}

@(test)
pin_says_how_many_commits_it_pushed :: proc(t: ^testing.T) {
	for n, i in ([2]string{"1", "3"}) {
		e := live_env(t, 0)
		defer env_destroy(e)
		context.allocator = e.a
		e.r.cfg = {ravnix_checkout = RAVNIX, private_checkout = PRIVATE, hosts = HOSTS[:], inputs = INPUTS[:]}
		w := e.w
		answer_at(w, PRIVATE, "git remote get-url origin", 0, "ssh://git@forge.example:2222/o/private.git\n")
		answer_at(w, PRIVATE, "git rev-parse origin/main", 0, BASE + "\n")
	answer_at(w, PRIVATE, "git rev-parse refs/heads/main", 0, PRIVATE_TIP + "\n")
		answer_at(w, PRIVATE, "git status --porcelain --untracked-files=no -- flake.lock", 0, "")
		answer_at(w, PRIVATE, "git rev-list --count origin/main..main", 0, fmt.aprintf("%s\n", n))
		answer_at(w, "", "ssh -O check -p 2222 git@forge.example", 255, "")
		append(&w.lines, "", "")
		ru.progress_begin(&e.r, .Pin, "pinning")
		testing.expect(t, ru.pin(&e.r))
		want := "1 commit pushed" if i == 0 else "3 commits pushed"
		testing.expect(t, strings.contains(output(w), want), output(w))
		testing.expect(t, !strings.contains(output(w), "nothing to pin"), output(w))
	}
	// Nothing ahead and nothing moved: nothing to pin.
	f := live_env(t, 0)
	defer env_destroy(f)
	context.allocator = f.a
	f.r.cfg = {ravnix_checkout = RAVNIX, private_checkout = PRIVATE, hosts = HOSTS[:], inputs = INPUTS[:]}
	answer_at(f.w, PRIVATE, "git remote get-url origin", 0, "ssh://git@forge.example:2222/o/private.git\n")
	answer_at(f.w, PRIVATE, "git rev-parse origin/main", 0, BASE + "\n")
	answer_at(f.w, PRIVATE, "git status --porcelain --untracked-files=no -- flake.lock", 0, "")
	answer_at(f.w, PRIVATE, "git rev-list --count origin/main..main", 0, "0\n")
	ru.progress_begin(&f.r, .Pin, "pinning")
	testing.expect(t, ru.pin(&f.r))
	testing.expect(t, strings.contains(output(f.w), "nothing to pin"), output(f.w))
}
