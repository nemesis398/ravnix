// The line of the chat: the terminal's mode and signals, the keys, and an
// editor in the normal screen. It draws the rows of the question again below
// the talk and touches nothing above them.
package ask

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:sys/linux"
import "core:sys/posix"
import "core:time"
import "core:unicode/utf8"

MAX_PASTE :: 1024 * 1024 // bytes; a question of that size is refused, and the rest is dropped
ESCAPE_WAIT :: 50 * time.Millisecond // after it, an escape was the key and not the start of one

PASTE_ON :: "\x1b[?2004h" // the terminal marks what is pasted
PASTE_OFF :: "\x1b[?2004l"
PASTE_END :: "\x1b[201~"
ACCENT :: "\x1b[1;95m" // bold, in the slot that ravnix gives the accent
PLAIN :: "\x1b[0m"

// ---------------------------------------------------------------------------
// The terminal

// What the signals say. They belong to the process, and so do these.
left_by: i32 // the signal that asks the program to end, or 0
stop_answer: bool // Ctrl+C, or a signal in left_by
resized: bool

CAUGHT :: [?]posix.Signal{.SIGINT, .SIGTERM, .SIGHUP, posix.Signal(posix.SIGWINCH)}

Terminal :: struct {
	fd:      posix.FD,
	out:     ^os.File,
	before:  posix.termios,
	signals: [len(CAUGHT)]posix.sigaction_t,
}

// take_terminal prepares a terminal for the chat, and give_back leaves it as
// it was. Every way out of the chat passes give_back, a signal's too.
take_terminal :: proc(input, out: ^os.File) -> (t: Terminal, ok: bool) {
	t.fd = posix.FD(os.fd(input))
	t.out = out
	if posix.tcgetattr(t.fd, &t.before) != .OK {
		return
	}
	sync.atomic_store(&left_by, 0)
	action: posix.sigaction_t
	action.sa_handler = proc "c" (signal: posix.Signal) {
		#partial switch signal {
		case .SIGTERM, .SIGHUP:
			sync.atomic_store(&left_by, i32(signal))
			sync.atomic_store(&stop_answer, true)
		case .SIGINT:
			sync.atomic_store(&stop_answer, true)
		case:
			sync.atomic_store(&resized, true)
		}
	}
	action.sa_flags = {.RESTART}
	for signal, i in CAUGHT {
		posix.sigaction(signal, &action, &t.signals[i])
	}
	read_keys(&t)
	fmt.fprint(out, PASTE_ON)
	return t, true
}

give_back :: proc(t: ^Terminal) {
	fmt.fprint(t.out, PASTE_OFF)
	posix.tcsetattr(t.fd, .TCSANOW, &t.before)
	for signal, i in CAUGHT {
		posix.sigaction(signal, &t.signals[i], nil)
	}
}

// read_keys gives every key to the editor, and nothing typed is shown but by
// it. The output is still the terminal's to translate.
read_keys :: proc(t: ^Terminal) {
	set_mode(t, false)
}

// watch_for_stop makes Ctrl+C a signal, for the time of an answer. What is
// typed then waits for the next line. The other two keys that would end or
// halt the program do nothing, because they would leave the terminal like this.
watch_for_stop :: proc(t: ^Terminal) {
	set_mode(t, true)
}

@(private = "file")
set_mode :: proc(t: ^Terminal, signals: bool) {
	mode := t.before
	mode.c_iflag -= {.IXON, .ICRNL, .INLCR, .IGNCR, .ISTRIP}
	mode.c_lflag -= {.ICANON, .ECHO, .IEXTEN, .ISIG}
	if signals {
		mode.c_lflag += {.ISIG}
	}
	mode.c_cc[.VMIN] = 1
	mode.c_cc[.VTIME] = 0
	mode.c_cc[.VINTR] = 3
	mode.c_cc[.VQUIT] = 0
	mode.c_cc[.VSUSP] = 0
	posix.tcsetattr(t.fd, .TCSANOW, &mode)
}

size_of_terminal :: proc(fd: posix.FD) -> (columns, height: int) {
	size: struct {
		rows, columns, x, y: u16,
	}
	if linux.ioctl(linux.Fd(fd), linux.TIOCGWINSZ, uintptr(&size)) != 0 || size.columns == 0 || size.rows == 0 {
		return 80, 24
	}
	return int(size.columns), int(size.rows)
}

// ---------------------------------------------------------------------------
// The keys

Key :: enum {
	None,
	Text, // typed or pasted
	Enter,
	Left,
	Right,
	Up,
	Down,
	Home,
	End,
	Backspace,
	Delete,
	Cut_To_Start,
	Cut_Word,
	Web,
	Think,
	Interrupt,
	Leave,
	Resize,
	Gone, // the terminal, or a signal ends the program
}

@(private = "file")
Ready :: enum {
	Ready,
	Quiet, // nothing came in the time
	Resized,
	Gone,
}

// fill waits for input until there is some; a timeout below 0 waits for ever.
@(private = "file")
fill :: proc(e: ^Editor, timeout: time.Duration) -> Ready {
	if e.at < e.size {
		return .Ready
	}
	// A signal that comes after the look at the flags has to end the wait. So
	// it is held back until ppoll waits, which lets it in.
	held, before: linux.Sig_Set
	for signal in CAUGHT {
		held[0] |= 1 << (uint(signal) - 1)
	}
	linux.rt_sigprocmask(.SIG_BLOCK, &held, &before)
	defer linux.rt_sigprocmask(.SIG_SETMASK, &before, nil)
	left := linux.Time_Spec{uint(timeout / time.Second), uint(timeout % time.Second)}
	for {
		if sync.atomic_load(&left_by) != 0 {
			return .Gone
		}
		if sync.atomic_exchange(&resized, false) {
			return .Resized
		}
		fds := [1]linux.Poll_Fd{{fd = linux.Fd(e.terminal.fd), events = {.IN}}}
		count, errno := linux.ppoll(fds[:], nil if timeout < 0 else &left, &before)
		if errno == .EINTR {
			continue
		}
		if errno != .NONE {
			return .Gone
		}
		if count == 0 {
			return .Quiet
		}
		size, read_errno := linux.read(linux.Fd(e.terminal.fd), e.input[:])
		if read_errno == .EINTR || read_errno == .EAGAIN {
			continue
		}
		if read_errno != .NONE || size <= 0 {
			return .Gone
		}
		e.at, e.size = 0, size
		return .Ready
	}
}

// peek gives the next byte of a key that has begun. A new size of the window
// is seen when the line is drawn again.
@(private = "file")
peek :: proc(e: ^Editor, timeout: time.Duration) -> (b: u8, ok: bool) {
	for {
		#partial switch fill(e, timeout) {
		case .Ready:
			return e.input[e.at], true
		case .Quiet, .Gone:
			return 0, false
		}
	}
}

read_key :: proc(e: ^Editor) -> (key: Key, text: string) {
	#partial switch fill(e, -1) {
	case .Resized:
		return .Resize, ""
	case .Gone:
		return .Gone, ""
	}
	b := e.input[e.at]
	e.at += 1
	switch b {
	case 0x01:
		return .Home, ""
	case 0x03:
		return .Interrupt, ""
	case 0x04:
		return .Leave, ""
	case 0x05:
		return .End, ""
	case 0x08, 0x7f:
		return .Backspace, ""
	case '\r', '\n':
		return .Enter, ""
	case 0x12:
		return .Think, ""
	case 0x14:
		return .Web, ""
	case 0x15:
		return .Cut_To_Start, ""
	case 0x17:
		return .Cut_Word, ""
	case 0x1b:
		return read_escape(e)
	case 0 ..< 0x20:
		return .None, ""
	}
	return .Text, strings.clone(read_character(e, b))
}

// read_character reads the rest of a character whose first byte is b.
@(private = "file")
read_character :: proc(e: ^Editor, b: u8) -> string {
	size := 1
	switch b {
	case 0xc0 ..= 0xdf:
		size = 2
	case 0xe0 ..= 0xef:
		size = 3
	case 0xf0 ..= 0xf7:
		size = 4
	}
	e.character[0] = b
	for i in 1 ..< size {
		next, ok := peek(e, time.Second)
		if !ok || next & 0xc0 != 0x80 {
			return string(e.character[:i])
		}
		e.at += 1
		e.character[i] = next
	}
	return string(e.character[:size])
}

// read_escape reads what follows an escape. A key that the editor does not
// know is read to its end, so nothing of it ends up in the line.
@(private = "file")
read_escape :: proc(e: ^Editor) -> (key: Key, text: string) {
	b, ok := peek(e, ESCAPE_WAIT)
	if !ok || b == 0x1b {
		return .None, ""
	}
	e.at += 1
	if b != '[' && b != 'O' {
		read_character(e, b) // Alt and a key
		return .None, ""
	}
	number := 0
	first := true // the number before the first semicolon
	for {
		b, ok = peek(e, ESCAPE_WAIT)
		if !ok {
			return .None, ""
		}
		e.at += 1
		switch b {
		case '0' ..= '9':
			if first && number < 1000 {
				number = number * 10 + int(b - '0')
			}
		case ';':
			first = false
		case 'A':
			return .Up, ""
		case 'B':
			return .Down, ""
		case 'C':
			return .Right, ""
		case 'D':
			return .Left, ""
		case 'H':
			return .Home, ""
		case 'F':
			return .End, ""
		case '~':
			switch number {
			case 1, 7:
				return .Home, ""
			case 3:
				return .Delete, ""
			case 4, 8:
				return .End, ""
			case 200:
				return .Text, read_paste(e)
			}
			return .None, ""
		case 0x40 ..< 0x7e:
			return .None, ""
		}
	}
}

// read_paste reads to the mark that ends a paste. Its lines stay lines.
@(private = "file")
read_paste :: proc(e: ^Editor) -> string {
	pasted: [dynamic]u8
	mark := PASTE_END
	matched := 0 // so much of the mark has come
	for matched < len(mark) {
		b, ok := peek(e, -1)
		if !ok {
			break
		}
		e.at += 1
		if b == mark[matched] {
			matched += 1
			continue
		}
		if len(pasted) < MAX_PASTE {
			append(&pasted, mark[:matched])
			if b != 0x1b {
				append(&pasted, b)
			}
		}
		matched = 1 if b == 0x1b else 0
	}
	text, _ := strings.replace_all(string(pasted[:]), "\r\n", "\n")
	text, _ = strings.replace_all(text, "\r", "\n")
	return text
}

// ---------------------------------------------------------------------------
// The editor

Editor :: struct {
	terminal:  ^Terminal,
	out:       Output,
	web:       bool, // the next question also goes to the web
	think:     bool, // the questions that follow let the model think
	history:   [dynamic]string,
	// The input that came and is not read yet.
	input:     [4096]u8,
	at, size:  int,
	character: [4]u8,
	// The line, from here on anew for each question.
	using line: Line,
}

Line :: struct {
	text:   [dynamic]u8,
	cursor: int, // a byte of text
	picked: int, // the place in the history; its length for the new line
	draft:  string, // the new line, while the history is shown
	// What is on the screen: the width of each row, and where the cursor is.
	drawn:  [dynamic]int,
	row:    int,
	column: int,
}

// edit_question lets the user write a question and returns it when Enter ends
// it. It is not ok when the user leaves, or the terminal or a signal ends the
// chat.
edit_question :: proc(e: ^Editor) -> (question: string, ok: bool) {
	e.line = {
		picked = len(e.history),
	}
	for {
		if e.at == e.size {
			draw(e)
		}
		key, typed := read_key(e)
		switch key {
		case .None, .Resize:
		case .Text:
			insert(e, typed)
		case .Enter:
			question = strings.trim_space(string(e.text[:]))
			if question == "" {
				continue
			}
			if problem := question_problem(question); problem != "" {
				// The line stays, to be made shorter.
				erase(e)
				print_dim(e.out, fmt.tprintf("This cannot be asked: %s.", problem))
				continue
			}
			finish(e)
			return question, true
		case .Left:
			e.cursor = character_before(e)
		case .Right:
			e.cursor = character_after(e)
		case .Home:
			e.cursor = 0
		case .End:
			e.cursor = len(e.text)
		case .Up:
			pick(e, e.picked - 1)
		case .Down:
			pick(e, e.picked + 1)
		case .Backspace:
			cut_text(e, character_before(e), e.cursor)
		case .Delete:
			cut_text(e, e.cursor, character_after(e))
		case .Cut_To_Start:
			cut_text(e, 0, e.cursor)
		case .Cut_Word:
			cut_text(e, word_before(e), e.cursor)
		case .Web:
			e.web = !e.web
		case .Think:
			e.think = !e.think
		case .Interrupt:
			cut_text(e, 0, len(e.text))
			e.picked = len(e.history)
		case .Leave:
			if len(e.text) == 0 {
				finish(e)
				return "", false
			}
			cut_text(e, e.cursor, character_after(e))
		case .Gone:
			finish(e)
			return "", false
		}
	}
}

@(private = "file")
insert :: proc(e: ^Editor, typed: string) {
	text, _ := strings.replace_all(clean(typed), "\t", "    ")
	inject_at(&e.text, e.cursor, text)
	e.cursor += len(text)
}

@(private = "file")
cut_text :: proc(e: ^Editor, start, end: int) {
	remove_range(&e.text, start, end)
	e.cursor = start
}

// pick shows a line of the history, or the new one after the last.
@(private = "file")
pick :: proc(e: ^Editor, place: int) {
	if place < 0 || place > len(e.history) {
		return
	}
	if e.picked == len(e.history) {
		e.draft = strings.clone(string(e.text[:]))
	}
	e.picked = place
	clear(&e.text)
	append(&e.text, e.draft if place == len(e.history) else e.history[place])
	e.cursor = len(e.text)
}

// What the user takes for one character may be several: a letter and its dots.
@(private = "file")
character_before :: proc(e: ^Editor) -> (start: int) {
	it := utf8.decode_grapheme_iterator_make(string(e.text[:e.cursor]))
	for _, grapheme in utf8.decode_grapheme_iterate(&it) {
		start = grapheme.byte_index
	}
	return start
}

@(private = "file")
character_after :: proc(e: ^Editor) -> int {
	it := utf8.decode_grapheme_iterator_make(string(e.text[e.cursor:]))
	for text, _ in utf8.decode_grapheme_iterate(&it) {
		return e.cursor + len(text)
	}
	return e.cursor
}

@(private = "file")
word_before :: proc(e: ^Editor) -> int {
	is_space :: proc(b: u8) -> bool {return b == ' ' || b == '\n'}
	start := e.cursor
	for start > 0 && is_space(e.text[start - 1]) {
		start -= 1
	}
	for start > 0 && !is_space(e.text[start - 1]) {
		start -= 1
	}
	return start
}

// ---------------------------------------------------------------------------
// The screen

// Row is a part of the text that stands on one row of the screen.
Row :: struct {
	start, end: int,
	width:      int, // columns, with the prompt on the first row
}

// lay_out breaks a text into rows of at most columns - 1, so the cursor always
// has a place behind it. The first row starts after prompt columns.
lay_out :: proc(text: string, cursor, prompt, columns: int, allocator := context.allocator) -> (rows: []Row, row, column: int) {
	most := max(columns - 1, prompt + 2)
	list := make([dynamic]Row, allocator)
	now := Row {
		width = prompt,
	}
	it := utf8.decode_grapheme_iterator_make(text)
	for character, grapheme in utf8.decode_grapheme_iterate(&it) {
		at := grapheme.byte_index
		if character != "\n" && now.width + grapheme.width > most {
			append(&list, now)
			now = {
				start = at,
				end   = at,
			}
		}
		if at == cursor {
			row, column = len(list), now.width
		}
		if character == "\n" {
			append(&list, now)
			now = {
				start = at + 1,
				end   = at + 1,
			}
		} else {
			now.end = at + len(character)
			now.width += grapheme.width
		}
	}
	if cursor >= len(text) {
		row, column = len(list), now.width
	}
	append(&list, now)
	return list[:], row, column
}

// prompt_text says what is on. A window with no room beside that gets the sign
// alone, for a prompt that fills its row would break the drawing.
prompt_text :: proc(web: bool, think := false, columns := 80) -> string {
	switch {
	case columns < 24 && (web || think):
		return "› "
	case web && think:
		return "ask + web + think › "
	case web:
		return "ask + web › "
	case think:
		return "ask + think › "
	}
	return "ask › "
}

@(private = "file")
write_prompt :: proc(e: ^Editor, b: ^strings.Builder, columns: int) {
	fmt.sbprint(b, ACCENT if e.out.dim else "", prompt_text(e.web, e.think, columns), PLAIN if e.out.dim else "", sep = "")
}

// write_erase clears the rows that were drawn. A window that is narrower now
// has broken each of them again.
@(private = "file")
write_erase :: proc(e: ^Editor, b: ^strings.Builder, columns: int) {
	up := e.column / columns
	for width in e.drawn[:e.row] {
		up += (max(width, 1) + columns - 1) / columns
	}
	if up > 0 {
		fmt.sbprintf(b, "\x1b[%dA", up)
	}
	strings.write_string(b, "\r\x1b[J")
	clear(&e.drawn)
	e.row, e.column = 0, 0
}

// draw shows the line. Of one that is higher than the window it shows the
// part with the cursor.
@(private = "file")
draw :: proc(e: ^Editor) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	columns, height := size_of_terminal(e.terminal.fd)
	b := strings.builder_make(context.temp_allocator)
	write_erase(e, &b, columns)
	text := string(e.text[:])
	rows, row, column := lay_out(text, e.cursor, count_runes(prompt_text(e.web, e.think, columns)), columns, context.temp_allocator)
	first := max(row - height + 1, 0)
	last := min(first + height, len(rows)) - 1
	for part, i in rows[first:last + 1] {
		if i > 0 {
			strings.write_string(&b, "\r\n")
		}
		if first + i == 0 {
			write_prompt(e, &b, columns)
		}
		strings.write_string(&b, text[part.start:part.end])
		append(&e.drawn, part.width)
	}
	if last > row {
		fmt.sbprintf(&b, "\x1b[%dA", last - row)
	}
	strings.write_byte(&b, '\r')
	if column > 0 {
		fmt.sbprintf(&b, "\x1b[%dC", column)
	}
	e.row, e.column = row - first, column
	os.write_string(e.out.file, strings.to_string(b))
}

@(private = "file")
erase :: proc(e: ^Editor) {
	columns, _ := size_of_terminal(e.terminal.fd)
	b: strings.Builder
	write_erase(e, &b, columns)
	os.write_string(e.out.file, strings.to_string(b))
}

// finish leaves the whole question on the screen and goes to the next row. The
// terminal breaks the lines now, so a copy of it holds none of these breaks.
@(private = "file")
finish :: proc(e: ^Editor) {
	columns, _ := size_of_terminal(e.terminal.fd)
	b: strings.Builder
	write_erase(e, &b, columns)
	write_prompt(e, &b, columns)
	fmt.sbprintf(&b, "%s\n", strings.trim_space(string(e.text[:])))
	os.write_string(e.out.file, strings.to_string(b))
}
