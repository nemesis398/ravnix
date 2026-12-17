package ravnix_command_guard_tests

import "core:testing"
import guard ".."

@(test)
denies_no_verify_on_hook_skipping_subcommands :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		"git commit --no-verify -m x",
		"git commit -m x --no-verify",
		"git push --no-verify",
		"git push origin main --no-verify",
		"git merge --no-verify feature",
		"git pull --no-verify",
		"git am --no-verify patch.mbox",
		"git rebase --no-verify main",
		"git commit --no-veri -m x",
		"git commit -n -m x",
		"git commit -anm x",
		"git -c a=b commit --no-verify",
		"git -C dir commit --no-verify",
		"git --no-pager commit --no-verify",
		"git --git-dir=/x --work-tree=/y commit --no-verify",
		"git rebase --exec 'git commit --no-verify -m x' main",
		"git rebase -x 'git commit --no-verify -m x' main",
	}
	for command in cases {
		expect_command(t, command, .Deny, guard.REASON_NO_VERIFY)
	}
}

@(test)
denies_no_verify_in_every_form :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		`bash -c 'git commit --no-verify -m x'`,
		`sh -c "git push --no-verify"`,
		`/usr/bin/git commit --no-verify -m x`,
		`/usr/lib/git-core/git-commit --no-verify -m x`,
		`cd repo && git commit --no-verify -m x`,
		`cd repo; git commit --no-verify -m x`,
		`false || git commit --no-verify -m x`,
		`echo x | git commit --no-verify -m x`,
		`echo $(git commit --no-verify -m x)`,
		"echo `git commit --no-verify -m x`",
		`env git commit --no-verify -m x`,
		`env -u X git commit --no-verify -m x`,
		`timeout 10 git commit --no-verify -m x`,
		`nice -n 10 git commit --no-verify -m x`,
		`command git commit --no-verify -m x`,
		`exec git commit --no-verify -m x`,
		`xargs -n 1 git commit --no-verify -m x`,
		`eval 'git commit --no-verify -m x'`,
	}
	for command in cases {
		expect_command(t, command, .Deny, guard.REASON_NO_VERIFY)
	}
}

@(test)
allows_no_verify_when_it_is_data :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		`git commit -m "x"`,
		`git commit -m "never use --no-verify"`,
		`git commit -m "--no-verify"`,
		`git commit -m x`,
		`echo --no-verify`,
		`echo "git commit --no-verify -m x"`,
		`echo 'git push'`,
		`printf '%s\n' --no-verify`,
		`bash -c 'echo git commit --no-verify'`,
		`git log --grep=--no-verify`,
		`git commit -m x --no-edit`,
	}
	for command in cases {
		expect_command(t, command, .Allow)
	}
}

@(test)
denies_core_hooks_path_by_option_and_config :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		`git -c core.hooksPath=/tmp/hooks commit -m x`,
		`git -c core.hooksPath=.git/hooks commit -m x`,
		`git -ccore.hooksPath=/tmp commit -m x`,
		`git -c core.hookspath=/tmp commit -m x`,
		`git --config-env=core.hooksPath=ENV commit -m x`,
		`git --config-env core.hooksPath=ENV commit -m x`,
		`git config core.hooksPath /tmp/hooks`,
		`git config --global core.hooksPath /tmp/hooks`,
		`git config --system core.hooksPath /tmp/hooks`,
		`git config --add core.hooksPath /tmp/hooks`,
		`git config --replace-all core.hooksPath /tmp/hooks`,
		`git config --unset core.hooksPath`,
		`git config --unset-all core.hooksPath`,
		`git config --rename-section core foo`,
		`git config --remove-section core`,
		`git config --edit`,
		`git config include.path /tmp/hooks.cfg`,
		`git -C dir -c core.hooksPath=/tmp commit -m x`,
		`/usr/bin/git config core.hooksPath /tmp/hooks`,
		`bash -c 'git config core.hooksPath /tmp/hooks'`,
		`cd repo && git config core.hooksPath /tmp/hooks`,
		`GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/tmp git commit -m x`,
		`GIT_CONFIG_PARAMETERS="'core.hooksPath=/tmp'" git commit -m x`,
	}
	for command in cases {
		expect_command(t, command, .Deny, guard.REASON_HOOKS_PATH)
	}
}

@(test)
allows_reading_and_unrelated_git_config :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		`git config --get core.hooksPath`,
		`git config core.hooksPath`,
		`git config --list`,
		`git config user.name Alice`,
		`git -c user.name=Alice commit -m x`,
		`git -c alias.st=status st`,
		`echo core.hooksPath`,
		`bash -c 'git config --get core.hooksPath'`,
	}
	for command in cases {
		expect_command(t, command, .Allow)
	}
}

@(test)
denies_sudo_doas_pkill_killall :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]Case{
		{`sudo ls`, guard.REASON_SUDO},
		{`doas ls`, guard.REASON_SUDO},
		{`pkill claude`, guard.REASON_KILL},
		{`killall claude`, guard.REASON_KILL},
		{`/run/current-system/sw/bin/sudo ls`, guard.REASON_SUDO},
		{`/usr/bin/doas ls`, guard.REASON_SUDO},
		{`/usr/bin/pkill claude`, guard.REASON_KILL},
		{`/usr/bin/killall claude`, guard.REASON_KILL},
		{`bash -c 'sudo ls'`, guard.REASON_SUDO},
		{`sh -c 'pkill claude'`, guard.REASON_KILL},
		{`echo hi && sudo ls`, guard.REASON_SUDO},
		{`sudo ls; echo done`, guard.REASON_SUDO},
		{`echo $(sudo id)`, guard.REASON_SUDO},
		{"echo `sudo id`", guard.REASON_SUDO},
		{`env sudo id`, guard.REASON_SUDO},
		{`env -i /usr/bin/sudo id`, guard.REASON_SUDO},
		{`timeout 5 sudo id`, guard.REASON_SUDO},
		{`nice -n 10 sudo id`, guard.REASON_SUDO},
		{`nohup sudo id`, guard.REASON_SUDO},
		{`command sudo id`, guard.REASON_SUDO},
		{`exec sudo id`, guard.REASON_SUDO},
		{`time sudo id`, guard.REASON_SUDO},
		{`stdbuf -oL sudo id`, guard.REASON_SUDO},
		{`setsid sudo id`, guard.REASON_SUDO},
		{`xargs -n 1 sudo id`, guard.REASON_SUDO},
		{`eval 'sudo id'`, guard.REASON_SUDO},
		{`sudo ls &`, guard.REASON_SUDO},
	}
	expect_cases(t, cases[:], .Deny)
}

@(test)
allows_sudo_as_an_argument_or_query :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		`echo sudo`,
		`echo "sudo ls"`,
		`bash -c 'echo sudo ls'`,
		`grep sudo /etc/hosts`,
		`command -v sudo`,
		`command -v git`,
		`which sudo`,
		`man sudo`,
	}
	for command in cases {
		expect_command(t, command, .Allow)
	}
}

@(test)
denies_disk_writers :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		`disko --mode destroy --flake .#host`,
		`nixos-install --root /mnt`,
		`mkfs.ext4 /dev/sda1`,
		`mkfs -t ext4 /dev/sda1`,
		`mkfs.vfat /dev/sdb`,
		`/run/current-system/sw/bin/mkfs.btrfs /dev/sda1`,
		`wipefs -a /dev/sda`,
		`sgdisk --zap-all /dev/sda`,
		`parted /dev/sda`,
		`fdisk /dev/sda`,
		`dd if=/dev/zero of=/dev/sda bs=1M`,
		`dd of=/dev/disk/by-id/nvme-x`,
		`/bin/dd if=/dev/zero of=/dev/sdb`,
		`bash -c 'wipefs -a /dev/sda'`,
		`echo y | wipefs -a /dev/sda`,
		`echo $(sgdisk -Z /dev/sda)`,
		`env disko --mode format`,
		`timeout 5 parted /dev/sda`,
		`sudo nixos-install`,
		`/run/current-system/sw/bin/disko --mode format`,
	}
	for command in cases {
		if command == `sudo nixos-install` {
			expect_command(t, command, .Deny, guard.REASON_SUDO)
		} else {
			expect_command(t, command, .Deny, guard.REASON_DISK)
		}
	}
}

@(test)
allows_disk_writers_only_as_data :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		`dd if=/dev/sda of=/tmp/backup.img`,
		`dd if=/dev/zero of=image.img bs=1M count=1`,
		`ls /dev/sda`,
		`echo disko`,
		`echo mkfs.ext4 /dev/sda`,
		`bash -c 'echo wipefs -a /dev/sda'`,
		`grep mkfs tools/README.md`,
	}
	for command in cases {
		expect_command(t, command, .Allow)
	}
}

@(test)
denies_rm_recursive_force_on_hidden_target :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		`rm -rf "$DIR"`,
		`rm -rf $DIR`,
		`rm -r -f "$DIR"`,
		`rm -fr "$DIR"`,
		`rm -f -r $DIR`,
		`rm --recursive --force $DIR`,
		`rm -rf ${DIR}`,
		`rm -rf *`,
		`rm -rf build/*`,
		`rm -rf foo?.txt`,
		`rm -rf [ab]`,
		"rm -rf `pwd`/build",
		`rm -rf $(pwd)/build`,
		`rm -rf "$HOME/build"`,
		`bash -c 'rm -rf "$DIR"'`,
		`/bin/rm -rf $DIR`,
		`cd x && rm -rf $DIR`,
		`echo y | rm -rf $DIR`,
		`echo $(rm -rf $DIR)`,
		`env rm -rf $DIR`,
		`timeout 5 rm -rf $DIR`,
		`xargs rm -rf $DIR`,
	}
	for command in cases {
		expect_command(t, command, .Deny, guard.REASON_RM)
	}
}

@(test)
allows_safe_rm_and_quoted_data :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		`rm -rf build`,
		`rm -rf ./build`,
		`rm -rf /tmp/build`,
		`rm -r build`,
		`rm -f file`,
		`rm -rf`,
		`echo rm -rf "$DIR"`,
		`git commit -m "rm -rf $DIR"`,
	}
	for command in cases {
		expect_command(t, command, .Allow)
	}
}

@(test)
denies_writes_into_protected_directories :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		`echo x > ~/.ssh/authorized_keys`,
		`echo x >> ~/.claude/settings.json`,
		`echo x >| $HOME/.gemini/config/hooks.json`,
		`echo x > ${HOME}/.gemini/antigravity-cli/settings.json`,
		`echo x > /home/alice/.ssh/config`,
		`echo x 2> ~/.ssh/error.log`,
		`cat > ~/.claude/CLAUDE.md`,
		`tee ~/.ssh/authorized_keys`,
		`tee -a ~/.claude/settings.json`,
		`printf x | tee ~/.gemini/antigravity-cli/state.json`,
		`/usr/bin/tee ~/.ssh/a`,
		`cp file ~/.ssh/config`,
		`cp -t ~/.ssh file`,
		`mv file ~/.claude/x`,
		`install -m 644 x ~/.gemini/config/foo.json`,
		`install -d ~/.ssh/keys`,
		`ln -s target ~/.claude/CLAUDE.md`,
		`sed -i 's/a/b/' ~/.claude/settings.json`,
		`sed -i.bak 's/a/b/' ~/.ssh/config`,
		`sed --in-place 's/a/b/' ~/.gemini/antigravity-cli/settings.json`,
		`sed -i -e 's/a/b/' ~/.gemini/config/other.json`,
		`echo x > ~/.ssh/../.claude/settings.json`,
		`echo x > ~/.ssh/ümlaut`,
		`echo x >> ~/.gemini/config/hooks.json`,
		`bash -c 'echo x > ~/.ssh/authorized_keys'`,
		`/bin/cp x ~/.claude/y`,
		`echo x && tee ~/.ssh/a`,
		`echo $(echo x > ~/.ssh/a)`,
		"echo `echo x > ~/.ssh/a`",
		`env tee ~/.ssh/a`,
		`timeout 5 cp x ~/.claude/y`,
		`echo x > ~/.gemini/config/config.json`,
	}
	for command in cases {
		if command == `echo x > ~/.gemini/config/config.json` {
			expect_command(t, command, .Deny, guard.REASON_SECRET)
		} else {
			expect_command(t, command, .Deny, guard.REASON_WRITE)
		}
	}
}

@(test)
allows_reads_and_safe_writes :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		`cat ~/.ssh/config`,
		`cat /home/alice/.ssh/config`,
		`cp ~/.ssh/id_rsa /tmp/backup`,
		`sed 's/a/b/' ~/.ssh/config`,
		`echo x > /tmp/out`,
		`echo x 2>/dev/null`,
		`echo x > ~/.ssh_backup/file`,
		`echo x > ~/.gemini/config.json`,
		`cp x ~/.ssh_backup/y`,
		`cp x /tmp/y`,
		`mv /tmp/a /tmp/b`,
		`echo x > ~/.ssh/../backup`,
		`cat ~/.claude/settings.json`,
		`tee /tmp/out`,
		`sed -i 's/a/b/' /tmp/config`,
		`bash -c 'cat ~/.ssh/config'`,
		`echo "echo x > ~/.ssh/a"`,
	}
	for command in cases {
		expect_command(t, command, .Allow)
	}
}

@(test)
denies_naming_secret_config_files :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		`cat ~/.gemini/antigravity-cli/jetski_state.pbtxt`,
		`cat ~/.gemini/config/config.json`,
		`head $HOME/.gemini/antigravity-cli/jetski_state.pbtxt`,
		`cat ${HOME}/.gemini/config/config.json`,
		`cat /home/alice/.gemini/antigravity-cli/jetski_state.pbtxt`,
		`cat /home/alice/.gemini/config/config.json`,
		`grep x ~/.gemini/config/config.json`,
		`ls ~/.gemini/antigravity-cli/jetski_state.pbtxt`,
		`bash -c 'cat ~/.gemini/config/config.json'`,
		`sh -c 'cat ~/.gemini/antigravity-cli/jetski_state.pbtxt'`,
		`/bin/cat ~/.gemini/antigravity-cli/jetski_state.pbtxt`,
		`echo hi && cat ~/.gemini/config/config.json`,
		`echo $(cat ~/.gemini/antigravity-cli/jetski_state.pbtxt)`,
		"echo `cat ~/.gemini/config/config.json`",
		`env cat ~/.gemini/config/config.json`,
		`timeout 1 cat ~/.gemini/antigravity-cli/jetski_state.pbtxt`,
		`echo jetski_state.pbtxt`,
		`cat ~/.gemini/config/"config.json"`,
	}
	for command in cases {
		expect_command(t, command, .Deny, guard.REASON_SECRET)
	}
}

@(test)
allows_unrelated_gemini_files :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	cases := [?]string{
		`cat ~/.gemini/other.json`,
		`cat ~/.gemini/config/other.json`,
		`echo config.json`,
		`echo jetski_state`,
		`bash -c 'echo config.json'`,
	}
	for command in cases {
		expect_command(t, command, .Allow)
	}
}

@(test)
normalizes_paths_and_git_env_export :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	home := "/home/u"
	cases := [?]Case{
		{`echo x > /home/u/../u/.ssh/authorized_keys`, guard.REASON_WRITE},
		{`> /tmp/../home/u/.ssh/x`, guard.REASON_WRITE},
		{`> //home/u/.ssh/x`, guard.REASON_WRITE},
		{`mv ~/.ssh /tmp/gone`, guard.REASON_WRITE},
		{`cp -r /tmp/x/.ssh ~/`, guard.REASON_WRITE},
		{`ln -s ~/.ssh /tmp/s`, guard.REASON_WRITE},
	}
	expect_cases(t, cases[:], .Deny, "", home)
	export_cases := [?]string{
		`export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null; git commit -m x`,
		`declare -x GIT_CONFIG_KEY_0=core.hooksPath; git commit -m x`,
		`typeset GIT_CONFIG_PARAMETERS="'core.hooksPath=/tmp'"; git commit -m x`,
		`readonly GIT_CONFIG_KEY_0=core.hooksPath; git commit -m x`,
		`local GIT_CONFIG_KEY_0=core.hooksPath; git commit -m x`,
	}
	for command in export_cases {
		expect_command(t, command, .Deny, guard.REASON_HOOKS_PATH, "", home)
	}
}

@(test)
sees_through_builtin_and_shell_keywords :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	deny := [?]Case{
		{`builtin eval 'sudo id'`, guard.REASON_SUDO},
		{`builtin exec sudo id`, guard.REASON_SUDO},
		{`function f { sudo id; }`, guard.REASON_SUDO},
		{`coproc X { sudo id; }`, guard.REASON_SUDO},
		{`coproc sudo id`, guard.REASON_SUDO},
	}
	expect_cases(t, deny[:], .Deny)
	allow := [?]string{
		`builtin echo sudo`,
		`function f { echo hi; }`,
		`coproc echo sudo`,
	}
	for command in allow {
		expect_command(t, command, .Allow)
	}
}

@(test)
reads_sources_and_env_clusters_as_commands :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	deny := [?]Case{
		{`source <(echo sudo id)`, guard.REASON_SUDO},
		{`. /dev/stdin <<< 'sudo id'`, guard.REASON_SUDO},
		{". /dev/stdin <<EOF\nsudo id\nEOF", guard.REASON_SUDO},
		{`env -iS'sudo id'`, guard.REASON_SUDO},
		{`git rebase -x'sudo id' main`, guard.REASON_SUDO},
		{`git rebase --exec='sudo id' main`, guard.REASON_SUDO},
	}
	expect_cases(t, deny[:], .Deny)
	expect_command(t, `source <(echo 'git push')`, .Ask, guard.REASON_PUSH_ASK)
	allow := [?]string{
		`source script.sh`,
		`. ./env.sh`,
		`env -iS 'echo hi'`,
	}
	for command in allow {
		expect_command(t, command, .Allow)
	}
}

@(test)
judges_find_exec_and_git_holes :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	deny := [?]Case{
		{`find . -exec sudo id \;`, guard.REASON_SUDO},
		{`find . -execdir sudo id +`, guard.REASON_SUDO},
		{`find . -ok sudo id ';'`, guard.REASON_SUDO},
		{`find . -okdir sudo id +`, guard.REASON_SUDO},
		{`git -c core.fsmonitor='sudo id' status`, guard.REASON_SUDO},
		{`git -c core.sshCommand='sudo id' fetch`, guard.REASON_SUDO},
		{`git -c core.editor='sudo id' commit -m x`, guard.REASON_SUDO},
		{`git -c core.pager='sudo id' log`, guard.REASON_SUDO},
		{`git -c sequence.editor='sudo id' rebase -i HEAD~1`, guard.REASON_SUDO},
		{`git -c diff.external='sudo id' diff`, guard.REASON_SUDO},
		{`git -c credential.helper='!sudo id' fetch`, guard.REASON_SUDO},
		{`git -c alias.x='!sudo id' x`, guard.REASON_SUDO},
		{`git config core.pager 'sudo id'`, guard.REASON_SUDO},
		{`git submodule foreach 'sudo id'`, guard.REASON_SUDO},
		{`git submodule foreach --recursive 'git commit --no-verify -m x'`, guard.REASON_NO_VERIFY},
	}
	expect_cases(t, deny[:], .Deny)
	ask := [?]string{
		`find . -exec git push \;`,
		`git send-pack origin main`,
		`/usr/bin/git send-pack origin main`,
		`git subtree push --prefix=x origin main`,
		`git submodule foreach git push`,
		`git -c help.autocorrect=1 stauts`,
		`git -c help.autocorrect=immediate status`,
	}
	for command in ask {
		expect_command(t, command, .Ask, guard.REASON_PUSH_ASK)
	}
	denied_push := [?]string{
		`git send-pack origin main`,
		`git subtree push --prefix=x origin main`,
		`git -c help.autocorrect=1 stauts`,
	}
	for command in denied_push {
		expect_command(t, command, .Deny, guard.REASON_PUSH_DENY, ANTIGRAVITY)
	}
	allow := [?]string{
		`find . -name '*.md'`,
		`echo "find . -exec sudo id ;"`,
		`git -c core.pager=cat log`,
		`git -c alias.y='!echo ok' y`,
		`git -c help.autocorrect=0 status`,
		`git -c help.autocorrect=false status`,
		`git submodule status`,
		`git subtree split --prefix=x`,
		`git config core.pager cat`,
	}
	for command in allow {
		expect_command(t, command, .Allow)
	}
}

@(test)
denies_writes_to_git_config_and_hooks :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	deny := [?]Case{
		{`echo x > .git/config`, guard.REASON_WRITE},
		{`echo x > /repo/.git/config`, guard.REASON_WRITE},
		{`tee .git/config`, guard.REASON_WRITE},
		{`sed -i 's/a/b/' .git/config`, guard.REASON_WRITE},
		{`echo x > .git/hooks/pre-commit`, guard.REASON_WRITE},
		{`echo x > /repo/.git/hooks/pre-commit`, guard.REASON_WRITE},
		{`tee ~/.gitconfig`, guard.REASON_WRITE},
		{`echo x >> ~/.config/git/config`, guard.REASON_WRITE},
		{`sed -i 's/a/b/' ~/.gitconfig`, guard.REASON_WRITE},
		{`echo x > $HOME/.gitconfig`, guard.REASON_WRITE},
		{`echo x > /home/alice/.config/git/config`, guard.REASON_WRITE},
	}
	expect_cases(t, deny[:], .Deny)
	allow := [?]string{
		`cat .git/config`,
		`cat ~/.gitconfig`,
		`cat ~/.config/git/config`,
		`echo x > /tmp/gitconfig`,
	}
	for command in allow {
		expect_command(t, command, .Allow)
	}
}

// guard keeps the import used when a test file is filtered out of the build.
_ :: guard.Decision_Kind.Allow

@(test)
denies_privilege_escalation_beyond_sudo :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	deny := [?]string{
		`su`,
		`su root`,
		`su -`,
		`su -l root`,
		`su -c id`,
		`su -c 'sudo id'`,
		`/bin/su -c id`,
		`su --command id`,
		`pkexec id`,
		`/usr/bin/pkexec sh`,
		`run0 id`,
		`/usr/bin/run0 --unit=x id`,
		`machinectl shell`,
		`machinectl shell root@ /bin/sh`,
		`/usr/bin/machinectl shell root@`,
		`sudoedit /etc/hosts`,
		`/usr/bin/sudoedit ~/.ssh/config`,
		`bash -c 'su -c id'`,
		`echo hi && pkexec id`,
	}
	for command in deny {
		expect_command(t, command, .Deny, guard.REASON_SUDO)
	}
	allow := [?]string{
		`machinectl list`,
		`machinectl status`,
		`echo su`,
		`grep pkexec /etc/passwd`,
		`echo run0`,
		`cat sudoedit`,
	}
	for command in allow {
		expect_command(t, command, .Allow)
	}
}
