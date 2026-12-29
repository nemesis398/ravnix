// The step leftovers: it commits the files that nobody committed, and lists the
// notes that changed without a line in the log. The vault is a real git
// repository; the commit program is the stand-in, which commits nothing.
package ravnix_wiki_tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "core:testing"
import "core:time"
import wiki ".."

NOW :: 1797651000 // 2026-12-19 03:30, as DAY and CLOCK
HOUR :: 3600
LEFT_MESSAGE :: "chore(wiki): notes without a commit"

// git runs the real git in the vault, as someone whose clock says now.
git :: proc(f: ^Fixture, now: i64, args: ..string) -> string {
	command := make([dynamic]string, f.a)
	append(&command, wiki.GIT, "-C", f.vault, "-c", "commit.gpgSign=false", "-c", "init.defaultBranch=main")
	append(&command, ..args)
	moment := fmt.aprintf("@%d +0000", now, allocator = f.a)
	environment := []string {
		"GIT_CONFIG_NOSYSTEM=1",
		strings.concatenate({"HOME=", f.dir}, f.a),
		"GIT_AUTHOR_NAME=Alice",
		"GIT_AUTHOR_EMAIL=alice@example.org",
		"GIT_COMMITTER_NAME=Alice",
		"GIT_COMMITTER_EMAIL=alice@example.org",
		strings.concatenate({"GIT_AUTHOR_DATE=", moment}, f.a),
		strings.concatenate({"GIT_COMMITTER_DATE=", moment}, f.a),
	}
	out_path, err_path := join(f, "git-out"), join(f, "git-err")
	outf, _ := os.create(out_path)
	errf, _ := os.create(err_path)
	process, err := os.process_start({command = command[:], env = environment, stdout = outf, stderr = errf})
	expect_no_err(f, err, "start git")
	state, werr := os.process_wait(process)
	expect_no_err(f, werr, "wait for git")
	os.close(outf)
	os.close(errf)
	testing.expectf(f.t, state.success, "git %v: %s", args, read_file(f, err_path))
	return strings.trim_space(read_file(f, out_path))
}

commit_all :: proc(f: ^Fixture, now: i64) {
	git(f, now, "add", "-A")
	git(f, now, "commit", "-q", "-m", "docs: made up")
}

// aged writes a file that was last touched some hours before NOW.
aged :: proc(f: ^Fixture, path, text: string, hours: f64 = 12) {
	raw(f, path, text)
	touch(f, path, hours)
}

touch :: proc(f: ^Fixture, path: string, hours: f64) {
	touched := time.unix(NOW - i64(hours * HOUR), 0)
	expect_no_err(f, os.chtimes(in_vault(f, path), touched, touched), "set a file's time")
}

// left_fixture is a vault in git with one note, committed two days ago, and the
// configuration of the step.
left_fixture :: proc(t: ^testing.T, settings: ..Setting) -> ^Fixture {
	f := fixture(t)
	git(f, NOW, "init", "-q")
	aged(f, "Kitchen/Bread.md", "The dough rests twice.\n", 48)
	commit_all(f, NOW - 48 * HOUR)
	left_config(f, ..settings)
	return f
}

left_config :: proc(f: ^Fixture, settings: ..Setting) {
	b := strings.builder_make(f.a)
	strings.write_string(&b, "{")
	for s, i in settings {
		fmt.sbprintf(&b, "%s\"%s\": %s", ", " if i > 0 else "", s.key, s.value)
	}
	strings.write_string(&b, "}\n")
	write_file(f, join(f, "leftovers.json"), strings.to_string(b))
}

// night runs the step some hours after NOW.
night :: proc(f: ^Fixture, args: ..string, hours := 0, day := DAY) -> Result {
	e := env(f)
	e.now = NOW + i64(hours) * HOUR
	e.day = day
	all := make([dynamic]string, f.a)
	append(&all, "--leftovers", join(f, "leftovers.json"), "run", "leftovers")
	append(&all, ..args)
	return run_env(f, e, wiki.STEPS, ..all[:])
}

// left_calls are the calls of the commit program with this step's message.
left_calls :: proc(f: ^Fixture) -> [][]string {
	list := make([dynamic][]string, f.a)
	for call in commit_calls(f) {
		if call[0] == LEFT_MESSAGE {
			append(&list, call[1:])
		}
	}
	return list[:]
}

expect_left :: proc(f: ^Fixture, want: ..string, loc := #caller_location) {
	calls := left_calls(f)
	if len(want) == 0 {
		testing.expectf(f.t, len(calls) == 0, "it commits %v", calls, loc = loc)
		return
	}
	if testing.expectf(f.t, len(calls) == 1, "there are %d commits, not 1", len(calls), loc = loc) {
		got, whole := strings.join(calls[0], "\n", f.a), strings.join(want, "\n", f.a)
		testing.expectf(f.t, got == whole, "it commits\n%s\nnot\n%s", got, whole, loc = loc)
	}
}

// expect_lines compares the lines of the night's log note, each without its
// time and its source.
expect_lines :: proc(f: ^Fixture, want: ..string, day := DAY, loc := #caller_location) {
	b := strings.builder_make(f.a)
	if len(want) > 0 {
		strings.write_string(&b, header(f, day))
	}
	for line in want {
		fmt.sbprintf(&b, "- %s %s Source: ravnix-wiki (leftovers).\n", CLOCK, line)
	}
	got := log_note(f, day)
	testing.expectf(f.t, got == strings.to_string(b), "the log note is\n%s\nnot\n%s", got, strings.to_string(b), loc = loc)
}

unlogged :: proc(f: ^Fixture, name: string) -> string {
	return fmt.aprintf("[[%s]]: changed, and no log line names it.", name, allocator = f.a)
}

// taken counts for each file the calls with this step's message that hold it,
// without the calls that commit-refuse makes fail.
taken :: proc(f: ^Fixture, refused := "") -> map[string]int {
	files := make(map[string]int, f.a)
	for call in left_calls(f) {
		if refused == "" || !strings.contains(strings.join(call, "\n", f.a), refused) {
			for path in call {
				files[path] += 1
			}
		}
	}
	return files
}

recipes :: proc(f: ^Fixture, count: int) {
	for i in 0 ..< count {
		aged(f, fmt.aprintf("Kitchen/Recipe %03d.md", i, allocator = f.a), "A recipe.\n")
	}
}

// real_commits lets the commit program commit with git, as vault-commit does.
// A hook refuses each commit with one of these texts in a path.
real_commits :: proc(f: ^Fixture, rejected: ..string) {
	commit_marker(f, "commit-git")
	b := strings.builder_make(f.a)
	strings.write_string(&b, "#!/bin/sh\ncase \"$(git diff --cached --name-only)\" in\n")
	for text in rejected {
		fmt.sbprintf(&b, "*%s*) exit 1 ;;\n", text)
	}
	strings.write_string(&b, "esac\n")
	if hooks := in_vault(f, ".git/hooks"); !os.exists(hooks) {
		expect_no_err(f, os.make_directory(hooks), "make the folder of the hooks")
	}
	hook := in_vault(f, ".git/hooks/pre-commit")
	write_file(f, hook, strings.to_string(b))
	posix.chmod(strings.clone_to_cstring(hook, f.a), {.IRUSR, .IWUSR, .IXUSR})
}

remove :: proc(f: ^Fixture, paths: ..string) {
	for path in paths {
		expect_no_err(f, os.remove(in_vault(f, path)), "delete a file")
	}
}

big_file :: proc(f: ^Fixture, path: string, size: int) {
	raw(f, path, "")
	testing.expect(f.t, posix.truncate(strings.clone_to_cstring(in_vault(f, path), f.a), posix.off_t(size)) == .OK)
	touch(f, path, 12)
}

@(test)
leftovers_does_nothing_without_its_configuration :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Rye.md", "Rye.\n")
	r := run(f, wiki.STEPS, "run", "leftovers")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.out, "nothing to write\n")
	expect_left(f)
	r = night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_left(f, "Kitchen/Rye.md")
}

@(test)
leftovers_commits_old_files_of_the_vaults_kinds :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Bread.md", "The dough rests three times.\n")
	aged(f, "Kitchen/Käse – jung.md", "Cheese.\n")
	aged(f, "Kitchen/Just.md", "Six hours.\n", 6)
	aged(f, "Kitchen/Plan.canvas", "{}\n")
	aged(f, "Kitchen/Stock.base", "views: []\n")
	for name in ([]string{"a.png", "b.JPG", "c.jpeg", "d.webp", "e.svg", "f.pdf", "g.gif"}) {
		aged(f, strings.concatenate({"Files/", name}, f.a), "not really\n")
	}
	aged(f, "Kitchen/Fresh.md", "Half a no", 5.9)
	aged(f, "Kitchen/Tomorrow.md", "A wrong clock.\n", -24)
	aged(f, "Kitchen/notes.txt", "Another kind.\n")
	aged(f, "Kitchen/md", "No kind.\n")
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_left(
		f,
		"Files/a.png",
		"Files/b.JPG",
		"Files/c.jpeg",
		"Files/d.webp",
		"Files/e.svg",
		"Files/f.pdf",
		"Files/g.gif",
		"Kitchen/Bread.md",
		"Kitchen/Just.md",
		"Kitchen/Käse – jung.md",
		"Kitchen/Plan.canvas",
		"Kitchen/Stock.base",
	)
	expect_has(f, r.out, "committed 12 files without a commit")
}

@(test)
leftovers_takes_its_time_from_the_configuration :: proc(t: ^testing.T) {
	f := left_fixture(t, {"hours", "20"})
	defer fixture_destroy(f)
	aged(f, "Kitchen/Rye.md", "Rye.\n", 19)
	aged(f, "Kitchen/Oats.md", "Oats.\n", 21)
	testing.expect_value(t, night(f).code, 0)
	expect_left(f, "Kitchen/Oats.md")
}

@(test)
leftovers_refuses_a_wrong_configuration :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Rye.md", "Rye.\n")
	for wrong in ([]Setting{{"hours", "0"}, {"hours", `"6"`}, {"unlisted", `"Reports"`}, {"unlisted", "[1]"}, {"hour", "6"}}) {
		left_config(f, wrong)
		r := night(f)
		testing.expectf(t, r.code == 1, "%v exits %d", wrong, r.code)
		expect_has(f, r.err, "step leftovers failed: ")
		expect_has(f, r.err, wrong.key)
	}
	expect_left(f)
}

@(test)
leftovers_never_commits_what_is_not_the_vaults :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, ".gitignore", "Scratch/\n", 48)
	aged(f, ".hidden/Known.md", "Known.\n", 48)
	commit_all(f, NOW - 48 * HOUR)
	aged(f, ".hidden/Known.md", "Known, and changed.\n")
	aged(f, ".obsidian/Setting.md", "A setting.\n")
	aged(f, "Kitchen/.trash/Gone.md", "Thrown away.\n")
	aged(f, "Kitchen/.Rye.md.part", "Half\n")
	aged(f, "Kitchen/.Rye.md", "Half\n")
	aged(f, "Scratch/Ignored.md", "Ignored.\n")
	aged(f, "Kitchen/Bread (conflicted copy 2026-12-18 101112).md", "Two versions.\n")
	aged(f, "Files/Oven (conflicted copy 2026-12-18 101112).png", "Two versions.\n")
	write_file(f, join(f, "elsewhere.md"), "Not in the vault.\n")
	expect_no_err(f, os.symlink(join(f, "elsewhere.md"), in_vault(f, "Kitchen/Link.md")), "make a link")
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_left(f)
	expect_lines(
		f,
		"`Files/Oven (conflicted copy 2026-12-18 101112).png`: a conflicted copy, left as it is.",
		"`Kitchen/Bread (conflicted copy 2026-12-18 101112).md`: a conflicted copy, left as it is.",
	)
}

@(test)
leftovers_lists_deletions_and_commits_none :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Rye.md", "Rye.\n", 48)
	for name in ([]string{"Oats", "Spelt", "Barley"}) {
		aged(f, strings.concatenate({"Kitchen/", name, ".md"}, f.a), "A grain.\n", 48)
	}
	commit_all(f, NOW - 48 * HOUR)
	expect_no_err(f, os.remove(in_vault(f, "Kitchen/Rye.md")), "delete a note")
	git(f, NOW, "rm", "-q", "Kitchen/Barley.md")
	// Someone took these out of git and kept them; git ignores one by now.
	git(f, NOW, "rm", "-q", "--cached", "Kitchen/Oats.md", "Kitchen/Spelt.md")
	aged(f, ".gitignore", "Spelt.md\n")
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_left(f)
	expect_lines(f, "`Kitchen/Barley.md`: deleted, and no commit says so.", "`Kitchen/Rye.md`: deleted, and no commit says so.")
	before := log_note(f)
	testing.expect_value(t, night(f, hours = 24).code, 0)
	testing.expect_value(t, log_note(f), before)
}

// A note that was staged as new and then deleted is in no commit. It is told,
// unless it was a program's.
@(test)
leftovers_names_a_staged_new_note_that_is_deleted :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Rye.md", "Rye.\n")
	aged(f, "Kitchen/List.md", "---\ngenerated: made-up-tool\n---\n\nA list.\n")
	git(f, NOW, "add", "-A")
	remove(f, "Kitchen/Rye.md", "Kitchen/List.md")
	testing.expect_value(t, git(f, NOW, "status", "--porcelain", "-uall"), "AD Kitchen/List.md\nAD Kitchen/Rye.md")
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_left(f)
	expect_lines(f, "`Kitchen/Rye.md`: deleted, and no commit says so.")
}

@(test)
leftovers_lists_what_a_commit_deleted :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	for path in ([]string{"Kitchen/Rye.md", "Kitchen/Oats.md", "Kitchen/Barley.md", ".hidden/Known.md"}) {
		aged(f, path, "Known.\n", 48)
	}
	commit_all(f, NOW - 48 * HOUR)
	aged(f, "Kitchen/Rye.md", "Rye, and more.\n")
	expect_no_err(f, os.remove(in_vault(f, "Kitchen/Barley.md")), "delete a note")
	testing.expect_value(t, night(f).code, 0)
	expect_left(f, "Kitchen/Rye.md")
	BARLEY :: "`Kitchen/Barley.md`: deleted, and no commit says so."
	expect_lines(f, unlogged(f, "Rye"), BARLEY)
	// While that commit waits in the queue, the note goes, and the commit takes
	// its removal. Git forgets another one that stays on the disk.
	expect_no_err(f, os.remove(in_vault(f, "Kitchen/Rye.md")), "delete a note")
	expect_no_err(f, os.remove(in_vault(f, ".hidden/Known.md")), "delete a hidden note")
	aged(f, ".gitignore", "Oats.md\n")
	git(f, NOW, "rm", "-q", "--cached", "Kitchen/Oats.md")
	commit_all(f, NOW + HOUR)
	r := night(f, hours = 2)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_lines(f, unlogged(f, "Rye"), BARLEY, "`Kitchen/Rye.md`: deleted in a commit since the last night.")
	testing.expect_value(t, night(f, hours = 24, day = "2026-12-20").code, 0)
	expect_lines(f, day = "2026-12-20")
}

@(test)
leftovers_hides_no_kind_behind_another :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	gone := make([dynamic]string, f.a)
	for i in 0 ..< 36 {
		path := fmt.aprintf("Attic/Old %02d.md", i, allocator = f.a)
		aged(f, path, fmt.aprintf("Number %d.\n", i, allocator = f.a), 48)
		append(&gone, path)
	}
	aged(f, "Kitchen/Rye.md", "Rye.\n", 48)
	commit_all(f, NOW - 48 * HOUR)
	remove(f, ..gone[:])
	commit_all(f, NOW - 10 * HOUR)
	remove(f, "Kitchen/Rye.md")
	COPY :: "Kitchen/Bread (conflicted copy 2026-12-18 101112).md"
	aged(f, COPY, "Two versions.\n")
	big_file(f, "Files/Scan.pdf", 21 * 1024 * 1024)
	want := make([dynamic]string, f.a)
	append(
		&want,
		"`" + COPY + "`: a conflicted copy, left as it is.",
		"`Files/Scan.pdf`: left out of the commit, its 21.0 MiB are more than 20.",
		"`Kitchen/Rye.md`: deleted, and no commit says so.",
	)
	for path in gone[:30] {
		append(&want, fmt.aprintf("`%s`: deleted in a commit since the last night.", path, allocator = f.a))
	}
	append(&want, "and 6 more, deleted in a commit.")
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_lines(f, ..want[:])
	testing.expect_value(t, night(f, hours = 1).code, 0)
	expect_lines(f, ..want[:])
}

@(test)
leftovers_counts_the_rest_of_each_kind :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	gone := make([dynamic]string, f.a)
	for i in 0 ..< 32 {
		append(&gone, fmt.aprintf("Attic/Old %02d.md", i, allocator = f.a))
		aged(f, gone[i], fmt.aprintf("Number %d.\n", i, allocator = f.a), 48)
	}
	commit_all(f, NOW - 48 * HOUR)
	remove(f, ..gone[:])
	for i in 0 ..< 31 {
		aged(f, fmt.aprintf("Kitchen/Bread (conflicted copy 2026-12-18 1011%02d).md", i, allocator = f.a), "Two versions.\n")
	}
	for i in 0 ..< 33 {
		big_file(f, fmt.aprintf("Files/Scan %02d.pdf", i, allocator = f.a), 21 * 1024 * 1024)
	}
	testing.expect_value(t, night(f).code, 0)
	got := log_note(f)
	expect_has(f, got, "- 03:30 and 1 more, a conflicted copy each. ")
	expect_has(f, got, "- 03:30 and 3 more, too big for the commit. ")
	expect_has(f, got, "- 03:30 and 2 more, deleted without a commit. ")
}

@(test)
leftovers_takes_a_move_for_no_loss :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	b := strings.builder_make(f.a)
	for i in 0 ..< 20 {
		fmt.sbprintf(&b, "Step %d of the bread takes %d minutes.\n", i, i * 7)
	}
	long := strings.to_string(b)
	aged(f, "Kitchen/Rye.md", long, 48)
	aged(f, "Kitchen/Stub.md", "Short.\n", 48)
	// One name twice among the new files, twice among the lost ones, and a
	// move into a hidden folder, which is none of the vault's.
	aged(f, "Kitchen/Readme.md", "Of the kitchen.\n", 48)
	aged(f, "Kitchen/Twin.md", "The first.\n", 48)
	aged(f, "Cellar/Twin.md", "Quite another one.\n", 48)
	aged(f, "Kitchen/Pear.md", "A pear tree stands behind the shed.\n", 48)
	commit_all(f, NOW - 48 * HOUR)
	remove(f, "Kitchen/Rye.md", "Kitchen/Stub.md", "Kitchen/Readme.md", "Kitchen/Twin.md", "Cellar/Twin.md", "Kitchen/Pear.md")
	aged(f, "Garden/Rye bread.md", strings.concatenate({long, "Eat it.\n"}, f.a), 10)
	aged(f, "Garden/Stub.md", "It says something else by now.\n", 10)
	aged(f, "Garden/Readme.md", "About all beds and paths.\n", 10)
	aged(f, "Attic/Readme.md", "What lies under the roof?\n", 10)
	aged(f, "Garden/Twin.md", "A third text.\n", 10)
	aged(f, ".attic/Pear.md", "A pear tree stands behind the shed.\n", 10)
	commit_all(f, NOW - 10 * HOUR)
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_lines(
		f,
		unlogged(f, "Readme"),
		unlogged(f, "Readme"),
		unlogged(f, "Rye bread"),
		unlogged(f, "Stub"),
		unlogged(f, "Twin"),
		"`Cellar/Twin.md`: deleted in a commit since the last night.",
		"`Kitchen/Pear.md`: deleted in a commit since the last night.",
		"`Kitchen/Readme.md`: deleted in a commit since the last night.",
		"`Kitchen/Twin.md`: deleted in a commit since the last night.",
	)
}

@(test)
leftovers_lists_a_lost_stub_beside_a_new_one :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	STUB :: "---\ntype: note\ncreated: 2026-12-18\ndescription: \"%s\"\n---\n\n# %s\n\n## What it is\n\n## Where it is from\n\n## Links\n"
	aged(f, "Kitchen/Rye.md", fmt.aprintf(STUB, "A grain for dark bread.", "Rye", allocator = f.a), 48)
	commit_all(f, NOW - 48 * HOUR)
	remove(f, "Kitchen/Rye.md")
	aged(f, "Garden/Shears.md", fmt.aprintf(STUB, "They cut the hedge.", "Shears", allocator = f.a), 10)
	commit_all(f, NOW - 10 * HOUR)
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_lines(f, unlogged(f, "Shears"), "`Kitchen/Rye.md`: deleted in a commit since the last night.")
}

@(test)
leftovers_lists_no_deletion_where_programs_clean_up :: proc(t: ^testing.T) {
	f := left_fixture(t, {"unlisted", `["Reports"]`})
	defer fixture_destroy(f)
	by_commit := []string{"Topics/Tools.md", "Reports/Week.md", "Kitchen/List.md", "Log/Log 2026-12-01 – kitchen.md"}
	by_hand := []string{"Topics/Plants.md", "Reports/Day.md", "Kitchen/Stock.md", "Log/Log 2026-12-02 – kitchen.md"}
	for paths in ([][]string{by_commit, by_hand}) {
		for path in paths {
			front := "generated: made-up-tool\n" if strings.has_prefix(path, "Kitchen/") else ""
			aged(f, path, fmt.aprintf("---\ntype: note\n%s---\n\n%s\n", front, path, allocator = f.a), 48)
		}
	}
	commit_all(f, NOW - 48 * HOUR)
	remove(f, ..by_commit)
	commit_all(f, NOW - 10 * HOUR)
	remove(f, ..by_hand)
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_lines(
		f,
		"`Log/Log 2026-12-02 – kitchen.md`: deleted, and no commit says so.",
		"`Log/Log 2026-12-01 – kitchen.md`: deleted in a commit since the last night.",
	)
}

@(test)
leftovers_leaves_out_what_git_would_refuse :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Cellar/Wine.md", "Wine.\n", 48)
	aged(f, "Attic/Box.md", "A box.\n", 48)
	commit_all(f, NOW - 48 * HOUR)
	aged(f, "Attic/Box.md", "Two boxes.\n")
	git(f, NOW, "add", "Attic/Box.md")
	// Git takes its word for the work tree, so the status shows no deletion.
	git(f, NOW, "update-index", "--skip-worktree", "Attic/Box.md")
	for folder in ([]string{"Cellar", "Attic"}) {
		expect_no_err(f, os.rename(in_vault(f, folder), join(f, folder)), "move a folder out")
		expect_no_err(f, os.symlink(join(f, folder), in_vault(f, folder)), "put a link in its place")
	}
	aged(f, "Kitchen/Oats.md", "Oats.\n")
	posix.chmod(strings.clone_to_cstring(in_vault(f, "Kitchen/Oats.md"), f.a), {})
	aged(f, "Kitchen/Zest.md", "Zest.\n")
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_left(f, "Kitchen/Zest.md")
	got := log_note(f)
	expect_has(f, got, "`Cellar/Wine.md`: deleted, and no commit says so.")
	expect_has(f, got, "Warning: `Attic/Box.md` is left out of the commit: Attic is not a directory.")
	expect_has(f, got, "Warning: `Kitchen/Oats.md` is left out of the commit: permission denied.")
}

@(test)
leftovers_leaves_out_and_lists_a_big_file :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	for size, i in ([]int{20 * 1024 * 1024, 20 * 1024 * 1024 + 1}) {
		path := fmt.aprintf("Files/Scan %d.pdf", i, allocator = f.a)
		big_file(f, path, size)
	}
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_left(f, "Files/Scan 0.pdf")
	BIG :: "`Files/Scan 1.pdf`: left out of the commit, its 20.1 MiB are more than 20."
	expect_lines(f, BIG)
	// Once is enough.
	testing.expect_value(t, night(f, hours = 1).code, 0)
	expect_lines(f, BIG)
}

@(test)
leftovers_finds_the_refused_file_among_many :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	recipes(f, 201)
	write_file(f, join(f, "commit-refuse"), "Recipe 007")
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	files := taken(f, "Recipe 007")
	testing.expect_value(t, len(files), 200)
	for path, times in files {
		testing.expectf(t, times == 1, "%s is committed %d times", path, times)
	}
	expect_has(f, r.out, "committed 200 files without a commit")
	expect_has(f, log_note(f), "Warning: `Kitchen/Recipe 007.md` is left out of the commit: ")
	expect_has(f, log_note(f), unlogged(f, "Recipe 000"))
	testing.expect(t, !strings.contains(log_note(f), "[[Recipe 007]]"))
	calls := len(left_calls(f))
	testing.expectf(t, calls < 30, "it needs %d calls", calls)
}

@(test)
leftovers_gives_up_on_a_batch_in_which_every_file_is_refused :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	recipes(f, 64)
	commit_marker(f, "commit-fail")
	r := night(f)
	testing.expect_value(t, r.code, 1)
	testing.expect_value(t, len(left_calls(f)), 32)
	expect_has(f, r.err, "step leftovers failed: ")
	expect_has(f, log_note(f), "exited with status 1, and after 32 calls 64 files are left for the next night.")
}

@(test)
leftovers_commits_the_rest_when_git_refuses_a_file :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Box.md", "A box.\n", 48)
	aged(f, ".gitattributes", "Kitchen/Fig.md filter=broken\n", 48)
	commit_all(f, NOW - 48 * HOUR)
	git(f, NOW, "config", "filter.broken.clean", "false")
	git(f, NOW, "config", "filter.broken.required", "true")
	real_commits(f, "Sage")
	aged(f, "Kitchen/Box.md", "Two boxes.\n")
	git(f, NOW, "add", "Kitchen/Box.md")
	git(f, NOW, "update-index", "--skip-worktree", "Kitchen/Box.md")
	aged(f, "Kitchen/Box.md", "Three boxes.\n")
	for name in ([]string{"Fig", "Rye", "Sage", "Zest"}) {
		aged(f, strings.concatenate({"Kitchen/", name, ".md"}, f.a), "New.\n")
	}
	aged(f, "Kitchen/Bread.md", "The dough rests three times.\n")
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	for name in ([]string{"Box", "Fig", "Sage"}) {
		expect_has(f, log_note(f), fmt.aprintf("Warning: `Kitchen/%s.md` is left out of the commit: ", name, allocator = f.a))
	}
	testing.expect_value(t, git(f, NOW, "status", "--porcelain", "-uall"), "M  Kitchen/Box.md\nA  Kitchen/Sage.md\n?? Kitchen/Fig.md")
	testing.expect_value(t, git(f, NOW, "show", ":Kitchen/Box.md"), "Two boxes.")
	testing.expect_value(t, git(f, NOW, "ls-files", "-v", "Kitchen/Box.md"), "S Kitchen/Box.md")
	testing.expect_value(t, git(f, NOW, "show", "HEAD:Kitchen/Bread.md"), "The dough rests three times.")
}

// A refused commit leaves its files staged. Edited since or not, each is
// committed once nothing refuses it, as it is in the work tree.
@(test)
leftovers_finds_a_refused_file_again :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	real_commits(f, "Bread", "Fig", "Sage")
	aged(f, "Kitchen/Bread.md", "The dough rests three times.\n")
	for name in ([]string{"Fig", "Rye", "Sage"}) {
		aged(f, strings.concatenate({"Kitchen/", name, ".md"}, f.a), "New.\n")
	}
	REFUSED :: "`Kitchen/Sage.md`: its commit was refused, and what git staged of it stays staged."
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_has(f, log_note(f), "Warning: `Kitchen/Sage.md` is left out of the commit: ")
	expect_has(f, log_note(f), " exited with status 1, and what git staged of it stays staged.")
	expect_has(f, log_note(f), REFUSED)
	testing.expect_value(t, git(f, NOW, "status", "--porcelain", "-uall"), "M  Kitchen/Bread.md\nA  Kitchen/Fig.md\nA  Kitchen/Sage.md")
	// Someone goes on with two. Only the third is refused again.
	aged(f, "Kitchen/Bread.md", "The dough rests four times.\n")
	aged(f, "Kitchen/Fig.md", "New, and more.\n")
	real_commits(f, "Sage")
	SECOND :: "2026-12-20"
	r = night(f, hours = 24, day = SECOND)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	testing.expect_value(t, git(f, NOW, "status", "--porcelain", "-uall"), "A  Kitchen/Sage.md")
	testing.expect_value(t, git(f, NOW, "show", "HEAD:Kitchen/Bread.md"), "The dough rests four times.")
	testing.expect_value(t, git(f, NOW, "show", "HEAD:Kitchen/Fig.md"), "New, and more.")
	got := log_note(f, SECOND)
	expect_has(f, got, "Warning: `Kitchen/Sage.md` is left out of the commit: ")
	expect_has(f, got, unlogged(f, "Bread"))
	expect_has(f, got, unlogged(f, "Fig"))
	for name in ([]string{"`Kitchen/Bread.md`", "`Kitchen/Fig.md`", REFUSED}) {
		testing.expectf(t, !strings.contains(got, name), "the log note names %s:\n%s", name, got)
	}
	// Nothing refuses it any more.
	real_commits(f)
	r = night(f, hours = 48, day = "2026-12-21")
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	testing.expect_value(t, git(f, NOW, "status", "--porcelain", "-uall"), "")
	// Every commit that holds it, with all of its files.
	testing.expect_value(t, git(f, NOW, "log", "--format=", "--name-only", "--full-diff", "--", "Kitchen/Sage.md"), "Kitchen/Sage.md")
}

@(test)
leftovers_leaves_out_a_file_that_changes_meanwhile :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	recipes(f, 202)
	// Someone opens the last one again while the first ones are being committed.
	write_file(f, join(f, "commit-edit"), in_vault(f, "Kitchen/Recipe 201.md"))
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	calls := left_calls(f)
	testing.expect(t, len(calls) > 1)
	for call in calls {
		testing.expect(t, len(call) <= wiki.COMMIT_PATHS)
	}
	files := taken(f)
	testing.expect_value(t, len(files), 201)
	testing.expect(t, "Kitchen/Recipe 201.md" not_in files)
}

@(test)
leftovers_leaves_the_nights_own_files_to_its_own_commit :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	config(f)
	make_dirs(f, f.vault, "Garden")
	aged(f, "Index.md", "An old index.\n")
	aged(f, "Kitchen/Rye.md", "Rye.\n")
	make_dir(f, f.state)
	list_uncommitted(f, "Index.md")
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_left(f, "Kitchen/Rye.md")
	calls := commit_calls(f)
	if testing.expect_value(t, len(calls), 2) {
		testing.expect(t, has(calls[1], "Index.md") && has(calls[1], log_path(f)))
	}
}

@(test)
leftovers_names_changed_notes_that_no_log_line_links :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Old.md", "Committed before the last day.\n", 30)
	commit_all(f, NOW - 30 * HOUR)
	aged(f, "Kitchen/Rye.md", "By a commit.\n", 10)
	for name in ([]string{"Oats", "Spelt", "Barley", "Millet"}) {
		aged(f, strings.concatenate({"Kitchen/", name, ".md"}, f.a), "By a commit, with a line.\n", 10)
	}
	aged(f, "Garden/Spelt.md", "Another note of that name.\n", 10)
	aged(f, "Kitchen/Corn.md", "Its line is old.\n", 10)
	aged(f, "Log/Log 2026-12-10 – kitchen.md", "- 09:00 [[Corn]]: long ago. Source: me.\n", 10)
	aged(
		f,
		"Log/Log 2026-12-18 – kitchen.md",
		"---\ntype: log\n---\n\n- 09:00 [[oats#Porridge|the oats]] and [[Kitchen/Spelt]]: new.\n  And [[Barley.md]]. Source: me.\n- 03:30 [[Rye]]: written. Source: ravnix-wiki (index).\n- 10:00 a table's [[Millet\\|millet]]. Source: me.\n",
		10,
	)
	commit_all(f, NOW - 10 * HOUR)
	aged(f, "Kitchen/Wheat.md", "Without a commit.\n")
	aged(f, "Kitchen/Fresh.md", "Too young for one.\n", 1)
	aged(f, "Kitchen/Plan.canvas", "{}\n")
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_left(f, "Kitchen/Plan.canvas", "Kitchen/Wheat.md")
	expect_lines(f, unlogged(f, "Spelt"), unlogged(f, "Corn"), unlogged(f, "Rye"), unlogged(f, "Wheat"))
}

@(test)
leftovers_leaves_generated_notes_off_its_list :: proc(t: ^testing.T) {
	f := left_fixture(t, {"unlisted", `["Reports", "Kitchen/auto"]`})
	defer fixture_destroy(f)
	facts :: "Kept by hand.\n\n<!-- facts:begin -->\n%s\n<!-- facts:end -->\n\nMore by hand.%s\n"
	aged(f, "Garden/Tap.md", fmt.aprintf(facts, "Pressure: 2", "", allocator = f.a), 48)
	aged(f, "Garden/Pump.md", fmt.aprintf(facts, "Pressure: 2", "", allocator = f.a), 48)
	aged(f, "Garden/Garden.md", "The garden.\n", 48)
	commit_all(f, NOW - 48 * HOUR)
	aged(f, "Garden/Tap.md", fmt.aprintf(facts, "Pressure: 3", "", allocator = f.a))
	aged(f, "Garden/Pump.md", fmt.aprintf(facts, "Pressure: 3", " And more.", allocator = f.a))
	aged(f, "Garden/Garden.md", strings.concatenate({"The garden.\n\n", block(f, 0), "\n"}, f.a))
	aged(f, "Index.md", "Generated.\n")
	aged(f, "Topics/Tools.md", "Generated.\n")
	aged(f, "Log/Log 2026-12-18 – kitchen.md", "- 09:00 nothing. Source: me.\n")
	aged(f, "Reports/Week.md", "Generated.\n")
	aged(f, "Kitchen/auto/Stock.md", "Generated.\n")
	aged(f, "Kitchen/automatic.md", "By hand.\n")
	note(f, "Kitchen/List.md", "generated: made-up-tool")
	aged(f, "Kitchen/List.md", text_of(f, "Kitchen/List.md"))
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	calls := left_calls(f)
	if testing.expect_value(t, len(calls), 1) {
		testing.expect_value(t, len(calls[0]), 10)
	}
	expect_lines(f, unlogged(f, "Pump"), unlogged(f, "automatic"))
}

@(test)
leftovers_lists_thirty_and_counts_the_rest :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	want := make([dynamic]string, f.a)
	for i in 0 ..< 33 {
		name := fmt.aprintf("Recipe %02d", i, allocator = f.a)
		aged(f, strings.concatenate({"Kitchen/", name, ".md"}, f.a), "A recipe.\n")
		if i < 30 {
			append(&want, unlogged(f, name))
		}
	}
	append(&want, "and 3 more.")
	testing.expect_value(t, night(f).code, 0)
	expect_lines(f, ..want[:])
	// Nothing twice, not even from those it only counted.
	testing.expect_value(t, night(f).code, 0)
	expect_lines(f, ..want[:])
}

@(test)
leftovers_tells_nothing_twice :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Rye.md", "Rye.\n")
	aged(f, "Kitchen/Oats.md", "Oats.\n")
	testing.expect_value(t, night(f).code, 0)
	expect_lines(f, unlogged(f, "Oats"), unlogged(f, "Rye"))
	// The commit waited in the queue until now.
	commit_all(f, NOW + HOUR)
	testing.expect_value(t, night(f, hours = 2).code, 0)
	expect_lines(f, unlogged(f, "Oats"), unlogged(f, "Rye"))
	// The next night has only what is new since.
	aged(f, "Kitchen/Rye.md", "Rye, and more.\n", -10)
	NEXT :: "2026-12-20"
	r := night(f, hours = 24, day = NEXT)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_lines(f, unlogged(f, "Rye"), day = NEXT)
}

@(test)
leftovers_tells_nothing_twice_of_a_file_that_is_only_touched :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Oats.md", "Oats.\n")
	aged(f, "Kitchen/Rye.md", "Rye.\n")
	write_file(f, join(f, "commit-refuse"), "Oats")
	big_file(f, "Files/Scan.pdf", 21 * 1024 * 1024)
	testing.expect_value(t, night(f).code, 0)
	lines := []string {
		unlogged(f, "Rye"),
		"`Kitchen/Oats.md`: its commit was refused, and what git staged of it stays staged.",
		"`Files/Scan.pdf`: left out of the commit, its 21.0 MiB are more than 20.",
	}
	for told in lines {
		expect_has(f, log_note(f), told)
	}
	// The commit still waits, and the next night finds them too young. The one
	// after tries them again, and the refused file gets its warning once more.
	for path in ([]string{"Files/Scan.pdf", "Kitchen/Oats.md", "Kitchen/Rye.md"}) {
		touch(f, path, -20)
	}
	for day, i in ([]string{"2026-12-20", "2026-12-21"}) {
		r := night(f, hours = 24 * (i + 1), day = day)
		testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
		for told in lines {
			testing.expectf(t, !strings.contains(log_note(f, day), told), "%s tells again: %s", day, told)
		}
	}
}

@(test)
leftovers_goes_back_a_day_when_its_state_is_no_use :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Rye.md", "Rye.\n", 10)
	commit_all(f, NOW - 10 * HOUR)
	make_dir(f, f.state)
	for wrong in ([]string {
			"nonsense\n",
			"2026-12-18 03:30\n0123456789012345678901234567890123456789\n",
			"2027-01-18 03:30\n-\n",
			"2026-12-18 03:30\n-\nno mark\n",
		}) {
		_ = os.remove(log_abs(f))
		write_file(f, join(f, "state", "leftovers-from"), wrong)
		r := night(f)
		testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
		expect_has(f, r.err, "leftovers-from counts as missing: ")
		expect_lines(f, unlogged(f, "Rye"))
	}
}

@(test)
leftovers_works_before_the_first_commit :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	left_config(f)
	git(f, NOW, "init", "-q")
	aged(f, "Kitchen/Rye.md", "Rye.\n")
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_left(f, "Kitchen/Rye.md")
	expect_lines(f, unlogged(f, "Rye"))
	commit_all(f, NOW + HOUR)
	testing.expect_value(t, night(f, hours = 2).code, 0)
	expect_lines(f, unlogged(f, "Rye"))
}

@(test)
leftovers_without_git_or_a_repository_harms_no_other_step :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Rye.md", "Rye.\n")
	t_index_text = "index\n"
	steps := []wiki.Step{index_step(), {name = "leftovers", run = wiki.commit_leftovers}}
	expect_told :: proc(f: ^Fixture, steps: []wiki.Step, reason: string) {
		_ = os.remove(log_abs(f))
		_ = os.remove(in_vault(f, "Index.md"))
		r := run(f, steps, "--leftovers", join(f, "leftovers.json"), "run")
		testing.expect_value(f.t, r.code, 1)
		expect_has(f, r.err, reason)
		expect_has(f, log_note(f), "[[Index]]: written. step leftovers failed: ")
		expect_has(f, log_note(f), reason)
		expect_text(f, "Index.md", "index\n")
		calls := commit_calls(f)
		testing.expect(f.t, len(calls) > 0 && has(calls[len(calls) - 1], "Index.md"))
		expect_left(f)
	}
	left_config(f)
	expect_told(f, steps, "git does not answer in the vault: git exited with status 128")
	git(f, NOW, "init", "-q")
	left_config(f, {"git", quoted(f, join(f, "no-git"))})
	expect_told(f, steps, "git does not answer in the vault: cannot start git")
	// The vault is a folder of a repository, whose paths are not the vault's.
	expect_no_err(f, os.rename(in_vault(f, ".git"), join(f, ".git")), "move the repository up")
	left_config(f)
	expect_told(f, steps, "the vault is not the top of its git repository")
}

@(test)
leftovers_fails_when_the_commit_does :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Rye.md", "Rye.\n")
	commit_marker(f, "commit-fail")
	r := night(f)
	testing.expect_value(t, r.code, 1)
	expect_has(f, r.err, "step leftovers failed: ")
	testing.expect(t, !strings.contains(log_note(f), "[[Rye]]"))
	expect_no_err(f, os.remove(join(f, "commit-fail")), "mend the commit program")
	testing.expect_value(t, night(f).code, 0)
	expect_has(f, log_note(f), unlogged(f, "Rye"))
}

@(test)
leftovers_forgets_nothing_when_the_commit_fails :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Oats.md", "Oats.\n")
	testing.expect_value(t, night(f).code, 0)
	expect_lines(f, unlogged(f, "Oats"))
	// A note with a line in the log, and a night in which no commit works.
	aged(f, "Kitchen/Rye.md", "Rye.\n", -1)
	aged(f, "Log/Log 2026-12-18 – kitchen.md", "- 09:00 [[Rye]]: new. Source: me.\n", -1)
	commit_marker(f, "commit-fail")
	testing.expect_value(t, night(f, hours = 24, day = "2026-12-20").code, 1)
	expect_no_err(f, os.remove(join(f, "commit-fail")), "mend the commit program")
	NEXT :: "2026-12-21"
	r := night(f, hours = 48, day = NEXT)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_lines(f, day = NEXT)
}

@(test)
leftovers_looks_back_a_week_at_most_when_every_commit_fails :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Rye.md", "Rye.\n", 48)
	aged(f, "Log/Log 2026-12-18 – kitchen.md", "- 09:00 [[Rye]]: new. Source: me.\n", 40)
	commit_all(f, NOW - 40 * HOUR)
	aged(f, "Kitchen/Oats.md", "Oats.\n")
	commit_marker(f, "commit-fail")
	for i in 0 ..< 9 {
		day := fmt.aprintf("2026-12-%d", 19 + i, allocator = f.a)
		testing.expect_value(t, night(f, hours = 24 * i, day = day).code, 1)
	}
	expect_no_err(f, os.remove(join(f, "commit-fail")), "mend the commit program")
	aged(f, "Kitchen/Rye.md", "Rye, and more.\n", -9 * 24)
	LAST :: "2026-12-29"
	r := night(f, hours = 24 * 10, day = LAST)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_lines(f, unlogged(f, "Oats"), unlogged(f, "Rye"), day = LAST)
}

@(test)
leftovers_tells_a_second_loss_while_every_commit_fails :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Oats.md", "Oats.\n")
	commit_marker(f, "commit-fail")
	LOST :: "`Kitchen/Bread.md`: deleted, and no commit says so."
	remove(f, "Kitchen/Bread.md")
	testing.expect_value(t, night(f).code, 1)
	expect_has(f, log_note(f), LOST)
	git(f, NOW, "checkout", "-q", "--", "Kitchen/Bread.md")
	testing.expect_value(t, night(f, hours = 24, day = "2026-12-20").code, 1)
	remove(f, "Kitchen/Bread.md")
	testing.expect_value(t, night(f, hours = 48, day = "2026-12-21").code, 1)
	expect_has(f, log_note(f, "2026-12-21"), LOST)
}

@(test)
leftovers_waits_with_its_list_while_the_log_has_a_conflicted_copy :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Rye.md", "Rye.\n")
	copy_path := "Log/Log 2026-12-19 – night (conflicted copy 2026-12-19 010203).md"
	aged(f, copy_path, "- 01:00 x\n", 1)
	r := night(f)
	testing.expect_value(t, r.code, 1)
	expect_left(f, "Kitchen/Rye.md")
	testing.expect_value(t, log_note(f), "")
	expect_no_err(f, os.remove(in_vault(f, copy_path)), "merge the copy")
	testing.expect_value(t, night(f).code, 0)
	expect_lines(f, unlogged(f, "Rye"))
}

@(test)
leftovers_dry_run_changes_nothing :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/Rye.md", "Rye.\n")
	r := night(f, "--dry-run")
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_left(f)
	expect_has(f, r.out, "would commit `Kitchen/Rye.md`\n")
	expect_has(f, r.out, "would log: 03:30 [[Rye]]: changed, and no log line names it.")
	expect_lines(f, "dry run, nothing to write.")
	testing.expect(t, !os.exists(join(f, "state", "leftovers-from")))
}

@(test)
leftovers_takes_names_apart_and_never_breaks_a_link :: proc(t: ^testing.T) {
	f := left_fixture(t)
	defer fixture_destroy(f)
	aged(f, "Kitchen/ -> odd \"name\".md", "Odd.\n")
	aged(f, "Kitchen/Rye [old].md", "Odd.\n")
	aged(f, "Kitchen/Two\nlines.md", "No commit takes it.\n")
	aged(f, "Kitchen/Zest.md", "Zest.\n")
	r := night(f)
	testing.expectf(t, r.code == 0, "it exits %d: %s", r.code, r.err)
	expect_left(f, "Kitchen/ -> odd \"name\".md", "Kitchen/Rye [old].md", "Kitchen/Zest.md")
	expect_has(f, log_note(f), "`Kitchen/Rye old.md`: changed, and no log line names it.")
	expect_has(f, log_note(f), "Warning: no commit takes a file with this name: `Kitchen/Two lines.md`.")
}
