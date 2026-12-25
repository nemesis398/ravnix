// The chat, through a pseudo terminal (terminal.odin).
package ask_tests

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "core:testing"
import "core:time"
import ask ".."

UP :: "\x1b[A"
DOWN :: "\x1b[B"
RIGHT :: "\x1b[C"
LEFT :: "\x1b[D"

// talk is a chat with a server that gives the same answer to every question.
@(private = "file")
Talk :: struct {
	using term: ^Term,
	server:     ^Server,
}

@(private = "file")
talk :: proc(f: ^Fixture, script: Script = {}, args: []string = nil, columns := 70, height := 24) -> Talk {
	script := script
	if script.status == 0 {
		pieces := make([]string, 2) // the server reads it after this returns
		pieces[0], pieces[1] = said(f, "Ten liters."), END
		script = {
			status = 200,
			pieces = pieces,
		}
	}
	s := server_start(f.t, script)
	f.port = s.port
	f.open = in_dir(f, "open")
	t := term_start(f, ..args, columns = columns, height = height)
	web, think := false, f.think
	for a in args {
		switch a {
		case "--web":
			web = true
		case "--think":
			think = true
		case "--quick":
			think = false
		}
	}
	see_end(t, ask.prompt_text(web, think))
	return {t, s}
}

@(private = "file")
quit :: proc(t: Talk, loc := #caller_location) {
	keys(t, "\x04")
	term_end(t, 0, loc)
	server_stop(t.server)
}

// ask_it types a question and waits for the whole answer and the next prompt.
@(private = "file")
ask_it :: proc(t: Talk, question: string, prompt := "ask › ", loc := #caller_location) {
	before := strings.count(screen(t), " s in all")
	keys(t, question)
	keys(t, "\r")
	for start := time.tick_now(); strings.count(screen(t), " s in all") == before; {
		if time.tick_since(start) > WAIT {
			testing.expectf(t.f.t, false, "no answer:\n%s", screen(t), loc = loc)
			testing.fail_now(t.f.t)
		}
		read_term(t, 50)
	}
	see_end(t, strings.concatenate({" s in all\n", prompt}), loc)
}

// messages_of gives the messages of the request at a place, "role: text".
@(private = "file")
messages_of :: proc(t: Talk, place: int) -> []string {
	bodies := asked_of(t.server)
	if !testing.expectf(t.f.t, len(bodies) > place, "there were %d requests", len(bodies)) {
		testing.fail_now(t.f.t)
	}
	value, _ := json.parse_string(bodies[place], .JSON, true)
	list: [dynamic]string
	for message in value.(json.Object)["messages"].(json.Array) {
		m := message.(json.Object)
		append(&list, fmt.aprintf("%s: %s", m["role"].(json.String), m["content"].(json.String)))
	}
	return list[:]
}

// question_of gives the question that the request at a place asked.
@(private = "file")
question_of :: proc(t: Talk, place: int) -> string {
	messages := messages_of(t, place)
	question, _, ok := strings.partition(strings.trim_prefix(messages[len(messages) - 1], "user: Question: "), "\n\nWhat stands between <material-")
	testing.expect(t.f.t, ok != "")
	return question
}

// searched_for gives the questions that the search got.
@(private = "file")
searched_for :: proc(f: ^Fixture) -> []string {
	list: [dynamic]string
	for call in strings.split(got(f, "wiki-log"), "-n\n5\n--\n")[1:] {
		append(&list, call[:strings.index_byte(call, '\n')])
	}
	return list[:]
}

@(test)
a_talk_from_start_to_end :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	c := talk(f)
	ask_it(c, "How much water do the apples need?")
	expect_has(t, screen(c), "leaves.\nask › How much water do the apples need?\nTen liters.\n\n1  Garden/Apples.md\nfirst word ")
	// Accents come from the terminal's own colors, and the sources are dim.
	expect_has(t, string(c.raw[:]), "\x1b[1;95mask › \x1b[0m")
	expect_has(t, string(c.raw[:]), "\x1b[2m1  Garden/Apples.md\x1b[0m")
	keys(c, "/quit\r")
	term_end(c, 0)
	server_stop(c.server)
}

@(test)
the_line_can_be_edited :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	c := talk(f)
	Case :: struct {
		typed, asked: string,
	}
	for k, i in ([]Case{
		{"Wie viel Wassr" + LEFT + "e", "Wie viel Wasser"},
		{"üÄß→\x7f\x7f" + LEFT + "ö", "üöÄ"},
		{"Bro\u0308x\x7f\x7f\x7fot", "Bot"}, // a letter with a mark of its own is one
		{"two\x1b[Hone \x1b[Ffour" + "\x1b[1~x\x1b[3~\x1b[4~!", "xne twofour!"},
		{"bc\x01a\x05d\x1bOHx\x1bOFy", "xabcdy"},
		{"never this\x15now  that one \x17\x17this", "now  this"},
		{"cut" + LEFT + LEFT + "\x15" + "\x04" + "o", "ot"},
		// Keys that mean nothing here leave nothing in the line.
		{"a\x1b[15~\x1b[1;5C\x1bb\x1bö\x1b[Z\x07\tb", "ab"},
		{"gone\x03" + "stays", "stays"},
		{LEFT + RIGHT + "\x7f\x17\x15\x1b[3~\x03 \r  x ", "x"},
	}) {
		ask_it(c, k.typed)
		testing.expect_value(t, question_of(c, i), k.asked)
	}
	quit(c)
}

@(test)
the_history_goes_back_and_forth_and_stays :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	c := talk(f)
	ask_it(c, "first")
	ask_it(c, "second")
	ask_it(c, "second")
	keys(c, "draft" + UP)
	see_end(c, "\nask › second")
	keys(c, UP + UP + UP)
	see_end(c, "\nask › first")
	keys(c, DOWN + DOWN + DOWN)
	see_end(c, "\nask › draft")
	keys(c, "\x15\x1b[200~two\rlines\x1b[201~")
	ask_it(c, "")
	quit(c)
	testing.expect_value(t, got(f, "state/ask/history"), "\"first\"\n\"second\"\n\"two\\u000alines\"\n")
	info, err := os.stat(in_dir(f, "state/ask/history"), f.a)
	testing.expect(t, err == nil && info.mode == {.Read_User, .Write_User})

	// The next chat has it, and a damaged line does no harm.
	put(f, "state/ask/history", strings.concatenate({got(f, "state/ask/history"), "\"half\n{}\n\x00\xff\n\"a\\u001b[2Jb\"\n"}))
	c = talk(f)
	keys(c, UP)
	see_end(c, "\nask › a[2Jb")
	keys(c, UP)
	see_end(c, "\nask › two\nlines")
	keys(c, UP + UP + UP)
	see_end(c, "\nask › first")
	keys(c, "\x15")
	quit(c)
}

@(test)
a_history_that_grew_is_cut :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	b: strings.Builder
	for i in 0 ..< 2 * ask.HISTORY {
		fmt.sbprintf(&b, "\"q%d\"\n", i)
	}
	put(f, "history", strings.to_string(b))
	history := ask.read_history(f.dir)
	testing.expect_value(t, len(history), ask.HISTORY)
	testing.expect_value(t, history[0], "q500")
	text := got(f, "history")
	testing.expect(t, strings.has_prefix(text, "\"q500\"\n") && strings.has_suffix(text, "\"q999\"\n"))
	testing.expect_value(t, len(ask.read_history(in_dir(f, "none"))), 0)
}

@(test)
pasted_lines_are_one_question :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	c := talk(f)
	testing.expect(t, c.paste)
	keys(c, "Why: \x1b[200~one\r\ntwo\tx\rthr\x1b[3Jee\x1b\x1b[201~?")
	see_end(c, "\nask › Why: one\ntwo    x\nthr[3Jee?")
	ask_it(c, "")
	testing.expect_value(t, len(asked_of(c.server)), 1)
	testing.expect_value(t, question_of(c, 0), "Why: one\ntwo    x\nthr[3Jee?")

	// One that is too long is refused, and the line can still be changed.
	keys(c, "\x1b[200~")
	keys(c, strings.repeat("Äpfel ", 4000))
	keys(c, "\x1b[201~\r")
	see(c, "more than 20000 characters.\n")
	ask_it(c, "\x15short")
	testing.expect_value(t, question_of(c, 1), "short")
	quit(c)
}

@(test)
the_talk_goes_along_without_its_material :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	c := talk(f)
	ask_it(c, "How much water do the apples need?")
	ask_it(c, "And in summer?")
	ask_it(c, "Is that true for old trees too?")
	ask_it(c, "Why?")
	testing.expect_value(t, len(messages_of(c, 0)), 2)
	testing.expect_value(t, len(messages_of(c, 1)), 4)
	messages := messages_of(c, 3)
	testing.expect_value(t, len(messages), 6)
	testing.expect_value(t, messages[1], "user: And in summer?")
	testing.expect_value(t, messages[2], "assistant: Ten liters.")
	testing.expect_value(t, messages[3], "user: Is that true for old trees too?")
	testing.expect_value(t, question_of(c, 3), "Why?")
	searches := searched_for(f)
	testing.expect_value(t, len(searches), 4)
	testing.expect_value(t, searches[1], "How much water do the apples need? And in summer?")
	testing.expect_value(t, searches[2], "Is that true for old trees too?")
	testing.expect_value(t, searches[3], "Is that true for old trees too? Why?")

	keys(c, "/new\r")
	see_end(c, "forgotten.\nask › ")
	ask_it(c, "Why?")
	testing.expect_value(t, len(messages_of(c, 4)), 2)
	testing.expect_value(t, searched_for(f)[4], "Why?")
	quit(c)
}

@(test)
a_number_opens_its_source :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	note(f, "Garden/Äpfel & 100%?.md", WATER)
	put(f, "search-out", "Garden/Äpfel & 100%?.md\n")
	c := talk(f)
	keys(c, "/1\r")
	see_end(c, "There is no source 1.\nask › ")
	ask_it(c, "water")
	keys(c, "/0\r/2\r/99999999999999999999\r/nwe\r")
	see(c, "There is no source 0.")
	see(c, "There is no source 2.")
	see(c, "There is no /nwe. Ctrl+T")
	testing.expect_value(t, got(f, "open-log"), "")

	// The program goes on when the chat has ended and its terminal is gone.
	put(f, "open-slow", "")
	keys(c, "/1\r")
	see_end(c, "\nask › /1\nask › ")
	for start := time.tick_now(); got(f, "open-log") == "" && time.tick_since(start) < WAIT; {
		time.sleep(10 * time.Millisecond)
	}
	path, _ := strings.replace_all(in_dir(f, "vault"), "/", "%2F")
	testing.expect_value(t, got(f, "open-log"), strings.concatenate({"obsidian://open?path=", path, "%2FGarden%2F%C3%84pfel%20%26%20100%25%3F.md\n--\n"}))
	quit(c)
	for start := time.tick_now(); !os.exists(in_dir(f, "open-late")); {
		if !testing.expect(t, time.tick_since(start) < WAIT, "the program that opens the link was ended") {
			break
		}
		time.sleep(10 * time.Millisecond)
	}

	testing.expect_value(t, ask.link_to("/v/", "https://example.org/a?b=c"), "https://example.org/a?b=c")
	testing.expect_value(t, ask.link_to("/v/", "A.md"), "obsidian://open?path=%2Fv%2FA.md")
	expect_has(t, ask.open_link(in_dir(f, "nothing"), "x"), "nothing: No such file")
	testing.expect_value(t, ask.open_link(in_dir(f, "open"), "x"), "")
}

@(test)
a_link_that_nothing_opens_is_told :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	c := talk(f, columns = 300)
	ask_it(c, "water")
	put(f, "open-fail", "no method available\n")
	keys(c, "/1\r")
	see_end(c, strings.concatenate({"\nNothing opened ", in_dir(f, "vault/Garden/Apples.md"), ": open exited with status 1\nask › "}))
	testing.expect_value(t, os.remove(in_dir(f, "open")), nil)
	keys(c, "/1\r")
	see_end(c, strings.concatenate({"\nNothing opened ", in_dir(f, "vault/Garden/Apples.md"), ": cannot start open: No such file or directory\nask › "}))
	quit(c)
}

@(test)
a_question_may_start_with_a_path :: proc(t: ^testing.T) {
	Case :: struct {
		line, name: string,
	}
	for c in ([]Case{{"/new", "new"}, {"/12", "12"}, {"/etc/hosts", ""}, {"/etc is what?", ""}, {"/", ""}, {"new", ""}, {"/etc?", ""}}) {
		name, ok := ask.command_of(c.line)
		testing.expect_value(t, ok, c.name != "")
		testing.expect_value(t, name, c.name)
	}
}

@(test)
ctrl_t_adds_the_web_once :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	s := site_start(t, {{path = "/pump", body = PUMP}})
	defer site_stop(s)
	f.site = s.port
	with_searx(f)
	put(f, "searx-out", hits(f, "http://page.example/pump"))
	c := talk(f, args = {"--web"})
	keys(c, "\x14")
	see_end(c, "\nask › ")
	keys(c, "wa\x14ter")
	see_end(c, "\nask + web › water")
	// The prompt that stays says that this one went to the web, too.
	ask_it(c, "")
	expect_has(t, screen(c), "\nask + web › water\n")
	expect_has(t, screen(c), "\nweb: SearXNG\nTen liters.\n\n1  Garden/Apples.md\n2  http://page.example/pump\n")
	ask_it(c, "water")
	testing.expect_value(t, got(f, "searx-log"), "-n\n8\n--\nwater\n--\n")
	testing.expect_value(t, strings.count(heads_of(s), "GET "), 1)
	quit(c)
}

@(test)
ctrl_r_switches_thinking_for_the_questions_that_follow :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	c := talk(f)
	ask_it(c, "water")
	keys(c, "\x12")
	see_end(c, "\nask + think › ")
	ask_it(c, "water", "ask + think › ")
	ask_it(c, "water", "ask + think › ")
	keys(c, "\x14")
	see_end(c, "\nask + web + think › ")
	keys(c, "\x14")
	see_end(c, "\nask + think › ")
	ask_it(c, "water", "ask + think › ")
	keys(c, "\x12")
	see_end(c, "\nask › ")
	ask_it(c, "water")
	bodies := asked_of(c.server)
	if !testing.expect_value(t, len(bodies), 5) {
		quit(c)
		return
	}
	for wanted, i in ([]bool{false, true, true, true, false}) {
		value, err := json.parse_string(bodies[i], .JSON, true)
		testing.expect_value(t, err, nil)
		kwargs := value.(json.Object)["chat_template_kwargs"].(json.Object)
		testing.expectf(t, kwargs["enable_thinking"].(json.Boolean) == wanted, "question %d", i)
	}
	quit(c)
}

@(test)
thoughts_stay_out_of_the_output_and_the_talk :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	script := Script{status = 200, pieces = {thought(f, "SECRET THOUGHT "), said(f, "Ten liters."), END}}
	c := talk(f, script, args = {"--think"})
	ask_it(c, "water", "ask + think › ")
	ask_it(c, "why", "ask + think › ")
	expect_lacks(t, screen(c), "SECRET")
	messages := messages_of(c, 1)
	if testing.expect_value(t, len(messages), 4) {
		testing.expect_value(t, messages[2], "assistant: Ten liters.")
	}
	bodies := asked_of(c.server)
	if testing.expect_value(t, len(bodies), 2) {
		expect_lacks(t, bodies[0], "SECRET")
		expect_lacks(t, bodies[1], "SECRET")
	}
	quit(c)
}

@(test)
the_chat_starts_with_think_or_quick :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	f.think = true
	c := talk(f)
	see_end(c, "\nask + think › ")
	ask_it(c, "water", "ask + think › ")
	bodies := asked_of(c.server)
	if testing.expect_value(t, len(bodies), 1) {
		value, _ := json.parse_string(bodies[0], .JSON, true)
		testing.expect_value(t, value.(json.Object)["chat_template_kwargs"].(json.Object)["enable_thinking"].(json.Boolean), true)
	}
	quit(c)

	c = talk(f, args = {"--quick"})
	see_end(c, "\nask › ")
	ask_it(c, "water")
	bodies = asked_of(c.server)
	if testing.expect_value(t, len(bodies), 1) {
		value, _ := json.parse_string(bodies[0], .JSON, true)
		testing.expect_value(t, value.(json.Object)["chat_template_kwargs"].(json.Object)["enable_thinking"].(json.Boolean), false)
	}
	quit(c)

	f.think = false
	c = talk(f, args = {"--think"})
	see_end(c, "\nask + think › ")
	ask_it(c, "water", "ask + think › ")
	bodies = asked_of(c.server)
	if testing.expect_value(t, len(bodies), 1) {
		value, _ := json.parse_string(bodies[0], .JSON, true)
		testing.expect_value(t, value.(json.Object)["chat_template_kwargs"].(json.Object)["enable_thinking"].(json.Boolean), true)
	}
	quit(c)
}

@(test)
the_chat_says_that_the_model_thinks :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	script := Script {
		status = 200,
		wait   = 3100 * time.Millisecond,
		pieces = {thought(f, "Hmm "), said(f, "Ten liters."), END},
		gaps   = {2000 * time.Millisecond},
	}
	c := talk(f, script, args = {"--think"})
	keys(c, "water\r")
	see_end(c, "\nask + think › water\nloading the model, 3 s")
	see_end(c, "thinking, 3 s")
	expect_has(t, string(c.raw[:]), "\x1b[2mthinking, 3 s\x1b[0m")
	see_end(c, "thinking, 4 s")
	see_end(c, " s in all\nask + think › ")
	expect_has(t, screen(c), "\nask + think › water\nTen liters.\n\n1  Garden/Apples.md\n")
	expect_lacks(t, screen(c), "thinking,")
	quit(c)

	c = talk(f, {status = 200, pieces = {thought(f, "Hmm ")}, hang = true, once = true}, args = {"--think"})
	start := time.tick_now()
	keys(c, "water\r")
	see(c, "thinking, ")
	keys(c, "\x03")
	see_end(c, "\nask + think › water\nStopped.\n1  Garden/Apples.md\nask + think › ")
	testing.expect(t, time.tick_since(start) < 5 * time.Second)
	quit(c)
}

@(test)
ctrl_c_stops_the_answer_and_not_the_chat :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	c := talk(f, {status = 200, pieces = {said(f, "Ten liters.")}, hang = true, once = true})
	keys(c, "\x03\x03")
	keys(c, "How much water do they need?\r")
	see_end(c, "\nTen liters.")
	start := time.tick_now()
	keys(c, "\x03")
	see_end(c, "\nTen liters.\n\nStopped.\n1  Garden/Apples.md\nask › ")
	testing.expect(t, time.tick_since(start) < 5 * time.Second)
	ask_it(c, "Why?")
	// What was on the screen belongs to the talk.
	testing.expect_value(t, messages_of(c, 1)[2], "assistant: Ten liters.")
	keys(c, "\x03")
	quit(c)
}

@(test)
ctrl_c_stops_the_search_too :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	c := talk(f)
	put(f, "refresh-slow", "")
	keys(c, "water\r")
	for start := time.tick_now(); !strings.contains(got(f, "wiki-log"), "refresh") && time.tick_since(start) < WAIT; {
		time.sleep(10 * time.Millisecond)
	}
	keys(c, "\x03")
	see_end(c, "\nStopped.\nask › ")
	expect_lacks(t, screen(c), "did not work")
	testing.expect_value(t, len(searched_for(f)), 0)
	time.sleep(2500 * time.Millisecond)
	testing.expect(t, !os.exists(in_dir(f, "refresh-late")), "the refresh went on")
	quit(c)
}

@(test)
the_chat_says_that_the_model_loads :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	c := talk(f, {status = 200, wait = 5500 * time.Millisecond, pieces = {said(f, "Ten liters."), END}})
	keys(c, "water\r")
	see_end(c, "\nask › water\nloading the model, 3 s")
	expect_has(t, string(c.raw[:]), "\x1b[2mloading the model, 3 s\x1b[0m")
	see_end(c, "\nask › water\nloading the model, 4 s")
	see_end(c, " s in all\nask › ")
	expect_has(t, screen(c), "\nask › water\nTen liters.\n\n1  Garden/Apples.md\n")
	quit(c)

	// A stop takes the line away, too.
	c = talk(f, {status = 200, hang = true, once = true})
	keys(c, "water\r")
	see_end(c, "\nloading the model, 3 s")
	keys(c, "\x03")
	see_end(c, "\nask › water\nStopped.\n1  Garden/Apples.md\nask › ")
	quit(c)
}

@(test)
problems_do_not_end_the_chat :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	c := talk(f)
	put(f, "search-fail", "no \x1b[2Jindex\n")
	keys(c, "water\r")
	see_end(c, "The search did not work: no [2Jindex\nask › ")
	os.remove(in_dir(f, "search-fail"))
	put(f, "search-out", "")
	keys(c, "Wie viel Wasser brauchen die Äpfel?\r")
	see_end(c, "\nDazu steht nichts im Vault.\nask › ")
	put(f, "search-out", "Garden/Apples.md\n")
	server_stop(c.server)
	keys(c, "water\r")
	see_end(c, fmt.aprintf("The model's server does not answer at http://127.0.0.1:%d.\n1  Garden/Apples.md\nask › ", f.port))
	keys(c, "\x04")
	term_end(c, 0)
}

@(test)
a_signal_leaves_the_terminal_as_it_was :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	c := talk(f)
	keys(c, "half a line")
	see_end(c, "half a line")
	posix.kill(posix.pid_t(c.process.pid), .SIGTERM)
	term_end(c, 143)
	server_stop(c.server)

	c = talk(f, {status = 200, pieces = {said(f, "Ten liters.")}, hang = true})
	keys(c, "water\r")
	see_end(c, "\nTen liters.")
	posix.kill(posix.pid_t(c.process.pid), .SIGHUP)
	term_end(c, 129)
	server_stop(c.server)
}

@(test)
a_terminal_that_is_gone_ends_the_chat :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	c := talk(f)
	posix.close(c.near)
	c.near = -1
	term_end(c, 129)
	server_stop(c.server)
}

@(test)
a_long_line_is_drawn_in_rows :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	c := talk(f, columns = 20, height = 5)
	keys(c, "abcdefghijklmnopqrstuvwxyz")
	see_end(c, "\nask › abcdefghijklm\nnopqrstuvwxyz")
	// A key in the middle changes these rows and none above them.
	keys(c, strings.repeat(LEFT, 14))
	keys(c, "-")
	see_end(c, "w forgets the talk, \n/quit or Ctrl+D leav\nes.\nask › abcdefghijkl-\nmnopqrstuvwxyz")
	// More rows than the window has: the part with the cursor.
	keys(c, "\x05")
	keys(c, strings.repeat("0123456789", 9))
	see(c, "\n2345678901234567890\n123456789")
	expect_has(t, screen(c), "/quit or Ctrl+D leav\nes.\n")
	keys(c, "\x01")
	see(c, "\nask › abcdefghijkl-\n")
	// All of it stays when it is asked.
	keys(c, "\r")
	see(c, "\nask › abcdefghijkl-m\nnopqrstuvwxyz0123456\n")
	see_end(c, "\nask › ")
	quit(c)
}

@(test)
a_new_width_draws_the_line_again :: proc(t: ^testing.T) {
	f := ready(t, 0)
	defer fixture_destroy(f)
	context.allocator = f.a
	c := talk(f, columns = 60)
	keys(c, "abcdefghijklmnopqrstuvwxyz")
	see_end(c, "xyz")
	term_size(c, 100, 24)
	keys(c, strings.repeat("0", 50))
	see_end(c, strings.concatenate({"leaves.\nask › abcdefghijklmnopqrstuvwxyz", strings.repeat("0", 50)}))
	keys(c, "\x15")
	quit(c)
}

@(test)
rows_and_the_cursor :: proc(t: ^testing.T) {
	Case :: struct {
		text:        string,
		cursor:      int,
		rows:        int,
		row, column: int,
	}
	// Ten columns, of which the last stays free, and a prompt of three.
	for c in ([]Case{
		{"", 0, 1, 0, 3},
		{"abcdef", 6, 1, 0, 9},
		{"abcdefg", 6, 2, 1, 0},
		{"abcdefg", 7, 2, 1, 1},
		{"a\nb", 1, 2, 0, 4},
		{"a\nb", 2, 2, 1, 0},
		{"\n\n", 2, 3, 2, 0},
		{"äöüÄÖÜ", 12, 1, 0, 9},
		{"a\u0308b", 3, 1, 0, 4},
		{"日本語", 9, 1, 0, 9},
		{"a日本語", 7, 2, 1, 0}, // a wide one does not fit into one column
	}) {
		rows, row, column := ask.lay_out(c.text, c.cursor, 3, 10, context.temp_allocator)
		testing.expectf(t, len(rows) == c.rows && row == c.row && column == c.column, "%q at %d: %d rows, row %d, column %d", c.text, c.cursor, len(rows), row, column)
	}
	// A window without room does no harm.
	rows, _, _ := ask.lay_out("abc", 3, 12, 1, context.temp_allocator)
	testing.expect_value(t, len(rows), 2)
}

@(test)
the_prompt_gives_way_in_a_narrow_window :: proc(t: ^testing.T) {
	testing.expect_value(t, ask.prompt_text(true, true, 24), "ask + web + think › ")
	testing.expect_value(t, ask.prompt_text(true, true, 23), "› ")
	testing.expect_value(t, ask.prompt_text(false, true, 20), "› ")
	testing.expect_value(t, ask.prompt_text(false, false, 20), "ask › ")
}

@(test)
no_question_needs_a_terminal :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	r := run(f)
	testing.expect_value(t, r.code, 64)
	expect_has(t, r.err, "no terminal")
	r = run(f, "--sources")
	testing.expect_value(t, r.code, 64)
	expect_has(t, r.err, "no question")
}
