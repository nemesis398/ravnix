// The model in front of the search: what it is asked, when it is not, and the
// log of both, against a stand-in for the router of llama.cpp.
package ravnix_wiki_tests

import "base:intrinsics"
import "core:fmt"
import "core:net"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:testing"
import "core:thread"
import "core:time"
import wiki ".."

GUESS :: `{"choices":[{"finish_reason":"stop","message":{"role":"assistant","content":"The dough rests twice.\n\n--Call it the -a \"proof\", a well-known step."}}]}`
PLAIN_CALL :: "query\nvec: what makes a loaf light and airy\n--no-rerank\n--json\n-n\n20\n-c\nwiki\n"
MOMENT :: DAY + " " + CLOCK
LOAF :: "\twhat makes a loaf light and airy\n" // the end of a line in the log

// states is the router's list of models, as NAME, STATE, NAME, STATE.
states :: proc(f: ^Fixture, list: ..string) -> string {
	b := strings.builder_make(f.a)
	for i := 0; i < len(list); i += 2 {
		fmt.sbprintf(&b, `%s{{"id":"%s","status":{{"value":"%s"}}}}`, "," if i > 0 else "", list[i], list[i + 1])
	}
	return strings.concatenate({`{"object":"list","data":[`, strings.to_string(b), "]}"}, f.a)
}

// asks_first has the search ask the model "small" at port first.
asks_first :: proc(f: ^Fixture, port: int, limit := "5000") {
	search_config(
		f,
		{"modelUrl", fmt.aprintf("\"http://127.0.0.1:%d\"", port, allocator = f.a)},
		{"model", `"small"`},
		{"modelTimeoutMs", limit},
	)
	qmd_finds(f, "wiki/Kitchen/Bread.md")
}

ask_about_the_loaf :: proc(f: ^Fixture) {
	r := searching(f, "search", "what makes a loaf light and airy")
	testing.expectf(f.t, r.code == 0 && r.err == "", "search exits %d: %s", r.code, r.err)
	testing.expect_value(f.t, r.out, "Kitchen/Bread.md\n")
}

search_log :: proc(f: ^Fixture) -> string {
	return read_file(f, join(f, "state", "search-log"))
}

@(test)
search_hands_qmd_what_a_fitting_note_may_say :: proc(t: ^testing.T) {
	f := indexed_fixture(t)
	defer fixture_destroy(f)
	s := server_start(t, {{status = 200, body = states(f, "big", "unloaded", "small", "loaded")}, {status = 200, body = GUESS}})
	defer server_stop(s)
	asks_first(f, s.port)
	ask_about_the_loaf(f)

	if !testing.expect_value(t, len(s.requests), 2) {
		return
	}
	testing.expect_value(t, s.requests[0].line, "GET /models HTTP/1.1")
	testing.expect_value(t, s.requests[1].line, "POST /v1/chat/completions?autoload=false HTTP/1.1")
	body := s.requests[1].body
	testing.expectf(t, strings.has_prefix(body, `{"model":"small",`), "the request is %s", body)
	testing.expectf(t, strings.contains(body, `Question: what makes a loaf light and airy"}]`), "the request is %s", body)

	// One line, and no word after a dash, which qmd would refuse.
	calls := qmd_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(
		t,
		calls[0],
		"query\nhyde: The dough rests twice. Call it the a \"proof\", a well-known step.\nvec: what makes a loaf light and airy\n--no-rerank\n--json\n-n\n20\n-c\nwiki\n",
	)
	log := search_log(f)
	testing.expectf(t, strings.has_prefix(log, MOMENT + " model ") && strings.has_suffix(log, " s" + LOAF), "the log is %q", log)
}

@(test)
search_takes_the_card_from_no_other_model :: proc(t: ^testing.T) {
	for state in ([]string{"loaded", "loading"}) {
		f := indexed_fixture(t)
		defer fixture_destroy(f)
		s := server_start(t, {{status = 200, body = states(f, "small", "unloaded", "big", state)}})
		defer server_stop(s)
		asks_first(f, s.port)
		ask_about_the_loaf(f)
		testing.expect_value(t, len(s.requests), 1)
		testing.expect_value(t, qmd_calls(f)[0], PLAIN_CALL)
		testing.expect_value(t, search_log(f), MOMENT + " plain: big has the card" + LOAF)
	}
}

@(test)
search_has_the_model_loaded_on_a_free_card_and_does_not_wait :: proc(t: ^testing.T) {
	f := indexed_fixture(t)
	defer fixture_destroy(f)
	s := server_start(
		t,
		{
			{status = 200, body = states(f, "big", "sleeping", "small", "unloaded")},
			{status = 200, body = `{"success":true}`},
			{status = 200, body = states(f, "big", "unloaded", "small", "loading")},
		},
	)
	defer server_stop(s)
	asks_first(f, s.port)
	ask_about_the_loaf(f)
	ask_about_the_loaf(f)
	if !testing.expect_value(t, len(s.requests), 3) {
		return
	}
	testing.expect_value(t, s.requests[1].line, "POST /models/load HTTP/1.1")
	testing.expect_value(t, s.requests[1].body, `{"model":"small"}`)
	testing.expect_value(t, qmd_calls(f)[0], PLAIN_CALL)
	testing.expect_value(t, qmd_calls(f)[1], PLAIN_CALL)
	testing.expect_value(
		t,
		search_log(f),
		MOMENT + " plain: small was not loaded, it loads now" + LOAF + MOMENT + " plain: small is still loading" + LOAF,
	)
}

@(test)
search_goes_on_without_a_server :: proc(t: ^testing.T) {
	f := indexed_fixture(t)
	defer fixture_destroy(f)
	port, socket := silent_port(t)
	defer net.close(socket)
	asks_first(f, port)
	ask_about_the_loaf(f)
	testing.expect_value(t, qmd_calls(f)[0], PLAIN_CALL)
	testing.expect_value(t, search_log(f), MOMENT + " plain: the model's server cannot be reached" + LOAF)
}

@(test)
search_waits_for_the_model_no_longer_than_its_limit :: proc(t: ^testing.T) {
	f := indexed_fixture(t)
	defer fixture_destroy(f)
	// The limit is for both requests together.
	s := server_start(t, {{status = 200, body = states(f, "small", "loaded"), delay = 1500 * time.Millisecond}, {hang = true}})
	defer server_stop(s)
	asks_first(f, s.port, "2500")
	started := time.tick_now()
	ask_about_the_loaf(f)
	took := time.tick_since(started)
	testing.expectf(t, took >= 2400 * time.Millisecond && took < 3400 * time.Millisecond, "it took %v", took)
	testing.expect_value(t, len(s.requests), 2)
	testing.expect_value(t, qmd_calls(f)[0], PLAIN_CALL)
	testing.expect_value(t, search_log(f), MOMENT + " plain: no answer in time" + LOAF)
}

@(test)
the_limit_is_five_seconds :: proc(t: ^testing.T) {
	f := indexed_fixture(t)
	defer fixture_destroy(f)
	search_config(f, {"modelUrl", `"http://llm.example.org:8082/"`}, {"model", `"small"`})
	context.allocator = f.a
	c, why := wiki.parse_search_config(read_file(f, join(f, "search.json")))
	testing.expect_value(t, why, "")
	testing.expect_value(t, c.model.?, wiki.Guess_Model{"http://llm.example.org:8082", "small", 5 * time.Second})
}

@(test)
the_model_changes_nothing_else_of_a_question :: proc(t: ^testing.T) {
	f := indexed_fixture(t)
	defer fixture_destroy(f)
	s := server_start(t, {{status = 200, body = states(f, "small", "sleeping")}, {status = 200, body = GUESS}})
	defer server_stop(s)
	asks_first(f, s.port)
	r := searching(f, "search", "-n", "3", "-c", "archive", "--json", `the "big" C:\oven on host7`)
	testing.expectf(t, r.code == 0 && r.err == "", "search exits %d: %s", r.code, r.err)
	testing.expect_value(t, len(s.requests), 2)
	body := s.requests[1].body
	testing.expectf(t, strings.contains(body, `Question: the \"big\" C:\\oven on host7"}]`), "the request is %s", body)
	testing.expect_value(
		t,
		qmd_calls(f)[0],
		"query\nhyde: The dough rests twice. Call it the a \"proof\", a well-known step.\nvec: the \"big\" C:\\oven on host7\nlex: the big C:\\oven on host7\n--no-rerank\n--json\n-n\n3\n-c\narchive\n",
	)
}

@(test)
the_log_tells_a_model_that_cannot_load_from_one_that_loads :: proc(t: ^testing.T) {
	FAILED :: `{"data":[{"id":"small","status":{"value":"unloaded","failed":true,"exit_code":1}}]}`
	Case :: struct {
		list, load: Reply,
		reason:     string,
	}
	for c in ([]Case {
			{{status = 200, body = FAILED}, {status = 200, body = `{"success":true}`}, "small could not be loaded, it is tried again"},
			{{status = 200, body = `{"data":[{"id":"small","status":{"value":"unloaded"}}]}`}, {status = 500, body = "{}"}, "the model's server answered with HTTP 500"},
		}) {
		f := indexed_fixture(t)
		defer fixture_destroy(f)
		s := server_start(t, {c.list, c.load})
		defer server_stop(s)
		asks_first(f, s.port)
		ask_about_the_loaf(f)
		testing.expect_value(t, len(s.requests), 2)
		testing.expect_value(t, search_log(f), strings.concatenate({MOMENT, " plain: ", c.reason, LOAF}, f.a))
	}
}

@(test)
search_goes_on_after_an_answer_of_no_use :: proc(t: ^testing.T) {
	Case :: struct {
		list, answer: Reply,
		reason:       string,
	}
	for c in ([]Case {
			{{status = 500, body = "{}"}, {}, "the model's server answered with HTTP 500"},
			{{status = 200, body = "no"}, {}, "the model's server gave no list of models"},
			{{status = 200, body = `{"data":[{"id":"big","status":{"value":"loaded"}}]}`}, {}, "the model's server has no model small"},
			{{status = 200, body = `{"data":[{"id":"small"}]}`}, {status = 400, body = "{}"}, "the model's server answered with HTTP 400"},
			{{status = 200, body = `{"data":[{"id":"small"}]}`}, {status = 200, body = "no"}, "the answer holds no text"},
			{{status = 200, body = `{"data":[{"id":"small"}]}`}, {status = 200, body = `{"choices":[]}`}, "the answer holds no text"},
			{
				{status = 200, body = `{"data":[{"id":"small"}]}`},
				{status = 200, body = "{\"choices\":[{\"message\":{\"content\":\" - \\n\uFEFF\"}}]}"},
				"the answer holds no text",
			},
		}) {
		f := indexed_fixture(t)
		defer fixture_destroy(f)
		s := server_start(t, {c.list, c.answer})
		defer server_stop(s)
		asks_first(f, s.port)
		ask_about_the_loaf(f)
		testing.expect_value(t, qmd_calls(f)[0], PLAIN_CALL)
		want := strings.concatenate({MOMENT, " plain: ", c.reason, LOAF}, f.a)
		testing.expect_value(t, search_log(f), want)
	}
}

@(test)
search_without_a_model_asks_none_and_logs_nothing :: proc(t: ^testing.T) {
	f := indexed_fixture(t)
	defer fixture_destroy(f)
	qmd_finds(f, "wiki/Kitchen/Bread.md")
	ask_about_the_loaf(f)
	testing.expect_value(t, qmd_calls(f)[0], PLAIN_CALL)
	testing.expect(t, !os.exists(join(f, "state", "search-log")))
}

// logs adds a line for a question, as a search does.
logs :: proc(f: ^Fixture, question: string, e: wiki.Environment, loc := #caller_location) {
	context.allocator = f.a
	why := wiki.log_search({state = join(f, "state"), state_given = true}, e, "model 1.0 s", question)
	testing.expect_value(f.t, why, "", loc)
}

@(test)
the_log_holds_a_question_on_one_line :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	long := strings.repeat("ä", 300, f.a)
	odd := strings.concatenate({"a", long}, f.a)
	for c in ([][2]string {
			{"how\tlong\r\ndoes  it\n\n rest? ", "how long does it rest?"},
			{"a \x1b[31mred\x00 one", "a [31mred one"},
			{"bad \xff byte", "bad \uFFFD byte"},
			{long, long[:500]},
			{odd, odd[:499]},
		}) {
		os.remove(join(f, "state", "search-log"))
		logs(f, c[0], env(f))
		testing.expect_value(t, search_log(f), strings.concatenate({MOMENT, " model 1.0 s\t", c[1], "\n"}, f.a))
	}
}

@(test)
the_log_keeps_its_lines_for_30_days :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	path := join(f, "state", "search-log")
	KEPT :: "2026-11-19 00:00 model 1.0 s\n2026-12-01 10:00 plain: a reason\tan older one"
	make_dir(f, join(f, "state"))
	write_file(f, path, "2025-12-19 03:30 model 1.0 s\n2026-11-18 23:59 model 1.0 s\ttoo old\nno moment\n" + KEPT)
	logs(f, "one", env(f))
	want := KEPT + "\n" + MOMENT + " model 1.0 s\tone\n"
	testing.expect_value(t, search_log(f), want)

	// Lines go by whole days, so no later search of the day replaces the file.
	before, after: linux.Stat
	testing.expect_value(t, linux.stat(strings.clone_to_cstring(path, f.a), &before), linux.Errno.NONE)
	late := env(f)
	late.time = "23:59"
	logs(f, "late", late)
	testing.expect_value(t, linux.stat(strings.clone_to_cstring(path, f.a), &after), linux.Errno.NONE)
	testing.expect_value(t, after.ino, before.ino)
	want = strings.concatenate({want, DAY + " 23:59 model 1.0 s\tlate\n"}, f.a)
	testing.expect_value(t, search_log(f), want)

	// Without a day nobody knows what is old.
	e := env(f)
	e.day, e.time = "", ""
	logs(f, "two", e)
	testing.expect_value(t, search_log(f), strings.concatenate({want, "  model 1.0 s\ttwo\n"}, f.a))
}

@(test)
the_log_is_for_its_owner_alone :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	path := join(f, "state", "search-log")
	cpath := strings.clone_to_cstring(path, f.a)
	make_dir(f, join(f, "state"))
	for old in ([]string{"", "2026-12-18 10:00 model 1.0 s\n", "2025-12-18 10:00 model 1.0 s\n"}) {
		write_file(f, path, old)
		linux.chmod(cpath, transmute(linux.Mode)u32(0o644))
		logs(f, "one", env(f))
		st: linux.Stat
		testing.expect_value(t, linux.stat(cpath, &st), linux.Errno.NONE)
		testing.expect_value(t, transmute(u32)st.mode & 0o777, 0o600)
	}
}

// no_waiting_for_the_disk makes fsync and fdatasync fail with EIO in this
// thread, for the rest of its life.
no_waiting_for_the_disk :: proc() -> bool {
	Rule :: struct {
		code:   u16,
		jt, jf: u8,
		k:      u32,
	}
	Program :: struct {
		len:   u16,
		rules: [^]Rule,
	}
	rules := [?]Rule {
		{0x20, 0, 0, 0}, // load the number of the system call
		{0x15, 1, 0, u32(linux.SYS_fsync)},
		{0x15, 0, 1, u32(linux.SYS_fdatasync)},
		{0x06, 0, 0, 0x0005_0000 | u32(linux.Errno.EIO)}, // SECCOMP_RET_ERRNO
		{0x06, 0, 0, 0x7fff_0000}, // SECCOMP_RET_ALLOW
	}
	program := Program{len(rules), raw_data(rules[:])}
	PR_SET_SECCOMP, PR_SET_NO_NEW_PRIVS, SECCOMP_MODE_FILTER :: 22, 38, 2
	if intrinsics.syscall(linux.SYS_prctl, PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) != 0 {
		return false
	}
	return intrinsics.syscall(linux.SYS_prctl, PR_SET_SECCOMP, SECCOMP_MODE_FILTER, uintptr(&program), 0, 0) == 0
}

// The other searches wait for the log only for a moment, and a disk that is
// busy can take longer than that.
@(test)
the_log_does_not_wait_for_the_disk :: proc(t: ^testing.T) {
	Search :: struct {
		state:     string,
		env:       wiki.Environment,
		filtered:  bool,
		log, sync: bool, // whether each went well
	}
	f := fixture(t)
	defer fixture_destroy(f)
	make_dir(f, join(f, "state"))
	write_file(f, join(f, "state", "search-log"), "2025-12-19 03:30 model 1.0 s\told\n")
	s := Search {
		state = join(f, "state"),
		env   = env(f),
	}
	// In a thread of its own, which takes the filter with it when it ends.
	worker := thread.create_and_start_with_data(&s, proc(data: rawptr) {
		s := cast(^Search)data
		context.allocator = context.temp_allocator
		s.filtered = no_waiting_for_the_disk()
		s.sync = wiki.replace_state(s.state, "other", "text") == ""
		s.log = wiki.log_search({state = s.state, state_given = true}, s.env, "model 1.0 s", "one") == ""
		free_all(context.temp_allocator)
	})
	thread.join(worker)
	thread.destroy(worker)
	testing.expect(t, s.filtered)
	testing.expect(t, !s.sync, "the filter does not work")
	testing.expect(t, s.log)
	testing.expect_value(t, search_log(f), MOMENT + " model 1.0 s\tone\n")
}

@(test)
searches_at_once_lose_no_line_of_the_log :: proc(t: ^testing.T) {
	SEARCHES :: 16
	Search :: struct {
		state:       string,
		env:         wiki.Environment,
		number, bad: int,
	}
	f := fixture(t)
	defer fixture_destroy(f)
	path := join(f, "state", "search-log")
	make_dir(f, join(f, "state"))
	for _ in 0 ..< 5 {
		// The first of them drops a line, so the file is replaced under the others.
		write_file(f, path, "2025-12-19 03:30 model 1.0 s\told\n")
		searches: [SEARCHES]Search
		workers: [SEARCHES]^thread.Thread
		for &s, i in searches {
			s = {join(f, "state"), env(f), i, 0}
			workers[i] = thread.create_and_start_with_data(&s, proc(data: rawptr) {
				s := cast(^Search)data
				context.allocator = context.temp_allocator
				question := fmt.tprintf("question %d.", s.number)
				if wiki.log_search({state = s.state, state_given = true}, s.env, "model 1.0 s", question) != "" {
					s.bad += 1
				}
				free_all(context.temp_allocator)
			})
		}
		for w in workers {
			thread.join(w)
			thread.destroy(w)
		}
		log := search_log(f)
		testing.expect_value(t, strings.count(log, "\n"), SEARCHES)
		for s in searches {
			testing.expect_value(t, s.bad, 0)
			testing.expect(t, strings.contains(log, fmt.aprintf("\tquestion %d.\n", s.number, allocator = f.a)))
		}
	}
}

@(test)
search_goes_on_when_its_log_cannot_be_written :: proc(t: ^testing.T) {
	f := indexed_fixture(t)
	defer fixture_destroy(f)
	port, socket := silent_port(t)
	defer net.close(socket)
	asks_first(f, port)
	make_dir(f, join(f, "state", "search-log"))
	r := searching(f, "search", "what makes a loaf light and airy")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.out, "Kitchen/Bread.md\n")
	testing.expectf(t, strings.contains(r.err, "search-log"), "it says %q", r.err)
}

@(test)
a_model_has_an_address_and_a_name :: proc(t: ^testing.T) {
	f := indexed_fixture(t)
	defer fixture_destroy(f)
	for settings in ([][2]Setting {
			{{"modelUrl", `"http://llm.example.org:8082"`}, {"model", "null"}},
			{{"modelUrl", "null"}, {"model", `"small"`}},
			{{"modelUrl", `"llm.example.org"`}, {"model", `"small"`}},
		}) {
		search_config(f, settings[0], settings[1])
		r := searching(f, "search", "bread")
		testing.expect_value(t, r.code, 1)
		testing.expectf(t, strings.contains(r.err, "model"), "it says %q", r.err)
	}
}
