// The tests of an Obsidian operation while Obsidian is closed on the
// laptop (R28): Obsidian's CLI then finds no app to talk to, and the
// operation waits in the queue until Obsidian runs, rather than failing.
package ravnix_link_tests

import "base:runtime"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"
import "core:time"
import link ".."

// What Obsidian's CLI (1.14.5) prints, and its exit, when Obsidian is not
// running.
OBSIDIAN_CLOSED_TEXT :: "The CLI is unable to find Obsidian. Please make sure Obsidian is running and try again."
OBSIDIAN_CLOSED :: `[ "$n" = obsidian ] && { echo '` + OBSIDIAN_CLOSED_TEXT + `'; exit 1; }` + "\n"
// An Obsidian that runs: each operation it does is a line in $d/did.
OBSIDIAN_OPEN :: `[ "$n" = obsidian ] && echo "$1 $2" >>"$d/did"` + "\n"

did_count :: proc(f: ^Fixture) -> int {
	return strings.count(read_file(f, join(f, "bin", "did")), "\n")
}

// The daemon answers retry with the reason, not failed; the server keeps
// it, and once Obsidian runs the same request runs, once, even when it is
// delivered again (the server lost the answer, the daemon restarted).
@(test)
an_operation_while_obsidian_is_closed_waits_and_runs_once_when_it_starts :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	set_case(f, OBSIDIAN_CLOSED)
	start_daemon(f)
	r := obsidian_request(f, .Rename, "Notizen/a.md", name = "b")
	outcome, message := link.submit(f.client, r)
	testing.expect_value(t, outcome, link.Outcome.Retrying)
	testing.expect(t, contains(message, link.OBSIDIAN_NOT_RUNNING), message)
	rec, _ := record_of(f, r.id)
	testing.expect_value(t, rec.status, link.Record_Status.Retry)
	testing.expect_value(t, rec.error, link.OBSIDIAN_NOT_RUNNING)
	// Still closed: it waits again, and acked does not grow by a line a try.
	acked := len(read_file(f, join(f, "state", "acked")))
	result, _ := link.flush(f.client)
	testing.expect_value(t, result.pending, 1)
	testing.expect_value(t, result.failed, 0)
	testing.expect_value(t, len(read_file(f, join(f, "state", "acked"))), acked)
	testing.expect_value(t, len(runs_of(f, "obsidian")), 2)

	// Obsidian starts, and the daemon restarts on the way: the seen file
	// says the request never ran, so it runs now.
	stop_daemon(f)
	set_case(f, OBSIDIAN_OPEN)
	start_daemon(f)
	result, _ = link.flush(f.client)
	testing.expect_value(t, result.done, 1)
	testing.expect_value(t, result.pending, 0)
	testing.expect_value(t, did_count(f), 1)
	rec, _ = record_of(f, r.id)
	testing.expect_value(t, rec.status, link.Record_Status.Done)

	// Delivered again, as after a server that lost the answer: its outcome
	// is gone and the request queued anew. Done, and not run.
	write_file(f, join(f, "state", "acked"), "")
	expect_enqueued(f, r)
	stop_daemon(f)
	start_daemon(f)
	result, _ = link.flush(f.client)
	testing.expect_value(t, result.done, 1)
	testing.expect_value(t, did_count(f), 1)
}

// The vault's stream waits behind it, in order; an open passes it. status
// says why it waits.
@(test)
the_vault_waits_in_order_behind_an_operation_obsidian_is_closed_for :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	note(f, "Notizen/a.md")
	note(f, "Notizen/b.md")
	set_case(f, OBSIDIAN_CLOSED)
	first := obsidian_request(f, .Delete, "Notizen/a.md")
	second := open_request(f, "https://example.org/danach")
	third := obsidian_request(f, .Delete, "Notizen/b.md")
	commit := commit_request(f, "vault: weg")
	for r in ([]link.Request{first, second, third, commit}) {
		expect_enqueued(f, r)
	}
	start_daemon(f)
	result, _ := link.flush(f.client)
	testing.expect_value(t, result.pending, 3)
	testing.expect_value(t, run_order(f), "obsidian xdg-open")
	r := cli(f, "status")
	testing.expect(t, contains(r.out, "3 requests wait"), r.out)
	testing.expect(t, contains(r.out, link.OBSIDIAN_NOT_RUNNING), r.out)
	testing.expect_value(t, strings.count(r.out, link.OBSIDIAN_NOT_RUNNING), 1)

	set_case_in_vault(f)
	result, _ = link.flush(f.client)
	testing.expect_value(t, result.pending, 0)
	testing.expect_value(t, run_order(f), "obsidian xdg-open obsidian obsidian commit")
	for x in ([]link.Request{first, third, commit}) {
		rec, _ := record_of(f, x.id)
		testing.expect_value(t, rec.status, link.Record_Status.Done)
	}
}

// Obsidian closed for longer than a missing program may take (six hours)
// fails nothing; drop still lets the request go, and what is behind it
// goes ahead.
@(test)
an_operation_obsidian_is_closed_for_never_fails_and_drop_lets_it_go :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	set_case(f, OBSIDIAN_CLOSED)
	base := link.clock(f.client)
	f.client.now = base
	r := obsidian_request(f, .Delete, "Notizen/a.md")
	behind := commit_request(f, "vault: dahinter")
	expect_enqueued(f, r)
	expect_enqueued(f, behind)
	start_daemon(f)
	link.flush(f.client)
	f.client.now = time.time_add(base, 3 * link.LAPTOP_RETRY_GIVE_UP)
	result, _ := link.flush(f.client)
	testing.expect_value(t, result.pending, 2)
	testing.expect_value(t, result.failed, 0)
	rec, _ := record_of(f, r.id)
	testing.expect_value(t, rec.status, link.Record_Status.Retry)

	out := cli(f, "drop", r.id)
	testing.expectf(t, out.code == 0, "%d %s", out.code, out.err)
	rec, _ = record_of(f, r.id)
	testing.expect_value(t, rec.status, link.Record_Status.Failed)
	testing.expect(t, contains(rec.error, "dropped"), rec.error)
	link.flush(f.client)
	rec, _ = record_of(f, behind.id)
	testing.expect_value(t, rec.status, link.Record_Status.Done)
}

// The server's command says the operation is queued until Obsidian runs,
// and exits 0.
@(test)
the_obsidian_command_says_it_waits_for_obsidian_and_exits_0 :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	set_case(f, OBSIDIAN_CLOSED)
	start_daemon(f)
	r := cli(f, "obsidian", "rename", "path=Notizen/a.md", "name=b")
	testing.expectf(t, r.code == 0, "%d %s", r.code, r.err)
	testing.expect(t, contains(r.err, "queued until Obsidian runs"), r.err)
	testing.expect(t, contains(r.err, link.OBSIDIAN_NOT_RUNNING), r.err)
	testing.expect(t, !contains(r.err, "commit"), r.err)
}

// What is no closed Obsidian still fails as before: an Error: line, a
// failing exit with another message, a run that hangs. The message counts
// only from a run that ended.
@(test)
only_obsidian_closed_is_waited_for :: proc(t: ^testing.T) {
	r := link.Request {
		kind = .Obsidian,
		op   = .Rename,
		path = "a.md",
		name = "b",
	}
	closed := link.Program_Run {
		started = true,
		output  = OBSIDIAN_CLOSED_TEXT + "\n",
		code    = 1,
	}
	testing.expect(t, link.obsidian_not_running(r, closed))
	other := closed
	other.output = "Vault not found.\n"
	testing.expect(t, !link.obsidian_not_running(r, other))
	errored := closed
	errored.output = "Error: File \"a.md\" not found.\n" + OBSIDIAN_CLOSED_TEXT + "\n"
	testing.expect(t, !link.obsidian_not_running(r, errored))
	hung := closed
	hung.running = true
	testing.expect(t, !link.obsidian_not_running(r, hung))
	open := r
	open.kind = .Open
	testing.expect(t, !link.obsidian_not_running(open, closed))

	f := fixture(t)
	defer fixture_destroy(f)
	start_daemon(f)
	set_case(f, `[ "$n" = obsidian ] && { echo 'Vault not found.'; exit 1; }` + "\n")
	outcome, message := link.submit(f.client, obsidian_request(f, .Delete, "a.md"))
	testing.expect_value(t, outcome, link.Outcome.Failed)
	testing.expect(t, contains(message, "Vault not found."), message)
	set_case(f, `[ "$n" = obsidian ] && echo 'Error: File "b.md" not found.'` + "\n")
	outcome, message = link.submit(f.client, obsidian_request(f, .Delete, "b.md"))
	testing.expect_value(t, outcome, link.Outcome.Failed)
	testing.expect(t, contains(message, "Error:"), message)
}

// The delivery service tries again on its backoff, so an operation queued
// while Obsidian is closed runs, once, soon after Obsidian starts.
@(test)
the_service_runs_an_operation_soon_after_obsidian_starts :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	set_case(f, OBSIDIAN_CLOSED)
	start_daemon(f)
	r := obsidian_request(f, .Delete, "Notizen/a.md")
	stop := false
	worker := thread.create_and_start_with_poly_data2(f, &stop, proc(f: ^Fixture, stop: ^bool) {
			defer runtime.default_temp_allocator_destroy(&runtime.global_default_temp_allocator_data)
			link.deliver(f.client, stop, 50)
		}, context)
	expect_enqueued(f, r)
	deadline := time.tick_now()
	for len(runs_of(f, "obsidian")) == 0 && time.tick_since(deadline) < 5 * time.Second {
		time.sleep(20 * time.Millisecond)
	}
	set_case(f, OBSIDIAN_OPEN)
	deadline = time.tick_now()
	for did_count(f) == 0 && time.tick_since(deadline) < 10 * time.Second {
		time.sleep(20 * time.Millisecond)
	}
	time.sleep(300 * time.Millisecond)
	sync.atomic_store(&stop, true)
	thread.join(worker)
	thread.destroy(worker)
	testing.expect_value(t, did_count(f), 1)
	rec, _ := record_of(f, r.id)
	testing.expect_value(t, rec.status, link.Record_Status.Done)
}
