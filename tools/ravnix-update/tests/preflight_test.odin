// Preflight of both checkouts, and the key lines before each touch.
package ravnix_update_tests

import "core:strings"
import "core:testing"
import ru ".."

RAVNIX :: "/src/ravnix"
PRIVATE :: "/src/private"
BUMP :: "chore/bump-inputs-2026-12-11"

// clean_checkouts makes both checkouts clean, on main and level with their
// remotes, which are reached over SSH.
clean_checkouts :: proc(w: ^Fake_World) {
	for dir in ([]string{RAVNIX, PRIVATE}) {
		answer_at(w, dir, "git symbolic-ref --short HEAD", 0, "main\n")
		answer_at(w, dir, "git status --porcelain --untracked-files=no", 0, "")
		answer_at(w, dir, "git rev-list --left-right --count main...origin/main", 0, "0\t0\n")
	}
	answer_at(w, RAVNIX, "git remote get-url origin", 0, "git@github.com:o/ravnix.git\n")
	answer_at(w, PRIVATE, "git remote get-url origin", 0, "ssh://git@forge.example:2222/o/private.git\n")
}

@(test)
ssh_host_of_forms :: proc(t: ^testing.T) {
	testing.expect_value(t, ru.ssh_host_of("git@github.com:o/r.git"), "github.com")
	testing.expect_value(t, ru.ssh_host_of("ssh://git@host:2222/o/r.git"), "host")
	testing.expect_value(t, ru.ssh_host_of("ssh://host/o/r.git"), "host")
	testing.expect_value(t, ru.ssh_host_of("https://github.com/o/r.git"), "")
	testing.expect_value(t, ru.ssh_host_of("/srv/git/r.git"), "")
	testing.expect_value(t, ru.ssh_host_of("file:///srv/git/r.git"), "")
}

@(test)
key_line_skipped_while_master_holds :: proc(t: ^testing.T) {
	e := env_make(t)
	defer env_destroy(e)
	context.allocator = e.a
	append(&e.w.lines, "")
	ru.key_line(&e.r, "fetch of the ravnix checkout", "git@github.com:o/r.git")
	testing.expect_value(t, count(e.w, "ssh -O check git@github.com"), 1)
	// The port of the URL is the port of the check, as git's connection has it.
	ru.key_line(&e.r, "fetch of the private checkout", "ssh://git@example.org:2222/o/r.git")
	testing.expect_value(t, count(e.w, "ssh -O check -p 2222 git@example.org"), 1)
	// A URL without a user is checked without one.
	ru.key_line(&e.r, "fetch of the private checkout", "ssh://example.org/o/r.git")
	testing.expect_value(t, count(e.w, "ssh -O check example.org"), 1)
	ru.key_line(&e.r, "fetch of the private checkout", "example.org:o/r.git")
	testing.expect_value(t, count(e.w, "ssh -O check example.org"), 2)
	testing.expect(t, !strings.contains(output(e.w), "Next:"))
	testing.expect_value(t, len(e.w.lines), 1)
	// No host is no key: nothing is checked or asked.
	ru.key_line(&e.r, "fetch of the ravnix checkout", "https://github.com/o/r.git")
	testing.expect_value(t, len(e.w.calls), 4)
}

@(test)
key_line_waits_for_enter :: proc(t: ^testing.T) {
	e := env_make(t)
	defer env_destroy(e)
	context.allocator = e.a
	e.w.answers["ssh"] = answer(e.w, 255, "", "Control socket connect: No such file or directory\n")
	append(&e.w.lines, "")
	ru.key_line(&e.r, "fetch of the ravnix checkout", "git@github.com:o/r.git")
	testing.expect(t, strings.contains(output(e.w), "Next: fetch of the ravnix checkout on github.com. Press Enter, then touch the key when it blinks: "))
	testing.expect_value(t, len(e.w.lines), 0)
}

@(test)
preflight_passes_clean_checkouts :: proc(t: ^testing.T) {
	e := env_make(t)
	defer env_destroy(e)
	context.allocator = e.a
	e.r.state.branch = ""
	clean_checkouts(e.w)
	testing.expect(t, ru.preflight(&e.r, false))
	testing.expect_value(t, count_in(e.w, RAVNIX, "git fetch origin"), 1)
	testing.expect_value(t, count_in(e.w, PRIVATE, "git fetch origin"), 1)
	testing.expect_value(t, count(e.w, "ssh -O check git@github.com"), 1)
	testing.expect_value(t, count(e.w, "ssh -O check -p 2222 git@forge.example"), 1)
	testing.expect_value(t, count(e.w, "git merge"), 0)
}

@(test)
preflight_refuses_dirty_or_off_main :: proc(t: ^testing.T) {
	Case :: struct {
		dir, line, stdout, want: string,
	}
	cases := []Case {
		{RAVNIX, "git status --porcelain --untracked-files=no", " M flake.nix\n M lib/odin.nix\n", "lib/odin.nix"},
		{PRIVATE, "git status --porcelain --untracked-files=no", "M  huginn.nix\n", "huginn.nix"},
		{RAVNIX, "git symbolic-ref --short HEAD", "feat/other\n", "feat/other"},
		{PRIVATE, "git symbolic-ref --short HEAD", "wip\n", "wip"},
	}
	base := context.allocator
	for c in cases {
		context.allocator = base
		e := env_make(t)
		context.allocator = e.a
		e.r.state.branch = ""
		clean_checkouts(e.w)
		answer_at(e.w, c.dir, c.line, 0, c.stdout)
		append(&e.w.lines, "n")
		testing.expectf(t, !ru.preflight(&e.r, false), "%s %s passed", c.dir, c.stdout)
		out := output(e.w)
		testing.expectf(t, strings.contains(out, c.dir), "the stop does not name %s: %s", c.dir, out)
		testing.expectf(t, strings.contains(out, c.want), "the stop does not name %s: %s", c.want, out)
		testing.expect(t, strings.contains(out, "stopped at Preflight"))
		testing.expectf(t, count(e.w, "git fetch") == 0, "fetched before refusing %s", c.dir)
		testing.expect_value(t, count(e.w, "claude"), 0)
		context.allocator = base
		env_destroy(e)
	}
}

// A detached HEAD is no branch either.
@(test)
preflight_refuses_detached_head :: proc(t: ^testing.T) {
	e := env_make(t)
	defer env_destroy(e)
	context.allocator = e.a
	e.r.state.branch = ""
	clean_checkouts(e.w)
	answer_at(e.w, RAVNIX, "git symbolic-ref --short HEAD", 128, "", "fatal: ref HEAD is not a symbolic ref\n")
	append(&e.w.lines, "n")
	testing.expect(t, !ru.preflight(&e.r, false))
	testing.expect_value(t, count(e.w, "git fetch"), 0)
}

@(test)
preflight_fast_forwards_main :: proc(t: ^testing.T) {
	e := env_make(t)
	defer env_destroy(e)
	context.allocator = e.a
	e.r.state.branch = ""
	clean_checkouts(e.w)
	answer_at(e.w, RAVNIX, "git rev-list --left-right --count main...origin/main", 0, "0\t3\n")
	testing.expect(t, ru.preflight(&e.r, false))
	testing.expect_value(t, count_in(e.w, RAVNIX, "git merge --ff-only origin/main"), 1)
	testing.expect_value(t, count_in(e.w, PRIVATE, "git merge"), 0)
	// A main that went its own way cannot be fast-forwarded.
	f := env_make(t)
	defer env_destroy(f)
	context.allocator = f.a
	f.r.state.branch = ""
	clean_checkouts(f.w)
	answer_at(f.w, RAVNIX, "git rev-list --left-right --count main...origin/main", 0, "1\t3\n")
	append(&f.w.lines, "n")
	testing.expect(t, !ru.preflight(&f.r, true))
	testing.expect_value(t, count(f.w, "git merge"), 0)
}

@(test)
preflight_accepts_private_ahead_on_resume :: proc(t: ^testing.T) {
	base := context.allocator
	for resuming in ([]bool{true, false}) {
		context.allocator = base
		e := env_make(t)
		context.allocator = e.a
		e.r.state.branch = ""
		clean_checkouts(e.w)
		answer_at(e.w, PRIVATE, "git rev-list --left-right --count main...origin/main", 0, "2\t0\n")
		append(&e.w.lines, "n")
		testing.expect_value(t, ru.preflight(&e.r, resuming), resuming)
		testing.expect_value(t, count(e.w, "git merge"), 0)
		if !resuming {
			testing.expect(t, strings.contains(output(e.w), PRIVATE))
		}
		context.allocator = base
		env_destroy(e)
	}
}

@(test)
preflight_resume_on_bump_branch :: proc(t: ^testing.T) {
	e := env_make(t)
	defer env_destroy(e)
	context.allocator = e.a
	e.r.state.branch = BUMP
	clean_checkouts(e.w)
	answer_at(e.w, RAVNIX, "git symbolic-ref --short HEAD", 0, BUMP + "\n")
	// main moved on the remote; the bump branch stays as it is.
	answer_at(e.w, RAVNIX, "git rev-list --left-right --count main...origin/main", 0, "0\t2\n")
	testing.expect(t, ru.preflight(&e.r, true))
	testing.expect_value(t, count_in(e.w, RAVNIX, "git merge"), 0)
	testing.expect_value(t, count_in(e.w, RAVNIX, "git fetch origin"), 1)
	// On main instead of the bump branch is a stop.
	f := env_make(t)
	defer env_destroy(f)
	context.allocator = f.a
	f.r.state.branch = BUMP
	clean_checkouts(f.w)
	append(&f.w.lines, "n")
	testing.expect(t, !ru.preflight(&f.r, true))
	testing.expect(t, strings.contains(output(f.w), BUMP))
	testing.expect_value(t, count(f.w, "git fetch"), 0)
}
