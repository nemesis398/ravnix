// The tests of an Obsidian operation while Obsidian is closed on the
// laptop (R28): Obsidian's CLI then finds no app to talk to, and the
// operation waits in the queue until Obsidian runs, rather than failing.
package ravnix_link_tests

import "base:runtime"
import "core:os"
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
// goes ahead: the commit after its 15 minutes, the Obsidian operation
// only after the drop, once.
@(test)
an_operation_obsidian_is_closed_for_never_fails_and_drop_lets_it_go :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	set_case(f, OBSIDIAN_CLOSED)
	base := link.clock(f.client)
	f.client.now = base
	r := obsidian_request(f, .Delete, "Notizen/a.md")
	next := obsidian_request(f, .Delete, "Notizen/b.md")
	behind := commit_request(f, "vault: dahinter")
	expect_enqueued(f, r)
	expect_enqueued(f, next)
	expect_enqueued(f, behind)
	start_daemon(f)
	link.flush(f.client)
	f.client.now = time.time_add(base, 3 * link.LAPTOP_RETRY_GIVE_UP)
	result, _ := link.flush(f.client)
	// The commit behind it went ahead after its 15 minutes; the operation
	// stays, and the one behind it waits and has not run.
	testing.expect_value(t, result.pending, 2)
	testing.expect_value(t, result.failed, 0)
	rec, _ := record_of(f, r.id)
	testing.expect_value(t, rec.status, link.Record_Status.Retry)
	rec, _ = record_of(f, behind.id)
	testing.expect_value(t, rec.status, link.Record_Status.Done)
	for run in runs_of(f, "obsidian") {
		testing.expect_value(t, run[2], "path=Notizen/a.md")
	}
	_, has := record_of(f, next.id)
	testing.expect(t, !has)

	out := cli(f, "drop", r.id)
	testing.expectf(t, out.code == 0, "%d %s", out.code, out.err)
	rec, _ = record_of(f, r.id)
	testing.expect_value(t, rec.status, link.Record_Status.Failed)
	testing.expect(t, contains(rec.error, "dropped"), rec.error)
	set_case(f, OBSIDIAN_OPEN)
	result, _ = link.flush(f.client)
	testing.expect_value(t, result.pending, 0)
	testing.expect_value(t, read_file(f, join(f, "bin", "did")), "delete path=Notizen/b.md\n")
	rec, _ = record_of(f, next.id)
	testing.expect_value(t, rec.status, link.Record_Status.Done)
	link.flush(f.client)
	testing.expect_value(t, did_count(f), 1)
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
	// The one behind it waits for it.
	r = cli(f, "obsidian", "rename", "path=Notizen/c.md", "name=d")
	testing.expect(t, contains(r.err, "is queued, and runs after obsidian rename path=Notizen/a.md name=b"), r.err)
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
		exited  = true,
		output  = OBSIDIAN_CLOSED_TEXT + "\n",
		code    = 1,
	}
	testing.expect(t, link.obsidian_cli_no_app(r, closed))
	other := closed
	other.output = "Vault not found.\n"
	testing.expect(t, !link.obsidian_cli_no_app(r, other))
	errored := closed
	errored.output = "Error: File \"a.md\" not found.\n" + OBSIDIAN_CLOSED_TEXT + "\n"
	testing.expect(t, !link.obsidian_cli_no_app(r, errored))
	// A real timeout: the run is stopped, and why says so.
	hung := closed
	hung.exited = false
	hung.code = 0
	hung.why = "obsidian did not finish within 60.0 s and was stopped"
	testing.expect(t, !link.obsidian_cli_no_app(r, hung))
	open := r
	open.kind = .Open
	testing.expect(t, !link.obsidian_cli_no_app(open, closed))
	// The words with exit 0, or not at the start of a line, are no closed
	// Obsidian: a note may be named so.
	succeeded := closed
	succeeded.code = 0
	succeeded.success = true
	testing.expect(t, !link.obsidian_cli_no_app(r, succeeded))
	inside := closed
	inside.output = "Moved a.md to Notizen/" + OBSIDIAN_CLOSED_TEXT + ".md\n"
	testing.expect(t, !link.obsidian_cli_no_app(r, inside))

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

// A commit stuck behind an operation that waits for Obsidian goes ahead
// once it has waited 15 minutes from when the server got it, and says so;
// the operation stays in its place and runs once when Obsidian starts, and
// the operation queued after it still waits behind it.
@(test)
a_commit_goes_ahead_of_an_operation_obsidian_is_closed_for_after_15_minutes :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	note(f, "Notizen/a.md")
	note(f, "Notizen/b.md")
	set_case(f, OBSIDIAN_CLOSED)
	base := link.clock(f.client)
	f.client.now = base
	waiting := obsidian_request(f, .Delete, "Notizen/a.md")
	after := obsidian_request(f, .Delete, "Notizen/b.md")
	commit := commit_request(f, "vault: vorbei")
	for r in ([]link.Request{waiting, after, commit}) {
		expect_enqueued(f, r)
	}
	start_daemon(f)
	result, _ := link.flush(f.client)
	testing.expect_value(t, result.pending, 3)
	testing.expect_value(t, len(git_runs(f, "commit")), 0)
	r := cli(f, "status")
	testing.expect(t, contains(r.out, "then it goes ahead of it"), r.out)

	f.client.now = time.time_add(base, link.SYNC_WAIT - time.Minute)
	result, _ = link.flush(f.client)
	testing.expect_value(t, result.pending, 3)
	testing.expect_value(t, len(git_runs(f, "commit")), 0)

	f.client.now = time.time_add(base, link.SYNC_WAIT)
	result, _ = link.flush(f.client)
	testing.expect_value(t, result.done, 1)
	testing.expect_value(t, result.pending, 2)
	testing.expect_value(t, len(git_runs(f, "commit")), 1)
	testing.expect_value(t, len(runs_of(f, "obsidian")), 3)
	outcome, message := link.outcome_of(f.client, commit.id, {})
	testing.expect_value(t, outcome, link.Outcome.Done)
	testing.expect(t, contains(message, "went ahead of"), message)
	testing.expect(t, contains(message, link.describe(waiting)), message)
	testing.expect(t, contains(stderr_text(f), "goes ahead of"), stderr_text(f))
	rec, _ := record_of(f, waiting.id)
	testing.expect_value(t, rec.status, link.Record_Status.Retry)
	_, has := record_of(f, after.id)
	testing.expect(t, !has)

	// Obsidian starts: the waiting operation runs, once, then the one
	// after it, and the commit does not run again.
	set_case_in_vault(f)
	result, _ = link.flush(f.client)
	testing.expect_value(t, result.pending, 0)
	testing.expect_value(t, run_order(f), "obsidian obsidian obsidian commit obsidian obsidian")
	ops := runs_of(f, "obsidian")
	testing.expect_value(t, ops[3][2], "path=Notizen/a.md")
	testing.expect_value(t, ops[4][2], "path=Notizen/b.md")
	for x in ([]link.Request{waiting, after}) {
		rec, _ = record_of(f, x.id)
		testing.expect_value(t, rec.status, link.Record_Status.Done)
	}
	testing.expect(t, !os.exists(join(f, "vault", "Notizen", "a.md")))
	testing.expect(t, !os.exists(join(f, "vault", "Notizen", "b.md")))
	link.flush(f.client)
	testing.expect_value(t, len(runs_of(f, "obsidian")), 5)
	testing.expect_value(t, len(git_runs(f, "commit")), 1)
}

// A commit behind an operation that waits for the laptop, which is away,
// and not for Obsidian, keeps today's order, however long it waits.
@(test)
a_commit_behind_an_operation_for_a_laptop_away_keeps_its_order :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	note(f, "Notizen/a.md")
	base := link.clock(f.client)
	f.client.now = base
	op := obsidian_request(f, .Delete, "Notizen/a.md")
	commit := commit_request(f, "vault: danach")
	expect_enqueued(f, op)
	expect_enqueued(f, commit)
	f.client.now = time.time_add(base, 2 * time.Hour)
	result, _ := link.flush(f.client)
	testing.expect_value(t, result.pending, 2)
	testing.expect_value(t, len(git_runs(f, "commit")), 0)

	set_case_in_vault(f)
	start_daemon(f)
	result, _ = link.flush(f.client)
	testing.expect_value(t, result.pending, 0)
	testing.expect_value(t, run_order(f), "obsidian commit")
	outcome, message := link.outcome_of(f.client, commit.id, {})
	testing.expect_value(t, outcome, link.Outcome.Done)
	testing.expect_value(t, message, "")
}

// The laptop said Obsidian is closed and has been away since: the last it
// said holds, so the commit behind the operation still goes ahead after
// its 15 minutes, and a commit queued after that one waits its own.
@(test)
the_laptops_last_word_holds_while_it_is_away :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	set_case(f, OBSIDIAN_CLOSED)
	base := link.clock(f.client)
	f.client.now = base
	op := obsidian_request(f, .Delete, "Notizen/a.md")
	commit := commit_request(f, "vault: davor")
	expect_enqueued(f, op)
	expect_enqueued(f, commit)
	start_daemon(f)
	link.flush(f.client)
	stop_daemon(f)
	f.client.now = time.time_add(base, 10 * time.Minute)
	later := commit_request(f, "vault: spaeter")
	expect_enqueued(f, later)
	f.client.now = time.time_add(base, link.SYNC_WAIT)
	result, _ := link.flush(f.client)
	testing.expect_value(t, result.done, 1)
	testing.expect_value(t, result.pending, 2)
	rec, _ := record_of(f, commit.id)
	testing.expect_value(t, rec.status, link.Record_Status.Done)
	testing.expect(t, contains(rec.error, "went ahead of"), rec.error)
	_, has := record_of(f, later.id)
	testing.expect(t, !has)
	f.client.now = time.time_add(base, link.SYNC_WAIT + 10 * time.Minute)
	result, _ = link.flush(f.client)
	testing.expect_value(t, result.done, 1)
	testing.expect_value(t, result.pending, 1)
	testing.expect_value(t, len(git_runs(f, "commit")), 2)
}

// Obsidian's CLI says the same when Obsidian runs with its command line
// interface switched off (or the daemon has no XDG_RUNTIME_DIR): then the
// operation fails at once and names the setting, rather than waiting for
// an Obsidian that is already there.
@(test)
obsidian_running_with_its_cli_off_fails_and_names_the_setting :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	f.server.obsidian_running = proc() -> bool {return true}
	set_case(f, OBSIDIAN_CLOSED)
	start_daemon(f)
	r := obsidian_request(f, .Delete, "Notizen/a.md")
	outcome, message := link.submit(f.client, r)
	testing.expect_value(t, outcome, link.Outcome.Failed)
	testing.expect(t, contains(message, "Command line interface"), message)
	testing.expect(t, !contains(message, link.OBSIDIAN_NOT_RUNNING), message)
	rec, _ := record_of(f, r.id)
	testing.expect_value(t, rec.status, link.Record_Status.Failed)
	testing.expect_value(t, len(runs_of(f, "obsidian")), 1)
}

// A note named with the CLI's words, in a run that succeeded, is done.
@(test)
the_clis_words_in_a_note_name_of_a_successful_run_are_done :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	set_case(f, `[ "$n" = obsidian ] && { echo '` + OBSIDIAN_CLOSED_TEXT + `md'; exit 0; }` + "\n")
	start_daemon(f)
	r := obsidian_request(f, .Rename, "Notizen/a.md", name = OBSIDIAN_CLOSED_TEXT + "md")
	outcome, message := link.submit(f.client, r)
	testing.expect_value(t, outcome, link.Outcome.Done)
	testing.expect_value(t, message, "")
	rec, _ := record_of(f, r.id)
	testing.expect_value(t, rec.status, link.Record_Status.Done)
}

// Which processes count as an Obsidian of the user: its own binary, or
// Electron with Obsidian's app.asar (nixpkgs), and nothing that merely
// mentions it.
@(test)
an_obsidian_process_is_known_by_its_command_line :: proc(t: ^testing.T) {
	testing.expect(t, link.is_obsidian_cmdline("/opt/Obsidian/obsidian\x00--no-sandbox\x00"))
	testing.expect(t, link.is_obsidian_cmdline("/nix/store/x-electron/libexec/electron/electron\x00/nix/store/y-obsidian-1.14.5/share/obsidian/app.asar\x00"))
	testing.expect(t, link.is_obsidian_cmdline("/app/obsidian\x00--type=renderer\x00"))
	// Electron rewrites its command line as one string, its arguments
	// joined by spaces with no NUL between them, as a live laptop showed:
	// the main process, and a renderer whose app path is not last.
	testing.expect(t, link.is_obsidian_cmdline("/nix/store/x-electron/libexec/electron/electron --ozone-platform=wayland /nix/store/y-obsidian-1.14.5/share/obsidian/app.asar"))
	testing.expect(t, link.is_obsidian_cmdline("/nix/store/x-electron/libexec/electron/electron --type=renderer --app-path=/nix/store/y-obsidian-1.14.5/share/obsidian/app.asar --no-sandbox --lang=en-US"))
	testing.expect(t, !link.is_obsidian_cmdline("/nix/store/x-electron/libexec/electron/electron --app-path=/nix/store/z-other/share/app.asar"))
	testing.expect(t, !link.is_obsidian_cmdline("vim\x00Notizen/obsidian.md\x00"))
	testing.expect(t, !link.is_obsidian_cmdline("/run/current-system/sw/bin/ravnix-link\x00daemon\x00"))
	testing.expect(t, !link.is_obsidian_cmdline(""))
	// The scan of /proc itself: what it finds depends on the machine, so
	// only that it runs, and leaks nothing.
	_ = link.obsidian_process_runs()
}

// status, like flush, lets only the first commit behind an operation that
// waits for Obsidian wait for it; the commits after it wait behind that
// commit.
@(test)
status_names_the_held_operation_only_for_the_first_commit :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	set_case(f, OBSIDIAN_CLOSED)
	base := link.clock(f.client)
	f.client.now = base
	op := obsidian_request(f, .Delete, "Notizen/a.md")
	first := commit_request(f, "vault: eins")
	second := commit_request(f, "vault: zwei")
	for r in ([]link.Request{op, first, second}) {
		expect_enqueued(f, r)
	}
	start_daemon(f)
	result, _ := link.flush(f.client)
	testing.expect_value(t, result.pending, 3)
	r := cli(f, "status")
	testing.expect_value(t, strings.count(r.out, "then it goes ahead of it"), 1)
}
