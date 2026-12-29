// The steps digest and digest-waiting: what they cover, what they ask the
// model, where the message goes, and what they remember.
package ravnix_wiki_tests

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:sys/posix"
import "core:testing"
import "core:unicode/utf8"

@(test)
a_digest_asks_the_model_once_and_posts_its_text :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	set_state(f, "digest-from", "2026-12-18 21:00\n")
	writes(f, "2026-12-19", "shed", "- 10:00 Second bed dug.", "- 09:00 First bed dug.", "  It took an hour.")
	writes(f, "2026-12-18", "shed", "- 22:00 Beds planned.")
	writes(f, "2026-12-19", "attic", "- 12:00 Roof looked at.")

	r := digest_run(f, EVENING, "digest")
	expect_exit(f, r, 0)
	testing.expect_value(t, r.err, "")
	testing.expect_value(t, r.out, "digest of 2026-12-19 posted, 12 words\n")
	expect_posts(f, post(f, "2026-12-19", TEXT))
	testing.expect_value(t, read_file(f, join(f, "notify-args")), "--topic|services|-\n")
	expect_state(f, EVENING, "")
	testing.expect_value(t, mode_bits(f, state_path(f, "digest-from")), 0o600)
	testing.expect(t, log_note(f) == "", "a digest writes no line into the log note")
	testing.expect_value(t, len(commit_calls(f)), 0)
	testing.expect_value(t, read_file(f, join(f, "rbw-log")), "unlocked\nget -- made-up item\n")

	if !testing.expect_value(t, len(s.requests), 1) {
		return
	}
	q := s.requests[0]
	testing.expect_value(t, q.line, "POST /v1/messages HTTP/1.1")
	expect_has(f, q.head, "x-api-key: " + KEY + "\n")
	expect_has(f, q.head, "anthropic-version: 2026-10-21\n")
	expect_has(f, q.head, "content-type: application/json\n")
	object, message := sent(f, s, 0)
	testing.expect_value(t, len(object), 6)
	testing.expect_value(t, text_value(object, "model"), "made-up-model")
	testing.expect_value(t, object["max_tokens"].(json.Integer) or_else 0, 4000)
	testing.expect_value(t, text_value(object, "system"), strings.trim_space(#load("../digest-prompt.md", string)))
	testing.expect_value(t, text_value(object["thinking"].(json.Object) or_else nil, "type"), "between_tools")
	testing.expect_value(t, text_value(object["output_config"].(json.Object) or_else nil, "effort"), "low")
	testing.expect_value(
		t,
		message,
		"The log from 2026-12-18 21:00 to 2026-12-19 21:00:\n" +
		"\n<log>\n" +
		"Log 2026-12-19 – attic\n- 12:00 Roof looked at.\n" +
		"Log 2026-12-18 – shed\n- 22:00 Beds planned.\n" +
		"Log 2026-12-19 – shed\n- 09:00 First bed dug.\n  It took an hour.\n- 10:00 Second bed dug.\n" +
		"</log>",
	)

	// What came before is not told again, and nothing new is no message.
	r = digest_run(f, "2026-12-20 21:00", "digest")
	expect_exit(f, r, 0)
	testing.expect_value(t, r.out, "nothing to write\n")
	testing.expect_value(t, len(s.requests), 1)
	expect_posts(f, post(f, "2026-12-19", TEXT))
	expect_state(f, "2026-12-20 21:00", "")
}

mode_bits :: proc(f: ^Fixture, path: string) -> u32 {
	st: linux.Stat
	testing.expect_value(f.t, linux.lstat(strings.clone_to_cstring(path, f.a), &st), linux.Errno.NONE)
	return transmute(u32)st.mode & 0o777
}

@(test)
a_digest_covers_the_lines_from_its_start_on_and_before_its_end :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	told := []string {
		"2026-12-18 21:00\n",
		mark(f, "shed", "2026-12-17 23:00", "- 23:00 an older day"),
		mark(f, "shed", "2026-12-18 20:59", "- 20:59 too early\n  below too early"),
	}
	set_state(f, "digest-from", strings.concatenate(told, f.a))
	raw(
		f,
		writer_path(f, "2026-12-18", "shed"),
		"---\ntimes:\n- 22:00 in the frontmatter\n---\n- 20:59 too early\n  below too early\n- 21:00 at the start\n- 23:59 late\n",
	)
	raw(
		f,
		writer_path(f, "2026-12-19", "shed"),
		"# A heading\n- 00:00 midnight\n\tbelow it\n\n  after an empty line\nOther text.\n  below other text\n" +
		"- 9:00 no clock\n- 24:00 no hour\n- 12:60 no minute\n- 12:00\n- 12:00no blank\n* 12:00 star\n - 12:00 inside\n" +
		"- 13:00 ours. Source: ravnix-wiki (index).\n  below ours\n- 14:00 ours below\n  Source: ravnix-wiki.\n" +
		"- 20:59 last\n- 21:00 at the end\n- 21:01 after",
	)
	writes(f, "2026-12-17", "shed", "- 23:00 an older day")
	writes(f, "2026-12-20", "shed", "- 01:00 a later day")
	writes(f, "2026-12-19", "shed (conflicted copy 2026-12-19 101010)", "- 10:00 in a conflicted copy")
	raw(f, "Log/Log 2026-12-19.md", "- 10:00 without a writer\n")
	raw(f, "Log/Log 2026-12-19 – .md", "- 10:00 with an empty writer\n")
	raw(f, "Log/Diary 2026-12-19 – shed.md", "- 10:00 another name\n")
	raw(f, "Log/Log 2026-12-19 – shed.txt", "- 10:00 another type\n")
	raw(f, "Log/old/Log 2026-12-19 – shed.md", "- 10:00 a folder below\n")
	write_file(f, join(f, "elsewhere.md"), "- 10:00 behind a link\n")
	expect_no_err(f, os.symlink(join(f, "elsewhere.md"), in_vault(f, writer_path(f, "2026-12-19", "link"))), "link a note")
	make_dir(f, in_vault(f, writer_path(f, "2026-12-19", "folder")))

	expect_exit(f, digest_run(f, EVENING, "digest"), 0)
	_, message := sent(f, s, 0)
	testing.expect_value(
		t,
		log_part(f, message),
		"Log 2026-12-18 – shed\n- 21:00 at the start\n- 23:59 late\n" +
		"Log 2026-12-19 – shed\n- 00:00 midnight\n below it\n- 20:59 last\n",
	)
}

@(test)
the_start_is_a_day_before_the_end_without_a_usable_digest_from :: proc(t: ^testing.T) {
	Case :: struct {
		from, start: string,
		warned:      bool, // and so it is as the first digest
	}
	for c in ([]Case {
			{"", "2026-12-18 21:00", false},
			{"2026-12-19 08:00\n", "2026-12-19 08:00", false},
			{"2026-12-12 21:00\n", "2026-12-12 21:00", false},
			{"2026-12-12 20:59\n", "2026-12-12 21:00", false}, // never more than seven days
			{"2024-01-01 00:00\n", "2026-12-12 21:00", false},
			{"2026-12-19 21:01\n", "2026-12-18 21:00", true}, // in the future
			{"2026-02-30 10:00\n", "2026-12-18 21:00", true},
			{"yesterday\n", "2026-12-18 21:00", true},
			{"\n", "2026-12-18 21:00", true},
			{"2026-12-19 08:00\nmore\n", "2026-12-18 21:00", true},
			{"2026-12-19 08:00\n0123456789abcdef\n", "2026-12-19 08:00", false},
			{"2026-12-19 08:00\n0123456789ABCDEF\n", "2026-12-18 21:00", true},
			{"2026-12-19 08:00\n0123456789abcde\n", "2026-12-18 21:00", true},
			{"2026-12-19 08:00\n0123456789abcdefa\n", "2026-12-18 21:00", true},
			{"2026-12-19 08:00\n\n0123456789abcdef\n", "2026-12-18 21:00", true},
		}) {
		f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
		defer digest_destroy(f, s)
		if c.from != "" {
			set_state(f, "digest-from", c.from)
		}
		writes(f, "2026-12-12", "shed", "- 20:59 out", "- 21:00 week")
		writes(f, "2026-12-18", "shed", "- 20:59 before", "- 21:00 day")
		writes(f, "2026-12-19", "shed", "- 08:00 today")
		r := digest_run(f, EVENING, "digest")
		expect_exit(f, r, 0)
		_, message := sent(f, s, 0)
		expect_has(f, message, strings.concatenate({"The log from ", c.start, " to ", EVENING, ":\n"}, f.a))
		// What no digest told is told, also from before the start; but the
		// first digest takes the lines before its own for told.
		first := c.warned || c.from == ""
		testing.expectf(t, strings.contains(message, "- 21:00 week") == !first, "from %q: %s", c.from, message)
		testing.expectf(t, strings.contains(message, "- 20:59 before") == !first, "from %q: %s", c.from, message)
		late := strings.concatenate({"\nThe lines from before ", c.start, " came in late.\n"}, f.a)
		testing.expectf(t, strings.contains(message, late) == (!first && c.start > "2026-12-12 21:00"), "from %q: %s", c.from, message)
		expect_has(f, message, "- 21:00 day")
		expect_has(f, message, "- 08:00 today")
		expect_no(f, message, "- 20:59 out")
		testing.expectf(t, strings.contains(r.err, "digest-from") == c.warned, "from %q warns %q", c.from, r.err)
		expect_state(f, EVENING, "")
	}
}

@(test)
without_a_line_nothing_is_asked_or_posted :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	// No Log folder, then a log that holds only lines of this tool. A locked
	// key store does not matter either.
	write_file(f, join(f, "rbw-locked"), "")
	expect_exit(f, digest_run(f, "2026-12-18 21:00", "digest"), 0)
	expect_state(f, "2026-12-18 21:00", "")
	writes(f, "2026-12-19", "night", "- 03:30 [[Index]]: written. Source: ravnix-wiki (index, hubs).")
	set_state(f, "digest-waiting", "2026-12-18 21:00\n")
	expect_exit(f, digest_run(f, EVENING, "digest"), 0)
	expect_state(f, EVENING, "")
	testing.expect_value(t, len(s.requests), 0)
	testing.expect(t, !os.exists(join(f, "rbw-log")), "rbw is not asked")
	testing.expect(t, !os.exists(join(f, "notify-args")), "nothing is posted")
}

@(test)
a_log_that_cannot_be_read_fails_the_step :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	set_state(f, "digest-from", "2026-12-18 21:00\n")
	raw(f, "Log", "no folder\n")
	r := digest_run(f, EVENING, "digest")
	expect_exit(f, r, 1)
	expect_has(f, r.err, "step digest failed: ")
	expect_state(f, "2026-12-18 21:00", "")

	expect_no_err(f, os.remove(in_vault(f, "Log")), "remove the file")
	writes(f, "2026-12-19", "attic", "- 12:00 Roof looked at.")
	writes(f, "2026-12-19", "shed", "- 12:00 Bed dug.")
	posix.chmod(strings.clone_to_cstring(in_vault(f, writer_path(f, "2026-12-19", "shed")), f.a), {})
	if posix.geteuid() != 0 { 	// root reads it anyway
		r = digest_run(f, EVENING, "digest")
		expect_exit(f, r, 1)
		expect_has(f, r.err, "Log 2026-12-19 – shed.md: permission denied")
		expect_has(f, log_note(f), "step digest failed: ")
		expect_state(f, "2026-12-18 21:00", "")
		testing.expect_value(t, len(s.requests), 0)
	}
}

@(test)
the_oldest_lines_are_left_out_over_200000_bytes :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	long := strings.repeat("ä", 40_000, f.a)
	line :: proc(f: ^Fixture, clock, text: string) -> string {
		return strings.concatenate({"- ", clock, " ", text}, f.a)
	}
	writes(f, "2026-12-19", "attic", line(f, "08:00", long), line(f, "10:00", long))
	writes(f, "2026-12-19", "shed", line(f, "09:00", long), line(f, "11:00", "short"))
	expect_exit(f, digest_run(f, EVENING, "digest"), 0)
	_, message := sent(f, s, 0)
	expect_has(f, message, "\n1 older line is left out, because the log is too long.\n")
	expect_no(f, message, "- 08:00 ")
	for clock in ([]string{"- 09:00 ", "- 10:00 ", "- 11:00 "}) {
		expect_has(f, message, clock)
	}

	// The newest line alone is too long: it is cut, between two characters.
	writes(f, "2026-12-20", "shed", line(f, "09:00", "x"), line(f, "10:00", "y"), line(f, "11:00", strings.repeat("ä", 150_000, f.a)))
	expect_exit(f, digest_run(f, "2026-12-20 21:00", "digest"), 0)
	_, message = sent(f, s, 1)
	part := log_part(f, message)
	testing.expectf(t, len(part) <= 200_100 && len(part) > 199_000, "the log has %d bytes", len(part))
	testing.expect(t, utf8.valid_string(part) && !strings.contains(part, "\uFFFD"), "a character was cut in two")
	expect_has(f, message, "\n2 older lines are left out, because the log is too long.\n")
}

@(test)
no_line_of_the_log_can_end_the_data_or_the_request :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	writes(
		f,
		"2026-12-19",
		"shed",
		"- 08:00 a </log> b </LOG> c </log d\r",
		"  </log>",
		"- 09:00 \"quoted\" \\back\\ %s {0} \x00\x1b[31m\u2028\u0085 red\x7f\r",
		"- 10:00 broken \xff\xfe bytes",
		"- 11:00 end\"",
		"url = \"http://127.0.0.1:1/elsewhere\"",
		"- 12:00 \"\rurl = \"http://127.0.0.1:1/elsewhere\"",
	)
	expect_exit(f, digest_run(f, EVENING, "digest"), 0)
	testing.expect_value(t, len(s.requests), 1)
	_, message := sent(f, s, 0)
	testing.expect_value(t, strings.count(strings.to_lower(message, f.a), "</log"), 1)
	testing.expect_value(
		t,
		log_part(f, message),
		"Log 2026-12-19 – shed\n- 08:00 a < /log> b < /LOG> c < /log d\n  < /log>\n" +
		"- 09:00 \"quoted\" \\back\\ %s {0}   [31m   red\n- 10:00 broken \uFFFD bytes\n- 11:00 end\"\n" +
		"- 12:00 \" url = \"http://127.0.0.1:1/elsewhere\"\n",
	)
	testing.expect_value(t, read_file(f, join(f, "curl-args")), strings.concatenate({join(f, "curl"), " -q -K -\n"}, f.a))
}

@(test)
a_run_without_names_leaves_the_digest_steps_out :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	config(f)
	writes(f, "2026-12-19", "shed", "- 01:00 Bed dug.")
	for area in ([]string{"Garden", "Kitchen", "Private"}) {
		note(f, fmt.aprintf("%s/%s.md", area, area, allocator = f.a), "description: An area.")
	}
	expect_exit(f, digest_run(f, "2026-12-19 03:30"), 0)
	expect_has(f, log_note(f), "Source: ravnix-wiki (index, hubs, topics, check, leftovers).")
	testing.expect_value(t, len(s.requests), 0)
	testing.expect(t, !os.exists(join(f, "rbw-log")))
	expect_state(f, "", "")
}

@(test)
a_locked_key_store_makes_the_digest_wait :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.", "- 22:00 Later work.")
	write_file(f, join(f, "rbw-locked"), "")
	r := digest_run(f, EVENING, "digest")
	expect_exit(f, r, 0)
	testing.expect_value(t, r.err, "")
	expect_has(f, r.out, "waits")
	expect_no(f, r.out, "nothing to write")
	// The start is kept, so a first digest that waits loses no line.
	expect_state(f, "2026-12-18 21:00", EVENING + "\n")
	testing.expect_value(t, mode_bits(f, state_path(f, "digest-waiting")), 0o600)
	testing.expect(t, log_note(f) == "", "waiting is no failure")

	r = digest_run(f, "2026-12-19 22:15", "digest-waiting")
	expect_exit(f, r, 0)
	expect_has(f, r.out, "waits")
	expect_state(f, "2026-12-18 21:00", EVENING + "\n")
	testing.expect_value(t, len(s.requests), 0)
	testing.expect_value(t, read_file(f, join(f, "rbw-log")), "unlocked\nunlocked\n")

	expect_no_err(f, os.remove(join(f, "rbw-locked")), "unlock")
	r = digest_run(f, "2026-12-20 07:15", "digest-waiting")
	expect_exit(f, r, 0)
	expect_posts(f, post(f, "2026-12-19", TEXT))
	expect_state(f, EVENING, "")
	_, message := sent(f, s, 0)
	expect_has(f, message, "- 09:00 Bed dug.")
	expect_no(f, message, "- 22:00 Later work.")
}

@(test)
a_text_that_could_not_go_out_waits_and_is_not_asked_for_again :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
	write_file(f, join(f, "notify-exit"), "75")
	waiting := EVENING + "\n\n" + TEXT + "\n"
	r := digest_run(f, EVENING, "digest")
	expect_exit(f, r, 0)
	expect_has(f, r.out, "waits")
	expect_state(f, "2026-12-18 21:00", waiting)
	r = digest_run(f, "2026-12-19 22:15", "digest-waiting")
	expect_exit(f, r, 0)
	expect_has(f, r.out, "waits")
	expect_state(f, "2026-12-18 21:00", waiting)
	expect_no_err(f, os.remove(join(f, "notify-exit")), "let notify work")
	expect_exit(f, digest_run(f, "2026-12-19 23:15", "digest-waiting"), 0)
	expect_state(f, EVENING, "")
	one := post(f, "2026-12-19", TEXT)
	expect_posts(f, one, one, one)
	testing.expect_value(t, len(s.requests), 1)
}

@(test)
a_sentence_that_could_not_go_out_is_not_kept :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 500}, {status = 500}, {status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
	write_file(f, join(f, "notify-exit"), "75")
	r := digest_run(f, EVENING, "digest")
	expect_exit(f, r, 0)
	expect_has(f, r.out, "waits")
	expect_has(f, r.out, "HTTP 500")
	expect_state(f, "2026-12-18 21:00", EVENING + "\n")
	expect_no_err(f, os.remove(join(f, "notify-exit")), "let notify work")
	expect_exit(f, digest_run(f, "2026-12-19 22:15", "digest-waiting"), 0)
	testing.expect(t, strings.has_suffix(read_file(f, join(f, "notify-posts")), post(f, "2026-12-19", TEXT)), "the text goes out")
	expect_state(f, EVENING, "")
}

@(test)
a_notify_that_fails_leaves_the_lines_to_the_next_digest :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	writes(f, "2026-12-18", "shed", "- 21:30 Beds planned.")
	writes(f, "2026-12-19", "shed", "- 22:00 Bed dug.")
	write_file(f, join(f, "notify-exit"), "78")
	set_state(f, "digest-waiting", "2026-12-18 21:00\n")
	r := digest_run(f, EVENING, "digest")
	expect_exit(f, r, 1)
	expect_has(f, r.err, "step digest failed: ")
	expect_has(f, r.err, "status 78: ravnix-notify: not this time")
	expect_has(f, log_note(f), "Source: ravnix-wiki (digest).")
	expect_state(f, "2026-12-18 21:00", "")
	expect_no_err(f, os.remove(join(f, "notify-exit")), "let notify work")
	expect_exit(f, digest_run(f, "2026-12-20 21:00", "digest"), 0)
	_, message := sent(f, s, 1)
	expect_has(f, message, "- 21:30 Beds planned.")
	expect_has(f, message, "- 22:00 Bed dug.")
	// The line about the failure is this tool's own, but a failed step is news.
	expect_has(f, message, "step digest failed")

	digest_config(f, s.port, {"notify", quoted(f, join(f, "no-such-program"))})
	writes(f, "2026-12-21", "shed", "- 09:00 Bed dug.")
	r = digest_run(f, "2026-12-21 21:00", "digest")
	expect_exit(f, r, 1)
	expect_has(f, r.err, "no-such-program")
	expect_state(f, "2026-12-20 21:00", "")
}

@(test)
a_digest_replaces_one_that_waits_and_covers_both :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
	writes(f, "2026-12-20", "shed", "- 09:00 Bed planted.")
	write_file(f, join(f, "rbw-locked"), "")
	expect_exit(f, digest_run(f, EVENING, "digest"), 0)
	expect_exit(f, digest_run(f, "2026-12-20 21:00", "digest"), 0)
	expect_state(f, "2026-12-18 21:00", "2026-12-20 21:00\n")
	expect_no_err(f, os.remove(join(f, "rbw-locked")), "unlock")
	expect_exit(f, digest_run(f, "2026-12-20 21:15", "digest-waiting"), 0)
	expect_posts(f, post(f, "2026-12-20", TEXT))
	_, message := sent(f, s, 0)
	expect_has(f, message, "- 09:00 Bed dug.")
	expect_has(f, message, "- 09:00 Bed planted.")
}

@(test)
digest_waiting_posts_nothing_when_nothing_waits :: proc(t: ^testing.T) {
	Case :: struct {
		from, waiting: string,
		warned:        bool,
	}
	for c in ([]Case {
			{"2026-12-18 21:00\n", "", false},
			// The run died between the post and the removal of the file.
			{EVENING + "\n", EVENING + "\n\nOld text.\n", false},
			{EVENING + "\n", EVENING + "\n", false},
			{"2026-12-18 21:00\n", "soon\n", true},
			{"2026-12-18 21:00\n", EVENING + "\nno empty line\n", true},
			{"2026-12-18 21:00\n", EVENING + "\n\n\n", true},
			{"2026-12-18 21:00\n", "2026-12-19 22:16\n", true}, // in the future
		}) {
		f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
		defer digest_destroy(f, s)
		writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
		set_state(f, "digest-from", c.from)
		if c.waiting != "" {
			set_state(f, "digest-waiting", c.waiting)
		}
		r := digest_run(f, "2026-12-19 22:15", "digest-waiting")
		expect_exit(f, r, 0)
		testing.expectf(t, strings.contains(r.err, "digest-waiting") == c.warned, "%q warns %q", c.waiting, r.err)
		testing.expect_value(t, len(s.requests), 0)
		testing.expect(t, !os.exists(join(f, "notify-args")), "nothing is posted")
		testing.expect(t, !os.exists(join(f, "rbw-log")), "rbw is not asked")
		expect_state(f, strings.trim_space(c.from), "")
	}
}

@(test)
a_state_file_that_is_a_link_is_replaced_and_not_followed :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
	write_file(f, join(f, "precious"), "2026-12-19 10:00\n")
	make_dir(f, f.state)
	expect_no_err(f, os.symlink(join(f, "precious"), state_path(f, "digest-from")), "link the state file")
	r := digest_run(f, EVENING, "digest")
	expect_exit(f, r, 0)
	expect_has(f, r.err, "symbolic link")
	testing.expect_value(t, read_file(f, join(f, "precious")), "2026-12-19 10:00\n")
	expect_state(f, EVENING, "")
}

@(test)
a_dry_digest_shows_the_message_and_changes_nothing :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}, {status = 200, body = LINK_ANSWER}})
	defer digest_destroy(f, s)
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
	set_state(f, "digest-waiting", "2026-12-18 21:00\n\nOld text.\n")
	expect_exit(f, digest_run(f, EVENING, "digest-waiting", "--dry-run"), 0) // makes the lock
	vault, state := snapshot_tree(f, f.vault), snapshot_tree(f, f.state)

	r := digest_run(f, EVENING, "--dry-run", "digest")
	expect_exit(f, r, 0)
	testing.expect_value(t, r.out, "**Notes, 2026-12-19**\n\n" + TEXT + "\n(12 words)\n")
	r = digest_run(f, EVENING, "--dry-run", "digest-waiting")
	expect_exit(f, r, 0)
	testing.expect_value(t, r.out, "**Notes, 2026-12-18**\n\nOld text.\n(2 words)\n")
	// The checks run, and the step fails as it would in the evening.
	r = digest_run(f, EVENING, "--dry-run", "digest")
	expect_exit(f, r, 1)
	expect_has(f, r.err, "link")
	expect_has(f, r.out, "The notes vault had 1 change since 2026-12-18 21:00, but the text about it could not be written.")
	write_file(f, join(f, "rbw-locked"), "")
	r = digest_run(f, EVENING, "--dry-run", "digest")
	expect_exit(f, r, 0)
	expect_has(f, r.out, "would wait")
	r = digest_run(f, "2026-12-19 08:00", "--dry-run", "digest")
	expect_exit(f, r, 0)
	expect_has(f, r.out, "no line")

	expect_snapshots_equal(t, vault, snapshot_tree(f, f.vault))
	expect_snapshots_equal(t, state, snapshot_tree(f, f.state))
	testing.expect(t, !os.exists(join(f, "notify-args")), "nothing is posted")
	testing.expect_value(t, len(commit_calls(f)), 0)

	// With a step of the night beside it, the run adds its line as always.
	config(f)
	for area in ([]string{"Garden", "Kitchen", "Private"}) {
		note(f, fmt.aprintf("%s/%s.md", area, area, allocator = f.a), "description: An area.")
	}
	expect_no_err(f, os.remove(join(f, "rbw-locked")), "unlock")
	digest_run(f, EVENING, "--dry-run", "index", "digest")
	expect_has(f, log_note(f), "dry run, would write `Index.md`.")
	expect_has(f, log_note(f), "Source: ravnix-wiki (index, digest).")
}

@(test)
a_line_that_comes_late_is_told_once :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	set_state(f, "digest-from", "2026-12-18 21:00\n")
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.", "- 10:00 Ours. Source: ravnix-wiki (index).")
	expect_exit(f, digest_run(f, EVENING, "digest"), 0)
	dug := mark(f, "shed", "2026-12-19 09:00", "- 09:00 Bed dug.")
	testing.expect_value(t, dug, "8b93d9530fb92e44\n")
	expect_marks(f, "digest-from", dug)
	_, message := sent(f, s, 0)
	expect_no(f, message, "late")

	// Two notes of the laptop arrive a day later, and one line is written
	// after its time. The same words of another writer are another line.
	writes(f, "2026-12-19", "shed", "- 08:00 Bed planned.", "- 09:00 Bed dug.", "- 10:00 Ours. Source: ravnix-wiki (index).")
	writes(f, "2026-12-19", "laptop", "- 09:00 Bed dug.")
	writes(f, "2026-12-14", "laptop", "- 12:00 Seeds bought.")
	writes(f, "2026-12-13", "laptop", "- 20:59 Too old.")
	writes(f, "2026-12-20", "shed", "- 07:00 Bed planted.")
	expect_exit(f, digest_run(f, "2026-12-20 21:00", "digest"), 0)
	_, message = sent(f, s, 1)
	testing.expect_value(
		t,
		message,
		"The log from 2026-12-19 21:00 to 2026-12-20 21:00:\n" +
		"The lines from before 2026-12-19 21:00 came in late.\n" +
		"\n<log>\n" +
		"Log 2026-12-14 – laptop\n- 12:00 Seeds bought.\n" +
		"Log 2026-12-19 – laptop\n- 09:00 Bed dug.\n" +
		"Log 2026-12-19 – shed\n- 08:00 Bed planned.\n" +
		"Log 2026-12-20 – shed\n- 07:00 Bed planted.\n" +
		"</log>",
	)
	seeds := mark(f, "laptop", "2026-12-14 12:00", "- 12:00 Seeds bought.")
	laptop := mark(f, "laptop", "2026-12-19 09:00", "- 09:00 Bed dug.")
	planned := mark(f, "shed", "2026-12-19 08:00", "- 08:00 Bed planned.")
	planted := mark(f, "shed", "2026-12-20 07:00", "- 07:00 Bed planted.")
	expect_marks(f, "digest-from", dug, seeds, laptop, planned, planted)

	// Nothing is told twice, and a quiet day drops what is older than the
	// window.
	expect_exit(f, digest_run(f, "2026-12-21 21:00", "digest"), 0)
	testing.expect_value(t, len(s.requests), 2)
	expect_marks(f, "digest-from", dug, laptop, planned, planted)
	expect_exit(f, digest_run(f, "2026-12-27 06:00", "digest"), 0)
	testing.expect_value(t, len(s.requests), 2)
	expect_marks(f, "digest-from", planted)

	// An edited line is another line.
	writes(f, "2026-12-20", "shed", "- 07:00 Bed planted and watered.")
	expect_exit(f, digest_run(f, "2026-12-27 06:30", "digest"), 0)
	_, message = sent(f, s, 2)
	testing.expect_value(t, log_part(f, message), "Log 2026-12-20 – shed\n- 07:00 Bed planted and watered.\n")
}

@(test)
the_first_digest_counts_the_lines_before_it_as_told :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	writes(f, "2026-12-16", "shed", "- 09:00 Seeds bought.")
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
	write_file(f, join(f, "rbw-locked"), "")
	expect_exit(f, digest_run(f, EVENING, "digest"), 0)
	bought := mark(f, "shed", "2026-12-16 09:00", "- 09:00 Seeds bought.")
	expect_state(f, "2026-12-18 21:00", EVENING + "\n")
	expect_marks(f, "digest-from", bought)
	expect_marks(f, "digest-waiting")

	// A late line of those days is found, by the one that waits already.
	writes(f, "2026-12-16", "laptop", "- 10:00 Seeds sorted.")
	expect_no_err(f, os.remove(join(f, "rbw-locked")), "unlock")
	expect_exit(f, digest_run(f, "2026-12-19 22:15", "digest-waiting"), 0)
	_, message := sent(f, s, 0)
	expect_has(f, message, "The lines from before 2026-12-18 21:00 came in late.")
	expect_has(f, message, "- 10:00 Seeds sorted.")
	expect_has(f, message, "- 09:00 Bed dug.")
	expect_no(f, message, "bought")
	expect_marks(
		f,
		"digest-from",
		bought,
		mark(f, "laptop", "2026-12-16 10:00", "- 10:00 Seeds sorted."),
		mark(f, "shed", "2026-12-19 09:00", "- 09:00 Bed dug."),
	)

	// A first digest on a quiet day keeps them too.
	expect_no_err(f, os.remove(state_path(f, "digest-from")), "forget the last digest")
	expect_exit(f, digest_run(f, "2026-12-21 21:00", "digest"), 0)
	testing.expect_value(t, len(s.requests), 1)
	testing.expect_value(t, strings.count(read_file(f, state_path(f, "digest-from")), "\n"), 4)
}

@(test)
a_line_that_comes_while_a_text_waits_is_not_taken_for_told :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	old := mark(f, "shed", "2026-12-12 20:00", "- 20:00 Out of the window by now.")
	seeds := mark(f, "shed", "2026-12-17 09:00", "- 09:00 Seeds bought.")
	set_state(f, "digest-from", strings.concatenate({"2026-12-18 21:00\n", old, seeds}, f.a))
	writes(f, "2026-12-12", "shed", "- 20:00 Out of the window by now.")
	writes(f, "2026-12-17", "shed", "- 09:00 Seeds bought.")
	writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
	write_file(f, join(f, "notify-exit"), "75")
	expect_exit(f, digest_run(f, EVENING, "digest"), 0)
	dug := mark(f, "shed", "2026-12-19 09:00", "- 09:00 Bed dug.")
	testing.expect_value(
		t,
		read_file(f, state_path(f, "digest-waiting")),
		strings.concatenate({EVENING + "\n", dug, "\n" + TEXT + "\n"}, f.a),
	)
	testing.expect_value(t, mode_bits(f, state_path(f, "digest-waiting")), 0o600)

	writes(f, "2026-12-19", "laptop", "- 12:00 Roof looked at.")
	expect_exit(f, digest_run(f, "2026-12-19 22:15", "digest-waiting"), 0)
	expect_no_err(f, os.remove(join(f, "notify-exit")), "let notify work")
	expect_exit(f, digest_run(f, "2026-12-19 23:15", "digest-waiting"), 0)
	expect_state(f, EVENING, "")
	expect_marks(f, "digest-from", seeds, dug)
	testing.expect_value(t, len(s.requests), 1)

	expect_exit(f, digest_run(f, "2026-12-20 21:00", "digest"), 0)
	_, message := sent(f, s, 1)
	testing.expect_value(t, log_part(f, message), "Log 2026-12-19 – laptop\n- 12:00 Roof looked at.\n")
}

@(test)
a_text_that_waits_needs_no_log_to_go_out :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	raw(f, "Log", "no folder\n")
	seeds := mark(f, "shed", "2026-12-17 09:00", "- 09:00 Seeds bought.")
	dug := mark(f, "shed", "2026-12-19 09:00", "- 09:00 Bed dug.")
	set_state(f, "digest-from", strings.concatenate({"2026-12-18 21:00\n", seeds}, f.a))
	set_state(f, "digest-waiting", strings.concatenate({EVENING + "\n", dug, "\n" + TEXT + "\n"}, f.a))
	expect_exit(f, digest_run(f, "2026-12-19 22:15", "digest-waiting"), 0)
	expect_posts(f, post(f, "2026-12-19", TEXT))
	expect_state(f, EVENING, "")
	expect_marks(f, "digest-from", seeds, dug)
}

// A waiting digest that fails must not fail again every hour: it waits no
// more, and the next evening tells its lines.
@(test)
a_waiting_digest_that_fails_waits_no_more :: proc(t: ^testing.T) {
	Cause :: enum {
		Broken_Configuration,
		No_Configuration,
		Rbw_Hangs,
		Rbw_Does_Not_Start,
		Unreadable_Log_Note,
		Notify_Fails,
		Notify_Does_Not_Start,
		Notify_Fails_With_A_Text,
	}
	for cause in Cause {
		if cause == .Unreadable_Log_Note && posix.geteuid() == 0 { 	// root reads it anyway
			continue
		}
		f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}}, {"rbwTimeoutMs", "200"})
		defer digest_destroy(f, s)
		writes(f, "2026-12-19", "shed", "- 09:00 Bed dug.")
		seeds := mark(f, "shed", "2026-12-17 09:00", "- 09:00 Seeds bought.")
		from := strings.concatenate({"2026-12-18 21:00\n", seeds}, f.a)
		set_state(f, "digest-from", from)
		set_state(f, "digest-waiting", EVENING + "\n")
		shed := strings.clone_to_cstring(in_vault(f, writer_path(f, "2026-12-19", "shed")), f.a)
		says: string
		switch cause {
		case .Broken_Configuration:
			digest_config(f, s.port, {"room", `"x"`})
			says = "room"
		case .No_Configuration:
			expect_no_err(f, os.remove(join(f, "digest.json")), "remove the configuration")
			says = "digest.json"
		case .Rbw_Hangs:
			write_file(f, join(f, "rbw-slow"), "")
			says = "200 ms"
		case .Rbw_Does_Not_Start:
			digest_config(f, s.port, {"rbw", quoted(f, join(f, "no-such-program"))})
			says = "no-such-program"
		case .Unreadable_Log_Note:
			posix.chmod(shed, {})
			says = "permission denied"
		case .Notify_Fails:
			write_file(f, join(f, "notify-exit"), "78")
			says = "status 78"
		case .Notify_Does_Not_Start:
			digest_config(f, s.port, {"notify", quoted(f, join(f, "no-such-program"))})
			says = "no-such-program"
		case .Notify_Fails_With_A_Text:
			set_state(f, "digest-waiting", EVENING + "\n\nOld text.\n")
			write_file(f, join(f, "notify-exit"), "78")
			says = "status 78"
		}
		r := digest_run(f, "2026-12-19 22:15", "digest-waiting")
		testing.expectf(t, r.code == 1, "%v: the run exits %d", cause, r.code)
		testing.expectf(t, strings.contains(r.err, says), "%v: %q has no %q", cause, r.err, says)
		testing.expectf(t, !os.exists(state_path(f, "digest-waiting")), "%v: the digest still waits", cause)
		testing.expect_value(t, read_file(f, state_path(f, "digest-from")), from)

		digest_config(f, s.port)
		posix.chmod(shed, {.IRUSR, .IWUSR})
		os.remove(join(f, "rbw-slow"))
		os.remove(join(f, "notify-exit"))
		expect_exit(f, digest_run(f, "2026-12-19 23:15", "digest-waiting"), 0)
		asked := len(s.requests)
		expect_exit(f, digest_run(f, "2026-12-20 21:00", "digest"), 0)
		if testing.expectf(t, len(s.requests) == asked + 1, "%v: the evening asks for no text", cause) {
			_, message := sent(f, s, asked)
			expect_has(f, message, "- 09:00 Bed dug.")
		}
	}
}

@(test)
a_dry_run_leaves_a_waiting_digest_that_fails :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}}, {"room", `"x"`})
	defer digest_destroy(f, s)
	set_state(f, "digest-waiting", EVENING + "\n")
	expect_exit(f, digest_run(f, "2026-12-19 22:15", "digest-waiting", "--dry-run"), 1)
	expect_state(f, "", EVENING + "\n")
}

@(test)
the_digest_counts_what_the_wiki_wrote_only_when_it_is_trouble :: proc(t: ^testing.T) {
	f, s := digest_fixture(t, {{status = 200, body = PLAIN_ANSWER}})
	defer digest_destroy(f, s)
	set_state(f, "digest-from", "2026-12-18 21:00\n")
	writes(
		f,
		"2026-12-19",
		"night",
		"- 03:00 [[Index]], [[Garden]]: written. Source: ravnix-wiki (index, hubs).",
		"- 03:10 dry run, nothing to write. Source: ravnix-wiki.",
		"- 03:20 [[Tools]]: written. Warning: the topic Tools names `Scythe` in `also`, and the wiki has no such note. Source: ravnix-wiki (topics).",
		"- 03:30 step topics failed: the notes could not be compared. Source: ravnix-wiki (topics).",
		"- 03:40 `Index.md` skipped: a conflicted copy is beside it. Source: ravnix-wiki (index).",
		"- 03:50 Warning: the vault's check found 1 error, the first: ERROR  alone. Source: ravnix-wiki (check).",
		"- 04:00 A warning of a person: look at the shed. Source: nobody.",
	)
	expect_exit(f, digest_run(f, EVENING, "digest"), 0)
	_, message := sent(f, s, 0)
	testing.expect_value(
		t,
		log_part(f, message),
		"Log 2026-12-19 – night\n" +
		"- 03:20 [[Tools]]: written. Warning: the topic Tools names `Scythe` in `also`, and the wiki has no such note. Source: ravnix-wiki (topics).\n" +
		"- 03:30 step topics failed: the notes could not be compared. Source: ravnix-wiki (topics).\n" +
		"- 03:40 `Index.md` skipped: a conflicted copy is beside it. Source: ravnix-wiki (index).\n" +
		"- 03:50 Warning: the vault's check found 1 error, the first: ERROR  alone. Source: ravnix-wiki (check).\n" +
		"- 04:00 A warning of a person: look at the shed. Source: nobody.\n",
	)
}

@(test)
the_prompt_tells_trouble_of_the_wiki_in_one_plain_sentence :: proc(t: ^testing.T) {
	prompt := #load("../digest-prompt.md", string)
	testing.expectf(t, strings.contains(prompt, "Source: ravnix-wiki"), "the prompt does not name the lines of the wiki's scripts")
	testing.expectf(t, strings.contains(prompt, "one plain sentence"), "the prompt does not ask for one plain sentence")
}
