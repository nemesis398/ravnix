// What the tests share: a throwaway vault under TMPDIR, a stand-in commit
// program, a snapshot of a tree, and a few steps driven by thread-local
// values.
package ravnix_wiki_tests

import "base:runtime"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:testing"
import "core:time"
import wiki ".."

DAY :: "2026-12-19"
CLOCK :: "03:30"

Fixture :: struct {
	t:       ^testing.T,
	owner:   runtime.Allocator,
	arena:   virtual.Arena,
	a:       runtime.Allocator,
	dir:     string,
	vault:   string,
	state:   string,
	outside: string,
	commit:  string,
}

self_exe :: proc(f: ^Fixture) -> string {
	path, err := os.read_link("/proc/self/exe", f.a)
	if err != nil {
		return ""
	}
	return path
}

fixture :: proc(t: ^testing.T, with_obsidian := true) -> ^Fixture {
	f := new(Fixture)
	f.t = t
	f.owner = context.allocator
	if virtual.arena_init_growing(&f.arena) != nil {
		testing.fail_now(t, "no memory for the fixture's arena")
	}
	f.a = virtual.arena_allocator(&f.arena)
	tmp := os.get_env("TMPDIR", f.a)
	if tmp == "" {
		tmp = "/tmp"
	}
	dir, err := os.make_directory_temp(tmp, "rw-*", f.a)
	if err != nil {
		testing.fail_now(t, "cannot make the test's directory under TMPDIR")
	}
	f.dir = dir
	f.vault = join(f, "vault")
	f.state = join(f, "state")
	f.outside = join(f, "outside")
	expect_no_err(f, os.make_directory(f.vault), "make the vault")
	if with_obsidian {
		obsidian := join(f, "vault", ".obsidian")
		expect_no_err(f, os.make_directory(obsidian), "make .obsidian")
		write_file(f, join(f, "vault", ".obsidian", "app.json"), "{}\n")
	}
	f.commit = join(f, "commit")
	expect_no_err(f, os.symlink(self_exe(f), f.commit), "link the commit program")
	return f
}

fixture_destroy :: proc(f: ^Fixture) {
	_ = os.remove_all(f.dir)
	virtual.arena_destroy(&f.arena)
	free(f, f.owner)
}

join :: proc(f: ^Fixture, parts: ..string) -> string {
	all := make([dynamic]string, 0, len(parts) + 1, f.a)
	append(&all, f.dir)
	append(&all, ..parts)
	return strings.join(all[:], "/", f.a)
}

expect_no_err :: proc(f: ^Fixture, err: os.Error, what: string) {
	testing.expectf(f.t, err == nil, "%s: %v", what, err)
}

write_file :: proc(f: ^Fixture, path: string, data: string) {
	expect_no_err(f, os.write_entire_file(path, data), "write a file")
}

read_file :: proc(f: ^Fixture, path: string) -> string {
	data, err := os.read_entire_file(path, f.a)
	if err != nil {
		return ""
	}
	return string(data)
}

make_dir :: proc(f: ^Fixture, path: string) {
	expect_no_err(f, os.make_directory(path), "make a directory")
}

make_dirs :: proc(f: ^Fixture, base: string, parts: ..string) {
	cur := base
	for p in parts {
		cur = strings.concatenate({cur, "/", p}, f.a)
		expect_no_err(f, os.make_directory(cur), "make a directory")
	}
}

Result :: struct {
	code: int,
	out:  string,
	err:  string,
}

env :: proc(f: ^Fixture) -> wiki.Environment {
	return wiki.Environment {
		state_home = "",
		home = "",
		commit = f.commit,
		lock_wait_ms = 200,
		day = DAY,
		time = CLOCK,
	}
}

// run_full runs the command line exactly as given.
run_full :: proc(f: ^Fixture, e: wiki.Environment, steps: []wiki.Step, args: ..string) -> Result {
	out_path := join(f, "stdout")
	err_path := join(f, "stderr")
	outf, oerr := os.create(out_path)
	errf, eerr := os.create(err_path)
	if oerr != nil || eerr != nil {
		testing.fail_now(f.t, "cannot create the files for the output")
	}
	code := wiki.run(args, e, steps, outf, errf)
	os.close(outf)
	os.close(errf)
	return Result{code = code, out = read_file(f, out_path), err = read_file(f, err_path)}
}

// run runs with the fixture's vault, state and commit program in front.
run_env :: proc(f: ^Fixture, e: wiki.Environment, steps: []wiki.Step, args: ..string) -> Result {
	all := make([dynamic]string, 0, 6 + len(args), f.a)
	append(&all, "--vault", f.vault, "--state", f.state, "--commit", f.commit)
	append(&all, ..args)
	return run_full(f, e, steps, ..all[:])
}

run :: proc(f: ^Fixture, steps: []wiki.Step, args: ..string) -> Result {
	return run_env(f, env(f), steps, ..args)
}

lines :: proc(f: ^Fixture, text: string) -> []string {
	if text == "" {
		return {}
	}
	return strings.split(strings.trim_suffix(text, "\n"), "\n", f.a)
}

log_path :: proc(f: ^Fixture, day := DAY) -> string {
	return strings.concatenate({"Log/Log ", day, " – night.md"}, f.a)
}

log_abs :: proc(f: ^Fixture, day := DAY) -> string {
	return join(f, "vault", log_path(f, day))
}

log_note :: proc(f: ^Fixture, day := DAY) -> string {
	return read_file(f, log_abs(f, day))
}

header :: proc(f: ^Fixture, day := DAY) -> string {
	return strings.concatenate({
		"---\ntype: log\ncreated: ",
		day,
		"\ndescription: \"What the wiki's scripts wrote on their own that day.\"\n---\n\n",
	}, f.a)
}

expected_log :: proc(f: ^Fixture, day: string, line: string) -> string {
	return strings.concatenate({header(f, day), "- ", CLOCK, " ", line, "\n"}, f.a)
}

commit_calls :: proc(f: ^Fixture) -> [][]string {
	path := join(f, "commit-log")
	if !os.exists(path) {
		return nil
	}
	text := read_file(f, path)
	out := make([dynamic][]string, 0, 1, f.a)
	for chunk in strings.split(text, "--\n", f.a) {
		if chunk == "" {
			continue
		}
		trimmed := strings.trim_suffix(chunk, "\n")
		words := strings.split(trimmed, "\n", f.a)
		// Every path must come whole; the tests name it in the vault.
		vault := strings.concatenate({f.vault, "/"}, f.a)
		for &w in words[1:] {
			testing.expectf(f.t, strings.has_prefix(w, vault), "%q is no whole path in the vault", w)
			w = strings.trim_prefix(w, vault)
		}
		append(&out, words)
	}
	return out[:]
}

commit_marker :: proc(f: ^Fixture, name: string) {
	write_file(f, join(f, name), "set\n")
}

uncommitted_abs :: proc(f: ^Fixture, state := "") -> string {
	st := state if state != "" else f.state
	return strings.concatenate({st, "/uncommitted"}, f.a)
}

// list_uncommitted writes the list of an earlier run in the fixture's vault.
list_uncommitted :: proc(f: ^Fixture, paths: ..string) {
	b := strings.builder_make(f.a)
	for p in paths {
		strings.write_string(&b, join(f, "vault", p))
		strings.write_byte(&b, '\n')
	}
	write_file(f, uncommitted_abs(f), strings.to_string(b))
}

// Snapshots hold every file, directory and link under root. A directory's
// mtime is not kept, since making a child changes it.
Entry_Kind :: enum {
	File,
	Dir,
	Symlink,
}

Entry :: struct {
	kind:       Entry_Kind,
	content:    string,
	link:       string,
	mtime_sec:  uint,
	mtime_nsec: uint,
}

Snapshot :: map[string]Entry

snapshot_tree :: proc(f: ^Fixture, root: string) -> Snapshot {
	s := make(Snapshot, f.a)
	snapshot_walk(f, root, "", &s)
	return s
}

snapshot_walk :: proc(f: ^Fixture, dir: string, prefix: string, s: ^Snapshot) {
	entries, err := os.read_all_directory_by_path(dir, f.a)
	if err != nil {
		return
	}
	for e in entries {
		rel := e.name if prefix == "" else strings.concatenate({prefix, "/", e.name}, f.a)
		full := strings.concatenate({dir, "/", e.name}, f.a)
		st: linux.Stat
		cpath := strings.clone_to_cstring(full, f.a)
		if linux.fstatat(linux.AT_FDCWD, cpath, &st, {.SYMLINK_NOFOLLOW}) != .NONE {
			continue
		}
		if linux.S_ISLNK(st.mode) {
			target, _ := os.read_link(full, f.a)
			s[rel] = Entry{kind = .Symlink, link = target}
		} else if linux.S_ISDIR(st.mode) {
			s[rel] = Entry{kind = .Dir}
			snapshot_walk(f, full, rel, s)
		} else {
			s[rel] = Entry {
				kind       = .File,
				content    = read_file(f, full),
				mtime_sec  = st.mtime.time_sec,
				mtime_nsec = st.mtime.time_nsec,
			}
		}
	}
}

without_log :: proc(f: ^Fixture, s: Snapshot) -> Snapshot {
	out := make(Snapshot, f.a)
	for k, v in s {
		if k == "Log" || strings.has_prefix(k, "Log/") {
			continue
		}
		out[k] = v
	}
	return out
}

expect_snapshots_equal :: proc(t: ^testing.T, a, b: Snapshot) {
	testing.expectf(t, len(a) == len(b), "snapshots have %d and %d entries", len(a), len(b))
	for k, va in a {
		vb, ok := b[k]
		if !ok {
			testing.expectf(t, false, "%s is missing after the run", k)
			continue
		}
		testing.expectf(t, va.kind == vb.kind, "%s changed kind", k)
		testing.expectf(t, va.content == vb.content, "%s changed content", k)
		testing.expectf(t, va.link == vb.link, "%s changed link", k)
		testing.expectf(t, va.mtime_sec == vb.mtime_sec && va.mtime_nsec == vb.mtime_nsec, "%s changed mtime", k)
	}
}

mtime_of :: proc(f: ^Fixture, path: string) -> (sec: uint, nsec: uint) {
	st: linux.Stat
	cpath := strings.clone_to_cstring(path, f.a)
	testing.expect_value(f.t, linux.fstatat(linux.AT_FDCWD, cpath, &st, {.SYMLINK_NOFOLLOW}), linux.Errno.NONE)
	return st.mtime.time_sec, st.mtime.time_nsec
}

open_dir :: proc(f: ^Fixture, path: string) -> linux.Fd {
	fd, e := linux.open(strings.clone_to_cstring(path, f.a), {.DIRECTORY, .CLOEXEC})
	testing.expect_value(f.t, e, linux.Errno.NONE)
	return fd
}

has :: proc(list: []string, word: string) -> bool {
	for w in list {
		if w == word {
			return true
		}
	}
	return false
}

// The test steps take their values from the test's thread, so tests can run
// at the same time without sharing them.
@(thread_local)
t_index_text: string
@(thread_local)
t_topic_path: string
@(thread_local)
t_topic_text: string
@(thread_local)
t_put_path: string
@(thread_local)
t_put_text: string
@(thread_local)
t_fail_reason: string

// put_over replaces whatever is there, as a step that owns the whole note.
put_over :: proc(r: ^wiki.Run, path, text: string) -> string {
	was, _ := wiki.look(r, path)
	return wiki.put(r, path, text, was)
}

step_index :: proc(r: ^wiki.Run) -> string {
	return put_over(r, "Index.md", t_index_text)
}

step_topic :: proc(r: ^wiki.Run) -> string {
	return put_over(r, t_topic_path, t_topic_text)
}

step_put :: proc(r: ^wiki.Run) -> string {
	return wiki.put(r, t_put_path, t_put_text, nil)
}

step_fail :: proc(r: ^wiki.Run) -> string {
	_ = r
	return t_fail_reason
}

step_noop :: proc(r: ^wiki.Run) -> string {
	_ = r
	return ""
}

index_step :: proc() -> wiki.Step {
	return wiki.Step{name = "index", run = step_index}
}

topics_step :: proc() -> wiki.Step {
	return wiki.Step{name = "topics", run = step_topic}
}

sleep_briefly :: proc() {
	time.sleep(15 * time.Millisecond)
}

// step_three writes three topics from paths in the temp allocator, which it
// empties after each one, as a step does that goes through many notes.
step_three :: proc(r: ^wiki.Run) -> string {
	for name in ([]string{"Eins", "Zwei", "Drei"}) {
		path := fmt.tprintf("Topics/%s.md", name)
		if why := wiki.put(r, path, "text\n", nil); why != "" {
			return why
		}
		free_all(context.temp_allocator)
	}
	return ""
}

@(thread_local)
t_edit_path: string

// step_late looks at the index, builds its text while someone edits the note
// at t_edit_path, and puts it.
step_late :: proc(r: ^wiki.Run) -> string {
	was, why := wiki.look(r, "Index.md")
	if why != "" {
		return why
	}
	_ = os.write_entire_file(t_edit_path, "a person's line\n")
	return wiki.put(r, "Index.md", "generated\n", was)
}
