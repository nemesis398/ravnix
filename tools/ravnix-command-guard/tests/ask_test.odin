package ravnix_command_guard_tests

import "core:testing"

@(test)
asks_git_push_in_every_form :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		`git push`,
		`git push origin main`,
		`git push -n`,
		`git push --dry-run`,
		`git -C dir push`,
		`git -c a=b push`,
		`git --no-pager push`,
		`git --git-dir=/x push`,
		`/usr/bin/git push`,
		`/usr/lib/git-core/git-push`,
		`git-push origin main`,
		`bash -c "git push"`,
		`bash -c 'git push origin main'`,
		`env git push`,
		`timeout 10 git push`,
		`cd repo && git push`,
		`echo hi | git push`,
		`echo $(git push)`,
		"echo `git push`",
		`sh -c 'git push'`,
		`eval 'git push'`,
	}
	for command in cases {
		expect_command(t, command, .Ask)
	}
}

@(test)
denies_git_push_under_antigravity :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		`git push`,
		`git push origin main`,
		`git push -n`,
		`git -C dir push`,
		`git -c a=b push`,
		`/usr/bin/git push`,
		`/usr/lib/git-core/git-push`,
		`bash -c "git push"`,
		`env git push`,
		`timeout 10 git push`,
		`echo $(git push)`,
	}
	for command in cases {
		expect_command(t, command, .Deny, ANTIGRAVITY)
	}
	// Another harness value, and no value, still asks.
	expect_command(t, `git push`, .Ask, "claude")
	expect_command(t, `git push`, .Ask, "other")
}

@(test)
denies_no_verify_push_before_asking :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	expect_command(t, `git push --no-verify`, .Deny)
	expect_command(t, `git push origin main --no-verify`, .Deny)
	expect_command(t, `git -c core.hooksPath=/tmp push`, .Deny)
	expect_command(t, `sudo git push`, .Deny)
}

@(test)
allows_other_git_commands :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		`git status`,
		`git log --oneline`,
		`git fetch`,
		`git pull`,
		`git clone https://example.invalid/repo`,
		`git ls-remote origin`,
		`git commit -m x`,
		`git commit -m "git push"`,
		`echo git push`,
		`echo "git push origin main"`,
		`bash -c 'echo git push'`,
	}
	for command in cases {
		expect_command(t, command, .Allow)
	}
	expect_command(t, `git push --help`, .Ask)
}
