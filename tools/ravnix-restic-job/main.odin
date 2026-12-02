// The command: ravnix-restic-job run|check --config FILE. README.md has
// what a run does, the config, and the exit codes.
package ravnix_restic_job

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:time"

USAGE :: `usage: ravnix-restic-job run --config FILE
       ravnix-restic-job check --config FILE

The NAS's maintenance job for the hosts' restic repositories. For each host
of the config, run copies its snapshots into the shared Internxt repository,
records them in the host's ledger, and prunes the host's repository on the
NAS and its snapshots on Internxt by the retention file; check makes the
same checks and copies, forgets and writes nothing.

  RESTIC_JOB_PRUNE=on  prune for real; anything else is a dry run
  RCLONE_CONFIG        rclone's config, which rclone rewrites

Exit status: 0 every host is fine; 1 a host failed or is stale; 2 bad
usage, a wrong config, or a check before any host (a name twice, an
estate name, another run holding the lock).`

// The environment of a run, which main reads from the process's.
Env :: struct {
	// RESTIC_JOB_PRUNE: "on" arms the prune.
	prune: string,
	// PATH, where restic, rclone and curl are found.
	path:  string,
	// TMPDIR, where rclone's socket goes.
	tmp:   string,
}

Options :: struct {
	// How long rclone may take to listen, and how often to look.
	socket_wait:   time.Duration,
	socket_poll:   time.Duration,
	// How long rclone may take to stop before it is killed.
	stop_wait:     time.Duration,
	// The limit of a copy or a forget, and of every other call.
	long_timeout:  time.Duration,
	short_timeout: time.Duration,
	// The clock of the staleness check; the zero time is the real one.
	now:           time.Time,
	// Readable once the run is to stop: main's signal pipe, which SIGTERM
	// and SIGINT write to. -1: nothing stops a run.
	stop_fd:       linux.Fd,
	// How long a child has to end after SIGINT before it is killed, on a
	// stop and when its time is over.
	stop_grace:    time.Duration,
}

default_options :: proc() -> Options {
	return {
		socket_wait = 120 * time.Second,
		socket_poll = 100 * time.Millisecond,
		stop_wait = 30 * time.Second,
		long_timeout = 24 * time.Hour,
		short_timeout = 30 * time.Minute,
		stop_fd = -1,
		stop_grace = 30 * time.Second,
	}
}

// run is the whole command, for the arguments after the program's name. It
// prints to stdout and stderr (the process's own when nil) and returns the
// exit status.
run :: proc(args: []string, env: Env, opts: Options, stdout: ^os.File = nil, stderr: ^os.File = nil) -> int {
	out := stdout if stdout != nil else os.stdout
	errf := stderr if stderr != nil else os.stderr

	// Everything the run allocates goes into one arena, freed at its end.
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil {
		fmt.fprintln(errf, "ravnix-restic-job: there is no memory to run")
		return 2
	}
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	context.temp_allocator = context.allocator

	if len(args) == 0 {
		return usage_error(errf, "give a command: run or check")
	}
	check := false
	switch args[0] {
	case "-h", "--help":
		fmt.fprintln(out, USAGE)
		return 0
	case "run":
	case "check":
		check = true
	case:
		return usage_error(errf, "unknown command %s", args[0])
	}
	file, has_file := "", false
	rest := args[1:]
	for i := 0; i < len(rest); i += 1 {
		switch rest[i] {
		case "-h", "--help":
			fmt.fprintln(out, USAGE)
			return 0
		case "--config":
			if i + 1 >= len(rest) {
				return usage_error(errf, "--config needs a value")
			}
			if has_file {
				return usage_error(errf, "--config given twice")
			}
			i += 1
			file, has_file = rest[i], true
		case:
			if strings.has_prefix(rest[i], "-") {
				return usage_error(errf, "unknown option %s", rest[i])
			}
			return usage_error(errf, "unexpected argument %q", rest[i])
		}
	}
	if !has_file || file == "" {
		return usage_error(errf, "give --config FILE")
	}

	cfg, why := read_config(file)
	if why != "" {
		return refuse(errf, "%s", why)
	}
	if why = check_names(&cfg); why != "" {
		return refuse(errf, "%s", why)
	}
	if !os.is_dir(cfg.state_dir) {
		return refuse(errf, "state_dir %s is not a directory", cfg.state_dir)
	}
	lock_path := strings.concatenate({cfg.state_dir, "/lock"})
	lock, lerr := os.open(lock_path, {.Read, .Write, .Create}, {.Read_User, .Write_User})
	if lerr != nil {
		return refuse(errf, "cannot open the lock %s: %s", lock_path, os.error_string(lerr))
	}
	// Unlocked before the close: a child that another thread has forked and
	// not yet exec'd holds a copy of the descriptor, and the close alone
	// would leave the lock held until it execs (two runs in one process, as
	// in the tests).
	defer {
		_ = linux.flock(linux.Fd(os.fd(lock)), {.UN})
		os.close(lock)
	}
	if e := linux.flock(linux.Fd(os.fd(lock)), {.EX, .NB}); e != .NONE {
		if e == .EWOULDBLOCK {
			return refuse(errf, "another run holds %s", lock_path)
		}
		return refuse(errf, "cannot lock %s: %v", lock_path, e)
	}

	job := Job {
		cfg   = cfg,
		env   = env,
		opts  = opts,
		out   = out,
		err   = errf,
		check = check,
		armed = env.prune == "on",
	}
	if len(cfg.hosts) == 0 {
		fmt.fprintln(out, "ravnix-restic-job: the config names no host, so there is nothing to do")
		if !check {
			push_report(&job, "up", "no hosts")
		}
		return 0
	}
	ok: bool
	if job.restic, ok = find_program(env.path, "restic"); !ok {
		return refuse(errf, "restic is not on the PATH")
	}
	if job.rclone, ok = find_program(env.path, "rclone"); !ok {
		return refuse(errf, "rclone is not on the PATH")
	}
	if job.retention, ok = find_program(env.path, cfg.retention); !ok {
		return refuse(errf, "retention %s is not a program that can be run", cfg.retention)
	}
	job.internxt_pass = strings.concatenate({cfg.secrets_dir, "/internxt.pass"})
	if !os.is_file(job.internxt_pass) {
		return refuse(errf, "%s, the Internxt repository's password, is not a file", job.internxt_pass)
	}
	return run_job(&job)
}

usage_error :: proc(errf: ^os.File, format: string, args: ..any) -> int {
	fmt.fprint(errf, "ravnix-restic-job: ")
	fmt.fprintfln(errf, format, ..args)
	fmt.fprintln(errf, "run ravnix-restic-job --help for the usage")
	return 2
}

// refuse says why the job does not start, before any host.
refuse :: proc(errf: ^os.File, format: string, args: ..any) -> int {
	fmt.fprint(errf, "ravnix-restic-job: refused before any host: ")
	fmt.fprintfln(errf, format, ..args)
	return 2
}

main :: proc() {
	os.exit(main_with(os.args[1:]))
}

// main_with is the program for the arguments after its name, with the
// process's environment and its signals; it returns the exit status.
main_with :: proc(args: []string) -> int {
	tmp := os.get_env("TMPDIR", context.allocator)
	env := Env {
		prune = os.get_env("RESTIC_JOB_PRUNE", context.allocator),
		path  = os.get_env("PATH", context.allocator),
		tmp   = tmp if tmp != "" else "/tmp",
	}
	opts := default_options()
	opts.stop_fd = watch_stop_signals()
	return run(args, env, opts)
}

// The write end of the stop pipe, for the signal handler.
stop_write: linux.Fd = -1

on_stop_signal :: proc "c" (sig: linux.Signal) {
	b := [1]u8{1}
	_, _ = linux.write(stop_write, b[:])
}

// watch_stop_signals makes SIGTERM and SIGINT write to a pipe, and returns
// its read end, or -1 when there is no pipe. The run polls it: a stop asks
// the running restic to end with SIGINT, so that it removes its lock, and
// ends the run with a report (README.md, "Stopping"). Both signals are
// unblocked, and SIGINT taken even when the shell that started the job
// ignores it, as a non-interactive shell does for its background jobs.
watch_stop_signals :: proc() -> linux.Fd {
	fds: [2]linux.Fd
	if linux.pipe2(&fds, {.CLOEXEC, .NONBLOCK}) != .NONE {
		return -1
	}
	stop_write = fds[1]
	set: linux.Sig_Set
	for sig in ([]linux.Signal{.SIGTERM, .SIGINT}) {
		act: linux.Sig_Action
		act.handler = on_stop_signal
		act.flags = {.RESTART}
		_ = linux.rt_sigaction(sig, &act, nil)
		set[0] |= 1 << (uint(sig) - 1)
	}
	_ = linux.rt_sigprocmask(.SIG_UNBLOCK, &set, nil)
	return fds[0]
}
