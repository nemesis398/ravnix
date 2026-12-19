// What the tests of the digest share: the stand-in programs, a configuration,
// log notes, and the model's answers.
package ravnix_wiki_tests

import "core:encoding/json"
import "core:fmt"
import "core:hash"
import "core:os"
import "core:strings"
import "core:testing"
import wiki ".."

KEY :: "sk-made-up-4711"
EVENING :: "2026-12-19 21:00"
TEXT :: "The garden got two new beds, and the watering plan is settled."

// A key of the digest's configuration and its value as JSON; "" leaves the
// key out.
Setting :: struct {
	key, value: string,
}

// digest_fixture is a vault with the three programs of the digest and a
// model that answers from script. stop it with digest_destroy.
digest_fixture :: proc(t: ^testing.T, script: []Reply, settings: ..Setting) -> (f: ^Fixture, s: ^Server) {
	f = fixture(t)
	s = server_start(t, script)
	for name in ([]string{"rbw", "notify", "curl"}) {
		expect_no_err(f, os.symlink(self_exe(f), join(f, name)), "link a program of the digest")
	}
	digest_config(f, s.port, ..settings)
	return
}

digest_destroy :: proc(f: ^Fixture, s: ^Server) {
	server_stop(s)
	fixture_destroy(f)
}

digest_config :: proc(f: ^Fixture, port: int, settings: ..Setting) {
	list := make([dynamic]Setting, f.a)
	append(
		&list,
		Setting{"url", fmt.aprintf("\"http://127.0.0.1:%d/v1/messages\"", port, allocator = f.a)},
		Setting{"model", `"made-up-model"`},
		Setting{"keyItem", `"made-up item"`},
		Setting{"thinking", `"between_tools"`},
		Setting{"effort", `"low"`},
		Setting{"topic", `"services"`},
		Setting{"notify", quoted(f, join(f, "notify"))},
		Setting{"rbw", quoted(f, join(f, "rbw"))},
		Setting{"curl", quoted(f, join(f, "curl"))},
		Setting{"retryMs", "0"},
	)
	next: for s in settings {
		for &there in list {
			if there.key == s.key {
				there.value = s.value
				continue next
			}
		}
		append(&list, s)
	}
	b := strings.builder_make(f.a)
	for s in list {
		if s.value != "" {
			fmt.sbprintf(&b, "%s\"%s\": %s", ", " if strings.builder_len(b) > 0 else "", s.key, s.value)
		}
	}
	write_file(f, join(f, "digest.json"), strings.concatenate({"{", strings.to_string(b), "}"}, f.a))
}

quoted :: proc(f: ^Fixture, text: string) -> string {
	data, _ := json.marshal(text, {}, f.a)
	return string(data)
}

// answer is a whole answer of the model with one text.
answer :: proc(f: ^Fixture, text: string) -> string {
	return strings.concatenate({`{"type":"message","content":[{"type":"text","text":`, quoted(f, text), `}],"stop_reason":"end_turn"}`}, f.a)
}

PLAIN_ANSWER :: `{"type":"message","content":[{"type":"text","text":"` + TEXT + `"}],"stop_reason":"end_turn"}`
LINK_ANSWER :: `{"type":"message","content":[{"type":"text","text":"See [[Garden]]."}],"stop_reason":"end_turn"}`

// digest_run runs steps at a moment, with the digest's configuration.
digest_run :: proc(f: ^Fixture, moment: string, args: ..string) -> Result {
	e := env(f)
	e.day, e.time = moment[:10], moment[11:]
	all := make([dynamic]string, f.a)
	append(&all, "--digest", join(f, "digest.json"), "run")
	append(&all, ..args)
	return run_env(f, e, wiki.STEPS, ..all[:])
}

writer_path :: proc(f: ^Fixture, day, writer: string) -> string {
	return strings.concatenate({"Log/Log ", day, " – ", writer, ".md"}, f.a)
}

// writes makes a writer's log note with these lines.
writes :: proc(f: ^Fixture, day, writer: string, body: ..string) {
	raw(
		f,
		writer_path(f, day, writer),
		strings.concatenate({"---\ntype: log\ncreated: ", day, "\n---\n\n", strings.join(body, "\n", f.a), "\n"}, f.a),
	)
}

state_path :: proc(f: ^Fixture, name: string) -> string {
	return strings.concatenate({f.state, "/", name}, f.a)
}

set_state :: proc(f: ^Fixture, name, text: string) {
	if !os.exists(f.state) {
		make_dir(f, f.state)
	}
	write_file(f, state_path(f, name), text)
}

// mark is the line of a told entry in the two state files: the FNV-64a hash
// of writer, moment and text, with a zero byte between them.
mark :: proc(f: ^Fixture, writer, moment, text: string) -> string {
	whole := strings.concatenate({writer, "\x00", moment, "\x00", text}, f.a)
	return fmt.aprintf("%016x\n", hash.fnv64a(transmute([]byte)whole), allocator = f.a)
}

// head_of is the part of a state file before its text: the moment and the
// marks. without_marks is the file without the marks.
head_of :: proc(text: string) -> string {
	end := strings.index(text, "\n\n")
	return text[:end + 1] if end >= 0 else text
}

without_marks :: proc(f: ^Fixture, text: string) -> string {
	head := head_of(text)
	first := strings.index_byte(head, '\n') + 1
	return strings.concatenate({head[:first], text[len(head):]}, f.a)
}

// expect_state checks digest-from and digest-waiting but for the marks, which
// are expect_marks's; "" is no file.
expect_state :: proc(f: ^Fixture, from, waiting: string, loc := #caller_location) {
	got := without_marks(f, read_file(f, state_path(f, "digest-from")))
	want := strings.concatenate({from, "\n"}, f.a) if from != "" else ""
	testing.expectf(f.t, got == want, "digest-from holds %q, not %q", got, want, loc = loc)
	got = without_marks(f, read_file(f, state_path(f, "digest-waiting")))
	testing.expectf(f.t, got == waiting, "digest-waiting holds %q, not %q", got, waiting, loc = loc)
	testing.expect_value(f.t, os.exists(state_path(f, "digest-waiting")), waiting != "", loc = loc)
}

// expect_marks checks the marks of a state file, in any order.
expect_marks :: proc(f: ^Fixture, name: string, marks: ..string, loc := #caller_location) {
	head := head_of(read_file(f, state_path(f, name)))
	testing.expectf(f.t, strings.count(head, "\n") == 1 + len(marks), "%s holds not %d marks: %q", name, len(marks), head, loc = loc)
	for m in marks {
		testing.expectf(f.t, strings.contains(head, m), "%s holds no %q: %q", name, m, head, loc = loc)
	}
}

// post is a message as notify got it.
post :: proc(f: ^Fixture, day, text: string) -> string {
	return strings.concatenate({"**Notes, ", day, "**\n\n", text, "\n--\n"}, f.a)
}

expect_posts :: proc(f: ^Fixture, want: ..string, loc := #caller_location) {
	got := read_file(f, join(f, "notify-posts"))
	all := strings.concatenate(want, f.a)
	testing.expectf(f.t, got == all, "notify got\n%s\nnot\n%s", got, all, loc = loc)
}

expect_exit :: proc(f: ^Fixture, r: Result, code: int, loc := #caller_location) {
	testing.expectf(f.t, r.code == code, "the run exits %d, not %d: %s%s", r.code, code, r.out, r.err, loc = loc)
}

expect_has :: proc(f: ^Fixture, text, part: string, loc := #caller_location) {
	testing.expectf(f.t, strings.contains(text, part), "%q is not in\n%s", part, text, loc = loc)
}

expect_no :: proc(f: ^Fixture, text, part: string, loc := #caller_location) {
	testing.expectf(f.t, !strings.contains(text, part), "%q is in\n%s", part, text, loc = loc)
}

// sent is the body of a request as an object, and the one message in it.
sent :: proc(f: ^Fixture, s: ^Server, index: int, loc := #caller_location) -> (object: json.Object, message: string) {
	if !testing.expectf(f.t, index < len(s.requests), "there are %d requests, and none is number %d", len(s.requests), index, loc = loc) {
		return
	}
	value, err := json.parse_string(s.requests[index].body, .JSON, true, f.a)
	testing.expectf(f.t, err == nil, "the request is no JSON: %v", err, loc = loc)
	object, _ = value.(json.Object)
	messages, _ := object["messages"].(json.Array)
	if testing.expect_value(f.t, len(messages), 1, loc = loc) {
		first, _ := messages[0].(json.Object)
		testing.expect_value(f.t, text_value(first, "role"), "user", loc = loc)
		message = text_value(first, "content")
	}
	return
}

text_value :: proc(object: json.Object, key: string) -> string {
	text, _ := object[key].(json.String)
	return text
}

// log_part is what the message holds between <log> and </log>.
log_part :: proc(f: ^Fixture, message: string, loc := #caller_location) -> string {
	start := strings.index(message, "<log>\n")
	stop := strings.last_index(message, "</log>")
	if !testing.expectf(f.t, start >= 0 && stop > start, "the message has no log: %s", message, loc = loc) {
		return ""
	}
	return message[start + len("<log>\n"):stop]
}
