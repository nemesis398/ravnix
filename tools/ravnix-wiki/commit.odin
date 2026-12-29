// The commit program: PROGRAM MESSAGE PATH...
package ravnix_wiki

import "core:fmt"
import "core:os"
import "core:sync"
import "core:sys/linux"
import "core:time"

COMMIT_TIMEOUT :: 10 * time.Minute

// One call takes at most 256 paths in a request of 64 KiB
// (tools/ravnix-link/protocol.odin); this stays well below both.
COMMIT_PATHS :: 200
COMMIT_BYTES :: 32 * 1024

// run_commit runs the commit program once. refused says that the program ended
// by itself and did not commit, so other paths may still go through.
run_commit :: proc(program, message: string, paths: []string, errf: ^os.File) -> (why: string, refused: bool) {
	command := make([]string, len(paths) + 2, context.allocator)
	command[0] = program
	command[1] = message
	for p, i in paths {
		command[2 + i] = p
	}
	nullf, err := os.open("/dev/null", {.Read})
	if err != nil {
		return fmt.tprintf("cannot open /dev/null: %s", os.error_string(err)), false
	}
	process: os.Process
	{
		sync.guard(&spawn_mutex)
		process, err = os.process_start({command = command, stdin = nullf, stdout = errf, stderr = errf})
	}
	os.close(nullf)
	if err != nil {
		return fmt.tprintf("cannot start %s: %s", program, os.error_string(err)), false
	}
	state, werr := wait_for_exit(process, COMMIT_TIMEOUT)
	if werr != nil {
		if ge, is_general := werr.(os.General_Error); is_general && ge == .Timeout {
			_ = os.process_kill(process)
			_, _ = os.process_wait(process)
			return fmt.tprintf("%s did not finish within 10 minutes", program), false
		}
		return fmt.tprintf("cannot wait for %s: %s", program, os.error_string(werr)), false
	}
	if !state.success {
		return fmt.tprintf("%s exited with status %d", program, state.exit_code), true
	}
	return "", false
}

// wait_for_exit is os.process_wait without the times the program used. Those
// come from /proc/PID/stat, so the work would depend on the digits of a
// process id, and the bench would not count the same twice.
wait_for_exit :: proc(process: os.Process, timeout: time.Duration) -> (state: os.Process_State, err: os.Error) {
	if process.handle == 0 || process.handle == ~uintptr(0) {
		return os.process_wait(process, timeout) // no pidfd to wait on
	}
	fds := [1]linux.Poll_Fd{{fd = linux.Fd(process.handle), events = {.IN}}}
	start := time.tick_now()
	for left := timeout; ; left = timeout - time.tick_since(start) {
		if left <= 0 {
			return state, .Timeout
		}
		n, e := linux.poll(fds[:], i32(left / time.Millisecond) + 1)
		if e == .EINTR || (e == .NONE && n == 0) {
			continue
		}
		if e != .NONE {
			return state, os.Platform_Error(e)
		}
		break
	}
	info: linux.Sig_Info
	e := linux.Errno.EINTR
	for e == .EINTR {
		e = linux.waitid(.PID, linux.Id(process.pid), &info, {.WEXITED}, nil)
	}
	linux.close(linux.Fd(process.handle))
	if e != .NONE {
		return state, os.Platform_Error(e)
	}
	state.pid = process.pid
	state.exited = true
	state.exit_code = int(info.status)
	state.success = linux.Sig_Child_Code(info.code) == .EXITED && info.status == 0
	return state, nil
}

// commit_pending commits the uncommitted files in one call, or in several
// when they are too many for one, and takes each call's files off the list.
// A file that is gone is left out: nothing here deletes notes, so its removal
// is someone else's change, and git refuses a commit that names a path it
// never knew. line_only says that the
// run itself wrote its log line alone.
commit_pending :: proc(r: ^Run, line_only: bool) -> (files: int, why: string) {
	if len(r.uncommitted) == 0 {
		return 0, ""
	}
	for i := 0; i < len(r.uncommitted); {
		if on_disk(r.vault_fd, r.uncommitted[i]) {
			i += 1
		} else {
			ordered_remove(&r.uncommitted, i)
		}
	}
	for len(r.uncommitted) > 0 {
		paths := make([dynamic]string, 0, COMMIT_PATHS, context.allocator)
		bytes := 0
		for p in r.uncommitted {
			full := whole_path(r, p)
			bytes += len(full)
			if len(paths) > 0 && (len(paths) == COMMIT_PATHS || bytes > COMMIT_BYTES) {
				break
			}
			append(&paths, full)
		}
		n := len(paths)
		message := fmt.tprintf("chore(wiki): write %d %s", n, "file" if n == 1 else "files")
		if line_only && n == 1 {
			message = "chore(wiki): log a dry run"
		}
		if failure, _ := run_commit(r.commit_program, message, paths[:], r.errf); failure != "" {
			_ = write_uncommitted(r)
			return files, failure
		}
		files += n
		remove_range(&r.uncommitted, 0, n)
		if why = write_uncommitted(r); why != "" {
			return files, why
		}
	}
	return files, write_uncommitted(r)
}
