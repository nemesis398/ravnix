// The stand-ins the job runs as real processes: restic, rclone, curl and
// ravnix-retention, and the job itself for the tests of its signals. Each is this test program itself, started through a
// link in the test's bin directory whose name says which one to be:
// fake_programs runs before the test runner does, plays the part and exits,
// when the name is one of theirs and the directory holds fake-world (as
// ravnix-dict's tests/fakes.odin does).
//
// Every call is appended to bin/calls, the program's name and arguments
// separated by tabs. The world is files in bin:
//
//   restic   -r DIR (the NAS) or -r rest:http+unix://SOCK:/ (Internxt, which
//            needs SOCK to exist). Every call needs --password-file
//            secrets-dir/HOST.pass on the NAS and secrets-dir/internxt.pass
//            on Internxt, and a copy --from-password-file
//            secrets-dir/HOST.pass of its --host, where the file secrets-dir
//            names the secrets directory; a wrong one exits 1.
//            cat config: {"chunker_polynomial": poly-HOST or poly-internxt,
//              2b5f81c3e94a07 without one}
//            snapshots: nas-HOST.json, or ix-HOST.json for --host HOST
//            copy: first appends the snapshots of nas-adds-HOST.json to
//              nas-HOST.json, when it exists (a backup landing during the
//              copy), then adds to ix-HOST.json a copy of every snapshot of
//              nas-HOST.json that Internxt lacks, its id copy_id(original),
//              and then the snapshots of copy-adds-HOST.json, when it exists
//              (another machine copying under the name at the same time)
//            unlock: prints what restic prints
//            forget: writes the ledger as it stands to
//              ledger-at-forget-nas-HOST or ledger-at-forget-internxt-HOST
//            fail-CMD-nas-HOST or fail-CMD-internxt-HOST makes CMD exit 1.
//            hang-CMD-nas-HOST or hang-CMD-internxt-HOST makes CMD hang: it
//              writes hanging-CMD, then writes a byte to the FIFO stop-fifo
//              when there is one (a stop signal reaching the job now), and
//              waits for SIGINT, which it appends to interrupted as CMD; with
//              "int" in the file it then exits 130, as restic does after
//              removing its lock, with "hard" it goes on waiting.
//   rclone   serve restic --addr unix://SOCK ... REMOTE: listens on SOCK
//            until SIGTERM, then writes rclone-stopped. rclone-mode "die"
//            exits 1 at once, saying why on its standard error; "die-log"
//            the same, saying it in its --log-file; "silent" never listens.
//   rclone   about REMOTE: --json prints the file about-json and exits 0;
//            about-exit (a number) makes it exit with that and say so on its
//            standard error; about-hang makes it sleep for a minute. While it
//            runs the file about-running exists, and a serve that starts
//            while it does writes overlap.
//   curl     writes its standard input to curl-stdin, exits curl-exit (0).
//   ravnix-retention flags --target T --host H: prints the flags, which
//            differ by target (--keep-monthly 6 for nas, 12 for internxt);
//            retention-fail-H exits 1, retention-empty-H prints nothing,
//            retention-out-H is printed instead of the flags.
//   ravnix-restic-job  the job itself, through its main_with, so that a
//            test can send it a real signal.
package ravnix_restic_job_tests

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sys/linux"
import "core:time"
import job ".."

@(init)
fake_programs :: proc "contextless" () {
	context = runtime.default_context()
	data, err := os.read_entire_file("/proc/self/cmdline", context.allocator)
	if err != nil {
		return
	}
	args := strings.split(strings.trim_right(string(data), "\x00"), "\x00")
	if len(args) == 0 {
		return
	}
	slash := strings.last_index_byte(args[0], '/')
	base := args[0][slash + 1:]
	dir := args[0][:max(slash, 0)]
	if !os.exists(strings.concatenate({dir, "/fake-world"})) {
		return
	}
	switch base {
	case "restic":
		log_call(dir, base, args[1:])
		fake_restic(dir, args[1:])
	case "rclone":
		log_call(dir, base, args[1:])
		fake_rclone(dir, args[1:])
	case "curl":
		log_call(dir, base, args[1:])
		fake_curl(dir)
	case "ravnix-retention":
		log_call(dir, base, args[1:])
		fake_retention(dir, args[1:])
	case "ravnix-restic-job":
		os.exit(job.main_with(args[1:]))
	}
}

in_dir :: proc(dir, name: string) -> string {
	return strings.concatenate({dir, "/", name})
}

read_in :: proc(dir, name: string) -> (string, bool) {
	data, err := os.read_entire_file(in_dir(dir, name), context.allocator)
	return string(data), err == nil
}

log_call :: proc(dir, name: string, args: []string) {
	f, err := os.open(in_dir(dir, "calls"), {.Write, .Append, .Create})
	if err != nil {
		return
	}
	defer os.close(f)
	line := strings.concatenate({name, "\t" if len(args) > 0 else "", strings.join(args, "\t"), "\n"})
	_, _ = os.write_string(f, line)
}

die :: proc(msg: string) -> ! {
	_, _ = os.write_string(os.stderr, msg)
	_, _ = os.write_string(os.stderr, "\n")
	os.exit(1)
}

say :: proc(text: string) {
	_, _ = os.write_string(os.stdout, text)
}

fake_restic :: proc(dir: string, args: []string) -> ! {
	repo, pw, from_repo, from_pw, host, cmd := "", "", "", "", "", ""
	for i := 0; i < len(args); i += 1 {
		value := args[i + 1] if i + 1 < len(args) else ""
		switch args[i] {
		case "-r":
			repo = value
			i += 1
		case "--password-file":
			pw = value
			i += 1
		case "--from-repo":
			from_repo = value
			i += 1
		case "--from-password-file":
			from_pw = value
			i += 1
		case "--host":
			host = value
			i += 1
		case "-o", "--retry-lock", "--group-by", "--keep-daily", "--keep-monthly":
			i += 1
		case "cat", "snapshots", "copy", "forget", "unlock":
			if cmd == "" {
				cmd = args[i]
			}
		}
	}
	PREFIX :: "rest:http+unix://"
	label, who := "", ""
	if strings.has_prefix(repo, PREFIX) && strings.has_suffix(repo, ":/") {
		sock := repo[len(PREFIX):len(repo) - 2]
		if !os.exists(sock) {
			die("Fatal: unable to open repository: dial unix: connect: no such file or directory")
		}
		label, who = "internxt", host
	} else {
		if !os.is_dir(repo) {
			die("Fatal: repository does not exist")
		}
		label, who = "nas", repo[strings.last_index_byte(repo, '/') + 1:]
	}
	if pw == "" || !os.is_file(pw) {
		die("Fatal: an empty password is not allowed")
	}
	if cmd == "copy" && (from_pw == "" || !os.is_file(from_pw)) {
		die("Fatal: an empty password is not allowed for the source")
	}
	secrets, _ := read_in(dir, "secrets-dir")
	own := strings.concatenate({secrets, "/", "internxt" if label == "internxt" else who, ".pass"})
	if pw != own {
		die(fmt.tprintf("Fatal: wrong password: %s for the %s repository of %s", pw, label, who))
	}
	if cmd == "copy" {
		source := from_repo[strings.last_index_byte(from_repo, '/') + 1:]
		if source != host || from_pw != strings.concatenate({secrets, "/", source, ".pass"}) {
			die(fmt.tprintf("Fatal: wrong password for the source: %s for %s, copying %s", from_pw, source, host))
		}
	}
	if os.exists(in_dir(dir, fmt.tprintf("fail-%s-%s-%s", cmd, label, who))) {
		die("Fatal: the fake fails here")
	}
	if mode, hangs := read_in(dir, fmt.tprintf("hang-%s-%s-%s", cmd, label, who)); hangs {
		hang(dir, cmd, strings.trim_space(mode))
	}
	switch cmd {
	case "cat":
		poly, ok := read_in(dir, "poly-internxt" if label == "internxt" else strings.concatenate({"poly-", who}))
		if !ok {
			poly = "2b5f81c3e94a07"
		}
		say(fmt.tprintf(`{{"version":2,"id":"5eed","chunker_polynomial":"%s"}}`, strings.trim_space(poly)))
		say("\n")
	case "snapshots":
		name := strings.concatenate({"ix-" if label == "internxt" else "nas-", who, ".json"})
		text, ok := read_in(dir, name)
		say(text if ok else "[]")
		say("\n")
	case "copy":
		source := from_repo[strings.last_index_byte(from_repo, '/') + 1:]
		nas := read_snaps(dir, strings.concatenate({"nas-", source, ".json"}))
		if landed := read_snaps(dir, strings.concatenate({"nas-adds-", source, ".json"})); len(landed) > 0 {
			append(&nas, ..landed[:])
			write_snaps(dir, strings.concatenate({"nas-", source, ".json"}), nas[:])
		}
		ix := read_snaps(dir, strings.concatenate({"ix-", host, ".json"}))
		n := 0
		outer: for s in nas {
			if s.hostname != host {
				continue
			}
			key := s.original if s.original != "" else s.id
			for c in ix {
				if c.original == key {
					continue outer
				}
			}
			append(&ix, Fake_Snap{id = strings.reverse(key), original = key, hostname = s.hostname, time = s.time})
			n += 1
		}
		append(&ix, ..read_snaps(dir, strings.concatenate({"copy-adds-", host, ".json"}))[:])
		write_snaps(dir, strings.concatenate({"ix-", host, ".json"}), ix[:])
		say(fmt.tprintf("copied %d snapshots\n", n))
	case "forget":
		state, _ := read_in(dir, "state-dir")
		text, ok := os.read_entire_file(strings.concatenate({state, "/copied/", host}), context.allocator)
		_ = os.write_entire_file(in_dir(dir, fmt.tprintf("ledger-at-forget-%s-%s", label, host)), string(text) if ok == nil else "(none)")
		say("forget done\n")
	case "unlock":
		say("successfully removed 0 locks\n")
	case:
		die("fake restic: unknown command")
	}
	os.exit(0)
}

// hang is a restic that does not end by itself (hang-CMD-... above).
hang :: proc(dir, cmd, mode: string) -> ! {
	set: linux.Sig_Set
	set[0] = 1 << (uint(linux.Signal.SIGINT) - 1)
	linux.rt_sigprocmask(.SIG_BLOCK, &set, nil)
	_ = os.write_entire_file(in_dir(dir, strings.concatenate({"hanging-", cmd})), "")
	if os.exists(in_dir(dir, "stop-fifo")) {
		if f, err := os.open(in_dir(dir, "stop-fifo"), {.Write}); err == nil {
			_, _ = os.write_string(f, "x")
			os.close(f)
		}
	}
	for {
		info: linux.Sig_Info
		// A safety net: a stand-in left behind by a failed test ends itself.
		limit := linux.Time_Spec{time_sec = 60}
		sig, e := linux.rt_sigtimedwait(&set, &info, &limit)
		if e == .EINTR {
			continue
		}
		if e != .NONE {
			os.exit(3)
		}
		if sig != .SIGINT {
			continue
		}
		if f, err := os.open(in_dir(dir, "interrupted"), {.Write, .Append, .Create}); err == nil {
			_, _ = os.write_string(f, strings.concatenate({cmd, "\n"}))
			os.close(f)
		}
		if mode != "hard" {
			_, _ = os.write_string(os.stderr, "signal interrupt received, cleaning up\n")
			os.exit(130)
		}
	}
}

Fake_Snap :: struct {
	id, original, hostname, time: string,
}

read_snaps :: proc(dir, name: string) -> [dynamic]Fake_Snap {
	out := make([dynamic]Fake_Snap)
	text, ok := read_in(dir, name)
	if !ok {
		return out
	}
	value, err := json.parse_string(text)
	if err != nil {
		die("fake restic: bad snapshots file")
	}
	for v in value.(json.Array) {
		o := v.(json.Object)
		s := Fake_Snap{}
		s.id, _ = o["id"].(json.String)
		s.original, _ = o["original"].(json.String)
		s.hostname, _ = o["hostname"].(json.String)
		s.time, _ = o["time"].(json.String)
		append(&out, s)
	}
	return out
}

write_snaps :: proc(dir, name: string, snaps: []Fake_Snap) {
	b := strings.builder_make()
	strings.write_string(&b, "[")
	for s, i in snaps {
		fmt.sbprintf(&b, `%s{{"time":%q,"hostname":%q,"id":%q,"short_id":%q`, "," if i > 0 else "", s.time, s.hostname, s.id, s.id[:8])
		if s.original != "" {
			fmt.sbprintf(&b, `,"original":%q`, s.original)
		}
		strings.write_string(&b, "}")
	}
	strings.write_string(&b, "]")
	_ = os.write_entire_file(in_dir(dir, name), strings.to_string(b))
}

fake_rclone :: proc(dir: string, args: []string) -> ! {
	if len(args) > 0 && args[0] == "about" {
		fake_about(dir)
	}
	if os.exists(in_dir(dir, "about-running")) {
		_ = os.write_entire_file(in_dir(dir, "overlap"), "serve started while about ran\n")
	}
	set: linux.Sig_Set
	set[0] = 1 << (uint(linux.Signal.SIGTERM) - 1)
	linux.rt_sigprocmask(.SIG_BLOCK, &set, nil)
	mode, _ := read_in(dir, "rclone-mode")
	mode = strings.trim_space(mode)
	if mode == "die" {
		die("Failed to create file system for \"offsite:\": the fake login was refused")
	}
	addr, log := "", ""
	for a, i in args {
		if i + 1 >= len(args) {
			break
		}
		switch a {
		case "--addr":
			addr = args[i + 1]
		case "--log-file":
			log = args[i + 1]
		}
	}
	if mode == "die-log" {
		_ = os.write_entire_file(log, "CRITICAL: Failed to create file system for \"offsite:\": the fake token expired\n")
		os.exit(1)
	}
	if mode != "silent" {
		path := strings.trim_prefix(addr, "unix://")
		sock, serr := linux.socket(.UNIX, .STREAM, {.CLOEXEC}, .HOPOPT)
		if serr != .NONE {
			die("fake rclone: no socket")
		}
		sa := linux.Sock_Addr_Un{sun_family = .UNIX}
		copy(sa.sun_path[:len(sa.sun_path) - 1], path)
		if linux.bind(sock, &sa) != .NONE || linux.listen(sock, 8) != .NONE {
			die("fake rclone: cannot listen")
		}
	}
	for {
		info: linux.Sig_Info
		// A safety net: a stand-in left behind by a failed test ends itself.
		limit := linux.Time_Spec{time_sec = 60}
		sig, e := linux.rt_sigtimedwait(&set, &info, &limit)
		if e == .EINTR {
			continue
		}
		if e != .NONE {
			os.exit(3)
		}
		if sig == .SIGTERM {
			_ = os.write_entire_file(in_dir(dir, "rclone-stopped"), "stopped\n")
			os.exit(0)
		}
	}
}

fake_about :: proc(dir: string) -> ! {
	_ = os.write_entire_file(in_dir(dir, "about-running"), "")
	if os.exists(in_dir(dir, "about-hang")) {
		if f, err := os.open(in_dir(dir, "stop-fifo"), {.Write}); err == nil {
			_, _ = os.write_string(f, "x")
			os.close(f)
		}
		// SIGINT, which the job sends past its time or on a stop, ends it.
		time.sleep(60 * time.Second)
	}
	if text, ok := read_in(dir, "about-exit"); ok {
		code, _ := strconv.parse_int(strings.trim_space(text))
		_ = os.remove(in_dir(dir, "about-running"))
		_, _ = os.write_string(os.stderr, "Failed to create file system for \"offsite:\": the fake login was refused\n")
		os.exit(code)
	}
	text, _ := read_in(dir, "about-json")
	say(text)
	_ = os.remove(in_dir(dir, "about-running"))
	os.exit(0)
}

fake_curl :: proc(dir: string) -> ! {
	input, _ := os.read_entire_file(os.stdin, context.allocator)
	_ = os.write_entire_file(in_dir(dir, "curl-stdin"), string(input))
	code_text, _ := read_in(dir, "curl-exit")
	code, ok := strconv.parse_int(strings.trim_space(code_text))
	if ok && code != 0 {
		_, _ = os.write_string(os.stderr, "curl: (7) Failed to connect\n")
	}
	os.exit(code if ok else 0)
}

fake_retention :: proc(dir: string, args: []string) -> ! {
	target, host := "", ""
	for a, i in args {
		if i + 1 >= len(args) {
			break
		}
		switch a {
		case "--target":
			target = args[i + 1]
		case "--host":
			host = args[i + 1]
		}
	}
	if len(args) == 0 || args[0] != "flags" || target == "" || host == "" {
		die("ravnix-retention: bad usage")
	}
	if os.exists(in_dir(dir, strings.concatenate({"retention-fail-", host}))) {
		die("ravnix-retention: backups.toml: line 3: daily is negative")
	}
	if out, ok := read_in(dir, strings.concatenate({"retention-out-", host})); ok {
		say(out)
	} else if !os.exists(in_dir(dir, strings.concatenate({"retention-empty-", host}))) {
		say(fmt.tprintf("--host %s --group-by host --keep-daily 7 --keep-monthly %s\n", host, "6" if target == "nas" else "12"))
	}
	os.exit(0)
}
