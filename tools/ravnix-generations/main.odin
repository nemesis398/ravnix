// ravnix-generations: names the entries of the boot menu by date, change,
// kernel and days worked, and decides which systems stay in it (README.md).
//
// This file is the command: its arguments, its exit codes, and the five
// commands. generations.odin reads the system profile and decides what
// stays, entries.odin writes the titles, state.odin keeps the notes and the
// hours.
package ravnix_generations

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "core:time"

USAGE :: `usage: ravnix-generations note TEXT [--esp DIR] [--host NAME]
       ravnix-generations worked
       ravnix-generations titles [--esp DIR] [--host NAME]
       ravnix-generations prune [--limit N] [--dry-run]
       ravnix-generations release

note    what changed in the running system; then sets the titles again
worked  one more hour for the booted system
titles  names this host's NixOS entries in DIR/loader/entries
prune   deletes the generations that do not stay, and says which; their
        systems stay in the store until release
release lets the store delete the systems that prune kept back; only after
        the boot menu was written again

A TEXT that starts with -- goes last, after a --: note -- TEXT

--esp DIR    where the boot entries are (default: /boot)
--host NAME  the name in the titles (default: this machine's)
--in-builder titles runs inside a switch, which holds the lock already
--limit N    how many entries the boot menu shows (default: all)
--dry-run    prune only says what stays and what goes
--root DIR   a directory that stands in for / (every command, for tests)
`

// Env is what a command reads and writes outside its arguments, so a test
// can stand in for it.
Env :: struct {
	root:   string, // "" or a directory in place of /
	esp:    string,
	host:   string,
	now:    i64, // seconds since 1970
	// How long note and titles wait for a switch that is running.
	patience: time.Duration,
	out:    ^os.File,
	errf:   ^os.File,
	// Deletes generations of a profile; nil or why it failed.
	delete: proc(profile: string, numbers: []int) -> Why,
}

// Why is nil, or why something failed.
Why :: union {
	string,
}

Args :: struct {
	command:    string,
	text:       string,
	limit:      int, // 0: none
	dry_run:    bool,
	in_builder: bool,
	help:       bool,
}

// parse_args reads the arguments into a and env; why is "" or what is wrong
// with them.
parse_args :: proc(args: []string, env: ^Env) -> (a: Args, why: string) {
	words := make([dynamic]string)
	only_words := false
	for i := 0; i < len(args); i += 1 {
		arg := args[i]
		if only_words || !strings.has_prefix(arg, "--") {
			append(&words, arg)
			continue
		}
		switch arg {
		case "--":
			only_words = true
		case "--help":
			a.help = true
			return
		case "--dry-run":
			a.dry_run = true
		case "--in-builder":
			a.in_builder = true
		case "--esp", "--host", "--root", "--limit":
			i += 1
			if i == len(args) || args[i] == "" {
				return a, fmt.aprintf("%s needs a value", arg)
			}
			switch arg {
			case "--esp":
				env.esp = args[i]
			case "--host":
				env.host = args[i]
			case "--root":
				env.root = args[i]
			case "--limit":
				ok: bool
				if a.limit, ok = parse_number(args[i]); !ok {
					return a, "--limit needs a number from 1 on"
				}
			}
		case:
			return a, fmt.aprintf("unknown option %s", arg)
		}
	}
	if len(words) == 0 {
		return a, "no command"
	}
	a.command = words[0]
	rest := words[1:]
	switch a.command {
	case "note":
		if len(rest) != 1 {
			return a, "note takes one TEXT; put it in quotes"
		}
		a.text = clean_text(rest[0])
		if a.text == "" {
			return a, "note needs a TEXT that is not blank"
		}
	case "worked", "titles", "prune", "release":
		if len(rest) != 0 {
			return a, fmt.aprintf("%s takes no argument: %s", a.command, rest[0])
		}
	case:
		return a, fmt.aprintf("unknown command %s", a.command)
	}
	if a.dry_run && a.command != "prune" {
		return a, "only prune takes --dry-run"
	}
	if a.limit > 0 && a.command != "prune" {
		return a, "only prune takes --limit"
	}
	if a.in_builder && a.command != "titles" {
		return a, "only titles takes --in-builder"
	}
	return
}

// run is the whole command. It returns the exit code: 0 done, 1 failed, 2
// wrong arguments.
run :: proc(args: []string, base: Env) -> int {
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil {
		fmt.fprintln(base.errf, "ravnix-generations: no memory")
		return 1
	}
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)

	env := base
	a, why := parse_args(args, &env)
	if a.help {
		fmt.fprint(env.out, USAGE)
		return 0
	}
	if why != "" {
		complain(&env, "%s", why)
		fmt.fprint(env.errf, USAGE)
		return 2
	}
	if env.esp == "" {
		env.esp = strings.concatenate({env.root, "/boot"})
	}
	if env.host == "" {
		env.host = host_name()
	}
	env.host = clean_text(env.host)

	switch a.command {
	case "note":
		return note(&env, a.text)
	case "worked":
		return worked(&env)
	case "titles":
		return titles(&env, a.in_builder)
	case "release":
		return release(&env)
	}
	return prune(&env, a.limit, a.dry_run)
}

note :: proc(env: ^Env, text: string) -> int {
	path, why := system_of(env, RUNNING)
	if why == nil {
		why = change_state(env, path, text, 0)
	}
	if why != nil {
		complain(env, "the note is not stored: %s", why)
		return 1
	}
	return titles(env, false)
}

worked :: proc(env: ^Env) -> int {
	path, why := system_of(env, BOOTED)
	if why == nil {
		why = change_state(env, path, "", 1)
	}
	if why != nil {
		complain(env, "the hour is not counted: %s", why)
		return 1
	}
	return 0
}

prune :: proc(env: ^Env, limit: int, dry_run: bool) -> int {
	// Without the hours, the system that worked longest looks like one that
	// never started, so a state that cannot be read stops the prune.
	state, found, why := load_state(env)
	if why != nil {
		complain(env, "nothing is deleted: %s", why)
		return 1
	}
	gens, current, gwhy := read_generations(env)
	if gwhy != nil {
		complain(env, "nothing is deleted: %s", gwhy)
		return 1
	}
	running, rwhy := system_of(env, RUNNING)
	booted, bwhy := system_of(env, BOOTED)
	if rwhy != nil || bwhy != nil {
		complain(env, "nothing is deleted: %s", rwhy if rwhy != nil else bwhy)
		return 1
	}

	verdicts := decide(gens, current, running, booted, state, limit, env.now)
	gone := make([dynamic]int)
	systems := make([dynamic]string)
	#reverse for v in verdicts {
		date := date_text(v.time)
		if v.why == "" {
			append(&gone, v.number)
			append(&systems, v.path)
			fmt.fprintfln(env.out, "goes   %4d  %s", v.number, date)
		} else {
			fmt.fprintfln(env.out, "stays  %4d  %s  %s", v.number, date, v.why)
		}
	}
	if dry_run {
		fmt.fprintfln(env.out, "%d would stay, %d would go; nothing was deleted", len(verdicts) - len(gone), len(gone))
		return 0
	}
	if len(gone) > 0 {
		// Their entries are in the menu until it is written again.
		if hwhy := hold_systems(env, systems[:]); hwhy != nil {
			complain(env, "nothing is deleted: %s", hwhy)
			return 1
		}
		if dwhy := env.delete(profile_path(env), gone[:]); dwhy != nil {
			complain(env, "cannot delete generations: %s", dwhy)
			return 1
		}
	}
	fmt.fprintfln(env.out, "%d stay, %d deleted", len(verdicts) - len(gone), len(gone))
	if found {
		if fwhy := forget_systems(env); fwhy != nil {
			complain(env, "the state keeps systems that are gone: %s", fwhy)
			return 1
		}
	}
	return 0
}

release :: proc(env: ^Env) -> int {
	if why := release_systems(env); why != nil {
		complain(env, "deleted systems stay in the store: %s", why)
		return 1
	}
	return 0
}

complain :: proc(env: ^Env, format: string, args: ..any) {
	fmt.fprint(env.errf, "ravnix-generations: ")
	fmt.fprintfln(env.errf, format, ..args)
}

host_name :: proc() -> string {
	buf: [256]u8
	if posix.gethostname(raw_data(buf[:]), len(buf) - 1) != .OK {
		return "nixos"
	}
	return strings.clone_from_cstring(cstring(raw_data(buf[:])))
}

// nix_env_delete deletes through nix-env, which refuses the generation the
// profile points to and takes the profile's lock.
nix_env_delete :: proc(profile: string, numbers: []int) -> Why {
	command := make([dynamic]string)
	append(&command, "nix-env", "-p", profile, "--delete-generations")
	for n in numbers {
		append(&command, fmt.aprintf("%d", n))
	}
	process, err := os.process_start({command = command[:], stdout = os.stderr, stderr = os.stderr})
	if err != nil {
		return fmt.aprintf("cannot start nix-env: %s", os.error_string(err))
	}
	state, werr := os.process_wait(process)
	if werr != nil {
		return fmt.aprintf("nix-env: %s", os.error_string(werr))
	}
	if !state.exited || state.exit_code != 0 {
		return fmt.aprintf("nix-env ended with %d", state.exit_code)
	}
	return nil
}

main :: proc() {
	os.exit(
		run(
			os.args[1:],
			Env {
				now = time.to_unix_seconds(time.now()),
				patience = 60 * time.Second,
				out = os.stdout,
				errf = os.stderr,
				delete = nix_env_delete,
			},
		),
	)
}
