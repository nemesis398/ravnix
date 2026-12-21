// The digest of the day: the lines of the log that no digest told yet, a text
// about them from a model (model.odin), and a message for Matrix.
package ravnix_wiki

import "core:fmt"
import "core:hash"
import "core:slice"
import "core:strings"
import "core:sys/linux"
import "core:time"
import "core:time/datetime"
import "core:unicode"
import "core:unicode/utf8"

FROM_NAME :: "digest-from"
WAITING_NAME :: "digest-waiting"
MAX_STATE_SIZE :: 1024 * 1024

MAX_DAYS :: 7
MAX_LOG_BYTES :: 200_000
CUT_MARK :: " [cut]"
OWN_SOURCE :: "Source: ravnix-wiki"

NOTIFY_TIMEOUT :: 5 * time.Minute
NOTIFY_WAITS :: 75 // EX_TEMPFAIL: the message may go out later

// An Entry is a line of the log with the lines below it.
Entry :: struct {
	moment: string, // YYYY-MM-DD HH:MM
	writer: string,
	text:   string,
	mark:   u64, // what the state files know it by
	number: int, // in the order they were read, for two of one minute
}

// A Last is what digest-from holds: the end of the last digest, "" when nobody
// knows it, and the marks of the lines told before that end.
Last :: struct {
	end:   string,
	marks: []u64,
}

// A Digest is a text that goes out, and what is told once it did.
Digest :: struct {
	end:     string,
	text:    string,
	before:  []u64, // the marks of the lines that were told already
	covers:  []u64, // the marks of the lines the text is about
	no_text: string, // why the text is only the fallback, or ""
	final:   bool, // the model is not asked again
}

write_digest :: proc(r: ^Run) -> string {
	c, why := read_digest_config(r)
	if why != "" {
		return why
	}
	now := now_of(r)
	if !is_moment(now) {
		return fmt.tprintf("%q is no time for a digest", now)
	}
	why, _ = digest_until(r, c, now, read_last(r))
	return why
}

// post_waiting tries the digest that waits. One that failed waits no more, or
// every hour would fail the same way: digest-from still covers its lines, and
// the next evening tells them.
post_waiting :: proc(r: ^Run) -> string {
	why, waits := try_waiting(r)
	if why == "" || waits || r.dry_run {
		return why
	}
	return both(why, remove_state(r.state, WAITING_NAME))
}

// try_waiting says with waits that it failed and left a digest on purpose,
// which the next hour can post.
try_waiting :: proc(r: ^Run) -> (why: string, waits: bool) {
	c: Digest_Config
	if c, why = read_digest_config(r); why != "" {
		return
	}
	text, exists, problem := read_state(r, WAITING_NAME)
	if problem == "" && !exists {
		return
	}
	d: Digest
	if problem == "" {
		d, problem = parse_waiting(text)
	}
	if problem == "" && d.end > now_of(r) {
		problem = "it is from the future"
	}
	if problem != "" {
		counts_as_missing(r, WAITING_NAME, problem)
		return "" if r.dry_run else remove_state(r.state, WAITING_NAME), false
	}
	last := read_last(r)
	if last.end >= d.end {
		// It is out: the run that posted it did not come to remove the file.
		return "" if r.dry_run else remove_state(r.state, WAITING_NAME), false
	}
	if d.text == "" {
		return digest_until(r, c, d.end, last)
	}
	if r.dry_run {
		show(r, d.end, d.text)
		return
	}
	// The log only says which marks are too old to keep. When it cannot be
	// read, the next digest drops them.
	_, told, _, unread := untold(r, d.end, last)
	d.before = told if unread == "" else last.marks
	return post_digest(r, c, d)
}

// untold gives the lines of the window before end that no digest told yet,
// and the marks of the others. start is where the last digest ended. The first
// digest starts a day before its end and takes what came before for told.
untold :: proc(r: ^Run, end: string, last: Last) -> (start: string, told: []u64, entries: []Entry, why: string) {
	window := days_before(end, MAX_DAYS)
	first := last.end == ""
	start = days_before(end, 1) if first else max(last.end, window)
	all: []Entry
	if all, why = log_entries(r, window, end); why != "" {
		return
	}
	known: map[u64]struct {}
	for mark in last.marks {
		known[mark] = {}
	}
	old: [dynamic]u64
	new: [dynamic]Entry
	for entry in all {
		if entry.mark in known || (first && entry.moment < start) {
			append(&old, entry.mark)
		} else {
			append(&new, entry)
		}
	}
	return start, old[:], new[:], ""
}

// digest_until makes the digest that ends at end. waits is as in try_waiting.
digest_until :: proc(r: ^Run, c: Digest_Config, end: string, last: Last) -> (why: string, waits: bool) {
	d := Digest {
		end = end,
	}
	start: string
	entries: []Entry
	if start, d.before, entries, why = untold(r, end, last); why != "" {
		return
	}
	if len(entries) == 0 {
		if r.dry_run {
			say(r, "no line from %s to %s, so nothing would be posted", start, end)
			return
		}
		return digest_done(r, d), false
	}
	covers := make([]u64, len(entries))
	for entry, i in entries {
		covers[i] = entry.mark
	}
	d.covers = covers
	if last.end == "" && !r.dry_run {
		// A later digest covers these lines too when this one does not go out.
		if why = replace_state(r.state, FROM_NAME, state_text(start, d.before)); why != "" {
			return
		}
	}

	// A dry run needs what rbw has only when the model wants a key.
	if _, with_key := c.key_item.?; with_key || !r.dry_run {
		res := run_child({c.rbw, "unlocked"}, nil, c.rbw_timeout, MAX_SAID)
		if res.start_error != "" || res.timed_out || res.too_much {
			return child_problem(c.rbw, res, c.rbw_timeout), false
		}
		if res.exit_code != 0 {
			if r.dry_run {
				say(r, "Bitwarden is locked, so the digest of %s would wait", end[:10])
				return
			}
			return wait_with(r, d, "Bitwarden is locked"), false
		}
	}

	if d.text, d.no_text, d.final = write_text(c, entries, start, end); d.no_text != "" {
		d.text = fallback(len(entries), start)
	}
	if r.dry_run {
		show(r, end, d.text)
		return d.no_text, false
	}
	return post_digest(r, c, d)
}

fallback :: proc(changes: int, start: string) -> string {
	return fmt.tprintf(
		"The notes vault had %d %s since %s, but the text about %s could not be written.",
		changes,
		"change" if changes == 1 else "changes",
		start,
		"it" if changes == 1 else "them",
	)
}

// post_digest hands a digest to notify. waits is as in try_waiting.
post_digest :: proc(r: ^Run, c: Digest_Config, d: Digest) -> (why: string, waits: bool) {
	input := transmute([]byte)message_of(d.end, d.text)
	res := run_child({c.notify, "--topic", c.topic, "-"}, input, NOTIFY_TIMEOUT, MAX_SAID)
	problem := child_problem(c.notify, res, NOTIFY_TIMEOUT)
	switch {
	case problem == "":
		// First of all: a run that dies before this posts the lines again.
		if why = digest_done(r, d); why != "" {
			return
		}
		if d.no_text == "" {
			say(r, "digest of %s posted, %s", d.end[:10], word_count(d.text))
		}
		return d.no_text, false
	case res.exit_code == NOTIFY_WAITS && d.final:
		// The sentence stays the text, or every hour would pay for two more
		// answers. The step fails this once, so the log note has the reason.
		why = wait_with(r, d, both(d.no_text, problem))
		return both(d.no_text, why), why == ""
	case res.exit_code == NOTIFY_WAITS && d.no_text != "":
		// The network may be down for both. The sentence is not kept, so the
		// next try asks the model again.
		return wait_with(r, Digest{end = d.end}, both(d.no_text, problem)), false
	case res.exit_code == NOTIFY_WAITS:
		return wait_with(r, d, problem), false
	}
	// The next evening's digest covers the lines; without this, every hour
	// would fail the same way.
	return both(d.no_text, both(problem, remove_state(r.state, WAITING_NAME))), false
}

// both joins two reasons, of which either may be "".
both :: proc(a, b: string) -> string {
	if a == "" || b == "" {
		return a if b == "" else b
	}
	return fmt.tprintf("%s; %s", a, b)
}

// digest_done notes that the digest's lines are told, and that nothing waits.
// A file that cannot be written must not keep the waiting one, which would be
// posted every hour.
digest_done :: proc(r: ^Run, d: Digest) -> string {
	why := replace_state(r.state, FROM_NAME, state_text(d.end, d.before, d.covers))
	if removal := remove_state(r.state, WAITING_NAME); why == "" {
		why = removal
	}
	return why
}

// wait_with keeps a digest for the next hour. One without a text is made anew
// then, from the lines that are there by that time.
wait_with :: proc(r: ^Run, d: Digest, reason: string) -> string {
	holds := state_text(d.end)
	if d.text != "" {
		holds = strings.concatenate({state_text(d.end, d.covers), "\n", d.text, "\n"})
	}
	if why := replace_state(r.state, WAITING_NAME, holds); why != "" {
		return why
	}
	say(r, "the digest of %s waits: %s", d.end[:10], reason)
	return ""
}

message_of :: proc(end, text: string) -> string {
	return strings.concatenate({"**Notes, ", end[:10], "**\n\n", text, "\n"})
}

show :: proc(r: ^Run, end, text: string) {
	say(r, "%s(%s)", message_of(end, text), word_count(text))
}

word_count :: proc(text: string) -> string {
	n := len(strings.fields(text))
	return fmt.tprintf("%d %s", n, "word" if n == 1 else "words")
}

// say tells on standard output what a step did.
say :: proc(r: ^Run, format: string, args: ..any) {
	fmt.fprintfln(r.out, format, ..args)
	r.said = true
}

// ---------------------------------------------------------------------------
// The two state files

// state_text is a moment on a line, and each mark once on a line below it.
state_text :: proc(moment: string, lists: ..[]u64) -> string {
	b := strings.builder_make()
	strings.write_string(&b, moment)
	strings.write_byte(&b, '\n')
	written: map[u64]struct {}
	for marks in lists {
		for mark in marks {
			if mark not_in written {
				written[mark] = {}
				fmt.sbprintf(&b, "%016x\n", mark)
			}
		}
	}
	return strings.to_string(b)
}

// parse_state reads what state_text wrote.
parse_state :: proc(text: string) -> (moment: string, marks: []u64, ok: bool) {
	rows := strings.split(strings.trim_suffix(text, "\n"), "\n")
	if !is_moment(rows[0]) {
		return
	}
	marks = make([]u64, len(rows) - 1)
	for row, i in rows[1:] {
		marks[i] = parse_mark(row) or_return
	}
	return rows[0], marks, true
}

parse_mark :: proc(row: string) -> (mark: u64, ok: bool) {
	if len(row) != 16 {
		return
	}
	for c in transmute([]u8)row {
		switch c {
		case '0' ..= '9':
			mark = mark << 4 | u64(c - '0')
		case 'a' ..= 'f':
			mark = mark << 4 | u64(c - 'a' + 10)
		case:
			return 0, false
		}
	}
	return mark, true
}

// read_last reads digest-from; a file that is missing or holds something else
// gives an empty Last.
read_last :: proc(r: ^Run) -> Last {
	text, exists, problem := read_state(r, FROM_NAME)
	if problem == "" && !exists {
		return {}
	}
	if problem == "" {
		end, marks, ok := parse_state(text)
		switch {
		case !ok:
			problem = "it holds no time, or a line below it that is no mark"
		case end > now_of(r):
			problem = "it is from the future"
		case:
			return {end, marks}
		}
	}
	counts_as_missing(r, FROM_NAME, problem)
	return {}
}

// parse_waiting reads digest-waiting: a moment alone, or with the marks of the
// lines that the text after the empty line covers.
parse_waiting :: proc(text: string) -> (d: Digest, problem: string) {
	head := text
	if cut := strings.index(text, "\n\n"); cut >= 0 {
		head = text[:cut + 1]
		if d.text = strings.trim_space(text[cut + 2:]); d.text == "" {
			return {}, "it holds no text after the empty line"
		}
	}
	ok: bool
	if d.end, d.covers, ok = parse_state(head); !ok {
		return {}, "it holds no time, or a line below it that is no mark"
	}
	if d.text == "" && len(d.covers) > 0 {
		return {}, "it holds marks and no text"
	}
	return d, ""
}

read_state :: proc(r: ^Run, name: string) -> (text: string, exists: bool, problem: string) {
	fd, e := openat_retry(linux.AT_FDCWD, state_file_path(r.state, name), {.NOFOLLOW, .CLOEXEC})
	if e == .ENOENT {
		return
	}
	if e != .NONE {
		return "", false, errno_text(e)
	}
	defer linux.close(fd)
	data, too_big, re := read_fd(fd, MAX_STATE_SIZE, context.allocator)
	if too_big || re != .NONE {
		return "", false, "it is too big" if too_big else errno_text(re)
	}
	return data, true, ""
}

counts_as_missing :: proc(r: ^Run, name, problem: string) {
	warn_err(r.errf, "%s counts as missing: %s", state_file_path(r.state, name), problem)
}

// ---------------------------------------------------------------------------
// Moments: YYYY-MM-DD HH:MM, which sort as text

now_of :: proc(r: ^Run) -> string {
	return strings.concatenate({r.day, " ", r.time})
}

is_moment :: proc(text: string) -> bool {
	return len(text) == 16 && text[10] == ' ' && is_day(text[:10]) && is_clock(text[11:])
}

is_day :: proc(text: string) -> bool {
	_, ok := parse_day(text)
	return ok
}

parse_day :: proc(text: string) -> (date: datetime.Date, ok: bool) {
	if len(text) != 10 || text[4] != '-' || text[7] != '-' {
		return
	}
	year := digits(text[:4]) or_return
	month := digits(text[5:7]) or_return
	day := digits(text[8:]) or_return
	err: datetime.Error
	date, err = datetime.components_to_date(year, month, day)
	return date, err == nil
}

is_clock :: proc(text: string) -> bool {
	if len(text) != 5 || text[2] != ':' {
		return false
	}
	hour, hour_ok := digits(text[:2])
	minute, minute_ok := digits(text[3:])
	return hour_ok && minute_ok && hour < 24 && minute < 60
}

digits :: proc(text: string) -> (value: int, ok: bool) {
	for c in transmute([]u8)text {
		if c < '0' || c > '9' {
			return 0, false
		}
		value = value * 10 + int(c - '0')
	}
	return value, len(text) > 0
}

// days_before is the moment a number of days before one, at the same time.
days_before :: proc(moment: string, days: int) -> string {
	date, _ := parse_day(moment[:10])
	earlier, _ := datetime.add_days_to_date(date, -i64(days))
	return fmt.tprintf("%04d-%02d-%02d%s", earlier.year, earlier.month, earlier.day, moment[10:])
}

// ---------------------------------------------------------------------------
// The lines of the log

// log_entries gives the lines from start on and before end, in the order of
// their moments.
log_entries :: proc(r: ^Run, start, end: string) -> (entries: []Entry, why: string) {
	fd, exists, problem := open_dir_at(r.vault_fd, "Log", false)
	if problem != "" || !exists {
		return nil, problem
	}
	defer linux.close(fd)
	files: []Dir_Entry
	if files, problem = list_folder(fd); problem != "" {
		return nil, fmt.tprintf("Log: %s", problem)
	}
	slice.sort_by(files, proc(a, b: Dir_Entry) -> bool {
		return a.name < b.name
	})
	list: [dynamic]Entry
	for file in files {
		day, writer, is_note := log_name(file.name)
		if file.type != .REG || !is_note || day < start[:10] || day > end[:10] {
			continue
		}
		text, there, unread := read_file_at(fd, file.name, context.allocator)
		if unread != "" {
			return nil, fmt.tprintf("Log/%s: %s", file.name, unread)
		}
		if there { 	// and not moved away just now
			read_entries(&list, text, day, writer, start, end)
		}
	}
	slice.sort_by(list[:], proc(a, b: Entry) -> bool {
		return a.moment < b.moment if a.moment != b.moment else a.number < b.number
	})
	return list[:], ""
}

// log_name takes "Log YYYY-MM-DD – WRITER.md" apart.
log_name :: proc(name: string) -> (day, writer: string, ok: bool) {
	if !strings.has_prefix(name, "Log ") || !strings.has_suffix(name, ".md") || is_conflicted_copy(name) {
		return
	}
	rest := stem_of(name)[len("Log "):]
	if len(rest) <= 10 || !is_day(rest[:10]) || !strings.has_prefix(rest[10:], PART_DASH) {
		return
	}
	writer = strings.trim_space(one_row(sanitize(rest[10 + len(PART_DASH):])))
	return rest[:10], writer, writer != ""
}

// read_entries adds the entries of one log note. An entry is "- HH:MM TEXT"
// and the lines right below it that start with a blank.
read_entries :: proc(list: ^[dynamic]Entry, note, day, writer, start, end: string) {
	text := sanitize(note)
	if lines, ok := frontmatter_lines(text, true); ok {
		text = text[len("---\n") + len(lines):]
	}
	b := strings.builder_make()
	open := false
	moment: string
	close_entry :: proc(list: ^[dynamic]Entry, b: ^strings.Builder, moment, writer, start, end: string) {
		entry := strings.to_string(b^)
		// What this tool wrote about its own work is no change of the day, but
		// for the trouble it found: that is news.
		if moment >= start && moment < end && (!strings.contains(entry, OWN_SOURCE) || tells_trouble(entry)) {
			text := unclosed(entry)
			append(list, Entry{moment = moment, writer = writer, text = text, mark = mark_of(writer, moment, text), number = len(list)})
		}
		strings.builder_reset(b)
	}
	for line in strings.split_lines_iterator(&text) {
		row := strings.trim_right_space(line)
		if open && strings.has_prefix(line, " ") {
			if row != "" {
				strings.write_byte(&b, '\n')
				strings.write_string(&b, row)
			}
			continue
		}
		if open {
			close_entry(list, &b, moment, writer, start, end)
		}
		open = len(row) > 8 && row[:2] == "- " && is_clock(row[2:7]) && row[7] == ' '
		if open {
			moment = strings.concatenate({day, " ", row[2:7]})
			strings.write_string(&b, row)
		}
	}
	if open {
		close_entry(list, &b, moment, writer, start, end)
	}
}

// tells_trouble says whether a line of this tool's own holds a warning, a failed
// step or a skipped file, in the words that build_log_content gives them.
tells_trouble :: proc(entry: string) -> bool {
	return(
		strings.contains(entry, "Warning: ") ||
		strings.contains(entry, "` skipped: a conflicted copy is beside it.") ||
		(strings.contains(entry, "step ") && strings.contains(entry, " failed: ")) \
	)
}

// mark_of is the hash of a line. Neither part holds a zero byte of its own.
mark_of :: proc(writer, moment, text: string) -> u64 {
	whole := strings.concatenate({writer, "\x00", moment, "\x00", text})
	return hash.fnv64a(transmute([]u8)whole)
}

// unclosed is text of its own, in which no </log> is left.
unclosed :: proc(text: string) -> string {
	b := strings.builder_make(0, len(text))
	for i in 0 ..< len(text) {
		strings.write_byte(&b, text[i])
		if text[i] == '<' && len(text) - i >= 5 && strings.equal_fold(text[i + 1:i + 5], "/log") {
			strings.write_byte(&b, ' ')
		}
	}
	return strings.to_string(b)
}

// newest gives the entries, oldest first, whose texts fit into MAX_LOG_BYTES
// with a line break each, and the number of older ones that do not. The
// newest one is always there, cut when it is too long alone.
newest :: proc(entries: []Entry) -> (kept: []Entry, left_out: int) {
	bytes := 0
	first := len(entries)
	for first > 0 && bytes + len(entries[first - 1].text) + 1 <= MAX_LOG_BYTES {
		first -= 1
		bytes += len(entries[first].text) + 1
	}
	if first == len(entries) && first > 0 {
		first -= 1
		last := &entries[first]
		last.text = strings.concatenate({cut_at(last.text, MAX_LOG_BYTES - len(CUT_MARK) - 1), CUT_MARK})
	}
	return entries[first:], first
}

// cut_at is the start of a text, of at most size bytes and whole characters.
cut_at :: proc(text: string, size: int) -> string {
	if len(text) <= size {
		return text
	}
	end := size
	for end > 0 && !utf8.rune_start(text[end]) {
		end -= 1
	}
	return text[:end]
}

// sanitize makes a text from outside harmless to read and to pass on: valid
// UTF-8, line breaks that are only \n, and no other control character.
sanitize :: proc(text: string) -> string {
	valid := strings.to_valid_utf8(text, "\uFFFD")
	b := strings.builder_make(0, len(valid))
	for r, i in valid {
		switch {
		case r == '\n':
			strings.write_byte(&b, '\n')
		case r == '\r' && i + 1 < len(valid) && valid[i + 1] == '\n':
		case unicode.is_control(r), r == '\u2028', r == '\u2029':
			strings.write_byte(&b, ' ')
		case:
			strings.write_rune(&b, r)
		}
	}
	return strings.to_string(b)
}

one_row :: proc(text: string) -> string {
	row, _ := strings.replace_all(text, "\n", " ")
	return row
}

// clip keeps an error text from outside short.
clip :: proc(text: string) -> string {
	return cut_at(text, 300)
}
