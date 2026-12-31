// What the user sees while a run works: one live line per step, which says
// what the step does and since when and is redrawn in place, and a desktop
// notification when the tool waits for an answer. Every text of a run goes
// through say or prompt, so no text lands on the live line and no tick draws
// over a text. Nothing here stops a run or decides anything.
package ravnix_update

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:time"
import "core:unicode"

// A prompt sends a notification when the last answer is this long ago;
// whoever answered a moment ago still looks at the screen.
NOTIFY_AFTER :: 30 * time.Second
NOTIFY_TIMEOUT :: 5 * time.Second

// The cells the step's name is padded to, and the least between a text and
// its time.
NAME_WIDTH :: 11
TIME_GAP :: 2
// A hint that leaves the text fewer cells than this is dropped.
MIN_TEXT :: 10
// The columns a line is laid out for when there is no terminal.
PLAIN_COLUMNS :: 80

Progress :: struct {
	step:        Step,
	// active is set from progress_begin to progress_end or a stop; drawn,
	// while the live line stands on the cursor's row.
	active:      bool,
	drawn:       bool,
	// Copies the runner owns.
	text:        string,
	hint:        string,
	// When the step began, and when the user last answered (or the run began).
	started:     time.Time,
	last_answer: time.Time,
}

// hcolumns is the terminal's width, 0 when standard output is no terminal
// or one that cannot redraw a line (TERM=dumb). It is asked at each redraw,
// so a window that was resized is right at the next one. A terminal that
// does not know its size counts as 80 columns.
hcolumns :: proc(h: Hooks) -> int {
	if h.columns != nil {
		return h.columns(h.data)
	}
	if os.get_env("TERM", context.temp_allocator) == "dumb" {
		return 0
	}
	// struct winsize: rows, columns, and both in pixels.
	size: [4]u16
	if int(linux.ioctl(linux.STDOUT_FILENO, linux.TIOCGWINSZ, uintptr(&size))) != 0 {
		return 0
	}
	return int(size[1]) if size[1] > 0 else PLAIN_COLUMNS
}

// progress_begin starts the line of step with what it does first. Without a
// terminal it is one plain line.
progress_begin :: proc(r: ^Runner, step: Step, text: string) {
	break_line(r)
	r.progress.step = step
	r.progress.active = true
	r.progress.started = hnow(r.hooks)
	set_text(r, text, "")
	if hcolumns(r.hooks) == 0 {
		hwrite(r.hooks, fmt.tprintf("%s\n", live_line(step, text, 0, "", 0)))
		return
	}
	draw(r, text, "")
}

// progress_text says what the step does now; hint follows the time. Without
// a terminal it writes nothing.
progress_text :: proc(r: ^Runner, text: string, hint := "") {
	if !r.progress.active {
		return
	}
	set_text(r, text, hint)
	progress_tick(r)
}

// progress_tick redraws the live line, for its time.
progress_tick :: proc(r: ^Runner) {
	if r.progress.active {
		draw(r, r.progress.text, r.progress.hint)
	}
}

// progress_end leaves the step's line with its result and how long it took.
progress_end :: proc(r: ^Runner, result: string) {
	if !r.progress.active {
		return
	}
	if hcolumns(r.hooks) == 0 {
		hwrite(r.hooks, fmt.tprintf("%s\n", live_line(r.progress.step, result, time.diff(r.progress.started, hnow(r.hooks)), "", 0)))
	} else {
		draw(r, result, "", "\n")
	}
	r.progress.active = false
	r.progress.drawn = false
	set_text(r, "", "")
}

@(private = "file")
set_text :: proc(r: ^Runner, text, hint: string) {
	// Cloned first: text may be the one that is set already.
	new_text, new_hint := strings.clone(text), strings.clone(hint)
	delete(r.progress.text)
	delete(r.progress.hint)
	r.progress.text, r.progress.hint = new_text, new_hint
}

// draw writes the line over the one on the cursor's row, and then end. What
// it allocates goes at once: a run of hours draws thousands of lines.
@(private = "file")
draw :: proc(r: ^Runner, text, hint: string, end := "") {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	columns := hcolumns(r.hooks)
	if columns == 0 {
		return
	}
	line := live_line(r.progress.step, text, time.diff(r.progress.started, hnow(r.hooks)), hint, columns)
	hwrite(r.hooks, strings.concatenate({"\r", line, "\x1b[K", end}, context.temp_allocator))
	r.progress.drawn = true
}

// break_line ends a drawn live line, so what follows has a row of its own.
break_line :: proc(r: ^Runner) {
	if r.progress.drawn {
		hwrite(r.hooks, "\n")
		r.progress.drawn = false
	}
}

// live_line is the line of step: its number and name, the text, and at the
// right end the time with the hint behind it. It is one cell shorter than
// columns, so it never wraps: the text is cut first, then the hint goes.
// With columns 0 nothing is cut.
live_line :: proc(step: Step, text: string, elapsed: time.Duration, hint: string, columns: int, allocator := context.temp_allocator) -> string {
	name := fmt.tprintf("%v", step)
	head := fmt.tprintf("[%d/%d] %s ", int(step) + 1, len(Step), strings.left_justify(name, NAME_WIDTH, " ", context.temp_allocator))
	seconds := max(int(time.duration_seconds(elapsed)), 0)
	took := fmt.tprintf("%d s", seconds) if seconds < 60 else fmt.tprintf("%d min", seconds / 60)
	tail := one_row(fmt.tprintf("%s %s", took, hint)) if hint != "" else took
	left := one_row(strings.concatenate({head, text}, context.temp_allocator))
	width := (columns if columns > 0 else PLAIN_COLUMNS) - 1
	if columns > 0 {
		if width - TIME_GAP - cells(tail) < cells(head) + MIN_TEXT {
			tail = took
		}
		room := width - TIME_GAP - cells(tail)
		if room <= 0 {
			return cut(tail, width, allocator)
		}
		left = cut(left, room, context.temp_allocator)
	}
	gap := max(width - cells(left) - cells(tail), TIME_GAP)
	return strings.concatenate({left, strings.repeat(" ", gap, context.temp_allocator), tail}, allocator)
}

// one_row is text with a space for each control character, which would move
// the cursor off the row.
@(private = "file")
one_row :: proc(text: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	for c in text {
		strings.write_rune(&b, ' ' if unicode.is_control(c) else c)
	}
	return strings.to_string(b)
}

// cells is how many columns text takes on a terminal.
@(private = "file")
cells :: proc(text: string) -> (n: int) {
	for c in text {
		n += unicode.normalized_east_asian_width(c)
	}
	return
}

// cut shortens text to at most room cells, with … for what is gone.
@(private = "file")
cut :: proc(text: string, room: int, allocator: runtime.Allocator) -> string {
	if cells(text) <= room {
		return strings.clone(text, allocator)
	}
	if room <= 0 {
		return ""
	}
	n := 0
	for c, i in text {
		n += unicode.normalized_east_asian_width(c)
		if n > room - 1 {
			return strings.concatenate({text[:i], "…"}, allocator)
		}
	}
	return strings.clone(text, allocator)
}

// say writes text on a row of its own. It takes the place of hwrite wherever
// there is a runner.
say :: proc(r: ^Runner, text: string) {
	break_line(r)
	hwrite(r.hooks, text)
}

// prompt says text and reads the answer; false is the end of input. When the
// last answer is 30 seconds or more ago, a notification with note calls the
// user to it. The log gets the question and how long its answer took, so
// waiting for the user can be told from work.
prompt :: proc(r: ^Runner, text, note: string) -> (string, bool) {
	say(r, text)
	start := log_start(r, "?", strings.trim_space(text))
	if time.diff(r.progress.last_answer, hnow(r.hooks)) >= NOTIFY_AFTER {
		notify(r, note)
	}
	answer, got := hread_line(r.hooks)
	if !got && hcolumns(r.hooks) > 0 {
		// Nobody typed the newline, and the live line may go on here.
		hwrite(r.hooks, "\n")
	}
	r.progress.last_answer = hnow(r.hooks)
	log_end(r, start, "answered")
	return answer, got
}

// notify sends a notification that stays until it is dismissed. One that
// cannot be sent is logged and ignored. It has no tick: it runs while a
// question stands on the cursor's row.
@(private = "file")
notify :: proc(r: ^Runner, note: string) {
	res := hrun(r.hooks, {argv = {"notify-send", "-a", "ravnix-update", "-t", "0", "--", "ravnix-update", note_text(note)}, timeout = NOTIFY_TIMEOUT})
	if !succeeded(res) {
		log_line(r, fmt.tprintf("cannot send the notification (exit %d): %s\n", res.exit_code, strings.trim_space(output_of(res))))
	}
}

// The runes of a note the notification shows.
NOTE_RUNES :: 200

// note_text is note as the body of a notification: the service reads the
// body as markup and shows little of it, so it is the first line, cut to
// NOTE_RUNES whole runes, with & < and > escaped. Cut first: an entity must
// not be cut in two.
@(private = "file")
note_text :: proc(note: string) -> string {
	line := note
	if i := strings.index_byte(line, '\n'); i >= 0 {
		line = line[:i]
	}
	b := strings.builder_make(context.temp_allocator)
	n := 0
	for c in line {
		if n == NOTE_RUNES {
			break
		}
		n += 1
		switch c {
		case '&':
			strings.write_string(&b, "&amp;")
		case '<':
			strings.write_string(&b, "&lt;")
		case '>':
			strings.write_string(&b, "&gt;")
		case:
			strings.write_rune(&b, c)
		}
	}
	return strings.to_string(b)
}
