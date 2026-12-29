// Index.md and the blocks of the hubs, over whole vaults.
package ravnix_wiki_tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import wiki ".."

// appended is a note's text with a block at its end, as the first run writes
// it after a text that ends in one newline.
appended :: proc(f: ^Fixture, before, block_text: string) -> string {
	return strings.concatenate({before, "\n", block_text, "\n"}, f.a)
}

@(test)
a_vault_of_three_areas_comes_out_as_the_readme_says :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f)
	kitchen(f)

	note(f, "Garden/Garden.md", `description: "What grows, where and when."`)
	note(f, "Garden/Tools/Tools.md", "description: The tools and their care.")
	note(f, "Garden/Tools/Rake.md", `description: 'It''s the old one' # since spring`)
	note(f, "Garden/apples.md", `description: "The \"late\" ones, C:\\trees"`)
	note(f, "Garden/Beans.md", "description:   Plain # with a comment")
	note(f, "Garden/Äpfel.md", "description: Größe und Süße")
	note(f, "Garden/Übersicht.md", "type: seed", "description: One packet.")
	// Folders without a folder note are passed through.
	note(f, "Garden/Beds/North/Carrots.md", "description: 2 rows#1")
	// A folder note that is left out, with a block from before.
	old := "---\nstatus: superseded\ndescription: Gone.\n---\n\nText.\n\n"
	shed_before := strings.concatenate({old, block(f, 9, "[[Old]]: line"), "\r\n\nA last word."}, f.a)
	raw(f, "Garden/Shed/Shed.md", shed_before)
	note(f, "Garden/Shed/Shed – Roof.md", "description: It leaks.")
	// A hub that is none any more: what is left is a part.
	compost_head := "---\ndescription: The heap.\n---\n\nText.\n\n"
	raw(f, "Garden/Compost/Compost.md", strings.concatenate({compost_head, block(f, 2, "[[Old]]: line"), "\n"}, f.a))
	note(f, "Garden/Compost/Compost – Worms.md", "description: Red ones.")
	// Left out everywhere.
	note(f, "Garden/Gone.md", "status: 'superseded'", "description: Left out.")
	note(f, "Garden/No description.md", "type: note")
	note(f, "Garden/Empty.md", `description: ""`)
	raw(f, "Garden/No frontmatter.md", "description: Not in a frontmatter.\n")
	raw(f, "Garden/Open frontmatter.md", "---\ndescription: Never closed.\n")
	note(f, "Garden/archive/Old.md", "description: Left out.")
	note(f, "Garden/.trash/Old.md", "description: Left out.")
	note(f, "Garden/.Hidden.md", "description: Left out.")
	note(f, "Garden/Beans (conflicted copy 2026-12-19).md", "description: Left out.")
	note(f, "Garden/Picture.txt", "description: No note.")
	note(f, "Elsewhere/Note.md", "description: In no area.")
	testing.expect_value(t, os.symlink(in_vault(f, "Elsewhere/Note.md"), in_vault(f, "Garden/Link.md")), nil)
	testing.expect_value(t, os.symlink(in_vault(f, "Elsewhere"), in_vault(f, "Garden/Linked")), nil)

	note(f, "Private/Private.md", "description: Not for everyone.")
	diary := strings.concatenate({"---\ndescription: Days.\n---\n\n", block(f, 7, "[[Old]]: line"), "\n"}, f.a)
	raw(f, "Private/Diary/Diary.md", diary)
	note(f, "Private/Diary/Monday.md", "description: Rain.")
	note(f, "Private/Diary/Diary – Index.md", "description: A part.")
	note(f, "Private/Diary/2026/2026.md", "description: A year.")
	note(f, "Private/Diary/2026/May.md", "description: A month.")

	before := snapshot_tree(f, f.vault)
	r := run_steps(f)
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect_value(t, r.err, "")

	index := strings.concatenate({
		INDEX_HEAD,
		"\n## Garden\n\n",
		"- [[Garden]] (10 notes): What grows, where and when.\n",
		"  - [[Tools]] (1 note): The tools and their care.\n",
		"\n## Kitchen\n\n",
		"- [[Kitchen]] (17 notes): Recipes and supplies.\n",
		"  - [[Baking]] (16 notes): Doughs, ovens and times.\n",
		"    - [[Ovens]] (1 note): What each oven does badly.\n",
		"\n## Private\n\n",
		"- [[Private]] (5 notes): Not for everyone.\n",
	}, f.a)
	expect_text(f, "Index.md", index)

	Want :: struct {
		path, block: string,
	}
	wants := []Want {
		{"Kitchen/Kitchen.md", block(f, 17, "[[Baking]] (16 notes): Doughs, ovens and times.")},
		{"Kitchen/Baking/Baking.md", block(f, 16, ..BAKING_LINES)},
		{"Kitchen/Baking/Ovens/Ovens.md", block(f, 1, "[[Steam]]: How much water.")},
		{"Garden/Garden.md", block(f, 10,
			`[[apples]]: The "late" ones, C:\trees`,
			"[[Beans]]: Plain",
			"[[Carrots]]: 2 rows#1",
			"[[Compost]] (1 part): The heap.",
			"[[Shed – Roof]]: It leaks.",
			"[[Tools]] (1 note): The tools and their care.",
			"[[Äpfel]]: Größe und Süße",
			"1 seed packet, notes with `type: seed`",
		)},
		{"Garden/Tools/Tools.md", block(f, 1, "[[Rake]]: It's the old one")},
		{"Private/Private.md", block(f, 5,
			"[[2026]]: A year.",
			"[[Diary]] (1 part): Days.",
			"[[May]]: A month.",
			"[[Monday]]: Rain.",
		)},
	}
	after := snapshot_tree(f, f.vault)
	for w in wants {
		expect_text(f, w.path, appended(f, before[w.path].content, w.block))
		delete_key(&before, w.path)
		delete_key(&after, w.path)
	}
	expect_text(f, "Garden/Compost/Compost.md", strings.concatenate({compost_head, EMPTY, "\n"}, f.a))
	expect_text(f, "Garden/Shed/Shed.md", strings.concatenate({old, EMPTY, "\r\n\nA last word."}, f.a))
	for path in ([]string{"Garden/Compost/Compost.md", "Garden/Shed/Shed.md", "Index.md"}) {
		delete_key(&before, path)
		delete_key(&after, path)
	}
	// The closed folder's note among them, with its old block.
	expect_snapshots_equal(t, before, without_log(f, after))

	// A second run has nothing to do.
	calls := len(commit_calls(f))
	before = snapshot_tree(f, f.vault)
	r = run_steps(f)
	testing.expectf(t, r.code == 0, "the second run exits 0: %s", r.err)
	testing.expect_value(t, r.out, "nothing to write\n")
	expect_snapshots_equal(t, before, snapshot_tree(f, f.vault))
	testing.expect_value(t, len(commit_calls(f)), calls)
}

@(test)
hubs_are_logged_and_committed_and_a_dry_run_writes_none :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f, `{"areas": ["Garden"], "closed": [], "counted": []}`)
	note(f, "Garden/Garden.md", "description: All of it.")
	note(f, "Garden/Rake.md", "description: A tool.")
	before := snapshot_tree(f, f.vault)
	r := run_steps(f, "--dry-run")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect_value(t, r.out, "03:30 dry run, would write `Index.md`, `Garden/Garden.md`. Source: ravnix-wiki (index, hubs, topics, check, leftovers).\n")
	expect_snapshots_equal(t, before, without_log(f, snapshot_tree(f, f.vault)))

	r = run_steps(f)
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect_value(t, r.out, "03:30 [[Index]], [[Garden]]: written. Source: ravnix-wiki (index, hubs, topics, check, leftovers).\n")
	calls := commit_calls(f)
	testing.expect_value(t, len(calls), 2)
	testing.expect_value(t, calls[1][0], "chore(wiki): write 3 files")
	testing.expect_value(t, calls[1][2], "Garden/Garden.md")
	testing.expect(t, !os.exists(uncommitted_abs(f)))
}

@(test)
the_notes_of_a_reports_folder_are_counted_in_a_hub_like_any_note :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f, `{"areas": ["Garden"], "closed": [], "counted": [{"type": "report", "one": "report", "many": "reports"}]}`)
	note(f, "Garden/Garden.md", "description: All of it.")
	note(f, "Garden/Rake.md", "description: A tool.")
	note(f, "Garden/reports/Mowing.md", "type: report", "description: The lawn.")
	note(f, "Garden/reports/2026/Digging.md", "type: report", "description: The beds.")
	note(f, "Garden/reports/Notes.md", "description: Not a report by its type.")
	r := run_steps(f)
	testing.expectf(t, r.code == 0 && r.err == "", "run exits %d: %s", r.code, r.err)
	garden := text_of(f, "Garden/Garden.md")
	testing.expectf(t, strings.contains(garden, "Notes (4)\n>\n> - [[Notes]]: Not a report by its type.\n> - [[Rake]]: A tool.\n> - 2 reports, notes with `type: report`\n"), "the hub is %s", garden)
	testing.expect(t, strings.contains(text_of(f, "Index.md"), "- [[Garden]] (4 notes): All of it.\n"), "the index counts them")
}

@(test)
an_area_without_a_hub_has_its_heading_and_the_hubs_below_it :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f)
	make_dir(f, in_vault(f, "Garden"))
	// No folder note, and one that is left out.
	note(f, "Kitchen/Ovens/Ovens.md", "description: Hot.")
	note(f, "Kitchen/Ovens/Steam.md", "description: Wet.")
	note(f, "Kitchen/Salt.md", "description: In no hub.")
	note(f, "Kitchen/Pepper.md", "description: Nor this.")
	note(f, "Private/Private.md", "description: Nothing in it.")
	r := run_steps(f)
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	// Both steps ran, and the warning came once.
	want := "ravnix-wiki: no hub lists 2 of the notes in Kitchen: Kitchen/Kitchen.md is missing or left out\n"
	testing.expect_value(t, r.err, want)
	index := "\n## Garden\n\n## Kitchen\n\n- [[Ovens]] (1 note): Hot.\n\n## Private\n\n- [[Private]] (0 notes): Nothing in it.\n"
	expect_text(f, "Index.md", strings.concatenate({INDEX_HEAD, index}, f.a))
	private := "---\ndescription: Nothing in it.\n---\n\nText.\n"
	expect_text(f, "Private/Private.md", appended(f, private, block(f, 0)))
	testing.expect(t, !os.exists(in_vault(f, "Kitchen/Kitchen.md")))
}

@(test)
a_folder_note_with_only_hubs_or_parts_below_it_is_a_plain_note :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f, `{"areas": ["Garden"], "closed": [], "counted": []}`)
	note(f, "Garden/Garden.md", "description: All.")
	// An area's own note has no parts.
	note(f, "Garden/Garden – Plan.md", "description: A plain note.")
	note(f, "Garden/Beds/Beds.md", "description: Only a hub in it.")
	note(f, "Garden/Beds/North/North.md", "description: A hub.")
	note(f, "Garden/Beds/North/Carrots.md", "description: A note.")
	// A part of Beds that lies in the reach of another hub.
	note(f, "Garden/Beds/North/Beds – Soil.md", "description: A part.")
	r := run_steps(f)
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	plain := "---\ndescription: All.\n---\n\nText.\n"
	expect_text(f, "Garden/Garden.md", appended(f, plain, block(f, 5,
		"[[Beds]] (1 part): Only a hub in it.",
		"[[Garden – Plan]]: A plain note.",
		"[[North]] (2 notes): A hub.",
	)))
	expect_text(f, "Garden/Beds/Beds.md", "---\ndescription: Only a hub in it.\n---\n\nText.\n")
	hub := "---\ndescription: A hub.\n---\n\nText.\n"
	expect_text(f, "Garden/Beds/North/North.md", appended(f, hub, block(f, 2, "[[Carrots]]: A note.")))
}

@(test)
the_forms_of_a_description :: proc(t: ^testing.T) {
	Case :: struct {
		front:  string, // the lines of the frontmatter
		want:   string, // "" when the note is left out
		warned: bool,
	}
	cases := []Case {
		{"description: plain", "plain", false},
		{"description:\tafter a tab", "after a tab", false},
		{"description: a#b: # c", "", true}, // "a#b:" ends in a colon
		{"description: a:b #c: d", "a:b", false},
		{"description: -5 degrees", "-5 degrees", false},
		{"description: \"a # b: c\"", "a # b: c", false},
		{"description: \"a\" # b", "a", false},
		{"description: 'a \\ \"b\"'", "a \\ \"b\"", false},
		{"description: \"a\\\\\"", "a\\", false},
		{"description: one\ndescription: two", "one", false},
		{"description: one\n\n# a comment\ntype: x", "one", false},
		{"descriptions: no\ndescription:no\ndescription: yes, this", "yes, this", false},
		{"  description: nested", "", false},
		{"description:", "", false},
		{"description: # only a comment", "", false},
		{"description: ~", "", false},
		{"description: null", "", false},
		{"description: '   '", "", false},
		{"description: |\n  text", "", true},
		{"description: >-\n  text", "", true},
		{"description:\n  text", "", true},
		{"description:\n- text", "", true},
		{"description: one\n  two", "", true},
		{"description: \"open", "", true},
		{"description: \"open\\\"", "", true},
		{"description: 'open''", "", true},
		{"description: \"a\" b", "", true},
		{"description: \"a\"# b", "", true},
		{"description: \"a\\nb\"", "", true},
		{"description: [a, b]", "", true},
		{"description: a: b", "", true},
		{"description: a <!-- b", "", true},
		{"description: \"a --> b\"", "", true},
		{"description: a %% b", "", true},
		{"description: \"a\x07b\"", "", true},
		{"description: 100 % wool", "100 % wool", false},
	}
	for c in cases {
		for ending in ([]string{"\n", "\r\n"}) {
			f := fixture(t)
			defer fixture_destroy(f)
			config(f, `{"areas": ["Garden"], "closed": [], "counted": []}`)
			note(f, "Garden/Garden.md", "description: All.")
			text, _ := strings.replace_all(
				strings.concatenate({"---\n", c.front, "\n---\nText.\n"}, f.a), "\n", ending, f.a)
			raw(f, "Garden/Note.md", text)
			r := run_steps(f, "index", "hubs")
			testing.expectf(t, r.code == 0, "%q: exits 0: %s", c.front, r.err)
			want := block(f, 0)
			if c.want != "" {
				want = block(f, 1, strings.concatenate({"[[Note]]: ", c.want}, f.a))
			}
			got := text_of(f, "Garden/Garden.md")
			testing.expectf(t, strings.contains(got, want), "%q gives %s", c.front, got)
			warned := strings.contains(r.err, "Garden/Note.md")
			testing.expectf(t, warned == c.warned, "%q warns: %q", c.front, r.err)
			testing.expectf(t, len(lines(f, r.err)) == (1 if c.warned else 0), "%q warns once: %q", c.front, r.err)
		}
	}
}

@(test)
a_long_frontmatter_is_read_to_its_end :: proc(t: ^testing.T) {
	// The closing line at each place around the size of one read.
	for pad in 8 * 1024 - 60 ..= 8 * 1024 - 20 {
		f := fixture(t)
		defer fixture_destroy(f)
		config(f, `{"areas": ["Garden"], "closed": [], "counted": []}`)
		note(f, "Garden/Garden.md", "description: All.")
		note(f, "Garden/Note.md", strings.concatenate({"x: ", strings.repeat("y", pad, f.a)}, f.a), "description: Far down.")
		r := run_steps(f, "hubs")
		testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
		testing.expect(t, strings.contains(text_of(f, "Garden/Garden.md"), "> - [[Note]]: Far down.\n"))
	}
}

@(test)
a_name_no_link_can_hold_is_left_out_with_a_warning :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f, `{"areas": ["Garden"], "closed": [], "counted": []}`)
	note(f, "Garden/Garden.md", "description: All.")
	note(f, "Garden/Line\n<!-- wiki-notes:end -->.md", "description: Breaks out of the block.")
	note(f, "Garden/Rows #2.md", "description: Links to a heading.")
	r := run_steps(f, "hubs")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect_value(t, len(lines(f, r.err)), 2)
	expect_text(f, "Garden/Garden.md", appended(f, "---\ndescription: All.\n---\n\nText.\n", block(f, 0)))
}

@(test)
one_hub_that_fails_leaves_the_others_written :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f)
	kitchen(f)
	note(f, "Garden/Garden.md", "description: All.")
	note(f, "Private/Private.md", "description: Mine.")
	broken := "---\ndescription: Hot.\n---\n\n<!-- wiki-notes:begin -->\n"
	raw(f, "Kitchen/Baking/Ovens/Ovens.md", broken)
	drawing := "---\nexcalidraw-plugin: parsed\ndescription: Drawn.\n---\n\nText.\n"
	raw(f, "Kitchen/Baking/Baking.md", drawing)
	r := run_steps(f)
	testing.expect_value(t, r.code, 1)
	expect_text(f, "Kitchen/Baking/Ovens/Ovens.md", broken)
	expect_text(f, "Kitchen/Baking/Baking.md", drawing)
	for path in ([]string{"Garden/Garden.md", "Kitchen/Kitchen.md", "Private/Private.md"}) {
		testing.expectf(t, strings.contains(text_of(f, path), "> [!abstract]- Notes ("), "%s is written", path)
	}
	first := "Kitchen/Baking/Baking.md: it is an Excalidraw drawing"
	err := lines(f, r.err)
	testing.expect_value(t, len(err), 3)
	testing.expect_value(t, err[0], strings.concatenate({"ravnix-wiki: ", first}, f.a))
	testing.expect_value(t, err[1], "ravnix-wiki: Kitchen/Baking/Ovens/Ovens.md: it has the begin marker alone")
	failure := strings.concatenate({"step hubs failed: 2 hubs failed, the first: ", first}, f.a)
	testing.expect_value(t, err[2], strings.concatenate({"ravnix-wiki: ", failure}, f.a))
	testing.expect(t, strings.contains(log_note(f), failure))
}

@(test)
a_conflicted_copy_beside_a_hub_skips_that_hub :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f, `{"areas": ["Garden"], "closed": [], "counted": []}`)
	note(f, "Garden/Garden.md", "description: All.")
	note(f, "Garden/Garden (conflicted copy 2026-12-19).md", "description: Other.")
	before := text_of(f, "Garden/Garden.md")
	r := run_steps(f, "hubs")
	testing.expect_value(t, r.code, 1)
	expect_text(f, "Garden/Garden.md", before)
	testing.expect_value(t, r.out, "03:30 `Garden/Garden.md` skipped: a conflicted copy is beside it. Source: ravnix-wiki (hubs).\n")
}

@(test)
an_area_that_cannot_be_read_stops_both_steps :: proc(t: ^testing.T) {
	// A missing folder, a link, and a file would each empty the pages.
	for kind in 0 ..< 3 {
		f := fixture(t)
		defer fixture_destroy(f)
		config(f, `{"areas": ["Garden", "Kitchen"], "closed": [], "counted": []}`)
		note(f, "Garden/Garden.md", "description: All.")
		note(f, "Outside/Kitchen.md", "description: Elsewhere.")
		switch kind {
		case 1:
			testing.expect_value(t, os.symlink(in_vault(f, "Outside"), in_vault(f, "Kitchen")), nil)
		case 2:
			write_file(f, in_vault(f, "Kitchen"), "a file\n")
		}
		before := snapshot_tree(f, f.vault)
		r := run_steps(f)
		testing.expect_value(t, r.code, 1)
		testing.expect(t, strings.contains(r.err, "step index failed: cannot read the area Kitchen: "))
		testing.expect(t, strings.contains(r.err, "step hubs failed: cannot read the area Kitchen: "))
		expect_snapshots_equal(t, before, without_log(f, snapshot_tree(f, f.vault)))
	}
}

// Dice draws numbers that are the same in every run.
Dice :: struct {
	state: u64,
}

roll :: proc(d: ^Dice, sides: int) -> int {
	d.state = d.state * 6364136223846793005 + 1442695040888963407
	return int((d.state >> 33) % u64(sides))
}

// outside splits a text at its markers without the tool's own code.
outside :: proc(text: string) -> (before, after: string, marked: bool) {
	b := strings.index(text, "<!-- wiki-notes:begin -->")
	e := strings.index(text, "<!-- wiki-notes:end -->")
	if b < 0 || e < 0 {
		return text, "", false
	}
	return text[:b], text[e + len("<!-- wiki-notes:end -->"):], true
}

@(test)
every_byte_outside_the_markers_of_a_generated_vault_is_kept :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f, `{"areas": ["A", "B"], "closed": ["B/F1"], "counted": [{"type": "c", "one": "c", "many": "cs"}]}`)
	pieces := []string {
		"A line.\n", "A line.\r\n", "\n", "\r\n", "  \n", "\t", "no newline", "> a quote\n", "---\n", "\n```\ncode\n```\n",
		"\n~~~ x\n```\n~~~\n", "\n1. ```sh\n   x\n   ```\n", "```\nopen\n", "10. ~~~\n", "<!-- a comment -->\n", "Größe 🌱\n", "\xff\xfe broken\n", "\x00", "- [[A]]\n", " ",
	}
	d := Dice{7}
	body :: proc(f: ^Fixture, d: ^Dice, pieces: []string) -> string {
		b := strings.builder_make(f.a)
		for _ in 0 ..< roll(d, 6) {
			strings.write_string(&b, pieces[roll(d, len(pieces))])
		}
		return strings.to_string(b)
	}
	fill :: proc(f: ^Fixture, d: ^Dice, pieces: []string, folder, name: string, depth: int) {
		head := "---\ndescription: \"D\"\n---\n" if roll(d, 5) > 0 else "---\nstatus: superseded\r\n---\n"
		text := strings.concatenate({head, body(f, d, pieces)}, f.a)
		if roll(d, 2) == 0 {
			newline := "" if strings.has_suffix(text, "\n") else "\n"
			text = strings.concatenate({text, newline, "<!-- wiki-notes:begin -->\n", body(f, d, {"> old\n", "\r\n", "\n"}), "\n<!-- wiki-notes:end -->"}, f.a)
			if roll(d, 3) > 0 {
				text = strings.concatenate({text, "\n" if roll(d, 2) == 0 else "\r\n", body(f, d, pieces)}, f.a)
			}
		}
		raw(f, fmt.aprintf("%s/%s.md", folder, name, allocator = f.a), text)
		for i in 0 ..< roll(d, 4) {
			kind := "type: c\n" if roll(d, 3) == 0 else ""
			part := fmt.aprintf("%s – ", name, allocator = f.a) if roll(d, 3) == 0 else ""
			raw(f, fmt.aprintf("%s/%sN%d.md", folder, part, i, allocator = f.a),
				strings.concatenate({"---\n", kind, "description: \"N\"\n---\n", body(f, d, pieces)}, f.a))
		}
		if depth < 4 {
			for i in 0 ..< 1 + roll(d, 3) {
				below := fmt.aprintf("F%d", i, allocator = f.a)
				fill(f, d, pieces, strings.concatenate({folder, "/", below}, f.a), below, depth + 1)
			}
		}
	}
	fill(f, &d, pieces, "A", "A", 0)
	fill(f, &d, pieces, "B", "B", 0)

	before := snapshot_tree(f, f.vault)
	r := run_steps(f)
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	after := snapshot_tree(f, f.vault)
	changed, replaced, added := 0, 0, 0
	for path, old in before {
		new_entry, there := after[path]
		testing.expectf(t, there && new_entry.kind == old.kind, "%s is still there", path)
		if old.kind != .File || old.content == new_entry.content {
			testing.expectf(t, old.mtime_nsec == new_entry.mtime_nsec, "%s is not written without a change", path)
			continue
		}
		changed += 1
		old_before, old_after, was_marked := outside(old.content)
		new_before, new_after, marked := outside(new_entry.content)
		testing.expectf(t, marked, "%s has a block", path)
		testing.expectf(t, !strings.has_prefix(path, "B/F1/"), "%s is in a closed folder", path)
		if was_marked {
			replaced += 1
			testing.expectf(t, old_before == new_before && old_after == new_after, "%s changed outside its markers", path)
			continue
		}
		added += 1
		testing.expectf(t, strings.has_prefix(new_before, old.content), "%s lost a byte", path)
		gap := strings.trim_prefix(new_before, old.content)
		testing.expectf(t, gap == "" || gap == "\n" || gap == "\n\n", "%s got %q before its block", path, gap)
		testing.expectf(t, new_after == "\n", "%s got %q after its block", path, new_after)
	}
	testing.expectf(t, replaced > 10 && added > 10, "the vault tests both: %d replaced, %d added", replaced, added)
	testing.expect_value(t, changed, replaced + added)

	r = run_steps(f)
	testing.expectf(t, r.code == 0, "the second run exits 0: %s", r.err)
	testing.expect_value(t, r.out, "nothing to write\n")
	expect_snapshots_equal(t, after, snapshot_tree(f, f.vault))
}

@(test)
names_are_ordered_without_case_then_by_bytes :: proc(t: ^testing.T) {
	// '_' is below the small letters that capitals are compared as, and "B"
	// comes before "b" since only their bytes differ.
	want := []string{"_", "a", "A b", "ab", "AB c", "B", "b", "Z", "Ä", "é"}
	for a, i in want {
		for b, j in want {
			testing.expectf(t, wiki.name_less(a, b) == (i < j), "%q before %q", a, b)
		}
	}
}

@(test)
a_closed_folder_that_is_missing_stops_both_steps :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f, `{"areas": ["Garden"], "closed": ["Garden/Diary"], "counted": []}`)
	note(f, "Garden/Garden.md", "description: All.")
	// It was renamed, and the configuration was not.
	note(f, "Garden/Journal/Journal.md", "description: Days.")
	note(f, "Garden/Journal/Monday.md", "description: Rain.")
	before := snapshot_tree(f, f.vault)
	r := run_steps(f)
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.contains(log_note(f), "step index failed: the closed folder Garden/Diary does not exist."))
	testing.expect(t, strings.contains(log_note(f), "step hubs failed: the closed folder Garden/Diary does not exist."))
	expect_snapshots_equal(t, before, without_log(f, snapshot_tree(f, f.vault)))
}

@(test)
a_closed_folder_that_is_a_link_or_a_file_stops_both_steps :: proc(t: ^testing.T) {
	for as_link in ([]bool{true, false}) {
		f := fixture(t)
		defer fixture_destroy(f)
		config(f, `{"areas": ["Garden"], "closed": ["Garden/Diary"], "counted": []}`)
		note(f, "Garden/Garden.md", "description: All.")
		// The folder has another name now, so nothing closes it.
		note(f, "Garden/Journal/Journal.md", "description: Days.")
		note(f, "Garden/Journal/Monday.md", "description: Rain.")
		if as_link {
			testing.expect_value(t, os.symlink("Journal", in_vault(f, "Garden/Diary")), nil)
		} else {
			raw(f, "Garden/Diary", "")
		}
		before := snapshot_tree(f, f.vault)
		r := run_steps(f)
		testing.expect_value(t, r.code, 1)
		testing.expect(t, strings.contains(log_note(f), "step hubs failed: the closed folder Garden/Diary: Diary is not a directory."))
		expect_snapshots_equal(t, before, without_log(f, snapshot_tree(f, f.vault)))
	}
}

@(test)
a_folder_note_no_link_can_name_fails_nothing :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f, `{"areas": ["Garden"], "closed": [], "counted": []}`)
	note(f, "Garden/Garden.md", "description: All.")
	note(f, "Garden/C#/C#.md", "description: A key.")
	note(f, "Garden/C#/Scale.md", "description: Its notes.")
	was := text_of(f, "Garden/C#/C#.md")
	r := run_steps(f)
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	testing.expect(t, strings.contains(r.err, "a note is left out, no link can name it"))
	expect_text(f, "Garden/C#/C#.md", was)
	testing.expect(t, strings.contains(text_of(f, "Garden/Garden.md"), "[[Scale]]: Its notes."))
}

@(test)
a_folder_whose_name_only_starts_like_a_closed_one_is_open :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f)
	make_dir(f, in_vault(f, "Garden"))
	make_dir(f, in_vault(f, "Kitchen"))
	note(f, "Private/Diary of a cook/Diary of a cook.md", "description: A book.")
	note(f, "Private/Diary of a cook/Soup.md", "description: A chapter.")
	r := run_steps(f, "hubs")
	testing.expectf(t, r.code == 0, "run exits 0: %s", r.err)
	head := "---\ndescription: A book.\n---\n\nText.\n"
	expect_text(f, "Private/Diary of a cook/Diary of a cook.md", appended(f, head, block(f, 1, "[[Soup]]: A chapter.")))
}

@(test)
an_index_someone_wrote_by_hand_is_not_replaced :: proc(t: ^testing.T) {
	for text in ([]string{"# My index\n", "", "---\ngenerated: claude\n---\n", "---\n---\ngenerated: ravnix-wiki\n"}) {
		f := fixture(t)
		defer fixture_destroy(f)
		config(f, `{"areas": ["Garden"], "closed": [], "counted": []}`)
		note(f, "Garden/Garden.md", "description: All.")
		raw(f, "Index.md", text)
		r := run_steps(f)
		testing.expect_value(t, r.code, 1)
		expect_text(f, "Index.md", text)
		testing.expect(t, strings.contains(log_note(f), "step index failed: Index.md is not this tool's"))
		testing.expect(t, strings.contains(text_of(f, "Garden/Garden.md"), "wiki-notes:begin"))
	}
}

LISTED :: `{"areas": ["Garden", "Kitchen"], "closed": [], "counted": [], "listed": ["Ideas", "Inbox"]}`

@(test)
a_listed_folder_gets_one_line_after_the_areas :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f, LISTED)
	note(f, "Garden/Garden.md", "description: What grows.")
	note(f, "Kitchen/Kitchen.md", "description: Recipes.")
	note(f, "Ideas/Ideas.md", "description: Loose thoughts.")
	note(f, "Ideas/Lamp.md", "description: A lamp from a jar.")
	note(f, "Ideas/old/Shelf.md", "description: A shelf.")
	note(f, "Ideas/old/Shelf – Plan.md", "description: A part, counted all the same.")
	note(f, "Ideas/archive/Gone.md", "description: Left out.")
	note(f, "Ideas/Empty.md", "title: No description.")
	note(f, "Inbox/Inbox.md", "description: What waits.")
	before := text_of(f, "Ideas/Ideas.md")
	r := run_steps(f)
	testing.expectf(t, r.code == 0 && r.err == "", "run exits %d: %s", r.code, r.err)
	index := "\n## Garden\n\n- [[Garden]] (0 notes): What grows.\n" +
		"\n## Kitchen\n\n- [[Kitchen]] (0 notes): Recipes.\n" +
		"\n## Other folders\n\n- [[Ideas]] (3 notes): Loose thoughts.\n- [[Inbox]] (0 notes): What waits.\n"
	expect_text(f, "Index.md", strings.concatenate({INDEX_HEAD, index}, f.a))
	// The folder note of a listed folder is not written, and nobody lists the notes.
	expect_text(f, "Ideas/Ideas.md", before)
	expect_text(f, "Inbox/Inbox.md", "---\ndescription: What waits.\n---\n\nText.\n")
	testing.expect_value(t, r.out, "03:30 [[Index]], [[Garden]], [[Kitchen]]: written. Source: ravnix-wiki (index, hubs, topics, check, leftovers).\n")

	// A block somebody left in a listed folder note stays as it is.
	with_block := appended(f, before, block(f, 9, "[[Lamp]]: Old."))
	raw(f, "Ideas/Ideas.md", with_block)
	r = run_steps(f)
	testing.expect_value(t, r.code, 0)
	expect_text(f, "Ideas/Ideas.md", with_block)
}

@(test)
without_listed_folders_the_index_is_the_same :: proc(t: ^testing.T) {
	for text in ([]string {
			`{"areas": ["Garden", "Kitchen"], "closed": [], "counted": []}`,
			`{"areas": ["Garden", "Kitchen"], "closed": [], "counted": [], "listed": []}`,
		}) {
		f := fixture(t)
		defer fixture_destroy(f)
		config(f, text)
		note(f, "Garden/Garden.md", "description: What grows.")
		note(f, "Kitchen/Kitchen.md", "description: Recipes.")
		note(f, "Ideas/Ideas.md", "description: Not an area.")
		testing.expect_value(t, run_steps(f, "index").code, 0)
		index := "\n## Garden\n\n- [[Garden]] (0 notes): What grows.\n\n## Kitchen\n\n- [[Kitchen]] (0 notes): Recipes.\n"
		expect_text(f, "Index.md", strings.concatenate({INDEX_HEAD, index}, f.a))
	}
}

@(test)
a_listed_folder_without_a_folder_note_has_no_line :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f, `{"areas": ["Garden"], "closed": [], "counted": [], "listed": ["Ideas"]}`)
	note(f, "Garden/Garden.md", "description: What grows.")
	note(f, "Ideas/Lamp.md", "description: A lamp from a jar.")
	r := run_steps(f, "index")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.err, "ravnix-wiki: no line for the listed folder Ideas: Ideas/Ideas.md is missing or left out\n")
	expect_text(f, "Index.md", strings.concatenate({INDEX_HEAD, "\n## Garden\n\n- [[Garden]] (0 notes): What grows.\n"}, f.a))
	// The log note has it too, where a person and the digest read it.
	log := read_file(f, log_abs(f))
	testing.expect(t, strings.contains(log, "Warning: no line for the listed folder Ideas: Ideas/Ideas.md is missing or left out."), log)
}

@(test)
a_listed_folder_that_cannot_be_read_stops_the_steps :: proc(t: ^testing.T) {
	for kind in 0 ..< 3 {
		f := fixture(t)
		defer fixture_destroy(f)
		config(f, `{"areas": ["Garden"], "closed": [], "counted": [], "listed": ["Ideas"]}`)
		note(f, "Garden/Garden.md", "description: All.")
		note(f, "Outside/Ideas.md", "description: Elsewhere.")
		switch kind {
		case 1:
			testing.expect_value(t, os.symlink(in_vault(f, "Outside"), in_vault(f, "Ideas")), nil)
		case 2:
			write_file(f, in_vault(f, "Ideas"), "a file\n")
		}
		before := snapshot_tree(f, f.vault)
		r := run_steps(f)
		testing.expect_value(t, r.code, 1)
		testing.expect(t, strings.contains(r.err, "step index failed: cannot read the listed folder Ideas: "))
		testing.expect(t, strings.contains(r.err, "step hubs failed: cannot read the listed folder Ideas: "))
		expect_snapshots_equal(t, before, without_log(f, snapshot_tree(f, f.vault)))
	}
}

@(test)
a_wrong_list_of_listed_folders_is_refused :: proc(t: ^testing.T) {
	Case :: struct {
		listed, why: string,
	}
	for c in ([]Case {
			{`"Ideas"`, "listed is no list"},
			{`[7]`, "listed holds something that is no text"},
			{`["Garden"]`, `the listed folder "Garden" is an area`},
			{`["Ideas", "Ideas"]`, `the folder "Ideas" is listed twice`},
			{`["Topics"]`, "Topics is not to be listed: this tool writes there itself"},
			{`["Log"]`, "Log is not to be listed: this tool writes there itself"},
			{`["a/b"]`, `the listed folder "a/b" is not one folder name`},
			{`[".obsidian"]`, `the listed folder ".obsidian": a folder's name starts with a dot`},
			{`[""]`, `the listed folder "": a folder's name is empty`},
			{`["archive"]`, `the listed folder "archive": it is in an archive`},
		}) {
		f := fixture(t)
		defer fixture_destroy(f)
		config(f, strings.concatenate({`{"areas": ["Garden"], "closed": [], "counted": [], "listed": `, c.listed, "}"}, f.a))
		note(f, "Garden/Garden.md", "description: All.")
		r := run_steps(f)
		testing.expect_value(t, r.code, 1)
		testing.expectf(t, strings.contains(r.err, c.why), "%s gives %s", c.listed, r.err)
		testing.expect(t, !os.exists(in_vault(f, "Index.md")), "nothing is written")
	}
	// A key that is not there is still an error.
	f := fixture(t)
	defer fixture_destroy(f)
	config(f, `{"areas": ["Garden"], "closed": [], "counted": [], "listd": []}`)
	note(f, "Garden/Garden.md", "description: All.")
	r := run_steps(f)
	testing.expectf(t, strings.contains(r.err, `the key "listd" is unknown`), "it says %s", r.err)
}

@(test)
the_notes_of_a_listed_folder_are_on_no_topic_page :: proc(t: ^testing.T) {
	f := topic_fixture(t)
	defer fixture_destroy(f)
	s := server_start(t, {{status = 200, body = vectors(f, ..NEARNESS)}})
	defer server_stop(s)
	shed(f, s.port)
	config(f, `{"areas":["Garden","Kitchen","Private"],"closed":["Private/Diary"],"counted":[],"listed":["Ideas"],"topics":[` + TOOLS + `]}`)
	note(f, "Ideas/Ideas.md", "description: Loose thoughts.")
	note(f, "Ideas/Hammer.md", "description: A tool for nails.")
	r := searching(f, "run", "topics")
	testing.expectf(t, r.code == 0 && r.err == "", "run exits %d: %s", r.code, r.err)
	if testing.expect_value(t, len(s.requests), 1) {
		testing.expect(t, !strings.contains(s.requests[0].body, "Hammer"), "a listed note is not sent")
	}
	testing.expect(t, !strings.contains(text_of(f, "Topics/Tools.md"), "Hammer"), "a listed note is not on the page")
}
