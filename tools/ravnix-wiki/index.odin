// The step index: Index.md, the areas and hubs.
package ravnix_wiki

import "core:strings"

INDEX_PATH :: "Index.md"

INDEX_HEAD :: `---
description: "Every area and hub of the wiki, with its number of notes. A hub lists its own notes."
generated: ravnix-wiki
---

# Index

One line per area and hub. The notes of a hub are in the block at the end of its page. ` + "`ravnix-wiki` writes this page: change a note's `description`, not a line here.\n"

write_index :: proc(r: ^Run) -> string {
	wiki, why := wiki_of(r)
	if why != "" {
		return why
	}
	was: Maybe(string)
	if was, why = look(r, INDEX_PATH); why != "" {
		return why
	}
	if text, there := was.?; there && !is_generated(text) {
		return "Index.md is not this tool's: its frontmatter lacks generated: ravnix-wiki"
	}
	return put(r, INDEX_PATH, index_text(wiki), was)
}

// is_generated says whether an Index.md is one this tool wrote.
is_generated :: proc(text: string) -> bool {
	lines, _ := frontmatter_lines(text, true)
	raw, _, _ := key_value(lines, "generated")
	return strings.trim_space(raw) == "ravnix-wiki"
}

index_text :: proc(wiki: ^Wiki) -> string {
	b := strings.builder_make()
	strings.write_string(&b, INDEX_HEAD)
	for area in wiki.areas {
		strings.write_string(&b, "\n## ")
		strings.write_string(&b, area.folder.name)
		strings.write_byte(&b, '\n')
		if len(area.hubs) > 0 {
			strings.write_byte(&b, '\n')
		}
		for hub in area.hubs {
			index_hub(&b, hub, 0)
		}
	}
	if len(wiki.listed) > 0 {
		strings.write_string(&b, "\n## Other folders\n\n")
		for folder in wiki.listed {
			write_note_line(&b, folder.note, folder.total - 1, "note", "notes")
		}
	}
	return strings.to_string(b)
}

index_hub :: proc(b: ^strings.Builder, hub: ^Hub, depth: int) {
	for _ in 0 ..< depth {
		strings.write_string(b, "  ")
	}
	write_note_line(b, hub.note, hub.number, "note", "notes")
	for below in hub.hubs {
		index_hub(b, below, depth + 1)
	}
}

// write_note_line writes one note as a list item, with a number in brackets.
write_note_line :: proc(b: ^strings.Builder, note: ^Note, number: int, one, many: string) {
	strings.write_string(b, "- [[")
	strings.write_string(b, note.name)
	strings.write_string(b, "]]")
	if many != "" {
		strings.write_string(b, " (")
		write_number(b, number, one, many)
		strings.write_byte(b, ')')
	}
	strings.write_string(b, ": ")
	strings.write_string(b, note.description)
	strings.write_byte(b, '\n')
}

write_number :: proc(b: ^strings.Builder, number: int, one, many: string) {
	strings.write_int(b, number)
	strings.write_byte(b, ' ')
	strings.write_string(b, one if number == 1 else many)
}
