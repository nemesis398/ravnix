// ravnix-wiki: writes the generated parts of a notes vault (README.md).
package ravnix_wiki

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:sys/posix"
import "core:time"

EX_USAGE :: 64
EX_TEMPFAIL :: 75
EX_CONFIG :: 78
LOCK_WAIT_MS :: 60_000

USAGE :: `usage: ravnix-wiki --vault DIR [--state DIR] [--commit PROGRAM] [--digest FILE] [--search FILE] [--leftovers FILE] run [--dry-run] [STEP...]
       ravnix-wiki --vault DIR --search FILE refresh [--index-only]
       ravnix-wiki --vault DIR --search FILE search [-n NUMBER] [-c COLLECTION]... [--json] [--] QUESTION...
       ravnix-wiki --vault DIR steps
       ravnix-wiki --help

  --vault DIR      the vault; it must hold a directory .obsidian
  --state DIR      the lock and the uncommitted list
                   (default: $XDG_STATE_HOME/ravnix-wiki, else ~/.local/state/ravnix-wiki)
  --commit PROGRAM what commits, called as PROGRAM MESSAGE PATH...
                   (default: vault-commit from PATH)
  --digest FILE    the configuration of the steps digest and digest-waiting,
                   which run only when they are named
  --search FILE    the configuration of refresh and search; the step topics
                   takes the embedding server from it
  --leftovers FILE the configuration of the step leftovers, which does nothing
                   without it
  --dry-run        run the steps and write only the log line
  --index-only     refresh qmd's index and do nothing after it: no step index,
                   no commit, no check
  -n NUMBER        at most this many notes (default: 10)
  -c COLLECTION    wiki (the default), archive, log, records, reports or raw`

Environment :: struct {
	state_home:   string, // XDG_STATE_HOME
	home:         string, // HOME
	config_home:  string, // XDG_CONFIG_HOME
	commit:       string, // default --commit program
	lock_wait_ms: int, // 0: LOCK_WAIT_MS
	quiet:        bool, // a run of refresh: see Run
	day:          string, // YYYY-MM-DD
	time:         string, // HH:MM
	now:          i64, // the same moment in seconds since 1970, 0: the clock's
}

Command :: enum {
	Run,
	Steps,
	Refresh,
	Search,
}

Parsed :: struct {
	command:      Command,
	vault:        string,
	state:        string,
	state_given:  bool,
	commit:       string,
	commit_given: bool,
	digest:       string,
	search:       string,
	leftovers:    string,
	question:     Question,
	dry_run:      bool,
	index_only:   bool,
	step_names:   [dynamic]string,
	help:         bool,
}

warn_err :: proc(errf: ^os.File, format: string, args: ..any) {
	fmt.fprintf(errf, "ravnix-wiki: %s\n", fmt.tprintf(format, ..args))
}

usage_error :: proc(errf: ^os.File, format: string, args: ..any) -> int {
	warn_err(errf, format, ..args)
	return EX_USAGE
}

parse_args :: proc(args: []string, steps: []Step, out, errf: ^os.File) -> (p: Parsed, code: int) {
	i := 0
	vault_val := ""
	state_val := ""
	commit_val := ""
	vault_given, state_given, commit_given, digest_given, search_given, leftovers_given := false, false, false, false, false, false
	for ; i < len(args); i += 1 {
		arg := args[i]
		if arg == "-h" || arg == "--help" {
			p.help = true
			return p, 0
		}
		value: ^string
		given: ^bool
		switch arg {
		case "--vault":
			value, given = &vault_val, &vault_given
		case "--state":
			value, given = &state_val, &state_given
		case "--commit":
			value, given = &commit_val, &commit_given
		case "--digest":
			value, given = &p.digest, &digest_given
		case "--search":
			value, given = &p.search, &search_given
		case "--leftovers":
			value, given = &p.leftovers, &leftovers_given
		}
		if value != nil {
			if given^ {
				return p, usage_error(errf, "%s given twice", arg)
			}
			if i + 1 >= len(args) || args[i + 1] == "" {
				return p, usage_error(errf, "%s needs a value", arg)
			}
			i += 1
			given^ = true
			value^ = args[i]
			continue
		}
		if strings.has_prefix(arg, "-") {
			return p, usage_error(errf, "unknown option %s", arg)
		}
		break
	}
	if i >= len(args) {
		return p, usage_error(errf, "no command")
	}
	command := args[i]
	rest := args[i + 1:]
	if vault_val == "" {
		return p, usage_error(errf, "--vault is needed")
	}
	p.vault = vault_val
	p.state = state_val
	p.state_given = state_given
	p.commit = commit_val
	p.commit_given = commit_given
	switch command {
	case "steps":
		if len(rest) != 0 {
			return p, usage_error(errf, "steps takes nothing")
		}
		p.command = .Steps
		return p, 0
	case "refresh":
		p.index_only = len(rest) == 1 && rest[0] == "--index-only"
		if len(rest) != 0 && !p.index_only {
			return p, usage_error(errf, "refresh takes only --index-only")
		}
		p.command = .Refresh
		return p, 0
	case "search":
		p.command = .Search
		problem: string
		if p.question, problem = parse_question(rest); problem != "" {
			return p, usage_error(errf, "%s", problem)
		}
		return p, 0
	case "run":
		p.command = .Run
		dry_given := false
		p.step_names = make([dynamic]string, 0, len(rest), context.allocator)
		for arg in rest {
			if arg == "--dry-run" {
				if dry_given {
					return p, usage_error(errf, "--dry-run given twice")
				}
				dry_given = true
				continue
			}
			if strings.has_prefix(arg, "-") {
				return p, usage_error(errf, "run takes --dry-run and step names, not %s", arg)
			}
			found := false
			for s in steps {
				if s.name == arg {
					found = true
					break
				}
			}
			if !found {
				return p, usage_error(errf, "there is no step %s", arg)
			}
			append(&p.step_names, arg)
		}
		p.dry_run = dry_given
		return p, 0
	}
	return p, usage_error(errf, "unknown command %s", command)
}

default_state :: proc(env: Environment) -> string {
	if strings.has_prefix(env.state_home, "/") {
		return strings.concatenate({env.state_home, "/ravnix-wiki"})
	}
	if env.home != "" {
		return strings.concatenate({env.home, "/.local/state/ravnix-wiki"})
	}
	return ""
}

run :: proc(args: []string, env: Environment, steps: []Step, stdout, stderr: ^os.File) -> int {
	out := stdout if stdout != nil else os.stdout
	errf := stderr if stderr != nil else os.stderr
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil {
		fmt.fprintln(errf, "ravnix-wiki: there is no memory to run")
		return 1
	}
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer free_all(context.temp_allocator)

	p, code := parse_args(args, steps, out, errf)
	if code != 0 {
		return code
	}
	if p.help {
		fmt.fprintln(out, USAGE)
		return 0
	}
	if p.command == .Steps {
		for s in steps {
			fmt.fprintln(out, s.name)
		}
		return 0
	}

	// What commits gets whole paths: it knows its vault by itself, and refuses
	// a path in another one instead of taking the same name in its own. It
	// compares them as text, so they must be clean.
	vault := p.vault
	if !strings.has_prefix(vault, "/") {
		here, herr := os.get_working_directory(context.allocator)
		if herr != nil {
			warn_err(errf, "cannot tell the current directory: %s", os.error_string(herr))
			return 1
		}
		vault = strings.concatenate({here, "/", vault})
	}
	clean, cerr := os.clean_path(vault, context.allocator)
	if cerr != nil {
		warn_err(errf, "there is no memory to run")
		return 1
	}
	vault = clean
	vault_fd, vwhy := open_vault(vault)
	if vwhy != "" {
		warn_err(errf, "%s", vwhy)
		return EX_CONFIG
	}
	defer linux.close(vault_fd)

	#partial switch p.command {
	case .Refresh:
		return refresh(p, env, steps, vault, vault_fd, out, errf)
	case .Search:
		return search_notes(p, env, out, errf)
	}

	state := p.state if p.state_given else default_state(env)
	if state == "" {
		warn_err(errf, "there is no state directory: set XDG_STATE_HOME or HOME, or give --state")
		return 1
	}
	lock_wait := env.lock_wait_ms if env.lock_wait_ms > 0 else LOCK_WAIT_MS
	lock_fd, lock_result, lock_why := lock_state(state, lock_wait)
	if lock_result != .Ok {
		warn_err(errf, "%s", lock_why)
		if lock_result == .Timeout {
			return EX_TEMPFAIL
		}
		return 1
	}
	defer unlock_state(lock_fd)

	commit_program := p.commit if p.commit_given else (env.commit if env.commit != "" else "vault-commit")
	r := Run {
		allocator      = context.allocator,
		vault          = vault,
		vault_fd       = vault_fd,
		state          = state,
		commit_program = commit_program,
		dry_run        = p.dry_run,
		quiet          = env.quiet,
		digest_file    = p.digest,
		search_file    = p.search,
		leftovers_file = p.leftovers,
		day            = env.day,
		time           = env.time,
		now            = env.now if env.now != 0 else time.time_to_unix(time.now()),
		out            = out,
		errf           = errf,
		steps_ran      = make([dynamic]string, 0, len(steps), context.allocator),
		written        = make([dynamic]string, 0, 4, context.allocator),
		would_write    = make([dynamic]string, 0, 4, context.allocator),
		skipped        = make([dynamic]string, 0, 4, context.allocator),
		warnings       = make([dynamic]string, 0, 4, context.allocator),
		failures       = make([dynamic]Step_Failure, 0, 4, context.allocator),
		uncommitted    = make([dynamic]string, 0, 8, context.allocator),
		elsewhere      = make([dynamic]string, 0, 4, context.allocator),
	}
	// Only a step that needs it fails without it.
	config_why: string
	r.config, config_why = read_config(vault_fd)
	r.config_why = one_line(&r, config_why)
	stale, uwhy := read_uncommitted(&r)
	if uwhy == "" && stale {
		uwhy = write_uncommitted(&r)
	}
	if uwhy != "" {
		warn_err(errf, "%s", uwhy)
		return 1
	}

	selected := make([dynamic]int, 0, len(steps), context.allocator)
	if len(p.step_names) == 0 {
		for s, si in steps {
			if !s.named {
				append(&selected, si)
			}
		}
	} else {
		for s, si in steps {
			if has_string(p.step_names[:], s.name) {
				append(&selected, si)
			}
		}
	}

	exit_code := 0
	// The steps that run only by name write nothing into the vault, so a dry
	// run of them alone has nothing to tell the log note.
	told_elsewhere := r.dry_run && len(selected) > 0
	for si in selected {
		s := steps[si]
		if s.on != nil && !s.on(&r) {
			continue
		}
		told_elsewhere &&= s.named
		append(&r.steps_ran, s.name)
		reason := one_line(&r, s.run(&r))
		if reason != "" {
			append(&r.failures, Step_Failure{name = s.name, reason = reason})
			warn_err(errf, "step %s failed: %s", s.name, reason)
			exit_code = 1
		}
	}
	if len(r.skipped) > 0 {
		exit_code = 1
		for path in r.skipped {
			warn_err(errf, "`%s` skipped: a conflicted copy is beside it", path)
		}
	}

	content := build_log_content(&r)
	line_written := false
	if (content != "" || r.dry_run) && !told_elsewhere {
		line := fmt.tprintf("%s %s", r.time, content)
		status, lwhy := write_log_lines(&r, line)
		switch status {
		case .Written:
			line_written = true
			fmt.fprintln(out, line)
		case .Conflict:
			warn_err(errf, "%s has a conflicted copy, and misses this line: %s", log_note_path(r.day), line)
			exit_code = 1
		case .Failed:
			warn_err(errf, "cannot write the log line: %s", lwhy)
			exit_code = 1
		}
	}

	files, cwhy := commit_pending(&r, r.dry_run && line_written)
	if cwhy != "" {
		warn_err(errf, "%s", cwhy)
		exit_code = 1
	}
	if !line_written {
		if files > 0 {
			fmt.fprintfln(out, "committed %d %s", files, "file" if files == 1 else "files")
		} else if exit_code == 0 && !r.said && !r.quiet {
			fmt.fprintln(out, "nothing to write")
		}
	}
	return exit_code
}

format_date :: proc(tm: ^posix.tm) -> string {
	year := tm.tm_year + 1900
	month := tm.tm_mon + 1
	day := tm.tm_mday
	buf := make([]u8, 10)
	buf[0] = u8('0' + (year / 1000) % 10)
	buf[1] = u8('0' + (year / 100) % 10)
	buf[2] = u8('0' + (year / 10) % 10)
	buf[3] = u8('0' + year % 10)
	buf[4] = '-'
	buf[5] = u8('0' + (month / 10) % 10)
	buf[6] = u8('0' + month % 10)
	buf[7] = '-'
	buf[8] = u8('0' + (day / 10) % 10)
	buf[9] = u8('0' + day % 10)
	return string(buf)
}

format_clock :: proc(tm: ^posix.tm) -> string {
	hour := tm.tm_hour
	minute := tm.tm_min
	buf := make([]u8, 5)
	buf[0] = u8('0' + (hour / 10) % 10)
	buf[1] = u8('0' + hour % 10)
	buf[2] = ':'
	buf[3] = u8('0' + (minute / 10) % 10)
	buf[4] = u8('0' + minute % 10)
	return string(buf)
}

main :: proc() {
	get :: proc(name: string) -> string {
		return os.get_env(name, context.allocator)
	}
	now: posix.time_t
	posix.time(&now)
	broken: posix.tm
	day := ""
	clock := ""
	if posix.localtime_r(&now, &broken) != nil {
		day = format_date(&broken)
		clock = format_clock(&broken)
	}
	env := Environment {
		state_home   = get("XDG_STATE_HOME"),
		home         = get("HOME"),
		config_home  = get("XDG_CONFIG_HOME"),
		commit       = "vault-commit",
		lock_wait_ms = 0,
		day          = day,
		time         = clock,
	}
	os.exit(run(os.args[1:], env, STEPS, os.stdout, os.stderr))
}
