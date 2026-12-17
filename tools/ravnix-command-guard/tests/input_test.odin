package ravnix_command_guard_tests

import "core:encoding/json"
import "core:strings"
import "core:testing"
import guard ".."

@(test)
reads_claude_pretooluse_json_contract :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	allow := [?]string{
		`{"tool_name":"Read","tool_input":{"file_path":"x"}}`,
		`{"tool_name":"Edit","tool_input":{"command":"sudo ls"}}`,
		`{"tool_name":"Write","tool_input":{"content":"git push"}}`,
		`{}`,
		`{"tool_name":"Bash"}`,
		`{"tool_name":"Bash","tool_input":{}}`,
		`{"tool_name":"Bash","tool_input":{"command":""}}`,
		`{"tool_name":"Bash","tool_input":{"command":"echo hi"}}`,
		`{"tool_name":"Bash","tool_input":{"command":"echo über"}}`,
	}
	for input in allow {
		expect_text(t, input, .Allow)
	}
	expect_text(t, `{"tool_name":"Bash","tool_input":{"command":"sudo ls"}}`, .Deny)
	expect_text(t, `{"tool_name":"Bash","tool_input":{"command":"git commit --no-verify -m x"}}`, .Deny)
	expect_text(t, `{"tool_name":"Bash","tool_input":{"command":"git push"}}`, .Ask)
	expect_text(
		t,
		`{"tool_name":"Bash","tool_input":{"command":"git push"}}`,
		.Deny,
		ANTIGRAVITY,
	)
	// A command string with escaped quotes, backslashes and newlines arrives
	// decoded before it is parsed.
	expect_text(
		t,
		`{"tool_name":"Bash","tool_input":{"command":"echo \"git commit --no-verify\"\nprintf 'a\\nb'"}}`,
		.Allow,
	)
	expect_text(
		t,
		`{"tool_name":"Bash","tool_input":{"command":"echo \"hi\"\nsudo id"}}`,
		.Deny,
	)
}

@(test)
falls_back_on_unparseable_input :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	allow := [?]string{
		"",
		"   \n",
		"not json at all",
		"{",
		`{"tool_name":"Bash", broken`,
		`[1,2,3]`,
		`{"tool_name":"Bash","tool_input":{"command":42}}`,
		`hello world`,
	}
	for input in allow {
		expect_text(t, input, .Allow)
	}
	deny := [?]string{
		`{"tool_name":"Bash","tool_input":{"command":"git commit --no-verify -m x"`,
		`{"tool_name":"Bash","tool_input":{"command":"sudo id"`,
		`{"tool_name":"Bash","tool_input":{"command":"cp x ~/.ssh/a"`,
		`{"tool_name":"Bash","tool_input":{"command":"wipefs -a /dev/sda"`,
		`{"tool_name":"Bash","tool_input":{"command":"git push"`,
		`--no-verify`,
		`sudo`,
		`cat ~/.gemini/config/config.json`,
	}
	for input in deny {
		expect_text(t, input, .Deny)
	}
	// A valid JSON document nested far too deep is refused as unparseable
	// rather than risking the parser's recursion.
	b := strings.builder_make(context.temp_allocator)
	for _ in 0 ..< 2000 {
		strings.write_byte(&b, '[')
	}
	deep := strings.to_string(b)
	expect_text(t, deep, .Allow)
	// Valid JSON with an unclosed shell quote is an unparseable command.
	expect_command(t, `echo "unterminated`, .Allow)
	expect_command(t, `sudo "unterminated`, .Deny)
	expect_command(t, `bash -c 'sudo ls`, .Deny)
	expect_command(t, `echo $(sudo ls`, .Deny)
	expect_command(t, "echo `sudo ls", .Deny)
}

@(test)
handles_huge_and_unicode_commands :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// Unicode arguments are data; a rule still fires next to them.
	expect_command(t, `echo "hëllo wörld 你好 😀"`, .Allow)
	expect_command(t, `git commit -m "Überprüfung der Änderung"`, .Allow)
	expect_command(t, `echo 'sudo ist nur Text'`, .Allow)
	expect_command(t, `git commit --no-verify -m "Überprüfung"`, .Deny)
	expect_command(t, `cp x ~/.ssh/ümlaut`, .Deny)

	// A large benign command is allowed in linear time, and a rule at its
	// end is still found.
	b := strings.builder_make(context.temp_allocator)
	for _ in 0 ..< 20000 {
		strings.write_string(&b, "echo hello; ")
	}
	huge := strings.to_string(b)
	got := guard.decide(json_input(huge, "Bash"), TEST_HOME, "")
	testing.expectf(t, got.kind == .Allow, "huge benign command: got %v (%s)", got.kind, got.reason)
	strings.write_string(&b, "sudo id")
	huge_danger := strings.to_string(b)
	got2 := guard.decide(json_input(huge_danger, "Bash"), TEST_HOME, "")
	testing.expectf(t, got2.kind == .Deny, "huge command with sudo: got %v", got2.kind)
	// A huge quoted argument that only mentions a rule word stays data.
	b2 := strings.builder_make(context.temp_allocator)
	strings.write_string(&b2, `echo "`)
	for _ in 0 ..< 20000 {
		strings.write_string(&b2, "git push --no-verify; ")
	}
	strings.write_string(&b2, `"`)
	got3 := guard.decide(json_input(strings.to_string(b2), "Bash"), TEST_HOME, "")
	testing.expectf(t, got3.kind == .Allow, "huge quoted data: got %v", got3.kind)
}

@(test)
limits_deep_nesting_with_fallback :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	b := strings.builder_make(context.temp_allocator)
	for _ in 0 ..< 100 {
		strings.write_string(&b, "echo $(")
	}
	strings.write_string(&b, "echo ok")
	for _ in 0 ..< 100 {
		strings.write_byte(&b, ')')
	}
	benign := strings.to_string(b)
	expect_command(t, benign, .Allow)

	// The rule word in the depth-limited command still denies through the
	// fallback, which reads the raw text.
	b3 := strings.builder_make(context.temp_allocator)
	for _ in 0 ..< 100 {
		strings.write_string(&b3, "echo $(")
	}
	strings.write_string(&b3, "sudo id")
	for _ in 0 ..< 100 {
		strings.write_byte(&b3, ')')
	}
	expect_command(t, strings.to_string(b3), .Deny)
}

@(test)
renders_hook_specific_output :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	deny_d := guard.decide(json_input(`git commit --no-verify -m x`, "Bash"), TEST_HOME, "")
	deny_text := guard.render_decision(deny_d, context.temp_allocator)
	if !testing.expectf(t, len(deny_text) > 0, "deny rendered no output") {
		return
	}
	deny_val, deny_err := json.parse(deny_text, allocator = context.temp_allocator)
	if !testing.expectf(t, deny_err == .None, "deny output is not JSON: %s", deny_text) {
		return
	}
	deny_obj, deny_is_obj := deny_val.(json.Object)
	if !testing.expect(t, deny_is_obj) {
		return
	}
	deny_hook, deny_has_hook := deny_obj["hookSpecificOutput"].(json.Object)
	if !testing.expect(t, deny_has_hook) {
		return
	}
	testing.expect_value(t, string(deny_hook["hookEventName"].(json.String)), "PreToolUse")
	testing.expect_value(t, string(deny_hook["permissionDecision"].(json.String)), "deny")
	testing.expectf(
		t,
		len(string(deny_hook["permissionDecisionReason"].(json.String))) > 0,
		"deny reason is empty",
	)

	ask_d := guard.decide(json_input(`git push`, "Bash"), TEST_HOME, "")
	ask_text := guard.render_decision(ask_d, context.temp_allocator)
	ask_val, ask_err := json.parse(ask_text, allocator = context.temp_allocator)
	if !testing.expectf(t, ask_err == .None, "ask output is not JSON: %s", ask_text) {
		return
	}
	ask_hook, ask_has_hook := ask_val.(json.Object)["hookSpecificOutput"].(json.Object)
	if !testing.expect(t, ask_has_hook) {
		return
	}
	testing.expect_value(t, string(ask_hook["hookEventName"].(json.String)), "PreToolUse")
	testing.expect_value(t, string(ask_hook["permissionDecision"].(json.String)), "ask")

	allow_d := guard.decide(json_input(`echo hi`, "Bash"), TEST_HOME, "")
	testing.expect_value(t, guard.render_decision(allow_d, context.temp_allocator), "")
	// The prefix is the Claude Code contract the shim and Claude both read.
	testing.expect(
		t,
		strings.has_prefix(
			deny_text,
			`{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny",`,
		),
	)
}
