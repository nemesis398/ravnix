// The files that nobody committed, and the notes that changed without a line in
// the log: the last step of the night, for what programs without access to git
// leave in the vault. It asks git, and commits through the commit program like
// every other step. In git it writes one thing: after a refused commit, the
// index as it was before (README.md).
package ravnix_wiki

import "core:encoding/json"
import "core:fmt"
import "core:path/slashpath"
import "core:slice"
import "core:strings"
import "core:sys/linux"
import "core:time"
import "core:unicode/utf8"

// The build gives the store path.
GIT :: #config(GIT, "git")
GIT_TIMEOUT :: 2 * time.Minute
GIT_OUTPUT :: 64 * 1024 * 1024

LEFTOVERS_NAME :: "leftovers-from"
LEFTOVERS_MESSAGE :: "chore(wiki): notes without a commit"
LEFTOVERS_HOURS :: 6
LEFTOVERS_MIB :: 20 // a bigger file is left out, since it could block a push
LISTED_LINES :: 30 // of each kind
BATCH_CALLS :: 32 // to find the refused files of one batch; one of 200 takes 17
LOOK_BACK_DAYS :: 7 // how long the moment stays back while commits fail
DAY_SECONDS :: 24 * 60 * 60
NO_COMMIT :: "-" // in the state, for a repository without one

// What is committed: notes, canvases, bases, pictures and PDFs. No sound and
// no film, which git would keep whole for good.
LEFTOVERS_KINDS := []string{".md", ".canvas", ".base", ".png", ".jpg", ".jpeg", ".webp", ".svg", ".gif", ".avif", ".bmp", ".pdf"}

Leftovers_Config :: struct {
	hours:    int, // how long nobody touched a file that is committed
	unlisted: []string, // folders whose notes are not listed
	git:      string,
}

// A Leftover is a file as the step found it.
Leftover :: struct {
	path:  string,
	size:  uint,
	ino:   linux.Inode,
	mtime: linux.Time_Spec,
}

// A Look is what git's status holds for the step.
Look :: struct {
	files:  []Leftover, // to commit
	big:    []Leftover, // too big to commit
	gone:   []string, // deleted, and no commit says so
	copies: []string, // conflicted copies
}

// An Index is what is staged of some files: mode and object of each that
// differs from the last commit.
Index :: struct {
	head:   string,
	staged: map[string]string,
}

// A Night is where the last night ended.
Night :: struct {
	moment: string,
	commit: string, // what the vault's notes are compared with, or an empty tree
	marks:  []u64, // what it told
}

has_leftovers :: proc(r: ^Run) -> bool {
	return r.leftovers_file != ""
}

commit_leftovers :: proc(r: ^Run) -> string {
	c, why := read_leftovers_config(r)
	if why != "" {
		return why
	}
	now := now_of(r)
	if !is_moment(now) {
		return fmt.tprintf("%q is no time for a night", now)
	}
	folder: string
	if folder, _, why = git(r, c, "rev-parse", "--show-prefix"); why != "" {
		return fmt.tprintf("git does not answer in the vault: %s", why)
	}
	if strings.trim_suffix(folder, "\n") != "" {
		return "the vault is not the top of its git repository"
	}

	// The status first: a commit made between the two is then in both, and not
	// in neither.
	status: string
	if status, _, why = git(r, c, "status", "--porcelain=v1", "-z", "--untracked-files=all", "--no-renames"); why != "" {
		return why
	}
	found := read_status(r, c, status)
	head: string
	if head, why = head_of(r, c); why != "" {
		return why
	}
	last: Night
	if last, why = last_night(r, c, head); why != "" {
		return why
	}

	committed, commit_why := commit_files(r, c, found.files)
	changed := make([dynamic]string)
	append(&changed, ..committed)
	deleted: []string
	if head != "" && head != last.commit {
		// At git's own 50% two short notes from one template are a move, and the
		// loss of one would not be told.
		names: string
		if names, _, why = git(r, c, "diff-tree", "-r", "-z", "--find-renames=80%", "--name-status", "--diff-filter=AMTDR", last.commit, head); why != "" {
			return both(commit_why, why)
		}
		deleted = read_changes(names, &changed)
	}
	slice.sort(changed[:])

	links: map[string]struct {}
	if links, why = links_since(r, days_before(last.moment, (c.hours + 23) / 24)); why != "" {
		return both(commit_why, why)
	}
	marks := make([dynamic]u64)
	lines := make([dynamic]string)
	list_notes(r, c, last, slice.unique(changed[:]), links, &marks, &lines)
	list_others(r, c, last, found, deleted, &marks, &lines)
	keep_marks(r, last, found.files, committed, &marks)

	if r.dry_run {
		for line in lines {
			say(r, "would log: %s", line)
		}
		return commit_why
	}
	if len(lines) > 0 {
		status, log_why := write_log_lines(r, ..lines[:])
		switch status {
		case .Written:
			say(r, "added %d %s about the notes to the log", len(lines), "line" if len(lines) == 1 else "lines")
		case .Conflict:
			// The state stays, so the next run tells them.
			return both(commit_why, "the log note has a conflicted copy, and the list waits")
		case .Failed:
			return both(commit_why, log_why)
		}
	}
	// What a failed commit left behind is still to be told, and the log lines
	// about it count from the old moment on. Not for good: with a failure in
	// every night an old line would answer for each later change.
	moment := now
	if commit_why != "" {
		moment = max(last.moment, days_before(now, LOOK_BACK_DAYS))
	}
	// parse_night reads it: the commit is on a line between the moment and the marks.
	text := state_text(strings.concatenate({moment, "\n", head if head != "" else NO_COMMIT}), marks[:])
	return both(commit_why, replace_state(r.state, LEFTOVERS_NAME, text))
}

read_leftovers_config :: proc(r: ^Run) -> (c: Leftovers_Config, why: string) {
	text: string
	if text, why = read_config_file(r.leftovers_file); why == "" {
		c, why = parse_leftovers_config(text)
	}
	if why != "" {
		return {}, fmt.tprintf("%s: %s", r.leftovers_file, why)
	}
	return c, ""
}

parse_leftovers_config :: proc(text: string) -> (c: Leftovers_Config, why: string) {
	value, err := json.parse_string(text, .JSON, true)
	object, is_object := value.(json.Object)
	if err != nil || !is_object {
		return {}, "it holds no JSON object"
	}
	if why = keys_problem(object, {}, {"hours", "unlisted", "git"}); why != "" {
		return {}, why
	}
	c.hours = number_field(object, "hours", LEFTOVERS_HOURS, 1, 30 * 24, &why)
	c.git = text_field(object, "git", &why) if "git" in object else GIT
	if why == "" && "unlisted" in object {
		c.unlisted, why = string_list(object, "unlisted")
	}
	return c, why
}

// git runs git in the vault and gives what it printed. It takes no lock there
// that the command can do without.
git :: proc(r: ^Run, c: Leftovers_Config, args: ..string, input: string = "") -> (out: string, code: int, why: string) {
	command := make([dynamic]string)
	append(&command, c.git, "--no-optional-locks", "-C", r.vault)
	append(&command, ..args)
	res := run_child(command[:], transmute([]byte)input, GIT_TIMEOUT, GIT_OUTPUT)
	return string(res.stdout), res.exit_code, child_problem("git", res, GIT_TIMEOUT)
}

// head_of gives the last commit, or "" in a repository without one.
head_of :: proc(r: ^Run, c: Leftovers_Config) -> (head, why: string) {
	code: int
	head, code, why = git(r, c, "rev-parse", "--verify", "--quiet", "HEAD^{commit}")
	return strings.trim_space(head), "" if code == 1 else why
}

// ---------------------------------------------------------------------------
// What to commit

// read_status sorts out the entries of git status, "XY PATH" with a zero byte
// after each. What git ignores is not among them.
read_status :: proc(r: ^Run, c: Leftovers_Config, status: string) -> Look {
	files := make([dynamic]Leftover)
	big := make([dynamic]Leftover)
	gone := make([dynamic]string)
	copies := make([dynamic]string)
	seen: map[string]struct {}
	rest := status
	for entry in strings.split_iterator(&rest, "\x00") {
		if len(entry) < 4 {
			continue
		}
		state, path := entry[:2], entry[3:]
		// A path that is deleted in the index and there again has two entries.
		if path in seen || strings.has_suffix(path, "/") || in_dot_folder(path) {
			continue
		}
		seen[path] = {}
		file, is_file, problem := leftover_at(r, path)
		switch {
		case is_unmerged(state):
		case strings.contains(path, " (conflicted copy "):
			if is_file {
				append(&copies, path)
			}
		case state[1] == 'D':
			append(&gone, path)
		case state[0] == 'D':
			// Someone took it out of git. When it is still there, that is on
			// purpose, and a commit would undo it.
			if !is_file {
				append(&gone, path)
			}
		case !has_string(LEFTOVERS_KINDS, strings.to_lower(slashpath.ext(path))):
		case problem != "":
			leave_out(r, path, problem)
		case !is_file:
		case r.now - i64(file.mtime.time_sec) < i64(c.hours) * 60 * 60:
		// They are in the run's own commit, right after this step.
		case has_string(r.uncommitted[:], path) || path == log_note_path(r.day):
		case !utf8.valid_string(path) || has_control(path):
			warn(r, "no commit takes a file with this name: %s", quoted(sanitize(path)))
		case file.size > LEFTOVERS_MIB * 1024 * 1024:
			append(&big, file)
		case:
			// One file that git cannot read would fail the commit of all.
			fd, e := openat_retry(r.vault_fd, path, {.NOFOLLOW, .NONBLOCK, .CLOEXEC})
			if e != .NONE {
				leave_out(r, path, errno_text(e))
				continue
			}
			linux.close(fd)
			append(&files, file)
		}
	}
	by_path :: proc(a, b: Leftover) -> bool {
		return a.path < b.path
	}
	slice.sort_by(files[:], by_path)
	slice.sort_by(big[:], by_path)
	slice.sort(gone[:])
	slice.sort(copies[:])
	return {files[:], big[:], gone[:], copies[:]}
}

leave_out :: proc(r: ^Run, path, problem: string) {
	warn(r, "%s is left out of the commit: %s", quoted(sanitize(path)), problem)
}

is_unmerged :: proc(state: string) -> bool {
	return strings.contains(state, "U") || state == "AA" || state == "DD"
}

in_dot_folder :: proc(path: string) -> bool {
	return strings.has_prefix(path, ".") || strings.contains(path, "/.")
}

// leftover_at finds a file as git does: what lies behind a symlinked folder is
// not in the vault. problem says why its folder cannot be opened.
leftover_at :: proc(r: ^Run, path: string) -> (file: Leftover, is_file: bool, problem: string) {
	folder, name := split_note_path(path)
	fd: linux.Fd
	if fd, problem = open_folder(r.vault_fd, folder); fd < 0 {
		return
	}
	defer if fd != r.vault_fd {
		linux.close(fd)
	}
	st: linux.Stat
	if linux.fstatat(fd, cstr(name), &st, {.SYMLINK_NOFOLLOW}) != .NONE || !linux.S_ISREG(st.mode) {
		return
	}
	return {path, uint(st.size), st.ino, st.mtime}, true, ""
}

// commit_files commits the files, in several batches when they are too many for
// one call, and gives those of the calls that worked. A file that the commit
// program refuses is left out with a warning. why is set when files wait
// although nothing is known against them, and when nothing at all went through,
// since then it is hardly the files.
commit_files :: proc(r: ^Run, c: Leftovers_Config, files: []Leftover) -> (committed: []string, why: string) {
	done := make([dynamic]string)
	refusal: string
	for rest := files; len(rest) > 0; {
		count, bytes := 0, 0
		for file in rest[:min(len(rest), COMMIT_PATHS)] {
			bytes += len(whole_path(r, file.path))
			if count > 0 && bytes > COMMIT_BYTES {
				break
			}
			count += 1
		}
		failure, stopped := commit_batch(r, c, rest[:count], &done, &refusal)
		if failure != why {
			why = both(why, failure)
		}
		if stopped {
			break
		}
		rest = rest[count:]
	}
	if why == "" && len(done) == 0 {
		why = refusal
	}
	if len(done) > 0 && !r.dry_run {
		say(r, "committed %d %s without a commit", len(done), "file" if len(done) == 1 else "files")
	}
	return done[:], why
}

// commit_batch commits the files of one call. After a refusal it tries both
// halves on their own, and so on down to the files that are refused alone. Each
// file is looked at once more right before its call: one that is different by
// then is being worked on, and waits for the next night. stopped says that a
// call did not end or could not start, so the next one would fare no better.
commit_batch :: proc(r: ^Run, c: Leftovers_Config, batch: []Leftover, done: ^[dynamic]string, refusal: ^string) -> (why: string, stopped: bool) {
	groups := make([dynamic][]Leftover)
	append(&groups, batch)
	calls := 0
	for next := 0; next < len(groups); next += 1 {
		group := make([dynamic]Leftover)
		paths := make([dynamic]string)
		whole := make([dynamic]string)
		for file in groups[next] {
			if again, is_file, _ := leftover_at(r, file.path); is_file && again == file {
				append(&group, file)
				append(&paths, file.path)
				append(&whole, whole_path(r, file.path))
			}
		}
		if len(group) == 0 {
			continue
		}
		if r.dry_run {
			for path in paths {
				say(r, "would commit %s", quoted(path))
			}
			append(done, ..paths[:])
			continue
		}
		if calls == BATCH_CALLS {
			left := 0
			for waiting in groups[next:] {
				left += len(waiting)
			}
			return fmt.tprintf("%s, and after %d calls %d %s left for the next night", refusal^, calls, left, "file is" if left == 1 else "files are"), false
		}
		calls += 1
		before: Index
		if before, why = index_of(r, c, paths[:]); why != "" {
			return why, true
		}
		failure, refused := run_commit(r.commit_program, LEFTOVERS_MESSAGE, whole[:], r.errf)
		switch {
		case failure == "":
			append(done, ..paths[:])
		case !refused:
			return failure, true
		case:
			refusal^ = failure
			take_back(r, c, paths[:], before)
			if len(group) == 1 {
				leave_out(r, paths[0], failure)
			} else {
				half := (len(group) + 1) / 2
				append(&groups, group[:half], group[half:])
			}
		}
	}
	return "", false
}

// index_of looks up what is staged of the files. One that "git add -N" only
// announced counts as not staged.
index_of :: proc(r: ^Run, c: Leftovers_Config, paths: []string) -> (index: Index, why: string) {
	if index.head, why = head_of(r, c); why != "" {
		return
	}
	base := index.head
	if base == "" {
		if base, why = empty_tree(r, c); why != "" {
			return
		}
	}
	args := make([dynamic]string)
	append(&args, "--literal-pathspecs", "diff-index", "--cached", "--raw", "-z", "--no-renames", "--ita-invisible-in-index", base, "--")
	append(&args, ..paths)
	entries: string
	if entries, _, why = git(r, c, ..args[:]); why != "" {
		return
	}
	// ":MODE MODE OBJECT OBJECT LETTER" and a path, with a zero byte after each;
	// the second mode and object are those of the index.
	for entry in strings.split_iterator(&entries, "\x00") {
		path := strings.split_iterator(&entries, "\x00") or_break
		if fields := strings.fields(entry); len(fields) == 5 {
			index.staged[path] = strings.concatenate({fields[1], " ", fields[3]})
		}
	}
	return
}

// take_back puts the index back to what it was before a refused commit. The
// commit program stages its files first, and leaves them so when git refuses
// the commit. A file that is staged as before is not touched.
take_back :: proc(r: ^Run, c: Leftovers_Config, paths: []string, before: Index) {
	after, why := index_of(r, c, paths)
	reset := make([dynamic]string)
	append(&reset, "--literal-pathspecs", "reset", "-q", "--no-refresh", "--")
	options := len(reset)
	entries := strings.builder_make()
	if why == "" {
		for path in paths {
			was, is := before.staged[path], after.staged[path]
			switch {
			case was == is:
			case was == "":
				append(&reset, path)
			case before.head == after.head:
				// Someone else staged it. After another commit it may be theirs.
				strings.write_string(&entries, strings.concatenate({was, "\t", path, "\x00"}))
			}
		}
	}
	if why == "" && len(reset) > options {
		_, _, why = git(r, c, ..reset[:])
	}
	if why == "" && strings.builder_len(entries) > 0 {
		_, _, why = git(r, c, "update-index", "-z", "--index-info", input = strings.to_string(entries))
	}
	if why != "" {
		warn(r, "what a refused commit staged stays staged: %s", why)
	}
}

// ---------------------------------------------------------------------------
// What to list

// last_night reads the state. Without one that can be used, the last night
// ended a day ago, at the last commit from before then.
last_night :: proc(r: ^Run, c: Leftovers_Config, head: string) -> (last: Night, why: string) {
	text, exists, problem := read_state(r, LEFTOVERS_NAME)
	if exists {
		if last, problem = parse_night(text); problem == "" {
			switch {
			case last.moment > now_of(r):
				problem = "it is from the future"
			case last.commit == NO_COMMIT:
				last.commit, why = empty_tree(r, c)
				return
			case:
				_, _, gone := git(r, c, "cat-file", "-e", strings.concatenate({last.commit, "^{commit}"}))
				if gone == "" {
					return
				}
				problem = "its commit is not in the repository"
			}
		}
	}
	if problem != "" {
		counts_as_missing(r, LEFTOVERS_NAME, problem)
	}
	last = {
		moment = days_before(now_of(r), 1),
	}
	if head != "" {
		last.commit, _, why = git(r, c, "rev-list", "-1", fmt.tprintf("--min-age=%d", r.now - DAY_SECONDS), head)
		last.commit = strings.trim_space(last.commit)
	}
	if why == "" && last.commit == "" {
		last.commit, why = empty_tree(r, c)
	}
	return
}

// parse_night takes the state apart: a moment, a commit, and marks.
parse_night :: proc(text: string) -> (last: Night, problem: string) {
	rows := strings.split_n(text, "\n", 3)
	if len(rows) == 3 && (rows[1] == NO_COMMIT || is_commit(rows[1])) {
		if moment, marks, ok := parse_state(strings.concatenate({rows[0], "\n", rows[2]})); ok {
			return {moment, rows[1], marks}, ""
		}
	}
	return {}, "it is not a time, a commit and marks"
}

is_commit :: proc(text: string) -> bool {
	for c in transmute([]u8)text {
		if (c < '0' || c > '9') && (c < 'a' || c > 'f') {
			return false
		}
	}
	return len(text) == 40 || len(text) == 64
}

empty_tree :: proc(r: ^Run, c: Leftovers_Config) -> (tree, why: string) {
	tree, _, why = git(r, c, "hash-object", "-t", "tree", "--stdin")
	return strings.trim_space(tree), why
}

// read_changes sorts out what git diff-tree prints: a letter and a path, or for
// a move "R", a number and both paths, with a zero byte after each. A move is no
// loss, so only its new path counts, as a change. Git finds a move by the
// content; when a lost file and a new one alone share a name, that is one too.
// What moves into a hidden folder leaves the vault.
read_changes :: proc(names: string, changed: ^[dynamic]string) -> []string {
	gone := make([dynamic]string)
	lost := make([dynamic]string)
	losses, additions: map[string]int
	rest := names
	for state in strings.split_iterator(&rest, "\x00") {
		path := strings.split_iterator(&rest, "\x00") or_break
		_, name := split_note_path(path)
		switch {
		case strings.has_prefix(state, "R"):
			new_path := strings.split_iterator(&rest, "\x00") or_break
			append(changed, new_path)
			if in_dot_folder(new_path) {
				append(&gone, path)
			}
		case in_dot_folder(path):
		case state == "D":
			append(&lost, path)
			losses[name] += 1
		case:
			append(changed, path)
			if state == "A" {
				additions[name] += 1
			}
		}
	}
	for path in lost {
		if _, name := split_note_path(path); losses[name] != 1 || additions[name] != 1 {
			append(&gone, path)
		}
	}
	slice.sort(gone[:])
	return gone[:]
}

// list_notes adds a line for each changed note that no log line links, and the
// marks of all it looked at. A mark is what the note says without its blocks,
// so a commit that waits in the queue for a day tells nothing twice.
list_notes :: proc(r: ^Run, c: Leftovers_Config, last: Night, changed: []string, links: map[string]struct {}, marks: ^[dynamic]u64, lines: ^[dynamic]string) {
	what := make([dynamic]string)
	for path in changed {
		if !strings.has_suffix(path, ".md") || in_dot_folder(path) || is_unlisted(c, path) {
			continue
		}
		if _, is_file, _ := leftover_at(r, path); !is_file {
			continue // deleted or moved since
		}
		// One that cannot be read is listed by its name alone.
		text, _, _ := read_file_at(r.vault_fd, path, context.allocator)
		if has_generated_key(text) {
			continue
		}
		own, has_block := without_blocks(text)
		mark := mark_of("note", path, own)
		append(marks, mark)
		if slice.contains(last.marks, mark) || is_linked(links, path) {
			continue
		}
		if has_block {
			was, _, new := git(r, c, "cat-file", "blob", strings.concatenate({last.commit, ":", path}))
			if own_was, _ := without_blocks(was); new == "" && own_was == own {
				continue
			}
		}
		_, name := split_note_path(path)
		shown := quoted(sanitize(path))
		if note_name_problem(name, path) == "" {
			shown = strings.concatenate({"[[", stem_of(name), "]]"})
		}
		append(&what, strings.concatenate({shown, ": changed, and no log line names it."}))
	}
	add_lines(r, what[:], "", lines)
}

// keep_marks keeps the marks of the notes that wait for their commit and are
// as they were told, so that they are not told twice.
keep_marks :: proc(r: ^Run, last: Night, files: []Leftover, committed: []string, marks: ^[dynamic]u64) {
	for file in files {
		if !strings.has_suffix(file.path, ".md") || has_string(committed, file.path) {
			continue
		}
		text, _, _ := read_file_at(r.vault_fd, file.path, context.allocator)
		own, _ := without_blocks(text)
		if mark := mark_of("note", file.path, own); slice.contains(last.marks, mark) {
			append(marks, mark)
		}
	}
}

// list_others adds a line for each conflicted copy, each file that is too big
// and each deletion, as long as it is new. Each kind has its own limit, and
// what no commit holds comes first. deleted are the paths that a commit took
// away; one told before that commit has the same mark.
list_others :: proc(r: ^Run, c: Leftovers_Config, last: Night, found: Look, deleted: []string, marks: ^[dynamic]u64, lines: ^[dynamic]string) {
	is_new :: proc(last: Night, path, kind: string, marks: ^[dynamic]u64) -> bool {
		mark := mark_of(kind, path, "")
		if slice.contains(marks[:], mark) {
			return false
		}
		append(marks, mark)
		return !slice.contains(last.marks, mark)
	}
	line :: proc(path, words: string) -> string {
		return strings.concatenate({quoted(sanitize(path)), ": ", words})
	}

	copies := make([dynamic]string)
	for path in found.copies {
		if is_new(last, path, "copy", marks) {
			append(&copies, line(path, "a conflicted copy, left as it is."))
		}
	}
	add_lines(r, copies[:], ", a conflicted copy each", lines)

	big := make([dynamic]string)
	for file in found.big {
		MIB :: 1024 * 1024
		tenths := (file.size * 10 + MIB - 1) / MIB // rounded up, so never the limit itself
		if is_new(last, file.path, "big", marks) {
			append(&big, line(file.path, fmt.tprintf("left out of the commit, its %d.%d MiB are more than %d.", tenths / 10, tenths % 10, LEFTOVERS_MIB)))
		}
	}
	add_lines(r, big[:], ", too big for the commit", lines)

	gone := make([dynamic]string)
	for path in found.gone {
		if is_new(last, path, "gone", marks) && !is_cleaned_up(r, c, path, "HEAD:", ":") {
			append(&gone, line(path, "deleted, and no commit says so."))
		}
	}
	add_lines(r, gone[:], ", deleted without a commit", lines)

	taken := make([dynamic]string)
	for path in deleted {
		// Git may have forgotten a file that is still there.
		if _, is_file, _ := leftover_at(r, path); is_file || in_dot_folder(path) {
			continue
		}
		if is_new(last, path, "gone", marks) && !is_cleaned_up(r, c, path, strings.concatenate({last.commit, ":"})) {
			append(&taken, line(path, "deleted in a commit since the last night."))
		}
	}
	add_lines(r, taken[:], ", deleted in a commit", lines)
}

// add_lines adds the first texts of one kind, and counts the rest.
add_lines :: proc(r: ^Run, what: []string, kind: string, lines: ^[dynamic]string) {
	SOURCE :: OWN_SOURCE + " (leftovers)."
	for text, i in what {
		if i == LISTED_LINES {
			append(lines, fmt.aprintf("%s and %d more%s. %s", r.time, len(what) - i, kind, SOURCE))
			return
		}
		append(lines, strings.concatenate({r.time, " ", text, " ", SOURCE}))
	}
}

// is_cleaned_up says whether a deleted file was a program's, which deletes what
// it no longer needs. versions are where git may still have the file.
is_cleaned_up :: proc(r: ^Run, c: Leftovers_Config, path: string, versions: ..string) -> bool {
	if in_program_folder(c, path) {
		return true
	}
	if !strings.has_suffix(path, ".md") {
		return false
	}
	for version in versions {
		if text, _, why := git(r, c, "cat-file", "blob", strings.concatenate({version, path})); why == "" {
			return has_generated_key(text)
		}
	}
	return false
}

has_generated_key :: proc(text: string) -> bool {
	front := frontmatter_lines(text, true) or_return
	_, _, generated := key_value(front, "generated")
	return generated
}

// is_unlisted says whether a note is generated or part of the log.
is_unlisted :: proc(c: Leftovers_Config, path: string) -> bool {
	return path == "Index.md" || is_below(path, "Log") || in_program_folder(c, path)
}

// in_program_folder says whether programs write the notes there.
in_program_folder :: proc(c: Leftovers_Config, path: string) -> bool {
	if is_below(path, "Topics") {
		return true
	}
	for folder in c.unlisted {
		if is_below(path, strings.trim(folder, "/")) {
			return true
		}
	}
	return false
}

is_below :: proc(path, folder: string) -> bool {
	return folder != "" && strings.has_prefix(path, folder) && strings.has_prefix(path[len(folder):], "/")
}

// without_blocks is a text without its generated blocks, each from a line
// "<!-- NAME:begin -->" to the next line "<!-- NAME:end -->", and without
// empty lines, since a new block brings some along.
without_blocks :: proc(text: string) -> (own: string, has_block: bool) {
	b := strings.builder_make()
	rest := text
	end := ""
	for raw in strings.split_lines_iterator(&rest) {
		line := strings.trim_right_space(raw)
		if end != "" {
			if line == end {
				end = ""
			}
			continue
		}
		if strings.has_prefix(line, "<!-- ") && strings.has_suffix(line, ":begin -->") {
			closing := strings.concatenate({strings.trim_suffix(line, "begin -->"), "end -->"})
			if has_line(rest, closing) {
				end, has_block = closing, true
				continue
			}
		}
		if line != "" {
			strings.write_string(&b, line)
			strings.write_byte(&b, '\n')
		}
	}
	return strings.to_string(b), has_block
}

has_line :: proc(text, wanted: string) -> bool {
	rest := text
	for line in strings.split_lines_iterator(&rest) {
		if strings.trim_right_space(line) == wanted {
			return true
		}
	}
	return false
}

// links_since gives what the log notes link from the day of a moment on, of
// every writer, in lower case and without ".md". What this tool wrote about its
// own work says nothing about a change by someone else.
links_since :: proc(r: ^Run, moment: string) -> (links: map[string]struct {}, why: string) {
	fd, exists, problem := open_dir_at(r.vault_fd, "Log", false)
	if problem != "" || !exists {
		return nil, problem
	}
	defer linux.close(fd)
	files: []Dir_Entry
	if files, problem = list_folder(fd); problem != "" {
		return nil, fmt.tprintf("Log: %s", problem)
	}
	for file in files {
		day, _, is_note := log_name(file.name)
		if file.type != .REG || !is_note || day < moment[:10] {
			continue
		}
		text, _, unread := read_file_at(fd, file.name, context.allocator)
		if unread != "" {
			return nil, fmt.tprintf("Log/%s: %s", file.name, unread)
		}
		for line in strings.split_lines_iterator(&text) {
			if !strings.contains(line, OWN_SOURCE) {
				add_links(line, &links)
			}
		}
	}
	return
}

add_links :: proc(line: string, links: ^map[string]struct {}) {
	rest := line
	for {
		end := strings.index(rest, "]]")
		if end < 0 {
			return
		}
		link := rest[:end]
		rest = rest[end + 2:]
		if open := strings.last_index(link, "[["); open >= 0 {
			name := link[open + 2:]
			if mark := strings.index_any(name, "#|"); mark >= 0 {
				name = strings.trim_suffix(name[:mark], "\\")
			}
			name = strings.trim_suffix(strings.to_lower(strings.trim_space(name)), ".md")
			links[name] = {}
		}
	}
}

// is_linked looks for a note by its name and by every path that ends in it.
is_linked :: proc(links: map[string]struct {}, path: string) -> bool {
	rest := strings.trim_suffix(strings.to_lower(path), ".md")
	for {
		if rest in links {
			return true
		}
		slash := strings.index_byte(rest, '/')
		if slash < 0 {
			return false
		}
		rest = rest[slash + 1:]
	}
}
