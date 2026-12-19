// The commit program: PROGRAM MESSAGE PATH...
package ravnix_wiki

import "core:fmt"
import "core:os"
import "core:sync"
import "core:time"

COMMIT_TIMEOUT :: 10 * time.Minute

// One call takes at most 256 paths in a request of 64 KiB
// (tools/ravnix-link/protocol.odin); this stays well below both.
COMMIT_PATHS :: 200
COMMIT_BYTES :: 32 * 1024

// os.process_start is not safe to call from several threads at once, as the
// test runner does.
@(private = "file")
spawn_mutex: sync.Mutex

run_commit :: proc(program, message: string, paths: []string, errf: ^os.File) -> (ok: bool, why: string) {
	command := make([]string, len(paths) + 2, context.allocator)
	command[0] = program
	command[1] = message
	for p, i in paths {
		command[2 + i] = p
	}
	nullf, err := os.open("/dev/null", {.Read})
	if err != nil {
		return false, fmt.tprintf("cannot open /dev/null: %s", os.error_string(err))
	}
	process: os.Process
	{
		sync.guard(&spawn_mutex)
		process, err = os.process_start({command = command, stdin = nullf, stdout = errf, stderr = errf})
	}
	os.close(nullf)
	if err != nil {
		return false, fmt.tprintf("cannot start %s: %s", program, os.error_string(err))
	}
	state, werr := os.process_wait(process, COMMIT_TIMEOUT)
	if werr != nil {
		if ge, is_general := werr.(os.General_Error); is_general && ge == .Timeout {
			_ = os.process_kill(process)
			_, _ = os.process_wait(process)
			return false, fmt.tprintf("%s did not finish within 10 minutes", program)
		}
		return false, fmt.tprintf("cannot wait for %s: %s", program, os.error_string(werr))
	}
	if !state.success {
		return false, fmt.tprintf("%s exited with status %d", program, state.exit_code)
	}
	return true, ""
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
		if ok, failure := run_commit(r.commit_program, message, paths[:], r.errf); !ok {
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
