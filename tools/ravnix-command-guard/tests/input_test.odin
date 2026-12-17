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
	expect_text(t, `{"tool_name":"Bash","tool_input":{"command":"sudo ls"}}`, .Deny, guard.REASON_SUDO)
	expect_text(
		t,
		`{"tool_name":"Bash","tool_input":{"command":"git commit --no-verify -m x"}}`,
		.Deny,
		guard.REASON_NO_VERIFY,
	)
	expect_text(
		t,
		`{"tool_name":"Bash","tool_input":{"command":"git push"}}`,
		.Ask,
		guard.REASON_PUSH_ASK,
	)
	expect_text(
		t,
		`{"tool_name":"Bash","tool_input":{"command":"git push"}}`,
		.Deny,
		guard.REASON_PUSH_DENY,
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
		guard.REASON_SUDO,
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
		`s'u'do "unterminated`,
		`su\do "unterminated`,
	}
	for input in deny {
		expect_text(t, input, .Deny, guard.REASON_PARSE)
	}
	// A valid JSON document nested past the guard's limit is denied rather
	// than risking the parser's recursion.
	b := strings.builder_make(context.temp_allocator)
	for _ in 0 ..< 2000 {
		strings.write_byte(&b, '[')
	}
	deep := strings.to_string(b)
	expect_text(t, deep, .Deny, guard.REASON_LIMIT)
	// Valid JSON with an unclosed shell quote is an unparseable command.
	expect_command(t, `echo "unterminated`, .Allow)
	expect_command(t, `sudo "unterminated`, .Deny, guard.REASON_PARSE)
	expect_command(t, `bash -c 'sudo ls`, .Deny, guard.REASON_PARSE)
	expect_command(t, `echo $(sudo ls`, .Deny, guard.REASON_PARSE)
	expect_command(t, "echo `sudo ls", .Deny, guard.REASON_PARSE)
}

@(test)
handles_huge_and_unicode_commands :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// Unicode arguments are data; a rule still fires next to them.
	expect_command(t, `echo "hëllo wörld 你好 😀"`, .Allow)
	expect_command(t, `git commit -m "Überprüfung der Änderung"`, .Allow)
	expect_command(t, `echo 'sudo ist nur Text'`, .Allow)
	expect_command(t, `git commit --no-verify -m "Überprüfung"`, .Deny, guard.REASON_NO_VERIFY)
	expect_command(t, `cp x ~/.ssh/ümlaut`, .Deny, guard.REASON_WRITE)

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
	testing.expectf(
		t,
		got2.kind == .Deny && got2.reason == guard.REASON_SUDO,
		"huge command with sudo: got %v (%s)",
		got2.kind,
		got2.reason,
	)
	// A huge quoted argument that only mentions a rule word stays data.
	b2 := strings.builder_make(context.temp_allocator)
	strings.write_string(&b2, `echo "`)
	for _ in 0 ..< 20000 {
		strings.write_string(&b2, "git push --no-verify; ")
	}
	strings.write_string(&b2, `"`)
	got3 := guard.decide(json_input(strings.to_string(b2), "Bash"), TEST_HOME, "")
	testing.expectf(
		t,
		got3.kind == .Allow,
		"huge quoted data: got %v (%s)",
		got3.kind,
		got3.reason,
	)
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
	expect_command(t, benign, .Deny, guard.REASON_LIMIT)

	// Hitting the nesting limit denies even when the text names a rule.
	b3 := strings.builder_make(context.temp_allocator)
	for _ in 0 ..< 100 {
		strings.write_string(&b3, "echo $(")
	}
	strings.write_string(&b3, "sudo id")
	for _ in 0 ..< 100 {
		strings.write_byte(&b3, ')')
	}
	expect_command(t, strings.to_string(b3), .Deny, guard.REASON_LIMIT)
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

@(test)
judges_send_command_input_tool_values :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	allow := [?]string{
		`{"tool_name":"send_command_input","tool_input":{"Input":"ls\n"}}`,
		`{"tool_name":"send_command_input","tool_input":{"Input":"echo hi"}}`,
		`{"tool_name":"send_command_input","tool_input":{}}`,
		`{"tool_name":"send_command_input","tool_input":{"count":3,"ok":true}}`,
		`{"tool_name":"send_command_input","tool_input":{"nested":{"text":"echo ok"},"list":["ls","pwd"]}}`,
		`{"tool_name":"send_command_input"}`,
	}
	for input in allow {
		expect_text(t, input, .Allow)
	}
	deny := [?]Case{
		{`{"tool_name":"send_command_input","tool_input":{"Input":"sudo ls"}}`, guard.REASON_SUDO},
		{`{"tool_name":"send_command_input","tool_input":{"text":"sudo ls"}}`, guard.REASON_SUDO},
		{`{"tool_name":"send_command_input","tool_input":"sudo ls"}`, guard.REASON_SUDO},
		{`{"tool_name":"send_command_input","tool_input":["ls","sudo id"]}`, guard.REASON_SUDO},
		{`{"tool_name":"send_command_input","tool_input":{"Input":"git commit --no-verify -m x\n"}}`, guard.REASON_NO_VERIFY},
		{`{"tool_name":"send_command_input","tool_input":{"nested":{"text":"pkill claude"}}}`, guard.REASON_KILL},
		{`{"tool_name":"send_command_input","tool_input":{"list":["echo hi","sudo id"]}}`, guard.REASON_SUDO},
		{`{"tool_name":"send_command_input","tool_input":{"command":"echo ok","Input":"sudo ls"}}`, guard.REASON_SUDO},
		{`{"tool_name":"some_command_input_tool","tool_input":{"text":"sudo ls"}}`, guard.REASON_SUDO},
		{`{"tool_name":"terminal","tool_input":{"text":"sudo ls"}}`, guard.REASON_SUDO},
		{`{"tool_name":"run_in_terminal","tool_input":{"command":"sudo ls"}}`, guard.REASON_SUDO},
	}
	for c in deny {
		expect_text(t, c.command, .Deny, c.reason)
	}
	expect_text(
		t,
		`{"tool_name":"send_command_input","tool_input":{"Input":"git push\n"}}`,
		.Ask,
		guard.REASON_PUSH_ASK,
	)
	expect_text(
		t,
		`{"tool_name":"send_command_input","tool_input":{"Input":"git push\n"}}`,
		.Deny,
		guard.REASON_PUSH_DENY,
		ANTIGRAVITY,
	)
	expect_text(
		t,
		`{"tool_name":"send_command_input","tool_input":{"Input":"sudo ls"`,
		.Deny,
		guard.REASON_PARSE,
	)
}

@(test)
exits_zero_with_deny_on_every_limit_and_malformed_input :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	check_deny :: proc(
		t: ^testing.T,
		input: string,
		want_reason: string,
		loc := #caller_location,
	) {
		out := strings.builder_make(context.temp_allocator)
		code := guard.run_hook(input, TEST_HOME, "", context.temp_allocator, &out)
		testing.expectf(t, code == 0, "exit code %d, want 0 for %s", code, want_reason, loc = loc)
		text := strings.to_string(out)
		value, err := json.parse(text, allocator = context.temp_allocator)
		if !testing.expectf(t, err == .None, "output is not JSON: %s", text, loc = loc) {
			return
		}
		hook, ok := value.(json.Object)["hookSpecificOutput"].(json.Object)
		if !testing.expectf(t, ok, "output has no hookSpecificOutput: %s", text, loc = loc) {
			return
		}
		testing.expect_value(t, string(hook["permissionDecision"].(json.String)), "deny")
		reason := string(hook["permissionDecisionReason"].(json.String))
		testing.expectf(
			t,
			strings.contains(reason, want_reason),
			"reason %q does not contain %q",
			reason,
			want_reason,
			loc = loc,
		)
	}

	// Each of the guard's limits.
	big := strings.repeat("a", guard.MAX_INPUT + 1, context.temp_allocator)
	check_deny(t, big, guard.REASON_LIMIT)

	deep_json := strings.builder_make(context.temp_allocator)
	for _ in 0 ..< 2000 {
		strings.write_byte(&deep_json, '[')
	}
	check_deny(t, strings.to_string(deep_json), guard.REASON_LIMIT)

	deep_shell := strings.builder_make(context.temp_allocator)
	for _ in 0 ..< 100 {
		strings.write_string(&deep_shell, "echo $(")
	}
	strings.write_string(&deep_shell, "echo ok")
	for _ in 0 ..< 100 {
		strings.write_byte(&deep_shell, ')')
	}
	check_deny(t, json_input(strings.to_string(deep_shell), "Bash"), guard.REASON_LIMIT)

	nested_texts := strings.builder_make(context.temp_allocator)
	for _ in 0 ..< 65 {
		strings.write_string(&nested_texts, "eval :; ")
	}
	strings.write_string(&nested_texts, "echo ok")
	check_deny(t, json_input(strings.to_string(nested_texts), "Bash"), guard.REASON_LIMIT)

	braces := strings.builder_make(context.temp_allocator)
	strings.write_string(&braces, "echo ")
	for _ in 0 ..< 10 {
		strings.write_string(&braces, "{a,b}")
	}
	check_deny(t, json_input(strings.to_string(braces), "Bash"), guard.REASON_LIMIT)

	wrapped := strings.builder_make(context.temp_allocator)
	for _ in 0 ..< 33 {
		strings.write_string(&wrapped, "env ")
	}
	strings.write_string(&wrapped, "echo hi")
	check_deny(t, json_input(strings.to_string(wrapped), "Bash"), guard.REASON_LIMIT)

	nested_case := strings.builder_make(context.temp_allocator)
	for _ in 0 ..< 65 {
		strings.write_string(&nested_case, "case x in a) ")
	}
	strings.write_string(&nested_case, "echo ok")
	for _ in 0 ..< 65 {
		strings.write_string(&nested_case, ";; esac")
	}
	check_deny(t, json_input(strings.to_string(nested_case), "Bash"), guard.REASON_LIMIT)

	// Malformed input: a rule word in raw text denies, benign text allows,
	// and every case exits 0 through the hook runner.
	for bad in ([?]string{
		`{"tool_name":"Bash","tool_input":{"command":"sudo id"`,
		`--no-verify`,
		`sudo "unterminated`,
	}) {
		check_deny(t, bad, guard.REASON_PARSE)
	}
	for benign in ([?]string{
		`not json at all`,
		`{`,
		`{not json`,
		``,
	}) {
		out := strings.builder_make(context.temp_allocator)
		code := guard.run_hook(benign, TEST_HOME, "", context.temp_allocator, &out)
		testing.expect_value(t, code, 0)
		testing.expect_value(t, strings.to_string(out), "")
	}
	unclosed := json_input(`sudo "unterminated`, "Bash")
	check_deny(t, unclosed, guard.REASON_PARSE)
}
