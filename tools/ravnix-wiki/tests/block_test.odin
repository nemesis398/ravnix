// put_block and what it refuses, the configuration, and hubs on the list of
// uncommitted files.
package ravnix_wiki_tests

import "core:os"
import "core:strings"
import "core:testing"
import wiki ".."

BEGIN :: "<!-- wiki-notes:begin -->"
END :: "<!-- wiki-notes:end -->"
NEW :: BEGIN + "\n> new\n" + END
ONE_AREA :: `{"areas": ["Garden"], "closed": ["Garden/Shut"], "counted": []}`

@(thread_local)
t_block_path: string
@(thread_local)
t_block: string

step_block :: proc(r: ^wiki.Run) -> string {
	was, why := wiki.look(r, t_block_path)
	if why != "" {
		return why
	}
	return wiki.put_block(r, t_block_path, t_block, was)
}

step_block_blind :: proc(r: ^wiki.Run) -> string {
	return wiki.put_block(r, t_block_path, t_block, nil)
}

step_block_late :: proc(r: ^wiki.Run) -> string {
	was, why := wiki.look(r, t_block_path)
	if why != "" {
		return why
	}
	_ = os.write_entire_file(t_edit_path, "a person's line\n")
	return wiki.put_block(r, t_block_path, t_block, was)
}

// a_hub is a fixture with one hub that holds text.
a_hub :: proc(t: ^testing.T, text: string) -> ^Fixture {
	f := fixture(t)
	config(f, ONE_AREA)
	raw(f, "Garden/Garden.md", text)
	make_dir(f, in_vault(f, "Garden/Shut"))
	t_block_path = "Garden/Garden.md"
	t_block = NEW
	return f
}

@(test)
a_block_replaces_only_what_is_between_the_markers :: proc(t: ^testing.T) {
	Case :: struct {
		text, want: string,
	}
	cases := []Case {
		{"Text.\n", "Text.\n\n" + NEW + "\n"},
		{"Text.", "Text.\n\n" + NEW + "\n"},
		{"Text.\n\n", "Text.\n\n" + NEW + "\n"},
		{"Text.\r\n\r\n", "Text.\r\n\r\n" + NEW + "\n"},
		{"Text.\r\n", "Text.\r\n\n" + NEW + "\n"},
		{"Text.\n\n\n\n", "Text.\n\n\n\n" + NEW + "\n"},
		{"", NEW + "\n"},
		{BEGIN + "\n> old\n" + END, NEW},
		{BEGIN + "\n" + END + "\n", NEW + "\n"},
		{"One.\r\n" + BEGIN + "  \r\n> old\r\n" + END + " \r\nTwo.\r\n", "One.\r\n" + NEW + " \r\nTwo.\r\n"},
		{"One.\n" + BEGIN + "\n> old\n" + END + "\n\nTwo, no newline", "One.\n" + NEW + "\n\nTwo, no newline"},
		// A marker inside a line, or indented, is a person's text.
		{"See `" + BEGIN + "`.\n", "See `" + BEGIN + "`.\n\n" + NEW + "\n"},
		{"1. ```md\n   " + BEGIN + "\n   x\n   " + END + "\n   ```\n", "1. ```md\n   " + BEGIN + "\n   x\n   " + END + "\n   ```\n\n" + NEW + "\n"},
		// Code around the block changes nothing, closed or not.
		{"1. ```sh\n   x\n   ```\n" + BEGIN + "\n> old\n" + END + "\n```sh\ny\n```\n", "1. ```sh\n   x\n   ```\n" + NEW + "\n```sh\ny\n```\n"},
		{"```\nnever closed\n", "```\nnever closed\n\n" + NEW + "\n"},
		{"```\nnever closed\n" + BEGIN + "\n" + END + "\n", "```\nnever closed\n" + NEW + "\n"},
	}
	for c in cases {
		f := a_hub(t, c.text)
		defer fixture_destroy(f)
		steps := []wiki.Step{{name = "block", run = step_block}}
		r := run(f, steps, "run")
		testing.expectf(t, r.code == 0, "%q: run exits 0: %s", c.text, r.err)
		got := text_of(f, "Garden/Garden.md")
		testing.expectf(t, got == c.want, "%q became %q, not %q", c.text, got, c.want)
		r = run(f, steps, "run")
		testing.expectf(t, r.out == "nothing to write\n", "%q: the second run writes nothing: %s", c.text, r.out)
	}
}

@(test)
a_note_with_broken_markers_is_refused :: proc(t: ^testing.T) {
	PAIR :: BEGIN + "\n> old\n" + END + "\n"
	cases := []string {
		"Text.\n" + BEGIN + "\n",
		"Text.\n" + END + "\n",
		"Text.\n" + BEGIN + "\n> old\n " + END + "\n",
		END + "\nText.\n" + BEGIN + "\n",
		PAIR + "Text.\n" + PAIR,
		BEGIN + "\n" + PAIR,
		PAIR + END + "\n",
		PAIR + BEGIN,
		"---\nexcalidraw-plugin: parsed\n---\nText.\n",
		"---\r\nexcalidraw-plugin: parsed\r\n---\r\n" + PAIR,
		// Someone wrote between the markers, or explains them.
		"Text.\n" + BEGIN + "\n> old\nmy own line\n" + END + "\n",
		"1. ```sh\n   x\n   ```\n\n```\n" + BEGIN + "\nan example\n" + END + "\n```\n",
		"```\n" + BEGIN + "\n> an example\n" + END + "\n```\n" + PAIR,
	}
	for text in cases {
		f := a_hub(t, text)
		defer fixture_destroy(f)
		r := run(f, {{name = "block", run = step_block}}, "run")
		testing.expectf(t, r.code == 1, "%q is refused", text)
		expect_text(f, "Garden/Garden.md", text)
		testing.expect(t, strings.contains(log_note(f), "step block failed: Garden/Garden.md: "))
	}
}

@(test)
a_block_that_would_not_stay_between_its_markers_is_refused :: proc(t: ^testing.T) {
	cases := []string {
		"",
		"new",
		BEGIN + "\nnew\n",
		"new\n" + END,
		END + "\n" + BEGIN,
		"text\n" + NEW,
		NEW + "\ntext",
		NEW + " text",
		NEW + "\n" + NEW,
		BEGIN + "\n" + END + "\nnew\n" + END,
		BEGIN + "\n" + BEGIN + "\n" + END,
		BEGIN + "\n```\n" + END + "\n```\n" + END,
		BEGIN + "\nnew\n" + END,
		BEGIN + " " + END,
	}
	texts := []string{"Text.\n", "One.\n" + BEGIN + "\n> old\n" + END + "\nTwo.\n"}
	for bad in cases {
		for text in texts {
			f := a_hub(t, text)
			defer fixture_destroy(f)
			t_block = bad
			r := run(f, {{name = "block", run = step_block}}, "run")
			testing.expectf(t, r.code == 1, "the block %q is refused", bad)
			expect_text(f, "Garden/Garden.md", text)
		}
	}
}

@(test)
a_block_goes_only_into_an_open_hub_that_exists :: proc(t: ^testing.T) {
	paths := []string {
		"Index.md",
		"Topics/Garden.md",
		"Garden.md",
		"Garden/Rake.md",
		"Garden/Beds/Garden.md",
		"Kitchen/Kitchen.md",
		"Garden/Shut/Shut.md",
		"Garden/Shut/Below/Below.md",
		"Garden/archive/archive.md",
		"Garden/archive/Beds/Beds.md",
		"Garden/.x/.x.md",
		"Garden/../Garden/Garden.md",
		"Garden//Garden.md",
		"/Garden/Garden.md",
		"Garden/Linked/Linked.md",
		"Garden/Missing/Missing.md",
		"Garden/Be\nds/Be\nds.md",
		"Garden/B#/B#.md",
	}
	for path in paths {
		for blind in ([]bool{false, true}) {
			f := a_hub(t, "Text.\n")
			defer fixture_destroy(f)
			for p in ([]string{"Index.md", "Topics/Garden.md", "Garden.md", "Garden/Rake.md", "Garden/Beds/Garden.md",
				"Kitchen/Kitchen.md", "Garden/Shut/Shut.md", "Garden/Shut/Below/Below.md", "Garden/archive/archive.md",
				"Garden/archive/Beds/Beds.md", "Garden/.x/.x.md", "Garden/Be\nds/Be\nds.md", "Garden/B#/B#.md"}) {
				raw(f, p, "Text.\n")
			}
			make_dir(f, f.outside)
			write_file(f, join(f, "outside", "Linked.md"), "Text.\n")
			testing.expect_value(t, os.symlink(f.outside, in_vault(f, "Garden/Linked")), nil)
			before := snapshot_tree(f, f.dir)
			t_block_path = path
			r := run(f, {{name = "block", run = step_block_blind if blind else step_block}}, "run")
			testing.expectf(t, r.code == 1, "%q is refused", path)
			after := snapshot_tree(f, f.dir)
			for name, entry in before {
				testing.expectf(t, after[name].content == entry.content, "%q changed %q", path, name)
			}
			testing.expectf(t, !os.exists(in_vault(f, "Garden/Missing")), "%q makes nothing", path)
		}
	}
}

@(test)
a_folder_above_a_hub_may_be_no_link :: proc(t: ^testing.T) {
	f := a_hub(t, "Text.\n")
	defer fixture_destroy(f)
	make_dirs(f, f.dir, "outside", "Beds")
	target := join(f, "outside", "Beds", "Beds.md")
	write_file(f, target, "Text.\n")
	testing.expect_value(t, os.symlink(f.outside, in_vault(f, "Garden/Linked")), nil)
	t_block_path = "Garden/Linked/Beds/Beds.md"
	r := run(f, {{name = "block", run = step_block}}, "run")
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.contains(r.err, "Linked is"))
	testing.expect_value(t, read_file(f, target), "Text.\n")
}

@(test)
an_edit_in_a_hub_between_read_and_write_is_kept :: proc(t: ^testing.T) {
	f := a_hub(t, "Text.\n")
	defer fixture_destroy(f)
	t_edit_path = in_vault(f, "Garden/Garden.md")
	r := run(f, {{name = "block", run = step_block_late}}, "run")
	testing.expect_value(t, r.code, 1)
	expect_text(f, "Garden/Garden.md", "a person's line\n")
	testing.expect(t, strings.contains(r.err, "Garden/Garden.md changed since the step read it"))

	// A step that never looked knows nothing about the note either.
	r = run(f, {{name = "block", run = step_block_blind}}, "run")
	testing.expect_value(t, r.code, 1)
	expect_text(f, "Garden/Garden.md", "a person's line\n")
}

@(test)
put_takes_no_hub :: proc(t: ^testing.T) {
	f := a_hub(t, "Text.\n")
	defer fixture_destroy(f)
	t_put_path = "Garden/Garden.md"
	t_put_text = "generated\n"
	r := run(f, {{name = "put", run = step_put}}, "run")
	testing.expect_value(t, r.code, 1)
	expect_text(f, "Garden/Garden.md", "Text.\n")
}

@(test)
a_wrong_configuration_stops_both_steps :: proc(t: ^testing.T) {
	cases := []string {
		"",
		"{",
		"[]",
		"{}",
		ONE_AREA + "x",
		`{"areas": ["Garden"], "closed": [], "counted": [], "close": []}`,
		`{"areas": ["Garden"], "counted": []}`,
		`{"areas": [], "closed": [], "counted": []}`,
		`{"areas": "Garden", "closed": [], "counted": []}`,
		`{"areas": ["Garden", 1], "closed": [], "counted": []}`,
		`{"areas": ["Garden", "Garden"], "closed": [], "counted": []}`,
		`{"areas": ["Garden/Beds"], "closed": [], "counted": []}`,
		`{"areas": [""], "closed": [], "counted": []}`,
		`{"areas": [".."], "closed": [], "counted": []}`,
		`{"areas": [".obsidian"], "closed": [], "counted": []}`,
		`{"areas": ["Garden", "Topics"], "closed": [], "counted": []}`,
		`{"areas": ["Log"], "closed": [], "counted": []}`,
		`{"areas": ["Garden", "archive"], "closed": [], "counted": []}`,
		`{"areas": ["Garden", "reports"], "closed": [], "counted": []}`,
		`{"areas": ["Garden"], "closed": ["Garden"], "counted": []}`,
		`{"areas": ["Garden"], "closed": ["Kitchen/Shut"], "counted": []}`,
		`{"areas": ["Garden"], "closed": ["Garden/Shut/"], "counted": []}`,
		`{"areas": ["Garden"], "closed": ["Garden/../Shut"], "counted": []}`,
		`{"areas": ["Garden"], "closed": [null], "counted": []}`,
		`{"areas": ["Garden"], "closed": [], "counted": ["a"]}`,
		`{"areas": ["Garden"], "closed": [], "counted": [{"type": "a", "one": "a"}]}`,
		`{"areas": ["Garden"], "closed": [], "counted": [{"type": "a", "one": "a", "many": "b", "few": "c"}]}`,
		`{"areas": ["Garden"], "closed": [], "counted": [{"type": "a", "one": "", "many": "b"}]}`,
		`{"areas": ["Garden"], "closed": [], "counted": [{"type": "a", "one": "a", "many": "b\nc"}]}`,
		`{"areas": ["Garden"], "closed": [], "counted": [{"type": "a", "one": "a", "many": "b"}, {"type": "a", "one": "a", "many": "b"}]}`,
	}
	for text in cases {
		f := a_hub(t, "---\ndescription: All.\n---\n")
		defer fixture_destroy(f)
		config(f, text)
		if text == "" {
			testing.expect_value(t, os.remove(in_vault(f, ".ravnix-wiki.json")), nil)
		}
		before := snapshot_tree(f, f.vault)
		r := run_steps(f)
		testing.expectf(t, r.code == 1, "%s is refused", text)
		testing.expectf(t, strings.contains(r.err, "step index failed: "), "%s: %s", text, r.err)
		testing.expectf(t, strings.contains(r.err, "step hubs failed: "), "%s: %s", text, r.err)
		testing.expectf(t, strings.contains(r.err, ".ravnix-wiki.json"), "%s: %s", text, r.err)
		expect_snapshots_equal(t, before, without_log(f, snapshot_tree(f, f.vault)))
	}
}

@(test)
a_hub_a_killed_run_left_is_committed_by_the_next :: proc(t: ^testing.T) {
	f := a_hub(t, "---\ndescription: All.\n---\n")
	defer fixture_destroy(f)
	raw(f, "Garden/Shut/Shut.md", "Text.\n")
	make_dir(f, f.state)
	hub_line := strings.concatenate({in_vault(f, "Garden/Garden.md"), "\n"}, f.a)

	// While nobody can say what a hub is, the line waits.
	broken := []string{"", "{", `{"areas": [1], "closed": [], "counted": []}`}
	for text in broken {
		config(f, text)
		if text == "" {
			testing.expect_value(t, os.remove(in_vault(f, ".ravnix-wiki.json")), nil)
		}
		list_uncommitted(f, "Garden/Garden.md")
		r := run(f, nil, "run")
		testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
		testing.expect_value(t, len(commit_calls(f)), 0)
		testing.expect_value(t, read_file(f, uncommitted_abs(f)), hub_line)
		// Not even a run that writes and commits something else drops it.
		t_index_text = text
		r = run(f, {index_step()}, "run", "--dry-run")
		testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
		testing.expect_value(t, len(commit_calls(f)), 1)
		testing.expect_value(t, os.remove(join(f, "commit-log")), nil)
		testing.expect_value(t, read_file(f, uncommitted_abs(f)), hub_line)
	}

	// A closed folder's note is no path of this tool.
	config(f, ONE_AREA)
	list_uncommitted(f, "Garden/Garden.md", "Garden/Shut/Shut.md")
	r := run(f, nil, "run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect(t, strings.contains(r.err, "Shut.md"))
	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(t, len(calls[0]), 2)
	testing.expect_value(t, calls[0][1], "Garden/Garden.md")
	testing.expect(t, !os.exists(uncommitted_abs(f)))
}

@(test)
a_hub_whose_commit_failed_is_committed_by_the_next_run :: proc(t: ^testing.T) {
	f := a_hub(t, "---\ndescription: All.\n---\n")
	defer fixture_destroy(f)
	commit_marker(f, "commit-fail")
	r := run_steps(f, "hubs")
	testing.expect_value(t, r.code, 1)
	want := strings.concatenate({in_vault(f, "Garden/Garden.md"), "\n", log_abs(f), "\n"}, f.a)
	testing.expect_value(t, read_file(f, uncommitted_abs(f)), want)
	testing.expect_value(t, os.remove(join(f, "commit-fail")), nil)
	testing.expect_value(t, os.remove(join(f, "commit-log")), nil)
	r = run_steps(f, "hubs")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect_value(t, r.out, "committed 2 files\n")
	testing.expect_value(t, commit_calls(f)[0][1], "Garden/Garden.md")
}

@(test)
a_hub_of_another_vault_stays_on_the_list :: proc(t: ^testing.T) {
	f := a_hub(t, "Text.\n")
	defer fixture_destroy(f)
	make_dir(f, f.state)
	make_dirs(f, f.dir, "copy", "Cellar", "Wine")
	other := join(f, "copy", "Cellar", "Wine", "Wine.md")
	write_file(f, other, "Text.\n")
	line := strings.concatenate({other, "\n"}, f.a)
	write_file(f, uncommitted_abs(f), line)
	r := run(f, nil, "run", "--dry-run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect_value(t, r.err, "")
	testing.expect_value(t, len(commit_calls(f)[0]), 2)
	testing.expect_value(t, read_file(f, uncommitted_abs(f)), line)
}
