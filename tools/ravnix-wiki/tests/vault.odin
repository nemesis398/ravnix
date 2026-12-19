// A vault with areas for the tests of the steps index and hubs.
package ravnix_wiki_tests

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import wiki ".."

CONFIG :: `{
  "areas": ["Garden", "Kitchen", "Private"],
  "closed": ["Private/Diary"],
  "counted": [
    { "type": "recipe", "one": "recipe", "many": "recipes" },
    { "type": "seed", "one": "seed packet", "many": "seed packets" }
  ]
}
`

config :: proc(f: ^Fixture, text := CONFIG) {
	write_file(f, join(f, "vault", ".ravnix-wiki.json"), text)
	if text == CONFIG && !os.exists(in_vault(f, "Private/Diary")) {
		expect_no_err(f, os.make_directory_all(in_vault(f, "Private/Diary")), "make the closed folder")
	}
}

in_vault :: proc(f: ^Fixture, path: string) -> string {
	return join(f, "vault", path)
}

// raw writes a note's whole text and makes the folders above it.
raw :: proc(f: ^Fixture, path, text: string) {
	full := in_vault(f, path)
	dir := full[:strings.last_index_byte(full, '/')]
	if !os.exists(dir) {
		expect_no_err(f, os.make_directory_all(dir), "make the note's folder")
	}
	write_file(f, full, text)
}

// note writes a note whose frontmatter holds the lines given.
note :: proc(f: ^Fixture, path: string, front: ..string) {
	raw(f, path, strings.concatenate({"---\n", strings.join(front, "\n", f.a), "\n---\n\nText.\n"}, f.a))
}

text_of :: proc(f: ^Fixture, path: string) -> string {
	return read_file(f, in_vault(f, path))
}

block :: proc(f: ^Fixture, number: int, list: ..string) -> string {
	b := strings.builder_make(f.a)
	fmt.sbprintf(&b, "<!-- wiki-notes:begin -->\n\n> [!abstract]- Notes (%d)\n>\n", number)
	for line in list {
		fmt.sbprintf(&b, "> - %s\n", line)
	}
	if len(list) > 0 {
		strings.write_string(&b, ">\n")
	}
	strings.write_string(&b, "> *Written by `ravnix-wiki` from each note's `description`.*\n\n<!-- wiki-notes:end -->")
	return strings.to_string(b)
}

EMPTY :: "<!-- wiki-notes:begin -->\n\n<!-- wiki-notes:end -->"

INDEX_HEAD :: "---\n" +
	"description: \"Every area and hub of the wiki, with its number of notes. A hub lists its own notes.\"\n" +
	"generated: ravnix-wiki\n" +
	"---\n" +
	"\n" +
	"# Index\n" +
	"\n" +
	"One line per area and hub. The notes of a hub are in the block at the end of its page. `ravnix-wiki` writes this page: change a note's `description`, not a line here.\n"

expect_text :: proc(f: ^Fixture, path, want: string) {
	got := text_of(f, path)
	testing.expectf(f.t, got == want, "%s is\n%s\nnot\n%s", path, got, want)
}

// kitchen writes the README's example: a hub with parts, a hub below it, a
// folder note with parts alone, and counted notes in a folder of their own.
kitchen :: proc(f: ^Fixture) {
	note(f, "Kitchen/Kitchen.md", "description: Recipes and supplies.")
	note(f, "Kitchen/Baking/Baking.md", "description: Doughs, ovens and times.")
	note(f, "Kitchen/Baking/Bread.md", "description: Why the dough rests twice.")
	note(f, "Kitchen/Baking/Ovens/Ovens.md", "description: What each oven does badly.")
	note(f, "Kitchen/Baking/Ovens/Steam.md", "description: How much water.")
	note(f, "Kitchen/Baking/Sourdough/Sourdough.md", "description: How to start one and keep it alive.")
	for name in ([]string{"Day 1", "Day 2", "Flour"}) {
		note(f, fmt.aprintf("Kitchen/Baking/Sourdough/Sourdough – %s.md", name, allocator = f.a), "description: A part.")
	}
	note(f, "Kitchen/Baking/Baking – Times.md", "description: A part.")
	// A part that is a folder note, with a part of its own, and a counted
	// type on a part, which stays a part.
	note(f, "Kitchen/Baking/Baking – Tins/Baking – Tins.md", "description: A part.")
	note(f, "Kitchen/Baking/Baking – Tins/Baking – Tins – Round.md", "description: A part of a part.")
	note(f, "Kitchen/Baking/old/Baking – Crumbs.md", "type: recipe", "description: A part.")
	for i in 1 ..= 5 {
		note(f, fmt.aprintf("Kitchen/Baking/recipes/R%d.md", i, allocator = f.a), "type: recipe", "description: A recipe.")
	}
}

BAKING_LINES := []string {
	"[[Bread]]: Why the dough rests twice.",
	"[[Ovens]] (1 note): What each oven does badly.",
	"[[Sourdough]] (3 parts): How to start one and keep it alive.",
	"4 parts of this note, named `Baking – …`",
	"5 recipes, notes with `type: recipe`",
}

run_steps :: proc(f: ^Fixture, args: ..string) -> Result {
	all := make([dynamic]string, 0, 1 + len(args), f.a)
	append(&all, "run")
	append(&all, ..args)
	return run(f, wiki.STEPS, ..all[:])
}
