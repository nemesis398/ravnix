// The notes of the vault's areas, and which of them are hubs. One walk
// serves every step of a run.
package ravnix_wiki

import "core:fmt"
import "core:slice"
import "core:strings"
import "core:sys/linux"

ARCHIVE :: "archive"
PART_DASH :: " – "

Note :: struct {
	path:        string, // in the vault
	name:        string, // without .md
	description: string,
	type:        string,
	left_out:    bool, // kept only as the folder note of its folder
	part:        bool,
	parts:       int, // the notes that are parts of this one
}

Folder :: struct {
	path:    string, // in the vault
	name:    string,
	closed:  bool,
	above:   ^Folder, // nil for an area
	note:    ^Note, // the folder note, even when it is left out; or nil
	notes:   [dynamic]^Note, // without the ones left out
	folders: [dynamic]^Folder,
	total:   int, // the notes at any depth below the folder
	hub:     ^Hub, // or nil
}

Hub :: struct {
	note:   ^Note,
	number: int,
	notes:  []^Note, // its reach, without itself
	hubs:   []^Hub, // the ones directly below it
}

Area :: struct {
	folder: ^Folder,
	hubs:   []^Hub, // the topmost ones: the area's own, or those below it
}

Wiki :: struct {
	areas:   []Area,
	listed:  []^Folder, // the listed folders that have a folder note to name them
	folders: [dynamic]^Folder, // all of the areas' folders, a folder before what is in it
}

// wiki_of gives the notes of the vault, read by the first step that asks, or
// the reason why no step can work: a wrong configuration, or a folder or note
// that cannot be read, since every number above it would be wrong.
wiki_of :: proc(r: ^Run) -> (^Wiki, string) {
	if !r.walked {
		r.walked = true
		context.allocator = r.allocator
		r.walk_why = r.config_why
		if r.walk_why == "" {
			r.walk_why = one_line(r, walk_areas(r))
		}
	}
	return &r.wiki, r.walk_why
}

walk_areas :: proc(r: ^Run) -> string {
	for closed in r.config.closed {
		// Renamed or misspelled, the folder would be open. A link left in its
		// place closes nothing: the walk goes by the folder's own path.
		fd, why := open_folder(r.vault_fd, closed)
		if why != "" {
			return fmt.tprintf("the closed folder %s: %s", closed, why)
		}
		if fd < 0 {
			return fmt.tprintf("the closed folder %s does not exist", closed)
		}
		linux.close(fd)
	}
	areas := make([]Area, len(r.config.areas))
	for name, i in r.config.areas {
		folder := new(Folder)
		folder.path, folder.name = name, name
		fd, exists, why := open_dir_at(r.vault_fd, name, false)
		if why == "" && !exists {
			why = fmt.tprintf("there is no folder %s", name)
		}
		if why == "" {
			why = walk_folder(r, fd, folder)
		}
		if why != "" {
			return fmt.tprintf("cannot read the area %s: %s", name, why)
		}
		mark_parts(folder)
		rest, hubs := find_hubs(folder)
		areas[i] = Area{folder = folder, hubs = hubs}
		if len(rest) > 0 {
			warn_err(r.errf, "no hub lists %d of the notes in %s: %s/%s.md is missing or left out", len(rest), name, name, name)
		}
	}
	r.wiki.areas = areas
	return walk_listed(r)
}

// walk_listed reads the folders that are no areas. Their folders stay out of
// wiki.folders, so no hub block is written into them and no topic page lists
// their notes.
walk_listed :: proc(r: ^Run) -> string {
	listed := make([dynamic]^Folder)
	for name in r.config.listed {
		folder := new(Folder)
		folder.path, folder.name = name, name
		fd, exists, why := open_dir_at(r.vault_fd, name, false)
		if why == "" && !exists {
			why = fmt.tprintf("there is no folder %s", name)
		}
		if why == "" {
			first := len(r.wiki.folders)
			why = walk_folder(r, fd, folder)
			resize(&r.wiki.folders, first)
		}
		if why != "" {
			return fmt.tprintf("cannot read the listed folder %s: %s", name, why)
		}
		if folder.note == nil || folder.note.left_out {
			warn_err(r.errf, "no line for the listed folder %s: %s/%s.md is missing or left out", name, name, name)
			continue
		}
		append(&listed, folder)
	}
	r.wiki.listed = listed[:]
	return ""
}

// walk_folder reads the folder open at fd, and closes it.
walk_folder :: proc(r: ^Run, fd: linux.Fd, folder: ^Folder) -> string {
	defer linux.close(fd)
	append(&r.wiki.folders, folder)
	entries, why := list_folder(fd)
	if why != "" {
		return fmt.tprintf("%s: %s", folder.path, why)
	}
	slice.sort_by(entries, proc(a, b: Dir_Entry) -> bool {
		return name_less(a.name, b.name)
	})
	for entry in entries {
		path := strings.concatenate({folder.path, "/", entry.name})
		#partial switch entry.type {
		case .REG:
			if !strings.has_suffix(entry.name, ".md") || is_conflicted_copy(entry.name) {
				continue
			}
			if why = add_note(r, fd, folder, path, entry.name); why != "" {
				return fmt.tprintf("%s: %s", path, why)
			}
		case .DIR:
			if entry.name == ARCHIVE {
				continue
			}
			below, exists, problem := open_dir_at(fd, entry.name, false)
			if problem != "" {
				return fmt.tprintf("%s: %s", path, problem)
			}
			if !exists {
				continue // it was moved away just now
			}
			child := new(Folder)
			child.path, child.name, child.above = path, entry.name, folder
			child.closed = is_closed(r.config, path)
			if why = walk_folder(r, below, child); why != "" {
				return why
			}
			append(&folder.folders, child)
			folder.total += child.total
		}
	}
	return ""
}

add_note :: proc(r: ^Run, dirfd: linux.Fd, folder: ^Folder, path, name: string) -> string {
	lines, exists, why := read_note_head(r, dirfd, name)
	if why != "" || !exists {
		return why
	}
	f := read_frontmatter(lines)
	note := new(Note)
	note.path, note.name = path, stem_of(name)
	note.description, note.type = f.description, f.type
	switch {
	case f.status == "superseded":
		note.left_out = true
	case f.why != "":
		warn_err(r.errf, "%q is left out: %s", path, f.why)
		note.left_out = true
	case f.description == "":
		note.left_out = true
	case note_name_problem(name, path) != "":
		warn_err(r.errf, "a note is left out, no link can name it: %s", note_name_problem(name, path))
		note.left_out = true
	case holds_comment(name):
		warn_err(r.errf, "%q is left out: its name holds <!--, --> or %%%%", path)
		note.left_out = true
	}
	if note.name == folder.name {
		folder.note = note
	}
	if !note.left_out {
		append(&folder.notes, note)
		folder.total += 1
	}
	return ""
}

// read_note_head gives the frontmatter's lines, and reads no more of the
// note than it needs for them.
read_note_head :: proc(r: ^Run, dirfd: linux.Fd, name: string) -> (lines: string, exists: bool, why: string) {
	fd, e := openat_retry(dirfd, name, {.NOFOLLOW, .CLOEXEC, .NONBLOCK})
	if e == .ENOENT || e == .ELOOP {
		return "", false, "" // it was moved away or became a link just now
	}
	if e != .NONE {
		return "", false, errno_text(e)
	}
	defer linux.close(fd)
	clear(&r.head)
	for {
		used := len(r.head)
		if used > MAX_NOTE_SIZE {
			return "", false, "it is bigger than the notes may be"
		}
		resize(&r.head, max(2 * used, 8 * 1024))
		n, re := linux.read(fd, r.head[used:])
		if re == .EINTR {
			n = 0
		}
		resize(&r.head, used + max(n, 0))
		if re == .EINTR {
			continue
		}
		if re != .NONE {
			return "", false, errno_text(re)
		}
		text := string(r.head[:])
		found: bool
		if lines, found = frontmatter_lines(text, n == 0); found {
			return strings.clone(lines), true, ""
		}
		if n == 0 || (len(text) >= 5 && !strings.has_prefix(text, "---\n") && !strings.has_prefix(text, "---\r\n")) {
			return "", true, ""
		}
	}
}

Dir_Entry :: struct {
	name: string,
	type: linux.Dirent_Type,
}

// list_folder gives what is in a folder, without the names that start with
// a dot.
list_folder :: proc(fd: linux.Fd) -> (entries: []Dir_Entry, why: string) {
	list: [dynamic]Dir_Entry
	buf: [16 * 1024]u8 = ---
	for {
		n, e := linux.getdents(fd, buf[:])
		if e == .EINTR {
			continue
		}
		if e != .NONE {
			return nil, errno_text(e)
		}
		if n <= 0 {
			return list[:], ""
		}
		offs := 0
		for {
			d, more := linux.dirent_iterate_buf(buf[:n], &offs)
			if !more || d == nil || d.reclen == 0 {
				break
			}
			name := linux.dirent_name(d)
			if strings.has_prefix(name, ".") {
				continue
			}
			entry := Dir_Entry{strings.clone(name), d.type}
			st: linux.Stat
			// Not every file system tells the type here.
			if d.type == .UNKNOWN && linux.fstatat(fd, cstr(name), &st, {.SYMLINK_NOFOLLOW}) == .NONE {
				entry.type = .DIR if linux.S_ISDIR(st.mode) else .REG if linux.S_ISREG(st.mode) else .UNKNOWN
			}
			append(&list, entry)
		}
	}
}

is_conflicted_copy :: proc(name: string) -> bool {
	at := strings.index(name, " (conflicted copy ")
	return at >= 0 && conflict_name(name, name[:at])
}

// mark_parts gives each part to the topmost folder note whose name it
// carries. An area's own note has no parts.
mark_parts :: proc(folder: ^Folder) {
	for note in folder.notes {
		whole: ^Note
		for f := folder; f.above != nil; f = f.above {
			if f.note != nil && !f.note.left_out && is_part_of(note.name, f.name) {
				whole = f.note
			}
		}
		if whole != nil {
			note.part = true
			whole.parts += 1
		}
	}
	for child in folder.folders {
		mark_parts(child)
	}
}

is_part_of :: proc(name, whole: string) -> bool {
	return strings.has_prefix(name, whole) && strings.has_prefix(name[len(whole):], PART_DASH)
}

// find_hubs decides about the folder notes from the deepest up. It gives what
// is left for the hub above the folder: the notes no hub has in its reach
// yet, and the hubs that are below no other one yet.
find_hubs :: proc(folder: ^Folder) -> (notes: []^Note, hubs: []^Hub) {
	rest: [dynamic]^Note
	below: [dynamic]^Hub
	append(&rest, ..folder.notes[:])
	for child in folder.folders {
		child_notes, child_hubs := find_hubs(child)
		append(&rest, ..child_notes)
		append(&below, ..child_hubs)
	}
	note := folder.note
	if note == nil || note.left_out {
		return rest[:], below[:]
	}
	if folder.above != nil {
		has_own := false
		for n in rest {
			has_own ||= n != note && !n.part
		}
		if note.part || folder.closed || !has_own {
			return rest[:], below[:]
		}
	}
	for n, i in rest {
		if n == note {
			ordered_remove(&rest, i)
			break
		}
	}
	folder.hub = new(Hub)
	folder.hub^ = Hub{note = note, number = folder.total - 1, notes = rest[:], hubs = below[:]}
	only := make([]^Hub, 1)
	only[0] = folder.hub
	return nil, only
}

// name_order compares names without regard to ASCII case, then by bytes.
name_order :: proc(a, b: string) -> slice.Ordering {
	lower :: proc(c: u8) -> u8 {
		return c + ('a' - 'A') if c >= 'A' && c <= 'Z' else c
	}
	for i in 0 ..< min(len(a), len(b)) {
		x, y := lower(a[i]), lower(b[i])
		if x != y {
			return .Less if x < y else .Greater
		}
	}
	if len(a) != len(b) {
		return .Less if len(a) < len(b) else .Greater
	}
	return slice.Ordering(strings.compare(a, b))
}

name_less :: proc(a, b: string) -> bool {
	return name_order(a, b) == .Less
}
