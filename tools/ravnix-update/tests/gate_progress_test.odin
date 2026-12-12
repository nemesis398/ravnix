// The gate's progress while step 5 waits: the line of the gate's journal,
// the text it becomes, how often it is read, and how long the last gate
// took.
package ravnix_update_tests

import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "core:time"
import ru ".."

// The read of the gate's journal after a push at the fake clock's start.
JOURNAL :: "journalctl --user -u " + GATE_UNIT + " --no-pager -o cat -n 1 --since @1800000000 --grep ^check\\.sh: progress "

// wait_env is merge_env on a terminal of columns cells, with step 5 begun.
wait_env :: proc(t: ^testing.T, columns: int) -> (^Env, ^Merge_World) {
	e, m := merge_env(t)
	e.w.columns = columns
	context.allocator = e.a
	ru.progress_begin(&e.r, .Merge, "pushing the branch")
	return e, m
}

// pendings sets the gate's status of NEW_SHA to n times first and then
// success.
pendings :: proc(m: ^Merge_World, n: int, first := "pending") {
	list := make([dynamic]string, m.w.a)
	for _ in 0 ..< n {
		append(&list, first)
	}
	append(&list, "success")
	m.statuses[NEW_SHA] = list
}

last_gate_file :: proc(e: ^Env) -> string {
	return filepath.join({e.dir, "last-gate"}, e.a) or_else ""
}

@(test)
parses_the_gates_line :: proc(t: ^testing.T) {
	p, ok := ru.parse_gate_progress("check.sh: progress 214 of 237, running glue-reconnect workbench-server")
	testing.expect(t, ok)
	testing.expect_value(t, p, ru.Gate_Progress{214, 237, "glue-reconnect workbench-server"})
	p, ok = ru.parse_gate_progress("check.sh: progress 237 of 237")
	testing.expect(t, ok)
	testing.expect_value(t, p, ru.Gate_Progress{237, 237, ""})
	p, ok = ru.parse_gate_progress("check.sh: progress 0 of 3, running a")
	testing.expect(t, ok)
	testing.expect_value(t, p, ru.Gate_Progress{0, 3, "a"})
}

@(test)
refuses_a_malformed_line :: proc(t: ^testing.T) {
	lines := []string {
		"",
		"-- No entries --",
		"check.sh: progress ",
		"check.sh: progress of",
		"check.sh: progress  of ",
		"check.sh: progress some of many",
		"check.sh: progress 4 of 3",
		"check.sh: progress -1 of 3",
		"check.sh: progress +1 of 3",
		"check.sh: progress 1 of -3",
		"check.sh: progress 1",
		"check.sh: progress 1 of ",
		"check.sh: progress 1 of 3,",
		"check.sh: progress 1 of 3, running",
		"check.sh: progress 1 of 3, running  ",
		"check.sh: progress 1 of 3 and more",
		"check.sh: progress 0x1 of 3",
		"check.sh: progress 1_0 of 30",
		"check.sh: progress 1 of 99999999999999999999999999",
		"check.sh: progress 18446744073709551617 of 18446744073709551618",
		" check.sh: progress 1 of 3",
		"echo check.sh: progress 1 of 3",
	}
	for line in lines {
		p, ok := ru.parse_gate_progress(line)
		testing.expectf(t, !ok, "%q is read as %v", line, p)
		testing.expect_value(t, p, ru.Gate_Progress{})
	}
}

@(test)
gate_text_of_each_state :: proc(t: ^testing.T) {
	p := ru.Gate_Progress{214, 237, "glue-reconnect"}
	testing.expect_value(t, ru.gate_text(p, true, "pending", true), "gate: 214 of 237 checks, running glue-reconnect")
	testing.expect_value(t, ru.gate_text({237, 237, ""}, true, "pending", true), "gate: 237 of 237 checks")
	testing.expect_value(t, ru.gate_text({}, false, "pending", true), "gate: pending")
	testing.expect_value(t, ru.gate_text({}, false, "", true), "gate: no status yet")
	testing.expect_value(t, ru.gate_text({}, false, "", false), "gate: the status cannot be read")
	// The status decides, so one that cannot be read is said before the checks.
	testing.expect_value(t, ru.gate_text(p, true, "", false), "gate: the status cannot be read, 214 of 237 checks, running glue-reconnect")
}

@(test)
gate_line_shows_checks_and_last_time :: proc(t: ^testing.T) {
	e, m := wait_env(t, 120)
	defer env_destroy(e)
	context.allocator = e.a
	ru.save_last_gate(e.dir, 14 * time.Minute + 50 * time.Second)
	answer_at(e.w, "", JOURNAL, 0, "check.sh: progress 214 of 237, running glue-reconnect\n")
	pendings(m, 2)
	testing.expect(t, ru.merge(&e.r))
	found := false
	for s in e.w.out {
		if strings.has_prefix(s, "\r[5/7] Merge       gate: 214 of 237 checks, running glue-reconnect  ") {
			found = true
			testing.expect(t, strings.has_suffix(s, " (last time 14)\x1b[K"), s)
		}
	}
	testing.expect(t, found, output(e.w))
	testing.expect(t, strings.contains(output(e.w), " 1 min (last time 14)"))
}

@(test)
gate_without_progress_says_pending :: proc(t: ^testing.T) {
	results := []ru.Run_Result {
		{exit_code = 1},
		{exit_code = 1, stdout = transmute([]byte)string("-- No entries --\n")},
		{stdout = transmute([]byte)string("check.sh: progress 9 of 3\n")},
		{exit_code = 127, start_error = "journalctl: not found"},
		{timed_out = true, stdout = transmute([]byte)string("check.sh: progress 1 of 3\n")},
	}
	for res in results {
		e, m := wait_env(t, 80)
		defer env_destroy(e)
		context.allocator = e.a
		e.w.answers["journalctl"] = res
		pendings(m, 3)
		testing.expect(t, ru.merge(&e.r))
		out := output(e.w)
		testing.expect(t, strings.contains(out, "\r[5/7] Merge       gate: pending  "), out)
		testing.expect(t, !strings.contains(out, " checks"), out)
		testing.expect(t, !strings.contains(out, "last time"), out)
		testing.expect_value(t, count(e.w, status_call(NEW_SHA)), 4)
	}
}

@(test)
gate_status_alone_decides :: proc(t: ^testing.T) {
	e, m := wait_env(t, 80)
	defer env_destroy(e)
	context.allocator = e.a
	e.w.answers["journalctl"] = answer(e.w, 0, "check.sh: progress 237 of 237\n", "")
	gate_statuses(m, NEW_SHA, "pending")
	append(&e.w.lines, "n")
	testing.expect(t, !ru.merge(&e.r))
	testing.expect(t, strings.contains(output(e.w), "gate: 237 of 237 checks"))
	testing.expect_value(t, count(e.w, "gh pr merge"), 0)
	testing.expect_value(t, e.r.state.merged, false)
	_, ok := ru.load_last_gate(e.dir)
	testing.expect(t, !ok)
}

@(test)
journal_is_read_every_ten_seconds_and_not_logged :: proc(t: ^testing.T) {
	e, m := wait_env(t, 80)
	defer env_destroy(e)
	context.allocator = e.a
	answer_at(e.w, "", JOURNAL, 0, "check.sh: progress 1 of 3, running a\n")
	pendings(m, 1)
	start := e.w.clock
	testing.expect(t, ru.merge(&e.r))
	testing.expect_value(t, minutes_since(e.w, start), 1)
	testing.expect_value(t, count(e.w, JOURNAL), 6)
	testing.expect_value(t, count(e.w, status_call(NEW_SHA)), 2)
	for c, i in e.w.calls {
		if strings.has_prefix(c, "journalctl") {
			testing.expect_value(t, e.w.timeouts[i], 5 * time.Second)
		}
	}
	log := strings.to_string(e.log)
	testing.expect(t, strings.contains(log, "gh api"))
	testing.expect(t, !strings.contains(log, "journalctl") && !strings.contains(log, "check.sh: progress"), log)
	// The line moves each second, in place.
	drawn := 0
	for s in e.w.out {
		if strings.contains(s, "gate: 1 of 3 checks, running a") {
			drawn += 1
			testing.expect(t, strings.has_prefix(s, "\r") && !strings.contains(s, "\n"), s)
		}
	}
	testing.expect_value(t, drawn, 60)
}

@(test)
a_slow_journal_does_not_stretch_the_minute :: proc(t: ^testing.T) {
	e, m := wait_env(t, 80)
	defer env_destroy(e)
	context.allocator = e.a
	// Each read takes 5 s: reads at 0, 15, 30 and 45 s of the minute.
	e.w.run_time = 5 * time.Second
	pendings(m, 1)
	testing.expect(t, ru.merge(&e.r))
	testing.expect_value(t, count(e.w, "journalctl"), 4)
}

@(test)
last_gate_is_saved_after_a_gate_this_run_pushed :: proc(t: ^testing.T) {
	{
		e, m := wait_env(t, 80)
		defer env_destroy(e)
		context.allocator = e.a
		pendings(m, 14)
		testing.expect(t, ru.merge(&e.r))
		minutes, ok := ru.load_last_gate(e.dir)
		testing.expect(t, ok)
		testing.expect_value(t, minutes, 14)
		data, err := os.read_entire_file(last_gate_file(e), e.a)
		testing.expect(t, err == nil)
		testing.expect_value(t, string(data), "840\n")
	}
	{
		// A resume without a new push did not see the gate begin.
		e, m := wait_env(t, 80)
		defer env_destroy(e)
		context.allocator = e.a
		e.r.state.pushed_sha = NEW_SHA
		e.r.state.pushed_at = time.to_unix_seconds(e.w.clock)
		pendings(m, 3)
		testing.expect(t, ru.merge(&e.r))
		testing.expect(t, !os.exists(last_gate_file(e)))
	}
	{
		// Green at the first look: that gate ran before this push.
		e, m := wait_env(t, 80)
		defer env_destroy(e)
		context.allocator = e.a
		pendings(m, 0)
		testing.expect(t, ru.merge(&e.r))
		testing.expect(t, !os.exists(last_gate_file(e)))
	}
	{
		// Started by hand at minute 10, green at minute 13.
		e, m := wait_env(t, 80)
		defer env_destroy(e)
		context.allocator = e.a
		pendings(m, 13, "")
		testing.expect(t, ru.merge(&e.r))
		testing.expect_value(t, count(e.w, "systemd-run"), 1)
		minutes, ok := ru.load_last_gate(e.dir)
		testing.expect(t, ok)
		testing.expect_value(t, minutes, 3)
	}
}

@(test)
a_malformed_last_gate_gives_no_hint :: proc(t: ^testing.T) {
	for text in ([]string{"", "\n", "soon\n", "-840\n", "840 s\n", "840\n840\n", "99999999999999999999999\n"}) {
		e, m := wait_env(t, 80)
		defer env_destroy(e)
		context.allocator = e.a
		testing.expect(t, os.write_entire_file(last_gate_file(e), text) == nil)
		_, ok := ru.load_last_gate(e.dir)
		testing.expectf(t, !ok, "%q is read", text)
		pendings(m, 1)
		testing.expect(t, ru.merge(&e.r))
		testing.expect(t, strings.contains(output(e.w), "gate: pending"))
		testing.expect(t, !strings.contains(output(e.w), "last time"))
	}
}

@(test)
no_terminal_says_one_line_a_minute :: proc(t: ^testing.T) {
	e, m := wait_env(t, 0)
	defer env_destroy(e)
	context.allocator = e.a
	pendings(m, 5)
	start := e.w.clock
	before := len(e.w.out)
	testing.expect(t, ru.merge(&e.r))
	testing.expect_value(t, minutes_since(e.w, start), 5)
	// Five lines of the wait and the step's result, nothing between.
	testing.expect_value(t, len(e.w.out) - before, 6)
	testing.expect_value(t, e.w.out[before], "ravnix-update: waiting for ravnix/gate on abcdef012345: pending, 0 of 90 minutes\n")
	testing.expect_value(t, strings.count(output(e.w), "waiting for ravnix/gate on abcdef012345"), 5)
	testing.expect(t, !strings.contains(output(e.w), "\r"))
}

@(test)
merge_says_what_it_does :: proc(t: ^testing.T) {
	e, m := wait_env(t, 80)
	defer env_destroy(e)
	context.allocator = e.a
	e.w.ticks = 1
	pendings(m, 1)
	testing.expect(t, ru.merge(&e.r))
	expect_text_order(
		t,
		output(e.w),
		"pushing the branch",
		"looking for the pull request",
		"opening the pull request",
		"gate: pending",
		"merging",
		"bringing main up",
		"[5/7] Merge       pull request 12 merged",
	)
	testing.expect(t, strings.has_suffix(output(e.w), "\n"))
}

@(test)
merge_without_a_number_says_so :: proc(t: ^testing.T) {
	e, _ := wait_env(t, 0)
	defer env_destroy(e)
	context.allocator = e.a
	e.r.state.merged = true
	testing.expect(t, ru.merge(&e.r))
	testing.expect(t, strings.contains(output(e.w), "[5/7] Merge       pull request merged  "), output(e.w))
}

// A run whose merge GitHub took already pushes nothing and must not say so,
// whether the state knows of the merge or only GitHub does.
@(test)
a_resume_after_the_merge_says_no_push :: proc(t: ^testing.T) {
	for merged in ([]bool{true, false}) {
		e := run_env(t, BUMP)
		defer env_destroy(e)
		context.allocator = e.a
		e.w.columns = 80
		e.w.ticks = 1
		save_of(t, e, {step = .Merge, branch = BUMP, pr = 12, pushed_sha = TIP_SHA, pushed_at = 1_799_999_000, merged = merged, log = "old.log"})
		answer_at(e.w, RAVNIX, PR_VIEW, 0, "12 MERGED " + TIP_SHA + "\n")
		append(&e.w.lines, "", "")
		testing.expect_value(t, run_of(e), 0)
		out := output(e.w)
		testing.expect_value(t, count(e.w, "git push -u"), 0)
		testing.expect(t, !strings.contains(out, "pushing the branch"), out)
		testing.expect(t, !strings.contains(out, "opening the pull request"), out)
		expect_text_order(t, out, "[5/7] Merge       bringing main up", "[5/7] Merge       pull request 12 merged")
	}
}
