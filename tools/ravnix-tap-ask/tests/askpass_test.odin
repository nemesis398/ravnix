// The tests of the askpass mode: ssh-agent runs ravnix-tap-ask askpass PROMPT
// with SSH_ASKPASS_PROMPT=confirm before a signature by a key loaded with
// ssh-add -c, and signs only on exit 0. They use the system of ask_test.odin,
// with the agent running as alice.
package ravnix_tap_ask_tests

import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import tap ".."

// What ssh-agent's confirm_key asks, with the key's label in its comment.
PROMPT :: "Allow use of key git: GitHub and Forgejo?\nKey fingerprint SHA256:47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU."

askpass_fixture :: proc(t: ^testing.T, f: ^Fixture) {
	fixture(t, f)
	f.cfg.uid = UID
	// The agent knows nothing of PAM or sudo.
	f.cfg.user, f.cfg.tty, f.cfg.pam_type, f.cfg.parent = "", "", "", 0
}

// ask runs the askpass mode with the fake popup doing what script says.
ask :: proc(t: ^testing.T, f: ^Fixture, script: string, args: ..string) -> tap.Decision {
	set_case(t, f, script)
	return tap.askpass(f.cfg, args, "confirm", context.allocator)
}

prepare_ask :: proc(f: ^Fixture, args: ..string) -> tap.Request {
	return tap.prepare_askpass(f.cfg, args, "confirm", context.allocator)
}

popup_started :: proc(f: ^Fixture) -> bool {
	_, started := read(f, "fuzzel-stdin")
	return started
}

@(test)
askpass_finds_the_session_and_shows_the_prompt :: proc(t: ^testing.T) {
	f: Fixture
	askpass_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	// The test runner has no Wayland session in its environment; the
	// session is found in the system, as the agent's would be.
	req := prepare_ask(&f, PROMPT)
	testing.expect_value(t, req.skip, tap.Skip.None)
	testing.expect_value(t, req.user, "alice")
	testing.expect_value(t, req.uid, UID)
	testing.expect_value(t, req.gid, GID)
	testing.expect_value(t, req.home, "/home/alice")
	testing.expect_value(t, req.wayland, "wayland-1")
	testing.expect_value(t, req.runtime_dir, join(&f, "root/run/user/1000"))
	m := tap.askpass_message(req, context.allocator)
	testing.expectf(t, strings.has_prefix(m, "ssh-agent asks for a signature\n\n"), "%q", m)
	testing.expectf(t, strings.contains(m, "\n  Allow use of key git: GitHub and Forgejo?\n  Key fingerprint SHA256:47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU.\n\n"), "%q", m)
	testing.expectf(t, strings.has_suffix(m, "\nAllow, then touch the key. Deny, Esc or 30 s: no signature."), "%q", m)
}

@(test)
askpass_runs_fuzzel_as_itself_with_the_session_alone :: proc(t: ^testing.T) {
	f: Fixture
	askpass_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	req := prepare_ask(&f, PROMPT)
	command := tap.askpass_command(f.cfg, req, context.allocator)
	// The agent runs as the user already: no setpriv, which could not
	// clear the groups without root.
	testing.expect_value(t, command[0], f.cfg.fuzzel)
	for flag in ([]string{"--dmenu", "--index", "--only-match", "--no-sort", "--layer=overlay", "--namespace=ravnix-tap-ask", "--mesg-mode=wrap"}) {
		found := false
		for arg in command {
			found ||= arg == flag
		}
		testing.expect(t, found, flag)
	}
	for arg in command {
		testing.expectf(t, !strings.contains(arg, "setpriv") && !strings.has_prefix(arg, "--reuid"), "%q", arg)
	}
	testing.expect_value(t, command[len(command) - 1], strings.concatenate({"--mesg=", tap.askpass_message(req, context.allocator)}))
	env := tap.popup_env(f.cfg, req, context.allocator)
	testing.expect_value(t, len(env), 7)
	testing.expect_value(t, env[0], "WAYLAND_DISPLAY=wayland-1")
	testing.expect_value(t, env[1], strings.concatenate({"XDG_RUNTIME_DIR=", join(&f, "root/run/user/1000")}))
	testing.expect_value(t, env[2], "HOME=/home/alice")
	testing.expect_value(t, env[3], "USER=alice")
}

@(test)
askpass_allow_lets_the_agent_sign :: proc(t: ^testing.T) {
	f: Fixture
	askpass_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	d := ask(t, &f, "sleep 0.3; echo 1\n", PROMPT)
	testing.expect_value(t, d, tap.Decision{skip = .None, answer = .Allow})
	testing.expect(t, tap.allowed(d))
	stdin, _ := read(&f, "fuzzel-stdin")
	testing.expect_value(t, stdin, "Deny\nAllow\n")
	env, _ := read(&f, "fuzzel-env")
	testing.expect(t, strings.contains(env, "WAYLAND_DISPLAY=wayland-1\n"), env)
	testing.expect(t, !strings.contains(env, "TMPDIR"), env)
	args, _ := read(&f, "fuzzel-args")
	testing.expect(t, strings.contains(args, "\n  Allow use of key git: GitHub and Forgejo?\n"), args)
	_, through_setpriv := read(&f, "setpriv-args")
	testing.expect(t, !through_setpriv, "the popup ran through setpriv")
}

@(test)
askpass_every_other_answer_refuses :: proc(t: ^testing.T) {
	f: Fixture
	askpass_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	cases := []struct {
		script: string,
		answer: tap.Answer,
	} {
		{"sleep 0.3; echo 0\n", .Deny},
		// Esc, or focus lost.
		{"exit 1\n", .Deny},
		{"sleep 0.3; echo yes\n", .Failed},
		{"sleep 0.3; echo 1; exit 3\n", .Failed},
		{"sleep 0.3; head -c 10000 /dev/zero\n", .Failed},
		{"kill -9 $$\n", .Failed},
	}
	for c in cases {
		d := ask(t, &f, c.script, PROMPT)
		testing.expectf(t, d.answer == c.answer, "%q: %v, not %v", c.script, d.answer, c.answer)
		testing.expect(t, !tap.allowed(d), c.script)
	}
	// No answer in time: the popup is closed, and the agent does not sign.
	f.cfg.timeout = 500 * time.Millisecond
	start := time.tick_now()
	d := ask(t, &f, "exec sleep 30\n", PROMPT)
	elapsed := time.tick_since(start)
	testing.expect_value(t, d.answer, tap.Answer.Timeout)
	testing.expect(t, !tap.allowed(d))
	testing.expectf(t, elapsed < 5 * time.Second, "it took %v", elapsed)
	// A popup that does not start.
	f.cfg.fuzzel = join(&f, "bin/no-such-fuzzel")
	d = ask(t, &f, "sleep 0.3; echo 1\n", PROMPT)
	testing.expect_value(t, d.answer, tap.Answer.Failed)
	testing.expect(t, !tap.allowed(d))
}

@(test)
askpass_asks_again_after_a_too_quick_allow :: proc(t: ^testing.T) {
	f: Fixture
	askpass_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	again_cfg(&f)
	d := ask(t, &f, COUNT_POPUPS + "if [ $n = 1 ]; then " + QUICK + "; else " + READ + "; fi\n", PROMPT)
	testing.expect_value(t, d, tap.Decision{skip = .None, answer = .Allow})
	testing.expect_value(t, popups(&f), "2")
	first, _ := read(&f, "popup-1-args")
	second, _ := read(&f, "popup-2-args")
	testing.expect(t, strings.contains(first, "--mesg=ssh-agent asks for a signature\n\n  Allow use of key git"), first)
	testing.expect(t, strings.contains(second, "--mesg=" + AGAIN + "ssh-agent asks for a signature\n\n  Allow use of key git"), second)

	d = ask(t, &f, COUNT_POPUPS + QUICK + "\n", PROMPT)
	testing.expect_value(t, d.answer, tap.Answer.Too_Soon)
	testing.expect(t, !tap.allowed(d))
	testing.expect_value(t, popups(&f), "3")

	// A second popup that does not start refuses.
	d = ask(t, &f, COUNT_POPUPS + `rm "$dir/fuzzel"; ` + QUICK + "\n", PROMPT)
	testing.expect_value(t, d.answer, tap.Answer.Failed)
	testing.expect_value(t, popups(&f), "1")
}

@(test)
askpass_refuses_while_the_screen_is_locked :: proc(t: ^testing.T) {
	f: Fixture
	askpass_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	// Another user's lock screen does not count.
	make_proc(t, &f, 5000, 900, "swaylock", 1001)
	testing.expect_value(t, prepare_ask(&f, PROMPT).skip, tap.Skip.None)
	for name in ([]string{"swaylock", ".swaylock-wrapp"}) {
		make_proc(t, &f, 5001, 900, name, UID)
		d := ask(t, &f, "sleep 0.3; echo 1\n", PROMPT)
		testing.expect_value(t, d.skip, tap.Skip.Locked)
		testing.expect(t, !tap.allowed(d))
	}
	testing.expect(t, !popup_started(&f), "the popup ran")
}

@(test)
askpass_refuses_without_a_wayland_display :: proc(t: ^testing.T) {
	f: Fixture
	askpass_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	set_case(t, &f, "sleep 0.3; echo 1\n")
	// root's agent: root has no session of its own, and alice's is not
	// root's to ask on.
	f.cfg.uid = 0
	testing.expect_value(t, tap.askpass(f.cfg, {PROMPT}, "confirm", context.allocator).skip, tap.Skip.No_Session)
	// A uid that /etc/passwd does not know.
	f.cfg.uid = 1234
	testing.expect_value(t, tap.askpass(f.cfg, {PROMPT}, "confirm", context.allocator).skip, tap.Skip.No_User)
	f.cfg.uid = UID
	// The socket gone, then the session's Sway gone.
	testing.expect_value(t, os.remove(join(&f, "root/run/user/1000/wayland-1")), nil)
	testing.expect_value(t, tap.askpass(f.cfg, {PROMPT}, "confirm", context.allocator).skip, tap.Skip.No_Session)
	make_socket(t, join(&f, "root/run/user/1000/wayland-1"))
	testing.expect_value(t, prepare_ask(&f, PROMPT).skip, tap.Skip.None)
	testing.expect_value(t, os.remove_all(join(&f, "root/proc/900")), nil)
	d := tap.askpass(f.cfg, {PROMPT}, "confirm", context.allocator)
	testing.expect_value(t, d.skip, tap.Skip.No_Session)
	testing.expect(t, !tap.allowed(d))
	testing.expect(t, !popup_started(&f), "the popup ran")
}

@(test)
askpass_only_answers_a_confirm :: proc(t: ^testing.T) {
	f: Fixture
	askpass_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	set_case(t, &f, "sleep 0.3; echo 1\n")
	// A passphrase (no hint), ssh-agent's notice before a touch ("none"),
	// and near misses: no popup, and nothing that could pass for a
	// passphrase.
	for hint in ([]string{"", "none", "Confirm", "confirm ", "confirmed"}) {
		d := tap.askpass(f.cfg, {PROMPT}, hint, context.allocator)
		testing.expectf(t, d.skip == .Not_Confirm, "%q: %v", hint, d.skip)
		testing.expect(t, !tap.allowed(d), hint)
	}
	testing.expect(t, !popup_started(&f), "the popup ran")
}

@(test)
askpass_refuses_a_malformed_prompt :: proc(t: ^testing.T) {
	f: Fixture
	askpass_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	set_case(t, &f, "sleep 0.3; echo 1\n")
	cases := [][]string{{}, {PROMPT, PROMPT}, {""}, {"\n"}, {"  \t "}, {"\n\n\n"}, {"Allow use of key \xff\xfe?\nKey fingerprint SHA256:x."}, {"Allow use of key \xc3"}}
	for args in cases {
		d := tap.askpass(f.cfg, args, "confirm", context.allocator)
		testing.expectf(t, d.skip == .Bad_Prompt, "%q: %v", args, d.skip)
		testing.expect(t, !tap.allowed(d))
	}
	testing.expect(t, !popup_started(&f), "the popup ran")
}

@(test)
askpass_refuses_a_prompt_too_long_to_show_whole :: proc(t: ^testing.T) {
	f: Fixture
	askpass_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	set_case(t, &f, "sleep 0.3; echo 1\n")
	// One byte over, the most ssh-agent sends (its buffer is 1024), and a
	// comment that pads the fingerprint off the popup.
	too_long := []string {
		strings.repeat("a", tap.MAX_PROMPT + 1),
		strings.repeat("a", 1023),
		strings.concatenate({"Allow use of key git", strings.repeat("\n", tap.MAX_PROMPT_LINES), "?\nKey fingerprint SHA256:x."}),
	}
	for prompt in too_long {
		d := tap.askpass(f.cfg, {prompt}, "confirm", context.allocator)
		testing.expect_value(t, d.skip, tap.Skip.Too_Long)
		testing.expect(t, !tap.allowed(d))
	}
	testing.expect(t, !popup_started(&f), "the popup ran")
	// What just fits is shown: the bytes, and the lines.
	testing.expect_value(t, prepare_ask(&f, strings.repeat("a", tap.MAX_PROMPT)).skip, tap.Skip.None)
	lines := strings.repeat("line\n", tap.MAX_PROMPT_LINES)
	req := prepare_ask(&f, lines[:len(lines) - 1])
	testing.expect_value(t, req.skip, tap.Skip.None)
	testing.expect_value(t, len(req.prompt), tap.MAX_PROMPT_LINES)
}

@(test)
askpass_shows_the_prompt_safely :: proc(t: ^testing.T) {
	f: Fixture
	askpass_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	// Controls, a carriage return, bidi and zero-width characters become
	// "?"; other scripts stay; a trailing newline goes.
	req := prepare_ask(&f, "Allow use of key Grüße \x1b[2Jx\ry‮​?\nKey fingerprint SHA256:x.\n")
	testing.expect_value(t, req.skip, tap.Skip.None)
	testing.expect_value(t, len(req.prompt), 2)
	if len(req.prompt) == 2 {
		testing.expect_value(t, req.prompt[0], "Allow use of key Grüße ?[2Jx?y???")
		testing.expect_value(t, req.prompt[1], "Key fingerprint SHA256:x.")
	}
	// A comment cannot fake a line of the popup's own: every line of the
	// prompt is indented under the popup's flush-left lines.
	req = prepare_ask(&f, "Allow use of key x?\nKey fingerprint SHA256:x.\n\nAllow, then touch the key. Deny, Esc or 30 s: no signature.")
	m := tap.askpass_message(req, context.allocator)
	testing.expectf(t, strings.count(m, "\nAllow, then touch the key.") == 1, "%q", m)
	testing.expectf(t, strings.contains(m, "\n  Allow, then touch the key."), "%q", m)
}

@(test)
askpass_exits_1_on_bad_usage :: proc(t: ^testing.T) {
	// These refuse before anything of the system is read.
	testing.expect_value(t, tap.run_askpass({}, "confirm"), 1)
	testing.expect_value(t, tap.run_askpass({PROMPT, PROMPT}, "confirm"), 1)
	testing.expect_value(t, tap.run_askpass({PROMPT}, "none"), 1)
	testing.expect_value(t, tap.run_askpass({PROMPT}, ""), 1)
}
