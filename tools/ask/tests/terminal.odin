// A pseudo terminal for the chat. The chat needs a process of its own, with
// this terminal as its controlling one, so the test program starts itself
// again: with ASK_TEST_TERMINAL in its environment it is ask and no test.
package ask_tests

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:sys/linux"
import "core:sys/posix"
import "core:testing"
import "core:time"
import "core:unicode/utf8"
import ask ".."

TERMINAL :: "ASK_TEST_TERMINAL"
STATE :: "ASK_TEST_STATE"
SITE :: "ASK_TEST_SITE"

@(init)
be_ask :: proc "contextless" () {
	context = runtime.default_context()
	path := os.get_env(TERMINAL, context.allocator)
	if path == "" {
		return
	}
	// The first terminal that the leader of a session opens is its own.
	posix.setsid()
	fd := posix.open(strings.clone_to_cstring(path), {.RDWR})
	for to in 0 ..< 3 {
		posix.dup2(fd, posix.FD(to))
	}
	posix.close(fd)
	site := [1]ask.Fake_Host{{name = "page.example"}}
	if port, ok := strconv.parse_int(os.get_env(SITE, context.allocator), 10); ok && port != 0 {
		site[0].port = port
		ask.fake_hosts = site[:]
	}
	os.exit(ask.run(os.args[1:], {state_home = os.get_env(STATE, context.allocator), input = os.stdin}, os.stdout, os.stderr))
}

// Term is the terminal: what is typed into it, and a screen that knows the
// few sequences the chat may use. Any other one fails the test.
Term :: struct {
	f:       ^Fixture,
	near:    posix.FD, // the test's side
	far:     posix.FD, // held open, to read the mode after the chat
	mode:    posix.termios, // before the chat
	process: os.Process,
	// The screen. A wide character fills a second cell with 0.
	cells:   [dynamic][dynamic]rune,
	row:     int,
	column:  int,
	columns: int,
	height:  int,
	paste:   bool, // pastes are marked
	pending: [dynamic]u8, // a sequence or a character that is not whole yet
	raw:     [dynamic]u8,
}

WAIT :: 15 * time.Second

term_start :: proc(f: ^Fixture, args: ..string, columns := 70, height := 24) -> ^Term {
	t := new(Term)
	t.f = f
	t.near = posix.posix_openpt({.RDWR, .NOCTTY, .CLOEXEC})
	if t.near < 0 || posix.grantpt(t.near) != .OK || posix.unlockpt(t.near) != .OK {
		testing.fail_now(f.t, "there is no pseudo terminal")
	}
	number: i32
	linux.ioctl(linux.Fd(t.near), 0x80045430, uintptr(&number)) // TIOCGPTN
	path := fmt.aprintf("/dev/pts/%d", number)
	t.far = posix.open(strings.clone_to_cstring(path), {.RDWR, .NOCTTY, .CLOEXEC})
	posix.tcgetattr(t.far, &t.mode)
	term_size(t, columns, height)
	append(&t.cells, make([dynamic]rune))
	put(f, "ask.json", config_text(f))
	command := make([dynamic]string)
	append(&command, "/proc/self/exe", "--config", in_dir(f, "ask.json"))
	append(&command, ..args)
	env := [?]string {
		fmt.aprintf("%s=%s", TERMINAL, path),
		fmt.aprintf("%s=%s", STATE, in_dir(f, "state")),
		fmt.aprintf("%s=%d", SITE, f.site),
		fmt.aprintf("PATH=%s", os.get_env("PATH", f.a)),
	}
	sync.guard(&ask.spawn_mutex)
	err: os.Error
	t.process, err = os.process_start({command = command[:], env = env[:]})
	testing.expect_value(f.t, err, nil)
	return t
}

term_size :: proc(t: ^Term, columns, height: int) {
	size := [4]u16{u16(height), u16(columns), 0, 0}
	linux.ioctl(linux.Fd(t.near), 0x5414, uintptr(&size)) // TIOCSWINSZ
	t.columns, t.height = columns, height
}

// term_end waits for the chat to end and looks at what it left behind.
term_end :: proc(t: ^Term, code: int, loc := #caller_location) {
	state, err := os.process_wait(t.process, WAIT)
	if err != nil {
		_ = os.process_kill(t.process)
		_, _ = os.process_wait(t.process, WAIT)
	}
	testing.expectf(t.f.t, err == nil, "the chat does not end: %v", err, loc = loc)
	testing.expect_value(t.f.t, state.exit_code, code, loc = loc)
	if t.near >= 0 {
		read_term(t, 0)
		testing.expect(t.f.t, !t.paste, "pastes are still marked", loc = loc)
		mode: posix.termios
		posix.tcgetattr(t.far, &mode)
		testing.expect(t.f.t, mode == t.mode, "the terminal has another mode", loc = loc)
		posix.close(t.near)
	}
	posix.close(t.far)
}

keys :: proc(t: ^Term, typed: string) {
	rest := transmute([]u8)typed
	for len(rest) > 0 {
		n := posix.write(t.near, raw_data(rest), len(rest))
		if n < 0 {
			testing.fail_now(t.f.t, "cannot type")
		}
		rest = rest[n:]
	}
}

// see waits until the screen holds a text, and see_end until it ends with it.
see :: proc(t: ^Term, text: string, loc := #caller_location) {
	wait_screen(t, text, strings.contains, loc)
}

see_end :: proc(t: ^Term, text: string, loc := #caller_location) {
	wait_screen(t, text, strings.has_suffix, loc)
}

@(private = "file")
wait_screen :: proc(t: ^Term, text: string, holds: proc(screen, text: string) -> bool, loc := #caller_location) {
	for start := time.tick_now(); !holds(screen(t), text); {
		if time.tick_since(start) > WAIT {
			_ = os.process_kill(t.process)
			testing.expectf(t.f.t, false, "%q is not on the screen:\n%s", text, screen(t), loc = loc)
			testing.fail_now(t.f.t)
		}
		read_term(t, 50)
	}
}

// screen is all that was written, also what has scrolled away.
screen :: proc(t: ^Term) -> string {
	b: strings.Builder
	for row, i in t.cells {
		if i > 0 {
			strings.write_byte(&b, '\n')
		}
		for r in row {
			if r != 0 {
				strings.write_rune(&b, r)
			}
		}
	}
	return strings.to_string(b)
}

read_term :: proc(t: ^Term, wait_ms: i32) {
	buf: [4096]u8
	for wait := wait_ms; ; wait = 0 {
		fds := [1]linux.Poll_Fd{{fd = linux.Fd(t.near), events = {.IN}}}
		if n, _ := linux.poll(fds[:], wait); n <= 0 || .IN not_in fds[0].revents {
			return
		}
		n := posix.read(t.near, raw_data(buf[:]), len(buf))
		if n <= 0 {
			return
		}
		append(&t.raw, ..buf[:n])
		append(&t.pending, ..buf[:n])
		for {
			used := show(t, string(t.pending[:]))
			if used == 0 {
				break
			}
			remove_range(&t.pending, 0, used)
		}
	}
}

// show does what the start of data says and returns its length, 0 when it is
// not whole.
@(private = "file")
show :: proc(t: ^Term, data: string) -> int {
	if data == "" {
		return 0
	}
	switch data[0] {
	case '\r':
		t.column = 0
		return 1
	case '\n':
		go_down(t)
		return 1
	case 0x1b:
		end := strings.index_any(data[1:], "ABCDEFGHJKhlm")
		if end < 0 {
			testing.expectf(t.f.t, len(data) < 20, "a strange sequence: %q", data)
			return 0
		}
		sequence := data[1:end + 2]
		number := 0
		for c in sequence {
			if c >= '0' && c <= '9' {
				number = number * 10 + int(c - '0')
			}
		}
		switch {
		case sequence == "[?2004h", sequence == "[?2004l":
			t.paste = sequence == "[?2004h"
		case sequence == "[J":
			for len(t.cells) > t.row + 1 {
				pop(&t.cells)
			}
			resize(&t.cells[t.row], min(t.column, len(t.cells[t.row])))
		case sequence == "[2m", sequence == "[0m", sequence == "[1;95m":
		case strings.has_suffix(sequence, "A"):
			t.row = max(t.row - number, len(t.cells) - t.height, 0)
		case strings.has_suffix(sequence, "C"):
			t.column = min(t.column + number, t.columns - 1)
		case:
			testing.expectf(t.f.t, false, "a strange sequence: %q", sequence)
		}
		return end + 2
	}
	if !utf8.full_rune_in_string(data) {
		return 0
	}
	r, size := utf8.decode_rune(data)
	testing.expectf(t.f.t, r >= ' ' && r != utf8.RUNE_ERROR && !(r >= 0x7f && r < 0xa0), "%q reached the terminal", data[:size])
	_, _, width := utf8.grapheme_count(data[:size])
	if t.column + width > t.columns {
		t.column = 0
		go_down(t)
	}
	row := &t.cells[t.row]
	if width == 0 {
		append(row, r) // a mark on the one before it
		return size
	}
	for len(row) < t.column + width {
		append(row, ' ')
	}
	row[t.column] = r
	for i in 1 ..< width {
		row[t.column + i] = 0
	}
	t.column += width
	return size
}

@(private = "file")
go_down :: proc(t: ^Term) {
	t.row += 1
	if t.row == len(t.cells) {
		append(&t.cells, make([dynamic]rune))
	}
}
