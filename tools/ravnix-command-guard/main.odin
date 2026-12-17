// ravnix-command-guard: the PreToolUse command guard for ravnix's hard rules
// (README.md). It reads Claude Code's PreToolUse JSON on standard input and
// writes one JSON decision on standard output, or nothing to allow, and it
// always exits 0. In Antigravity it runs behind the hook shim.
package ravnix_command_guard

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"

Decision_Kind :: enum {
	Allow,
	Ask,
	Deny,
}

Decision :: struct {
	kind:   Decision_Kind,
	reason: string,
}

// The reasons name the rule and what it protects. They are static, so a
// decision never carries the command's text into the hook output.
REASON_NO_MEMORY :: "the command guard has no memory to run"
REASON_NO_VERIFY :: "git --no-verify (or commit -n) skips the repository's git hooks; remove it"
REASON_HOOKS_PATH :: "core.hooksPath may not be overridden or written; the repository hooks stay at .githooks"
REASON_SUDO :: "privilege escalation (sudo, doas, su, pkexec, run0, machinectl shell, sudoedit) is denied by the command guard"
REASON_KILL :: "killing by process name (pkill or killall) is denied; kill the PID instead"
REASON_DISK :: "disk writers (disko, nixos-install, mkfs, wipefs, sgdisk, parted, fdisk, dd to a device) are denied"
REASON_RM :: "rm with -r and -f on a variable, backtick or glob can hide or widen its target"
REASON_WRITE :: "writing into ~/.ssh, ~/.claude, ~/.gemini/config or ~/.gemini/antigravity-cli is denied"
REASON_SECRET :: "the line names jetski_state.pbtxt or .gemini/config/config.json, which the guard keeps out of reach"
REASON_PUSH_ASK :: "git push touches a remote; confirm the push"
REASON_PUSH_DENY :: "git push is denied under AGENT_HARNESS=antigravity: agy may not push"
REASON_PARSE :: "the input could not be parsed and the raw text names a guarded command or setting"
REASON_LIMIT :: "the command exceeds the guard's nesting, size or expansion limit"
REASON_GLOB :: "a glob in a command name matches a guarded command"
REASON_READ_OUTPUT :: `{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"the command guard could not read its input"}}`

// The largest hook input the guard reads, and the deepest nesting it accepts
// in JSON and in shell substitutions. Deeper or larger input is unparseable
// and takes the raw-text fallback.
MAX_INPUT :: 16 << 20
MAX_JSON_NESTING :: 64
MAX_NESTING :: 64
MAX_NESTED_TEXTS :: 64
MAX_WRAPPER_DEPTH :: 32

Alias :: struct {
	name:  string,
	value: string,
}

Judge :: struct {
	kind:         Decision_Kind,
	reason:       string,
	home:         string,
	harness:      string,
	alloc:        runtime.Allocator,
	queue:        [dynamic]string,
	queue_head:   int,
	parse_failed: bool,
	limit_hit:    bool,
	aliases:      [dynamic]Alias,
}

halted :: proc(j: ^Judge) -> bool {
	return j.kind == .Deny || j.parse_failed || j.limit_hit
}

set_deny :: proc(j: ^Judge, reason: string) {
	if j.kind != .Deny {
		j.kind = .Deny
		j.reason = reason
	}
}

set_ask :: proc(j: ^Judge, reason: string) {
	if j.kind == .Allow {
		j.kind = .Ask
		j.reason = reason
	}
}

enqueue_text :: proc(j: ^Judge, text: string) {
	if halted(j) {
		return
	}
	if len(j.queue) >= MAX_NESTED_TEXTS {
		j.limit_hit = true
		return
	}
	append(&j.queue, text)
}

Command_Result :: enum {
	Command,
	Allow,
	Fallback,
}

json_nesting_within :: proc(data: string, max: int) -> bool {
	depth := 0
	in_string := false
	escaped := false
	for i := 0; i < len(data); i += 1 {
		c := data[i]
		if in_string {
			if escaped {
				escaped = false
			} else if c == '\\' {
				escaped = true
			} else if c == '"' {
				in_string = false
			}
			continue
		}
		if c == '"' {
			in_string = true
		} else if c == '{' || c == '[' {
			depth += 1
			if depth > max {
				return false
			}
		} else if c == '}' || c == ']' {
			if depth > 0 {
				depth -= 1
			}
		}
	}
	return true
}

is_command_input_tool :: proc(tool: string) -> bool {
	return contains_ignore_case(tool, "command_input") ||
		contains_ignore_case(tool, "terminal")
}

collect_tool_strings :: proc(value: json.Value, out: ^[dynamic]string) {
	#partial switch v in value {
	case json.String:
		append(out, string(v))
	case json.Array:
		for elem in v {
			collect_tool_strings(elem, out)
		}
	case json.Object:
		for _, elem in v {
			collect_tool_strings(elem, out)
		}
	}
}

extract_commands :: proc(
	input: string,
	alloc: runtime.Allocator,
) -> (
	commands: [dynamic]string,
	result: Command_Result,
) {
	commands = make([dynamic]string, alloc)
	if len(strings.trim_space(input)) == 0 {
		return commands, .Fallback
	}
	value, err := json.parse(input, allocator = alloc)
	if err != .None {
		return commands, .Fallback
	}
	obj, is_obj := value.(json.Object)
	if !is_obj {
		return commands, .Fallback
	}
	tool_val, has_tool := obj["tool_name"]
	if !has_tool {
		return commands, .Allow
	}
	tool, is_tool := tool_val.(json.String)
	if !is_tool {
		return commands, .Allow
	}
	if string(tool) == "Bash" {
		ti_val, has_ti := obj["tool_input"]
		if !has_ti {
			return commands, .Allow
		}
		ti, is_ti := ti_val.(json.Object)
		if !is_ti {
			return commands, .Fallback
		}
		cmd_val, has_cmd := ti["command"]
		if !has_cmd {
			return commands, .Allow
		}
		cmd, is_cmd := cmd_val.(json.String)
		if !is_cmd {
			return commands, .Fallback
		}
		append(&commands, string(cmd))
		return commands, .Command
	}
	if is_command_input_tool(string(tool)) {
		ti_val, has_ti := obj["tool_input"]
		if !has_ti {
			return commands, .Allow
		}
		collect_tool_strings(ti_val, &commands)
		return commands, .Command
	}
	return commands, .Allow
}

fallback_decision :: proc(raw: string, alloc: runtime.Allocator) -> Decision {
	clean := strip_quotes_and_backslashes(raw, alloc)
	if names_secret_file(clean) || raw_mentions_rule(clean) {
		return Decision{kind = .Deny, reason = REASON_PARSE}
	}
	return Decision{kind = .Allow}
}

fallback_decision_commands :: proc(commands: []string, alloc: runtime.Allocator) -> Decision {
	for c in commands {
		d := fallback_decision(c, alloc)
		if d.kind == .Deny {
			return d
		}
	}
	return Decision{kind = .Allow}
}

decide :: proc(input: string, home: string, harness: string) -> Decision {
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil {
		return Decision{kind = .Deny, reason = REASON_NO_MEMORY}
	}
	defer virtual.arena_destroy(&arena)
	alloc := virtual.arena_allocator(&arena)

	if len(input) > MAX_INPUT {
		return Decision{kind = .Deny, reason = REASON_LIMIT}
	}
	if !json_nesting_within(input, MAX_JSON_NESTING) {
		return Decision{kind = .Deny, reason = REASON_LIMIT}
	}

	commands, result := extract_commands(input, alloc)
	switch result {
	case .Allow:
		return Decision{kind = .Allow}
	case .Fallback:
		return fallback_decision(input, alloc)
	case .Command:
	}
	if len(commands) == 0 {
		return Decision{kind = .Allow}
	}
	any_command := false
	for command in commands {
		if len(command) == 0 {
			continue
		}
		any_command = true
		if names_secret_file(command) {
			return Decision{kind = .Deny, reason = REASON_SECRET}
		}
	}
	if !any_command {
		return Decision{kind = .Allow}
	}

	j := Judge{
		home    = home,
		harness = harness,
		alloc   = alloc,
		queue   = make([dynamic]string, alloc),
		aliases = make([dynamic]Alias, alloc),
	}
	for command in commands {
		if len(command) > 0 {
			enqueue_text(&j, command)
		}
	}
	for j.queue_head < len(j.queue) {
		if halted(&j) {
			break
		}
		text := j.queue[j.queue_head]
		j.queue_head += 1
		parse_text(&j, text)
	}
	if j.kind == .Deny {
		return Decision{kind = .Deny, reason = j.reason}
	}
	if j.limit_hit {
		return Decision{kind = .Deny, reason = REASON_LIMIT}
	}
	if j.parse_failed {
		return fallback_decision_commands(commands[:], alloc)
	}
	return Decision{kind = j.kind, reason = j.reason}
}

write_json_escaped :: proc(b: ^strings.Builder, s: string) {
	strings.write_byte(b, '"')
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		switch c {
		case '"':
			strings.write_string(b, `\"`)
		case '\\':
			strings.write_string(b, `\\`)
		case '\n':
			strings.write_string(b, `\n`)
		case '\r':
			strings.write_string(b, `\r`)
		case '\t':
			strings.write_string(b, `\t`)
		case:
			if c < 0x20 {
				fmt.sbprintf(b, `\u%04x`, c)
			} else {
				strings.write_byte(b, c)
			}
		}
	}
	strings.write_byte(b, '"')
}

render_decision :: proc(d: Decision, allocator := context.allocator) -> string {
	if d.kind == .Allow {
		return ""
	}
	word := "deny" if d.kind == .Deny else "ask"
	b := strings.builder_make(allocator)
	strings.write_string(
		&b,
		`{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"`,
	)
	strings.write_string(&b, word)
	strings.write_string(&b, `","permissionDecisionReason":`)
	write_json_escaped(&b, d.reason)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

// run_hook is the whole hook contract: one decision for one input, written
// to out, and exit 0 in every case. main wraps it with stdin and stdout, and
// the tests call it so a limit or malformed input is proven to answer with a
// deny and exit 0 rather than a crash.
run_hook :: proc(
	input, home, harness: string,
	allocator: runtime.Allocator,
	out: ^strings.Builder,
) -> int {
	d := decide(input, home, harness)
	text := render_decision(d, allocator)
	if len(text) > 0 {
		strings.write_string(out, text)
	}
	return 0
}

main :: proc() {
	home := os.get_env("HOME", context.allocator)
	harness := os.get_env("AGENT_HARNESS", context.allocator)
	data, err := os.read_entire_file(os.stdin, context.allocator)
	if err != nil {
		fmt.print(REASON_READ_OUTPUT)
		os.exit(0)
	}
	out := strings.builder_make(context.allocator)
	code := run_hook(string(data), home, harness, context.allocator, &out)
	if strings.builder_len(out) > 0 {
		fmt.print(strings.to_string(out))
	}
	os.exit(code)
}
