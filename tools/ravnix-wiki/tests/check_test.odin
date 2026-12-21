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
