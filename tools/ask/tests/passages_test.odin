// What of the found notes goes to the model.
package ask_tests

import "core:fmt"
import "core:strings"
import "core:testing"
import "core:unicode/utf8"
import ask ".."

APPLES :: ask.Note {
	path  = "Garden/Apples.md",
	title = "Apples",
	text  = "Trees by the wall, planted when the house was built.\n\n## Water\n\nTen liters a week in the summer, none of it in the winter.\n\n## Compost\n\nThree buckets of compost in March, around the trunk.\n",
}

@(test)
the_passage_with_the_words_comes_first :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	bread := ask.Note{path = "Kitchen/Bread.md", title = "Bread", text = "Flour, water and salt, and a night of patience in the cold."}
	found := ask.passages("How much compost do the trees get?", {bread, APPLES}, 12_000)
	if !testing.expect(t, len(found) == 4) {
		return
	}
	testing.expect_value(t, found[0].section, "Compost")
	testing.expect_value(t, found[0].source.place, "Garden/Apples.md")
	expect_has(t, found[0].text, "Three buckets")

	// A long word also finds one that starts like it.
	found = ask.passages("Kompostierung", {bread, {path = "K.md", title = "K", text = "Vom Kompostieren und allem, was dazu gehört im Garten."}}, 12_000)
	testing.expect_value(t, found[0].source.place, "K.md")
}

@(test)
notes_found_by_meaning_need_no_common_word :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	found := ask.passages("Wie oft gieße ich?", {APPLES}, 12_000)
	testing.expect_value(t, len(found), 3)
	testing.expect_value(t, len(ask.passages("Wie oft?", {}, 12_000)), 0)
	testing.expect_value(t, len(ask.passages("", {APPLES}, 12_000)), 3)
}

@(test)
a_note_gives_three_passages_and_all_stay_in_the_budget :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	notes: [5]ask.Note
	for &n, i in notes {
		n = {path = fmt.aprintf("N%d.md", i), title = "N", text = strings.repeat("Äpfel brauchen Wasser. ", 2000)}
	}
	found := ask.passages("Äpfel Wasser", notes[:], 12_000)
	count: map[string]int
	total := 0
	for p in found {
		count[p.source.place] += 1
		size := utf8.rune_count_in_string(p.text)
		testing.expect(t, size <= 3000 && utf8.valid_string(p.text))
		total += size
	}
	testing.expect_value(t, len(found), 4)
	testing.expect(t, total <= 12_000)
	for _, n in count {
		testing.expect(t, n <= 3)
	}
	testing.expect_value(t, len(ask.sources_of(found)), len(count))

	// What does not fit makes room for a shorter one.
	short := ask.Note{path = "S.md", title = "S", text = "Wasser steht im Keller, zwei Kisten, neben der Treppe."}
	found = ask.passages("Äpfel", {notes[0], short}, 3100)
	testing.expect_value(t, len(found), 2)
}

@(test)
a_note_is_cut_at_its_headings_only :: proc(t: ^testing.T) {
	f := fixture(t)
	defer fixture_destroy(f)
	context.allocator = f.a
	text := "# Pump\n\nThe pump stands in the cellar beside the stairs.\n\n```sh\n# start it once in the spring, never twice\npump --start\n```\n\n#tag and more words that belong to the same part\n"
	found := ask.passages("pump", {{path = "P.md", title = "P", text = text}}, 12_000)
	testing.expect_value(t, len(found), 1)
	testing.expect_value(t, found[0].section, "Pump")

	// A note of a few words is not lost, and one without any is.
	found = ask.passages("key", {{path = "K.md", title = "K", text = "Under the mat.\n"}, {path = "E.md", title = "E", text = " \n"}}, 12_000)
	testing.expect_value(t, len(found), 1)
	testing.expect_value(t, found[0].text, "Under the mat.")
}
