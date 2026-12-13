// ravnix-rescue restore: one path, or everything, out of the newest snapshot.
// What is typed reaches restic through pipes, so no password is ever in a
// file, an argument or the environment.
package ravnix_rescue

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"

Repository :: struct {
	// What --repository-file holds: a directory, or the rest-server's address
	// with the login in it.
	address:  string,
	password: string,
	// On the second disk, mounted read-only, where restic can set no lock.
	local:    bool,
}

restore :: proc(c: Config, env: Env, o: Options) -> int {
	if info, err := os.stat(o.to, context.allocator); err != nil || info.type != .Directory {
		return refuse(env, 1, "--to %s is no directory", o.to)
	}
	repo: Repository
	code: int
	if o.from == "local" {
		repo, code = local_repository(c, env)
	} else {
		repo, code = nas_repository(c, env)
	}
	if code != 0 {
		return code
	}
	ok: bool
	if repo.password, ok = ask_secret(env, "Password of the repository: "); !ok {
		return refuse(env, 1, "there is no password")
	}

	found, readable := in_backup(c, env, repo, o.path)
	if !readable {
		return refuse(env, 1, "restic cannot read the repository; a wrong password is the usual reason")
	}
	if !found {
		return refuse(env, 1, "%s is not in the newest backup", o.path)
	}

	arguments := make([dynamic]string)
	append(&arguments, "restore", "latest", "--target", o.to, "--overwrite", "always" if o.overwrite else "never")
	if o.path != "/" {
		append(&arguments, "--include", literal(o.path))
	}
	if repo.local {
		append(&arguments, "--no-lock")
	}
	process, started := start_restic(c, env, repo, arguments[:], env.out)
	if !started {
		return 1
	}
	if state, err := os.process_wait(process); err != nil || !state.exited || state.exit_code != 0 {
		say(env, "the restore failed, and %s may hold a part of it", o.to)
		return 4
	}
	fmt.fprintfln(env.out, "%s is restored below %s.", o.path, o.to)
	if !o.overwrite {
		fmt.fprintln(env.out, "Files that were there already are as they were; --overwrite replaces them.")
	}
	return 0
}

// local_repository mounts the backup partition read-only where only this
// process and its children see it. Nothing has to unmount it.
local_repository :: proc(c: Config, env: Env) -> (repo: Repository, code: int) {
	if !env.isolate() {
		return repo, refuse(env, 1, "cannot make a mount namespace")
	}
	if err := os.make_directory_all(env.scratch, os.perm(0o700)); err != nil && err != .Exist {
		return repo, refuse(env, 1, "cannot make %s: %s", env.scratch, os.error_string(err))
	}
	// Without its log, which btrfs would write back even when mounted
	// read-only.
	if execute(env, {c.mount, "-t", "btrfs", "-o", "ro,rescue=nologreplay", c.backup, env.scratch}) != 0 {
		return repo, refuse(env, 1, "cannot mount the backup partition %s", c.backup)
	}
	if !os.is_file(strings.concatenate({env.scratch, "/config"})) {
		return repo, refuse(env, 1, "there is no restic repository on %s", c.backup)
	}
	return {address = env.scratch, local = true}, 0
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

// in_backup says whether the newest snapshot has the path. restic itself
// restores nothing for a path it does not have, and calls that a success. It
// lists the snapshot in the first line and what it finds in the next ones; the
// second line is enough, since a home has a million.
in_backup :: proc(c: Config, env: Env, repo: Repository, path: string) -> (found, readable: bool) {
	r, w, err := os.pipe()
	if err != nil {
		return
	}
	defer os.close(r)
	process, started := start_restic(c, env, repo, {"ls", "--json", "--no-lock", "latest", path}, w)
	os.close(w)
	if !started {
		return
	}
	lines := 0
	buf: [4096]u8
	for lines < 2 {
		n, e := os.read(r, buf[:])
		if n <= 0 || e != nil {
			break
		}
		lines += strings.count(string(buf[:n]), "\n")
	}
	if lines >= 2 {
		// It is still writing, perhaps for minutes.
		_ = os.process_kill(process)
	}
	state, _ := os.process_wait(process)
	return lines >= 2, lines >= 2 || (state.exited && state.exit_code == 0)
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
