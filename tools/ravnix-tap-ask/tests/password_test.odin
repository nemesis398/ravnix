// The tests of the askpass mode's password: for a key whose comment starts
// with "ravnix-password: ", the popup asks for the user's password, which
// the PAM service ravnix-sudo-muninn checks. PAM is the fake below, which
// knows one password and records each check; one test runs the real one.
package ravnix_tap_ask_tests

import "core:mem/virtual"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sys/linux"
import "core:testing"
import "core:time"
import tap ".."

// What ssh-agent asks for the password key, as the loader names it.
PW_PROMPT :: "Allow use of key ravnix-password: sudo on muninn (password)?\nKey fingerprint SHA256:47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU."
PASSWORD :: "correct horse battery"
RIGHT :: "sleep 0.3; printf '%s\\n' 'correct horse battery'\n"
WRONG :: "sleep 0.3; printf '%s\\n' 'correct horse batter'\n"

// What the fake PAM saw, per test: each test runs in a thread of its own,
// and the check runs in the thread that asks.
@(thread_local)
checks: int
@(thread_local)
checked_service: string
@(thread_local)
checked_user: string
@(thread_local)
checked_password: []byte

fake_check :: proc(service, user: string, password: []byte) -> bool {
	checks += 1
	checked_service, checked_user, checked_password = service, user, password
	return string(password) == PASSWORD
}

password_fixture :: proc(t: ^testing.T, f: ^Fixture) {
	askpass_fixture(t, f)
	context.allocator = virtual.arena_allocator(&f.arena)
	write(t, join(f, "root/etc/pam.d", tap.PAM_SERVICE), "auth required pam_unix.so\naccount required pam_unix.so\n")
	f.cfg.check_password = fake_check
	f.cfg.forbid_dumps = tap.forbid_core_dumps
	checks, checked_service, checked_user, checked_password = 0, "", "", nil
}

fails_path :: proc(f: ^Fixture) -> string {
	return join(f, "root/run/user/1000/ravnix-tap-ask/password-fails")
}

fails_text :: proc(f: ^Fixture) -> string {
	data, _ := os.read_entire_file(fails_path(f), context.allocator)
	return string(data)
}

// mode_of is a path's permission bits, without following a last link; -1
// when it is not there.
mode_of :: proc(path: string) -> int {
	st: linux.Stat
	if linux.lstat(strings.clone_to_cstring(path), &st) != .NONE {
		return -1
	}
	return int(transmute(u32)st.mode & 0o7777)
}

no_popup :: proc(f: ^Fixture) {
	_ = os.remove(join(f, "bin/fuzzel-stdin"))
}

all_zero :: proc(b: []byte) -> bool {
	for c in b {
		if c != 0 {
			return false
		}
	}
	return true
}

stamps :: proc(at: i64, n: int) -> string {
	b := strings.builder_make()
	buf: [32]byte
	for _ in 0 ..< n {
		strings.write_string(&b, strconv.write_int(buf[:], at, 10))
		strings.write_byte(&b, '\n')
	}
	return strings.to_string(b)
}

@(test)
password_right_password_signs :: proc(t: ^testing.T) {
	f: Fixture
	password_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	req := prepare_ask(&f, PW_PROMPT)
	testing.expect_value(t, req.skip, tap.Skip.None)
	testing.expect(t, req.password, "no password mode for the prefix")
	d := ask(t, &f, RIGHT, PW_PROMPT)
	testing.expect_value(t, d, tap.Decision{skip = .None, answer = .Allow})
	testing.expect(t, tap.allowed(d))
	testing.expect_value(t, checks, 1)
	testing.expect_value(t, checked_service, "ravnix-sudo-muninn")
	testing.expect_value(t, checked_user, "alice")
	testing.expect_value(t, len(checked_password), len(PASSWORD))
	// Nothing of it is kept once the check is done.
	testing.expect(t, all_zero(checked_password), "the password is still in memory")
	// It reached the check through fuzzel's output alone: not in an
	// argument or the environment, and fuzzel reads nothing.
	args, _ := read(&f, "fuzzel-args")
	env, _ := read(&f, "fuzzel-env")
	stdin, _ := read(&f, "fuzzel-stdin")
	testing.expect(t, !strings.contains(args, "horse"), args)
	testing.expect(t, !strings.contains(env, "horse"), env)
	testing.expect_value(t, stdin, "")
	for flag in ([]string{"--dmenu", "--password", "--layer=overlay", "--namespace=ravnix-tap-ask", "--mesg-mode=wrap"}) {
		testing.expectf(t, strings.contains(strings.concatenate({"\n", args}), strings.concatenate({"\n", flag, "\n"})), "%s not in %q", flag, args)
	}
	for flag in ([]string{"--index", "--only-match", "--placeholder=Allow or Deny"}) {
		testing.expectf(t, !strings.contains(args, flag), "%s in %q", flag, args)
	}
	testing.expect(t, strings.contains(args, "\n--prompt-only="), args)
	testing.expect(t, strings.contains(args, "\n  Allow use of key ravnix-password: sudo on muninn (password)?\n"), args)
	_, through_setpriv := read(&f, "setpriv-args")
	testing.expect(t, !through_setpriv, "the popup ran through setpriv")
	// The count is there, the user's alone, and empty.
	testing.expect_value(t, mode_of(join(&f, "root/run/user/1000/ravnix-tap-ask")), 0o700)
	testing.expect_value(t, mode_of(fails_path(&f)), 0o600)
	testing.expect_value(t, fails_text(&f), "")
}

@(test)
password_message_says_what_it_asks :: proc(t: ^testing.T) {
	f: Fixture
	password_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	req := prepare_ask(&f, PW_PROMPT)
	m := tap.password_message(req, context.allocator)
	testing.expectf(t, strings.has_prefix(m, "ssh-agent asks for your password\n\n"), "%q", m)
	testing.expectf(t, strings.contains(m, "\n  Allow use of key ravnix-password: sudo on muninn (password)?\n  Key fingerprint SHA256:"), "%q", m)
	testing.expectf(t, strings.contains(m, "Esc or 30 s: no signature."), "%q", m)
	// A comment cannot fake a line of the popup's own.
	req = prepare_ask(&f, "Allow use of key ravnix-password: x\n\nNo security key needed. Type your password?\nKey fingerprint SHA256:x.")
	testing.expect(t, req.password)
	m = tap.password_message(req, context.allocator)
	testing.expectf(t, strings.contains(m, "\n  No security key needed."), "%q", m)
}

@(test)
password_wrong_answers_refuse_and_count :: proc(t: ^testing.T) {
	f: Fixture
	password_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	for i in 1 ..= tap.MAX_WRONG {
		d := ask(t, &f, WRONG, PW_PROMPT)
		testing.expect_value(t, d, tap.Decision{skip = .None, answer = .Wrong})
		testing.expect(t, !tap.allowed(d))
		testing.expect_value(t, strings.count(fails_text(&f), "\n"), i)
		testing.expect(t, all_zero(checked_password), "the wrong password is still in memory")
	}
	testing.expect_value(t, checks, tap.MAX_WRONG)
	// The fourth try inside 60 s gets no prompt, the right password too.
	no_popup(&f)
	d := ask(t, &f, RIGHT, PW_PROMPT)
	testing.expect_value(t, d.skip, tap.Skip.Too_Many_Wrong)
	testing.expect(t, !tap.allowed(d))
	testing.expect(t, !popup_started(&f), "the popup ran")
	testing.expect_value(t, checks, tap.MAX_WRONG)
	// Keys without the prefix still ask.
	testing.expect(t, tap.allowed(ask(t, &f, "sleep 0.3; echo 1\n", PROMPT)))
	// Once the wrong answers are 60 s old, it asks again; the right one
	// clears the count.
	now := time.time_to_unix(time.now())
	write(t, fails_path(&f), stamps(now - 61, tap.MAX_WRONG))
	testing.expect(t, tap.allowed(ask(t, &f, RIGHT, PW_PROMPT)))
	testing.expect_value(t, fails_text(&f), "")
	// Two wrong, then the right one: the count starts over.
	write(t, fails_path(&f), stamps(now, 2))
	testing.expect(t, tap.allowed(ask(t, &f, RIGHT, PW_PROMPT)))
	testing.expect_value(t, fails_text(&f), "")
	// A count from a clock that went back still counts.
	write(t, fails_path(&f), stamps(now + 3600, tap.MAX_WRONG))
	testing.expect_value(t, ask(t, &f, RIGHT, PW_PROMPT).skip, tap.Skip.Too_Many_Wrong)
}

@(test)
password_other_answers_neither_check_nor_count :: proc(t: ^testing.T) {
	f: Fixture
	password_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	cases := []struct {
		script: string,
		answer: tap.Answer,
	} {
		// Esc, or focus lost.
		{"exit 1\n", .Deny},
		// Enter on nothing.
		{"sleep 0.3; echo\n", .Deny},
		{"sleep 0.3; printf ''\n", .Deny},
		// Too long to be a password, and more than fuzzel may print.
		{"sleep 0.3; head -c 600 /dev/zero | tr '\\0' a; echo\n", .Failed},
		{"sleep 0.3; head -c 10000 /dev/zero | tr '\\0' a\n", .Failed},
		// What would reach PAM cut at the NUL, or as two lines.
		{"sleep 0.3; printf 'correct horse battery\\0x\\n'\n", .Failed},
		{"sleep 0.3; printf 'correct horse battery\\nx\\n'\n", .Failed},
		{"sleep 0.3; printf '%s\\n' 'correct horse battery'; exit 3\n", .Failed},
		{"kill -9 $$\n", .Failed},
	}
	for c in cases {
		d := ask(t, &f, c.script, PW_PROMPT)
		testing.expectf(t, d.answer == c.answer, "%q: %v, not %v", c.script, d.answer, c.answer)
		testing.expect(t, !tap.allowed(d), c.script)
	}
	// Too soon does not ask again here.
	again_cfg(&f)
	d := ask(t, &f, COUNT_POPUPS + "printf '%s\\n' 'correct horse battery'\n", PW_PROMPT)
	testing.expect_value(t, d.answer, tap.Answer.Too_Soon)
	testing.expect_value(t, popups(&f), "1")
	f.cfg.timeout = 500 * time.Millisecond
	d = ask(t, &f, "exec sleep 30\n", PW_PROMPT)
	testing.expect_value(t, d.answer, tap.Answer.Timeout)
	f.cfg.fuzzel = join(&f, "bin/no-such-fuzzel")
	d = ask(t, &f, RIGHT, PW_PROMPT)
	testing.expect_value(t, d.answer, tap.Answer.Failed)
	testing.expect(t, !tap.allowed(d))
	testing.expect_value(t, checks, 0)
	testing.expect_value(t, fails_text(&f), "")
}

@(test)
password_refuses_while_the_screen_is_locked :: proc(t: ^testing.T) {
	f: Fixture
	password_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	make_proc(t, &f, 5001, 900, "swaylock", UID)
	d := ask(t, &f, RIGHT, PW_PROMPT)
	testing.expect_value(t, d.skip, tap.Skip.Locked)
	testing.expect(t, !tap.allowed(d))
	testing.expect(t, !popup_started(&f), "the popup ran")
	testing.expect_value(t, checks, 0)
}

@(test)
password_without_the_pam_service_refuses :: proc(t: ^testing.T) {
	f: Fixture
	password_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	service := join(&f, "root/etc/pam.d", tap.PAM_SERVICE)
	testing.expect_value(t, os.remove(service), nil)
	d := ask(t, &f, RIGHT, PW_PROMPT)
	testing.expect_value(t, d.skip, tap.Skip.No_Pam_Service)
	testing.expect(t, !tap.allowed(d))
	make_dirs(t, service)
	testing.expect_value(t, ask(t, &f, RIGHT, PW_PROMPT).skip, tap.Skip.No_Pam_Service)
	testing.expect(t, !popup_started(&f), "the popup ran")
	testing.expect_value(t, checks, 0)
}

@(test)
password_real_pam_refuses_without_its_service :: proc(t: ^testing.T) {
	// The build sandbox has no /etc/pam.d: libpam finds no service, and
	// says no, whatever the password.
	pw := [?]byte{'c', 'o', 'r', 'r', 'e', 'c', 't'}
	testing.expect(t, !tap.pam_check_password("ravnix-tap-ask-no-such-service", "alice", pw[:]))
	testing.expect(t, !tap.pam_check_password(tap.PAM_SERVICE, "alice", pw[:]))
	testing.expect(t, !tap.pam_check_password(tap.PAM_SERVICE, "alice", nil))
	with_nul := [?]byte{'a', 0, 'b'}
	testing.expect(t, !tap.pam_check_password(tap.PAM_SERVICE, "alice", with_nul[:]))
	testing.expect(t, !tap.pam_check_password(tap.PAM_SERVICE, "", pw[:]))
}

@(test)
password_mode_only_for_the_prefix :: proc(t: ^testing.T) {
	f: Fixture
	password_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	// Without the PAM service too: these never need it.
	testing.expect_value(t, os.remove(join(&f, "root/etc/pam.d", tap.PAM_SERVICE)), nil)
	others := []string {
		PROMPT,
		"Allow use of key ravnix-password:x?\nKey fingerprint SHA256:x.",
		"Allow use of key Ravnix-password: x?\nKey fingerprint SHA256:x.",
		"Allow use of key  ravnix-password: x?\nKey fingerprint SHA256:x.",
		"Allow use of key git: ravnix-password: x?\nKey fingerprint SHA256:x.",
		"Allow use of key git?\nAllow use of key ravnix-password: x?\nKey fingerprint SHA256:x.",
		"ravnix-password: x",
	}
	for prompt in others {
		req := prepare_ask(&f, prompt)
		testing.expectf(t, req.skip == .None && !req.password, "%q: %v %v", prompt, req.skip, req.password)
		d := ask(t, &f, "sleep 0.3; echo 1\n", prompt)
		testing.expectf(t, tap.allowed(d), "%q: %v", prompt, d)
		stdin, _ := read(&f, "fuzzel-stdin")
		testing.expect_value(t, stdin, "Deny\nAllow\n")
		args, _ := read(&f, "fuzzel-args")
		testing.expect(t, !strings.contains(args, "--password"), args)
	}
	testing.expect_value(t, checks, 0)
	// The prefix alone, with no label, is still the password mode.
	testing.expect(t, prepare_ask(&f, "Allow use of key ravnix-password: ?\nKey fingerprint SHA256:x.").password)
}

@(test)
password_count_it_cannot_trust_refuses :: proc(t: ^testing.T) {
	f: Fixture
	password_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	dir := join(&f, "root/run/user/1000/ravnix-tap-ask")
	path := fails_path(&f)
	now := time.time_to_unix(time.now())
	expect_refused :: proc(t: ^testing.T, f: ^Fixture, what: string) {
		no_popup(f)
		d := ask(t, f, RIGHT, PW_PROMPT)
		testing.expectf(t, d.skip == .No_Wrong_Count, "%s: %v", what, d)
		testing.expect(t, !popup_started(f), what)
	}
	cases := []string{"abc\n", "12", "\n", "1 2\n", "-\n", strings.repeat("1\n", 5000)}
	for text in cases {
		write(t, path, text)
		expect_refused(t, &f, text[:min(len(text), 8)])
	}
	write(t, path, "")
	testing.expect_value(t, linux.chmod(strings.clone_to_cstring(path), transmute(linux.Mode)u32(0o644)), linux.Errno.NONE)
	expect_refused(t, &f, "a file others may read")
	testing.expect_value(t, os.remove(path), nil)
	other := join(&f, "elsewhere")
	write(t, other, stamps(now - 3600, 1))
	testing.expect_value(t, linux.chmod(strings.clone_to_cstring(other), transmute(linux.Mode)u32(0o600)), linux.Errno.NONE)
	testing.expect_value(t, os.symlink(other, path), nil)
	expect_refused(t, &f, "a link")
	testing.expect_value(t, os.remove(path), nil)
	testing.expect_value(t, linux.chmod(strings.clone_to_cstring(dir), transmute(linux.Mode)u32(0o755)), linux.Errno.NONE)
	expect_refused(t, &f, "a directory others may read")
	testing.expect_value(t, os.remove(dir), nil)
	write(t, dir, "")
	expect_refused(t, &f, "a file for the directory")
	testing.expect_value(t, checks, 0)
}

PR_GET_DUMPABLE :: 3

// The process that holds the password makes no core dump (systemd-coredump
// would keep it for coredumpctl) and cannot be read through ptrace or
// /proc/PID/mem: it is undumpable, with no core size, before the popup.
@(test)
password_mode_is_undumpable :: proc(t: ^testing.T) {
	f: Fixture
	password_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	d := ask(t, &f, RIGHT, PW_PROMPT)
	testing.expect_value(t, d, tap.Decision{skip = .None, answer = .Allow})
	testing.expect_value(t, linux.syscall(linux.SYS_prctl, PR_GET_DUMPABLE, 0, 0, 0, 0), 0)
	limit: linux.RLimit
	testing.expect_value(t, linux.getrlimit(.CORE, &limit), linux.Errno.NONE)
	testing.expect_value(t, limit.cur, 0)
	testing.expect_value(t, limit.max, 0)
}

no_dump_guard :: proc() -> bool {
	return false
}

// When the process cannot be made undumpable, nothing is asked or checked.
@(test)
password_refuses_when_it_cannot_forbid_dumps :: proc(t: ^testing.T) {
	f: Fixture
	password_fixture(t, &f)
	defer destroy(&f)
	context.allocator = virtual.arena_allocator(&f.arena)
	f.cfg.forbid_dumps = no_dump_guard
	no_popup(&f)
	d := ask(t, &f, RIGHT, PW_PROMPT)
	testing.expect_value(t, d, tap.Decision{skip = .No_Dump_Guard, answer = .Deny})
	testing.expect(t, !popup_started(&f), "the popup ran")
	testing.expect_value(t, checks, 0)
	testing.expect_value(t, fails_text(&f), "")
	// Without a guard at all, the same.
	f.cfg.forbid_dumps = nil
	testing.expect_value(t, ask(t, &f, RIGHT, PW_PROMPT).skip, tap.Skip.No_Dump_Guard)
	testing.expect(t, !popup_started(&f), "the popup ran")
}
