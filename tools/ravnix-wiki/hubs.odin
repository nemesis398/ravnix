// The step hubs: the block of notes at the end of each hub.
package ravnix_wiki

import "core:fmt"
import "core:slice"
import "core:strings"

// EMPTY_BLOCK is what a folder note keeps that is no hub any more.
EMPTY_BLOCK :: BLOCK_BEGIN + "\n\n" + BLOCK_END

write_hubs :: proc(r: ^Run) -> string {
	wiki, why := wiki_of(r)
	if why != "" {
		return why
	}
	failed := 0
	first := ""
	for folder in wiki.folders {
		if why = write_folder_block(r, folder); why == "" {
			continue
		}
		warn_err(r.errf, "%s", why)
		failed += 1
		if failed == 1 {
			first = why
		}
	}
	switch failed {
	case 0:
		return ""
	case 1:
		return fmt.tprintf("1 hub failed: %s", first)
	}
	return fmt.tprintf("%d hubs failed, the first: %s", failed, first)
}

write_folder_block :: proc(r: ^Run, folder: ^Folder) -> string {
	if folder.note == nil || folder.closed {
		return ""
	}
	path := folder.note.path
	if folder.hub == nil && hub_path_problem(r, path) != "" {
		// Such a note never got a block, so there is none to empty.
		return ""
	}
	was, why := look(r, path)
	if why != "" {
		return why
	}
	if folder.hub != nil {
		return put_block(r, path, hub_block(folder.hub, r.config.counted), was)
	}
	m := find_markers(was.? or_else "")
	if m.begins == 0 && m.ends == 0 {
		return ""
	}
	return put_block(r, path, EMPTY_BLOCK, was)
}

Line :: struct {
	note: ^Note,
	hub:  ^Hub, // or nil
}

hub_block :: proc(hub: ^Hub, counted: []Counted) -> string {
	list := make([dynamic]Line, 0, len(hub.notes) + len(hub.hubs))
	numbers := make([]int, len(counted))
	for note in hub.notes {
		if note.part {
			continue
		}
		if at := counted_index(counted, note.type); at >= 0 {
			numbers[at] += 1
			continue
		}
		append(&list, Line{note, nil})
	}
	for below in hub.hubs {
		append(&list, Line{below.note, below})
	}
	slice.sort_by(list[:], proc(a, b: Line) -> bool {
		order := name_order(a.note.name, b.note.name)
		return order == .Less || (order == .Equal && name_less(a.note.path, b.note.path))
	})

	b := strings.builder_make()
	strings.write_string(&b, BLOCK_BEGIN + "\n\n> [!abstract]- Notes (")
	strings.write_int(&b, hub.number)
	strings.write_string(&b, ")\n>\n")
	head := len(b.buf)
	for line in list {
		strings.write_string(&b, "> ")
		switch {
		case line.hub != nil:
			write_note_line(&b, line.note, line.hub.number, "note", "notes")
		case line.note.parts > 0:
			write_note_line(&b, line.note, line.note.parts, "part", "parts")
		case:
			write_note_line(&b, line.note, 0, "", "")
		}
	}
	if hub.note.parts > 0 {
		strings.write_string(&b, "> - ")
		write_number(&b, hub.note.parts, "part", "parts")
		strings.write_string(&b, " of this note, named `")
		strings.write_string(&b, hub.note.name)
		strings.write_string(&b, PART_DASH + "…`\n")
	}
	for c, i in counted {
		if numbers[i] > 0 {
			strings.write_string(&b, "> - ")
			write_number(&b, numbers[i], c.one, c.many)
			strings.write_string(&b, ", notes with `type: ")
			strings.write_string(&b, c.type)
			strings.write_string(&b, "`\n")
		}
	}
	if len(b.buf) > head {
		strings.write_string(&b, ">\n")
	}
	strings.write_string(&b, "> *Written by `ravnix-wiki` from each note's `description`.*\n\n" + BLOCK_END)
	return strings.to_string(b)
}

counted_index :: proc(counted: []Counted, type: string) -> int {
	for c, i in counted {
		if c.type == type {
			return i
		}
	}
	return -1
}
