// Before each signed commit the signing key is looked for in the SSH agent,
// and a locked vault is unlocked.
package ravnix_update_tests

import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"
import ru ".."

KEY :: "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIexample"
OTHER_KEY :: "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIother other\n"
UNLOCK_LINE :: "Next: unlock the vault for the signature. Press Enter, then type the master password"

@(rodata)
UNLOCK := [?]string{"rbw", "unlock"}

// signing makes the checkout dir sign with key over SSH.
signing :: proc(e: ^Env, dir: string, key := "key::" + KEY) {
	e.r.cfg.unlock_command = UNLOCK[:]
	answer_at(e.w, dir, "git config --type=bool --get commit.gpgsign", 0, "true\n")
	answer_at(e.w, dir, "git config --get gpg.format", 0, "ssh\n")
	answer_at(e.w, dir, "git config --type=path --get user.signingkey", 0, strings.concatenate({key, "\n"}, e.a))
}

// locked_until_unlocked answers that the agent holds the key from the second
// look on.
locked_until_unlocked :: proc(e: ^Env) {
	answer_seq(e.w, "", "ssh-add -L", answer(e.w, 1, "The agent has no identities.\n", ""), answer(e.w, 0, KEY + " alice\n", ""))
}

signing_bump :: proc(t: ^testing.T) -> ^Env {
	e := bump_env(t)
	context.allocator = e.a
	answer_at(e.w, RAVNIX, "git show HEAD:flake.lock", 0, old_lock())
	answer_at(e.w, RAVNIX, "git show :flake.lock", 0, new_lock())
	signing(e, RAVNIX)
	return e
}

@(test)
an_available_key_asks_nothing :: proc(t: ^testing.T) {
	e := signing_bump(t)
	defer env_destroy(e)
	context.allocator = e.a
	answer_at(e.w, "", "ssh-add -L", 0, OTHER_KEY + KEY + " alice\n")
	testing.expect(t, ru.bump(&e.r))
	testing.expect_value(t, count(e.w, "ssh-add -L"), 1)
	testing.expect_value(t, count(e.w, "rbw"), 0)
	testing.expect_value(t, count(e.w, "git commit"), 1)
	testing.expect(t, !strings.contains(output(e.w), UNLOCK_LINE), output(e.w))
}

@(test)
a_locked_vault_is_unlocked_before_the_commit :: proc(t: ^testing.T) {
	e := signing_bump(t)
	defer env_destroy(e)
	context.allocator = e.a
	// The key as a public key file, relative to the checkout or not.
	pub := filepath.join({e.dir, "signing.pub"}, e.a) or_else ""
	testing.expect(t, os.write_entire_file(pub, KEY + " alice\n") == nil)
	signing(e, RAVNIX, pub)
	locked_until_unlocked(e)
	append(&e.w.lines, "")
	testing.expect(t, ru.bump(&e.r))
	add := index_of(e.w, RAVNIX, "git add flake.lock")
	unlock := index_of(e.w, RAVNIX, "rbw unlock")
	commit := index_of(e.w, RAVNIX, "git commit")
	testing.expect(t, add >= 0 && add < unlock && unlock < commit)
	expect_asks(t, e.w, "rbw unlock", true)
	testing.expect(t, strings.contains(output(e.w), UNLOCK_LINE), output(e.w))
	testing.expect_value(t, count(e.w, "ssh-add -L"), 2)
	testing.expect_value(t, len(e.w.lines), 0)
}

@(test)
a_key_still_missing_stops_before_the_commit :: proc(t: ^testing.T) {
	base := context.allocator
	// The unlock that does not help, the end of input at its line, and no
	// unlock command.
	for way in 0 ..< 3 {
		context.allocator = base
		e := signing_bump(t)
		context.allocator = e.a
		answer_at(e.w, "", "ssh-add -L", 0, OTHER_KEY)
		if way == 0 {
			append(&e.w.lines, "", "n")
		}
		if way == 2 {
			e.r.cfg.unlock_command = {}
		}
		testing.expect(t, !ru.bump(&e.r))
		testing.expect_value(t, count(e.w, "git commit"), 0)
		testing.expect_value(t, count(e.w, "rbw unlock"), 1 if way == 0 else 0)
		testing.expect_value(t, strings.contains(output(e.w), UNLOCK_LINE), way != 2)
		testing.expect_value(t, count_in(e.w, RAVNIX, "git restore --staged --worktree --source=HEAD -- flake.lock"), 1)
		testing.expect(t, strings.contains(output(e.w), "stopped at Bump: the signing key is not in the SSH agent"), output(e.w))
		testing.expect(t, strings.contains(output(e.w), "ai-unlock"), output(e.w))
		context.allocator = base
		env_destroy(e)
	}
}

@(test)
an_unsigned_checkout_is_not_asked :: proc(t: ^testing.T) {
	base := context.allocator
	for openpgp in ([]bool{false, true}) {
		context.allocator = base
		e := signing_bump(t)
		context.allocator = e.a
		if openpgp {
			answer_at(e.w, RAVNIX, "git config --get gpg.format", 1, "")
		} else {
			answer_at(e.w, RAVNIX, "git config --type=bool --get commit.gpgsign", 0, "false\n")
		}
		testing.expect(t, ru.bump(&e.r))
		testing.expect_value(t, count(e.w, "ssh-add"), 0)
		testing.expect_value(t, count(e.w, "rbw"), 0)
		testing.expect_value(t, count(e.w, "git commit"), 1)
		context.allocator = base
		env_destroy(e)
	}
}

@(test)
the_pin_after_a_long_gate_asks_again :: proc(t: ^testing.T) {
	e := pin_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	signing(e, PRIVATE)
	locked_until_unlocked(e)
	e.w.clock = time.time_add(e.w.clock, 90 * time.Minute)
	append(&e.w.lines, "", "", "")
	testing.expect(t, ru.pin(&e.r))
	unlock := index_of(e.w, PRIVATE, "rbw unlock")
	build := index_of(e.w, PRIVATE, "nix build --no-link .#nixosConfigurations.muninn")
	commit := index_of(e.w, PRIVATE, "git commit")
	testing.expect(t, build >= 0 && build < unlock && unlock < commit)
	testing.expect(t, count(e.w, "notify-send") > 0)
}

// expect_writing wants the state on disk to name exactly these files as the
// ones the tool is writing.
expect_writing :: proc(w: ^Fake_World, files: ..string, loc := #caller_location) {
	st, _, _ := ru.load_state(state_dir_of(w))
	testing.expectf(w.git.t, slice.equal(st.writing, files), "writing is %v, want %v", st.writing, files, loc = loc)
}

@(test)
the_mark_goes_with_the_commit :: proc(t: ^testing.T) {
	e := git_env(t)
	defer env_destroy(e)
	context.allocator = e.a
	g := e.w.git
	lock :: proc(w: ^Fake_World) {
		expect_writing(w, "flake.lock")
	}
	none :: proc(w: ^Fake_World) {
		expect_writing(w)
	}
	first :: proc(w: ^Fake_World) {
		expect_writing(w, "tools/a/bench/baseline.json")
	}
	both :: proc(w: ^Fake_World) {
		expect_writing(w, "tools/a/bench/baseline.json", "tools/b/bench/baseline.json")
	}
	append(
		&g.during,
		During{prefix = "nix flake update nixpkgs", act = lock},
		During{prefix = "git commit -m build(flake)", act = lock},
		During{prefix = "nix eval .#checks", act = none},
		During{prefix = "install -m 644", act = first},
		During{prefix = "git commit -m perf(tools)", act = both},
		During{prefix = "git push -u origin", act = none},
		During{prefix = "nix flake update ravnix", act = lock},
		During{prefix = "git push origin main", act = none},
	)
	expect_done(t, e)
	for d in g.during {
		testing.expectf(t, d.done, "%q never ran", d.prefix)
	}
}

// What a stop takes back needs no taking back at the resume.
@(test)
the_mark_goes_with_what_a_stop_takes_back :: proc(t: ^testing.T) {
	e := signing_bump(t)
	defer env_destroy(e)
	context.allocator = e.a
	answer_at(e.w, "", "ssh-add -L", 0, OTHER_KEY)
	testing.expect(t, !ru.bump(&e.r))
	st, _, _ := ru.load_state(e.dir)
	testing.expect_value(t, len(st.writing), 0)
}
