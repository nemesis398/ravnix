// The world of ravnix-update, in the test: every program the tool runs is
// answered here by its argv[0] and recorded, as claude-roll's fake_update.
package ravnix_update_tests

import "base:runtime"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"
import ru ".."

Fake_World :: struct {
	a:       runtime.Allocator,
	calls:   [dynamic]string,
	dirs:    [dynamic]string,
	// The timeout of each call, beside calls.
	timeouts: [dynamic]time.Duration,
	// Whether each call may ask a question on the terminal, beside calls.
	asks:    [dynamic]bool,
	// What each program answers, by argv[0]; no entry is success with no output.
	answers: map[string]ru.Run_Result,
	// What one command answers, by "<dir>: <argv>" or by "<argv>" alone;
	// these come before the answers by argv[0].
	exact:   map[string]ru.Run_Result,
	// Answers in turn, by the same keys as exact and before them: each call
	// takes the next one, and the last one stays.
	seqs:    map[string][dynamic]ru.Run_Result,
	// The calls ("$ <argv>") and everything written, in one order.
	trace:   [dynamic]string,
	// What the user types, in turn; running out is the end of input.
	lines:   [dynamic]string,
	out:     [dynamic]string,
	clock:   time.Time,
	// The terminal's width; 0 is no terminal.
	columns: int,
	// How often each command that has a tick ticks, a second apart.
	ticks:   int,
	// How long each command takes besides.
	run_time: time.Duration,
	// How long the user takes for each answer.
	thinks:  time.Duration,
	// Set: git is real, and the programs around it act on its repositories
	// (git_world.odin).
	git:     ^Git_World,
}

// NO_CACHE is the cache directory of the tests. It does not exist, so no gate
// holds the lock there, and none of them reads the lock of this machine.
NO_CACHE :: "/nonexistent/ravnix-update-tests"

@(private = "file")
cache_away: sync.Once
@(private = "file")
cache_turn: sync.Mutex

// begin_cache makes dir the cache directory until end_cache. The environment
// belongs to all tests, so one that depends on the gate's lock waits its turn.
begin_cache :: proc(dir: string) {
	sync.lock(&cache_turn)
	os.set_env("XDG_CACHE_HOME", dir)
}

end_cache :: proc() {
	os.set_env("XDG_CACHE_HOME", NO_CACHE)
	sync.unlock(&cache_turn)
}

fake_world :: proc(a: runtime.Allocator) -> ^Fake_World {
	sync.once_do(&cache_away, proc() {os.set_env("XDG_CACHE_HOME", NO_CACHE)})
	w := new(Fake_World, a)
	w.a = a
	w.calls = make([dynamic]string, a)
	w.dirs = make([dynamic]string, a)
	w.timeouts = make([dynamic]time.Duration, a)
	w.asks = make([dynamic]bool, a)
	w.answers = make(map[string]ru.Run_Result, a)
	w.exact = make(map[string]ru.Run_Result, a)
	w.seqs = make(map[string][dynamic]ru.Run_Result, a)
	w.trace = make([dynamic]string, a)
	w.lines = make([dynamic]string, a)
	w.out = make([dynamic]string, a)
	w.clock = time.unix(1_800_000_000, 0)
	return w
}

world_hooks :: proc(w: ^Fake_World) -> ru.Hooks {
	return {data = w, run = world_run, now = world_now, sleep = world_sleep, read_line = world_read_line, write = world_write, is_terminal = world_terminal, columns = world_columns}
}

world_run :: proc(data: rawptr, cmd: ru.Cmd) -> ru.Run_Result {
	w := (^Fake_World)(data)
	line := strings.join(cmd.argv, " ", w.a)
	append(&w.calls, line)
	append(&w.dirs, strings.clone(cmd.dir, w.a))
	append(&w.timeouts, cmd.timeout)
	append(&w.asks, cmd.may_ask)
	append(&w.trace, strings.concatenate({"$ ", line}, w.a))
	w.clock = time.time_add(w.clock, w.run_time)
	if cmd.tick != nil {
		for _ in 0 ..< w.ticks {
			w.clock = time.time_add(w.clock, time.Second)
			cmd.tick(cmd.tick_data)
		}
	}
	if w.git != nil {
		return git_world_run(w, cmd, line)
	}
	keys := [2]string{strings.concatenate({cmd.dir, ": ", line}, w.a), line}
	for key in keys {
		if list, ok := &w.seqs[key]; ok && len(list) > 0 {
			res := list[0]
			if len(list) > 1 {
				ordered_remove(list, 0)
			}
			return res
		}
	}
	if res, ok := w.exact[strings.concatenate({cmd.dir, ": ", line}, w.a)]; ok {
		return res
	}
	if res, ok := w.exact[line]; ok {
		return res
	}
	return w.answers[cmd.argv[0]]
}

// answer_at sets what one command answers in dir ("" for any dir).
answer_at :: proc(w: ^Fake_World, dir, line: string, code: int, stdout: string, stderr := "") {
	key := line if dir == "" else strings.concatenate({dir, ": ", line}, w.a)
	w.exact[key] = answer(w, code, stdout, stderr)
}

// answer_seq sets what one command answers in dir ("" for any dir) at
// each call in turn; the last answer stays.
answer_seq :: proc(w: ^Fake_World, dir, line: string, results: ..ru.Run_Result) {
	key := line if dir == "" else strings.concatenate({dir, ": ", line}, w.a)
	list := make([dynamic]ru.Run_Result, w.a)
	append(&list, ..results)
	w.seqs[key] = list
}

// trace_index is the place of the first entry of the trace from on that
// holds text, or -1.
trace_index :: proc(w: ^Fake_World, text: string, from := 0) -> int {
	for i in max(from, 0) ..< len(w.trace) {
		if strings.contains(w.trace[i], text) {
			return i
		}
	}
	return -1
}

// count_in says how many calls in dir start with the words given.
count_in :: proc(w: ^Fake_World, dir, prefix: string) -> int {
	n := 0
	for c, i in w.calls {
		if w.dirs[i] == dir && strings.has_prefix(c, prefix) {
			n += 1
		}
	}
	return n
}

// asks_of is whether the first call starting with prefix may ask on the
// terminal; false for no such call too, so a test also checks it was made.
asks_of :: proc(w: ^Fake_World, prefix: string) -> (may_ask, found: bool) {
	for c, i in w.calls {
		if strings.has_prefix(c, prefix) {
			return w.asks[i], true
		}
	}
	return false, false
}

world_now :: proc(data: rawptr) -> time.Time {
	return (^Fake_World)(data).clock
}

world_sleep :: proc(data: rawptr, d: time.Duration) {
	w := (^Fake_World)(data)
	w.clock = time.time_add(w.clock, d)
}

world_read_line :: proc(data: rawptr) -> (string, bool) {
	w := (^Fake_World)(data)
	w.clock = time.time_add(w.clock, w.thinks)
	if len(w.lines) == 0 {
		return "", false
	}
	line := w.lines[0]
	ordered_remove(&w.lines, 0)
	return line, true
}

world_write :: proc(data: rawptr, s: string) {
	w := (^Fake_World)(data)
	append(&w.out, strings.clone(s, w.a))
	append(&w.trace, strings.clone(s, w.a))
}

world_terminal :: proc(data: rawptr) -> bool {
	return true
}

world_columns :: proc(data: rawptr) -> int {
	return (^Fake_World)(data).columns
}

// output is everything written so far.
output :: proc(w: ^Fake_World) -> string {
	return strings.concatenate(w.out[:], w.a)
}

// count says how many calls start with the words given.
count :: proc(w: ^Fake_World, prefix: string) -> int {
	n := 0
	for c in w.calls {
		if strings.has_prefix(c, prefix) {
			n += 1
		}
	}
	return n
}

// scratch makes a directory for one test, under TMPDIR.
scratch :: proc(t: ^testing.T, a: runtime.Allocator) -> string {
	tmp := os.get_env("TMPDIR", a)
	if tmp == "" {
		tmp = "/tmp"
	}
	dir, err := os.make_directory_temp(tmp, "ru-*", a)
	if err != nil {
		testing.fail_now(t, "cannot make the test's directory")
	}
	return dir
}

answer :: proc(w: ^Fake_World, code: int, stdout, stderr: string) -> ru.Run_Result {
	return {exit_code = code, stdout = transmute([]byte)strings.clone(stdout, w.a), stderr = transmute([]byte)strings.clone(stderr, w.a)}
}
