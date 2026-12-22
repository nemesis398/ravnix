// The child process runner, as claude-roll has it (tools/claude-roll/
// child.odin): a timeout, a cap on the output, a stop, and no SIGPIPE. The job runs
// restic, ravnix-retention and curl through it, and finds them on the PATH
// with find_program, as energy does (tools/energy/child.odin).
package ravnix_restic_job

import "core:os"
import "core:strings"
import "core:sync"
import "core:sys/linux"
import "core:sys/posix"
import "core:time"

// What a child program did. start_error is "" when it started.
Child_Result :: struct {
	stdout:      []byte,
	stderr:      []byte,
	exit_code:   int,
	start_error: string,
	// It did not finish in time and was interrupted.
	timed_out:   bool,
	// It printed more than allowed and was interrupted.
	too_much:    bool,
	// A stop came while it ran, and it was interrupted.
	stopped:     bool,
	// It was interrupted and did not end within the grace, so it was killed.
	killed:      bool,
}

// Starting a process changes what its siblings inherit, and Odin says the
// call is not thread safe; so two runs in one process, as in the tests,
// start their children one at a time (rclone too, rclone.odin).
spawn_mutex: sync.Mutex

CHUNK :: 4096

// run_child runs command with input on its standard input, and returns what
// it printed, in dir when it is not "", with env as its whole environment
// when it is not nil. It waits for the child to exit, however long its pipes stay
// open: a daemon it starts (rbw starts its agent) may keep them.
//
// It interrupts the child when timeout is over, when it prints more than
// max_output bytes, or when stop (a descriptor, -1 for none) becomes
// readable: SIGINT first, which restic answers by removing its lock, and
// SIGKILL when the child has not ended grace later. Meanwhile it goes on
// reading the child's output, so a child that reports while it cleans up
// does not die of a closed pipe.
//
// One poll over the pipes, the child's pidfd and stop drives it all, writing
// the input in pieces that fit the pipe, so a child that never reads cannot
// stall the write, and a child that is gone does not kill this process:
// SIGPIPE has a handler that does nothing. Ignoring it would pass on to the
// programs this one starts, and a handler does not.
run_child :: proc(command: []string, input: []byte, timeout: time.Duration, max_output: int, allocator := context.allocator, dir := "", env: []string = nil, stop := linux.Fd(-1), grace := 10 * time.Second) -> (res: Child_Result) {
	posix.signal(.SIGPIPE, proc "c" (_: posix.Signal) {})

	stdin_r, stdin_w, stdout_r, stdout_w, stderr_r, stderr_w: ^os.File
	process: os.Process
	{
		sync.guard(&spawn_mutex)
		err: os.Error
		if stdin_r, stdin_w, err = os.pipe(); err == nil {
			if stdout_r, stdout_w, err = os.pipe(); err == nil {
				stderr_r, stderr_w, err = os.pipe()
			}
		}
		if err == nil {
			process, err = os.process_start({command = command, working_dir = dir, env = env, stdin = stdin_r, stdout = stdout_w, stderr = stderr_w})
		}
		// The child has its ends, or there is no child; the parent keeps none.
		close_files(stdin_r, stdout_w, stderr_w)
		if err != nil {
			close_files(stdin_w, stdout_r, stderr_r)
			res.start_error = strings.clone(os.error_string(err), allocator)
			return
		}
	}

	out := make([dynamic]byte, allocator)
	errb := make([dynamic]byte, allocator)
	if len(input) == 0 {
		close_files(stdin_w)
		stdin_w = nil
	}
	sent := 0
	deadline := time.tick_add(time.tick_now(), timeout)
	pid_fd := linux.Fd(process.handle)
	buf: [CHUNK]byte
	// interrupted: SIGINT is sent, and deadline is now the end of the grace.
	interrupted, exited := false, false

	for !exited {
		interrupt := false
		remaining := time.tick_diff(time.tick_now(), deadline)
		if remaining <= 0 {
			if interrupted {
				break
			}
			res.timed_out = true
			interrupt = true
		} else {
			fds: [5]linux.Poll_Fd
			n := 0
			fds[n] = {
				fd     = pid_fd,
				events = {.IN},
			}
			n += 1
			if stdin_w != nil {
				fds[n] = {
					fd     = linux.Fd(os.fd(stdin_w)),
					events = {.OUT},
				}
				n += 1
			}
			if stdout_r != nil {
				fds[n] = {
					fd     = linux.Fd(os.fd(stdout_r)),
					events = {.IN},
				}
				n += 1
			}
			if stderr_r != nil {
				fds[n] = {
					fd     = linux.Fd(os.fd(stderr_r)),
					events = {.IN},
				}
				n += 1
			}
			if stop >= 0 && !interrupted {
				fds[n] = {
					fd     = stop,
					events = {.IN},
				}
				n += 1
			}
			_, errno := linux.poll(fds[:n], i32(min(remaining / time.Millisecond + 1, 60_000)))
			if errno == .EINTR {
				continue
			}
			if errno != .NONE {
				res.timed_out = true
				break
			}
			// Past max_output, what it prints while it ends is dropped.
			keep := len(out) + len(errb) <= max_output
			for k in 0 ..< n {
				ready := fds[k].revents
				if ready == {} {
					continue
				}
				switch {
				case fds[k].fd == pid_fd:
					exited = true
				case stop >= 0 && fds[k].fd == stop:
					res.stopped = true
					interrupt = true
				case stdin_w != nil && fds[k].fd == linux.Fd(os.fd(stdin_w)):
					if .ERR in ready || .HUP in ready {
						close_files(stdin_w)
						stdin_w = nil
						break
					}
					piece := input[sent:min(sent + CHUNK, len(input))]
					wrote, werr := os.write(stdin_w, piece)
					sent += wrote
					if werr != nil || sent == len(input) {
						close_files(stdin_w)
						stdin_w = nil
					}
				case stdout_r != nil && fds[k].fd == linux.Fd(os.fd(stdout_r)):
					if !read_some(&stdout_r, &out, buf[:], keep) {
						break
					}
				case stderr_r != nil && fds[k].fd == linux.Fd(os.fd(stderr_r)):
					if !read_some(&stderr_r, &errb, buf[:], keep) {
						break
					}
				}
			}
			if !interrupted && len(out) + len(errb) > max_output {
				res.too_much = true
				interrupt = true
			}
			if exited {
				// What it wrote before it exited is in the pipes.
				drain(&stdout_r, &out, buf[:], keep)
				drain(&stderr_r, &errb, buf[:], keep)
				break
			}
		}
		if interrupt && !interrupted {
			interrupted = true
			_ = linux.kill(linux.Pid(process.pid), .SIGINT)
			deadline = time.tick_add(time.tick_now(), grace)
			close_files(stdin_w)
			stdin_w = nil
		}
	}
	close_files(stdin_w, stdout_r, stderr_r)

	if !exited {
		res.killed = true
		_ = os.process_kill(process)
	}
	state, werr := os.process_wait(process)
	// Nobody knows how it ended, so it did not end well.
	res.exit_code = state.exit_code if werr == nil else -1
	res.stdout = out[:]
	res.stderr = errb[:]
	return
}

// stop_requested says whether stop, a descriptor or -1, is readable: a stop
// signal came. Nothing reads it, so it stays readable for the rest of the
// run.
stop_requested :: proc(stop: linux.Fd) -> bool {
	if stop < 0 {
		return false
	}
	fds := [1]linux.Poll_Fd{{fd = stop, events = {.IN}}}
	n, errno := linux.poll(fds[:], 0)
	return errno == .NONE && n > 0 && .IN in fds[0].revents
}

close_files :: proc(files: ..^os.File) {
	for f in files {
		if f != nil {
			_ = os.close(f)
		}
	}
}

// read_some reads what is there from a pipe that poll has reported, and
// keeps it when keep is true. At its end, the pipe is closed and nil, and
// the result is false.
read_some :: proc(pipe: ^^os.File, into: ^[dynamic]byte, buf: []byte, keep := true) -> bool {
	n, _ := os.read(pipe^, buf)
	if n > 0 {
		if keep {
			append(into, ..buf[:n])
		}
		return true
	}
	close_files(pipe^)
	pipe^ = nil
	return false
}

// drain reads a pipe until nothing more is there to read at once.
drain :: proc(pipe: ^^os.File, into: ^[dynamic]byte, buf: []byte, keep := true) {
	for pipe^ != nil {
		fds := [1]linux.Poll_Fd{{fd = linux.Fd(os.fd(pipe^)), events = {.IN}}}
		ready, errno := linux.poll(fds[:], 0)
		if errno != .NONE || ready <= 0 {
			return
		}
		if !read_some(pipe, into, buf, keep) {
			return
		}
	}
}

// find_program is what `command -v NAME` finds on the PATH string path: the
// first regular file that can be executed. A name with a slash is taken as
// it is.
find_program :: proc(path, name: string, allocator := context.allocator) -> (full: string, ok: bool) {
	if name == "" {
		return
	}
	if strings.contains_rune(name, '/') {
		return strings.clone(name, allocator), is_executable(name)
	}
	rest := path
	for dir in strings.split_iterator(&rest, ":") {
		if dir == "" {
			continue
		}
		candidate := strings.concatenate({dir, "/", name}, allocator)
		if is_executable(candidate) {
			return candidate, true
		}
	}
	return
}

is_executable :: proc(path: string) -> bool {
	cpath := strings.clone_to_cstring(path, context.temp_allocator)
	stat: linux.Statx
	if linux.statx(linux.AT_FDCWD, cpath, {}, {.TYPE}, &stat) != .NONE {
		return false
	}
	return .IFREG in stat.mode && linux.access(cpath, linux.X_OK) == .NONE
}
