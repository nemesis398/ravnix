package ravnix_command_guard_tests

import "core:strings"
import "core:testing"
import guard ".."

@(test)
tokenizes_operators_comments_and_newlines :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	deny := [?]string{
		`echo hi && sudo id`,
		`echo hi; sudo id`,
		`false || sudo id`,
		`echo hi | sudo id`,
		`sudo id &`,
		"echo hi\nsudo id",
		"echo hi # sudo is only a comment\nsudo id",
		`(cd repo && sudo id)`,
		`{ echo hi; sudo id; }`,
		`{ sudo id; }`,
		`! sudo id`,
		`if sudo id; then echo hi; fi`,
		`for x in a b; do sudo $x; done`,
	}
	for command in deny {
		expect_command(t, command, .Deny, guard.REASON_SUDO)
	}
	allow := [?]string{
		`echo hi # sudo id`,
		`# git push`,
		"echo hi # comment\n echo done",
		`echo a; echo b && echo c || echo d | cat`,
		`echo "a & b"`,
		`echo if then else do done`,
		`{ echo hi; }`,
		`[[ sudo ]]`,
		`[ sudo ]`,
	}
	for command in allow {
		expect_command(t, command, .Allow)
	}
	expect_command(t, "git status\ngit push", .Ask, guard.REASON_PUSH_ASK)
	expect_command(t, `! git push`, .Ask, guard.REASON_PUSH_ASK)
}

@(test)
handles_quotes_escapes_and_substitutions :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	deny := [?]Case{
		{`su\do id`, guard.REASON_SUDO},
		{`git commit --no-verif\y -m x`, guard.REASON_NO_VERIFY},
		{`echo "$(sudo id)"`, guard.REASON_SUDO},
		{"echo \"`sudo id`\"", guard.REASON_SUDO},
		{`echo $(git commit --no-verify -m x)`, guard.REASON_NO_VERIFY},
		{"echo `git commit --no-verify -m x`", guard.REASON_NO_VERIFY},
		{`diff <(sudo ls) /dev/null`, guard.REASON_SUDO},
		{`echo $((1 + $(sudo id)))`, guard.REASON_SUDO},
	}
	expect_cases(t, deny[:], .Deny)
	ask := [?]string{
		`echo $(git push)`,
		"echo `git push`",
		`cat <(git push)`,
	}
	for command in ask {
		expect_command(t, command, .Ask, guard.REASON_PUSH_ASK)
	}
	allow := [?]string{
		`echo 'sudo id'`,
		`echo "sudo id"`,
		`echo "su\do id"`,
		`git commit -m "x; sudo ls"`,
		`git commit -m "x && git push"`,
		`diff <(cat ~/.ssh/config) <(cat ~/.ssh/id_rsa)`,
		`echo "$(echo sudo)"`,
		"echo \"`echo git push`\"",
	}
	for command in allow {
		expect_command(t, command, .Allow)
	}
}

@(test)
follows_nested_shells_and_eval :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	deny := [?]Case{
		{`bash -c 'sudo id'`, guard.REASON_SUDO},
		{`bash -lc 'sudo id'`, guard.REASON_SUDO},
		{`bash --norc -c 'sudo id'`, guard.REASON_SUDO},
		{`bash 2>/dev/null -c 'sudo id'`, guard.REASON_SUDO},
		{`bash -c -- 'sudo id'`, guard.REASON_SUDO},
		{`bash -c -x 'sudo id'`, guard.REASON_SUDO},
		{`/bin/bash -c 'sudo id'`, guard.REASON_SUDO},
		{`sh -c 'sudo id'`, guard.REASON_SUDO},
		{`zsh -c 'sudo id'`, guard.REASON_SUDO},
		{`dash -c 'sudo id'`, guard.REASON_SUDO},
		{`ksh -c 'sudo id'`, guard.REASON_SUDO},
		{`eval 'sudo id'`, guard.REASON_SUDO},
		{`eval "git commit --no-verify -m x"`, guard.REASON_NO_VERIFY},
		{`eval sudo id`, guard.REASON_SUDO},
		{`eval -- sudo id`, guard.REASON_SUDO},
		{`env bash -c 'sudo id'`, guard.REASON_SUDO},
		{`bash -c "bash -c 'sudo id'"`, guard.REASON_SUDO},
	}
	expect_cases(t, deny[:], .Deny)
	ask := [?]string{
		`bash -c 'git push'`,
		`bash -c "git push"`,
		`sh -c 'git push'`,
		`zsh -c 'git push'`,
		`dash -c 'git push'`,
		`eval git push`,
		`eval 'git push origin main'`,
	}
	for command in ask {
		expect_command(t, command, .Ask, guard.REASON_PUSH_ASK)
	}
	allow := [?]string{
		`bash -c 'echo hello'`,
		`bash -c 'true'`,
		`eval 'echo hello'`,
		`bash script.sh`,
	}
	for command in allow {
		expect_command(t, command, .Allow)
	}
}

@(test)
sees_through_wrappers :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	deny := [?]Case{
		{`env sudo id`, guard.REASON_SUDO},
		{`env -u X sudo id`, guard.REASON_SUDO},
		{`env -i /usr/bin/sudo id`, guard.REASON_SUDO},
		{`env VAR=1 sudo id`, guard.REASON_SUDO},
		{`env VAR=1 -- sudo id`, guard.REASON_SUDO},
		{`env -S 'sudo id'`, guard.REASON_SUDO},
		{`env -- sudo id`, guard.REASON_SUDO},
		{`command sudo id`, guard.REASON_SUDO},
		{`exec sudo id`, guard.REASON_SUDO},
		{`exec -a name sudo id`, guard.REASON_SUDO},
		{`nice -n 10 sudo id`, guard.REASON_SUDO},
		{`nice -5 sudo id`, guard.REASON_SUDO},
		{`nohup sudo id`, guard.REASON_SUDO},
		{`xargs -n 1 sudo id`, guard.REASON_SUDO},
		{`xargs -I{} sudo id`, guard.REASON_SUDO},
		{`time sudo id`, guard.REASON_SUDO},
		{`time -p sudo id`, guard.REASON_SUDO},
		{`stdbuf -oL sudo id`, guard.REASON_SUDO},
		{`stdbuf -o 0 sudo id`, guard.REASON_SUDO},
		{`setsid sudo id`, guard.REASON_SUDO},
		{`setsid -f sudo id`, guard.REASON_SUDO},
		{`flock /tmp/lock sudo id`, guard.REASON_SUDO},
		{`flock -w 5 /tmp/lock sudo id`, guard.REASON_SUDO},
		{`flock -c 'sudo id' /tmp/lock`, guard.REASON_SUDO},
		{`timeout 5 sudo id`, guard.REASON_SUDO},
		{`timeout -k 5 10 sudo id`, guard.REASON_SUDO},
		{`timeout --signal=KILL 1 sudo id`, guard.REASON_SUDO},
		{`timeout -s KILL 1 /run/current-system/sw/bin/sudo id`, guard.REASON_SUDO},
		{`env timeout 5 sudo id`, guard.REASON_SUDO},
		{`env timeout 5 rm -rf "$DIR"`, guard.REASON_RM},
		{`timeout 5 tee ~/.ssh/a`, guard.REASON_WRITE},
		{`nice -n 10 git commit --no-verify -m x`, guard.REASON_NO_VERIFY},
		{`xargs -n 1 cp x ~/.claude/y`, guard.REASON_WRITE},
	}
	expect_cases(t, deny[:], .Deny)
	ask := [?]string{
		`env -u X git push`,
		`env -- git push`,
		`timeout -k 5 10 git push`,
		`nice -n 10 git push`,
		`command git push`,
		`exec git push`,
		`time git push`,
		`stdbuf -oL git push`,
		`setsid git push`,
		`nohup git push`,
		`xargs -I{} git push`,
		`flock /tmp/lock git push`,
		`flock -c 'git push' /tmp/lock`,
	}
	for command in ask {
		expect_command(t, command, .Ask, guard.REASON_PUSH_ASK)
	}
	allow := [?]string{
		`env FOO=bar echo hi`,
		`command -v sudo`,
		`command -v git`,
		`timeout 5 echo hi`,
		`nice -n 10 echo hi`,
		`xargs -n 1 echo hi`,
		`flock /tmp/lock echo hi`,
	}
	for command in allow {
		expect_command(t, command, .Allow)
	}
}

@(test)
handles_heredocs_and_here_strings :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	allow := [?]string{
		"cat <<'EOF'\nsudo ls\nEOF",
		"cat <<EOF\n--no-verify\nEOF\necho done",
		"cat <<< 'sudo ls'",
		"cat <<EOF > /tmp/out\nsudo ls\nEOF",
		"cat <<-EOF\n\tsudo ls\n\tEOF",
	}
	for command in allow {
		expect_command(t, command, .Allow)
	}
	deny := [?]Case{
		{"bash <<'EOF'\nsudo ls\nEOF", guard.REASON_SUDO},
		{"sh <<EOF\ncat ~/.gemini/config/config.json\nEOF", guard.REASON_SECRET},
		{"bash <<< 'sudo ls'", guard.REASON_SUDO},
		{"cat <<EOF > ~/.ssh/config\nHost x\nEOF", guard.REASON_WRITE},
		{"bash <<EOF && echo done\nsudo ls\nEOF", guard.REASON_SUDO},
	}
	expect_cases(t, deny[:], .Deny)
	expect_command(t, "bash <<< 'git push'", .Ask, guard.REASON_PUSH_ASK)
}

@(test)
decodes_ansi_c_braces_and_globs :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	deny := [?]Case{
		{`{sudo,id}`, guard.REASON_SUDO},
		{`{{s,u}udo,id}`, guard.REASON_SUDO},
		{`/run/wrappers/bin/sud[o] id`, guard.REASON_SUDO},
		{`su?o id`, guard.REASON_SUDO},
		{`git commit {--no-verify,} -m x`, guard.REASON_NO_VERIFY},
		{`echo x > ~/.ss[h]/authorized_keys`, guard.REASON_WRITE},
		{`echo x > {~/.ssh/a,/tmp/b}`, guard.REASON_WRITE},
		{`cat ~/.gemini/antigravity-cli/jetski_state.pb*`, guard.REASON_SECRET},
		{`cat ~/.gemini/config/config.js?n`, guard.REASON_SECRET},
		{`cat ~/.gemini/config/*.json`, guard.REASON_SECRET},
		{`$'\x73udo' id`, guard.REASON_SUDO},
		{`$'\163udo' id`, guard.REASON_SUDO},
		{`$'sudo' id`, guard.REASON_SUDO},
		{`$'\u0073udo' id`, guard.REASON_SUDO},
		{`$'\U00000073udo' id`, guard.REASON_SUDO},
		{`$'su\144o' id`, guard.REASON_SUDO},
	}
	expect_cases(t, deny[:], .Deny)
	expect_command(t, `git {push,}`, .Ask, guard.REASON_PUSH_ASK)
	expect_command(t, `git {push,}`, .Deny, guard.REASON_PUSH_DENY, ANTIGRAVITY)
	allow := [?]string{
		`ls *.md`,
		`echo {a,b}`,
		`echo {a}`,
		`echo "*"`,
		`cat ~/.gemini/config/other*.json`,
		`$'\x73'`,
		`$'s'`,
		`$'echo \cA \e \a \b \f \v \\'`,
	}
	for command in allow {
		expect_command(t, command, .Allow)
	}
}

@(test)
handles_steerable_fallback_and_limits :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	// An unclosed parameter expansion falls back to the raw text, which has
	// its quotes removed before the rule words are matched.
	expect_command(t, `echo ${x:-{}; s'u'do id`, .Deny, guard.REASON_PARSE)
	// A `}` inside quotes does not close ${...}; the command behind it is read.
	expect_command(t, `echo ${x:-'}'}; s'u'do id`, .Deny, guard.REASON_SUDO)
	// More nested command texts than the guard accepts hit its limit.
	b := strings.builder_make(context.temp_allocator)
	for _ in 0 ..< 65 {
		strings.write_string(&b, "eval :; ")
	}
	strings.write_string(&b, "s'u'do id")
	expect_command(t, strings.to_string(b), .Deny, guard.REASON_LIMIT)
}

@(test)
handles_protected_path_forms :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	home := TEST_HOME
	deny := [?]string{
		`cp x ~/.ssh/config`,
		`cp x $HOME/.ssh/config`,
		`cp x ${HOME}/.ssh/config`,
		`cp x /home/alice/.ssh/config`,
		`cp x "$HOME/.ssh/config"`,
		`cp x ~/.gemini/antigravity-cli/settings.json`,
		`cp x /home/alice/.gemini/config/hooks.json`,
		`echo x > $HOME/.claude/settings.json`,
		`echo x > ${HOME}/.gemini/antigravity-cli/state`,
	}
	for command in deny {
		expect_command(t, command, .Deny, guard.REASON_WRITE, "", home)
	}
	// The absolute form is the home directory given to the guard.
	expect_command(t, `cp x /home/alice/.ssh/config`, .Allow, "", "", "/home/bob")
	expect_command(t, `cp x /home/bob/.ssh/config`, .Deny, guard.REASON_WRITE, "", "/home/bob")
	expect_command(t, `cp x $HOME/.ssh/config`, .Deny, guard.REASON_WRITE, "", "/home/bob")
	expect_command(t, `cp x ~/.ssh/config`, .Deny, guard.REASON_WRITE, "", "/home/bob")
}
