// What is wrong and stays wrong: the verdict of the vault's check, and a
// server for the embeddings that is down.
package ravnix_wiki_tests

import "core:os"
import "core:strings"
import "core:testing"
import wiki ".."

RED_CHECK :: "WARN   a small thing\nERROR  a link \x1b[31mwithout a note\nERROR  another\nSUMMARY 2 error(s), 1 warning(s)\n"

@(test)
a_verdict_tells_a_red_vault_from_a_check_that_did_not_work :: proc(t: ^testing.T) {
	Case :: struct {
		out:     string,
		fails:   bool,
		red:     bool,
		errors:  int,
		summary: string,
		broken:  string,
	}
	for c in ([]Case {
			{out = "SUMMARY 0 error(s), 3 warning(s)\n", summary = "SUMMARY 0 error(s), 3 warning(s)"},
			{out = RED_CHECK, fails = true, red = true, errors = 2, summary = "SUMMARY 2 error(s), 1 warning(s)"},
			{out = "", fails = true, broken = "exited with status 1"},
			{out = "ERROR  a link without a note\n", fails = true, errors = 1, broken = "exited with status 1"},
			{out = ""},
		}) {
		f := search_fixture(t)
		defer fixture_destroy(f)
		context.allocator = f.a
		write_file(f, join(f, "check-out"), c.out)
		if c.fails {
			write_file(f, join(f, "check-fail"), "")
		}
		v := wiki.run_check(join(f, "check"))
		testing.expectf(t, v.red == c.red, "%q is red: %v", c.out, v.red)
		testing.expectf(t, len(v.errors) == c.errors, "%q has the errors %v", c.out, v.errors)
		testing.expect_value(t, v.summary, c.summary)
		testing.expectf(t, (v.broken == "") == (c.broken == "") && strings.contains(v.broken, c.broken), "%q is broken: %q", c.out, v.broken)
		if c.red {
			testing.expect_value(t, v.errors[0], "ERROR  a link  [31mwithout a note")
		}
	}
}

@(test)
a_check_that_is_not_there_is_broken :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	v := wiki.run_check(join(f, "no-check"))
	testing.expect(t, !v.red)
	testing.expectf(t, strings.contains(v.broken, "cannot start"), "it says %q", v.broken)
}

@(test)
refresh_shows_the_errors_of_a_red_vault_once :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "qmd-update-out"), CHANGED)
	write_file(f, join(f, "check-out"), RED_CHECK)
	write_file(f, join(f, "check-fail"), "")
	r := searching(f, "refresh")
	testing.expectf(t, r.code == 0, "refresh exits %d: %s", r.code, r.err)
	testing.expect_value(
		t,
		r.err,
		"ravnix-wiki: ERROR  a link  [31mwithout a note\nravnix-wiki: ERROR  another\nravnix-wiki: SUMMARY 2 error(s), 1 warning(s)\n",
	)

	// The refresh did its work, so the next one has nothing left to do.
	write_file(f, join(f, "qmd-update-out"), UNCHANGED)
	r = searching(f, "refresh")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.err, "")
	testing.expect_value(t, read_file(f, join(f, "check-log")), "checked\n")
}

@(test)
refresh_owes_a_check_that_did_not_work :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "qmd-update-out"), CHANGED)
	write_file(f, join(f, "check-out"), "ERROR  a link without a note\n")
	write_file(f, join(f, "check-fail"), "")
	r := searching(f, "refresh")
	testing.expect_value(t, r.code, 1)
	testing.expectf(t, strings.contains(r.err, "check exited with status 1"), "it says %q", r.err)
	testing.expectf(t, strings.contains(r.err, "ERROR  a link without a note"), "it says %q", r.err)

	// It is tried again without another change, until it works.
	write_file(f, join(f, "qmd-update-out"), UNCHANGED)
	testing.expect_value(t, searching(f, "refresh").code, 1)
	expect_no_err(f, os.remove(join(f, "check-fail")), "mend the check")
	testing.expect_value(t, searching(f, "refresh").code, 0)
	testing.expect_value(t, searching(f, "refresh").code, 0)
	testing.expect_value(t, read_file(f, join(f, "check-log")), "checked\nchecked\nchecked\n")
}

SERVER_DOWN :: "error: Remote model request failed\n"
LEFT_OUT :: "✓ Done! Embedded 3 chunks from 1 documents in 1s\n⚠ 4 chunks still failed after retries\n  a.md#0 (1 attempts): Remote model request failed\n"
FAILED_REASON :: "qmd embed exited with status 1: error: Remote model request failed"
LEFT_REASON :: "qmd embed: ⚠ 4 chunks still failed after retries; a.md#0 (1 attempts): Remote model request failed"

embed_failing :: proc(f: ^Fixture) -> string {
	return read_file(f, join(f, "state", "embed-failing"))
}

// refresh_at refreshes at a time of its own, and expects no failure.
refresh_at :: proc(f: ^Fixture, clock: string) -> Result {
	e := env(f)
	e.home = join(f, "home")
	e.time = clock
	r := run_full(f, e, wiki.STEPS, "--vault", f.vault, "--state", f.state, "--commit", f.commit, "--search", join(f, "search.json"), "refresh")
	testing.expectf(f.t, r.code == 0, "refresh exits %d: %s", r.code, r.err)
	return r
}

@(test)
refresh_tells_of_a_failing_embedding_once_and_of_its_end :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "qmd-embed-fail"), SERVER_DOWN)
	r := refresh_at(f, "10:00")
	testing.expect_value(t, r.err, "ravnix-wiki: " + FAILED_REASON + "\n")
	testing.expect_value(t, embed_failing(f), DAY + " 10:00\n1\n" + FAILED_REASON + "\n")

	// The same trouble in other words is no news.
	write_file(f, join(f, "qmd-embed-fail"), "error: Remote model request aborted\n")
	for clock in ([]string{"10:01", "10:02"}) {
		r = refresh_at(f, clock)
		testing.expect_value(t, r.err, "")
		testing.expect_value(t, r.out, "")
	}
	testing.expect_value(t, embed_failing(f), DAY + " 10:00\n3\n" + FAILED_REASON + "\n")

	expect_no_err(f, os.remove(join(f, "qmd-embed-fail")), "start the server")
	r = refresh_at(f, "10:03")
	testing.expect_value(t, r.err, "")
	testing.expect_value(t, r.out, "the embeddings work again: 3 runs failed since " + DAY + " 10:00\n")
	testing.expect(t, !os.exists(join(f, "state", "embed-failing")))
	r = refresh_at(f, "10:04")
	testing.expect_value(t, r.out, "")
}

@(test)
refresh_tells_when_the_embedding_fails_in_another_way :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "qmd-embed-fail"), SERVER_DOWN)
	_ = refresh_at(f, "10:00")
	expect_no_err(f, os.remove(join(f, "qmd-embed-fail")), "start the server")
	write_file(f, join(f, "qmd-embed-out"), LEFT_OUT)
	r := refresh_at(f, "10:01")
	testing.expect_value(t, r.err, "ravnix-wiki: " + LEFT_REASON + "\n")
	testing.expect_value(t, embed_failing(f), DAY + " 10:00\n2\n" + LEFT_REASON + "\n")
	r = refresh_at(f, "10:02")
	testing.expect_value(t, r.err, "")
}

@(test)
a_failure_is_read_only_from_a_whole_file :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	_, standing := wiki.read_embed_failure(f.state).?
	testing.expect(t, !standing)
	make_dir(f, f.state)
	path := join(f, "state", "embed-failing")
	write_file(f, path, DAY + " 10:00\n12\nqmd embed: no\n")
	failure, stands := wiki.read_embed_failure(f.state).?
	testing.expect(t, stands)
	testing.expect_value(t, failure, wiki.Embed_Failure{DAY + " 10:00", 12, "qmd embed: no"})

	for text in ([]string{"", "\n\n\n", DAY + " 10:00\n12\n", DAY + "\n12\nno\n", DAY + " 10:00\n0\nno\n", DAY + " 10:00\n-3\nno\n", "a\x00b"}) {
		write_file(f, path, text)
		_, standing = wiki.read_embed_failure(f.state).?
		testing.expectf(t, !standing, "%q is read as a failure", text)
		// The next run writes it anew, or clears it without a word.
		r := refresh_at(f, "10:05")
		testing.expect_value(t, r.out, "")
		testing.expect(t, !os.exists(path))
	}
	write_file(f, path, "broken")
	write_file(f, join(f, "qmd-embed-fail"), SERVER_DOWN)
	r := refresh_at(f, "10:06")
	testing.expect_value(t, r.err, "ravnix-wiki: " + FAILED_REASON + "\n")
	testing.expect_value(t, embed_failing(f), DAY + " 10:06\n1\n" + FAILED_REASON + "\n")
}

@(test)
refresh_fails_when_it_cannot_keep_the_failure :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	make_dirs(f, f.dir, "state", "embed-failing")
	write_file(f, join(f, "qmd-embed-fail"), SERVER_DOWN)
	r := searching(f, "refresh")
	testing.expect_value(t, r.code, 1)
	testing.expectf(t, strings.contains(r.err, FAILED_REASON) && strings.contains(r.err, "embed-failing"), "it says %q", r.err)
}
