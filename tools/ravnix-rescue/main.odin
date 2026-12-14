// The command of the rescue system: ravnix-rescue open, snapshots, restore and
// reinstall. README.md says what each does and what the exit codes are;
// open.odin, restore.odin and reinstall.odin do the work.
package ravnix_rescue

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:sys/linux"

// What every command that writes huginn's disk takes first
// (hosts/laptop/disko.nix, tools/ravnix-second-disk). Fixed, and no option
// moves it: another path would protect nothing.
LOCK :: "/run/lock/ravnix-huginn-disk.lock"

USAGE :: `usage: ravnix-rescue open [--rw]
       ravnix-rescue snapshots --from local|nas
       ravnix-rescue restore --from local|nas [--snapshot ID] [--path PATH] --to DIR
                             [--overwrite]
       ravnix-rescue reinstall

open opens huginn's disk, for which it asks the passphrase, and mounts the
whole system at /mnt/huginn, read-only. It says how to close it again, and
names a file system that it could not mount and left out.

  --rw             writable

snapshots lists the backups there are, with their IDs, the newest last.

restore brings PATH back from a backup, the whole backup without --path. Both
ask for the repository's password, and for the NAS also for a login and,
where the configuration has none, the repository's address.

  --from local     the backups on the second disk
  --from nas       the backups on the NAS
  --snapshot ID    the backup with this ID; without it the newest
  --path PATH      a file or a directory, with the path it had on huginn
  --to DIR         the directory that gets it, below its whole old path:
                   /home/alice/notes goes to DIR/home/alice/notes
  --overwrite      replace files that exist; without it they stay as they are,
                   also those that a restore that ended early left half-written

reinstall erases huginn's disk, installs huginn from the flake in this
system, and restores the home. It opens the backup first and shows its date.
Then it shows the disk and asks for the last four characters of its serial,
and it asks again before every further stage.

The disk cannot be given as an argument: the rescue system's configuration
names it by model and serial, and --config FILE, which holds that, is built
into the command (hosts/rescue/default.nix). Everything needs root.

Exit status: 0 done; 1 refused or not found, and nothing was written; 2 the
same, because the disk is in use; 3 bad usage; 4 it failed half-way.`

// Everything of the machine that the command reads besides its arguments and
// its configuration, so a test can stand in for it.
Env :: struct {
	uid:                int,
	lock:               string,
	// The directory of the device mapper's names.
	mapper:             string,
	// Where the backup is mounted while a restore reads it.
	scratch:            string,
	// Gives the process a mount namespace of its own, and says how to get back
	// into the one it had.
	isolate:            proc() -> (outside: linux.Fd, ok: bool),
	rejoin:             proc(outside: linux.Fd) -> bool,
	stdin:              ^os.File,
	out:                ^os.File,
	errf:               ^os.File,
	// Whether reinstall has erased the disk: "Nothing was written" is not true
	// any more.
	erased:             bool,
}

Command :: enum {
	None,
	Open,
	Snapshots,
	Restore,
	Reinstall,
}

Options :: struct {
	command:              Command,
	config:               string,
	from, path, to:       string,
	// The ID of a backup, or latest.
	snapshot:             string,
	rw, overwrite, help:  bool,
}

run :: proc(args: []string, env: Env) -> int {
	// Everything the run allocates goes into one arena, freed at its end.
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil {
		fmt.fprintln(env.errf, "ravnix-rescue: there is no memory to run")
		return 1
	}
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	o, why := parse_args(args)
	if why != "" {
		fmt.fprintfln(env.errf, "ravnix-rescue: %s", why)
		fmt.fprintln(env.errf, "run ravnix-rescue --help for the usage")
		return 3
	}
	if o.help {
		fmt.fprintln(env.out, USAGE)
		return 0
	}
	c, bad := read_config(o.config)
	if bad != "" {
		fmt.fprintfln(env.errf, "ravnix-rescue: %s: %s", o.config, bad)
		return 3
	}
	if env.uid != 0 {
		return refuse(env, 1, "this needs root")
	}
	switch o.command {
	case .None:
	case .Open:
		return open_huginn(c, env, o.rw)
	case .Snapshots:
		return snapshots(c, env, o)
	case .Restore:
		return restore(c, env, o)
	case .Reinstall:
		return reinstall(c, env)
	}
	return 3
}

// parse_args reads the whole command line; why says what is wrong with it, ""
// when nothing is.
parse_args :: proc(args: []string) -> (o: Options, why: string) {
	for i := 0; i < len(args); i += 1 {
		arg := args[i]
		value: ^string
		flag: ^bool
		command: Command
		switch arg {
		case "-h", "--help":
			o.help = true
			continue
		case "open":
			command = .Open
		case "snapshots":
			command = .Snapshots
		case "restore":
			command = .Restore
		case "reinstall":
			command = .Reinstall
		case "--rw":
			flag = &o.rw
		case "--overwrite":
			flag = &o.overwrite
		case "--config":
			value = &o.config
		case "--from":
			value = &o.from
		case "--snapshot":
			value = &o.snapshot
		case "--path":
			value = &o.path
		case "--to":
			value = &o.to
		case:
			if strings.has_prefix(arg, "-") {
				return o, fmt.aprintf("unknown option %q", arg)
			}
			return o, fmt.aprintf("unexpected argument %q", arg)
		}
		switch {
		case command != .None:
			if o.command != .None {
				return o, "more than one command"
			}
			o.command = command
		case flag != nil:
			if flag^ {
				return o, fmt.aprintf("%s given twice", arg)
			}
			flag^ = true
		case:
			if i + 1 >= len(args) || args[i + 1] == "" {
				return o, fmt.aprintf("%s needs a value", arg)
			}
			if value^ != "" {
				return o, fmt.aprintf("%s given twice%s", arg, ": it is built into the command" if arg == "--config" else "")
			}
			i += 1
			value^ = args[i]
		}
	}
	if o.help {
		return
	}
	if o.command == .None {
		return o, "say what to do: open, snapshots, restore or reinstall"
	}
	if o.config == "" {
		return o, "--config is missing: run the command that the rescue system installs"
	}
	if o.rw && o.command != .Open {
		return o, "--rw is for open"
	}
	if o.command != .Restore && (o.snapshot != "" || o.path != "" || o.to != "" || o.overwrite) {
		return o, "--snapshot, --path, --to and --overwrite are for restore"
	}
	if o.command != .Restore && o.command != .Snapshots {
		if o.from != "" {
			return o, "--from is for snapshots and restore"
		}
		return
	}
	if o.from != "local" && o.from != "nas" {
		return o, "say which backups: --from local or --from nas"
	}
	if o.command == .Snapshots {
		return
	}
	if o.snapshot == "" {
		o.snapshot = LATEST
	}
	if !is_snapshot(o.snapshot) {
		return o, fmt.aprintf("--snapshot %q is no ID of a backup: ravnix-rescue snapshots lists them", o.snapshot)
	}
	if o.to == "" {
		return o, "restore needs --to DIR"
	}
	clean, ok := clean_path(o.path)
	if !ok {
		return o, fmt.aprintf("--path %q is no absolute path without a .. in it", o.path)
	}
	o.path = clean
	return
}

// clean_path writes a path as the backup names it, "/" for "". It refuses a
// relative path and one with a "..".
clean_path :: proc(path: string) -> (clean: string, ok: bool) {
	if path != "" && path[0] != '/' {
		return
	}
	b := strings.builder_make()
	rest := path
	for part in strings.split_iterator(&rest, "/") {
		switch part {
		case "", ".":
		case "..":
			return
		case:
			strings.write_byte(&b, '/')
			strings.write_string(&b, part)
		}
	}
	return strings.to_string(b) if len(b.buf) > 0 else "/", true
}

refuse :: proc(env: Env, code: int, format: string, args: ..any) -> int {
	fmt.fprint(env.errf, "ravnix-rescue: " if env.erased else "ravnix-rescue: refused: ")
	fmt.fprintf(env.errf, format, ..args)
	fmt.fprintln(env.errf, "." if env.erased else ". Nothing was written.")
	return code
}

say :: proc(env: Env, format: string, args: ..any) {
	fmt.fprint(env.errf, "ravnix-rescue: ")
	fmt.fprintfln(env.errf, format, ..args)
}

// execute runs a program on this terminal and returns its exit status, or -1
// when it did not start or a signal ended it. With no stdin it reads nothing.
// With no environment it gets this program's.
execute :: proc(env: Env, command: []string, stdin: ^os.File = nil, environment: []string = nil) -> int {
	process, serr := os.process_start(
		{command = command, env = environment, stdin = stdin, stdout = env.out, stderr = env.errf},
	)
	if serr != nil {
		say(env, "cannot start %s: %s", command[0], os.error_string(serr))
		return -1
	}
	state, werr := os.process_wait(process)
	return state.exit_code if werr == nil && state.exited else -1
}

// own_mounts takes the process, and what it starts, out of the system's mount
// namespace: what it mounts nobody else sees, and it is gone when the last of
// them ends or has left, however that is.
own_mounts :: proc() -> (outside: linux.Fd, ok: bool) {
	e: linux.Errno
	outside, e = linux.open("/proc/self/ns/mnt", {.CLOEXEC})
	if e != .NONE {
		return
	}
	if linux.Errno(-int(linux.syscall(linux.SYS_unshare, uintptr(CLONE_NEWNS)))) != .NONE {
		linux.close(outside)
		return
	}
	if linux.mount("none", "/", nil, {.REC, .PRIVATE}, nil) != .NONE {
		rejoin_mounts(outside)
		return
	}
	return outside, true
}

rejoin_mounts :: proc(outside: linux.Fd) -> bool {
	defer linux.close(outside)
	return linux.Errno(-int(linux.syscall(linux.SYS_setns, uintptr(outside), uintptr(CLONE_NEWNS)))) == .NONE
}

@(private = "file")
CLONE_NEWNS :: 0x20000

main :: proc() {
	os.exit(
		run(
			os.args[1:],
			Env {
				uid = int(linux.geteuid()),
				lock = LOCK,
				mapper = "/dev/mapper",
				scratch = "/run/ravnix-rescue",
				isolate = own_mounts,
				rejoin = rejoin_mounts,
				stdin = os.stdin,
				out = os.stdout,
				errf = os.stderr,
			},
		),
	)
}
