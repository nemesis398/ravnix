// ravnix-update: one command that brings huginn and muninn up to date
// (README.md). The work sits in procedures the tests call; main is thin.
package ravnix_update

import "core:fmt"
import "core:os"
import "core:mem/virtual"
import "core:strings"
import "core:sys/posix"
import "core:time"

EXIT_OK :: 0
EXIT_STOP :: 1
EXIT_USAGE :: 64
EXIT_LOCKED :: 75

MAX_OUTPUT :: 64 << 20
DEFAULT_TIMEOUT :: 3 * time.Hour

Run_Result :: Child_Result

// One command: its words, where it runs, what it adds to the environment
// (NAME=VALUE), what it reads on standard input, and what is called about
// once a second while it runs (nil: nothing).
Cmd :: struct {
	argv:      []string,
	dir:       string,
	env:       []string,
	input:     []byte,
	timeout:   time.Duration,
	tick:      proc(data: rawptr),
	tick_data: rawptr,
	// The command may ask a question on /dev/tty (an SSH PIN or passphrase,
	// an unknown host): step_run gives it a row of its own and no tick.
	may_ask:   bool,
}

// The seams of the tests. A nil field is the real thing.
Hooks :: struct {
	data:        rawptr,
	run:         proc(data: rawptr, cmd: Cmd) -> Run_Result,
	now:         proc(data: rawptr) -> time.Time,
	sleep:       proc(data: rawptr, d: time.Duration),
	read_line:   proc(data: rawptr) -> (string, bool),
	write:       proc(data: rawptr, s: string),
	is_terminal: proc(data: rawptr) -> bool,
	// The width of the terminal on standard output, 0 for none (hcolumns).
	columns:     proc(data: rawptr) -> int,
}

hrun :: proc(h: Hooks, cmd: Cmd) -> Run_Result {
	if h.run != nil {
		return h.run(h.data, cmd)
	}
	env: []string
	if len(cmd.env) > 0 {
		base, _ := os.environ(context.temp_allocator)
		merged := make([dynamic]string, context.temp_allocator)
		outer: for kv in base {
			name := kv[:max(strings.index_byte(kv, '='), 0)]
			for add in cmd.env {
				if strings.has_prefix(add, name) && len(add) > len(name) && add[len(name)] == '=' {
					continue outer
				}
			}
			append(&merged, kv)
		}
		append(&merged, ..cmd.env)
		env = merged[:]
	}
	timeout := cmd.timeout if cmd.timeout > 0 else DEFAULT_TIMEOUT
	res := run_child(cmd.argv, cmd.input, timeout, MAX_OUTPUT, context.allocator, cmd.dir, env, cmd.tick, cmd.tick_data)
	if res.start_error != "" {
		res.start_error = fmt.aprintf("%s: %s", cmd.argv[0], res.start_error)
	}
	return res
}

hnow :: proc(h: Hooks) -> time.Time {
	return h.now(h.data) if h.now != nil else time.now()
}

hsleep :: proc(h: Hooks, d: time.Duration) {
	if h.sleep != nil {
		h.sleep(h.data, d)
	} else {
		time.sleep(d)
	}
}

hwrite :: proc(h: Hooks, s: string) {
	if h.write != nil {
		h.write(h.data, s)
	} else {
		fmt.print(s)
	}
}

// hread_line reads one line of standard input without its newline; false
// at its end.
hread_line :: proc(h: Hooks) -> (string, bool) {
	if h.read_line != nil {
		return h.read_line(h.data)
	}
	line := make([dynamic]byte)
	one: [1]byte
	for {
		n, _ := os.read(os.stdin, one[:])
		if n == 0 {
			if len(line) == 0 {
				delete(line)
				return "", false
			}
			break
		}
		if one[0] == '\n' {
			break
		}
		append(&line, one[0])
	}
	return string(line[:]), true
}

his_terminal :: proc(h: Hooks) -> bool {
	if h.is_terminal != nil {
		return h.is_terminal(h.data)
	}
	return bool(posix.isatty(posix.FD(0)))
}

Args :: struct {
	fresh:        bool,
	config:       string,
	check_config: string, // set: parse this file and exit
}

USAGE :: "usage: ravnix-update [--fresh] [--config FILE] | --check-config FILE"

// parse_args reads the command line; the error is "" when it is fine.
parse_args :: proc(args: []string) -> (a: Args, err: string) {
	a.config = DEFAULT_CONFIG
	i := 0
	for i < len(args) {
		arg := args[i]
		i += 1
		switch {
		case arg == "--fresh":
			a.fresh = true
		case arg == "--config":
			if i >= len(args) {
				return {}, "--config needs a file"
			}
			a.config = args[i]
			i += 1
		case arg == "--check-config":
			if i >= len(args) {
				return {}, "--check-config needs a file"
			}
			a.check_config = args[i]
			i += 1
		case strings.has_prefix(arg, "--config="):
			a.config = arg[len("--config="):]
		case:
			return {}, fmt.tprintf("unknown argument %s", arg)
		}
	}
	return a, ""
}

// main_with is the whole program; the status is the exit status.
main_with :: proc(args: []string, hooks: Hooks) -> int {
	a, err := parse_args(args)
	if err != "" {
		hwrite(hooks, fmt.tprintf("ravnix-update: %s\n%s\n", err, USAGE))
		return EXIT_USAGE
	}
	// A check of the file the module writes: no terminal, no run.
	if a.check_config != "" {
		return check_config(a.check_config, hooks)
	}
	// The updater asks questions and waits for a key; a script, cron or a
	// tool call must not start it.
	if !his_terminal(hooks) {
		hwrite(hooks, "ravnix-update: standard input is not a terminal; run it yourself, it asks questions\n")
		return EXIT_USAGE
	}
	data, rerr := os.read_entire_file(a.config, context.allocator)
	if rerr != nil {
		hwrite(hooks, fmt.tprintf("ravnix-update: cannot read %s: %s\n", a.config, os.error_string(rerr)))
		return EXIT_STOP
	}
	defer delete(data)
	cfg, cerr := parse_config(data)
	if cerr != "" {
		hwrite(hooks, fmt.tprintf("ravnix-update: %s: %s\n", a.config, cerr))
		return EXIT_STOP
	}
	return run(cfg, hooks, a.fresh)
}

// check_config parses the config at path and says what is wrong with it:
// 0 when it is fine, 64 with the error when it is not or cannot be read.
check_config :: proc(path: string, hooks: Hooks) -> int {
	data, rerr := os.read_entire_file(path, context.allocator)
	if rerr != nil {
		hwrite(hooks, fmt.tprintf("ravnix-update: cannot read %s: %s\n", path, os.error_string(rerr)))
		return EXIT_USAGE
	}
	defer delete(data)
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil {
		hwrite(hooks, "ravnix-update: out of memory\n")
		return EXIT_USAGE
	}
	defer virtual.arena_destroy(&arena)
	_, cerr := parse_config(data, virtual.arena_allocator(&arena))
	if cerr != "" {
		hwrite(hooks, fmt.tprintf("ravnix-update: %s: %s\n", path, cerr))
		return EXIT_USAGE
	}
	return EXIT_OK
}

// lock_diff_main is the lock-diff subcommand, the bench's work: one line
// per input that moved between two flake.lock files.
lock_diff_main :: proc(old_path, new_path: string) -> int {
	old, oerr := os.read_entire_file(old_path, context.allocator)
	if oerr != nil {
		fmt.eprintfln("ravnix-update: cannot read %s", old_path)
		return EXIT_STOP
	}
	defer delete(old)
	new, nerr := os.read_entire_file(new_path, context.allocator)
	if nerr != nil {
		fmt.eprintfln("ravnix-update: cannot read %s", new_path)
		return EXIT_STOP
	}
	defer delete(new)
	changes, err := lock_diff(old, new, context.temp_allocator)
	if err != "" {
		fmt.eprintfln("ravnix-update: %s", err)
		return EXIT_STOP
	}
	for c in changes {
		fmt.println(format_change(c))
	}
	return EXIT_OK
}

main :: proc() {
	if len(os.args) == 4 && os.args[1] == "lock-diff" {
		os.exit(lock_diff_main(os.args[2], os.args[3]))
	}
	os.exit(main_with(os.args[1:], {}))
}
