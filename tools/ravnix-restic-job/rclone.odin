// The way to Internxt: `rclone serve restic` on a unix socket in a private
// temporary directory, and restic at `rest:http+unix://SOCK:/`. restic's own
// rclone: backend speaks HTTP over rclone's standard output, which rclone's
// Internxt adapter writes into (README.md); over a socket that output is
// only a log.
package ravnix_restic_job

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:sys/linux"
import "core:time"

Server :: struct {
	process: os.Process,
	running: bool,
	dir:     string,
	sock:    string,
}

// What of rclone's log goes into a message.
LOG_TAIL :: 2000
// rclone rotates its log at this size and keeps one old log, so a long run
// that logs an error per request holds at most twice it in TMPDIR.
LOG_MAX_SIZE :: "1M"

// serve_start starts rclone serve restic for the remote, with its log
// (notices and errors, capped) and its output beside the socket, and waits
// until the socket takes a connection.
// why is "" when it does; otherwise nothing is left running, and why holds
// the end of rclone's log.
serve_start :: proc(rclone, remote, tmp: string, opts: Options) -> (s: Server, why: string) {
	dir, err := os.make_directory_temp(tmp, "ravnix-restic-job-*", context.allocator)
	if err != nil {
		return s, fmt.aprintf("cannot make a private directory under %s: %s", tmp, os.error_string(err))
	}
	s.dir = dir
	if err = os.chmod(dir, {.Read_User, .Write_User, .Execute_User}); err != nil {
		serve_stop(&s, opts)
		return s, fmt.aprintf("cannot make %s private: %s", dir, os.error_string(err))
	}
	s.sock = strings.concatenate({dir, "/rclone.sock"})
	if len(s.sock) >= len(linux.Sock_Addr_Un{}.sun_path) {
		serve_stop(&s, opts)
		return s, fmt.aprintf("the socket %s is longer than a unix socket's path may be; set TMPDIR to a shorter directory", s.sock)
	}
	// rclone writes its log itself; its standard output and error get only
	// what comes before the log is open (a usage error) and a panic.
	log_path := strings.concatenate({dir, "/rclone.log"})
	out_path := strings.concatenate({dir, "/rclone.out"})
	log, lerr := os.open(out_path, {.Write, .Create, .Trunc}, {.Read_User, .Write_User})
	if lerr != nil {
		serve_stop(&s, opts)
		return s, fmt.aprintf("cannot make rclone's output file %s: %s", out_path, os.error_string(lerr))
	}
	command := []string{rclone, "serve", "restic", "--addr", strings.concatenate({"unix://", s.sock}), "--transfers", "4", "--log-level", "NOTICE", "--log-file", log_path, "--log-file-max-size", LOG_MAX_SIZE, "--log-file-max-backups", "1", remote}
	{
		sync.guard(&spawn_mutex)
		s.process, err = os.process_start({command = command, stdout = log, stderr = log})
	}
	os.close(log)
	if err != nil {
		serve_stop(&s, opts)
		return s, fmt.aprintf("cannot start %s: %s", rclone, os.error_string(err))
	}
	s.running = true

	deadline := time.tick_add(time.tick_now(), opts.socket_wait)
	for {
		state, werr := os.process_wait(s.process, 0)
		if werr == nil && state.exited {
			s.running = false
			tail := log_tail(log_path, out_path)
			serve_stop(&s, opts)
			return s, fmt.aprintf("rclone serve restic exited with %d before it listened:\n%s", state.exit_code, tail)
		}
		if can_connect(s.sock) {
			return s, ""
		}
		if stop_requested(opts.stop_fd) {
			serve_stop(&s, opts)
			return s, "a stop signal came before rclone listened"
		}
		if time.tick_diff(time.tick_now(), deadline) <= 0 {
			tail := log_tail(log_path, out_path)
			serve_stop(&s, opts)
			return s, fmt.aprintf("rclone serve restic did not listen within %v:\n%s", opts.socket_wait, tail)
		}
		time.sleep(opts.socket_poll)
	}
}

// serve_stop ends rclone, asking first and killing it after stop_wait, and
// removes the private directory with the socket and the log.
serve_stop :: proc(s: ^Server, opts: Options) {
	if s.running {
		_ = os.process_terminate(s.process)
		state, err := os.process_wait(s.process, opts.stop_wait)
		if err != nil || !state.exited {
			_ = os.process_kill(s.process)
			_, _ = os.process_wait(s.process)
		}
		s.running = false
	}
	if s.dir != "" {
		_ = os.remove_all(s.dir)
		s.dir = ""
	}
}

can_connect :: proc(path: string) -> bool {
	sock, err := linux.socket(.UNIX, .STREAM, {.CLOEXEC}, .HOPOPT)
	if err != .NONE {
		return false
	}
	defer linux.close(sock)
	addr := linux.Sock_Addr_Un{sun_family = .UNIX}
	copy(addr.sun_path[:len(addr.sun_path) - 1], path)
	return linux.connect(sock, &addr) == .NONE
}

// log_tail is the end of rclone's log and then of its output, which a
// panic is the last of.
log_tail :: proc(log_path, out_path: string) -> string {
	parts := make([dynamic]string)
	for path in ([]string{log_path, out_path}) {
		data, err := os.read_entire_file(path, context.allocator)
		if part := strings.trim_space(string(data)); err == nil && part != "" {
			append(&parts, part)
		}
	}
	text := strings.join(parts[:], "\n")
	if len(text) > LOG_TAIL {
		text = text[len(text) - LOG_TAIL:]
	}
	if text == "" {
		return "(rclone printed nothing)"
	}
	return text
}
