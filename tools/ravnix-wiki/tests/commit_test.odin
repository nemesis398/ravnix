// The commit call, the uncommitted list, the child's environment, and the
// lock.
package ravnix_wiki_tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:testing"
import wiki ".."

@(test)
the_commit_fails_and_the_next_run_commits_the_pending_files :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	commit_marker(f, "commit-fail")
	t_index_text = "one\n"
	steps := []wiki.Step{index_step()}
	r := run(f, steps, "run", "index")
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.contains(r.err, "ravnix-wiki: "))
	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(t, calls[0][0], "chore(wiki): write 2 files")
	testing.expect_value(t, len(lines(f, read_file(f, uncommitted_abs(f)))), 2)
	testing.expect(t, os.exists(log_abs(f)))

	testing.expect_value(t, os.remove(join(f, "commit-fail")), nil)
	written_line := "- 03:30 [[Index]]: written. Source: ravnix-wiki (index).\n"
	r = run(f, nil, "run")
	testing.expectf(t, r.code == 0, "the next run exits 0: %s", r.err)
	calls = commit_calls(f)
	testing.expect_value(t, len(calls), 2)
	testing.expect_value(t, calls[1][0], "chore(wiki): write 2 files")
	testing.expect_value(t, calls[1][1], "Index.md")
	testing.expect_value(t, calls[1][2], log_path(f))
	testing.expect(t, !os.exists(uncommitted_abs(f)))
	testing.expect(t, strings.has_suffix(log_note(f), written_line))

	// Nothing is left to commit now.
	r = run(f, nil, "run")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, len(commit_calls(f)), 2)
	testing.expect(t, strings.has_suffix(log_note(f), written_line))
}

@(test)
a_file_that_is_gone_is_left_out_of_the_commit :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	make_dir(f, f.state)
	list_uncommitted(f, "Topics/Old.md")
	r := run(f, nil, "run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect_value(t, r.out, "nothing to write\n")
	testing.expect_value(t, len(commit_calls(f)), 0)
	testing.expect(t, !os.exists(uncommitted_abs(f)))

	list_uncommitted(f, "Topics/Old.md", "Index.md")
	write_file(f, join(f, "vault", "Index.md"), "index\n")
	r = run(f, nil, "run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect_value(t, r.out, "committed 1 file\n")
	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(t, len(calls[0]), 2)
	testing.expect_value(t, calls[0][1], "Index.md")
	testing.expect(t, !os.exists(uncommitted_abs(f)))
}

// many_listed makes n topics that an earlier run left uncommitted.
many_listed :: proc(f: ^Fixture, n: int) {
	make_dir(f, f.state)
	make_dir(f, join(f, "vault", "Topics"))
	paths := make([]string, n, f.a)
	for i in 0 ..< n {
		path := fmt.aprintf("Topics/T%03d.md", i, allocator = f.a)
		write_file(f, join(f, "vault", path), "text\n")
		paths[i] = path
	}
	list_uncommitted(f, ..paths)
}

@(test)
more_files_than_one_commit_takes_go_into_several :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	many_listed(f, 450)
	r := run(f, nil, "run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect_value(t, r.out, "committed 450 files\n")
	calls := commit_calls(f)
	testing.expect(t, len(calls) >= 3) // more when the vault's path is long
	seen := make(map[string]struct{}, f.a)
	for c in calls {
		testing.expect(t, len(c) - 1 <= wiki.COMMIT_PATHS)
		for p in c[1:] {
			seen[p] = {}
		}
	}
	testing.expect_value(t, len(seen), 450)
	testing.expect(t, !os.exists(uncommitted_abs(f)))
}

@(test)
a_vault_given_by_a_relative_path_is_committed_by_its_clean_whole_one :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	here, herr := os.get_working_directory(f.a)
	testing.expect_value(t, herr, nil)
	rel := strings.concatenate({strings.repeat("../", strings.count(here, "/"), f.a), f.vault[1:], "/./"}, f.a)
	r := run_full(f, env(f), nil, "--vault", rel, "--state", f.state, "--commit", f.commit, "run", "--dry-run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	raw := strings.split(read_file(f, join(f, "commit-log")), "\n", f.a)
	testing.expect_value(t, raw[1], log_abs(f))
}

@(test)
a_forbidden_line_in_uncommitted_is_dropped_with_a_warning :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	make_dir(f, f.state)
	list_uncommitted(f, "Note.md")
	r := run(f, nil, "run")
	testing.expect_value(t, r.code, 0)
	testing.expect(t, strings.has_prefix(r.err, "ravnix-wiki: "))
	testing.expect(t, strings.contains(r.err, "Note.md"))
	testing.expect_value(t, len(commit_calls(f)), 0)
	testing.expect(t, !os.exists(uncommitted_abs(f)))

	write_file(f, join(f, "vault", "Index.md"), "index\n")
	list_uncommitted(f, "Bad.md", "Index.md")
	r = run(f, nil, "run")
	testing.expect_value(t, r.code, 0)
	testing.expect(t, strings.contains(r.err, "Bad.md"))
	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(t, len(calls[0]), 2)
	testing.expect_value(t, calls[0][0], "chore(wiki): write 1 file")
	testing.expect_value(t, calls[0][1], "Index.md")
	testing.expect(t, !os.exists(uncommitted_abs(f)))
}

@(test)
a_held_lock_gives_75_and_writes_nothing :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	make_dir(f, f.state)
	lock_path := join(f, "state", "lock")
	fd, e := linux.open(
		strings.clone_to_cstring(lock_path, f.a),
		{.RDWR, .CREAT, .CLOEXEC},
		transmute(linux.Mode)u32(0o600),
	)
	testing.expect_value(t, e, linux.Errno.NONE)
	testing.expect_value(t, linux.flock(fd, {.EX, .NB}), linux.Errno.NONE)
	en := env(f)
	en.lock_wait_ms = 100
	r := run_env(f, en, nil, "run", "--dry-run")
	testing.expect_value(t, r.code, wiki.EX_TEMPFAIL)
	testing.expect(t, strings.has_prefix(r.err, "ravnix-wiki: "))
	testing.expect_value(t, len(lines(f, r.err)), 1)
	testing.expect(t, !os.exists(log_abs(f)))
	testing.expect_value(t, len(commit_calls(f)), 0)
	linux.close(fd)

	r = run_env(f, en, nil, "run", "--dry-run")
	testing.expectf(t, r.code == 0, "after the lock is free the run exits 0: %s", r.err)
	testing.expect(t, os.exists(log_abs(f)))
	testing.expect_value(t, len(commit_calls(f)), 1)
}

@(test)
the_commit_program_inherits_the_environment_gets_null_input_and_its_output_goes_to_stderr :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	commit_marker(f, "commit-output")
	commit_marker(f, "commit-check-env")
	commit_marker(f, "commit-check-stdin")
	testing.expect_value(t, os.set_env("RAVNIX_WIKI_TEST_ENV", "inherited-value"), nil)
	defer os.unset_env("RAVNIX_WIKI_TEST_ENV")

	r := run(f, nil, "run", "--dry-run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	line := "03:30 dry run, nothing to write. Source: ravnix-wiki."
	testing.expect_value(t, r.out, strings.concatenate({line, "\n"}, f.a))
	testing.expect(t, strings.contains(r.err, "commit stdout"))
	testing.expect(t, strings.contains(r.err, "commit stderr"))
	testing.expect(t, !strings.contains(r.out, "commit stdout"))
	testing.expect_value(t, read_file(f, join(f, "commit-env")), "inherited-value")
	testing.expect_value(t, read_file(f, join(f, "commit-stdin")), "0")
	testing.expect_value(t, len(commit_calls(f)), 1)
}

@(test)
a_dry_run_that_takes_files_of_an_earlier_run_along_is_named_after_them :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	make_dir(f, f.state)
	write_file(f, join(f, "vault", "Index.md"), "index\n")
	list_uncommitted(f, "Index.md")
	r := run(f, nil, "run", "--dry-run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(t, len(calls[0]), 3)
	testing.expect_value(t, calls[0][0], "chore(wiki): write 2 files")
	testing.expect_value(t, calls[0][1], "Index.md")
	testing.expect_value(t, calls[0][2], log_path(f))
}

@(test)
a_write_that_fails_leaves_the_uncommitted_list_as_it_was :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	// The partial file's name is taken by a directory, so no write succeeds.
	make_dir(f, join(f, "vault", ".Index.md.part"))
	t_index_text = "new\n"
	steps := []wiki.Step{index_step()}
	r := run(f, steps, "run")
	testing.expect_value(t, r.code, 1)
	testing.expect(t, !os.exists(join(f, "vault", "Index.md")))
	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(t, calls[0][0], "chore(wiki): write 1 file")
	testing.expect_value(t, calls[0][1], log_path(f))

	commit_marker(f, "commit-fail")
	list_uncommitted(f, "Index.md")
	r = run(f, steps, "run")
	testing.expect_value(t, r.code, 1)
	// Index.md was never written, so it is not waiting for a commit.
	want := strings.concatenate({log_abs(f), "\n"}, f.a)
	testing.expect_value(t, read_file(f, uncommitted_abs(f)), want)
}

@(test)
a_run_in_a_copy_and_one_in_the_vault_keep_their_files_apart :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	copy_dir := join(f, "copy")
	make_dirs(f, f.dir, "copy", ".obsidian")
	in_copy := []string{"--vault", copy_dir, "--state", f.state, "--commit", f.commit, "run", "--dry-run"}

	// The commit for the copy is refused, and its note stays on the list.
	commit_marker(f, "commit-fail")
	r := run_full(f, env(f), nil, ..in_copy)
	testing.expect_value(t, r.code, 1)
	copy_note := strings.concatenate({copy_dir, "/", log_path(f)}, f.a)
	copy_line := strings.concatenate({copy_note, "\n"}, f.a)
	testing.expect_value(t, read_file(f, uncommitted_abs(f)), copy_line)

	// The run in the vault commits nothing of it, and forgets nothing.
	testing.expect_value(t, os.remove(join(f, "commit-fail")), nil)
	testing.expect_value(t, os.remove(join(f, "commit-log")), nil)
	r = run(f, nil, "run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect_value(t, r.out, "nothing to write\n")
	testing.expect_value(t, len(commit_calls(f)), 0)
	r = run(f, nil, "run", "--dry-run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(t, len(calls[0]), 2)
	testing.expect_value(t, calls[0][1], log_path(f))
	testing.expect_value(t, read_file(f, uncommitted_abs(f)), copy_line)

	// Once the copy is deleted, its lines go too, with the next write.
	testing.expect_value(t, os.remove(copy_note), nil)
	r = run(f, nil, "run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect(t, !os.exists(uncommitted_abs(f)))
}

@(test)
a_commit_program_that_is_killed_has_not_committed :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	commit_marker(f, "commit-kill")
	r := run(f, nil, "run", "--dry-run")
	testing.expect_value(t, r.code, 1)
	testing.expect_value(t, read_file(f, uncommitted_abs(f)), strings.concatenate({log_abs(f), "\n"}, f.a))
}
