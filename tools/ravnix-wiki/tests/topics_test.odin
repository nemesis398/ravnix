// The topic pages: which notes are near a subject, and what is written, against
// a stand-in for the embedding server.
package ravnix_wiki_tests

import "core:fmt"
import "core:math"
import "core:net"
import "core:os"
import "core:strings"
import "core:testing"
import wiki ".."

PAGE :: "Topics/Tools.md"
PAGE_HEAD :: "---\ndescription: \"The notes about Tools, from every area.\"\ngenerated: ravnix-wiki\n---\n\n# Tools\n\n"
TOOLS :: `{"name": "Tools", "sentence": "What one works with in the garden.", "also": ["Bread"], "not": ["Rake"]}`

// The notes of shed in the order they are sent, after the subject. The average is
// 0.488, so each limit has a note just above and one just below it: Spade at 0.195
// and Knife at 0.185, and of those that name the subject Toolbox at 0.135 and
// Toolshed at 0.125.
NEARNESS := []f64{1, 0.9, 0.9, 0.683, 0.623, 0.613, 0, 0, 0.673, 0}

topic_fixture :: proc(t: ^testing.T) -> ^Fixture {
	f := fixture(t)
	make_dir(f, join(f, "home"))
	return f
}

topics :: proc(f: ^Fixture, list: ..string) {
	config(f, fmt.aprintf(`{{"areas":["Garden","Kitchen","Private"],"closed":["Private/Diary"],"counted":[],"topics":[%s]}}`, strings.join(list, ",", f.a), allocator = f.a))
}

// shed is a vault with one note for each rule of the page.
shed :: proc(f: ^Fixture, port: int) {
	topics(f, TOOLS)
	note(f, "Garden/Garden.md", "description: All of it.")
	note(f, "Garden/Rake.md", "description: For leaves.")
	note(f, "Garden/Spade.md", "description: For holes.")
	note(f, "Garden/Toolbox.md", "description: Where things live.")
	note(f, "Garden/Toolshed.md", "description: It leaks.")
	note(f, "Kitchen/Kitchen.md", "description: Recipes.")
	note(f, "Kitchen/Bread.md", "description: Dough.")
	note(f, "Kitchen/Knife.md", "description: Sharp.")
	note(f, "Private/Private.md", "description: Not for everyone.")
	note(f, "Private/Diary/Monday.md", "description: A day with tools.")
	embeds_at(f, port)
}

embeds_at :: proc(f: ^Fixture, port: int) {
	search_config(f, {"embed", fmt.aprintf(`"http://127.0.0.1:%d/v1#made-up"`, port, allocator = f.a)})
}

// vectors is the server's answer, a vector for each text whose similarity to the
// first one is the number given. The last text comes first, and they are no unit
// vectors, since neither is promised.
vectors :: proc(f: ^Fixture, near: ..f64) -> string {
	b := strings.builder_make(f.a)
	#reverse for x, i in near {
		fmt.sbprintf(&b, `%s{{"index":%d,"embedding":[%.6f,%.6f]}}`, "," if i < len(near) - 1 else "", i, 2 * x, 2 * math.sqrt(1 - x * x))
	}
	return strings.concatenate({`{"object":"list","data":[`, strings.to_string(b), "]}"}, f.a)
}

topic_block :: proc(f: ^Fixture, number: int, areas: ..string) -> string {
	return fmt.aprintf(
		"<!-- wiki-notes:begin -->\n\n> [!abstract] Notes (%d)\n>\n%s> *Written by `ravnix-wiki`: the notes near this subject in meaning, and the ones `.ravnix-wiki.json` names.*\n\n<!-- wiki-notes:end -->",
		number,
		strings.concatenate(areas, f.a),
		allocator = f.a,
	)
}

SHED_GARDEN :: "> **Garden**\n>\n> - [[Spade]]: For holes.\n> - [[Toolbox]]: Where things live.\n>\n"
SHED_KITCHEN :: "> **Kitchen**\n>\n> - [[Bread]]: Dough.\n>\n"

@(test)
a_topic_page_lists_the_near_notes_by_area :: proc(t: ^testing.T) {
	f := topic_fixture(t)
	defer fixture_destroy(f)
	s := server_start(t, {{status = 200, body = vectors(f, ..NEARNESS)}})
	defer server_stop(s)
	shed(f, s.port)
	r := searching(f, "run", "topics")
	testing.expectf(t, r.code == 0 && r.err == "", "run exits %d: %s", r.code, r.err)
	page := strings.concatenate({PAGE_HEAD, topic_block(f, 3, SHED_GARDEN, SHED_KITCHEN), "\n"}, f.a)
	expect_text(f, PAGE, page)
	testing.expect_value(t, r.out, "03:30 [[Tools]]: written. Source: ravnix-wiki (topics).\n")

	if !testing.expect_value(t, len(s.requests), 1) {
		return
	}
	testing.expect_value(t, s.requests[0].line, "POST /v1/embeddings HTTP/1.1")
	body := s.requests[0].body
	start := `{"model":"made-up","input":["Instruct: Given the name of a topic, retrieve the notes that are about this topic\u000aQuery: Tools: What one works with in the garden.","Garden\u000aAll of it.\u000aText.","Rake\u000a`
	testing.expectf(t, strings.has_prefix(body, start), "the request is %s", body)
	testing.expect(t, !strings.contains(body, "Monday"), "a note of a closed folder is not sent")

	// The same notes again write nothing.
	again := searching(f, "run", "topics")
	testing.expect_value(t, again.out, "nothing to write\n")
	expect_text(f, PAGE, page)
}

@(test)
the_notes_of_a_reports_folder_are_on_no_topic_page :: proc(t: ^testing.T) {
	f := topic_fixture(t)
	defer fixture_destroy(f)
	s := server_start(t, {{status = 200, body = vectors(f, ..NEARNESS)}})
	defer server_stop(s)
	shed(f, s.port)
	// Not even a name in `also` puts a report on a page, and that name is no
	// missing note. One is in a folder below a note's folder too.
	topics(f, `{"name": "Tools", "sentence": "What one works with in the garden.", "also": ["Bread", "Mowing"], "not": ["Rake"]}`)
	note(f, "Garden/reports/Mowing.md", "description: A tool for the lawn.")
	note(f, "Garden/reports/2026/Digging.md", "description: Spades and tools.")
	note(f, "Kitchen/Bread/reports/Proofing.md", "description: Dough and tools.")
	r := searching(f, "run", "topics")
	testing.expectf(t, r.code == 0 && r.err == "", "run exits %d: %s", r.code, r.err)
	page := strings.concatenate({PAGE_HEAD, topic_block(f, 3, SHED_GARDEN, SHED_KITCHEN), "\n"}, f.a)
	expect_text(f, PAGE, page)
	if testing.expect_value(t, len(s.requests), 1) {
		body := s.requests[0].body
		testing.expect(t, !strings.contains(body, "Mowing") && !strings.contains(body, "Digging") && !strings.contains(body, "Proofing"), "a report is not sent")
	}
}

@(test)
a_topic_page_keeps_what_a_person_wrote :: proc(t: ^testing.T) {
	f := topic_fixture(t)
	defer fixture_destroy(f)
	s := server_start(t, {{status = 200, body = vectors(f, ..NEARNESS)}})
	defer server_stop(s)
	shed(f, s.port)
	before := PAGE_HEAD + "My own words.\r\n\n"
	after := "\n\n## Mine\n\nMore, without a newline at its end"
	raw(f, PAGE, strings.concatenate({before, topic_block(f, 1, "> **Garden**\n>\n> - [[Old]]: Gone.\n>\n"), after}, f.a))
	r := searching(f, "run", "topics")
	testing.expectf(t, r.code == 0, "run exits %d: %s", r.code, r.err)
	expect_text(f, PAGE, strings.concatenate({before, topic_block(f, 3, SHED_GARDEN, SHED_KITCHEN), after}, f.a))

	// A page without the mark in its frontmatter is someone else's.
	theirs := "---\ndescription: Mine.\n---\n\nText.\n"
	raw(f, PAGE, theirs)
	r = searching(f, "run", "topics")
	testing.expect_value(t, r.code, 1)
	testing.expectf(t, strings.contains(r.err, "Topics/Tools.md is not this tool's"), "it says %s", r.err)
	expect_text(f, PAGE, theirs)
}

@(test)
a_topic_page_with_a_conflicted_copy_is_skipped :: proc(t: ^testing.T) {
	f := topic_fixture(t)
	defer fixture_destroy(f)
	s := server_start(t, {{status = 200, body = vectors(f, ..NEARNESS)}})
	defer server_stop(s)
	shed(f, s.port)
	raw(f, PAGE, PAGE_HEAD)
	raw(f, "Topics/Tools (conflicted copy 2026-12-19).md", PAGE_HEAD)
	r := searching(f, "run", "topics")
	testing.expect_value(t, r.code, 1)
	testing.expectf(t, strings.contains(r.err, "`Topics/Tools.md` skipped"), "it says %s", r.err)
	expect_text(f, PAGE, PAGE_HEAD)
}

@(test)
a_listed_note_that_is_gone_is_a_warning :: proc(t: ^testing.T) {
	f := topic_fixture(t)
	defer fixture_destroy(f)
	s := server_start(t, {{status = 200, body = vectors(f, ..NEARNESS)}})
	defer server_stop(s)
	shed(f, s.port)
	topics(f, `{"name": "Tools", "sentence": "What one works with.", "also": ["Bread", "Scythe"], "not": ["Rake", "Hoe"]}`)
	r := searching(f, "run", "topics")
	testing.expect_value(t, r.code, 0)
	page := strings.concatenate({PAGE_HEAD, topic_block(f, 3, SHED_GARDEN, SHED_KITCHEN), "\n"}, f.a)
	expect_text(f, PAGE, page)
	ALSO :: "the topic Tools names `Scythe` in `also`, and the wiki has no such note"
	NOT :: "the topic Tools names `Hoe` in `not`, and the wiki has no such note"
	testing.expect_value(t, r.err, "ravnix-wiki: " + ALSO + "\nravnix-wiki: " + NOT + "\n")
	testing.expect_value(t, r.out, "03:30 [[Tools]]: written. Warning: " + ALSO + ". Warning: " + NOT + ". Source: ravnix-wiki (topics).\n")

	// It is said again each night until someone corrects the list.
	r = searching(f, "run", "topics")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.out, "03:30 Warning: " + ALSO + ". Warning: " + NOT + ". Source: ravnix-wiki (topics).\n")
}

@(test)
a_note_is_sent_with_its_first_words_and_without_generated_text :: proc(t: ^testing.T) {
	f := topic_fixture(t)
	defer fixture_destroy(f)
	s := server_start(t, {{status = 200, body = vectors(f, 1, 0)}})
	defer server_stop(s)
	topics(f, TOOLS)
	make_dirs(f, f.vault, "Kitchen")
	expect_no_err(f, os.make_directory_all(in_vault(f, "Private/Diary")), "make the closed folder")
	long := strings.repeat("ü", 600, f.a)
	raw(f, "Garden/Long.md", strings.concatenate({"---\ndescription: Much.\n---\n\n%% a\nremark %%", block(f, 1, "[[Old]]: line"), "\n", long, "\n"}, f.a))
	embeds_at(f, s.port)
	r := searching(f, "run", "topics")
	testing.expectf(t, len(s.requests) == 1, "one request: %s", r.err)
	if len(s.requests) != 1 {
		return
	}
	want := strings.concatenate({`"Long\u000aMuch.\u000a`, strings.repeat("ü", 500, f.a), `"]}`}, f.a)
	testing.expectf(t, strings.has_suffix(s.requests[0].body, want), "the request is %s", s.requests[0].body)
}

@(test)
many_notes_go_in_several_requests :: proc(t: ^testing.T) {
	f := topic_fixture(t)
	defer fixture_destroy(f)
	first, second: [32]f64
	first[0] = 1
	second[2] = 0.9 // the 34th text: the subject, then Garden/N00 to N39
	s := server_start(t, {{status = 200, body = vectors(f, ..first[:])}, {status = 200, body = vectors(f, ..second[:9])}})
	defer server_stop(s)
	topics(f, `{"name": "Far", "sentence": "Away."}`)
	make_dirs(f, f.vault, "Kitchen")
	expect_no_err(f, os.make_directory_all(in_vault(f, "Private/Diary")), "make the closed folder")
	for i in 0 ..< 40 {
		note(f, fmt.aprintf("Garden/N%02d.md", i, allocator = f.a), "description: One.")
	}
	embeds_at(f, s.port)
	r := searching(f, "run", "topics")
	testing.expectf(t, r.code == 0, "run exits %d: %s", r.code, r.err)
	testing.expect_value(t, len(s.requests), 2)
	testing.expectf(t, strings.contains(text_of(f, "Topics/Far.md"), "Notes (1)\n>\n> **Garden**\n>\n> - [[N33]]: One.\n"), "the page is %s", text_of(f, "Topics/Far.md"))
}

@(test)
without_the_server_the_pages_stay_as_they_are :: proc(t: ^testing.T) {
	f := topic_fixture(t)
	defer fixture_destroy(f)
	port, socket := silent_port(t)
	defer net.close(socket)
	shed(f, port)
	page := strings.concatenate({PAGE_HEAD, topic_block(f, 1, SHED_KITCHEN), "\n"}, f.a)
	raw(f, PAGE, page)
	r := searching(f, "run", "topics")
	testing.expect_value(t, r.code, 1)
	testing.expect_value(t, r.err, "ravnix-wiki: step topics failed: the notes could not be compared: the model's server cannot be reached\n")
	expect_text(f, PAGE, page)

	// An answer that is wrong in one vector is no answer.
	good := vectors(f, ..NEARNESS)
	spoiled :: proc(f: ^Fixture, good, old, new: string) -> string {
		testing.expectf(f.t, strings.count(good, old) == 1, "%s is once in %s", old, good)
		text, _ := strings.replace(good, old, new, 1, f.a)
		return text
	}
	LAST :: `{"index":9,"embedding":[0.000000,2.000000]}`
	for answer in ([]string {
			vectors(f, 1, 0),
			`{"data":[]}`,
			"no JSON",
			spoiled(f, good, LAST, `{"index":10,"embedding":[0,2]}`),
			spoiled(f, good, LAST, `{"index":8,"embedding":[0,2]}`),
			spoiled(f, good, LAST, `{"index":9,"embedding":[0,2,1]}`),
			spoiled(f, good, LAST, `{"index":9,"embedding":[0,0]}`),
			spoiled(f, good, LAST, `{"index":9,"embedding":[0,1e999]}`),
			spoiled(f, good, LAST, `{"index":9,"embedding":[0,null]}`),
		}) {
		s := server_start(t, {{status = 200, body = answer}})
		embeds_at(f, s.port)
		r = searching(f, "run", "topics")
		server_stop(s)
		testing.expect_value(t, r.code, 1)
		testing.expectf(t, strings.contains(r.err, "the notes could not be compared: the server "), "it says %s", r.err)
		expect_text(f, PAGE, page)
	}
}

@(test)
without_topics_the_step_asks_nothing :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f)
	note(f, "Garden/Garden.md", "description: All of it.")
	// There is no --search here either.
	r := run_steps(f, "topics")
	testing.expectf(t, r.code == 0 && r.err == "", "run exits %d: %s", r.code, r.err)
	testing.expect(t, !os.exists(in_vault(f, "Topics")))

	make_dir(f, in_vault(f, "Kitchen"))
	topics(f, TOOLS)
	r = run_steps(f, "topics")
	testing.expect_value(t, r.code, 1)
	testing.expectf(t, strings.contains(r.err, "--search FILE"), "it says %s", r.err)
}

@(test)
a_wrong_topic_is_refused :: proc(t: ^testing.T) {
	Case :: struct {
		list, why: string,
	}
	for c in ([]Case {
			{`7`, "topics holds something that is no object"},
			{`{"name": "Tools"}`, `topics: the key "sentence" is missing`},
			{`{"name": "Tools", "sentence": "A.", "alos": []}`, `topics: the key "alos" is unknown`},
			{`{"name": "Tools", "sentence": " "}`, "topics: sentence is no text"},
			{`{"name": "Tools", "sentence": "A\nB"}`, "topics: sentence is not plain text on one line"},
			{`{"name": "a/b", "sentence": "A."}`, `the topic "a/b" is no name for a note`},
			{`{"name": "a\"b", "sentence": "A."}`, `is no name for a note`},
			{`{"name": "Tools", "sentence": "A.", "also": "Rake"}`, "the topic Tools: also is no list"},
			{`{"name": "Tools", "sentence": "A.", "also": ["Rake"], "not": ["Rake"]}`, `the topic Tools names "Rake" in also and in not`},
			{"{\"name\": \"Tools\", \"sentence\": \"A.\", \"also\": [\"a` %% b\"]}", "is no name for a note"},
			{TOOLS + "," + TOOLS, `the topic "Tools" is named twice`},
		}) {
		f := fixture(t)
		defer fixture_destroy(f)
		topics(f, c.list)
		r := run_steps(f, "topics")
		testing.expect_value(t, r.code, 1)
		testing.expectf(t, strings.contains(r.err, c.why), "%s gives %s", c.list, r.err)
		// The other steps do not need it.
		r = run_steps(f, "index")
		testing.expectf(t, !strings.contains(r.err, "topic"), "index says %s", r.err)
	}
}

@(test)
a_name_counts_where_a_word_begins_with_it :: proc(t: ^testing.T) {
	context.allocator = context.temp_allocator
	testing.expect(t, wiki.names_subject("Backups", "The backup of the oven"))
	testing.expect(t, wiki.names_subject("Backups", "X1 (Backupplan)"))
	testing.expect(t, !wiki.names_subject("Backups", "A nobackup flag"))
	testing.expect(t, wiki.names_subject("DNS", "Split dns at home"))
	testing.expect(t, !wiki.names_subject("DNS", "The DN of an entry"))
	testing.expect(t, wiki.names_subject("Übung", "Viele übungen am Tag"))
	testing.expect(t, wiki.names_subject("Networking basics", "networking basic"))
}

GONE :: "the topic page `Topics/Rope.md` has no subject in `.ravnix-wiki.json` any more"

@(test)
a_page_without_a_subject_is_a_warning_and_stays :: proc(t: ^testing.T) {
	f := topic_fixture(t)
	defer fixture_destroy(f)
	s := server_start(t, {{status = 200, body = vectors(f, ..NEARNESS)}})
	defer server_stop(s)
	shed(f, s.port)
	gone := "---\ndescription: \"The notes about Rope, from every area.\"\ngenerated: ravnix-wiki\n---\n\n# Rope\n\nMine.\n"
	raw(f, "Topics/Rope.md", gone)
	// Not its own: no mark, the mark in the text, a conflicted copy, a folder.
	raw(f, "Topics/Mine.md", "---\ndescription: Mine.\n---\n\nText.\n")
	raw(f, "Topics/Body.md", "---\ndescription: Mine.\n---\n\ngenerated: ravnix-wiki\n")
	raw(f, "Topics/Rope (conflicted copy 2026-12-19).md", gone)
	raw(f, "Topics/Notes.txt", gone)
	make_dir(f, in_vault(f, "Topics/Old.md"))
	r := searching(f, "run", "topics")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.err, "ravnix-wiki: " + GONE + "\n")
	testing.expect_value(t, r.out, "03:30 [[Tools]]: written. Warning: " + GONE + ". Source: ravnix-wiki (topics).\n")
	expect_text(f, "Topics/Rope.md", gone)

	// It is said again each night.
	r = searching(f, "run", "topics")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.out, "03:30 Warning: " + GONE + ". Source: ravnix-wiki (topics).\n")
}

@(test)
a_page_without_a_subject_is_told_when_the_vault_names_none :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f)
	note(f, "Garden/Garden.md", "description: All of it.")
	// There is no --search here either.
	testing.expect_value(t, run_steps(f, "topics").code, 0)
	testing.expect(t, !os.exists(in_vault(f, "Topics")), "no folder is made")

	for page in ([]string{"Rope", "Cord"}) {
		raw(f, strings.concatenate({"Topics/", page, ".md"}, f.a), "---\ndescription: Old.\ngenerated: ravnix-wiki\n---\n")
	}
	r := run_steps(f, "topics")
	testing.expect_value(t, r.code, 0)
	CORD :: "the topic page `Topics/Cord.md` has no subject in `.ravnix-wiki.json` any more"
	testing.expect_value(t, r.err, "ravnix-wiki: " + CORD + "\nravnix-wiki: " + GONE + "\n")
	testing.expect_value(t, r.out, "03:30 Warning: " + CORD + ". Warning: " + GONE + ". Source: ravnix-wiki (topics).\n")
	testing.expect(t, os.exists(in_vault(f, "Topics/Rope.md")) && os.exists(in_vault(f, "Topics/Cord.md")), "nothing is deleted")

	// An empty list names none either, and a subject that is there is no news.
	config(f, `{"areas":["Garden"],"closed":[],"counted":[],"topics":[]}`)
	r = run_steps(f, "topics")
	testing.expect_value(t, r.code, 0)
	testing.expect_value(t, r.err, "ravnix-wiki: " + CORD + "\nravnix-wiki: " + GONE + "\n")
}

@(test)
a_topics_folder_that_is_no_folder_fails_the_step :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	config(f)
	note(f, "Garden/Garden.md", "description: All of it.")
	write_file(f, in_vault(f, "Topics"), "a file\n")
	r := run_steps(f, "topics")
	testing.expect_value(t, r.code, 1)
	testing.expectf(t, strings.contains(r.err, "Topics is not a directory"), "it says %s", r.err)
}

@(test)
a_wrong_topic_list_tells_of_no_page_without_a_subject :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	topics(f, `7`)
	note(f, "Garden/Garden.md", "description: All of it.")
	raw(f, "Topics/Rope.md", "---\ngenerated: ravnix-wiki\n---\n")
	r := run_steps(f, "topics")
	testing.expect_value(t, r.code, 1)
	testing.expectf(t, !strings.contains(r.err, "Rope"), "it says %s", r.err)
}
