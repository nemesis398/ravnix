// The chat, which ask opens when it is given no question.
package ask

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:sys/linux"
import "core:sys/posix"
import "core:time"
import "core:unicode"

TALK :: 2 // so many questions and answers go along with the next question
TALK_CHARACTERS :: 2000 // of each; with a long question it still fits the model
SHORT_WORDS :: 5 // a question of fewer is searched with the one before it
HISTORY :: 500 // lines
HISTORY_NAME :: "history"

HELP :: "Ctrl+T adds the web to the next question. /1 opens source 1, /new forgets the talk, /quit or Ctrl+D leaves."

Chat :: struct {
	config:   Config,
	state:    string,
	out:      Output,
	terminal: ^Terminal,
	editor:   ^Editor,
	// Of what outlives a question.
	kept:     runtime.Allocator,
	before:   string, // the last question, or ""
	talk:     [dynamic]Message,
	sources:  []Source, // of the last answer
}

// open_chat is run without a question.
open_chat :: proc(p: Parsed, env: Environment, out, errf: ^os.File) -> int {
	is_terminal :: proc(file: ^os.File) -> bool {
		return file != nil && bool(posix.isatty(posix.FD(os.fd(file))))
	}
	if !is_terminal(env.input) || !is_terminal(out) {
		fmt.fprintln(errf, "ask: there is no question, and no terminal to ask for one (ask --help)")
		return EX_USAGE
	}
	c, why := read_config(p.config)
	if why != "" {
		fmt.fprintfln(errf, "ask: %s", clean(why))
		return 1
	}
	terminal, ok := take_terminal(env.input, out)
	if !ok {
		fmt.fprintln(errf, "ask: this terminal cannot be used for a chat")
		return 1
	}
	defer give_back(&terminal)

	chat := Chat {
		config   = c,
		state    = state_dir(env),
		out      = output_to(out, env.no_color),
		terminal = &terminal,
		editor   = new(Editor),
		kept     = context.allocator,
	}
	chat.talk = make([dynamic]Message)
	chat.editor.terminal = &terminal
	chat.editor.out = chat.out
	chat.editor.web = p.web
	chat.editor.history = read_history(chat.state)
	print_dim(chat.out, HELP)
	for {
		// What a question needs goes with it.
		turn: virtual.Arena
		if virtual.arena_init_growing(&turn) != nil {
			fmt.fprintln(errf, "ask: there is no memory for a question")
			return 1
		}
		defer virtual.arena_destroy(&turn)
		context.allocator = virtual.arena_allocator(&turn)
		free_all(context.temp_allocator)
		question := edit_question(chat.editor) or_break
		if !take_line_of_chat(&chat, question) {
			break
		}
	}
	// As a shell counts a program that a signal ended.
	signal := sync.atomic_load(&left_by)
	return 128 + int(signal) if signal != 0 else 0
}

// take_line_of_chat does what a line says. The result is false when it says
// to leave.
@(private = "file")
take_line_of_chat :: proc(chat: ^Chat, line: string) -> bool {
	name, is_command := command_of(line)
	switch {
	case !is_command:
		answer_in_chat(chat, line)
	case name == "quit":
		return false
	case name == "new":
		clear(&chat.talk)
		chat.before = ""
		print_dim(chat.out, "The talk is forgotten.")
	case:
		number, is_number := strconv.parse_int(name, 10)
		switch {
		case !is_number:
			print_dim(chat.out, fmt.tprintf("There is no /%s. %s", name, HELP))
		case number < 1 || number > len(chat.sources):
			print_dim(chat.out, fmt.tprintf("There is no source %s.", name))
		case:
			place := chat.sources[number - 1].place
			if problem := open_link(chat.config.open, link_to(chat.config.vault, place)); problem != "" {
				// With the path, the user can open it another way.
				print_dim(chat.out, fmt.tprintf("Nothing opened %s: %s", full_place(chat.config.vault, place), problem))
			}
		}
	}
	return true
}

// command_of takes a slash and one word for a command. A question may start
// with a path, so anything else is one.
command_of :: proc(line: string) -> (name: string, ok: bool) {
	name = strings.trim_prefix(line, "/")
	if name == "" || len(name) == len(line) {
		return "", false
	}
	for r in name {
		if !unicode.is_letter(r) && !unicode.is_digit(r) {
			return "", false
		}
	}
	return name, true
}

// ---------------------------------------------------------------------------
// One question

@(private = "file")
answer_in_chat :: proc(chat: ^Chat, question: string) {
	started := time.tick_now()
	searched := question
	if chat.before != "" && len(strings.fields(question)) < SHORT_WORDS {
		searched = strings.concatenate({chat.before, " ", question})
	}
	chat.before = strings.clone(question, chat.kept)
	if problem := add_to_history(chat.state, &chat.editor.history, chat.before); problem != "" {
		print_dim(chat.out, problem)
	}
	web := chat.editor.web
	chat.editor.web = false

	// A Ctrl+C for the answer before this one is over; a signal that ends the
	// program is not.
	stop := &stop_answer
	sync.atomic_store(stop, false)
	if sync.atomic_load(&left_by) != 0 {
		sync.atomic_store(stop, true)
	}
	watch_for_stop(chat.terminal)
	defer read_keys(chat.terminal)

	pages, notes: []Passage
	told, why: string
	budget := BUDGET
	if web {
		// The web gets half of the room at most, and the notes what is left.
		pages, told, why = gather_web(chat.config, question, BUDGET / 2, stop)
		tell(chat, told, why)
		for page in pages {
			budget -= count_runes(page.text)
		}
	}
	if !sync.atomic_load(stop) {
		notes, told, why = gather(chat.config, chat.state, searched, budget, stop)
		tell(chat, told, why)
	}
	if sync.atomic_load(stop) {
		print_dim(chat.out, "Stopped.")
		return
	}
	found := make([dynamic]Passage)
	append(&found, ..notes)
	append(&found, ..pages)
	if len(found) == 0 {
		if why == "" {
			print_nothing(chat.out, searched)
		}
		return
	}
	keep_sources(chat, sources_of(found[:]))

	answer, problem := print_answer(chat.out, chat.config, build_messages(question, found[:], chat.talk[:]), stop)
	if answer.text != "" {
		fmt.fprint(chat.out.file, "\n" if strings.has_suffix(answer.text, "\n") else "\n\n")
		keep_talk(chat, question, answer.text)
	}
	if problem != "" {
		fmt.fprintln(chat.out.file, problem)
	}
	if answer.cut_off {
		print_dim(chat.out, fmt.tprintf("The answer ends here because it reached %d tokens.", MAX_TOKENS))
	}
	if answer.stopped {
		print_dim(chat.out, "Stopped.")
	}
	print_sources(chat.out, chat.sources)
	if problem == "" && !answer.stopped {
		print_time(chat.out, answer, time.tick_since(started))
	}
}

// tell says what gathering the material had to say. After a stop its problem
// is only that it was stopped.
@(private = "file")
tell :: proc(chat: ^Chat, told, why: string) {
	if told != "" {
		print_dim(chat.out, told)
	}
	if why != "" && !sync.atomic_load(&stop_answer) {
		fmt.fprintln(chat.out.file, why)
	}
}

@(private = "file")
keep_talk :: proc(chat: ^Chat, question, answer: string) {
	if len(chat.talk) >= 2 * TALK {
		remove_range(&chat.talk, 0, len(chat.talk) - 2 * (TALK - 1))
	}
	append(&chat.talk, Message{.User, strings.clone(clip(question, TALK_CHARACTERS), chat.kept)})
	append(&chat.talk, Message{.Assistant, strings.clone(strings.trim_space(clip(answer, TALK_CHARACTERS)), chat.kept)})
}

@(private = "file")
keep_sources :: proc(chat: ^Chat, sources: []Source) {
	chat.sources = make([]Source, len(sources), chat.kept)
	for source, i in sources {
		chat.sources[i].place = strings.clone(source.place, chat.kept)
	}
}

// ---------------------------------------------------------------------------
// The sources

is_page :: proc(place: string) -> bool {
	return strings.has_prefix(place, "https://") || strings.has_prefix(place, "http://")
}

// full_place is the address of a page, or the whole path of a note.
full_place :: proc(vault, place: string) -> string {
	return place if is_page(place) else strings.concatenate({strings.trim_right(vault, "/"), "/", place})
}

// link_to is the address of a page, or Obsidian's for a note.
link_to :: proc(vault, place: string) -> string {
	full := full_place(vault, place)
	if is_page(place) {
		return full
	}
	b: strings.Builder
	strings.write_string(&b, "obsidian://open?path=")
	for c in transmute([]u8)full {
		switch c {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '-', '.', '_', '~':
			strings.write_byte(&b, c)
		case:
			fmt.sbprintf(&b, "%%%02X", c)
		}
	}
	return strings.to_string(b)
}

// How long the program that opens a link may take to fail.
OPEN_LIMIT :: time.Second

// open_link starts the program that opens a link. It has a session of its own,
// so neither a Ctrl+C nor the end of this terminal reaches it, for it may be
// the application itself, and stay. One that is still there after OPEN_LIMIT is
// taken for that, and problem is ""; it is left alone, and when it ends before
// the chat does, it stays in the list of the processes until then.
open_link :: proc(program, link: string) -> (problem: string) {
	name := program[strings.last_index_byte(program, '/') + 1:]
	words := [3]cstring{strings.clone_to_cstring(program), strings.clone_to_cstring(link), nil}
	// The pipe closes when the program starts, and tells the reason when it
	// does not.
	pipe: [2]linux.Fd
	if e := linux.pipe2(&pipe, {.CLOEXEC}); e != .NONE {
		return fmt.tprintf("cannot start %s: %v", name, e)
	}
	child := posix.fork()
	if child == 0 {
		posix.setsid()
		nothing := posix.open("/dev/null", {.RDWR, .CLOEXEC})
		for fd in 0 ..< 3 {
			posix.dup2(nothing, posix.FD(fd))
		}
		posix.execvp(words[0], raw_data(words[:]))
		errno := posix.errno()
		posix.write(posix.FD(pipe[1]), cast([^]u8)&errno, size_of(errno))
		posix._exit(127)
	}
	linux.close(pipe[1])
	defer linux.close(pipe[0])
	if child < 0 {
		return fmt.tprintf("cannot start %s: %s", name, posix.strerror(posix.errno()))
	}
	errno: posix.Errno
	size := posix.read(posix.FD(pipe[0]), cast([^]u8)&errno, size_of(errno))
	for size < 0 && posix.errno() == .EINTR {
		size = posix.read(posix.FD(pipe[0]), cast([^]u8)&errno, size_of(errno))
	}
	status: i32
	for start := time.tick_now(); time.tick_since(start) < OPEN_LIMIT; {
		if posix.waitpid(child, &status, {.NOHANG}) != child {
			time.sleep(10 * time.Millisecond)
			continue
		}
		switch {
		case size > 0:
			return fmt.tprintf("cannot start %s: %s", name, posix.strerror(errno))
		case !posix.WIFEXITED(status):
			return fmt.tprintf("%s was ended by a signal", name)
		case posix.WEXITSTATUS(status) != 0:
			return fmt.tprintf("%s exited with status %d", name, posix.WEXITSTATUS(status))
		}
		return ""
	}
	return ""
}

// ---------------------------------------------------------------------------
// The history

// read_history gives the questions of earlier chats, oldest first. Each is a
// JSON text on a line of its own, because a question may have several lines. A
// line that is none is left out. A file that has grown to twice the most lines
// is written anew.
read_history :: proc(state: string) -> (history: [dynamic]string) {
	history = make([dynamic]string)
	path := strings.concatenate({state, "/", HISTORY_NAME})
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		return
	}
	text := string(data)
	for line in strings.split_lines_iterator(&text) {
		value, problem := json.parse_string(line, .JSON, true)
		if question, is_text := value.(json.String); problem == nil && is_text && question != "" {
			append(&history, clean(question))
		}
	}
	if len(history) <= HISTORY {
		return
	}
	grown := len(history) >= 2 * HISTORY
	remove_range(&history, 0, len(history) - HISTORY)
	if grown {
		b: strings.Builder
		for question in history {
			write_json_string(&b, question)
			strings.write_byte(&b, '\n')
		}
		// Whole or not at all; the old file does as well.
		new_path := fmt.tprintf("%s.%d", path, os.get_pid())
		if os.write_entire_file(new_path, strings.to_string(b), os.perm(0o600)) != nil || os.rename(new_path, path) != nil {
			_ = os.remove(new_path)
		}
	}
	return
}

// add_to_history takes a question that outlives the history. The file is for
// the user alone.
add_to_history :: proc(state: string, history: ^[dynamic]string, question: string) -> (problem: string) {
	if len(history) > 0 && history[len(history) - 1] == question {
		return ""
	}
	append(history, question)
	b: strings.Builder
	write_json_string(&b, question)
	strings.write_byte(&b, '\n')
	_ = os.make_directory_all(state, os.perm(0o700))
	path := strings.concatenate({state, "/", HISTORY_NAME})
	file, err := os.open(path, {.Write, .Create, .Append}, os.perm(0o600))
	if err == nil {
		_, err = os.write_string(file, strings.to_string(b))
		os.close(file)
	}
	if err != nil {
		return fmt.tprintf("Cannot write %s: %s", path, os.error_string(err))
	}
	return ""
}
