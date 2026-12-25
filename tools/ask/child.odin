// The programs ask starts: ravnix-wiki, curl, nvidia-smi and journalctl.
// run_child is the one of tools/ravnix-wiki/child.odin, but for the Watch.
package ask

import "core:fmt"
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
	// It did not finish in time and was killed.
	timed_out:   bool,
	// It printed more than allowed and was killed.
	too_much:    bool,
	// The caller's stop ended it.
	stopped:     bool,
}

// What the caller of run_child does while the child runs. Each field may be
// left out.
Watch :: struct {
	// Gets the standard output as it comes, with data; then the result holds
	// none of it.
	on_output: proc(data: rawptr, piece: []byte),
	// Is called again and again, with a stop every STOP_EVERY at the latest.
	on_wait:   proc(data: rawptr),
	data:      rawptr,
	// Ends the child once it is true. A signal handler may set it.
	stop:      ^bool,
	// Kills the child, as timeout does, when it prints nothing for so long.
	silence:   time.Duration,
}

// How often a stop is looked for, when no signal ends the wait.
STOP_EVERY :: 100 * time.Millisecond
// How long a child that is asked to end may take.
STOP_LIMIT :: 2 * time.Second

// Starting a process changes what its siblings inherit, and Odin says the
// call is not thread safe; so two runs in one process, as in the tests,
// start their children one at a time.
spawn_mutex: sync.Mutex

CHUNK :: 4096

// run_child runs command with input on its standard input, and returns what
// it printed. It waits for the child to exit, however long its pipes stay
// open: a daemon it starts (rbw starts its agent) may keep them. It kills the
// child when timeout is over, or when it prints more than max_output bytes.
//
// One poll over the pipes and the child's pidfd drives it all, writing the
// input in pieces that fit the pipe, so a child that never reads cannot stall
// the write, and a child that is gone does not kill this process: SIGPIPE has
// a handler that does nothing. Ignoring it would pass on to the programs this
// one starts, and a handler does not.
run_child :: proc(command: []string, input: []byte, timeout: time.Duration, max_output: int, watch := Watch{}, allocator := context.allocator) -> (res: Child_Result) {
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
			process, err = os.process_start({command = command, stdin = stdin_r, stdout = stdout_w, stderr = stderr_w})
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
	passed_on := 0
	heard := time.tick_now()
	deadline := time.tick_add(heard, timeout)
	pid_fd := linux.Fd(process.handle)
	buf: [CHUNK]byte

	for {
		if watch.stop != nil && sync.atomic_load(watch.stop) {
			res.stopped = true
			break
		}
		if watch.on_wait != nil {
			watch.on_wait(watch.data)
		}
		remaining := time.tick_diff(time.tick_now(), deadline)
		if watch.silence > 0 {
			remaining = min(remaining, watch.silence - time.tick_since(heard))
		}
		if remaining <= 0 {
			res.timed_out = true
			break
		}
		fds: [4]linux.Poll_Fd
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
		if watch.stop != nil {
			remaining = min(remaining, STOP_EVERY)
		}
		_, errno := linux.poll(fds[:n], i32(min(remaining / time.Millisecond + 1, 60_000)))
		if errno == .EINTR {
			continue
		}
		if errno != .NONE {
			res.timed_out = true
			break
		}
		exited := false
		for k in 0 ..< n {
			ready := fds[k].revents
			if ready == {} {
				continue
			}
			switch {
			case fds[k].fd == pid_fd:
				exited = true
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
				if !read_some(&stdout_r, &out, buf[:]) {
					break
				}
				heard = time.tick_now()
			case stderr_r != nil && fds[k].fd == linux.Fd(os.fd(stderr_r)):
				if !read_some(&stderr_r, &errb, buf[:]) {
					break
				}
			}
		}
		if exited {
			// What it wrote before it exited is in the pipes.
			in_time := drain(&stdout_r, &out, buf[:], max_output - passed_on - len(errb), deadline)
			in_time &&= drain(&stderr_r, &errb, buf[:], max_output - passed_on - len(out), deadline)
			res.timed_out = !in_time
		}
		if watch.on_output != nil && len(out) > 0 {
			passed_on += len(out)
			watch.on_output(watch.data, out[:])
			clear(&out)
		}
		// After the drain, since what it left there counts too.
		if passed_on + len(out) + len(errb) > max_output {
			res.too_much = true
			break
		}
		if exited {
			break
		}
	}
	close_files(stdin_w, stdout_r, stderr_r)

	if res.timed_out || res.too_much {
		_ = os.process_kill(process)
	}
	if res.stopped {
		// A program such as timeout passes this on to those below it, which a
		// kill would leave at work.
		posix.kill(posix.pid_t(process.pid), .SIGTERM)
	}
	state, werr := wait_for_exit(process, STOP_LIMIT if res.stopped else time.Minute)
	if werr == .Timeout && res.stopped {
		_ = os.process_kill(process)
		state, werr = wait_for_exit(process, time.Minute)
	}
	// Nobody knows how it ended, so it did not end well.
	res.exit_code = state.exit_code if werr == nil else -1
	// Ctrl+C ends the child as well, which may be seen before the stop is.
	if watch.stop != nil && res.exit_code != 0 && sync.atomic_load(watch.stop) {
		res.stopped = true
	}
	res.stdout = out[:]
	res.stderr = errb[:]
	return
}

close_files :: proc(files: ..^os.File) {
	for f in files {
		if f != nil {
			_ = os.close(f)
		}
	}
}

// read_some reads what is there from a pipe that poll has reported. At its
// end, the pipe is closed and nil, and the result is false.
read_some :: proc(pipe: ^^os.File, into: ^[dynamic]byte, buf: []byte) -> bool {
	n, _ := os.read(pipe^, buf)
	if n > 0 {
		append(into, ..buf[:n])
		return true
	}
	close_files(pipe^)
	pipe^ = nil
	return false
}

// drain reads a pipe until nothing more is there to read at once. A daemon of
// the child may write faster than this reads, so it also stops when into holds
// more than most bytes, and at the deadline. The result is false when the
// deadline left something in the pipe, which may be the child's.
drain :: proc(pipe: ^^os.File, into: ^[dynamic]byte, buf: []byte, most: int, deadline: time.Tick) -> bool {
	for pipe^ != nil && len(into) <= most {
		fds := [1]linux.Poll_Fd{{fd = linux.Fd(os.fd(pipe^)), events = {.IN}}}
		ready, errno := linux.poll(fds[:], 0)
		if errno != .NONE || ready <= 0 {
			return true
		}
		if time.tick_diff(time.tick_now(), deadline) <= 0 {
			return false
		}
		if !read_some(pipe, into, buf) {
			return true
		}
	}
	return true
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

// child_problem says why a child did not do its work, or "" when it exited
// with 0. What it printed on standard error is text from outside.
child_problem :: proc(program: string, res: Child_Result) -> string {
	switch {
	case res.start_error != "":
		return fmt.tprintf("cannot start %s: %s", program, res.start_error)
	case res.timed_out:
		return fmt.tprintf("%s did not finish in time", program)
	case res.too_much:
		return fmt.tprintf("%s printed too much", program)
	case res.exit_code != 0:
		said := one_line(string(res.stderr))
		return said if said != "" else fmt.tprintf("%s exited with status %d", program, res.exit_code)
	}
	return ""
}
