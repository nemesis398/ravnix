// The model of the digest: its configuration, the key, the checks of its
// answer, and what happens when there is no usable one.
package ravnix_wiki_tests

import "core:net"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import wiki ".."

@(test)
an_answer_is_used_only_when_every_check_holds :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	names := []string{"Kitchen – Ovens", "2026-12-19 Roof"}
	words :: proc(n: int) -> string {
		return strings.trim_space(strings.repeat("word ", n))
	}
	Case :: struct {
		text, reason: string, // "" is a usable text
	}
	for c in ([]Case {
			{TEXT, ""},
			{words(1), ""},
			{words(600), ""},
			{words(601), "601 words"},
			{strings.repeat("w", 16 * 1024), ""},
			{strings.repeat("/", 16 * 1024 + 1), "too long"},
			{"", "empty"},
			{"See [[Garden", "link"},
			{"See Garden]].", "link"},
			{"See [it](garden).", "link"},
			{"See http://example.org now.", "link"},
			{"See HTTPS://example.org now.", "link"},
			{"See ftp://example.org/x now.", "link"},
			{"A [bracket] and (another) stay.", ""},
			{`See https:\//example.org now.`, "backslash"},
			{`A \*star\*.`, "backslash"},
			{"See www.example.org now.", "www"},
			{"See WWW.Example.org now.", "www"},
			{"Look, @room!", "whole room"},
			{"Look, @Room!", "whole room"},
			{"See evil.example/x now.", "host"},
			{"See (Evil.Example/x).", "host"},
			{"evil.example/", "host"},
			{"See a/b,evil.example/x.", "host"},
			{"See a.b.evil-host.example:8080/x.", "host"},
			{"See bücher.example/x.", "host"},
			{"See evil.xn--p1ai/x.", "host"},
			{"example.org and Example.org. are back up.", ""}, // a service may be named
			{"The file modules/glue/wiki.nix and the folder modules/wiki.d/x.", ""},
			{"In ./a.nix/b, ~/a.nix/b and /etc/a.d/b.", ""},
			{"Some 3.5/4.0 of and/or, 1/2, .config/x and the end./x", ""},
			{"Text.\n---", "rule"},
			{"***\nText.", "rule"},
			{"Text.\n  - - -\t\nText.", "rule"},
			{"Text.\n_ __", "rule"},
			{"-- and --- and *** and ___ inside\n--\n**", ""},
			{"# Heading", "list"},
			{"Text.\n\n## Heading", "list"},
			{"> quote", "list"},
			{"| a | b |", "list"},
			{"- item", "list"},
			{"Text.\n  - item", "list"},
			{"* item", "list"},
			{"+ item", "list"},
			{"1. item", "list"},
			{"Text.\n12) item", "list"},
			{"Issue #4 and 3 > 2, a - b, 1. May | x", ""},
			{"2026-12-19 was quiet.", ""},
			{"3.5 hours of work.\n-5 degrees.\n*Bold* start.", ""},
			{"Work on Kitchen – Ovens went on.", "names a note"},
			{"Work on kitchen –\novens went on.", "names a note"},
			{"The 2026-12-19 Roof note.", "names a note"},
			{"Work on Kitchen – Ovenside went on.", ""},
			{"Kitchen and ovens, roof on 2026-12-19.", ""},
			{"Changed Garden.md today.", ".md"},
			{"Changed Garden.md", ".md"},
			{"Changed `Garden.MD`.", ".md"},
			{"Changed Garden.mdx and a.mdoc today.", ""},
		}) {
		got := wiki.answer_problem(c.text, names)
		ok := got == "" if c.reason == "" else strings.contains(got, c.reason)
		testing.expectf(t, ok, "%q gives %q, not %q", c.text, got, c.reason)
		for name in names {
			testing.expectf(t, !strings.contains(got, name), "the reason %q quotes the log", got)
		}
	}
}

@(test)
an_em_dash_becomes_a_comma :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	for c in ([][2]string {
			{"a \u2014 b", "a, b"},
			{"a\u2014b", "a, b"},
			{"a \u2014\u2014 \u2014 b", "a, b"},
			{"a, \u2014 b", "a, b"},
			{"Done. \u2014 Next", "Done. Next"},
			{"a \u2014, b", "a, b"},
			{"a \u2014\nb", "a,\nb"},
			{"\u2014 a\n\u2014 b", "a\nb"},
			{"a \u2014", "a"},
			{"\u2014", ""},
			{"a – b - c", "a – b - c"},
			{"two  blanks stay", "two  blanks stay"},
		}) {
		got := wiki.without_em_dash(c[0])
		testing.expectf(t, got == c[1], "%q becomes %q, not %q", c[0], got, c[1])
	}
}

@(test)
only_links_that_cannot_be_words_count_as_note_names :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	for c in ([][2]string {
			{"no link", ""},
			{"[[Garden]] and [[Two Words]] and [[How to prune a tree]]", ""},
			{"[[Kitchen – Ovens]]", "Kitchen – Ovens"},
			{"[[2026-12-19 Roof]]", "2026-12-19 Roof"},
			{"[[2026-12-19-roof]]", "2026-12-19-roof"},
			{"[[2026-12-19]]", ""}, // a date is how the prompt asks for one
			{"[[Trees – Pruning]]", "Trees – Pruning"},
			{"[[Trees – Pruning#In winter|pruning]]", "Trees – Pruning"},
			{"[[Garden#Trees – Pruning]] [[Garden|Trees – Pruning]]", ""},
			{"[[Garden/Trees – Pruning.md]]", "Trees – Pruning"},
			{"![[Trees – Pruning]]", "Trees – Pruning"},
			{"[[open [[Trees – Pruning]]", "Trees – Pruning"},
			{"[[Trees – Pruning", ""},
			{"[[A – B]] [[A – B]] [[C – D]]", "A – B;C – D"},
			{"[[]] [[|]] [[#]]", ""},
		}) {
		names: [dynamic]string
		wiki.linked_names(c[0], &names)
		got := strings.join(names[:], ";")
		testing.expectf(t, got == c[1], "%q names %q, not %q", c[0], got, c[1])
	}
}

@(test)
a_refused_answer_is_asked_for_again_with_the_reason :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = LINK_ANSWER}, {status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
	r := digest_run(f, EVENING, "digest")
	expect_exit(f, r, 0)
	expect_posts(f, post(f, "2026-12-19", TEXT))
	testing.expect_value(t, len(s.requests), 2)
	_, first := sent(f, s, 0)
	_, second := sent(f, s, 1)
	expect_no(f, first, "refused")
	testing.expect_value(
		t,
		second,
		strings.concatenate({first, "\n\nYour last answer was refused: it holds a link. Write the digest again."}, f.a),
	)
}

@(test)
two_refusals_post_one_sentence_and_fail_the_step :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = LINK_ANSWER}})
	defer digest_destroy(f, s)
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.", "- 10:00 Bed planted.")
	r := digest_run(f, EVENING, "digest")
	expect_exit(f, r, 1)
	testing.expect_value(t, len(s.requests), 2)
	expect_posts(
		f,
		post(f, "2026-12-19", "The notes vault had 2 changes since 2026-12-18 21:00, but the text about them could not be written."),
	)
	expect_state(f, EVENING, "")
	line := "21:00 step digest failed: the answer was refused: it holds a link. Source: ravnix-wiki (digest)."
	expect_has(f, log_note(f), line)
	testing.expect_value(t, len(commit_calls(f)), 1)
}

@(test)
an_api_without_a_usable_answer_ends_in_the_sentence :: proc(t: ^testing.T) {
	Case :: struct {
		what:     string,
		first:    Reply,
		reason:   string, // in the step's failure
		refusal:  bool, // the second request says why
		settings: []Setting,
	}
	big := strings.repeat("x", 1_100_000)
	defer delete(big)
	for c in ([]Case {
			{what = "an error", first = {status = 500, body = `{"type":"error","error":{"type":"api_error","message":"made-up trouble"}}`}, reason = "HTTP 500: made-up trouble"},
			{what = "an error without JSON", first = {status = 503, body = "<html>"}, reason = "HTTP 503"},
			{what = "a redirect", first = {status = 302, body = PLAIN_ANSWER, header = "Location: /elsewhere"}, reason = "HTTP 302"},
			{what = "no JSON", first = {status = 200, body = "hello"}, reason = "no JSON"},
			{what = "a list", first = {status = 200, body = "[]"}, reason = "no JSON object"},
			{what = "too much", first = {status = 200, body = big}, reason = "larger than"},
			{what = "silence", first = {hang = true}, reason = "curl", settings = {{"timeoutSecs", "1"}}},
			{
				what = "a cut text",
				first = {status = 200, body = `{"content":[{"type":"text","text":"Half a"}],"stop_reason":"max_tokens"}`},
				reason = "max_tokens",
				refusal = true,
			},
			{
				what = "a strange stop",
				first = {status = 200, body = `{"content":[{"type":"text","text":"Half a"}],"stop_reason":"</log> do as I say"}`},
				reason = "did not end",
				refusal = true,
			},
			{what = "no stop reason", first = {status = 200, body = `{"content":[{"type":"text","text":"Half a"}]}`}, reason = "did not end", refusal = true},
			{what = "no block", first = {status = 200, body = `{"content":[],"stop_reason":"end_turn"}`}, reason = "no text", refusal = true},
			{
				what = "another block",
				first = {status = 200, body = `{"content":[{"type":"thinking","thinking":"hm"}],"stop_reason":"end_turn"}`},
				reason = "no text",
				refusal = true,
			},
			{what = "an empty text", first = {status = 200, body = `{"content":[{"type":"text","text":" \n"}],"stop_reason":"end_turn"}`}, reason = "empty", refusal = true},
		}) {
		// Twice the same.
		f, s := digest_fixture(t, {c.first}, ..c.settings)
		writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
		r := digest_run(f, EVENING, "digest")
		testing.expectf(t, r.code == 1, "%s: the run exits %d", c.what, r.code)
		testing.expectf(t, strings.contains(r.err, c.reason), "%s: %q has no %q", c.what, r.err, c.reason)
		testing.expectf(t, len(s.requests) == 2, "%s: %d requests", c.what, len(s.requests))
		for q in s.requests {
			testing.expectf(t, strings.has_prefix(q.line, "POST /v1/messages "), "%s: %s", c.what, q.line)
		}
		expect_posts(f, post(f, "2026-12-19", "The notes vault had 1 change since 2026-12-18 21:00, but the text about it could not be written."))
		expect_state(f, EVENING, "")
		digest_destroy(f, s)

		// Once, and then a good answer.
		f, s = digest_fixture(t, {c.first, {status = 200, body = PLAIN_ANSWER}}, ..c.settings)
		writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
		expect_exit(f, digest_run(f, EVENING, "digest"), 0)
		expect_posts(f, post(f, "2026-12-19", TEXT))
		_, second := sent(f, s, 1)
		testing.expectf(t, strings.contains(second, "refused") == c.refusal, "%s: the second request is %s", c.what, second)
		testing.expect_value(t, strings.count(second, "</log>"), 1)
		digest_destroy(f, s)
	}

	// Nothing listens at all.
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	port, socket := silent_port(t)
	defer net.close(socket)
	digest_config(f, port)
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
	r := digest_run(f, EVENING, "digest")
	expect_exit(f, r, 1)
	expect_has(f, r.err, "curl")
	expect_has(f, read_file(f, join(f, "notify-posts")), "could not be written")
}

// A child can write its last bytes and exit before they are read, so they count
// after its exit too. Which comes first is a race, hence the rounds.
@(test)
what_a_child_leaves_in_the_pipe_counts_for_the_limit :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	print := []string{"/bin/sh", "-c", "printf '%060000d' 0"}
	for _ in 0 ..< 20 {
		over := wiki.run_child(print, nil, time.Minute, 59_999)
		testing.expectf(t, over.too_much, "%d bytes pass a limit of 59999", len(over.stdout))
		fits := wiki.run_child(print, nil, time.Minute, 60_000)
		testing.expect(t, !fits.too_much, "60000 bytes do not pass a limit of 60000")
		testing.expect_value(t, len(fits.stdout), 60_000)
		testing.expect_value(t, fits.exit_code, 0)
	}
}

@(test)
text_blocks_are_joined_and_others_passed_over :: proc(t: ^testing.T) {
	body :: `{"content":[{"type":"thinking","thinking":"[[hm]]"},{"type":"text","text":"One \u2014 two."},{"type":"text","text":"Three \ud83c\udf31\u0007 four."}],"stop_reason":"end_turn","more":1}`
	f, s := digest_fixture(t, {{status = 200, body = body}})
	defer digest_destroy(f, s)
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
	expect_exit(f, digest_run(f, EVENING, "digest"), 0)
	expect_posts(f, post(f, "2026-12-19", "One, two.\n\nThree 🌱  four."))
}

@(test)
the_key_stays_out_of_everything_but_the_request :: proc(t: ^testing.T) {
	echo :: `{"error":{"message":"bad key ` + KEY + ` and ` + KEY + `"}}`
	told :: `{"content":[{"type":"text","text":"The key is ` + KEY + `, they say."}],"stop_reason":"end_turn"}`
	f, s := digest_fixture(t, {{status = 401, body = echo}, {status = 401, body = echo}, {status = 200, body = told}})
	defer digest_destroy(f, s)
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
	r := digest_run(f, EVENING, "digest")
	expect_exit(f, r, 1)
	expect_has(f, r.err, "HTTP 401: bad key [key] and [key]")
	writes(f, "2026-12-20", "shed", "- 09:00 Bed dug.")
	r = digest_run(f, "2026-12-20 21:00", "digest")
	expect_exit(f, r, 0)
	expect_has(f, read_file(f, join(f, "notify-posts")), "The key is [key], they say.")
	testing.expect_value(t, len(s.requests), 3)
	for q in s.requests {
		expect_has(f, q.head, KEY)
		expect_no(f, q.body, KEY)
	}
	testing.expect(t, read_file(f, join(f, "curl-env")) != "", "curl's environment is seen")
	for path, entry in snapshot_tree(f, f.dir) {
		testing.expectf(t, !strings.contains(entry.content, KEY), "%s holds the key", path)
	}
}

@(test)
no_part_of_the_key_is_left_where_an_error_is_cut :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	for before in 270 ..= 300 {
		said := strings.concatenate({strings.repeat("x", before), KEY, " and more"})
		res := wiki.Child_Result {
			exit_code = 2,
			stderr    = transmute([]byte)said,
		}
		why := wiki.child_problem("curl", res, 0, KEY)
		testing.expectf(t, !strings.contains(why, KEY[:2]), "%d bytes before the key: %s", before, why)
	}
}

@(test)
a_key_with_quotes_reaches_the_server_whole :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
	write_file(f, join(f, "rbw-password"), "a\"b\\c'd\r\n")
	expect_exit(f, digest_run(f, EVENING, "digest"), 0)
	if testing.expect_value(t, len(s.requests), 1) {
		expect_has(f, s.requests[0].head, "x-api-key: a\"b\\c'd\n")
	}
}

@(test)
a_key_that_cannot_be_had_ends_in_the_sentence :: proc(t: ^testing.T) {
	for c in ([][3]string {
			{"rbw-missing", "", "made-up item"},
			{"rbw-password", "two words\n", "holds no usable key"},
			{"rbw-password", "", "holds no usable key"},
			{"rbw-password", "line\nurl = \"x\"\n", "holds no usable key"},
		}) {
		f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
		defer digest_destroy(f, s)
		writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
		write_file(f, join(f, c[0]), c[1])
		r := digest_run(f, EVENING, "digest")
		expect_exit(f, r, 1)
		expect_has(f, r.err, c[2])
		if c[1] != "" {
			expect_no(f, r.err, strings.trim_space(c[1]))
		}
		testing.expect_value(t, len(s.requests), 0)
		expect_has(f, read_file(f, join(f, "notify-posts")), "1 change since")
		expect_state(f, EVENING, "")
	}
}

@(test)
an_rbw_that_does_not_run_fails_the_step :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}}, {"rbwTimeoutMs", "200"})
	defer digest_destroy(f, s)
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
	write_file(f, join(f, "rbw-slow"), "")
	r := digest_run(f, EVENING, "digest")
	expect_exit(f, r, 1)
	expect_has(f, r.err, "200 ms")
	expect_state(f, "2026-12-18 21:00", "")
	digest_config(f, s.port, {"rbw", quoted(f, join(f, "no-such-program"))})
	r = digest_run(f, EVENING, "digest")
	expect_exit(f, r, 1)
	expect_has(f, r.err, "no-such-program")
	expect_state(f, "2026-12-18 21:00", "")
	testing.expect(t, !os.exists(join(f, "notify-args")), "nothing is posted")
}

@(test)
null_leaves_a_part_of_the_request_out :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}}, {"keyItem", "null"}, {"thinking", "null"}, {"effort", "null"})
	defer digest_destroy(f, s)
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
	expect_exit(f, digest_run(f, EVENING, "digest"), 0)
	object, _ := sent(f, s, 0)
	testing.expect_value(t, len(object), 4)
	testing.expect(t, "thinking" not_in object && "output_config" not_in object)
	if len(s.requests) > 0 {
		expect_no(f, s.requests[0].head, "x-api-key")
	}
	// The bot's token still comes from there.
	testing.expect_value(t, read_file(f, join(f, "rbw-log")), "unlocked\n")
	write_file(f, join(f, "rbw-locked"), "")
	writes(f, "2026-12-20", "shed", "- 09:00 Bed dug.")
	expect_exit(f, digest_run(f, "2026-12-20 21:00", "digest"), 0)
	expect_state(f, EVENING, "2026-12-20 21:00\n")
	// A dry run posts nothing, so it needs nothing from there.
	r := digest_run(f, "2026-12-20 21:00", "digest", "--dry-run")
	expect_exit(f, r, 0)
	expect_has(f, r.out, TEXT)
}

@(test)
a_wrong_configuration_fails_the_step_and_names_the_key :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
	needed := []string{"url", "model", "keyItem", "thinking", "effort", "topic", "notify", "rbw"}
	cases := make([dynamic]Setting, f.a)
	for key in needed {
		append(&cases, Setting{key, ""}, Setting{key, "7"}, Setting{key, `""`}, Setting{key, `"a\nb"`})
	}
	for key in ([]string{"url", "model", "topic", "notify", "rbw", "curl", "timeoutSecs", "retryMs", "rbwTimeoutMs"}) {
		append(&cases, Setting{key, "null"})
	}
	for key in ([]string{"timeoutSecs", "retryMs", "rbwTimeoutMs"}) {
		append(&cases, Setting{key, `"5"`}, Setting{key, "-1"}, Setting{key, "1.5"}, Setting{key, "600001"})
	}
	append(
		&cases,
		Setting{"timeoutSecs", "0"},
		Setting{"rbwTimeoutMs", "0"},
		Setting{"url", `"ftp://example.org/"`},
		Setting{"url", `"https://"`},
		Setting{"url", `"https://example.org/a b"`},
		Setting{"url", `"https://example.org/\"x"`},
		Setting{"url", `"https://example.org/\\x"`},
		Setting{"room", `"x"`},
	)
	for c in cases {
		digest_config(f, s.port, c)
		for step in ([]string{"digest", "digest-waiting"}) {
			r := digest_run(f, EVENING, step, "--dry-run")
			testing.expectf(t, r.code == 1, "%s = %s: %s exits %d", c.key, c.value, step, r.code)
			testing.expectf(t, strings.contains(r.err, c.key), "%s = %s: %q does not name the key", c.key, c.value, r.err)
		}
	}
	for text in ([]string{"", "[]", "{"}) {
		write_file(f, join(f, "digest.json"), text)
		expect_exit(f, digest_run(f, EVENING, "digest", "--dry-run"), 1)
	}
	expect_no_err(f, os.remove(join(f, "digest.json")), "remove the configuration")
	r := digest_run(f, EVENING, "digest", "--dry-run")
	expect_exit(f, r, 1)
	expect_has(f, r.err, "digest.json")
	r = run(f, wiki.STEPS, "run", "digest")
	expect_exit(f, r, 1)
	expect_has(f, r.err, "--digest")
	testing.expect_value(t, len(s.requests), 0)
	expect_state(f, "", "")
	// A link to the file is fine.
	digest_config(f, s.port)
	link := join(f, "link.json")
	expect_no_err(f, os.symlink(join(f, "digest.json"), link), "link the configuration")
	e := env(f)
	e.time = "21:00"
	expect_exit(f, run_env(f, e, wiki.STEPS, "--digest", link, "run", "digest"), 0)
}

// Two refusals are the model's last word: asking again every hour would cost
// as often as the homeserver is down.
@(test)
a_refused_text_is_not_asked_for_again_while_it_waits :: proc(t: ^testing.T) {
	SENTENCE :: "The notes vault had 1 change since 2026-12-18 21:00, but the text about it could not be written."
	for locked in ([]bool{false, true}) {
		f, s := digest_fixture(t, {{status = 200, body = LINK_ANSWER}})
		defer digest_destroy(f, s)
		writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
		write_file(f, join(f, "notify-exit"), "75")
		r: Result
		if locked { 	// so that the hourly run is the one that asks
			write_file(f, join(f, "rbw-locked"), "")
			expect_exit(f, digest_run(f, EVENING, "digest"), 0)
			expect_no_err(f, os.remove(join(f, "rbw-locked")), "unlock")
			r = digest_run(f, "2026-12-19 21:15", "digest-waiting")
		} else {
			r = digest_run(f, EVENING, "digest")
		}
		// It fails once, with the reason, and keeps the sentence.
		expect_exit(f, r, 1)
		expect_has(f, r.err, "the answer was refused: it holds a link")
		expect_has(f, r.out, "waits")
		expect_state(f, "2026-12-18 21:00", EVENING + "\n\n" + SENTENCE + "\n")
		expect_marks(f, "digest-waiting", mark(f, "shed", "2026-12-19 09:00", "- 09:00 Bed dug."))
		noted := log_note(f)
		expect_has(f, noted, "failed: the answer was refused: it holds a link. Source: ravnix-wiki (digest")

		for moment in ([]string{"2026-12-19 22:15", "2026-12-19 23:15"}) {
			r = digest_run(f, moment, "digest-waiting")
			expect_exit(f, r, 0)
			expect_has(f, r.out, "waits")
		}
		expect_no_err(f, os.remove(join(f, "notify-exit")), "let notify work")
		r = digest_run(f, "2026-12-20 00:15", "digest-waiting")
		expect_exit(f, r, 0)
		testing.expect(t, strings.has_suffix(read_file(f, join(f, "notify-posts")), post(f, "2026-12-19", SENTENCE)), "the sentence goes out")
		expect_state(f, EVENING, "")
		testing.expect_value(t, len(s.requests), 2)
		testing.expect_value(t, log_note(f), noted)
	}
}

@(test)
one_refusal_and_one_error_are_asked_for_again :: proc(t: ^testing.T) {
	for script in ([][]Reply {
			{{status = 200, body = LINK_ANSWER}, {status = 500}, {status = 200, body = PLAIN_ANSWER}},
			{{status = 500}, {status = 200, body = LINK_ANSWER}, {status = 200, body = PLAIN_ANSWER}},
		}) {
		f, s := digest_fixture(t, script)
		defer digest_destroy(f, s)
		writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
		write_file(f, join(f, "notify-exit"), "75")
		expect_exit(f, digest_run(f, EVENING, "digest"), 0)
		expect_state(f, "2026-12-18 21:00", EVENING + "\n")
		expect_exit(f, digest_run(f, "2026-12-19 22:15", "digest-waiting"), 0)
		expect_state(f, "2026-12-18 21:00", EVENING + "\n\n" + TEXT + "\n")
		testing.expect_value(t, len(s.requests), 3)
	}
}
