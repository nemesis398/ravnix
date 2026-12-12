// What the tests share: a throwaway tree under TMPDIR for each test, with
// the job's data, state and secrets directories and a bin directory of fake
// programs (fakes.odin), and an arena for everything the test allocates.
//
// The fakes keep their world in files in the bin directory: the NAS and
// Internxt snapshots of each host as restic's JSON, the files that make a
// call fail, and the log of every call. A test sets the world up, runs the
// whole command in this process, and reads the log.
package ravnix_restic_job_tests

import "base:runtime"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:sys/linux"
import "core:testing"
import "core:time"
import job ".."

// 2027-01-15T08:00:00Z, the clock of every run.
NOW :: time.Time{_nsec = 1_800_000_000_000_000_000}
// Six hours before NOW, written with an offset and nanoseconds as restic
// writes it.
FRESH :: "2027-01-15T03:00:00.123456789+01:00"
REMOTE :: "offsite:Backups/estate-test"
GIB :: 1 << 30
PUSH_URL :: "https://kuma.example.test/api/push/tok3nS3cret"

Fixture :: struct {
	t:           ^testing.T,
	arena:       virtual.Arena,
	a:           runtime.Allocator,
	dir:         string,
	bin:         string,
	data:        string,
	state:       string,
	secrets:     string,
	config:      string,
	hosts:       []string,
	estate:      []string,
	stale_hours: int,
	// The free-space limits in GiB; 0 leaves the key out of the config.
	min_free:    int,
	warn_free:   int,
	env:         job.Env,
	opts:        job.Options,
}

Snap :: struct {
	id, original, hostname, time: string,
}

Ran :: struct {
	code: int,
	out:  string,
	err:  string,
}

// fixture makes the tree for hosts: each with a repository directory, a
// password file and one fresh snapshot on the NAS, none on Internxt, and no
// ledger. fixture_destroy removes it and frees the arena.
fixture :: proc(t: ^testing.T, hosts: ..string) -> ^Fixture {
	f := new(Fixture)
	f.t = t
	if virtual.arena_init_growing(&f.arena) != nil {
		testing.fail_now(t, "no memory for the fixture's arena")
	}
	f.a = virtual.arena_allocator(&f.arena)
	context.allocator = f.a
	tmp := os.get_env("TMPDIR", f.a)
	if tmp == "" {
		tmp = "/tmp"
	}
	dir, err := os.make_directory_temp(tmp, "rj-*", f.a)
	if err != nil {
		testing.fail_now(t, "cannot make the test's directory under TMPDIR")
	}
	f.dir = dir
	f.bin = pj(f, dir, "bin")
	f.data = pj(f, dir, "data")
	f.state = pj(f, dir, "state")
	f.secrets = pj(f, dir, "secrets")
	f.config = pj(f, dir, "config.json")
	for d in ([]string{f.bin, f.data, f.state, f.secrets}) {
		if os.make_directory(d) != nil {
			testing.fail_now(t, "cannot make the test's directories")
		}
	}
	exe, lerr := os.read_link("/proc/self/exe", f.a)
	if lerr != nil {
		testing.fail_now(t, "cannot find the test program")
	}
	for name in ([]string{"restic", "rclone", "curl", "ravnix-retention", "ravnix-restic-job"}) {
		if os.symlink(exe, pj(f, f.bin, name)) != nil {
			testing.fail_now(t, "cannot link a fake program")
		}
	}
	put(f, "fake-world", "")
	put(f, "state-dir", f.state)
	put(f, "secrets-dir", f.secrets)
	write(f, pj(f, f.secrets, "internxt.pass"), "pw-internxt-s3cret\n")
	f.hosts = make([]string, len(hosts))
	copy(f.hosts, hosts)
	f.estate = make([]string, 2)
	f.estate[0], f.estate[1] = "estate-nas", "estate-box"
	f.stale_hours = 48
	for h in hosts {
		_ = os.make_directory(pj(f, f.data, h))
		write(f, pj(f, f.secrets, strings.concatenate({h, ".pass"})), strings.concatenate({"pw-", h, "-s3cret\n"}))
		set_nas(f, h, {id = id(h, "1"), hostname = h, time = FRESH})
	}
	f.env = {prune = "", path = f.bin, tmp = f.dir}
	f.opts = job.default_options()
	f.opts.now = NOW
	f.opts.socket_wait = 20 * time.Second
	return f
}

fixture_destroy :: proc(f: ^Fixture) {
	if f.opts.stop_fd >= 0 {
		_ = linux.close(f.opts.stop_fd)
	}
	_ = os.remove_all(f.dir)
	virtual.arena_destroy(&f.arena)
	free(f)
}

pj :: proc(f: ^Fixture, parts: ..string) -> string {
	s, _ := filepath.join(parts, f.a)
	return s
}

write :: proc(f: ^Fixture, path, data: string) {
	if err := os.write_entire_file(path, data); err != nil {
		testing.fail_now(f.t, "cannot write a test file")
	}
}

// put writes a file of the fakes' world.
put :: proc(f: ^Fixture, name, data: string) {
	write(f, pj(f, f.bin, name), data)
}

// got reads a file of the fakes' world.
got :: proc(f: ^Fixture, name: string) -> (string, bool) {
	data, err := os.read_entire_file(pj(f, f.bin, name), f.a)
	return string(data), err == nil
}

// id makes a snapshot id of 64 hex digits from a host and a tag of hex
// digits: the same arguments, the same id.
id :: proc(host, tag: string) -> string {
	h: u32 = 2166136261
	for c in transmute([]byte)host {
		h = (h ~ u32(c)) * 16777619
	}
	s := fmt.tprintf("%08x%s", h, tag)
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, s)
	for strings.builder_len(b) < 64 {
		strings.write_byte(&b, 'e')
	}
	return strings.to_string(b)
}

// copy_id is the Internxt id the fake restic gives the copy of a snapshot.
copy_id :: proc(original: string) -> string {
	return strings.reverse(original, context.temp_allocator)
}

snaps_json :: proc(f: ^Fixture, snaps: []Snap) -> string {
	b := strings.builder_make(f.a)
	strings.write_string(&b, "[")
	for s, i in snaps {
		if i > 0 {
			strings.write_string(&b, ",")
		}
		fmt.sbprintf(&b, `{{"time":%q,"tree":"aa","paths":["/home/x"],"hostname":%q,"username":"x","id":%q,"short_id":%q`, s.time, s.hostname, s.id, s.id[:8])
		if s.original != "" {
			fmt.sbprintf(&b, `,"original":%q`, s.original)
		}
		strings.write_string(&b, "}")
	}
	strings.write_string(&b, "]")
	return strings.to_string(b)
}

set_nas :: proc(f: ^Fixture, host: string, snaps: ..Snap) {
	put(f, strings.concatenate({"nas-", host, ".json"}, f.a), snaps_json(f, snaps))
}

set_ix :: proc(f: ^Fixture, host: string, snaps: ..Snap) {
	put(f, strings.concatenate({"ix-", host, ".json"}, f.a), snaps_json(f, snaps))
}

ledger_path :: proc(f: ^Fixture, host: string) -> string {
	return pj(f, f.state, "copied", host)
}

set_ledger :: proc(f: ^Fixture, host: string, ids: ..string) {
	_ = os.make_directory(pj(f, f.state, "copied"))
	b := strings.builder_make(f.a)
	for i in ids {
		strings.write_string(&b, i)
		strings.write_byte(&b, '\n')
	}
	write(f, ledger_path(f, host), strings.to_string(b))
}

// ledger reads a host's ledger; ok is false when there is none.
ledger :: proc(f: ^Fixture, host: string) -> (text: string, ok: bool) {
	data, err := os.read_entire_file(ledger_path(f, host), f.a)
	return string(data), err == nil
}

// lines joins ids into the text of a ledger, one per line.
lines :: proc(f: ^Fixture, ids: ..string) -> string {
	b := strings.builder_make(f.a)
	for i in ids {
		strings.write_string(&b, i)
		strings.write_byte(&b, '\n')
	}
	return strings.to_string(b)
}

write_config :: proc(f: ^Fixture) {
	b := strings.builder_make(f.a)
	strings.write_string(&b, `{"hosts": [`)
	for h, i in f.hosts {
		fmt.sbprintf(&b, "%s%q", ", " if i > 0 else "", h)
	}
	strings.write_string(&b, `], "estate_names": [`)
	for h, i in f.estate {
		fmt.sbprintf(&b, "%s%q", ", " if i > 0 else "", h)
	}
	fmt.sbprintf(&b, `], "data_dir": %q, "state_dir": %q, "secrets_dir": %q, "internxt_remote": %q, "retention": %q, "stale_hours": %d`, f.data, f.state, f.secrets, REMOTE, pj(f, f.bin, "ravnix-retention"), f.stale_hours)
	if f.min_free != 0 {
		fmt.sbprintf(&b, `, "min_free_gib": %d`, f.min_free)
	}
	if f.warn_free != 0 {
		fmt.sbprintf(&b, `, "warn_free_gib": %d`, f.warn_free)
	}
	strings.write_string(&b, "}")
	write(f, f.config, strings.to_string(b))
}

// run writes the config from the fixture and runs the command cmd on it.
run :: proc(f: ^Fixture, cmd := "run") -> Ran {
	write_config(f)
	return run_args(f, {cmd, "--config", f.config})
}

// run_args runs the whole command with args, its output in files.
run_args :: proc(f: ^Fixture, args: []string) -> (r: Ran) {
	context.allocator = f.a
	out_path := pj(f, f.dir, "stdout")
	err_path := pj(f, f.dir, "stderr")
	out, oerr := os.create(out_path)
	errf, eerr := os.create(err_path)
	if oerr != nil || eerr != nil {
		testing.fail_now(f.t, "cannot make the output files")
	}
	r.code = job.run(args, f.env, f.opts, out, errf)
	os.close(out)
	os.close(errf)
	o, _ := os.read_entire_file(out_path, f.a)
	e, _ := os.read_entire_file(err_path, f.a)
	r.out, r.err = string(o), string(e)
	return
}

// calls is the log of the fakes: one call per entry, its program's name
// and arguments.
calls :: proc(f: ^Fixture) -> [][]string {
	text, _ := got(f, "calls")
	out := make([dynamic][]string, f.a)
	for line in strings.split_lines(strings.trim_right(text, "\n"), f.a) {
		if line == "" {
			continue
		}
		append(&out, strings.split(line, "\t", f.a))
	}
	return out[:]
}

has_word :: proc(argv: []string, word: string) -> bool {
	for a in argv {
		if a == word {
			return true
		}
	}
	return false
}

// matches says whether a call has all of words among its arguments.
matches :: proc(argv: []string, words: []string) -> bool {
	for w in words {
		if !has_word(argv, w) {
			return false
		}
	}
	return true
}

// find_call is the index of the first call with all of words, or -1.
find_call :: proc(f: ^Fixture, words: ..string) -> int {
	for c, i in calls(f) {
		if matches(c, words) {
			return i
		}
	}
	return -1
}

// value_of is the argument after the first flag in a call, or "".
value_of :: proc(argv: []string, flag: string) -> string {
	for a, i in argv {
		if a == flag && i + 1 < len(argv) {
			return argv[i + 1]
		}
	}
	return ""
}

count_calls :: proc(f: ^Fixture, words: ..string) -> int {
	n := 0
	for c in calls(f) {
		if matches(c, words) {
			n += 1
		}
	}
	return n
}

// nas_repo and the Internxt marker name a call's repository.
nas_repo :: proc(f: ^Fixture, host: string) -> string {
	return pj(f, f.data, host)
}

// is_internxt says whether a restic call goes to the Internxt repository.
is_internxt :: proc(argv: []string) -> bool {
	for a, i in argv {
		if a == "-r" && i + 1 < len(argv) {
			return strings.has_prefix(argv[i + 1], "rest:http+unix://")
		}
	}
	return false
}

// find_restic is the index of the first restic call of command cmd for host
// on the NAS (internxt false) or on Internxt, or -1.
find_restic :: proc(f: ^Fixture, cmd, host: string, internxt: bool) -> int {
	for c, i in calls(f) {
		if len(c) == 0 || c[0] != "restic" || !has_word(c, cmd) || is_internxt(c) != internxt {
			continue
		}
		if internxt && has_word(c, host) {
			return i
		}
		if !internxt && has_word(c, nas_repo(f, host)) {
			return i
		}
	}
	return -1
}

count_entries :: proc(f: ^Fixture, dir: string) -> int {
	d, err := os.open(dir)
	if err != nil {
		return 0
	}
	defer os.close(d)
	entries, _ := os.read_dir(d, -1, f.a)
	return len(entries)
}

// stop_on_hang gives the run a stop descriptor, as main's signal pipe is:
// the FIFO stop-fifo in bin, which the fake restic writes to when it hangs,
// so the run sees a stop signal arrive while that call runs.
stop_on_hang :: proc(f: ^Fixture) {
	path := strings.clone_to_cstring(pj(f, f.bin, "stop-fifo"), f.a)
	if linux.mknodat(linux.AT_FDCWD, path, {.IFIFO, .IRUSR, .IWUSR}, 0) != .NONE {
		testing.fail_now(f.t, "cannot make the stop FIFO")
	}
	// Read and write, so that opening it never waits for the other end.
	fd, err := linux.open(path, {.RDWR, .NONBLOCK, .CLOEXEC})
	if err != .NONE {
		testing.fail_now(f.t, "cannot open the stop FIFO")
	}
	f.opts.stop_fd = fd
}
