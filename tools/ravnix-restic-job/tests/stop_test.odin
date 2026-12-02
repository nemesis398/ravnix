// The tests of stale locks and of stopping: the unlock at the start of a
// host, the NAS listed again after the copy, SIGINT before SIGKILL when a
// call is over its time, and a stop signal, in the process and to the real
// program.
package ravnix_restic_job_tests

import "core:os"
import "core:strings"
import "core:sync"
import "core:sys/linux"
import "core:testing"
import "core:time"
import job ".."

// find_unlock is the index of the first restic unlock on the host's NAS
// repository (internxt false) or on Internxt after the call from, or -1.
find_unlock :: proc(f: ^Fixture, host: string, internxt: bool, from := 0) -> int {
	for c, i in calls(f) {
		if i < from || len(c) == 0 || c[0] != "restic" || !has_word(c, "unlock") || is_internxt(c) != internxt {
			continue
		}
		if internxt || has_word(c, nas_repo(f, host)) {
			return i
		}
	}
	return -1
}

@(test)
unlocks_stale_locks_at_the_start_of_each_host :: proc(t: ^testing.T) {
	f := fixture(t, "alpha", "bravo")
	defer fixture_destroy(f)
	r := run(f)
	expect_code(t, r, 0)
	for h in ([]string{"alpha", "bravo"}) {
		nas := find_unlock(f, h, false)
		listed := find_restic(f, "snapshots", h, false)
		ix := find_unlock(f, h, true, nas)
		testing.expectf(t, nas >= 0 && ix > nas && listed > ix, "%s: unlock nas %d, unlock internxt %d, snapshots %d; calls %v", h, nas, ix, listed, calls(f))
	}
	testing.expectf(t, find_unlock(f, "bravo", false) > find_restic(f, "forget", "alpha", true), "bravo's unlock is not at its start: %v", calls(f))
	testing.expect_value(t, count_calls(f, "unlock"), 4)
	testing.expect_value(t, count_calls(f, "--remove-all"), 0)
	for c in calls(f) {
		if has_word(c, "unlock") {
			testing.expectf(t, has_word(c, "--password-file"), "an unlock without its password file: %v", c)
		}
	}
}

@(test)
an_unlock_that_fails_is_a_warning :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	put(f, "fail-unlock-nas-alpha", "")
	r := run(f)
	expect_code(t, r, 0)
	testing.expect(t, find_restic(f, "copy", "alpha", true) >= 0, "no copy ran")
	testing.expectf(t, strings.contains(r.err, "unlock"), "stderr: %s", r.err)
}

@(test)
check_removes_no_lock :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	r := run(f, "check")
	expect_code(t, r, 0)
	testing.expect_value(t, count_calls(f, "unlock"), 0)
}

@(test)
a_backup_landing_during_the_copy_is_no_foreign_snapshot :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	a1, a2 := id("alpha", "1"), id("alpha", "2")
	set_ledger(f, "alpha")
	// a2 lands on the NAS after the job listed it, and the copy takes it.
	put(f, "nas-adds-alpha.json", snaps_json(f, {{id = a2, hostname = "alpha", time = FRESH}}))
	r := run(f)
	expect_code(t, r, 0)
	text, _ := ledger(f, "alpha")
	want := []string{copy_id(a1), copy_id(a2)}
	if want[1] < want[0] {
		want[0], want[1] = want[1], want[0]
	}
	testing.expect_value(t, text, lines(f, ..want))
	testing.expect(t, find_restic(f, "forget", "alpha", true) >= 0, "no prune ran")
}

@(test)
a_restic_over_its_time_gets_sigint_first :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	put(f, "hang-copy-internxt-alpha", "int")
	f.opts.long_timeout = 500 * time.Millisecond
	r := run(f)
	expect_code(t, r, 1)
	text, _ := got(f, "interrupted")
	testing.expect_value(t, text, "copy\n")
	testing.expectf(t, strings.contains(r.err, "SIGINT") && !strings.contains(r.err, "killed"), "stderr: %s", r.err)
	testing.expect_value(t, count_calls(f, "forget"), 0)
	testing.expect(t, os.exists(pj(f, f.bin, "rclone-stopped")), "rclone was not stopped")
}

@(test)
a_restic_that_ignores_sigint_is_killed_after_the_grace :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	put(f, "hang-copy-internxt-alpha", "hard")
	f.opts.long_timeout = 300 * time.Millisecond
	f.opts.stop_grace = 300 * time.Millisecond
	start := time.tick_now()
	r := run(f)
	expect_code(t, r, 1)
	testing.expectf(t, time.tick_since(start) < 15 * time.Second, "the run took %v", time.tick_since(start))
	text, _ := got(f, "interrupted")
	testing.expect_value(t, text, "copy\n")
	testing.expectf(t, strings.contains(r.err, "SIGINT") && strings.contains(r.err, "killed"), "stderr: %s", r.err)
}

@(test)
a_stop_interrupts_restic_and_runs_no_other_host :: proc(t: ^testing.T) {
	f := fixture(t, "alpha", "bravo")
	defer fixture_destroy(f)
	write(f, pj(f, f.secrets, "kuma-push-url"), PUSH_URL)
	put(f, "hang-copy-internxt-alpha", "int")
	stop_on_hang(f)
	r := run(f)
	expect_code(t, r, 1)
	text, _ := got(f, "interrupted")
	testing.expect_value(t, text, "copy\n")
	testing.expect_value(t, count_calls(f, "forget"), 0)
	testing.expect_value(t, count_calls(f, nas_repo(f, "bravo")), 0)
	testing.expect_value(t, count_calls(f, "ravnix-retention"), 0)
	testing.expectf(t, strings.contains(r.out, "alpha stopped") && strings.contains(r.out, "bravo not run (stopped)"), "stdout: %s", r.out)
	testing.expectf(t, strings.contains(r.err, "SIGINT"), "stderr: %s", r.err)
	testing.expect(t, os.exists(pj(f, f.bin, "rclone-stopped")), "rclone was not stopped")
	push, _ := got(f, "curl-stdin")
	testing.expectf(t, strings.contains(push, "status=down"), "push: %s", push)
	_, ok := ledger(f, "alpha")
	testing.expect(t, ok, "the ledger the run started is gone")
}

@(test)
a_stop_kills_a_restic_that_ignores_sigint :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	put(f, "hang-copy-internxt-alpha", "hard")
	stop_on_hang(f)
	f.opts.stop_grace = 300 * time.Millisecond
	start := time.tick_now()
	r := run(f)
	expect_code(t, r, 1)
	testing.expectf(t, time.tick_since(start) < 15 * time.Second, "the run took %v", time.tick_since(start))
	testing.expectf(t, strings.contains(r.err, "killed"), "stderr: %s", r.err)
	testing.expect(t, os.exists(pj(f, f.bin, "rclone-stopped")), "rclone was not stopped")
}

@(test)
sigterm_to_the_program_stops_the_run :: proc(t: ^testing.T) {
	f := fixture(t, "alpha")
	defer fixture_destroy(f)
	put(f, "hang-copy-internxt-alpha", "int")
	write_config(f)
	out_path := pj(f, f.dir, "job.out")
	out, oerr := os.create(out_path)
	errf, eerr := os.create(pj(f, f.dir, "job.err"))
	if oerr != nil || eerr != nil {
		testing.fail_now(t, "cannot make the output files")
	}
	env := []string{strings.concatenate({"PATH=", f.bin}, f.a), strings.concatenate({"TMPDIR=", f.dir}, f.a)}
	command := []string{pj(f, f.bin, "ravnix-restic-job"), "run", "--config", f.config}
	p: os.Process
	err: os.Error
	{
		sync.guard(&job.spawn_mutex)
		p, err = os.process_start({command = command, env = env, stdout = out, stderr = errf})
	}
	os.close(out)
	os.close(errf)
	if err != nil {
		testing.fail_now(t, "cannot start the program")
	}
	give_up :: proc(t: ^testing.T, p: os.Process, why: string) {
		_ = os.process_kill(p)
		_, _ = os.process_wait(p)
		testing.fail_now(t, why)
	}
	deadline := time.tick_add(time.tick_now(), 20 * time.Second)
	for !os.exists(pj(f, f.bin, "hanging-copy")) {
		if time.tick_diff(time.tick_now(), deadline) <= 0 {
			give_up(t, p, "the copy never started")
		}
		time.sleep(20 * time.Millisecond)
	}
	if linux.kill(linux.Pid(p.pid), .SIGTERM) != .NONE {
		give_up(t, p, "cannot send SIGTERM")
	}
	state, werr := os.process_wait(p, 30 * time.Second)
	if werr != nil || !state.exited {
		give_up(t, p, "the program did not end within 30 s of SIGTERM")
	}
	testing.expect_value(t, state.exit_code, 1)
	text, _ := got(f, "interrupted")
	testing.expect_value(t, text, "copy\n")
	testing.expect(t, os.exists(pj(f, f.bin, "rclone-stopped")), "rclone was not stopped")
	data, _ := os.read_entire_file(out_path, f.a)
	testing.expectf(t, strings.contains(string(data), "alpha stopped"), "stdout: %s", string(data))
	testing.expect_value(t, count_calls(f, "forget"), 0)
}
