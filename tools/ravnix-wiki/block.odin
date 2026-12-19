// The generated block in a hub, between its two markers. The rest of the
// note is a person's, and nothing here changes a byte of it.
package ravnix_wiki

import "core:strings"

BLOCK_BEGIN :: "<!-- wiki-notes:begin -->"
BLOCK_END :: "<!-- wiki-notes:end -->"

Markers :: struct {
	begins:  int,
	ends:    int,
	begin:   int, // where the first begin marker starts
	end:     int, // where the first end marker stops
	alien:   bool, // between them is a line this tool does not write
}

// find_markers counts the marker lines. A marker is a whole line, from its
// first byte on; spaces or a carriage return may follow. Where the line
// stands does not matter: whether Markdown shows it as code is not for a
// program to guess when a wrong guess costs a person's text.
find_markers :: proc(text: string) -> (m: Markers) {
	for at := 0; at < len(text); {
		stop := strings.index_byte(text[at:], '\n')
		next := len(text) if stop < 0 else at + stop + 1
		line := strings.trim_right(text[at:next], " \t\r\n")
		switch {
		case line == BLOCK_BEGIN:
			if m.begins == 0 {
				m.begin = at
			}
			m.begins += 1
		case line == BLOCK_END:
			if m.ends == 0 {
				m.end = at + len(BLOCK_END)
			}
			m.ends += 1
		case m.begins > 0 && m.ends == 0 && line != "" && line[0] != '>':
			m.alien = true
		}
		at = next
	}
	return
}

// with_block is text with block between its markers, or at its end when it
// has none. Every byte before and after the block is the one of text, or
// there is a reason and no text.
with_block :: proc(text, block: string) -> (out: string, why: string) {
	new_block := strings.trim_space(block)
	b := find_markers(new_block)
	switch {
	case b.begins == 0 || b.ends == 0:
		return "", "the new block lacks a marker"
	case b.begins > 1 || b.ends > 1:
		return "", "the new block holds a marker line of its own"
	case b.begin != 0 || b.end != len(new_block):
		return "", "the new block has text outside its markers"
	case b.alien:
		return "", "the new block holds a line that is no callout's"
	}
	if is_drawing(text) {
		return "", "it is an Excalidraw drawing"
	}
	before, after: string
	m := find_markers(text)
	switch {
	case m.begins == 0 && m.ends == 0:
		before = strings.concatenate({text, gap_after(text)})
		after = "\n"
	case m.begins > 1 || m.ends > 1:
		return "", "it has more than one pair of markers"
	case m.begins == 0:
		return "", "it has the end marker alone"
	case m.ends == 0:
		return "", "it has the begin marker alone"
	case m.end < m.begin:
		return "", "its end marker comes before the begin marker"
	case m.alien:
		return "", "between its markers is a line this tool did not write"
	case:
		before, after = text[:m.begin], text[m.end:]
	}
	out = strings.concatenate({before, new_block, after})
	// The next run must find this very block, or it would add another one.
	found := find_markers(out)
	if found.begins != 1 || found.ends != 1 || found.begin != len(before) || found.end != len(before) + len(new_block) {
		return "", "the new block could not be found again in it"
	}
	return out, ""
}

// gap_after is what a text needs to end in one empty line.
gap_after :: proc(text: string) -> string {
	if text == "" {
		return ""
	}
	if text[len(text) - 1] != '\n' {
		return "\n\n"
	}
	rest := text[:len(text) - 1]
	last := rest[strings.last_index_byte(rest, '\n') + 1:]
	return "" if strings.trim_space(last) == "" else "\n"
}

// is_drawing says whether the note is a drawing of Obsidian's Excalidraw
// plugin, which rewrites the whole file from its own data.
is_drawing :: proc(text: string) -> bool {
	lines, _ := frontmatter_lines(text, true)
	for line in strings.split_lines_iterator(&lines) {
		if strings.has_prefix(line, "excalidraw-plugin:") {
			return true
		}
	}
	return false
}
