// The tests of a run: the order of its steps per host, the ledger, the
// prune mode, staleness, rclone, the secrets and the report.
package ravnix_restic_job_tests

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"

expect_code :: proc(t: ^testing.T, r: Ran, want: int, loc := #caller_location) {
	testing.expectf(t, r.code == want, "exit %d, want %d\nstdout: %s\nstderr: %s", r.code, want, r.out, r.err, loc = loc)
}

@(test)
copies_then_writes_the_ledger_then_prunes :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	a1, a2 := id("alpha", "1"), id("alpha", "2")
	set_nas(f, "alpha", {id = a1, hostname = "alpha", time = "2027-01-14T03:00:00Z"}, {id = a2, hostname = "alpha", time = FRESH})
	r := run(f)
	expect_code(t, r, 0)

	poly := find_restic(f, "cat", "alpha", false)
	listed := find_restic(f, "snapshots", "alpha", true)
	copied := find_restic(f, "copy", "alpha", true)
	nas := find_restic(f, "forget", "alpha", false)
	ix := find_restic(f, "forget", "alpha", true)
	testing.expectf(t, poly >= 0 && listed > poly && copied > listed && nas > copied && ix > nas, "order: cat %d, snapshots %d, copy %d, forget nas %d, forget internxt %d; calls %v", poly, listed, copied, nas, ix, calls(f))
	c := calls(f)[copied]
	testing.expect(t, matches(c, {"--from-repo", nas_repo(f, "alpha"), "--host", "alpha"}), "copy's arguments")
	// Each repository is opened with its own password file, and the copy
	// reads the host's repository with the host's.
	own, shared := pj(f, f.secrets, "alpha.pass"), pj(f, f.secrets, "internxt.pass")
	testing.expect_value(t, value_of(c, "--from-password-file"), own)
	testing.expect_value(t, value_of(c, "--password-file"), shared)
	for call in calls(f) {
		if call[0] == "restic" {
			testing.expectf(t, value_of(call, "--password-file") == (shared if is_internxt(call) else own), "a call with another password file: %v", call)
		}
	}
	// Each forget carries its own target's retention.
	testing.expect_value(t, value_of(calls(f)[max(nas, 0)], "--keep-monthly"), "6")
	testing.expect_value(t, value_of(calls(f)[max(ix, 0)], "--keep-monthly"), "12")

	want := lines(f, copy_id(a1), copy_id(a2))
	if copy_id(a2) < copy_id(a1) {
		want = lines(f, copy_id(a2), copy_id(a1))
	}
	got_ledger, ok := ledger(f, "alpha")
	testing.expect(t, ok, "no ledger after the run")
	testing.expect_value(t, got_ledger, want)
	// The ledger was on disk before either prune ran.
	at_nas, _ := got(f, "ledger-at-forget-nas-alpha")
	at_ix, _ := got(f, "ledger-at-forget-internxt-alpha")
	testing.expect_value(t, at_nas, want)
	testing.expect_value(t, at_ix, want)
	testing.expectf(t, strings.contains(r.out, "alpha ok"), "stdout: %s", r.out)
}

@(test)
refuses_a_foreign_internxt_snapshot :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	stranger := id("other", "f")
	set_ix(f, "alpha", {id = stranger, original = id("other", "0"), hostname = "alpha", time = FRESH})
	set_ledger(f, "alpha")
	r := run(f)
	expect_code(t, r, 1)
	testing.expectf(t, strings.contains(r.err, stranger[:8]), "stderr does not name the snapshot: %s", r.err)
	testing.expect_value(t, find_restic(f, "copy", "alpha", true), -1)
	testing.expect_value(t, count_calls(f, "forget"), 0)
	text, _ := ledger(f, "alpha")
	testing.expect_value(t, text, "")
}

@(test)
refuses_a_foreign_snapshot_that_appears_with_the_copy :: proc(t: ^testing.T) {
	// With a ledger, and with the empty ledger a first run starts.
	for start_ledger in ([]bool{true, false}) {
		f := fixture(t, "alpha")
		if start_ledger {
			set_ledger(f, "alpha")
		}
		stranger := id("other", "f")
		put(f, "copy-adds-alpha.json", snaps_json(f, {{id = stranger, original = id("other", "0"), hostname = "alpha", time = FRESH}}))
		r := run(f)
		expect_code(t, r, 1)
		testing.expectf(t, find_restic(f, "copy", "alpha", true) >= 0, "no copy ran")
		testing.expectf(t, strings.contains(r.err, stranger[:8]), "stderr does not name the snapshot: %s", r.err)
		testing.expectf(t, strings.contains(r.out, "alpha foreign snapshot"), "stdout: %s", r.out)
		testing.expect_value(t, count_calls(f, "forget"), 0)
		text, ok := ledger(f, "alpha")
		testing.expect(t, ok, "the ledger is gone")
		testing.expect_value(t, text, "")
		fixture_destroy(f)
	}
}

@(test)
accepts_and_records_its_own_unrecorded_copy :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	a1 := id("alpha", "1")
	// A run copied a1 and stopped before its ledger write.
	set_ix(f, "alpha", {id = copy_id(a1), original = a1, hostname = "alpha", time = FRESH})
	set_ledger(f, "alpha")
	r := run(f)
	expect_code(t, r, 0)
	text, _ := ledger(f, "alpha")
	testing.expect_value(t, text, lines(f, copy_id(a1)))
}

@(test)
a_copy_of_a_copy_is_matched_by_its_original :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	// The NAS snapshot is itself a copy, so restic gives the Internxt copy
	// the NAS snapshot's own original.
	first := id("alpha", "0")
	nas := id("alpha", "1")
	set_nas(f, "alpha", {id = nas, original = first, hostname = "alpha", time = FRESH})
	set_ix(f, "alpha", {id = copy_id(first), original = first, hostname = "alpha", time = FRESH})
	set_ledger(f, "alpha")
	r := run(f)
	expect_code(t, r, 0)
	text, _ := ledger(f, "alpha")
	testing.expect_value(t, text, lines(f, copy_id(first)))
}

@(test)
no_ledger_but_snapshots_is_refused_without_starting_one :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	a1 := id("alpha", "1")
	// Even the host's own copy: without a ledger nothing is known.
	set_ix(f, "alpha", {id = copy_id(a1), original = a1, hostname = "alpha", time = FRESH})
	r := run(f)
	expect_code(t, r, 1)
	_, ok := ledger(f, "alpha")
	testing.expect(t, !ok, "an empty ledger was started")
	testing.expectf(t, strings.contains(r.err, "copied/alpha"), "stderr names no way out: %s", r.err)
	testing.expectf(t, strings.contains(r.err, "another name"), "stderr names no way out: %s", r.err)
	testing.expect_value(t, find_restic(f, "copy", "alpha", true), -1)
	testing.expect_value(t, count_calls(f, "forget"), 0)
	testing.expectf(t, strings.contains(r.out, "alpha no ledger"), "stdout: %s", r.out)
}

@(test)
starts_an_empty_ledger_before_the_first_copy :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	// The copy fails: the empty ledger is there for the next run, whose
	// check then accepts what the failed copy left on Internxt.
	put(f, "fail-copy-internxt-alpha", "")
	r := run(f)
	expect_code(t, r, 1)
	text, ok := ledger(f, "alpha")
	testing.expect(t, ok, "no ledger was started")
	testing.expect_value(t, text, "")
	testing.expect_value(t, count_calls(f, "forget"), 0)
	testing.expectf(t, strings.contains(r.out, "alpha copy failed"), "stdout: %s", r.out)
}

@(test)
writes_the_ledger_atomically_and_exactly :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	gone := id("alpha", "0")  // let go by the NAS, still on Internxt
	forgotten := id("alpha", "9") // forgotten by Internxt's prune
	b, c := id("alpha", "b"), id("alpha", "c")
	set_nas(f, "alpha", {id = b, hostname = "alpha", time = "2027-01-14T03:00:00Z"}, {id = c, hostname = "alpha", time = FRESH}, {id = id("alpha", "d"), hostname = "other", time = FRESH})
	set_ix(f, "alpha", {id = copy_id(gone), original = gone, hostname = "alpha", time = "2026-06-01T03:00:00Z"})
	set_ledger(f, "alpha", copy_id(forgotten), copy_id(gone))
	// A second name for the old ledger keeps what it held, so the new one
	// was renamed over it, not written into it.
	old_link := pj(f, f.dir, "old-ledger")
	testing.expect_value(t, os.link(ledger_path(f, "alpha"), old_link), nil)

	r := run(f)
	expect_code(t, r, 0)
	ids := []string{copy_id(gone), copy_id(b), copy_id(c)}
	// Sorted, as the job writes it.
	for i in 0 ..< len(ids) {
		for j in i + 1 ..< len(ids) {
			if ids[j] < ids[i] {
				ids[i], ids[j] = ids[j], ids[i]
			}
		}
	}
	text, _ := ledger(f, "alpha")
	testing.expect_value(t, text, lines(f, ..ids))
	old, _ := os.read_entire_file(old_link, f.a)
	testing.expect_value(t, string(old), lines(f, copy_id(forgotten), copy_id(gone)))
	testing.expect_value(t, count_entries(f, pj(f, f.state, "copied")), 1)
}

@(test)
refuses_a_corrupt_ledger :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	_ = os.make_directory(pj(f, f.state, "copied"))
	write(f, ledger_path(f, "alpha"), "not an id\n")
	r := run(f)
	expect_code(t, r, 1)
	testing.expect_value(t, find_restic(f, "copy", "alpha", true), -1)
	testing.expectf(t, strings.contains(r.err, "copied/alpha"), "stderr: %s", r.err)
}

@(test)
refuses_a_differing_chunker_polynomial :: proc(t: ^testing.T) {
	f := fixture(t, "alpha", "bravo")
	defer fixture_destroy(f)
	put(f, "poly-alpha", "3dea92648f6e83")
	r := run(f)
	expect_code(t, r, 1)
	testing.expectf(t, strings.contains(r.err, "3dea92648f6e83") && strings.contains(r.err, "2b5f81c3e94a07"), "stderr names not both: %s", r.err)
	testing.expect_value(t, find_restic(f, "copy", "alpha", true), -1)
	testing.expect(t, find_restic(f, "copy", "bravo", true) >= 0, "bravo was not copied")
	testing.expectf(t, strings.contains(r.out, "alpha chunker polynomial differs"), "stdout: %s", r.out)
}

@(test)
a_dry_run_never_prunes_and_an_armed_run_never_dry_runs :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	for mode in ([]string{"", "dry-run", "yes", "ON", "on "}) {
		_ = os.remove(pj(f, f.bin, "calls"))
		f.env.prune = mode
		r := run(f)
		expect_code(t, r, 0)
		testing.expectf(t, count_calls(f, "forget", "--dry-run") == 2, "mode %q: %d dry-run forgets", mode, count_calls(f, "forget", "--dry-run"))
		testing.expectf(t, count_calls(f, "--prune") == 0, "mode %q passed --prune", mode)
	}
	_ = os.remove(pj(f, f.bin, "calls"))
	f.env.prune = "on"
	r := run(f)
	expect_code(t, r, 0)
	testing.expect_value(t, count_calls(f, "forget", "--prune"), 2)
	testing.expect_value(t, count_calls(f, "--dry-run"), 0)
	// Each forget waits for a lock and carries the retention flags.
	for c in calls(f) {
		if has_word(c, "forget") {
			testing.expect(t, matches(c, {"--retry-lock", "30m", "--host", "alpha", "--group-by", "--keep-daily"}), "a forget lacks its flags")
		}
	}
	testing.expect(t, find_call(f, "ravnix-retention", "flags", "--target", "nas", "--host", "alpha") >= 0, "no nas flags asked")
	testing.expect(t, find_call(f, "ravnix-retention", "flags", "--target", "internxt", "--host", "alpha") >= 0, "no internxt flags asked")
}

@(test)
a_retention_failure_stops_the_host_before_any_forget :: proc(t: ^testing.T) {
	for marker in ([]string{"retention-fail-alpha", "retention-empty-alpha"}) {
		f := fixture(t, "alpha", "bravo")
		put(f, marker, "")
		r := run(f)
		expect_code(t, r, 1)
		testing.expectf(t, find_restic(f, "forget", "alpha", false) == -1 && find_restic(f, "forget", "alpha", true) == -1, "%s: alpha was forgotten", marker)
		testing.expectf(t, find_restic(f, "forget", "bravo", false) >= 0 && find_restic(f, "forget", "bravo", true) >= 0, "%s: bravo was not pruned", marker)
		testing.expectf(t, strings.contains(r.out, "alpha retention failed"), "%s: stdout: %s", marker, r.out)
		fixture_destroy(f)
	}
}

@(test)
refuses_retention_flags_without_exactly_the_hosts_selector :: proc(t: ^testing.T) {
	outputs := []string{
		"--host alpha --host bravo --keep-daily 7",
		"--host alpha --host alpha --keep-daily 7",
		"--host=alpha --keep-daily 7",
		"--host alpha --host=bravo --keep-daily 7",
		"--keep-daily 7",
		"--host bravo --keep-daily 7",
		"-H bravo --host alpha --keep-daily 7",
		"--keep-daily 7 --host",
	}
	for out in outputs {
		f := fixture(t, "alpha", "bravo")
		put(f, "retention-out-alpha", out)
		r := run(f)
		expect_code(t, r, 1)
		testing.expectf(t, find_restic(f, "forget", "alpha", false) == -1 && find_restic(f, "forget", "alpha", true) == -1, "%q: alpha was forgotten", out)
		testing.expectf(t, find_restic(f, "forget", "bravo", false) >= 0 && find_restic(f, "forget", "bravo", true) >= 0, "%q: bravo was not pruned", out)
		testing.expectf(t, strings.contains(r.out, "alpha retention failed"), "%q: stdout: %s", out, r.out)
		fixture_destroy(f)
	}
}

@(test)
one_hosts_failure_leaves_the_others_run_complete :: proc(t: ^testing.T) {
	steps := []string{"fail-cat-nas-alpha", "fail-snapshots-internxt-alpha", "fail-copy-internxt-alpha", "fail-forget-nas-alpha", "fail-forget-internxt-alpha"}
	for step in steps {
		f := fixture(t, "alpha", "bravo")
		put(f, step, "")
		write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL)
		r := run(f)
		expect_code(t, r, 1)
		copied := find_restic(f, "copy", "bravo", true)
		nas := find_restic(f, "forget", "bravo", false)
		ix := find_restic(f, "forget", "bravo", true)
		testing.expectf(t, copied >= 0 && nas > copied && ix > nas, "%s: bravo's run: copy %d, forget nas %d, forget internxt %d", step, copied, nas, ix)
		testing.expectf(t, strings.contains(r.out, "bravo ok"), "%s: stdout: %s", step, r.out)
		push, _ := got(f, "curl-stdin")
		testing.expectf(t, strings.contains(push, "status=down"), "%s: push %q", step, push)
		fixture_destroy(f)
	}
}

@(test)
a_missing_repository_or_password_fails_only_its_host :: proc(t: ^testing.T) {
	f := fixture(t, "alpha", "bravo", "charlie")
	defer fixture_destroy(f)
	_ = os.remove(pj(f, f.secrets, "alpha.pass"))
	_ = os.remove_all(pj(f, f.data, "bravo"))
	r := run(f)
	expect_code(t, r, 1)
	testing.expect(t, find_restic(f, "copy", "charlie", true) >= 0, "charlie was not copied")
	testing.expect_value(t, find_restic(f, "copy", "alpha", true), -1)
	testing.expect_value(t, find_restic(f, "copy", "bravo", true), -1)
	testing.expectf(t, strings.contains(r.out, "alpha no password file") && strings.contains(r.out, "bravo no repository"), "stdout: %s", r.out)
}

@(test)
staleness_at_its_boundary :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	// Exactly 48 hours old, written in another zone: not stale.
	set_nas(f, "alpha", {id = id("alpha", "1"), hostname = "alpha", time = "2027-01-13T09:00:00+01:00"})
	r := run(f)
	expect_code(t, r, 0)

	// One second more: stale, after its copy and prune.
	_ = os.remove_all(pj(f, f.state, "copied"))
	set_ix(f, "alpha")
	_ = os.remove(pj(f, f.bin, "calls"))
	set_nas(f, "alpha", {id = id("alpha", "1"), hostname = "alpha", time = "2027-01-13T07:59:59Z"}, {id = id("alpha", "2"), hostname = "other", time = FRESH})
	r = run(f)
	expect_code(t, r, 1)
	testing.expectf(t, strings.contains(r.out, "alpha stale 48h"), "stdout: %s", r.out)
	testing.expect(t, find_restic(f, "forget", "alpha", true) >= 0, "the stale host was not pruned")

	// 52 hours.
	f.stale_hours = 24
	set_nas(f, "alpha", {id = id("alpha", "1"), hostname = "alpha", time = "2027-01-13T04:00:00Z"})
	r = run(f)
	expect_code(t, r, 1)
	testing.expectf(t, strings.contains(r.out, "alpha stale 52h"), "stdout: %s", r.out)

	// No snapshot at all.
	set_nas(f, "alpha")
	r = run(f)
	expect_code(t, r, 1)
	testing.expectf(t, strings.contains(r.out, "alpha no snapshot"), "stdout: %s", r.out)
}

@(test)
an_rclone_that_dies_before_listening_fails_at_once :: proc(t: ^testing.T) {
	f := fixture(t, "alpha", "bravo")
	defer fixture_destroy(f)
	put(f, "rclone-mode", "die")
	write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL)
	f.opts.socket_wait = 60 * time.Second
	start := time.tick_now()
	r := run(f)
	took := time.tick_since(start)
	expect_code(t, r, 1)
	testing.expectf(t, took < 15 * time.Second, "waited %v for a dead rclone", took)
	testing.expectf(t, strings.contains(r.err, "the fake login was refused"), "stderr lacks rclone's words: %s", r.err)
	for c in calls(f) {
		testing.expect(t, !is_internxt(c), "restic reached for Internxt")
	}
	push, _ := got(f, "curl-stdin")
	testing.expectf(t, strings.contains(push, "status=down") && strings.contains(push, "alpha%20internxt%20unreachable"), "push %q", push)

	// What rclone says in its log file reaches the message too.
	put(f, "rclone-mode", "die-log")
	r = run(f)
	expect_code(t, r, 1)
	testing.expectf(t, strings.contains(r.err, "the fake token expired"), "stderr lacks rclone's log: %s", r.err)
}

@(test)
an_rclone_that_never_listens_is_stopped :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	put(f, "rclone-mode", "silent")
	f.opts.socket_wait = 500 * time.Millisecond
	r := run(f)
	expect_code(t, r, 1)
	testing.expectf(t, strings.contains(r.err, "did not listen"), "stderr: %s", r.err)
	_, stopped := got(f, "rclone-stopped")
	testing.expect(t, stopped, "rclone was left running")
	testing.expect_value(t, count_calls(f, "copy"), 0)
}

@(test)
rclone_serves_the_remote_and_is_stopped_after_the_run :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	r := run(f)
	expect_code(t, r, 0)
	serve := find_call(f, "rclone", "serve", "restic", "--addr", REMOTE)
	testing.expect(t, serve == 0, "rclone serve was not the first call")
	c := calls(f)[max(serve, 0)]
	sock := ""
	for a, i in c {
		if a == "--addr" {
			sock = strings.trim_prefix(c[i + 1], "unix://")
		}
	}
	testing.expectf(t, strings.has_prefix(sock, f.dir) && strings.has_suffix(sock, ".sock"), "socket %q is not in the job's TMPDIR", sock)
	// rclone logs only notices and errors, into a log it caps itself.
	testing.expect_value(t, value_of(c, "--log-level"), "NOTICE")
	testing.expect_value(t, value_of(c, "--log-file"), strings.concatenate({sock[:strings.last_index_byte(sock, '/')], "/rclone.log"}, f.a))
	testing.expect_value(t, value_of(c, "--log-file-max-size"), "1M")
	testing.expect_value(t, value_of(c, "--log-file-max-backups"), "1")
	for call in calls(f) {
		if is_internxt(call) {
			testing.expect(t, has_word(call, strings.concatenate({"rest:http+unix://", sock, ":/"}, f.a)), "restic reached Internxt another way")
			testing.expect(t, matches(call, {"-o", "rest.connections=4"}), "restic's connections are not capped")
		}
	}
	_, stopped := got(f, "rclone-stopped")
	testing.expect(t, stopped, "rclone was left running")
	testing.expect(t, !os.exists(sock), "the socket is left behind")
	testing.expect(t, !os.exists(sock[:strings.last_index_byte(sock, '/')]), "the socket's directory is left behind")
}

@(test)
no_secret_reaches_an_argument :: proc(t: ^testing.T) {
	f := fixture(t, "alpha", "bravo")
	defer fixture_destroy(f)
	write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL)
	f.env.prune = "on"
	r := run(f)
	expect_code(t, r, 0)
	all := calls(f)
	testing.expect(t, len(all) > 10, "too few calls to tell")
	for c in all {
		for a in c {
			for secret in ([]string{"s3cret", "tok3n", "kuma.example.test"}) {
				testing.expectf(t, !strings.contains(a, secret), "argument %q of %v holds a secret", a, c)
			}
		}
		if c[0] != "restic" {
			continue
		}
		testing.expectf(t, has_word(c, "--password-file"), "a restic call without --password-file: %v", c)
		if has_word(c, "copy") {
			testing.expectf(t, has_word(c, "--from-password-file"), "a copy without --from-password-file: %v", c)
		}
	}
}

@(test)
pushes_the_report_url_encoded :: proc(t: ^testing.T) {
	f := fixture(t, "alpha", "bravo")
	defer fixture_destroy(f)
	write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL + "\n")
	r := run(f)
	expect_code(t, r, 0)
	push, _ := got(f, "curl-stdin")
	testing.expect_value(t, push, `url = "` + PUSH_URL + `?status=up&msg=alpha%20ok%2C%20bravo%20ok&ping="` + "\n")
	testing.expect_value(t, count_calls(f, "curl"), 1)
	testing.expect(t, matches(calls(f)[find_call(f, "curl")], {"--config", "-"}), "curl does not read its URL from standard input")

	// Down, with a stale host.
	set_nas(f, "bravo", {id = id("bravo", "1"), hostname = "bravo", time = "2027-01-12T04:00:00Z"})
	r = run(f)
	expect_code(t, r, 1)
	push, _ = got(f, "curl-stdin")
	testing.expect_value(t, push, `url = "` + PUSH_URL + `?status=down&msg=alpha%20ok%2C%20bravo%20stale%2076h&ping="` + "\n")
}

@(test)
a_failed_push_is_only_a_warning :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL)
	put(f, "curl-exit", "7")
	r := run(f)
	expect_code(t, r, 0)
	testing.expectf(t, strings.contains(r.err, "warning"), "stderr: %s", r.err)

	// A URL with a query is refused, not pushed.
	_ = os.remove(pj(f, f.bin, "calls"))
	write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL + "?status=up")
	r = run(f)
	expect_code(t, r, 0)
	testing.expect_value(t, count_calls(f, "curl"), 0)
	testing.expectf(t, strings.contains(r.err, "query"), "stderr: %s", r.err)

	// No push URL, no push.
	_ = os.remove(pj(f, f.bin, "calls"))
	_ = os.remove(pj(f, f.secrets, "kuma-push-url"))
	r = run(f)
	expect_code(t, r, 0)
	testing.expect_value(t, count_calls(f, "curl"), 0)
	testing.expectf(t, strings.count(r.out, "kuma-push-url") == 1, "the missing push URL is not said once: %s", r.out)
}

@(test)
check_copies_forgets_writes_and_pushes_nothing :: proc(t: ^testing.T) {
	f := fixture(t, "alpha", "bravo")
	defer fixture_destroy(f)
	write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL)
	stranger := id("other", "f")
	set_ix(f, "bravo", {id = stranger, original = id("other", "0"), hostname = "bravo", time = FRESH})
	set_ledger(f, "bravo")
	r := run(f, "check")
	expect_code(t, r, 1)
	testing.expect_value(t, count_calls(f, "copy"), 0)
	testing.expect_value(t, count_calls(f, "forget"), 0)
	testing.expect_value(t, count_calls(f, "curl"), 0)
	_, ok := ledger(f, "alpha")
	testing.expect(t, !ok, "check started a ledger")
	testing.expect(t, find_call(f, "ravnix-retention", "--target", "internxt", "--host", "alpha") >= 0, "check did not ask for the flags")
	testing.expectf(t, strings.contains(r.out, "alpha ok") && strings.contains(r.out, "bravo foreign snapshot"), "stdout: %s", r.out)

	// A clean check exits 0.
	set_ix(f, "bravo")
	r = run(f, "check")
	expect_code(t, r, 0)
}
