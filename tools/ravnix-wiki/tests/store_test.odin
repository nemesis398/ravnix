// The allowed paths, links, conflicted copies, unchanged text and the
// compare-before-rename rule.
package ravnix_wiki_tests

import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:testing"
import wiki ".."

@(test)
paths_outside_the_allowed_list_fail_and_create_nothing :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "vault", "Note.md"), "keep\n")
	before := snapshot_tree(f, f.vault)
	steps := []wiki.Step {
		{name = "bad", run = step_put},
	}
	bad_paths := []string {
		"../x.md",
		"/etc/x.md",
		"Topics/a/b.md",
		"Topics/.x.md",
		"Log/Log 2026-12-19 – night.md",
		"Vault.md",
		"index.md",
		"Topics/",
		"Topics/bad\nname.md",
		"Topics/a]] b.md",
		"Topics/a#b.md",
	}
	for p in bad_paths {
		t_put_path = p
		t_put_text = "STEPTEXT"
		r := run(f, steps, "run")
		testing.expectf(t, r.code == 1, "path %q exits 1, not %d: %s", p, r.code, r.err)
		testing.expectf(t, strings.has_prefix(r.err, "ravnix-wiki: "), "path %q fails on stderr: %q", p, r.err)
		testing.expectf(t, strings.contains(log_note(f), "step bad failed:"), "path %q is in the log", p)
		testing.expectf(t, !strings.contains(log_note(f), "STEPTEXT"), "path %q did not write its text", p)
	}
	testing.expect(t, !os.exists(join(f, "x.md")))
	testing.expect(t, !os.exists(join(f, "vault", "Topics")))
	testing.expect(t, !os.exists(join(f, "vault", "Vault.md")))
	testing.expect(t, !os.exists(join(f, "vault", "index.md")))
	testing.expect(t, !os.exists(join(f, "vault", "Topics", ".x.md")))
	expect_snapshots_equal(t, before, without_log(f, snapshot_tree(f, f.vault)))
}

@(test)
topics_as_a_symlink_to_a_directory_outside_is_not_written_through :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	make_dir(f, f.outside)
	testing.expect_value(f.t, os.symlink(f.outside, join(f, "vault", "Topics")), nil)
	t_put_path = "Topics/New.md"
	t_put_text = "new\n"
	steps := []wiki.Step {
		{name = "topic", run = step_put},
	}
	r := run(f, steps, "run")
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.has_prefix(r.err, "ravnix-wiki: "))
	testing.expect(t, !os.exists(join(f, "outside", "New.md")))
	link, lerr := os.read_link(join(f, "vault", "Topics"), f.a)
	testing.expect_value(t, lerr, nil)
	testing.expect_value(t, link, f.outside)
	testing.expect(t, !os.exists(join(f, "outside", ".New.md.part")))
}

@(test)
index_as_a_symlink_is_not_written_through :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	make_dir(f, f.outside)
	target := join(f, "outside", "target.md")
	write_file(f, target, "old\n")
	testing.expect_value(f.t, os.symlink(target, join(f, "vault", "Index.md")), nil)
	t_index_text = "new\n"
	steps := []wiki.Step{index_step()}
	r := run(f, steps, "run")
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.has_prefix(r.err, "ravnix-wiki: "))
	testing.expect_value(t, read_file(f, target), "old\n")
	link, lerr := os.read_link(join(f, "vault", "Index.md"), f.a)
	testing.expect_value(t, lerr, nil)
	testing.expect_value(t, link, target)
	testing.expect(t, !os.exists(join(f, "vault", ".Index.md.part")))
	testing.expect(t, !os.exists(join(f, "outside", ".Index.md.part")))
}

@(test)
a_conflicted_copy_beside_index_skips_it_and_exits_1 :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "vault", "Index.md"), "old\n")
	conflict := join(f, "vault", "Index (conflicted copy 2026-12-19).md")
	write_file(f, conflict, "side\n")
	t_index_text = "new\n"
	steps := []wiki.Step{index_step()}
	r := run(f, steps, "run")
	testing.expect_value(t, r.code, 1)
	testing.expect_value(t, read_file(f, join(f, "vault", "Index.md")), "old\n")
	testing.expect_value(t, read_file(f, conflict), "side\n")
	content := "`Index.md` skipped: a conflicted copy is beside it. Source: ravnix-wiki (index)."
	testing.expect_value(t, log_note(f), expected_log(f, DAY,content))
	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(t, calls[0][0], "chore(wiki): write 1 file")
	testing.expect_value(t, calls[0][1], log_path(f))
	testing.expect(t, strings.has_prefix(r.err, "ravnix-wiki: "))
}

@(test)
a_conflicted_copy_beside_a_topic_skips_it :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	make_dir(f, join(f, "vault", "Topics"))
	conflict := join(f, "vault", "Topics", "Backups (conflicted copy 2026-12-19).md")
	write_file(f, conflict, "side\n")
	t_topic_path = "Topics/Backups.md"
	t_topic_text = "new\n"
	steps := []wiki.Step{topics_step()}
	r := run(f, steps, "run")
	testing.expect_value(t, r.code, 1)
	testing.expect(t, !os.exists(join(f, "vault", "Topics", "Backups.md")))
	content := "`Topics/Backups.md` skipped: a conflicted copy is beside it. Source: ravnix-wiki (topics)."
	testing.expect_value(t, log_note(f), expected_log(f, DAY,content))
}

@(test)
a_conflicted_copy_beside_the_log_note_prints_the_line_to_stderr_and_exits_1 :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	make_dir(f, join(f, "vault", "Log"))
	write_file(f, log_abs(f), "old note bytes\n")
	stem := strings.trim_suffix(log_path(f), ".md")
	conflict := join(f, "vault", strings.concatenate({stem, " (conflicted copy 2026-12-19).md"}, f.a))
	write_file(f, conflict, "side\n")
	r := run(f, nil, "run", "--dry-run")
	testing.expect_value(t, r.code, 1)
	testing.expect_value(t, r.out, "")
	testing.expect(t, strings.has_prefix(r.err, "ravnix-wiki: "))
	testing.expect(t, strings.contains(r.err, "03:30 dry run, nothing to write. Source: ravnix-wiki."))
	testing.expect_value(t, read_file(f, log_abs(f)), "old note bytes\n")
	testing.expect_value(t, read_file(f, conflict), "side\n")
	testing.expect_value(t, len(commit_calls(f)), 0)
	testing.expect(t, !os.exists(uncommitted_abs(f)))
}

@(test)
a_conflicted_copy_of_another_note_does_not_block :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	other := join(f, "vault", "Index 2 (conflicted copy 2026-12-19).md")
	write_file(f, other, "other\n")
	t_index_text = "fresh\n"
	steps := []wiki.Step{index_step()}
	r := run(f, steps, "run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect_value(t, read_file(f, join(f, "vault", "Index.md")), "fresh\n")
	testing.expect_value(t, read_file(f, other), "other\n")
	content := "[[Index]]: written. Source: ravnix-wiki (index)."
	testing.expect_value(t, log_note(f), expected_log(f, DAY,content))
	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(t, calls[0][0], "chore(wiki): write 2 files")
}

@(test)
unchanged_text_keeps_its_mtime_and_makes_no_commit :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	path := join(f, "vault", "Index.md")
	write_file(f, path, "same\n")
	sleep_briefly()
	before_sec, before_nsec := mtime_of(f, path)
	t_index_text = "same\n"
	steps := []wiki.Step{index_step()}
	r := run(f, steps, "run", "index")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	after_sec, after_nsec := mtime_of(f, path)
	testing.expect_value(t, after_sec, before_sec)
	testing.expect_value(t, after_nsec, before_nsec)
	testing.expect(t, !os.exists(log_abs(f)))
	testing.expect_value(t, len(commit_calls(f)), 0)
	testing.expect(t, !os.exists(uncommitted_abs(f)))
}

@(test)
a_note_changed_between_read_and_replace_is_left_alone :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	path := join(f, "vault", "Index.md")
	write_file(f, path, "new\n")
	fd := open_dir(f, f.vault)
	result, _ := wiki.replace_checked(fd, "Index.md", "wanted\n", "old\n", 0o644)
	linux.close(fd)
	testing.expect_value(t, result, wiki.Replace_Result.Changed)
	testing.expect_value(t, read_file(f, path), "new\n")
	testing.expect(t, !os.exists(join(f, "vault", ".Index.md.part")))
}

@(test)
an_edit_made_while_the_step_worked_is_kept :: proc(t: ^testing.T) {
	// With the note there before, and without.
	for before in ([]string{"old\n", ""}) {
		f := fixture(t)
		defer fixture_destroy(f)
		index := join(f, "vault", "Index.md")
		if before != "" {
			write_file(f, index, before)
		}
		t_edit_path = index
		steps := []wiki.Step{{name = "late", run = step_late}}
		r := run(f, steps, "run")
		testing.expect_value(t, r.code, 1)
		testing.expect_value(t, read_file(f, index), "a person's line\n")
		content := "step late failed: Index.md changed since the step read it. Source: ravnix-wiki (late)."
		testing.expect_value(t, log_note(f), expected_log(f, DAY, content))
	}
}

@(test)
a_note_the_step_never_looked_at_is_not_replaced :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "vault", "Index.md"), "by hand\n")
	t_put_path = "Index.md"
	t_put_text = "generated\n"
	steps := []wiki.Step{{name = "blind", run = step_put}}
	r := run(f, steps, "run")
	testing.expect_value(t, r.code, 1)
	testing.expect_value(t, read_file(f, join(f, "vault", "Index.md")), "by hand\n")
}
