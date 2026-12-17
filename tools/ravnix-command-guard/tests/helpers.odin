// The tests of the command guard. Every rule is checked through the same
// Claude Code PreToolUse JSON contract the program implements, so a change
// to the input or output shape breaks them (README.md).
package ravnix_command_guard_tests

import "core:fmt"
import "core:strings"
import "core:testing"
import guard ".."

TEST_HOME :: "/home/alice"
ANTIGRAVITY :: "antigravity"

write_json_string :: proc(b: ^strings.Builder, s: string) {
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

// json_input builds Claude Code's PreToolUse input for a Bash command.
json_input :: proc(command: string, tool := "Bash") -> string {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"tool_name":`)
	write_json_string(&b, tool)
	strings.write_string(&b, `,"tool_input":{"command":`)
	write_json_string(&b, command)
	strings.write_string(&b, `}}`)
	return strings.to_string(b)
}

// A deny or ask case must name the reason it expects, so a case cannot pass
// because the parser failed and the raw-text fallback happened to deny. Only
// a fallback test names REASON_PARSE.
expect_text :: proc(
	t: ^testing.T,
	input: string,
	want: guard.Decision_Kind,
	want_reason := "",
	harness := "",
	home := TEST_HOME,
	loc := #caller_location,
) {
	got := guard.decide(input, home, harness)
	testing.expectf(
		t,
		got.kind == want,
		"input %s: got %v (%s), want %v",
		input,
		got.kind,
		got.reason,
		want,
		loc = loc,
	)
	if want == .Allow {
		testing.expectf(t, got.reason == "", "allow carries a reason: %s", got.reason, loc = loc)
		return
	}
	if !testing.expectf(
		t,
		len(want_reason) > 0,
		"%v case must name the reason it expects: %s",
		want,
		input,
		loc = loc,
	) {
		return
	}
	if want_reason != guard.REASON_PARSE &&
	   testing.expectf(
		   t,
		   got.reason != guard.REASON_PARSE,
		   "input %s: denied by the parse fallback, want reason containing %q",
		   input,
		   want_reason,
		   loc = loc,
	   ) == false {
		return
	}
	testing.expectf(
		t,
		strings.contains(got.reason, want_reason),
		"input %s: got reason %q, want it to contain %q",
		input,
		got.reason,
		want_reason,
		loc = loc,
	)
}

expect_command :: proc(
	t: ^testing.T,
	command: string,
	want: guard.Decision_Kind,
	want_reason := "",
	harness := "",
	home := TEST_HOME,
	loc := #caller_location,
) {
	input := json_input(command, "Bash")
	expect_text(t, input, want, want_reason, harness, home, loc = loc)
}

Case :: struct {
	command: string,
	reason:  string,
}

expect_cases :: proc(
	t: ^testing.T,
	cases: []Case,
	want: guard.Decision_Kind,
	harness := "",
	home := TEST_HOME,
	loc := #caller_location,
) {
	for c in cases {
		expect_command(t, c.command, want, c.reason, harness, home, loc = loc)
	}
}
