// ravnix-rescue snapshots and restore: the backups there are, and one path, or
// everything, out of one of them. What is typed reaches restic through pipes,
// so no password is ever in a file, an argument or the environment.
package ravnix_rescue

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:sys/posix"

Repository :: struct {
	// What --repository-file holds: a directory, or the rest-server's address
	// with the login in it.
	address:  string,
	password: string,
	// On the second disk, mounted read-only, where restic can set no lock.
	local:    bool,
	// The mount namespace to go back to, while the process is in the one that
	// has the second disk's repository mounted.
	outside:  Maybe(linux.Fd),
}

// One backup, as restic names it.
Snapshot :: struct {
	id:   string,
	// When it was made, RFC 3339 with the zone of the machine that made it.
	time: string,
}

// The name restic has for the newest backup.
LATEST :: "latest"

UNREADABLE :: "restic cannot read the repository; a wrong password is the usual reason"

snapshots :: proc(c: Config, env: Env, o: Options) -> int {
	repo, code := open_repository(c, env, o.from)
	if code != 0 {
		return code
	}
	if !list_snapshots(c, env, repo) {
		return refuse(env, 1, UNREADABLE)
	}
	return 0
}

restore :: proc(c: Config, env: Env, o: Options) -> int {
	if info, err := os.stat(o.to, context.allocator); err != nil || info.type != .Directory {
		return refuse(env, 1, "--to %s is no directory", o.to)
	}
	repo, code := open_repository(c, env, o.from)
	if code != 0 {
		return code
	}
	snapshot, why := find_snapshot(c, env, repo, o.snapshot, o.path)
	if why != "" {
		return refuse(env, 1, "%s", why)
	}
	return restore_snapshot(c, env, repo, snapshot, o.path, o.to, o.overwrite)
}

// restore_snapshot returns 0, or the exit status after it has said what went
// wrong. A restore that ends early leaves files that have their full length
// and only a part of their content, so the next one has to look into them:
// restic does that with --overwrite always, and replaces what differs.
restore_snapshot :: proc(c: Config, env: Env, repo: Repository, snapshot: Snapshot, path, to: string, overwrite: bool) -> int {
	fmt.fprintfln(env.out, "Restoring %s from the backup of %s.", path, describe(snapshot))
	arguments := make([dynamic]string)
	append(&arguments, "restore", snapshot.id, "--target", to, "--overwrite", "always" if overwrite else "never")
	if path != "/" {
		append(&arguments, "--include", literal(path))
	}
	if repo.local {
		append(&arguments, "--no-lock")
	}
	catch_interrupt()
	process, started := start_restic(c, env, repo, arguments[:], env.out)
	if !started {
		return 1
	}
	if state, err := os.process_wait(process); err != nil || !state.exited || state.exit_code != 0 {
		say(
			env,
			"the restore ended early, and files below %s may be half-written. Only a restore with --overwrite replaces those",
			to,
		)
		return 4
	}
	fmt.fprintfln(env.out, "%s is restored below %s.", path, to)
	if !overwrite {
		fmt.fprintln(env.out, "Files that were there already are as they were; --overwrite replaces them.")
	}
	return 0
}

// catch_interrupt keeps this program alive when Ctrl-C ends restic, so that it
// can say what is left. restic itself gets the default back when it starts.
catch_interrupt :: proc() {
	action: posix.sigaction_t
	action.sa_handler = proc "c" (_: posix.Signal) {}
	posix.sigaction(.SIGINT, &action, nil)
}

// open_repository asks for everything that a repository needs. The one on the
// second disk is mounted afterwards, also when a later step failed: whoever
// goes on to something else has to leave_backup first.
open_repository :: proc(c: Config, env: Env, from: string) -> (repo: Repository, code: int) {
	if from == "local" {
		code = mount_backup(c, env, &repo)
	} else {
		repo, code = nas_repository(c, env)
	}
	if code != 0 {
		return
	}
	ok: bool
	if repo.password, ok = ask_secret(env, "Password of the repository: "); !ok {
		code = refuse(env, 1, "there is no password")
	}
	return
}

// mount_backup mounts the backup partition read-only where only this process
// and its children see it. It is gone when they end, or with leave_backup.
mount_backup :: proc(c: Config, env: Env, repo: ^Repository) -> int {
	outside, ok := env.isolate()
	if !ok {
		return refuse(env, 1, "cannot make a mount namespace")
	}
	repo.address, repo.local, repo.outside = env.scratch, true, outside
	if err := os.make_directory_all(env.scratch, os.perm(0o700)); err != nil && err != .Exist {
		return refuse(env, 1, "cannot make %s: %s", env.scratch, os.error_string(err))
	}
	// Without its log, which btrfs would write back even when mounted
	// read-only.
	if execute(env, {c.mount, "-t", "btrfs", "-o", "ro,rescue=nologreplay", c.backup, env.scratch}) != 0 {
		return refuse(env, 1, "cannot mount the backup partition %s", c.backup)
	}
	if !os.is_file(strings.concatenate({env.scratch, "/config"})) {
		return refuse(env, 1, "there is no restic repository on %s", c.backup)
	}
	return 0
}

// leave_backup goes back to the mounts that everyone sees, which unmounts the
// backup partition.
leave_backup :: proc(env: Env, repo: ^Repository) -> bool {
	outside, inside := repo.outside.?
	if !inside {
		return true
	}
	repo.outside = nil
	if !env.rejoin(outside) {
		say(env, "cannot leave the mount namespace of the backup")
		return false
	}
	return true
}

// nas_repository asks for what the configuration does not say.
nas_repository :: proc(c: Config, env: Env) -> (repo: Repository, code: int) {
	address := c.repository
	if address == "" {
		address, _ = ask(env, "Address of the repository (rest:https://HOST:PORT/NAME/): ")
	} else {
		fmt.fprintfln(env.out, "The repository is %s", address)
	}
	scheme, rest: string
	for s in ([]string{"rest:https://", "rest:http://"}) {
		if strings.has_prefix(address, s) {
			scheme, rest = s, address[len(s):]
		}
	}
	slash := strings.index_byte(rest, '/')
	host := rest[:slash] if slash >= 0 else rest
	if host == "" || strings.contains_rune(host, '@') {
		return repo, refuse(env, 1, "%q is no address of a rest-server without a login in it", address)
	}
	login, answered := ask(env, fmt.aprintf("Login [%s]: ", c.login))
	if !answered {
		return repo, refuse(env, 1, "there is no login")
	}
	if login == "" {
		login = c.login
	}
	password, ok := ask_secret(env, fmt.aprintf("Password of %s on the server: ", login))
	if !ok {
		return repo, refuse(env, 1, "there is no password")
	}
	repo.address = strings.concatenate({scheme, percent_encode(login), ":", percent_encode(password), "@", rest})
	return repo, 0
}

// percent_encode writes everything but letters, digits and - . _ ~ as %XX.
percent_encode :: proc(s: string) -> string {
	b := strings.builder_make()
	for ch in transmute([]u8)s {
		switch ch {
		case 'a' ..= 'z', 'A' ..= 'Z', '0' ..= '9', '-', '.', '_', '~':
			strings.write_byte(&b, ch)
		case:
			fmt.sbprintf(&b, "%%%02X", ch)
		}
	}
	return strings.to_string(b)
}

// literal writes a path as the restic pattern that matches only it.
literal :: proc(path: string) -> string {
	b := strings.builder_make()
	for ch in transmute([]u8)path {
		switch ch {
		case '\\', '*', '?', '[':
			strings.write_byte(&b, '\\')
		}
		strings.write_byte(&b, ch)
	}
	return strings.to_string(b)
}

// list_snapshots prints restic's own table, the newest backup last.
list_snapshots :: proc(c: Config, env: Env, repo: Repository) -> bool {
	process, started := start_restic(c, env, repo, {"snapshots", "--no-lock"}, env.out)
	if !started {
		return false
	}
	state, err := os.process_wait(process)
	return err == nil && state.exited && state.exit_code == 0
}

// find_snapshot looks the backup up, by its ID or as the latest, and the path
// in it; why says what is missing, "" when nothing is. restic itself restores
// nothing for a path it does not have, and calls that a success. It lists the
// snapshot in the first line and what it finds in the next ones; the second
// line is enough, since a home has a million.
find_snapshot :: proc(c: Config, env: Env, repo: Repository, id, path: string) -> (snapshot: Snapshot, why: string) {
	unreadable := UNREADABLE
	if id != LATEST {
		unreadable = fmt.aprintf("restic cannot read the backup %s; a wrong password or an ID that is not there is the usual reason", id)
	}
	r, w, err := os.pipe()
	if err != nil {
		return {}, "cannot make a pipe"
	}
	defer os.close(r)
	process, started := start_restic(c, env, repo, {"ls", "--json", "--no-lock", id, path}, w)
	os.close(w)
	if !started {
		return {}, unreadable
	}
	text := make([dynamic]u8)
	lines := 0
	buf: [4096]u8
	for lines < 2 {
		n, e := os.read(r, buf[:])
		if n <= 0 || e != nil {
			break
		}
		append(&text, ..buf[:n])
		lines += strings.count(string(buf[:n]), "\n")
	}
	if lines >= 2 {
		// It is still writing, perhaps for minutes.
		_ = os.process_kill(process)
	}
	state, _ := os.process_wait(process)
	if lines < 2 && !(state.exited && state.exit_code == 0) {
		return {}, unreadable
	}
	first, _, _ := strings.partition(string(text[:]), "\n")
	if json.unmarshal(transmute([]u8)first, &snapshot) != nil || snapshot.id == LATEST || !is_snapshot(snapshot.id) {
		return {}, unreadable
	}
	if lines < 2 {
		return {}, fmt.aprintf("%s is not in the backup of %s", path, describe(snapshot))
	}
	return snapshot, ""
}

// is_snapshot says whether restic can take it for a backup: latest, or the
// beginning of an ID. Anything else would be an option to it, or a directory
// in a backup.
is_snapshot :: proc(id: string) -> bool {
	if id == LATEST {
		return true
	}
	for ch in transmute([]u8)id {
		switch ch {
		case '0' ..= '9', 'a' ..= 'f':
		case:
			return false
		}
	}
	return len(id) > 0 && len(id) <= 64
}

// describe is the date of a backup and the ID that restic's table has for it:
// 2026-12-13 03:00:12 +01:00 (4e3c0000).
describe :: proc(snapshot: Snapshot) -> string {
	date, _, clock := strings.partition(snapshot.time, "T")
	second := min(len(clock), len("03:00:12"))
	zone := strings.trim_left(clock[second:], ".0123456789")
	return fmt.aprintf("%s %s %s (%s)", date, clock[:second], "UTC" if zone == "Z" else zone, snapshot.id[:min(8, len(snapshot.id))])
}

start_restic :: proc(c: Config, env: Env, repo: Repository, arguments: []string, stdout: ^os.File) -> (process: os.Process, ok: bool) {
	address, address_ok := secret_pipe(repo.address)
	password, password_ok := secret_pipe(repo.password)
	defer if address_ok {linux.close(address)}
	defer if password_ok {linux.close(password)}
	if !address_ok || !password_ok {
		say(env, "cannot make a pipe")
		return
	}
	command := make([dynamic]string)
	append(&command, c.restic, "--no-cache")
	append(&command, "--repository-file", fmt.aprintf("/proc/self/fd/%d", address))
	append(&command, "--password-file", fmt.aprintf("/proc/self/fd/%d", password))
	append(&command, ..arguments)
	// restic reads RESTIC_* too, and none of them is meant here.
	environment := [?]string{"LC_ALL=C.UTF-8", "HOME=/root"}
	err: os.Error
	process, err = os.process_start({command = command[:], env = environment[:], stdout = stdout, stderr = env.errf})
	if err != nil {
		say(env, "cannot start %s: %s", c.restic, os.error_string(err))
		return
	}
	return process, true
}

// secret_pipe is a pipe that holds the text, whose reading end a child gets.
// No answer is longer than what a pipe takes without a reader.
secret_pipe :: proc(text: string) -> (fd: linux.Fd, ok: bool) {
	fds: [2]linux.Fd
	if linux.pipe2(&fds, {.CLOEXEC}) != .NONE {
		return
	}
	n, e := linux.write(fds[1], transmute([]u8)text)
	linux.close(fds[1])
	if e != .NONE || n != len(text) || linux.fcntl_setfd(fds[0], linux.F_SETFD, linux.Fd(0)) != .NONE {
		linux.close(fds[0])
		return
	}
	return fds[0], true
}
