package ravnix_command_guard_tests

import "core:testing"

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
		expect_command(t, command, .Deny)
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
	expect_command(t, "git status\ngit push", .Ask)
	expect_command(t, `! git push`, .Ask)
}

@(test)
handles_quotes_escapes_and_substitutions :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	deny := [?]string{
		`su\do id`,
		`git commit --no-verif\y -m x`,
		`echo "$(sudo id)"`,
		"echo \"`sudo id`\"",
		`echo $(git commit --no-verify -m x)`,
		"echo `git commit --no-verify -m x`",
		`diff <(sudo ls) /dev/null`,
		`echo $((1 + $(sudo id)))`,
	}
	for command in deny {
		expect_command(t, command, .Deny)
	}
	ask := [?]string{
		`echo $(git push)`,
		"echo `git push`",
		`cat <(git push)`,
	}
	for command in ask {
		expect_command(t, command, .Ask)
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
	deny := [?]string{
		`bash -c 'sudo id'`,
		`bash -lc 'sudo id'`,
		`bash --norc -c 'sudo id'`,
		`bash 2>/dev/null -c 'sudo id'`,
		`bash -c -- 'sudo id'`,
		`bash -c -x 'sudo id'`,
		`/bin/bash -c 'sudo id'`,
		`sh -c 'sudo id'`,
		`zsh -c 'sudo id'`,
		`dash -c 'sudo id'`,
		`ksh -c 'sudo id'`,
		`eval 'sudo id'`,
		`eval "git commit --no-verify -m x"`,
		`eval sudo id`,
		`eval -- sudo id`,
		`env bash -c 'sudo id'`,
		`bash -c "bash -c 'sudo id'"`,
	}
	for command in deny {
		expect_command(t, command, .Deny)
	}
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
		expect_command(t, command, .Ask)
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
	deny := [?]string{
		`env sudo id`,
		`env -u X sudo id`,
		`env -i /usr/bin/sudo id`,
		`env VAR=1 sudo id`,
		`env VAR=1 -- sudo id`,
		`env -S 'sudo id'`,
		`env -- sudo id`,
		`command sudo id`,
		`exec sudo id`,
		`exec -a name sudo id`,
		`nice -n 10 sudo id`,
		`nice -5 sudo id`,
		`nohup sudo id`,
		`xargs -n 1 sudo id`,
		`xargs -I{} sudo id`,
		`time sudo id`,
		`time -p sudo id`,
		`stdbuf -oL sudo id`,
		`stdbuf -o 0 sudo id`,
		`setsid sudo id`,
		`setsid -f sudo id`,
		`flock /tmp/lock sudo id`,
		`flock -w 5 /tmp/lock sudo id`,
		`flock -c 'sudo id' /tmp/lock`,
		`timeout 5 sudo id`,
		`timeout -k 5 10 sudo id`,
		`timeout --signal=KILL 1 sudo id`,
		`timeout -s KILL 1 /run/current-system/sw/bin/sudo id`,
		`env timeout 5 sudo id`,
		`env timeout 5 rm -rf "$DIR"`,
		`timeout 5 tee ~/.ssh/a`,
		`nice -n 10 git commit --no-verify -m x`,
		`xargs -n 1 cp x ~/.claude/y`,
	}
	for command in deny {
		expect_command(t, command, .Deny)
	}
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
		expect_command(t, command, .Ask)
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
	deny := [?]string{
		"bash <<'EOF'\nsudo ls\nEOF",
		"sh <<EOF\ncat ~/.gemini/config/config.json\nEOF",
		"bash <<< 'sudo ls'",
		"cat <<EOF > ~/.ssh/config\nHost x\nEOF",
		"bash <<EOF && echo done\nsudo ls\nEOF",
	}
	for command in deny {
		expect_command(t, command, .Deny)
	}
	expect_command(t, "bash <<< 'git push'", .Ask)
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
		expect_command(t, command, .Deny, "", home)
	}
	// The absolute form is the home directory given to the guard.
	expect_command(t, `cp x /home/alice/.ssh/config`, .Allow, "", "/home/bob")
	expect_command(t, `cp x /home/bob/.ssh/config`, .Deny, "", "/home/bob")
	expect_command(t, `cp x $HOME/.ssh/config`, .Deny, "", "/home/bob")
	expect_command(t, `cp x ~/.ssh/config`, .Deny, "", "/home/bob")
}
