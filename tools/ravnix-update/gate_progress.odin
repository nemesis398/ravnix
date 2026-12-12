// How far the gate is while step 5 waits for it: the newest progress line
// of scripts/check.sh in the journal of the gate's unit, and how long the
// last green gate took, kept in the state directory. It is for the live line
// only; what cannot be read is not shown, and the status on GitHub alone
// decides the merge (merge.odin).
package ravnix_update

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"

LAST_GATE_FILE :: "last-gate"
PROGRESS_PREFIX :: "check.sh: progress "
JOURNAL_TIMEOUT :: 5 * time.Second
// The journal is read at each tenth second of the wait.
JOURNAL_EVERY :: 10

Gate_Progress :: struct {
	done, total: int,
	// The names of the running checks, a space between two; "" for none.
	running:     string,
}

// parse_gate_progress reads a progress line of scripts/check.sh,
// "check.sh: progress <done> of <total>" with ", running <name> <name>"
// behind it while a check runs. running is a part of line.
parse_gate_progress :: proc(line: string) -> (p: Gate_Progress, ok: bool) {
	if !strings.has_prefix(line, PROGRESS_PREFIX) {
		return
	}
	counts, comma, names := strings.partition(line[len(PROGRESS_PREFIX):], ", running ")
	done, _, total := strings.partition(counts, " of ")
	d := parse_count(done) or_return
	n := parse_count(total) or_return
	running := strings.trim_space(names)
	if d > n || (comma != "" && running == "") {
		return
	}
	return {d, n, running}, true
}

// parse_count reads a whole number of one to nine digits and nothing else,
// so none overflows.
@(private = "file")
parse_count :: proc(text: string) -> (n: int, ok: bool) {
	if len(text) < 1 || len(text) > 9 {
		return
	}
	for c in transmute([]byte)text {
		if c < '0' || c > '9' {
			return 0, false
		}
		n = n * 10 + int(c - '0')
	}
	return n, true
}

// status_text is the gate's status in words; state is "" when it has none.
status_text :: proc(state: string, status_read: bool) -> string {
	if !status_read {
		return "the status cannot be read"
	}
	return state if state != "" else "no status yet"
}

// gate_text is the live line's text while the gate runs: its checks when
// they are known, else its status. A status that cannot be read is always
// said, since the merge waits for it.
gate_text :: proc(p: Gate_Progress, known: bool, state: string, status_read: bool) -> string {
	if !known {
		return fmt.tprintf("gate: %s", status_text(state, status_read))
	}
	unread := fmt.tprintf("%s, ", status_text(state, status_read)) if !status_read else ""
	running := fmt.tprintf(", running %s", p.running) if p.running != "" else ""
	return fmt.tprintf("gate: %s%d of %d checks%s", unread, p.done, p.total, running)
}

// load_last_gate is how many minutes the last green gate took; not ok when
// none is known.
load_last_gate :: proc(dir: string) -> (minutes: int, ok: bool) {
	path, _ := filepath.join({dir, LAST_GATE_FILE}, context.temp_allocator)
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil {
		return
	}
	seconds := parse_count(strings.trim_suffix(string(data), "\n")) or_return
	return seconds / 60, true
}

// save_last_gate keeps d for the next run. It is a hint, so a failure to
// write it is nothing to say.
save_last_gate :: proc(dir: string, d: time.Duration) {
	path, _ := filepath.join({dir, LAST_GATE_FILE}, context.temp_allocator)
	_ = os.write_entire_file(path, fmt.tprintf("%d\n", int(time.duration_seconds(d))))
}

// watch_gate fills the time between two looks at the gate's status, a
// GATE_POLL, and keeps the live line moving. It ends on the clock, as a
// read of the journal takes time too, and after as many seconds of sleep,
// for a clock that was set back.
watch_gate :: proc(r: ^Runner, unit, state: string, status_read: bool, hint: string) {
	end := time.time_add(hnow(r.hooks), GATE_POLL)
	for second in 0 ..< int(GATE_POLL / time.Second) {
		if time.diff(hnow(r.hooks), end) <= 0 {
			return
		}
		if second % JOURNAL_EVERY == 0 {
			show_gate(r, unit, state, status_read, hint)
		} else {
			progress_tick(r)
		}
		hsleep(r.hooks, time.Second)
	}
}

// show_gate reads the newest progress line of the gate's unit since the
// push and puts it on the live line. It stays out of the log, which would
// get hundreds of them, and what it allocates goes at once.
@(private = "file")
show_gate :: proc(r: ^Runner, unit, state: string, status_read: bool, hint: string) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	since := fmt.tprintf("@%d", r.state.pushed_at)
	cmd := Cmd {
		argv    = {"journalctl", "--user", "-u", unit, "--no-pager", "-o", "cat", "-n", "1", "--since", since, "--grep", `^check\.sh: progress `},
		timeout = JOURNAL_TIMEOUT,
	}
	res: Run_Result
	{
		// Only the output: progress_text keeps its copies in the run's own.
		context.allocator = context.temp_allocator
		res = hrun(r.hooks, cmd)
	}
	p: Gate_Progress
	known := false
	if succeeded(res) {
		p, known = parse_gate_progress(strings.trim_suffix(string(res.stdout), "\n"))
	}
	progress_text(r, gate_text(p, known, state, status_read), hint)
}
