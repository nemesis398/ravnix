// The search, the refresh of the index before it, and the notes it finds.
package ask_tests

import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import ask ".."

WATER :: "---\ntype: note\ndescription: \"When the apples get water\"\n---\n# Water\n\nTen liters a week in the summer, none in the winter.\n"

@(test)
sources_lists_what_was_found :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	note(f, "Garden/Apples.md", WATER)
	note(f, "Garden/Pears – old.md", "The pears stand by the road and need no water at all.\n")
	put(f, "search-out", "Garden/Apples.md\nGarden/Pears – old.md\n")
	r := run(f, "--sources", "How much water", "do -n apples need?")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.out, "1  Garden/Apples.md\n2  Garden/Pears – old.md\n")
	testing.expect_value(t, r.err, "")
	log := got(f, "wiki-log")
	expect_has(t, log, "vault\n--search\nsearch.json\nrefresh\n--index-only\n--\n")
	expect_has(t, log, "vault\n--search\nsearch.json\nsearch\n-n\n5\n--\nHow much water do -n apples need?\n--\n")
}

@(test)
an_empty_result_is_told_without_the_model :: proc(t: ^testing.T) {
	s := server_start(t, {status = 200, pieces = {END}})
	defer server_stop(s)
	f := fixture(t, s.port)
	defer fixture_destroy(f)
	context.allocator = f.a
	r := run(f, "What is the answer?")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.out, "The vault holds nothing about this.\n")
	r = run(f, "Was ist die Antwort?")
	testing.expect_value(t, r.out, "Dazu steht nichts im Vault.\n")
	testing.expect_value(t, len(asked_of(s)), 0)
}

@(test)
a_note_that_is_gone_is_left_out :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	put(f, "outside.md", "This file is not in the vault and must not be read.\n")
	note(f, "Apples.md", WATER)
	testing.expect_value(t, os.make_directory(in_dir(f, "vault/Folder.md")), nil)
	put(f, "search-out", "Gone.md\n../outside.md\n/etc/passwd\nFolder.md\nApples.md\n")
	r := run(f, "--sources", "water")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.out, "1  Apples.md\n")
}

@(test)
a_search_that_fails_is_told :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	put(f, "search-fail", "ravnix-wiki: there is no \x1b[31msearch index yet\nand more\n")
	r := run(f, "water")
	testing.expect_value(t, r.code, 1)
	expect_has(t, r.err, "there is no [31msearch index yet")
	expect_lacks(t, r.err, "\x1b")
	testing.expect_value(t, r.out, "")
}

refreshes :: proc(f: ^Fixture) -> int {
	return strings.count(got(f, "wiki-log"), "\nrefresh\n")
}

@(test)
only_a_change_refreshes_the_index :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	note(f, "Garden/Apples.md", WATER)
	note(f, ".obsidian/app.md", "{}")
	run(f, "--sources", "water")
	testing.expect_value(t, refreshes(f), 1)
	run(f, "--sources", "water")
	testing.expect_value(t, refreshes(f), 1)

	time.sleep(20 * time.Millisecond)
	note(f, ".obsidian/app.md", "{ }")
	run(f, "--sources", "water")
	testing.expect_value(t, refreshes(f), 1)
	note(f, "Garden/Apples.md", WATER + "New.\n")
	run(f, "--sources", "water")
	testing.expect_value(t, refreshes(f), 2)

	time.sleep(20 * time.Millisecond)
	// A sync client gives a new note the time of its last change.
	note(f, "Garden/Pears.md", "Old.\n")
	testing.expect_value(t, os.change_times(in_dir(f, "vault/Garden/Pears.md"), time.unix(1000, 0), time.unix(1000, 0)), nil)
	run(f, "--sources", "water")
	testing.expect_value(t, refreshes(f), 3)
	time.sleep(20 * time.Millisecond)
	testing.expect_value(t, os.remove(in_dir(f, "vault/Garden/Pears.md")), nil)
	run(f, "--sources", "water")
	testing.expect_value(t, refreshes(f), 4)

	put(f, "state/ask/indexed", "no number")
	run(f, "--sources", "water")
	testing.expect_value(t, refreshes(f), 5)
	f.refresh = 0
	note(f, "Garden/Pears.md", "Again.\n")
	run(f, "--sources", "water")
	testing.expect_value(t, refreshes(f), 5)
}

@(test)
a_slow_refresh_does_not_hold_the_search_up :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	f.refresh = 300
	note(f, "Apples.md", WATER)
	put(f, "search-out", "Apples.md\n")
	put(f, "refresh-slow", "")
	start := time.tick_now()
	r := run(f, "--sources", "water")
	testing.expect(t, time.tick_since(start) < 1800 * time.Millisecond)
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.out, "1  Apples.md\n")
	testing.expect_value(t, strings.count(r.err, "\n"), 1)
	expect_has(t, r.err, "index")
	// It is still owed, and nothing of it goes on.
	run(f, "--sources", "water")
	testing.expect_value(t, refreshes(f), 2)
	time.sleep(2500 * time.Millisecond)
	testing.expect(t, !os.exists(in_dir(f, "refresh-late")), "the refresh's own child went on")
}

@(test)
a_refresh_that_fails_is_told_and_tried_again :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	note(f, "Apples.md", WATER)
	put(f, "search-out", "Apples.md\n")
	put(f, "refresh-fail", "ravnix-wiki: qmd is broken\n")
	r := run(f, "--sources", "water")
	testing.expect_value(t, r.code, 0)
	expect_has(t, r.err, "qmd is broken")
	testing.expect_value(t, r.out, "1  Apples.md\n")
	run(f, "--sources", "water")
	testing.expect_value(t, refreshes(f), 2)
}

@(test)
a_huge_note_is_no_problem :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	line := "Lorem ipsum dolor sit amet, consetetur sadipscing elitr, sed diam.\n"
	filler := strings.repeat(line, 2 * 1024 * 1024 / len(line))
	note(f, "Huge.md", strings.concatenate({filler, "\n## Pump\n\nThe pump needs new oil in every second spring.\n"}))
	put(f, "search-out", "Huge.md\n")
	c := config(f)
	start := time.tick_now()
	found, told, why := ask.gather(c, in_dir(f, "state/ask"), "When does the pump need oil?")
	took := time.tick_since(start)
	testing.expectf(t, took < 10 * time.Second, "it took %v", took)
	testing.expect_value(t, told, "")
	testing.expect_value(t, why, "")
	if testing.expect_value(t, len(found), 3) {
		testing.expect_value(t, found[0].section, "Pump")
	}
}

@(test)
a_note_is_read_with_its_description :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	crlf, _ := strings.replace_all(WATER, "\n", "\r\n")
	for text in ([]string{WATER, crlf, "\uFEFF" + WATER}) {
		note(f, "Garden/Apples.md", text)
		n, ok := ask.read_note(in_dir(f, "vault"), "Garden/Apples.md")
		testing.expect(t, ok)
		testing.expect_value(t, n.title, "Apples")
		testing.expect_value(t, n.about, "When the apples get water")
		testing.expect(t, strings.has_prefix(n.text, "# Water\n"))
	}
	// A line at the start that nothing closes is no frontmatter.
	note(f, "Line.md", "---\ndescription: no\n\nText\x1b[2J")
	n, _ := ask.read_note(in_dir(f, "vault"), "Line.md")
	testing.expect_value(t, n.about, "")
	testing.expect_value(t, n.text, "---\ndescription: no\n\nText[2J")
}
