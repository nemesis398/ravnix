// Runs, dry runs, steps, and the log note.
package ravnix_wiki_tests

import "core:os"
import "core:strings"
import "core:testing"
import wiki ".."

@(test)
dry_run_with_no_steps_writes_one_log_line_and_leaves_the_rest_alone :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "vault", "Note.md"), "keep\n")
	write_file(f, join(f, "vault", ".obsidian", "extra.txt"), "keep too\n")
	before := snapshot_tree(f, f.vault)

	r := run(f, nil, "run", "--dry-run")
	testing.expectf(t, r.code == 0, "dry run exits 0: %s", r.err)
	testing.expect_value(t, r.err, "")
	line := "03:30 dry run, nothing to write. Source: ravnix-wiki."
	testing.expect_value(t, r.out, strings.concatenate({line, "\n"}, f.a))
	testing.expect_value(t, log_note(f), expected_log(f, DAY,"dry run, nothing to write. Source: ravnix-wiki."))

	bullets := 0
	for l in lines(f, log_note(f)) {
		if strings.has_prefix(l, "- ") {
			bullets += 1
		}
	}
	testing.expect_value(t, bullets, 1)

	after := snapshot_tree(f, f.vault)
	expect_snapshots_equal(t, before, without_log(f, after))
	testing.expect_value(t, len(after) - len(before), 2) // Log and the log note

	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(t, len(calls[0]), 2)
	testing.expect_value(t, calls[0][0], "chore(wiki): log a dry run")
	testing.expect_value(t, calls[0][1], log_path(f))
	testing.expect(t, !os.exists(uncommitted_abs(f)))
}

@(test)
two_dry_runs_append_two_log_lines :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	for _ in 0 ..< 2 {
		r := run(f, nil, "run", "--dry-run")
		testing.expectf(t, r.code == 0, "dry run exits 0: %s", r.err)
	}
	want := strings.concatenate({
		expected_log(f, DAY, "dry run, nothing to write. Source: ravnix-wiki."),
		"- 03:30 dry run, nothing to write. Source: ravnix-wiki.\n",
	}, f.a)
	testing.expect_value(t, log_note(f), want)
	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 2)
	for c in calls {
		testing.expect_value(t, c[0], "chore(wiki): log a dry run")
		testing.expect_value(t, c[1], log_path(f))
	}
}

@(test)
dry_run_with_a_step_reports_what_it_would_write :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	steps := []wiki.Step{index_step()}
	t_index_text = "hello\n"
	r := run(f, steps, "run", "--dry-run", "index")
	testing.expectf(t, r.code == 0, "dry run exits 0: %s", r.err)
	testing.expect(t, !os.exists(join(f, "vault", "Index.md")))
	content := "dry run, would write `Index.md`. Source: ravnix-wiki (index)."
	testing.expect_value(t, r.out, strings.concatenate({"03:30 ", content, "\n"}, f.a))
	testing.expect_value(t, log_note(f), expected_log(f, DAY,content))
	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(t, calls[0][0], "chore(wiki): log a dry run")
	testing.expect_value(t, calls[0][1], log_path(f))
	testing.expect(t, !os.exists(uncommitted_abs(f)))
}

@(test)
dry_run_with_unchanged_text_says_nothing_to_write :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "vault", "Index.md"), "same\n")
	steps := []wiki.Step{index_step()}
	t_index_text = "same\n"
	r := run(f, steps, "run", "--dry-run", "index")
	testing.expectf(t, r.code == 0, "dry run exits 0: %s", r.err)
	content := "dry run, nothing to write. Source: ravnix-wiki (index)."
	testing.expect_value(t, log_note(f), expected_log(f, DAY,content))
}

@(test)
a_run_with_nothing_to_do_writes_no_log_and_makes_no_commit :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "vault", "Note.md"), "keep\n")
	before := snapshot_tree(f, f.vault)
	r := run(f, nil, "run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect_value(t, r.err, "")
	testing.expect_value(t, r.out, "nothing to write\n")
	testing.expect(t, !os.exists(log_abs(f)))
	testing.expect_value(t, len(commit_calls(f)), 0)
	expect_snapshots_equal(t, before, snapshot_tree(f, f.vault))
}

@(test)
steps_write_notes_log_them_and_commit_them_in_one_call :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "vault", "Note.md"), "another session's change\n")
	t_index_text = "index\n"
	t_topic_path = "Topics/Backups.md"
	t_topic_text = "backups\n"
	steps := []wiki.Step{index_step(), topics_step()}
	// Requested in the other order: the tool runs them in its own order.
	r := run(f, steps, "run", "topics", "index")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect_value(t, read_file(f, join(f, "vault", "Index.md")), "index\n")
	testing.expect_value(t, read_file(f, join(f, "vault", "Topics", "Backups.md")), "backups\n")
	content := "[[Index]], [[Backups]]: written. Source: ravnix-wiki (index, topics)."
	testing.expect_value(t, log_note(f), expected_log(f, DAY,content))
	testing.expect_value(t, r.out, strings.concatenate({"03:30 ", content, "\n"}, f.a))

	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(t, len(calls[0]), 4)
	testing.expect_value(t, calls[0][0], "chore(wiki): write 3 files")
	testing.expect_value(t, calls[0][1], "Index.md")
	testing.expect_value(t, calls[0][2], "Topics/Backups.md")
	testing.expect_value(t, calls[0][3], log_path(f))
	testing.expect(t, !has(calls[0], "Note.md"))
	testing.expect_value(t, read_file(f, join(f, "vault", "Note.md")), "another session's change\n")
	testing.expect(t, !os.exists(join(f, "vault", ".Index.md.part")))
	testing.expect(t, !os.exists(join(f, "vault", "Topics", ".Backups.md.part")))
	testing.expect(t, !os.exists(uncommitted_abs(f)))
}

@(test)
only_the_named_steps_run :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	t_index_text = "index\n"
	t_topic_path = "Topics/Backups.md"
	t_topic_text = "backups\n"
	steps := []wiki.Step{index_step(), topics_step()}
	r := run(f, steps, "run", "topics")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect(t, !os.exists(join(f, "vault", "Index.md")))
	testing.expect_value(t, read_file(f, join(f, "vault", "Topics", "Backups.md")), "backups\n")
	content := "[[Backups]]: written. Source: ravnix-wiki (topics)."
	testing.expect_value(t, log_note(f), expected_log(f, DAY,content))
	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(t, calls[0][0], "chore(wiki): write 2 files")
	testing.expect_value(t, len(calls[0]), 3)
}

@(test)
an_existing_log_note_without_a_final_newline_gets_one_before_the_line :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	make_dir(f, join(f, "vault", "Log"))
	old := strings.concatenate({
		header(f, DAY),
		"- 02:00 an earlier line.",
	}, f.a)
	write_file(f, log_abs(f), old)
	r := run(f, nil, "run", "--dry-run")
	testing.expectf(t, r.code == 0, "dry run exits 0: %s", r.err)
	want := strings.concatenate({old, "\n- 03:30 dry run, nothing to write. Source: ravnix-wiki.\n"}, f.a)
	testing.expect_value(t, log_note(f), want)
}

@(test)
a_failing_step_does_not_stop_the_next_one_and_the_log_names_both :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	t_fail_reason = "boom"
	t_index_text = "ok\n"
	steps := []wiki.Step {
		{name = "bad", run = step_fail},
		index_step(),
	}
	r := run(f, steps, "run")
	testing.expect_value(t, r.code, 1)
	testing.expect_value(t, read_file(f, join(f, "vault", "Index.md")), "ok\n")
	content := "[[Index]]: written. step bad failed: boom. Source: ravnix-wiki (bad, index)."
	testing.expect_value(t, log_note(f), expected_log(f, DAY,content))
	testing.expect_value(t, r.out, strings.concatenate({"03:30 ", content, "\n"}, f.a))
	testing.expect(t, strings.has_prefix(r.err, "ravnix-wiki: "))
	testing.expect(t, strings.contains(r.err, "boom"))
	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(t, calls[0][0], "chore(wiki): write 2 files")
	testing.expect_value(t, calls[0][1], "Index.md")
	testing.expect_value(t, calls[0][2], log_path(f))
}

@(test)
a_topic_with_umlauts_in_its_name_is_written :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	t_topic_path = "Topics/Überblick.md"
	t_topic_text = "umlaut\n"
	steps := []wiki.Step{topics_step()}
	r := run(f, steps, "run", "topics")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect_value(t, read_file(f, join(f, "vault", "Topics", "Überblick.md")), "umlaut\n")
	content := "[[Überblick]]: written. Source: ravnix-wiki (topics)."
	testing.expect_value(t, log_note(f), expected_log(f, DAY,content))
	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(t, calls[0][0], "chore(wiki): write 2 files")
	testing.expect_value(t, calls[0][1], "Topics/Überblick.md")
}

@(test)
a_text_of_two_mib_is_written_whole :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	big := strings.concatenate({"start\n", strings.repeat("0123456789abcdef", (2 * 1024 * 1024) / 16, f.a), "\nend\n"}, f.a)
	t_index_text = big
	steps := []wiki.Step{index_step()}
	r := run(f, steps, "run", "index")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect_value(t, len(read_file(f, join(f, "vault", "Index.md"))), len(big))
	testing.expect_value(t, read_file(f, join(f, "vault", "Index.md")), big)
	testing.expect_value(t, len(commit_calls(f)), 1)
}

@(test)
a_step_may_free_its_paths :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	steps := []wiki.Step{{name = "three", run = step_three}}
	r := run(f, steps, "run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 1)
	want := []string{"chore(wiki): write 4 files", "Topics/Eins.md", "Topics/Zwei.md", "Topics/Drei.md", log_path(f)}
	testing.expect_value(t, len(calls[0]), len(want))
	for w, i in want {
		testing.expect_value(t, calls[0][i], w)
	}
	testing.expect_value(t, log_note(f), expected_log(f, DAY, "[[Eins]], [[Zwei]], [[Drei]]: written. Source: ravnix-wiki (three)."))
}

@(test)
a_reason_of_several_lines_stays_one_log_line :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	t_fail_reason = "first\n- 04:00 second"
	steps := []wiki.Step{{name = "bad", run = step_fail}}
	r := run(f, steps, "run")
	testing.expect_value(t, r.code, 1)
	testing.expect_value(t, log_note(f), expected_log(f, DAY, "step bad failed: first - 04:00 second. Source: ravnix-wiki (bad)."))
}
