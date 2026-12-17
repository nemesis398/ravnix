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

expect_text :: proc(
	t: ^testing.T,
	input: string,
	want: guard.Decision_Kind,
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
	} else {
		testing.expectf(t, len(got.reason) > 0, "%v carries no reason", want, loc = loc)
	}
}

expect_command :: proc(
	t: ^testing.T,
	command: string,
	want: guard.Decision_Kind,
	harness := "",
	home := TEST_HOME,
	loc := #caller_location,
) {
	input := json_input(command, "Bash")
	expect_text(t, input, want, harness, home, loc = loc)
}
