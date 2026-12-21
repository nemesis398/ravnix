// The disk: allowed paths, symlink-free folder access, conflicted copies,
// atomic replacement, the lock, and the uncommitted list.
package ravnix_wiki

import "base:runtime"
import "core:fmt"
import "core:strings"
import "core:sys/linux"
import "core:time"
import "core:unicode"
import "core:unicode/utf8"

MAX_NOTE_SIZE :: 64 * 1024 * 1024
UNCOMMITTED_NAME :: "uncommitted"

cstr :: proc(s: string) -> cstring {
	return strings.clone_to_cstring(s, context.temp_allocator)
}

errno_text :: proc(e: linux.Errno) -> string {
	#partial switch e {
	case .ENOENT:
		return "it does not exist"
	case .EACCES, .EPERM:
		return "permission denied"
	case .EISDIR:
		return "it is a directory"
	case .ENOSPC:
		return "the disk is full"
	case .EROFS:
		return "the file system is read-only"
	case .ENOTDIR:
		return "a part of the path is not a directory"
	case .ELOOP:
		return "it is a symbolic link or a loop of links"
	case .EEXIST:
		return "it already exists"
	}
	return fmt.tprintf("error %d", int(e))
}

mode_of :: proc(perm: u32) -> linux.Mode {
	return transmute(linux.Mode)perm
}

openat_retry :: proc(dirfd: linux.Fd, name: string, flags: linux.Open_Flags, mode: linux.Mode = {}) -> (linux.Fd, linux.Errno) {
	for {
		fd, e := linux.openat(dirfd, cstr(name), flags, mode)
		if e != .EINTR {
			return fd, e
		}
	}
}

write_all :: proc(fd: linux.Fd, data: []u8) -> linux.Errno {
	rest := data
	for len(rest) > 0 {
		n, e := linux.write(fd, rest)
		if e == .EINTR {
			continue
		}
		if e != .NONE {
			return e
		}
		rest = rest[n:]
	}
	return .NONE
}

read_fd :: proc(fd: linux.Fd, limit: int, allocator: runtime.Allocator) -> (data: string, too_big: bool, e: linux.Errno) {
	st: linux.Stat
	if e = linux.fstat(fd, &st); e != .NONE {
		return "", false, e
	}
	if linux.S_ISDIR(st.mode) {
		return "", false, .EISDIR
	}
	if int(st.size) > limit {
		return "", true, .NONE
	}
	buf := make([dynamic]u8, 0, int(st.size) + 1, allocator)
	chunk: [64 * 1024]u8 = ---
	for {
		n, re := linux.read(fd, chunk[:])
		if re == .EINTR {
			continue
		}
		if re != .NONE {
			return "", false, re
		}
		if n == 0 {
			break
		}
		append(&buf, ..chunk[:n])
		if len(buf) > limit {
			return "", true, .NONE
		}
	}
	return string(buf[:]), false, .NONE
}

read_file_at :: proc(dirfd: linux.Fd, name: string, allocator: runtime.Allocator) -> (text: string, exists: bool, why: string) {
	fd, e := openat_retry(dirfd, name, {.NOFOLLOW, .CLOEXEC})
	if e == .ENOENT {
		return "", false, ""
	}
	if e == .ELOOP {
		return "", false, "it is a symbolic link"
	}
	if e == .EISDIR {
		return "", false, "it is a directory"
	}
	if e != .NONE {
		return "", false, errno_text(e)
	}
	defer linux.close(fd)
	data, too_big, re := read_fd(fd, MAX_NOTE_SIZE, allocator)
	if too_big {
		return "", false, "it is bigger than the notes may be"
	}
	if re != .NONE {
		return "", false, errno_text(re)
	}
	return data, true, ""
}

// What a step may write as a whole: Index.md, or Topics/NAME.md with NAME one
// plain note name. A block in a hub is hub_path_problem's.
step_path_problem :: proc(path: string) -> string {
	if path == "" {
		return "the path is empty"
	}
	if path[0] == '/' {
		return fmt.tprintf("%q is an absolute path", path)
	}
	if path == "Index.md" {
		return ""
	}
	if strings.has_prefix(path, "Topics/") {
		rest := path[len("Topics/"):]
		return note_name_problem(rest, path)
	}
	return fmt.tprintf("%q is not an allowed path", path)
}

note_name_problem :: proc(name, path: string) -> string {
	if name == "" {
		return fmt.tprintf("%q is not an allowed path: the name is empty", path)
	}
	if name == "." || name == ".." || name[0] == '.' {
		return fmt.tprintf("%q is not an allowed path: the name starts with a dot", path)
	}
	if strings.contains_rune(name, '/') {
		return fmt.tprintf("%q is not an allowed path: a deeper folder", path)
	}
	if !strings.has_suffix(name, ".md") {
		return fmt.tprintf("%q is not an allowed path: the name does not end in .md", path)
	}
	rest := name
	for len(rest) > 0 {
		r, size := utf8.decode_rune_in_string(rest)
		if size <= 0 {
			return fmt.tprintf("%q is not an allowed path: invalid UTF-8", path)
		}
		if r == utf8.RUNE_ERROR && size == 1 {
			return fmt.tprintf("%q is not an allowed path: invalid UTF-8", path)
		}
		if unicode.is_control(r) {
			return fmt.tprintf("%q is not an allowed path: a control character", path)
		}
		if strings.contains_rune("[]|#^\\:", r) {
			return fmt.tprintf("%q is not an allowed path: %r breaks a link to it", path, r)
		}
		rest = rest[size:]
	}
	return ""
}

log_note_path :: proc(day: string) -> string {
	return fmt.tprintf("Log/Log %s – night.md", day)
}

is_log_note_path :: proc(path: string) -> bool {
	prefix := "Log/Log "
	suffix := " – night.md"
	if !strings.has_prefix(path, prefix) || !strings.has_suffix(path, suffix) {
		return false
	}
	if len(path) < len(prefix) + len(suffix) {
		return false
	}
	mid := path[len(prefix):len(path) - len(suffix)]
	if len(mid) != 10 {
		return false
	}
	for i in 0 ..< 10 {
		c := mid[i]
		if i == 4 || i == 7 {
			if c != '-' {
				return false
			}
		} else if c < '0' || c > '9' {
			return false
		}
	}
	return true
}

split_note_path :: proc(path: string) -> (folder, name: string) {
	slash := strings.last_index_byte(path, '/')
	if slash < 0 {
		return "", path
	}
	return path[:slash], path[slash + 1:]
}

stem_of :: proc(name: string) -> string {
	if strings.has_suffix(name, ".md") {
		return name[:len(name) - 3]
	}
	return name
}

conflict_name :: proc(name, stem: string) -> bool {
	prefix :: " (conflicted copy "
	suffix :: ").md"
	if !strings.has_prefix(name, stem) {
		return false
	}
	rest := name[len(stem):]
	if !strings.has_prefix(rest, prefix) || !strings.has_suffix(rest, suffix) {
		return false
	}
	// The ellipsis must not be empty.
	return len(rest) > len(prefix) + len(suffix)
}

has_conflicted_copy :: proc(dirfd: linux.Fd, stem: string) -> (bool, string) {
	list_fd, e := openat_retry(dirfd, ".", {.DIRECTORY, .CLOEXEC, .NOFOLLOW})
	if e != .NONE {
		return false, fmt.tprintf("cannot read the folder: %s", errno_text(e))
	}
	defer linux.close(list_fd)
	buf: [16 * 1024]u8 = ---
	for {
		n, re := linux.getdents(list_fd, buf[:])
		if re == .EINTR {
			continue
		}
		if re != .NONE {
			return false, fmt.tprintf("cannot read the folder: %s", errno_text(re))
		}
		if n <= 0 {
			break
		}
		offs := 0
		for {
			d, cont := linux.dirent_iterate_buf(buf[:n], &offs)
			if !cont || d == nil || d.reclen == 0 {
				break
			}
			if conflict_name(linux.dirent_name(d), stem) {
				return true, ""
			}
		}
	}
	return false, ""
}

// open_dir_at opens dirfd/name without following a link. When it is missing
// and create is set, it makes it with mode 0755 first.
open_dir_at :: proc(dirfd: linux.Fd, name: string, create: bool) -> (out_fd: linux.Fd, exists: bool, why: string) {
	fd, e := openat_retry(dirfd, name, {.DIRECTORY, .CLOEXEC, .NOFOLLOW})
	if e == .NONE {
		return fd, true, ""
	}
	if e == .ENOENT {
		if !create {
			return -1, false, ""
		}
		me := linux.mkdirat(dirfd, cstr(name), mode_of(0o755))
		if me != .NONE && me != .EEXIST {
			return -1, false, fmt.tprintf("cannot make the directory %s: %s", name, errno_text(me))
		}
		fd, e = openat_retry(dirfd, name, {.DIRECTORY, .CLOEXEC, .NOFOLLOW})
		if e == .NONE {
			return fd, true, ""
		}
	}
	if e == .ELOOP {
		return -1, false, fmt.tprintf("%s is a symbolic link", name)
	}
	if e == .ENOTDIR {
		return -1, false, fmt.tprintf("%s is not a directory", name)
	}
	return -1, false, fmt.tprintf("cannot open the directory %s: %s", name, errno_text(e))
}

// open_folder opens a folder at any depth, or gives -1 when it is missing.
// Each part is opened by itself, so none of them may be a link.
open_folder :: proc(dirfd: linux.Fd, folder: string) -> (out_fd: linux.Fd, why: string) {
	out_fd = dirfd
	rest := folder
	for part in strings.split_iterator(&rest, "/") {
		below, _, problem := open_dir_at(out_fd, part, false)
		if out_fd != dirfd {
			linux.close(out_fd)
		}
		if problem != "" || below < 0 {
			return -1, problem
		}
		out_fd = below
	}
	return out_fd, ""
}

Replace_Result :: enum {
	Done,
	Changed,
	Failed,
}

// replace_checked writes text to .name.part in dirfd, then renames it over
// name only if name still holds expect, or is still absent when expect is nil.
replace_checked :: proc(
	dirfd: linux.Fd,
	name: string,
	text: string,
	expect: Maybe(string),
	perm: u32,
) -> (Replace_Result, string) {
	tmp := fmt.tprintf(".%s.part", name)
	tmpfd, e := openat_retry(dirfd, tmp, {.WRONLY, .CREAT, .TRUNC, .CLOEXEC, .NOFOLLOW}, mode_of(0o600))
	if e == .ELOOP {
		return .Failed, fmt.tprintf("%s is a symbolic link", tmp)
	}
	if e != .NONE {
		return .Failed, fmt.tprintf("cannot write next to %s: %s", name, errno_text(e))
	}
	we := write_all(tmpfd, transmute([]u8)text)
	if we == .NONE {
		we = linux.fchmod(tmpfd, mode_of(perm))
	}
	if we == .NONE {
		we = linux.fsync(tmpfd)
	}
	linux.close(tmpfd)
	if we != .NONE {
		linux.unlinkat(dirfd, cstr(tmp), {})
		return .Failed, fmt.tprintf("cannot write next to %s: %s", name, errno_text(we))
	}
	now, exists, why := read_file_at(dirfd, name, context.temp_allocator)
	want, wanted := expect.?
	if why != "" || exists != wanted || now != want {
		linux.unlinkat(dirfd, cstr(tmp), {})
		return .Changed, ""
	}
	// A note that appears between the check and the rename stays too.
	flags := linux.Rename_Flags{} if wanted else linux.Rename_Flags{.NOREPLACE}
	if re := linux.renameat2(dirfd, cstr(tmp), dirfd, cstr(name), flags); re != .NONE {
		linux.unlinkat(dirfd, cstr(tmp), {})
		if re == .EEXIST {
			return .Changed, ""
		}
		return .Failed, fmt.tprintf("cannot replace %s: %s", name, errno_text(re))
	}
	_ = linux.fsync(dirfd)
	return .Done, ""
}

// A Target is one note the run may replace, as it was found on the disk.
Target :: struct {
	path:   string, // in the vault
	folder: string,
	name:   string,
	dirfd:  linux.Fd, // -1 while the folder is missing
	exists: bool,
	text:   string,
	perm:   u32,
}

// open_target reads a note without making anything. conflict says that a
// conflicted copy is beside it, and the note is not read then. The caller
// closes the target, whatever the result.
open_target :: proc(r: ^Run, path: string) -> (t: Target, conflict: bool, why: string) {
	t.path = path
	t.folder, t.name = split_note_path(path)
	t.perm = 0o644
	// "." is the vault itself: each target has a descriptor of its own.
	t.dirfd, why = open_folder(r.vault_fd, t.folder if t.folder != "" else ".")
	if why != "" || t.dirfd < 0 {
		return
	}
	conflict, why = has_conflicted_copy(t.dirfd, stem_of(t.name))
	if why != "" || conflict {
		return
	}
	t.text, t.exists, why = read_file_at(t.dirfd, t.name, context.allocator)
	if why != "" {
		why = fmt.tprintf("%s: %s", path, why)
		return
	}
	st: linux.Stat
	if t.exists && linux.fstatat(t.dirfd, cstr(t.name), &st, {.SYMLINK_NOFOLLOW}) == .NONE {
		t.perm = transmute(u32)st.mode & 0o7777
	}
	return
}

// as_found is the note's text, or nil when there is none.
as_found :: proc(t: Target) -> Maybe(string) {
	return t.text if t.exists else nil
}

close_target :: proc(t: Target) {
	if t.dirfd >= 0 {
		linux.close(t.dirfd)
	}
}

// replace_target writes text over the note, if it still is as open_target
// found it. The path is in the uncommitted list before the note changes, and
// leaves it again when the note did not change and was not in it before.
replace_target :: proc(r: ^Run, t: ^Target, text: string) -> string {
	if t.dirfd < 0 {
		why: string
		t.dirfd, _, why = open_dir_at(r.vault_fd, t.folder, true)
		if why != "" {
			return why
		}
	}
	listed := has_string(r.uncommitted[:], t.path)
	if !listed {
		append(&r.uncommitted, t.path)
		if why := write_uncommitted(r); why != "" {
			pop(&r.uncommitted)
			return why
		}
	}
	result, why := replace_checked(t.dirfd, t.name, text, as_found(t^), t.perm)
	if result == .Done {
		return ""
	}
	if !listed {
		pop(&r.uncommitted)
		// A path too many in the list is harmless: the commit leaves out one
		// that is not on the disk, and one without a change adds nothing.
		_ = write_uncommitted(r)
	}
	if result == .Changed {
		return fmt.tprintf("%s changed while it was being written", t.path)
	}
	return fmt.tprintf("%s: %s", t.path, why)
}

// The lock and the state directory.
make_state :: proc(dir: string) -> string {
	if dir == "" {
		return "there is no state directory"
	}
	for i := 1; i <= len(dir); i += 1 {
		if i < len(dir) && dir[i] != '/' {
			continue
		}
		e := linux.mkdir(cstr(dir[:i]), mode_of(0o700))
		if e != .NONE && e != .EEXIST {
			return fmt.tprintf("cannot make the state directory %s: %s", dir[:i], errno_text(e))
		}
	}
	return ""
}

Lock_Result :: enum {
	Ok,
	Timeout,
	Failed,
}

lock_state :: proc(dir: string, wait_ms: int) -> (out_fd: linux.Fd, result: Lock_Result, why: string) {
	if why = make_state(dir); why != "" {
		return -1, .Failed, why
	}
	path := fmt.tprintf("%s/lock", dir)
	fd, e := openat_retry(linux.AT_FDCWD, path, {.RDWR, .CREAT, .CLOEXEC, .NOFOLLOW}, mode_of(0o600))
	if e != .NONE {
		return -1, .Failed, fmt.tprintf("cannot open the lock %s: %s", path, errno_text(e))
	}
	start: time.Tick
	for waited := false; ; waited = true {
		fe := linux.flock(fd, {.EX, .NB})
		#partial switch fe {
		case .NONE:
			return fd, .Ok, ""
		case .EWOULDBLOCK, .EINTR:
		case:
			linux.close(fd)
			return -1, .Failed, fmt.tprintf("cannot lock %s: %s", path, errno_text(fe))
		}
		if !waited {
			start = time.tick_now()
		} else if time.duration_milliseconds(time.tick_since(start)) >= f64(wait_ms) {
			linux.close(fd)
			return -1, .Timeout, fmt.tprintf("another ravnix-wiki holds %s for %d s; try again when it is done", path, wait_ms / 1000)
		}
		time.sleep(10 * time.Millisecond)
	}
}

unlock_state :: proc(fd: linux.Fd) {
	if fd >= 0 {
		linux.flock(fd, {.UN})
		linux.close(fd)
	}
}

// The uncommitted list.
state_file_path :: proc(state, name: string) -> string {
	return fmt.tprintf("%s/%s", state, name)
}

// Its lines are whole paths, since runs for several vaults may share a state
// directory: the real vault and a copy of it, say. A run commits its own
// vault's lines and keeps the others.

// whole_path is a path in the run's vault as the list and the commit name it.
whole_path :: proc(r: ^Run, path: string) -> string {
	return strings.concatenate({r.vault, "/", path}, r.allocator)
}

Listed :: enum {
	Not_Allowed, // names no note this tool may write in any vault
	Ours,
	Kept, // in another vault, or a hub while nobody can say which are allowed
}

// listed_path reads a line of the list. path is the one in the run's own
// vault, or "" for a line that is not Ours.
listed_path :: proc(r: ^Run, line: string) -> (path: string, listed: Listed) {
	allowed :: proc(path: string) -> bool {
		return step_path_problem(path) == "" || is_log_note_path(path)
	}
	here := strings.has_prefix(line, r.vault) && strings.has_prefix(line[len(r.vault):], "/")
	if here {
		rest := line[len(r.vault) + 1:]
		if allowed(rest) || hub_path_problem(r, rest) == "" {
			return rest, .Ours
		}
		if hub_shape_problem(rest) == "" {
			return "", .Kept if r.config_why != "" else .Not_Allowed
		}
	}
	if !strings.has_prefix(line, "/") {
		return "", .Not_Allowed
	}
	name := strings.last_index_byte(line, '/')
	folder := strings.last_index_byte(line[:name], '/')
	// What the other vault calls its areas, its own runs check.
	in_folder := line[folder + 1:]
	if allowed(line[name + 1:]) || allowed(in_folder) || (!here && hub_shape_problem(in_folder) == "") {
		return "", .Kept
	}
	return "", .Not_Allowed
}

// read_uncommitted fills r.uncommitted and r.elsewhere. stale says that the
// file holds lines that neither kept.
read_uncommitted :: proc(r: ^Run) -> (stale: bool, why: string) {
	path := state_file_path(r.state, UNCOMMITTED_NAME)
	fd, e := openat_retry(linux.AT_FDCWD, path, {.NOFOLLOW, .CLOEXEC})
	if e == .ENOENT {
		return false, ""
	}
	if e == .ELOOP {
		return false, fmt.tprintf("%s is a symbolic link", path)
	}
	if e != .NONE {
		return false, fmt.tprintf("cannot read %s: %s", path, errno_text(e))
	}
	data, too_big, re := read_fd(fd, 8 * 1024 * 1024, context.allocator)
	linux.close(fd)
	if too_big || re != .NONE {
		return false, fmt.tprintf("cannot read %s: %s", path, "it is too big" if too_big else errno_text(re))
	}
	for line in strings.split_lines(strings.trim_suffix(data, "\n"), context.allocator) {
		note, listed := listed_path(r, line)
		switch {
		case listed == .Not_Allowed:
			warn_err(r.errf, "dropping %q from the uncommitted list: not an allowed path", line)
			stale = true
		case listed == .Ours:
			append_unique(&r.uncommitted, note)
		case on_disk(linux.AT_FDCWD, line):
			append_unique(&r.elsewhere, line)
		case:
			stale = true
		}
	}
	return stale, ""
}

write_uncommitted :: proc(r: ^Run) -> string {
	if len(r.uncommitted) + len(r.elsewhere) == 0 {
		return remove_state(r.state, UNCOMMITTED_NAME)
	}
	b := strings.builder_make(context.allocator)
	for line in r.elsewhere {
		strings.write_string(&b, line)
		strings.write_byte(&b, '\n')
	}
	for p in r.uncommitted {
		strings.write_string(&b, whole_path(r, p))
		strings.write_byte(&b, '\n')
	}
	return replace_state(r.state, UNCOMMITTED_NAME, strings.to_string(b))
}

remove_state :: proc(state, name: string) -> string {
	path := state_file_path(state, name)
	e := linux.unlinkat(linux.AT_FDCWD, cstr(path), {})
	if e != .NONE && e != .ENOENT {
		return fmt.tprintf("cannot clear %s: %s", path, errno_text(e))
	}
	return ""
}

// replace_state writes a file of the state directory by way of a rename, so a
// run that is killed leaves the old one or the new one. With to_disk it waits
// for the disk, so that a power cut does the same.
replace_state :: proc(state, name, text: string, to_disk := true) -> string {
	final := state_file_path(state, name)
	tmp := fmt.tprintf("%s/.%s.part", state, name)
	fd, e := openat_retry(linux.AT_FDCWD, tmp, {.WRONLY, .CREAT, .TRUNC, .CLOEXEC, .NOFOLLOW}, mode_of(0o600))
	if e != .NONE {
		return fmt.tprintf("cannot write %s: %s", tmp, errno_text(e))
	}
	we := write_all(fd, transmute([]u8)text)
	if we == .NONE && to_disk {
		we = linux.fsync(fd)
	}
	linux.close(fd)
	if we != .NONE {
		linux.unlinkat(linux.AT_FDCWD, cstr(tmp), {})
		return fmt.tprintf("cannot write %s: %s", tmp, errno_text(we))
	}
	re := linux.renameat(linux.AT_FDCWD, cstr(tmp), linux.AT_FDCWD, cstr(final))
	if re != .NONE {
		linux.unlinkat(linux.AT_FDCWD, cstr(tmp), {})
		return fmt.tprintf("cannot replace %s: %s", final, errno_text(re))
	}
	return ""
}

// on_disk says whether a listed path is there, as anything. When the disk
// does not say, it counts as there.
on_disk :: proc(vault_fd: linux.Fd, path: string) -> bool {
	st: linux.Stat
	e := linux.fstatat(vault_fd, cstr(path), &st, {.SYMLINK_NOFOLLOW})
	return e != .ENOENT && e != .ENOTDIR
}

// The vault: a directory that holds a .obsidian directory.
open_vault :: proc(path: string) -> (out_fd: linux.Fd, why: string) {
	fd, e := openat_retry(linux.AT_FDCWD, path, {.DIRECTORY, .CLOEXEC})
	if e != .NONE {
		return -1, fmt.tprintf("%s is not a vault: %s", path, errno_text(e))
	}
	obs, e2 := openat_retry(fd, ".obsidian", {.DIRECTORY, .CLOEXEC, .NOFOLLOW})
	if e2 != .NONE {
		linux.close(fd)
		#partial switch e2 {
		case .ENOENT:
			return -1, fmt.tprintf("%s is not a vault: there is no .obsidian directory", path)
		case .ELOOP:
			return -1, fmt.tprintf("%s is not a vault: .obsidian is a symbolic link", path)
		case .ENOTDIR:
			return -1, fmt.tprintf("%s is not a vault: .obsidian is not a directory", path)
		}
		return -1, fmt.tprintf("%s is not a vault: cannot open .obsidian: %s", path, errno_text(e2))
	}
	linux.close(obs)
	return fd, ""
}
