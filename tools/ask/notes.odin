// The notes a question is answered from: the refresh of the search index, the
// search, and the text of what it found. ravnix-wiki does the first two.
package ask

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sys/linux"
import "core:time"

NOTES :: 5 // this many notes of a search are read
BUDGET :: 12_000 // characters of material, about 3500 tokens
SEARCH_TIMEOUT :: 70 * time.Second // ravnix-wiki gives up after 60
SEARCH_CHARACTERS :: 2000 // of a question; the embedding model reads no more
MAX_NOTE :: 8 * 1024 * 1024
MAX_PRINTED :: 1024 * 1024
STAMP_NAME :: "indexed"

// A note as it is on the disk, cleaned.
Note :: struct {
	path:  string, // in the vault
	title: string,
	about: string, // its description, or ""
	text:  string, // without the frontmatter
}

// gather finds the material for a question: it refreshes the index when a note
// has changed, searches, and cuts the notes into passages. told is a line for
// the user when the index is not up to date. why says why there was no search.
// A stop ends it early, and then the caller looks at its own stop first.
gather :: proc(c: Config, state, question: string, budget := BUDGET, stop: ^bool = nil) -> (found: []Passage, told, why: string) {
	told = refresh_index(c, state, stop)
	notes: []Note
	if notes, why = find_notes(c, question, stop); why != "" {
		return nil, told, why
	}
	return passages(question, notes, budget), told, ""
}

// ---------------------------------------------------------------------------
// The index

// refresh_index has the notes indexed that changed since it last did so. state
// is the directory of ask's own state, which holds the time of that run.
refresh_index :: proc(c: Config, state: string, stop: ^bool = nil) -> (told: string) {
	if c.refresh <= 0 {
		return ""
	}
	started := time.time_to_unix_nano(time.now())
	stamp := strings.concatenate({state, "/", STAMP_NAME})
	if last, known := read_stamp(stamp); known && !changed_since(c.vault, last) {
		return ""
	}
	// ravnix-wiki starts qmd, and timeout ends them both: it signals its whole
	// process group. Killed alone, ravnix-wiki would leave qmd at work.
	limit := fmt.tprintf("%.3f", time.duration_seconds(c.refresh))
	res := run_child(
		{TIMEOUT, "--kill-after=1", limit, c.wiki, "--vault", c.vault, "--search", c.search, "refresh", "--index-only"},
		nil,
		c.refresh + 3 * time.Second,
		MAX_PRINTED,
		{stop = stop},
	)
	if res.stopped {
		return ""
	}
	if res.timed_out || res.exit_code == 124 || res.exit_code == 137 {
		return fmt.tprintf("Notes have changed, and the index was not ready within %v s. This searches it as it is.", time.duration_seconds(c.refresh))
	}
	if problem := child_problem("ravnix-wiki", res); problem != "" {
		return fmt.tprintf("The index is not up to date (%s). This searches it as it is.", problem)
	}
	_ = os.make_directory_all(state, os.perm(0o700))
	if err := os.write_entire_file(stamp, fmt.tprintf("%d\n", started)); err != nil {
		return fmt.tprintf("Cannot write %s (%s), so the next question refreshes the index again.", stamp, os.error_string(err))
	}
	return ""
}

read_stamp :: proc(path: string) -> (nanoseconds: i64, ok: bool) {
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		return 0, false
	}
	return strconv.parse_i64(strings.trim_space(string(data)), 10)
}

// changed_since says whether a note or a folder of the vault has changed since
// a time in nanoseconds. It looks at the change of the file, not at that of
// its text, for a sync client gives a new note an old time; and at the
// folders, for a note that is gone or has moved. A name with a dot in front is
// none of the vault's.
changed_since :: proc(vault: string, since: i64) -> bool {
	fd, e := linux.open(strings.clone_to_cstring(vault), {.DIRECTORY, .CLOEXEC})
	if e != .NONE {
		return true // the refresh says what is wrong
	}
	return folder_changed(fd, since)
}

// folder_changed closes fd.
folder_changed :: proc(fd: linux.Fd, since: i64) -> bool {
	defer linux.close(fd)
	is_newer :: proc(st: linux.Stat, since: i64) -> bool {
		return i64(st.ctime.time_sec) * 1_000_000_000 + i64(st.ctime.time_nsec) >= since
	}
	st: linux.Stat
	if linux.fstat(fd, &st) == .NONE && is_newer(st, since) {
		return true
	}
	buf: [16 * 1024]u8 = ---
	for {
		n, e := linux.getdents(fd, buf[:])
		if e == .EINTR {
			continue
		}
		if e != .NONE || n <= 0 {
			return false
		}
		offs := 0
		for {
			d, more := linux.dirent_iterate_buf(buf[:n], &offs)
			if !more || d == nil || d.reclen == 0 {
				break
			}
			name := linux.dirent_name(d)
			is_note := strings.has_suffix(name, ".md")
			if strings.has_prefix(name, ".") || (d.type == .REG && !is_note) {
				continue
			}
			// The name ends with a zero in the buffer.
			path := cstring(raw_data(name))
			if linux.fstatat(fd, path, &st, {.SYMLINK_NOFOLLOW}) != .NONE {
				continue
			}
			if linux.S_ISDIR(st.mode) {
				below, oe := linux.openat(fd, path, {.DIRECTORY, .CLOEXEC, .NOFOLLOW})
				if oe == .NONE && folder_changed(below, since) {
					return true
				}
			} else if is_note && is_newer(st, since) {
				return true
			}
		}
	}
}

// ---------------------------------------------------------------------------
// The search

// find_notes searches the vault and reads what it found, best first. A note
// that is gone since it was indexed is left out.
find_notes :: proc(c: Config, question: string, stop: ^bool = nil) -> (notes: []Note, why: string) {
	number := fmt.tprintf("%d", NOTES)
	res := run_child(
		{c.wiki, "--vault", c.vault, "--search", c.search, "search", "-n", number, "--", search_text(question)},
		nil,
		SEARCH_TIMEOUT,
		MAX_PRINTED,
		{stop = stop},
	)
	if problem := child_problem("ravnix-wiki", res); problem != "" {
		return nil, fmt.tprintf("The search did not work: %s", problem)
	}
	list: [dynamic]Note
	printed := string(res.stdout)
	for path in strings.split_lines_iterator(&printed) {
		if note, ok := read_note(c.vault, path); ok {
			append(&list, note)
		}
	}
	return list[:], ""
}

// search_text is a question on one line, in at most most characters. Of a longer
// one it holds the two ends, where a pasted text has its question.
search_text :: proc(question: string, most := SEARCH_CHARACTERS) -> string {
	line := strings.join(strings.fields(question), " ")
	length := count_runes(line)
	if length <= most {
		return line
	}
	half := (most - 1) / 2 // a space stands between them
	head := after_runes(line, 0, half)
	tail := after_runes(line, 0, length - half)
	return strings.concatenate({line[:head], " ", line[tail:]})
}

read_note :: proc(vault, path: string) -> (note: Note, ok: bool) {
	if path == "" || path[0] == '/' {
		return
	}
	parts := path
	for part in strings.split_iterator(&parts, "/") {
		if part == ".." {
			return
		}
	}
	// Without NONBLOCK, a pipe of that name would wait for a writer.
	full := strings.clone_to_cstring(strings.concatenate({vault, "/", path}))
	fd, e := linux.open(full, {.CLOEXEC, .NONBLOCK})
	if e != .NONE {
		return
	}
	defer linux.close(fd)
	st: linux.Stat
	if linux.fstat(fd, &st) != .NONE || !linux.S_ISREG(st.mode) {
		return
	}
	data := make([]byte, min(int(st.size), MAX_NOTE))
	size := 0
	for size < len(data) {
		n, re := linux.read(fd, data[size:])
		if re == .EINTR {
			continue
		}
		if re != .NONE {
			return
		}
		if n == 0 {
			break
		}
		size += n
	}
	note.path = path
	name := path[strings.last_index_byte(path, '/') + 1:]
	note.title = one_line(strings.trim_suffix(name, ".md"))
	note.about, note.text = split_frontmatter(clean(strings.trim_prefix(string(data[:size]), "\uFEFF")))
	return note, true
}

// split_frontmatter gives the description of a note, and its text without the
// frontmatter.
split_frontmatter :: proc(text: string) -> (about, body: string) {
	if !strings.has_prefix(text, "---\n") {
		return "", text
	}
	head, rest, closed := between(text[3:], "\n", "\n---\n")
	if !closed {
		return "", text
	}
	for line in strings.split_lines_iterator(&head) {
		if value := strings.trim_prefix(line, "description:"); len(value) < len(line) {
			about = clip(strings.trim(strings.trim_space(value), `"'`), 300)
		}
	}
	return about, rest
}
