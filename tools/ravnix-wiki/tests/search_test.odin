// The search index: the commands refresh and search, with a stand-in qmd.
package ravnix_wiki_tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import wiki ".."

UNCHANGED :: "Updating 2 collection(s)...\n\nIndexed: 0 new, 0 updated, 3 unchanged, 0 removed\n\nIndexed: 0 new, 0 updated, 9 unchanged, 0 removed\n"
CHANGED :: "Updating 2 collection(s)...\n\nIndexed: 1 new, 2 updated, 3 unchanged, 1 removed\n\nIndexed: 0 new, 0 updated, 9 unchanged, 0 removed\n"
EMBEDDED :: "\n✓ Done! Embedded 7 chunks from 3 documents in 1s\n"
NOTHING_TO_EMBED :: "✓ All content hashes already have embeddings.\n"

// search_fixture is the small kitchen vault with a stand-in qmd and check, a
// configuration, and a home for qmd's own.
search_fixture :: proc(t: ^testing.T, settings: ..Setting) -> ^Fixture {
	f := fixture(t)
	config(f)
	note(f, "Garden/Garden.md", "description: What grows.")
	note(f, "Kitchen/Kitchen.md", "description: Recipes and supplies.")
	note(f, "Kitchen/Bread.md", "description: Why the dough rests twice.")
	make_dir(f, join(f, "home"))
	for name in ([]string{"qmd", "check"}) {
		expect_no_err(f, os.symlink(self_exe(f), join(f, name)), "link a program of the search")
	}
	write_file(f, join(f, "qmd-update-out"), UNCHANGED)
	write_file(f, join(f, "qmd-embed-out"), NOTHING_TO_EMBED)
	search_config(f, ..settings)
	return f
}

// indexed_fixture is search_fixture after a refresh, with nothing asked yet.
indexed_fixture :: proc(t: ^testing.T) -> ^Fixture {
	f := search_fixture(t)
	testing.expect_value(t, searching(f, "refresh").code, 0)
	expect_no_err(f, os.remove(join(f, "qmd-log")), "forget the calls of the refresh")
	return f
}

search_config :: proc(f: ^Fixture, settings: ..Setting) {
	list := make([dynamic]Setting, f.a)
	append(
		&list,
		Setting{"qmd", quoted(f, join(f, "qmd"))},
		Setting{"check", quoted(f, join(f, "check"))},
		Setting{"embed", `"http://embed.example.org:8081/v1#made-up"`},
		Setting{"rerank", `"/models/rerank.gguf"`},
		Setting{"expand", `"/models/expand.gguf"`},
		Setting{"also", `["Plans"]`},
		Setting{"records", `["Old"]`},
		Setting{"raw", "null"},
		Setting{"modelUrl", "null"},
		Setting{"model", "null"},
	)
	next: for s in settings {
		for &there in list {
			if there.key == s.key {
				there.value = s.value
				continue next
			}
		}
		append(&list, s)
	}
	b := strings.builder_make(f.a)
	strings.write_string(&b, "{")
	first := true
	for s in list {
		if s.value == "" {
			continue
		}
		fmt.sbprintf(&b, "%s\n  \"%s\": %s", "" if first else ",", s.key, s.value)
		first = false
	}
	strings.write_string(&b, "\n}\n")
	write_file(f, join(f, "search.json"), strings.to_string(b))
}

searching :: proc(f: ^Fixture, args: ..string) -> Result {
	e := env(f)
	e.home = join(f, "home")
	all := make([dynamic]string, 0, 8 + len(args), f.a)
	append(&all, "--vault", f.vault, "--state", f.state, "--commit", f.commit, "--search", join(f, "search.json"))
	append(&all, ..args)
	return run_full(f, e, wiki.STEPS, ..all[:])
}

qmd_calls :: proc(f: ^Fixture) -> []string {
	text := read_file(f, join(f, "qmd-log"))
	if text == "" {
		return nil
	}
	return strings.split(strings.trim_suffix(text, "--\n"), "--\n", f.a)
}

// qmd_finds has the stand-in qmd find these, "COLLECTION/PATH" each.
qmd_finds :: proc(f: ^Fixture, notes: ..string) {
	b := strings.builder_make(f.a)
	strings.write_string(&b, "[")
	for note, i in notes {
		file := strings.concatenate({"qmd://", note}, f.a)
		fmt.sbprintf(&b, "%s\n  {{\n    \"docid\": \"#%d\",\n    \"score\": 0.5,\n    \"file\": %s,\n    \"line\": 2\n  }}", "," if i > 0 else "", i, quoted(f, file))
	}
	strings.write_string(&b, "\n]\n")
	write_file(f, join(f, "qmd-query-out"), strings.to_string(b))
}

qmd_config :: proc(f: ^Fixture) -> string {
	return join(f, "home", ".config", "qmd", "index.yml")
}

@(test)
refresh_writes_what_qmd_indexes_and_asks_it_to :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	r := searching(f, "refresh")
	testing.expectf(t, r.code == 0, "refresh exits 0: %s", r.err)
	want := fmt.aprintf(
		`# Written by ravnix-wiki refresh. A change here is lost, but for a context.
models:
  embed: "http://embed.example.org:8081/v1#made-up"
  rerank: "/models/rerank.gguf"
  generate: "/models/expand.gguf"
collections:
  wiki:
    path: "%s"
    pattern: "Garden/**/*.md,Kitchen/**/*.md,Private/**/*.md,Plans/**/*.md"
    ignore: ["**/archive/**", "**/reports/**", "**/*.excalidraw.md", "**/*conflicted copy*"]
  archive:
    path: "%s"
    pattern: "Garden/**/archive/**/*.md,Kitchen/**/archive/**/*.md,Private/**/archive/**/*.md,Plans/**/archive/**/*.md,Old/**/archive/**/*.md"
    ignore: ["**/*.excalidraw.md", "**/*conflicted copy*"]
    includeByDefault: false
  reports:
    path: "%s"
    pattern: "Garden/**/reports/**/*.md,Kitchen/**/reports/**/*.md,Private/**/reports/**/*.md,Plans/**/reports/**/*.md,Old/**/reports/**/*.md"
    ignore: ["**/archive/**", "**/*.excalidraw.md", "**/*conflicted copy*"]
    includeByDefault: false
  log:
    path: "%s"
    pattern: "Log/**/*.md"
    ignore: ["**/*.excalidraw.md", "**/*conflicted copy*"]
    includeByDefault: false
  records:
    path: "%s"
    pattern: "Old/**/*.md"
    ignore: ["**/archive/**", "**/reports/**", "**/*.excalidraw.md", "**/*conflicted copy*"]
    includeByDefault: false
`,
		f.vault,
		f.vault,
		f.vault,
		f.vault,
		f.vault,
		allocator = f.a,
	)
	got := read_file(f, qmd_config(f))
	testing.expectf(t, got == want, "the configuration is\n%s\nnot\n%s", got, want)
	calls := qmd_calls(f)
	testing.expect_value(t, len(calls), 2)
	testing.expect_value(t, calls[0], "update\n")
	testing.expect_value(t, calls[1], "embed\n")

	// The second run leaves the file alone.
	sec, nsec := mtime_of(f, qmd_config(f))
	sleep_briefly()
	r = searching(f, "refresh")
	testing.expect_value(t, r.code, 0)
	sec2, nsec2 := mtime_of(f, qmd_config(f))
	testing.expect(t, sec == sec2 && nsec == nsec2)
}

// qmd writes the file anew in its own form, without the comment.
@(test)
refresh_keeps_what_qmd_makes_of_the_configuration :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	testing.expect_value(t, searching(f, "refresh").code, 0)
	write_file(f, qmd_config(f), "models:\n  embed: as qmd writes it\n")
	r := searching(f, "refresh")
	testing.expectf(t, r.code == 0, "refresh exits 0: %s", r.err)
	testing.expect_value(t, read_file(f, qmd_config(f)), "models:\n  embed: as qmd writes it\n")

	search_config(f, {"also", `["Plans", "Trips"]`})
	r = searching(f, "refresh")
	testing.expectf(t, r.code == 0, "refresh exits 0: %s", r.err)
	testing.expect(t, strings.contains(read_file(f, qmd_config(f)), "Trips/**/*.md"))

	// A file that is gone comes back.
	expect_no_err(f, os.remove(qmd_config(f)), "remove the configuration")
	testing.expect_value(t, searching(f, "refresh").code, 0)
	testing.expect(t, strings.contains(read_file(f, qmd_config(f)), "Trips/**/*.md"))
}

// The texts in the form qmd writes them in, a collection with a name that needs
// quotes and a text of several lines among them.
@(test)
refresh_keeps_the_contexts_that_qmd_added :: proc(t: ^testing.T) {
	GLOBAL :: "global_context: |\n  Notes on food.\n\n  collections:\n    wiki:\n      context: no\n"
	WIKI :: "    context:\n      /: \"Recipes: all of them\"\n      /Kitchen: |+\n        line one\n        context: no\n\n"
	LOG :: "    context:\n      /: What happened.\n"
	f := search_fixture(t)
	defer fixture_destroy(f)
	testing.expect_value(t, searching(f, "refresh").code, 0)
	plain := read_file(f, qmd_config(f))

	there := strings.concatenate(
		{
			GLOBAL,
			"models:\n  embed: x\ncollections:\n  wiki:\n    path: ", f.vault, "\n", WIKI, "    ignore:\n      - \"**/archive/**\"\n",
			"  \"12\":\n    path: ", f.vault, "\n    context:\n      /: Lost.\n",
			"  archive:\n    path: ", f.vault, "\n    context: {}\n",
			"  log:\n    path: ", f.vault, "\n", LOG,
		},
		f.a,
	)
	write_file(f, qmd_config(f), there)
	// As long as nothing else changes, the file stays qmd's.
	r := searching(f, "refresh")
	testing.expect_value(t, r.err, "")
	testing.expect_value(t, read_file(f, qmd_config(f)), there)

	search_config(f, {"also", `["Plans", "Trips"]`})
	r = searching(f, "refresh")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(
		t,
		r.err,
		"ravnix-wiki: a new index.yml for qmd: kept the global context and the contexts of wiki, log; dropped the contexts of 12: there is no such collection any more\n",
	)
	got := read_file(f, qmd_config(f))
	want, _ := strings.replace_all(plain, "Plans/**/*.md", "Plans/**/*.md,Trips/**/*.md", f.a)
	want, _ = strings.replace_all(want, "Plans/**/archive/**/*.md", "Plans/**/archive/**/*.md,Trips/**/archive/**/*.md", f.a)
	want, _ = strings.replace_all(want, "Plans/**/reports/**/*.md", "Plans/**/reports/**/*.md,Trips/**/reports/**/*.md", f.a)
	want, _ = strings.replace(want, "models:\n", GLOBAL + "models:\n", 1, f.a)
	want, _ = strings.replace(want, "  archive:\n", WIKI + "  archive:\n", 1, f.a)
	want, _ = strings.replace(want, "  records:\n", LOG + "  records:\n", 1, f.a)
	testing.expectf(t, got == want, "the configuration is\n%s\nnot\n%s", got, want)

	// They are not lost with the next change either, nor with the state.
	expect_no_err(f, os.remove(join(f, "state", "qmd-config")), "lose the state")
	r = searching(f, "refresh")
	testing.expect_value(t, r.err, "ravnix-wiki: a new index.yml for qmd: kept the global context and the contexts of wiki, log\n")
	testing.expect_value(t, read_file(f, qmd_config(f)), want)
}

// A person may have set the file in another way than qmd does.
@(test)
a_context_keeps_its_shape_at_another_depth :: proc(t: ^testing.T) {
	Case :: struct {
		there, kept: string,
	}
	for c in ([]Case {
			{"collections:\n    wiki:\n        context:\n            /: a\n            /b: |\n              x\n               y\n\n        path: %s\n", "    context:\n        /: a\n        /b: |\n          x\n           y\n\n  archive:\n"},
			{"collections:\n wiki:\n  context: # mine\n   /: a\n# a remark\n   /b: c\n# the path\n  path: %s\n", "    context: # mine\n     /: a\n  # a remark\n     /b: c\n  archive:\n"},
			{"collections:\n  wiki:\n    path: %s\n    context: {\"/\": \"a\"}", "    context: {\"/\": \"a\"}\n  archive:\n"},
			{"collections:\n  wiki:\n    path: %s\n    context:\nglobal_context: \"\"\n", "conflicted copy*\"]\n  archive:\n"},
		}) {
		f := search_fixture(t)
		defer fixture_destroy(f)
		make_dirs(f, join(f, "home"), ".config", "qmd")
		there, _ := strings.replace(c.there, "%s", f.vault, 1, f.a)
		write_file(f, qmd_config(f), there)
		r := searching(f, "refresh")
		testing.expect_value(t, r.code, 0)
		got := read_file(f, qmd_config(f))
		testing.expectf(t, strings.contains(got, c.kept), "of\n%s\ncame\n%s", there, got)
		testing.expect(t, !strings.contains(got, "global_context"))
	}
}

// A context that somebody wrote by hand may be one that qmd cannot read. qmd is
// asked once, and only when contexts were kept and the file changed.
@(test)
a_context_that_qmd_cannot_read_is_dropped :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	testing.expect_value(t, searching(f, "refresh").code, 0)

	// No contexts, no question to qmd.
	search_config(f, {"also", `["Plans", "Kitchen2"]`})
	testing.expect_value(t, searching(f, "refresh").code, 0)
	for call in qmd_calls(f) {
		testing.expect(t, !strings.has_prefix(call, "context"), "qmd is not asked without contexts")
	}

	there := strings.concatenate({"global_context: Notes on food.\ncollections:\n  wiki:\n    path: ", f.vault, "\n    context: {\"/\": \"a\"}\n"}, f.a)
	write_file(f, qmd_config(f), there)
	expect_no_err(f, os.remove(join(f, "qmd-log")), "forget the calls")
	search_config(f, {"also", `["Plans", "Trips"]`})
	r := searching(f, "refresh")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.err, "ravnix-wiki: a new index.yml for qmd: kept the global context and the contexts of wiki\n")
	testing.expect(t, strings.contains(read_file(f, qmd_config(f)), "global_context"))
	calls := qmd_calls(f)
	testing.expect_value(t, len(calls), 3)
	testing.expect_value(t, calls[0], "context\nlist\n")

	// qmd cannot read the file with them: the file comes again without.
	write_file(f, qmd_config(f), there)
	write_file(f, join(f, "qmd-context-refuses"), "global_context")
	search_config(f, {"also", `["Plans", "Trips", "Boats"]`})
	r = searching(f, "refresh")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(
		t,
		r.err,
		fmt.aprintf(
			"ravnix-wiki: a new index.yml for qmd: dropped the contexts, because qmd reads the file only without them: qmd context list exited with status 1: error: Failed to parse index.yml: bad indent; the file with them is %s\n",
			join(f, "state", "qmd-config-refused"),
			allocator = f.a,
		),
	)
	refused := read_file(f, join(f, "state", "qmd-config-refused"))
	testing.expect(t, strings.contains(refused, "Notes on food.") && strings.contains(refused, "Boats/**/*.md"))
	got := read_file(f, qmd_config(f))
	testing.expect(t, strings.contains(got, "Boats/**/*.md"))
	testing.expect(t, !strings.contains(got, "global_context") && !strings.contains(got, "context:"))
	// The next run has nothing to change.
	expect_no_err(f, os.remove(join(f, "qmd-log")), "forget the calls")
	testing.expect_value(t, searching(f, "refresh").err, "")
	testing.expect_value(t, read_file(f, qmd_config(f)), got)
}

// When qmd does not start, or cannot load the file without the contexts
// either, they are not what is wrong: they stay, and the next run tries again.
@(test)
a_context_stays_when_qmd_fails_for_another_reason :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	testing.expect_value(t, searching(f, "refresh").code, 0)
	there := strings.concatenate({"global_context: Notes on food.\ncollections:\n  wiki:\n    path: ", f.vault, "\n    context: {\"/\": \"a\"}\n"}, f.a)
	write_file(f, qmd_config(f), there)
	search_config(f, {"also", `["Plans", "Trips"]`})

	expect_kept :: proc(t: ^testing.T, f: ^Fixture, says: string, loc := #caller_location) {
		// Twice: the run that failed must not count as done.
		for _ in 0 ..< 2 {
			r := searching(f, "refresh")
			testing.expect_value(t, r.code, 1, loc = loc)
			testing.expectf(t, strings.contains(r.err, says) && !strings.contains(r.err, "dropped"), "it says %q", r.err, loc = loc)
			got := read_file(f, qmd_config(f))
			testing.expectf(t, strings.contains(got, "Notes on food.") && strings.contains(got, `context: {"/": "a"}`), "left is\n%s", got, loc = loc)
			testing.expect(t, !os.exists(join(f, "state", "qmd-config-refused")), "no copy is left of contexts that stayed", loc = loc)
		}
	}
	write_file(f, join(f, "qmd-context-fail"), "error: database is locked\n")
	expect_kept(t, f, "database is locked")
	expect_no_err(f, os.remove(join(f, "qmd-context-fail")), "unlock the database")
	expect_no_err(f, os.remove(join(f, "qmd")), "lose qmd")
	expect_kept(t, f, "cannot start")

	expect_no_err(f, os.symlink(self_exe(f), join(f, "qmd")), "link qmd again")
	r := searching(f, "refresh")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.err, "ravnix-wiki: a new index.yml for qmd: kept the global context and the contexts of wiki\n")
	testing.expect(t, strings.contains(read_file(f, qmd_config(f)), "Trips/**/*.md"))
}

@(test)
refresh_without_records_has_no_such_collection :: proc(t: ^testing.T) {
	f := search_fixture(t, {"records", "[]"}, {"also", "[]"}, {"rerank", "null"}, {"expand", "null"})
	defer fixture_destroy(f)
	r := searching(f, "refresh")
	testing.expectf(t, r.code == 0, "refresh exits 0: %s", r.err)
	got := read_file(f, qmd_config(f))
	testing.expect(t, !strings.contains(got, "records:"))
	testing.expect(t, !strings.contains(got, "rerank:"))
	testing.expect(t, !strings.contains(got, "generate:"))
	testing.expect(t, strings.contains(got, `pattern: "Garden/**/*.md,Kitchen/**/*.md,Private/**/*.md"`))
}

@(test)
refresh_without_a_change_writes_and_says_nothing :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	before := snapshot_tree(f, f.vault)
	r := searching(f, "refresh")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.out, "")
	testing.expect_value(t, r.err, "")
	testing.expect(t, !os.exists(join(f, "check-log")))
	expect_snapshots_equal(t, before, snapshot_tree(f, f.vault))
	testing.expect_value(t, len(commit_calls(f)), 0)
}

@(test)
refresh_after_a_change_writes_the_index_and_checks_the_vault :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "qmd-update-out"), CHANGED)
	write_file(f, join(f, "qmd-embed-out"), EMBEDDED)
	kitchen_before := text_of(f, "Kitchen/Kitchen.md")
	r := searching(f, "refresh")
	testing.expectf(t, r.code == 0, "refresh exits 0: %s", r.err)
	testing.expect(t, strings.contains(r.out, "4 changes in the search index"))
	testing.expect(t, strings.contains(text_of(f, "Index.md"), "[[Kitchen]] (1 note): Recipes and supplies."))
	testing.expect_value(t, read_file(f, join(f, "check-log")), "checked\n")
	// Never hubs, which writes into notes.
	testing.expect_value(t, text_of(f, "Kitchen/Kitchen.md"), kitchen_before)
}

@(test)
refresh_index_only_runs_qmd_and_nothing_after_a_change :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "qmd-update-out"), CHANGED)
	write_file(f, join(f, "qmd-embed-out"), EMBEDDED)
	before := snapshot_tree(f, f.vault)
	r := searching(f, "refresh", "--index-only")
	testing.expectf(t, r.code == 0, "refresh exits 0: %s", r.err)
	testing.expect_value(t, r.out, "4 changes in the search index\n")
	testing.expect_value(t, r.err, "")
	calls := qmd_calls(f)
	testing.expect_value(t, len(calls), 2)
	if len(calls) == 2 {
		testing.expect_value(t, calls[0], "update\n")
		testing.expect_value(t, calls[1], "embed\n")
	}
	// No step index, no commit and no check.
	testing.expect(t, !os.exists(join(f, "check-log")))
	testing.expect_value(t, len(commit_calls(f)), 0)
	expect_snapshots_equal(t, before, snapshot_tree(f, f.vault))
	testing.expect(t, !os.exists(join(f, "state", wiki.OWED_NAME)))
}

@(test)
refresh_index_only_clears_the_mark_of_a_run_that_ended_early :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "qmd-update-out"), CHANGED)
	write_file(f, join(f, "qmd-update-fail"), "qmd: made-up trouble\n")
	testing.expect_value(t, searching(f, "refresh", "--index-only").code, 1)
	testing.expect(t, os.exists(join(f, "state", wiki.OWED_NAME)))

	expect_no_err(f, os.remove(join(f, "qmd-update-fail")), "mend qmd")
	write_file(f, join(f, "qmd-update-out"), UNCHANGED)
	r := searching(f, "refresh", "--index-only")
	testing.expectf(t, r.code == 0, "refresh exits 0: %s", r.err)
	testing.expect(t, !os.exists(join(f, "state", wiki.OWED_NAME)))
	testing.expect(t, !os.exists(join(f, "vault", "Index.md")))
	testing.expect(t, !os.exists(join(f, "check-log")))
}

@(test)
refresh_takes_nothing_but_index_only_once :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	for args in ([][]string{{"refresh", "--now"}, {"refresh", "--index-only", "--index-only"}, {"refresh", "--index-only", "x"}}) {
		r := searching(f, ..args)
		testing.expect_value(t, r.code, wiki.EX_USAGE)
		testing.expect(t, strings.contains(r.err, "refresh takes only --index-only"), r.err)
	}
	testing.expect_value(t, len(qmd_calls(f)), 0)
}

// The night's run may hold the lock for longer than a refresh waits. The
// change stays owed, and the next refresh writes the index.
@(test)
refresh_leaves_the_index_to_the_next_one_while_another_run_holds_the_lock :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "qmd-update-out"), CHANGED)
	write_file(f, join(f, "qmd-embed-out"), EMBEDDED)
	fd, result, why := wiki.lock_state(f.state, 0)
	testing.expectf(t, result == .Ok, "the test holds the lock: %s", why)
	r := searching(f, "refresh")
	testing.expectf(t, r.code == 0, "refresh exits 0: %s", r.err)
	testing.expect(t, strings.contains(r.err, "the next refresh writes the index"), r.err)
	testing.expect(t, !os.exists(join(f, "vault", "Index.md")))
	testing.expect(t, os.exists(join(f, "state", wiki.OWED_NAME)))

	// A check that does not work is still a failure of the refresh.
	write_file(f, join(f, "check-out"), "no summary\n")
	write_file(f, join(f, "check-fail"), "")
	testing.expect_value(t, searching(f, "refresh").code, 1)
	expect_no_err(f, os.remove(join(f, "check-fail")), "mend the check")

	wiki.unlock_state(fd)
	write_file(f, join(f, "qmd-update-out"), UNCHANGED)
	r = searching(f, "refresh")
	testing.expectf(t, r.code == 0, "refresh exits 0: %s", r.err)
	testing.expect(t, strings.contains(text_of(f, "Index.md"), "[[Kitchen]] (1 note)"))
	testing.expect(t, !os.exists(join(f, "state", wiki.OWED_NAME)))
}

// The night's run warns of it in the log note. A line there by the refresh
// would be the change that starts the next one.
@(test)
refresh_keeps_the_warning_of_a_listed_folder_out_of_the_log_note :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	config(f, `{"areas": ["Kitchen"], "closed": [], "counted": [], "listed": ["Ideas"]}`)
	note(f, "Ideas/Lamp.md", "description: A lamp from a jar.")
	write_file(f, join(f, "qmd-update-out"), CHANGED)
	r := searching(f, "refresh")
	testing.expectf(t, r.code == 0, "refresh exits 0: %s", r.err)
	testing.expect(t, strings.contains(r.err, "no line for the listed folder Ideas"), r.err)
	testing.expect(t, !strings.contains(read_file(f, log_abs(f)), "Warning"))
}

@(test)
refresh_goes_on_when_qmd_leaves_notes_without_an_embedding :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "qmd-update-out"), CHANGED)
	write_file(f, join(f, "qmd-embed-out"), LEFT_OUT)
	r := searching(f, "refresh")
	testing.expect_value(t, r.code, 0)
	testing.expect(t, strings.contains(r.err, "4 chunks still failed after retries"))
	testing.expect(t, strings.contains(r.err, "a.md#0 (1 attempts): Remote model request failed"))
	// The keywords are searchable, so the rest goes on.
	testing.expect(t, os.exists(join(f, "vault", "Index.md")))
	testing.expect_value(t, read_file(f, join(f, "check-log")), "checked\n")
}

@(test)
refresh_stops_when_qmd_fails_to_update :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "qmd-update-out"), CHANGED)
	write_file(f, join(f, "qmd-update-fail"), "qmd: made-up trouble\n")
	r := searching(f, "refresh")
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.contains(r.err, "made-up trouble"))
	testing.expect_value(t, len(qmd_calls(f)), 1)
	testing.expect(t, !os.exists(join(f, "vault", "Index.md")))

	// It may have stored the change before it failed, so the next run does
	// what comes after one.
	expect_no_err(f, os.remove(join(f, "qmd-update-fail")), "mend qmd")
	write_file(f, join(f, "qmd-update-out"), UNCHANGED)
	r = searching(f, "refresh")
	testing.expectf(t, r.code == 0, "refresh exits 0: %s", r.err)
	testing.expect(t, os.exists(join(f, "vault", "Index.md")))
}

@(test)
refresh_fails_when_qmd_says_nothing_it_knows :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "qmd-update-out"), "All good, in new words.\n")
	r := searching(f, "refresh")
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.contains(r.err, "qmd update"))
}

// The log notes are indexed too, so a line for every run that cannot write
// would be the change that starts the next.
@(test)
refresh_tells_the_log_note_only_what_it_wrote :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "qmd-update-out"), CHANGED)
	copy := "Index (conflicted copy 2026-12-19 120000).md"
	note(f, "Index.md", "generated: ravnix-wiki", "description: The old index.")
	note(f, copy, "description: Another index.")
	before := snapshot_tree(f, f.vault)
	for _ in 0 ..< 2 {
		r := searching(f, "refresh")
		testing.expect_value(t, r.code, 1)
		testing.expect(t, strings.contains(r.err, "`Index.md` skipped"))
		expect_snapshots_equal(t, before, snapshot_tree(f, f.vault))
	}
	testing.expect_value(t, len(commit_calls(f)), 0)

	// The change is not lost: the index is written once it can be.
	expect_no_err(f, os.remove(join(f, "vault", copy)), "remove the copy")
	write_file(f, join(f, "qmd-update-out"), UNCHANGED)
	r := searching(f, "refresh")
	testing.expectf(t, r.code == 0, "refresh exits 0: %s", r.err)
	testing.expect(t, strings.contains(text_of(f, "Index.md"), "[[Kitchen]]"))
	testing.expect_value(t, len(commit_calls(f)), 1)
}

@(test)
refresh_without_an_area_leaves_the_log_note_alone :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "qmd-update-out"), CHANGED)
	expect_no_err(f, os.rename(join(f, "vault", "Kitchen"), join(f, "vault", "Cellar")), "rename an area")
	before := snapshot_tree(f, f.vault)
	r := searching(f, "refresh")
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.contains(r.err, "step index failed"))
	expect_snapshots_equal(t, before, snapshot_tree(f, f.vault))
}

@(test)
refresh_leaves_a_configuration_that_is_not_its_own :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	make_dirs(f, join(f, "home"), ".config", "qmd")
	other := "collections:\n  letters:\n    path: /home/me/letters\n"
	write_file(f, qmd_config(f), other)
	r := searching(f, "refresh")
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.contains(r.err, "move it away"))
	testing.expect_value(t, read_file(f, qmd_config(f)), other)
	testing.expect_value(t, len(qmd_calls(f)), 0)
}

// qmd leaves a file without a collection when it is run before a refresh, and
// its own form of this tool's file when the state directory is lost.
@(test)
refresh_takes_over_a_configuration_of_this_vault_alone :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	make_dirs(f, join(f, "home"), ".config", "qmd")
	own := fmt.aprintf("models:\n  embed: x\ncollections:\n  wiki:\n    path: %s\n  log:\n    path: \"%s\"\n", f.vault, f.vault, allocator = f.a)
	for there in ([]string{"collections: {}\nmodels:\n  embed: x\n", own}) {
		_ = os.remove(join(f, "state", "qmd-config"))
		write_file(f, qmd_config(f), there)
		r := searching(f, "refresh")
		testing.expectf(t, r.code == 0, "refresh exits 0: %s", r.err)
		testing.expect(t, strings.contains(read_file(f, qmd_config(f)), "Plans/**/*.md"))
	}
}

// The conversations lie outside the vault, in a collection of their own.
@(test)
refresh_indexes_the_raw_conversations_beside_the_vault :: proc(t: ^testing.T) {
	f := search_fixture(t, {"raw", `"/var/lib/raw"`})
	defer fixture_destroy(f)
	r := searching(f, "refresh")
	testing.expectf(t, r.code == 0, "refresh exits 0: %s", r.err)
	raw := "  raw:\n    path: \"/var/lib/raw\"\n    pattern: \"**/*.md\"\n    ignore: [\"**/*.excalidraw.md\", \"**/*conflicted copy*\"]\n    includeByDefault: false\n"
	got := read_file(f, qmd_config(f))
	testing.expectf(t, strings.has_suffix(got, raw), "the configuration is\n%s", got)

	// They are this tool's as well when the state directory is lost.
	expect_no_err(f, os.remove(join(f, "state", "qmd-config")), "lose the state")
	r = searching(f, "refresh")
	testing.expectf(t, r.code == 0, "refresh exits 0: %s", r.err)

	qmd_finds(f, "raw/claude-code/2026/12/x.md")
	r = searching(f, "search", "-c", "raw", "bread")
	testing.expect_value(t, r.out, "claude-code/2026/12/x.md\n")

	search_config(f, {"raw", `"somewhere"`})
	testing.expect_value(t, searching(f, "refresh").code, 1)
}

@(test)
a_folder_name_that_is_a_pattern_is_refused :: proc(t: ^testing.T) {
	f := search_fixture(t, {"also", `["Plans, old"]`})
	defer fixture_destroy(f)
	r := searching(f, "refresh")
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.contains(r.err, "Plans, old"))
	testing.expect(t, !os.exists(qmd_config(f)))
}

// The collections leave out what is in a folder named reports, and give it to a
// collection that wants another folder above it.
@(test)
a_folder_of_reports_at_the_root_is_not_searched :: proc(t: ^testing.T) {
	for name in ([]string{"archive", "reports"}) {
		f := search_fixture(t, {"also", fmt.tprintf(`["Plans", "%s"]`, name)})
		defer fixture_destroy(f)
		for command in ([][]string{{"refresh"}, {"search", "bread"}}) {
			r := searching(f, ..command)
			testing.expect_value(t, r.code, 1)
			testing.expectf(t, strings.contains(r.err, fmt.tprintf("the folder %q: ", name)), "it says %s", r.err)
		}
		testing.expect(t, !os.exists(qmd_config(f)))
	}
}

@(test)
a_folder_of_reports_below_an_area_is_like_any_other :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	c, why := wiki.parse_config(`{"areas": ["Garden"], "closed": ["Garden/reports"], "counted": []}`)
	testing.expect_value(t, why, "")
	testing.expect_value(t, len(c.closed), 1)
	testing.expect_value(t, wiki.hub_shape_problem("Garden/reports/reports.md"), "")
}

@(test)
search_asks_by_meaning_and_by_the_words_with_a_digit :: proc(t: ^testing.T) {
	f := indexed_fixture(t)
	defer fixture_destroy(f)
	qmd_finds(f, "wiki/Kitchen/Bread, dark.md", "wiki/Garden/Beds.md")
	r := searching(f, "search", "Warum reicht", "mount -a auf host7 (VLAN40) nicht?")
	testing.expectf(t, r.code == 0, "search exits 0: %s", r.err)
	testing.expect_value(t, r.out, "Kitchen/Bread, dark.md\nGarden/Beds.md\n")
	calls := qmd_calls(f)
	testing.expect_value(t, len(calls), 1)
	testing.expect_value(
		t,
		calls[0],
		"query\nvec: Warum reicht mount a auf host7 (VLAN40) nicht?\nlex: host7 VLAN40\n--no-rerank\n--json\n-n\n20\n-c\nwiki\n",
	)
}

@(test)
search_takes_collections_a_number_and_json :: proc(t: ^testing.T) {
	f := indexed_fixture(t)
	defer fixture_destroy(f)
	write_file(f, join(f, "qmd-query-out"), "[{\"file\": \"x\"}]\n")
	r := searching(f, "search", "-n", "12", "-c", "archive", "-c", "records", "-c", "reports", "--json", "--", "--help\nme")
	testing.expectf(t, r.code == 0, "search exits 0: %s", r.err)
	testing.expect_value(t, r.out, "[{\"file\": \"x\"}]\n")
	testing.expect_value(
		t,
		qmd_calls(f)[0],
		"query\nvec: help me\nlex: help me\n--no-rerank\n--json\n-n\n12\n-c\narchive\n-c\nrecords\n-c\nreports\n",
	)
}

@(test)
search_for_a_name_gives_the_note_of_that_name_first :: proc(t: ^testing.T) {
	f := indexed_fixture(t)
	defer fixture_destroy(f)
	qmd_finds(f, "wiki/Garden/Beds.md", "wiki/Kitchen/Rye Bread.md", "wiki/Kitchen/Überbacken – Brot.md")
	r := searching(f, "search", "-n", "2", "überbacken – brot")
	testing.expect_value(t, r.out, "Kitchen/Überbacken – Brot.md\nGarden/Beds.md\n")
	// A dash alone is no keyword.
	testing.expect(t, strings.contains(qmd_calls(f)[0], "\nlex: überbacken brot\n"))

	// Part of a name is not the name.
	r = searching(f, "search", "-n", "2", "Bread")
	testing.expect_value(t, r.out, "Garden/Beds.md\nKitchen/Rye Bread.md\n")
}

// What qmd 2.9.0 prints when a context is set. The snippet ends in half a
// character, as one that qmd cut there does.
@(test)
a_context_is_no_part_of_a_note_s_name :: proc(t: ^testing.T) {
	f := indexed_fixture(t)
	defer fixture_destroy(f)
	write_file(
		f,
		join(f, "qmd-query-out"),
		`[
  {
    "docid": "#5269b4",
    "score": 1,
    "file": "qmd://wiki/Garden/Beds.md",
    "line": 1,
    "title": "Beds",
    "context": "What grows, \"all\" of it\n#1,1.00,qmd://wiki/Garden/None.md",
    "snippet": "@@ -1,3 @@ (0 before, 0 after)\n# Beds \ud83c"
  },
  {
    "docid": "#50daa7",
    "score": 0.5,
    "file": "qmd://wiki/Kitchen/Rye, \"dark\".md",
    "line": 2,
    "title": "Rye",
    "context": "Notes on \"food\", all,\nof them: yes"
  }
]
`,
	)
	r := searching(f, "search", "what rises overnight")
	testing.expectf(t, r.code == 0 && r.err == "", "search exits %d: %s", r.code, r.err)
	testing.expect_value(t, r.out, "Garden/Beds.md\nKitchen/Rye, \"dark\".md\n")
	r = searching(f, "search", "rye, \"dark\"")
	testing.expect_value(t, r.out, "Kitchen/Rye, \"dark\".md\nGarden/Beds.md\n")
}

@(test)
search_prints_ten_notes_unless_told_otherwise :: proc(t: ^testing.T) {
	f := indexed_fixture(t)
	defer fixture_destroy(f)
	notes: [12]string
	for &note, i in notes {
		note = fmt.aprintf("wiki/Kitchen/Bread %d.md", i + 1, allocator = f.a)
	}
	qmd_finds(f, ..notes[:])
	r := searching(f, "search", "what rises overnight")
	testing.expect_value(t, strings.count(r.out, "\n"), 10)
	testing.expect(t, strings.has_suffix(r.out, "Kitchen/Bread 10.md\n"))
}

@(test)
only_a_short_question_is_all_keywords :: proc(t: ^testing.T) {
	f := indexed_fixture(t)
	defer fixture_destroy(f)
	_ = searching(f, "search", "one two three four five \"six")
	_ = searching(f, "search", "one two three four five six seven")
	calls := qmd_calls(f)
	testing.expect(t, strings.contains(calls[0], "\nlex: one two three four five six\n"))
	testing.expect(t, !strings.contains(calls[1], "lex:"))
}

@(test)
search_that_finds_nothing_or_fails_says_so :: proc(t: ^testing.T) {
	f := indexed_fixture(t)
	defer fixture_destroy(f)
	qmd_finds(f)
	r := searching(f, "search", "bread")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.out, "")
	for printed in ([]string{"", "No results found.\n", "{}", "[1]", `[{"docid": "#1"}]`, `[{"file": "Kitchen/Bread.md"}]`}) {
		write_file(f, join(f, "qmd-query-out"), printed)
		r = searching(f, "search", "bread")
		testing.expect_value(t, r.code, 1)
		testing.expect_value(t, r.out, "")
		testing.expect_value(t, r.err, "ravnix-wiki: qmd query did not say what it found\n")
	}
	// What qmd says first is no reason, and a stack trace is none either.
	write_file(
		f,
		join(f, "qmd-query-fail"),
		"Structured search: 1 queries (vec)\n└─ Searching...\n59 |     throw new Error(\"x\");\n\x1b[?25l\x1b[31merror: Remote model request failed\x1b[0m\n      at postModelJson\n",
	)
	r = searching(f, "search", "bread")
	testing.expect_value(t, r.code, 1)
	testing.expectf(t, strings.contains(r.err, "qmd query exited with status 1: error: Remote model request failed\n"), "it says %s", r.err)

	write_file(f, join(f, "qmd-query-fail"), "\x1b[?25lRemote model request aborted\nIf qmd still behaves unexpectedly, run 'qmd doctor' for diagnostics.\n")
	r = searching(f, "search", "bread")
	testing.expectf(t, strings.contains(r.err, "status 1: Remote model request aborted\n"), "it says %s", r.err)
}

// qmd would leave a configuration of its own, with an embedder it downloads.
@(test)
search_before_the_first_refresh_starts_no_qmd :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	r := searching(f, "search", "bread")
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.contains(r.err, "refresh"))
	testing.expect_value(t, len(qmd_calls(f)), 0)
}

@(test)
the_search_commands_refuse_bad_arguments :: proc(t: ^testing.T) {
	f := search_fixture(t)
	defer fixture_destroy(f)
	cases := [][]string {
		{"refresh", "now"},
		{"search"},
		{"search", " \n "},
		{"search", "-"},
		{"search", "-n", "0", "bread"},
		{"search", "-n", "21", "bread"},
		{"search", "-n"},
		{"search", "-c", "cellar", "bread"},
		{"search", "--wat", "bread"},
	}
	for c in cases {
		r := searching(f, ..c)
		testing.expectf(t, r.code == wiki.EX_USAGE, "%v exits %d: %s", c, r.code, r.err)
	}
	testing.expect_value(t, len(qmd_calls(f)), 0)
}

@(test)
a_wrong_search_configuration_stops_both_commands :: proc(t: ^testing.T) {
	cases := []Setting {
		{"qmd", ""},
		{"qmd", "7"},
		{"embed", `"embed.example.org"`},
		{"embed", `"http://embed.example.org/v1"`},
		{"also", `"Plans"`},
		{"also", `["../up"]`},
		{"records", `[7]`},
		{"surprise", "1"},
	}
	for c in cases {
		f := search_fixture(t, c)
		defer fixture_destroy(f)
		for command in ([][]string{{"refresh"}, {"search", "bread"}}) {
			r := searching(f, ..command)
			testing.expectf(t, r.code == 1, "%v with %v exits %d", command, c, r.code)
			testing.expect_value(t, len(lines(f, r.err)), 1)
		}
		testing.expect_value(t, len(qmd_calls(f)), 0)
	}
	f := search_fixture(t)
	defer fixture_destroy(f)
	r := run(f, wiki.STEPS, "refresh")
	testing.expect_value(t, r.code, 1)
	testing.expect(t, strings.contains(r.err, "--search"))
}
