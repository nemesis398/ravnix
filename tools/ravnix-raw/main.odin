// ravnix-raw keeps the conversations of the agents on this machine: one
// Markdown file per session and a sidecar, with every secret masked
// (README.md).
package ravnix_raw

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"

EX_USAGE :: 64

USAGE :: `usage: ravnix-raw capture --out DIR [--claude-code DIR] [--antigravity DIR] [--gitleaks PROGRAM]
       ravnix-raw --help

  --out DIR          where the conversations go
  --claude-code DIR  Claude Code's projects (default: ~/.claude/projects)
  --antigravity DIR  agy's conversations (default: ~/.gemini/antigravity-cli/brain)
  --gitleaks PROGRAM what looks for secrets (default: the one it was built with)`

Environment :: struct {
	home: string,
	host: string,
}

Options :: struct {
	out:         string,
	claude_code: string,
	antigravity: string,
	gitleaks:    string,
}

GITLEAKS :: #config(GITLEAKS, "gitleaks")
RULES :: #config(RULES, "rules.toml")

parse_args :: proc(args: []string, env: Environment) -> (o: Options, problem: string) {
	if len(args) == 0 || args[0] != "capture" {
		return {}, "the only command is capture"
	}
	for i := 1; i < len(args); i += 2 {
		value: ^string
		switch args[i] {
		case "--out":
			value = &o.out
		case "--claude-code":
			value = &o.claude_code
		case "--antigravity":
			value = &o.antigravity
		case "--gitleaks":
			value = &o.gitleaks
		case:
			return {}, fmt.tprintf("unknown option %s", args[i])
		}
		if i + 1 >= len(args) {
			return {}, fmt.tprintf("%s needs a value", args[i])
		}
		value^ = args[i + 1]
	}
	if o.out == "" {
		return {}, "capture needs --out DIR"
	}
	if o.claude_code == "" {
		o.claude_code = strings.concatenate({env.home, "/.claude/projects"})
	}
	if o.antigravity == "" {
		o.antigravity = strings.concatenate({env.home, "/.gemini/antigravity-cli/brain"})
	}
	if o.gitleaks == "" {
		o.gitleaks = GITLEAKS
	}
	return o, ""
}

// run does all the work. Its memory is the caller's context.allocator, an
// arena in main and in the tests.
run :: proc(args: []string, env: Environment, out, errf: ^os.File) -> int {
	if len(args) == 1 && (args[0] == "--help" || args[0] == "-h") {
		fmt.fprintln(out, USAGE)
		return 0
	}
	o, problem := parse_args(args, env)
	if problem != "" {
		fmt.fprintfln(errf, "ravnix-raw: %s\n%s", problem, USAGE)
		return EX_USAGE
	}
	return capture(o, env, out, errf)
}

main :: proc() {
	arena: virtual.Arena
	context.allocator = virtual.arena_allocator(&arena)
	host, err := os.read_entire_file("/proc/sys/kernel/hostname", context.allocator)
	env := Environment {
		home = os.get_env("HOME", context.allocator),
		host = strings.trim_space(string(host)) if err == nil else "unknown",
	}
	os.exit(run(os.args[1:], env, os.stdout, os.stderr))
}
