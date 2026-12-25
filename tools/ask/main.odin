// ask: answers a question about a notes vault with a local model (README.md).
package ask

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"

EX_USAGE :: 64
MAX_QUESTION :: 20_000 // characters; with the material, the talk and a thought it fits the model's 16384 tokens

USAGE :: `usage: ask [--web] [--think|--quick] [--sources] [--config FILE] [--] QUESTION...
       ask [--web] [--think|--quick] [--config FILE]     a chat in the terminal
       ask --help

  --web          also search the web; only the question is sent
  --think        let the model think before it answers
  --quick        let it answer without thinking (the default unless think is set)
  --sources      print what the search found, without the model
  --config FILE  the configuration (default: ` + CONFIG_PATH + `)`

Environment :: struct {
	state_home: string, // XDG_STATE_HOME
	home:       string, // HOME
	no_color:   bool, // NO_COLOR is set, or the terminal is a dumb one
	input:      ^os.File, // where a chat is typed, or nil
}

Parsed :: struct {
	question: string,
	config:   string,
	web:      bool,
	think:    bool,
	quick:    bool,
	sources:  bool,
	help:     bool,
	chat:     bool, // there is no question, so ask for one
}

parse_args :: proc(args: []string) -> (p: Parsed, problem: string) {
	i := 0
	options: for ; i < len(args); i += 1 {
		switch args[i] {
		case "-h", "--help":
			p.help = true
			return p, ""
		case "--web":
			p.web = true
		case "--think":
			if p.quick {
				return p, "--think and --quick cannot be used together"
			}
			p.think = true
		case "--quick":
			if p.think {
				return p, "--think and --quick cannot be used together"
			}
			p.quick = true
		case "--sources":
			p.sources = true
		case "--config":
			if p.config != "" {
				return p, "--config given twice"
			}
			if i + 1 >= len(args) || args[i + 1] == "" {
				return p, "--config needs a value"
			}
			i += 1
			p.config = args[i]
		case "--":
			i += 1
			break options
		case:
			if strings.has_prefix(args[i], "-") {
				return p, fmt.tprintf("unknown option %s", clean(args[i]))
			}
			break options
		}
	}
	if p.config == "" {
		p.config = CONFIG_PATH
	}
	if i == len(args) && !p.sources {
		p.chat = true
		return p, ""
	}
	p.question = strings.trim_space(clean(strings.join(args[i:], " ")))
	return p, question_problem(p.question)
}

// question_problem says why a question cannot be asked, or "".
question_problem :: proc(question: string) -> string {
	switch {
	case question == "":
		return "there is no question"
	case count_runes(question) > MAX_QUESTION:
		return fmt.tprintf("the question has more than %d characters", MAX_QUESTION)
	}
	return ""
}

// state_dir is where ask keeps its own state. Without a home there is none,
// and the path under / cannot be written, which refresh_index tells.
state_dir :: proc(env: Environment) -> string {
	if env.state_home != "" {
		return strings.concatenate({env.state_home, "/ask"})
	}
	return strings.concatenate({env.home, "/.local/state/ask"})
}

// run does all the program does. What it allocates goes with it; a procedure
// of this package frees nothing itself.
run :: proc(args: []string, env: Environment, out, errf: ^os.File) -> int {
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil {
		fmt.fprintln(errf, "ask: there is no memory to run")
		return 1
	}
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer free_all(context.temp_allocator)

	p, problem := parse_args(args)
	if problem != "" {
		fmt.fprintfln(errf, "ask: %s (ask --help)", problem)
		return EX_USAGE
	}
	if p.help {
		fmt.fprintln(out, USAGE)
		return 0
	}
	if p.chat {
		return open_chat(p, env, out, errf)
	}
	c, why := read_config(p.config)
	if why != "" {
		fmt.fprintfln(errf, "ask: %s", clean(why))
		return 1
	}
	return ask_once(c, state_dir(env), p, output_to(out, env.no_color), output_to(errf, env.no_color))
}

// ask_once answers one question. The sources stand below the answer also when
// the model gave none: they are what the user can read instead.
ask_once :: proc(c: Config, state: string, p: Parsed, out, errf: Output) -> int {
	config := c
	if p.think {
		config.think = true
	} else if p.quick {
		config.think = false
	}
	started := time.tick_now()
	stop: bool
	pages, notes: []Passage
	told, why: string
	if p.web {
		// Whatever the web did not give, the notes can still answer.
		pages, told, why = gather_web(c, p.question, WEB_BUDGET, &stop)
		if told != "" {
			print_dim(errf, told)
		}
		if why != "" {
			print_dim(errf, why)
		}
	}
	notes, told, why = gather(c, state, p.question, left_beside(pages))
	if told != "" {
		print_dim(errf, told)
	}
	if why != "" {
		fmt.fprintln(errf.file, why)
		// What the web gave was asked for already, so it answers alone.
		if len(pages) == 0 {
			return 1
		}
	}
	found := slice.concatenate([][]Passage{notes, pages})
	if len(found) == 0 {
		// What the web did not give is told above.
		print_nothing(out, p.question)
		return 0
	}
	sources := sources_of(found)
	if p.sources {
		print_sources(out, sources)
		return 0
	}
	answer, problem := print_answer(out, config, build_messages(p.question, found), &stop)
	print_answer_end(out, errf.file, answer, problem)
	print_sources(out, sources)
	if problem != "" || answer.stopped {
		return 1
	}
	print_time(out, answer, time.tick_since(started))
	return 0
}

main :: proc() {
	get :: proc(name: string) -> string {
		return os.get_env(name, context.allocator)
	}
	env := Environment {
		state_home = get("XDG_STATE_HOME"),
		home       = get("HOME"),
		no_color   = get("NO_COLOR") != "" || get("TERM") == "dumb",
		// A dumb terminal cannot move its cursor.
		input      = os.stdin if get("TERM") != "dumb" else nil,
	}
	os.exit(run(os.args[1:], env, os.stdout, os.stderr))
}
