#!/usr/bin/env bash
# Tests for the git hooks in .githooks/: pre-commit runs the fast gate,
# commit-msg checks the message against the deny list, and pre-push checks
# every commit the push sends, then runs the full gate for a push to main and
# the fast gate plus one detached full gate per pushed branch tip otherwise.
# Each test builds a git repository in a temporary directory with copies of
# the hooks and the gate, core.hooksPath set to .githooks and a deny list of
# made-up values beside it. A fake nix stands in for the real one, a fake
# systemd-run records the detached gates it is asked to start and starts
# none, a fake systemctl says whether such a gate already runs, and a fake gh
# and ravnix-notify record any call and fail. The gate of a push to main
# runs scripts/gate-run.sh --local, whose worktrees and lock go under the
# test's XDG_CACHE_HOME. Run it with:
#
#   bash scripts/tests/githooks.test.sh

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
src="$(cd "$here/../.." && pwd)"
# shellcheck source=scripts/tests/lib.sh
. "$here/lib.sh"

zero=0000000000000000000000000000000000000000
export XDG_CACHE_HOME="$scratch/cache"
# The style check the fake nix "builds" for the gate's style step.
style_prog="$(style_check_program)"

# Set by new_repo for the test that is running.
repo=""
list=""
bin=""

new_repo() {
	local dir
	dir="$(mktemp -d -p "$scratch")"
	repo="$dir/repo"
	list="$dir/deny-list.txt"
	bin="$dir/bin"
	printf '%s\n' 'alice@example.org' '198.51.100.' >"$list"
	git init -q -b main "$repo"
	git -C "$repo" config user.name test
	git -C "$repo" config user.email test@example.invalid
	mkdir -p "$repo/scripts/lib" "$repo/.githooks"
	cp -p "$src/scripts/check.sh" "$src/scripts/check-public.sh" \
		"$src/scripts/gate-run.sh" "$repo/scripts/"
	cp -p "$src/scripts/lib/git-snapshot.sh" "$src/scripts/lib/flake-outputs.nix" \
		"$src/scripts/lib/check-drv.nix" "$repo/scripts/lib/"
	cp -p "$src/.githooks/pre-commit" "$src/.githooks/commit-msg" \
		"$src/.githooks/pre-push" "$repo/.githooks/"
	printf 'clean\n' >"$repo/a.md"
	git -C "$repo" add -A
	git -C "$repo" commit -qm init
	git -C "$repo" config core.hooksPath .githooks
	git -C "$repo" config ravnix.denyList "$list"
	# The full gate's flake step asks for the system, lists the checks (one,
	# named one), checks the other outputs, evaluates the check's
	# derivation and builds it; its
	# claude-code step builds the verifier and the download, reads the
	# version and runs the verifier. The fast gate's style step builds the
	# style check (style-build, from lib.sh). This nix answers with ones that
	# pass, so a test here sees the hooks and nothing of those steps.
	style_build_script "$bin" "$style_prog"
	write_script "$bin/nix" "printf '%s\n' \"\$*\" | tr '\n' ' ' >>'$bin/nix.log'; echo >>'$bin/nix.log'" \
		'case "$*" in' \
		"*' build '*'#check-style '*) exec '$bin/style-build' \"\$@\" ;;" \
		"*'config show system'*) echo x86_64-linux ;;" \
		"*' flake prefetch '*) printf '%s\n' \"\$PWD\" >>'$bin/prefetch.pwd'; echo '{\"storePath\":\"/nix/store/fake-source\"}' ;;" \
		"*' eval --raw --expr '*) printf /nix/store/fake-source ;;" \
		"*' eval '*' path:/nix/store/fake-source#.checks.x86_64-linux --apply '*) echo 'ok one' ;;" \
		"*' eval '*' path:/nix/store/fake-source#.checks.x86_64-linux.\"one\"'*) echo '/nix/store/fake-one.drv' ;;" \
		"*'build'*'.#claude-code-verify'*) echo '$bin/verify' ;;" \
		"*'build'*'.#claude-code.download'*) echo '$bin/download' ;;" \
		"*'eval'*'.#claude-code.version'*) printf '1.2.3' ;;" \
		'esac'
	# Records each unit it is asked for, one line of arguments each, and
	# starts nothing; systemd-run.status makes it fail with that status.
	write_script "$bin/systemd-run" \
		"printf '%s\n' \"\$*\" >>'$bin/systemd-run.log'" \
		"[[ ! -e '$bin/systemd-run.status' ]] || exit \"\$(cat '$bin/systemd-run.status')\""
	# Says a unit is active while systemctl.active exists.
	write_script "$bin/systemctl" \
		"printf '%s\n' \"\$*\" >>'$bin/systemctl.log'" \
		"[[ -e '$bin/systemctl.active' ]] || exit 3"
	write_script "$bin/gh" "printf '%s\n' \"\$*\" >>'$bin/gh.log'" 'exit 1'
	write_script "$bin/ravnix-notify" "printf '%s\n' \"\$*\" >>'$bin/notify.log'" 'exit 1'
	write_script "$bin/verify/bin/claude-code-verify" \
		"printf '%s\n' \"\$*\" >'$bin/verify.log'" "exit 0"
	: >"$bin/download"
}

in_repo() {
	cd "$repo" && env PATH="$bin:$PATH" "$@"
}
commit() {
	capture in_repo git commit "$@"
}
head_sha() {
	git -C "$repo" rev-parse HEAD
}
expect_head() {
	[[ "$(head_sha)" == "$1" ]] || {
		echo "  expected HEAD to stay at $1, it is $(head_sha)"
		return 1
	}
}

# Commits what is staged with the hooks switched off, as a commit made
# elsewhere or by a rebase would arrive.
commit_without_hooks() {
	git -C "$repo" config --unset core.hooksPath
	git -C "$repo" commit -q "$@"
	git -C "$repo" config core.hooksPath .githooks
}

# Writes $2 into $repo/$1 and stages it.
stage() {
	mkdir -p "$(dirname "$repo/$1")"
	printf '%s\n' "$2" >"$repo/$1"
	git -C "$repo" add -- "$1"
}

# Runs pre-push as git would for pushing $1 (a local sha) to a remote ref
# whose old value is $2, to the remote named $3 (origin by default).
pre_push() {
	local remote="${3:-origin}"
	capture in_repo .githooks/pre-push "$remote" "https://example.invalid/repo.git" \
		< <(printf 'refs/heads/main %s refs/heads/main %s\n' "$1" "$2")
}

# Runs pre-push as git would, with the lines $@ on stdin (<local ref>
# <local sha> <remote ref> <remote sha>), to the remote origin at push_url,
# in the environment push_env adds.
push_url="https://example.invalid/repo.git"
push_env=()
pre_push_lines() {
	capture in_repo env "${push_env[@]}" .githooks/pre-push origin "$push_url" \
		< <(printf '%s\n' "$@")
}

# The detached gates pre-push asked systemd-run for.
expect_units() {
	local n=0
	[[ ! -f "$bin/systemd-run.log" ]] || n="$(awk 'END { print NR }' "$bin/systemd-run.log")"
	[[ "$n" == "$1" ]] || {
		echo "  expected $1 detached gates, got $n: $(cat "$bin/systemd-run.log" 2>/dev/null)"
		return 1
	}
}
# A unit named for the commit $1 runs scripts/gate-run.sh on all of $1.
expect_unit_for() {
	local line
	line="$(grep -F -e "--unit ravnix-gate-${1:0:12} " "$bin/systemd-run.log" 2>/dev/null)" || {
		echo "  expected a unit ravnix-gate-${1:0:12}, got: $(cat "$bin/systemd-run.log" 2>/dev/null)"
		return 1
	}
	[[ "$line" == *"--user "* && "$line" == *"--collect "* &&
		"$line" == *" -- $repo/scripts/gate-run.sh $1" ]] || {
		echo "  expected a collected user unit that runs gate-run.sh $1, got: $line"
		return 1
	}
}
expect_unit_args() {
	[[ "$(cat "$bin/systemd-run.log" 2>/dev/null)" == *"$1"* ]] || {
		echo "  expected systemd-run to get '$1', got: $(cat "$bin/systemd-run.log" 2>/dev/null)"
		return 1
	}
}
expect_no_unit_args() {
	[[ "$(cat "$bin/systemd-run.log" 2>/dev/null)" != *"$1"* ]] || {
		echo "  expected systemd-run not to get '$1', got: $(cat "$bin/systemd-run.log")"
		return 1
	}
}

expect_full_gate() {
	[[ "$(cat "$bin/nix.log" 2>/dev/null)" == *' build '*'/nix/store/fake-one.drv^*'* ]] || {
		echo "  expected the full gate (the build of each check) to run"
		return 1
	}
	[[ -f "$bin/verify.log" ]] || {
		echo "  expected the full gate to verify the Claude Code download"
		return 1
	}
}
# The full gate did not run: nix ran for nothing but the fast gate's build
# of the style check.
expect_no_gate() {
	[[ ! -s "$bin/nix.log" ]] || ! rg -q -v -F '#check-style ' "$bin/nix.log" || {
		echo "  expected the full gate not to run, nix ran: $(cat "$bin/nix.log")"
		return 1
	}
}

the_hooks_are_executable() {
	local hook
	for hook in pre-commit commit-msg pre-push; do
		[[ -x "$src/.githooks/$hook" ]] || {
			echo "  .githooks/$hook is not executable, so git would skip it"
			return 1
		}
	done
}

# pre-commit.

a_clean_commit_goes_through() {
	new_repo
	stage b.md 'clean too'
	commit -m 'add b'
	expect_status 0
	expect_said "all 3 steps passed"
	expect_no_gate
}

a_commit_with_a_staged_leak_is_refused() {
	new_repo
	local before
	before="$(head_sha)"
	stage hosts.nix 'address = "198.51.100.7";'
	commit -m 'add hosts'
	expect_status 1
	expect_said "hosts.nix:1:deny-list.txt:2"
	expect_head "$before"
}

a_staged_leak_under_a_clean_work_tree_is_refused() {
	new_repo
	stage hosts.nix 'address = "198.51.100.7";'
	printf 'address = "192.0.2.1";\n' >"$repo/hosts.nix"
	commit -m 'add hosts'
	expect_status 1
	expect_said "hosts.nix:1:deny-list.txt:2"
}

commit_all_with_an_unstaged_leak_is_refused() {
	new_repo
	printf 'mail alice@example.org\n' >>"$repo/a.md"
	commit -a -m 'edit a'
	expect_status 1
	expect_said "a.md:2:deny-list.txt:1"
}

a_commit_of_named_paths_is_checked() {
	new_repo
	printf 'mail alice@example.org\n' >>"$repo/a.md"
	commit -m 'edit a' -- a.md
	expect_status 1
	expect_said "a.md:2:deny-list.txt:1"
}

without_a_deny_list_a_commit_goes_through_with_a_note() {
	new_repo
	git -C "$repo" config --unset ravnix.denyList
	stage hosts.nix '198.51.100.7'
	commit -m 'add hosts'
	expect_status 0
	expect_said "SKIPPED"
}

# commit-msg.

a_message_holding_an_entry_is_refused() {
	new_repo
	local before
	before="$(head_sha)"
	stage b.md 'clean'
	commit -m 'docs: write to Alice@Example.org'
	expect_status 1
	expect_said "message:1:deny-list.txt:1"
	expect_head "$before"
}

an_entry_in_the_message_body_is_refused() {
	new_repo
	stage b.md 'clean'
	commit -m 'docs: add b' -m 'Reachable at 198.51.100.7.'
	expect_status 1
	expect_said "message:3:deny-list.txt:2"
}

a_clean_message_goes_through() {
	new_repo
	stage b.md 'clean'
	commit -m 'docs: add b' -m 'Nothing personal.'
	expect_status 0
}

an_entry_below_the_scissors_line_is_ignored() {
	new_repo
	printf '%s\n' 'docs: remove the address' '' \
		'# ------------------------ >8 ------------------------' \
		'# Do not modify or remove the line above.' \
		'-address = "198.51.100.7";' >"$repo/msg"
	capture in_repo .githooks/commit-msg msg
	expect_status 0
}

an_entry_in_a_comment_above_the_scissors_line_is_refused() {
	new_repo
	printf '%s\n' 'docs: add b' '# alice@example.org' >"$repo/msg"
	capture in_repo .githooks/commit-msg msg
	expect_status 1
	expect_said "message:2:deny-list.txt:1"
}

cut='# ------------------------ >8 ------------------------'

a_cut_line_with_another_comment_character_is_not_a_cut() {
	new_repo
	printf '%s\n' 'docs: add b' '; ------------------------ >8 ------------------------' \
		'alice@example.org' >"$repo/msg"
	capture in_repo .githooks/commit-msg msg
	expect_status 1
	expect_said "message:3:deny-list.txt:1"
	# With ; as git's comment character, the same line is the cut line.
	git -C "$repo" config core.commentChar ';'
	capture in_repo .githooks/commit-msg msg
	expect_status 0
}

a_line_that_only_resembles_the_cut_line_is_not_a_cut() {
	new_repo
	local line
	for line in '# ----- >8 -----' "$cut trailing" " $cut" '## ------------------------ >8 ------------------------'; do
		printf '%s\n' 'docs: add b' "$line" 'alice@example.org' >"$repo/msg"
		capture in_repo .githooks/commit-msg msg
		[[ "$status" == 1 ]] || {
			echo "  cut at: $line"
			return 1
		}
	done
}

# Git keeps what follows a cut line in a message given with -F or -m, and
# commit-msg stops reading there; pre-push reads the whole message.
a_value_below_a_forged_cut_line_is_refused_at_the_push() {
	new_repo
	stage b.md 'clean'
	printf '%s\n' 'docs: add b' '' "$cut" 'mail alice@example.org' >"$repo/msg"
	commit -F msg
	expect_status 0
	local by_file
	by_file="$(head_sha)"
	[[ "$(git -C "$repo" log -1 --format=%B)" == *alice@example.org* ]] || {
		echo "  git did not keep the text below the cut line"
		return 1
	}
	stage c.md 'clean'
	commit -m 'docs: add c' -m "$cut" -m 'mail alice@example.org'
	expect_status 0
	local by_option
	by_option="$(head_sha)"
	pre_push "$by_option" "$zero"
	expect_status 1
	expect_said "messages/$by_file:4:deny-list.txt:1"
	expect_said "messages/$by_option:5:deny-list.txt:1"
	expect_no_gate
}

a_pushed_ref_name_holding_an_entry_is_refused() {
	new_repo
	capture in_repo .githooks/pre-push origin https://example.invalid/repo.git \
		< <(printf 'refs/heads/for-alice@example.org %s refs/heads/for-alice@example.org %s\n' \
			"$(head_sha)" "$zero")
	expect_status 1
	expect_said ":deny-list.txt:1"
	expect_no_gate
}

the_commit_msg_hook_without_a_deny_list_passes_with_a_note() {
	new_repo
	git -C "$repo" config --unset ravnix.denyList
	printf 'mail alice@example.org\n' >"$repo/msg"
	capture in_repo .githooks/commit-msg msg
	expect_status 0
	expect_said "SKIPPED"
}

the_commit_msg_hook_without_a_message_file_fails() {
	new_repo
	capture in_repo .githooks/commit-msg no-such-file
	expect_status 2
	capture in_repo .githooks/commit-msg
	expect_status 2
}

# pre-push.

a_clean_push_runs_the_full_gate() {
	new_repo
	pre_push "$(head_sha)" "$zero"
	expect_status 0
	expect_full_gate
}

a_pushed_commit_with_a_leak_is_refused() {
	new_repo
	stage hosts.nix 'address = "198.51.100.7";'
	commit_without_hooks -m 'add hosts'
	local leak
	leak="$(head_sha)"
	pre_push "$leak" "$zero"
	expect_status 1
	expect_said "commits/$leak/hosts.nix:1:deny-list.txt:2"
	expect_no_gate
}

a_leak_added_and_removed_within_the_push_is_refused() {
	new_repo
	stage hosts.nix 'address = "198.51.100.7";'
	commit_without_hooks -m 'add hosts'
	local leak
	leak="$(head_sha)"
	stage hosts.nix 'address = "192.0.2.1";'
	commit_without_hooks -m 'fix hosts'
	pre_push "$(head_sha)" "$zero"
	expect_status 1
	expect_said "commits/$leak/hosts.nix:1:deny-list.txt:2"
}

a_leak_in_a_pushed_message_is_refused() {
	new_repo
	stage b.md 'clean'
	commit_without_hooks -m 'docs: ask alice@example.org'
	local leak
	leak="$(head_sha)"
	pre_push "$leak" "$zero"
	expect_status 1
	expect_said "messages/$leak:1:deny-list.txt:1"
}

commits_the_remote_has_are_not_checked_again() {
	new_repo
	stage hosts.nix '198.51.100.7'
	commit_without_hooks -m 'add hosts'
	local leak
	leak="$(head_sha)"
	git -C "$repo" rm -q hosts.nix
	commit_without_hooks -m 'remove hosts'
	pre_push "$(head_sha)" "$leak"
	expect_status 0
	# A new branch: what refs/remotes/origin/ holds is not checked again.
	git -C "$repo" update-ref refs/remotes/origin/main "$leak"
	pre_push "$(head_sha)" "$zero"
	expect_status 0
}

an_unknown_remote_sha_falls_back_to_the_remote_tracking_refs() {
	new_repo
	stage hosts.nix '198.51.100.7'
	commit_without_hooks -m 'add hosts'
	pre_push "$(head_sha)" 1111111111111111111111111111111111111111
	expect_status 1
	expect_said "hosts.nix:1:deny-list.txt:2"
}

a_push_to_a_url_checks_the_whole_history() {
	new_repo
	stage hosts.nix '198.51.100.7'
	commit_without_hooks -m 'add hosts'
	git -C "$repo" update-ref refs/remotes/origin/main "$(head_sha)"
	stage b.md 'clean'
	commit_without_hooks -m 'add b'
	pre_push "$(head_sha)" "$zero" "https://example.invalid/other.git"
	expect_status 1
	expect_said "hosts.nix:1:deny-list.txt:2"
}

a_deletion_sends_nothing_to_check() {
	new_repo
	pre_push "$zero" "$(head_sha)"
	expect_status 0
	expect_full_gate
}

a_merge_resolution_that_adds_a_leak_is_refused() {
	new_repo
	git -C "$repo" switch -q -c topic
	stage a.md 'topic'
	commit_without_hooks -m 'topic'
	git -C "$repo" switch -q main
	stage a.md 'main'
	commit_without_hooks -m 'main'
	git -C "$repo" merge -q topic >/dev/null 2>&1 || true
	stage a.md 'resolved, mail alice@example.org'
	commit_without_hooks -m 'merge topic'
	local merge
	merge="$(head_sha)"
	pre_push "$merge" "$zero"
	expect_status 1
	expect_said "commits/$merge/a.md:1:deny-list.txt:1"
}

a_license_in_a_pushed_commit_passes() {
	new_repo
	stage LICENSE 'Copyright (C) 2026 Alice Example <alice@example.org>'
	commit_without_hooks -m 'add the license'
	pre_push "$(head_sha)" "$zero"
	expect_status 0
}

a_pushed_annotated_tag_with_a_leak_in_its_message_is_refused() {
	new_repo
	git -C "$repo" tag -a -m 'release for alice@example.org' v1
	local tag
	tag="$(git -C "$repo" rev-parse v1)"
	capture in_repo .githooks/pre-push origin https://example.invalid/repo.git \
		< <(printf 'refs/tags/v1 %s refs/tags/v1 %s\n' "$tag" "$zero")
	expect_status 1
	expect_said ":deny-list.txt:1"
}

without_a_deny_list_the_push_check_is_skipped_and_the_gate_runs() {
	new_repo
	git -C "$repo" config --unset ravnix.denyList
	stage hosts.nix '198.51.100.7'
	commit_without_hooks -m 'add hosts'
	pre_push "$(head_sha)" "$zero"
	expect_status 0
	expect_said "SKIPPED"
	expect_full_gate
}

pre_push_leaves_no_files_behind() {
	new_repo
	local tmp="$scratch/pre-push-tmp"
	mkdir -p "$tmp"
	capture in_repo env TMPDIR="$tmp" .githooks/pre-push origin https://example.invalid/repo.git \
		< <(printf 'refs/heads/main %s refs/heads/main %s\n' "$(head_sha)" "$zero")
	expect_status 0
	stage hosts.nix '198.51.100.7'
	commit_without_hooks -m 'add hosts'
	capture in_repo env TMPDIR="$tmp" .githooks/pre-push origin https://example.invalid/repo.git \
		< <(printf 'refs/heads/main %s refs/heads/main %s\n' "$(head_sha)" "$zero")
	expect_status 1
	[[ -z "$(find "$tmp" -mindepth 1 -print -quit)" ]] || {
		echo "  pre-push left files in its TMPDIR: $(ls -A "$tmp")"
		return 1
	}
}

a_failing_full_gate_fails_the_push() {
	new_repo
	# Every call fails but the style step's build, so the flake step does.
	write_script "$bin/nix" 'case "$*" in' \
		"*' build '*'#check-style '*) exec '$bin/style-build' \"\$@\" ;;" \
		'esac' 'exit 4'
	pre_push "$(head_sha)" "$zero"
	expect_status 4
	expect_said "flake failed (exit 4)"
}

# A push to main runs the full gate before it goes out, whatever else it
# pushes, and starts no detached gate (Review Focus 3).

a_push_to_main_runs_the_full_gate_and_starts_no_detached_gate() {
	new_repo
	local sha
	sha="$(head_sha)"
	pre_push_lines "refs/heads/main $sha refs/heads/main $zero"
	expect_status 0
	expect_full_gate
	expect_units 0
}

a_push_of_main_and_a_branch_runs_only_the_full_gate() {
	new_repo
	local sha
	sha="$(head_sha)"
	stage b.md 'on topic'
	commit_without_hooks -m 'add b'
	local topic
	topic="$(head_sha)"
	pre_push_lines "refs/heads/topic $topic refs/heads/topic $zero" \
		"refs/heads/main $sha refs/heads/main $zero"
	expect_status 0
	expect_full_gate
	expect_units 0
	# The branch gets no detached gate, and the hook says so and how to run it.
	[[ "$out" == *"refs/heads/topic"*"no detached gate"*"scripts/gate-run.sh $topic"* ]] || {
		echo "  expected the hook to say topic gets no detached gate, got: $out"
		return 1
	}
	[[ "$out" != *"refs/heads/main"*"no detached gate"* ]] || {
		echo "  the hook named main as a branch without a detached gate: $out"
		return 1
	}
}

another_local_branch_pushed_to_main_runs_the_full_gate() {
	new_repo
	pre_push_lines "refs/heads/topic $(head_sha) refs/heads/main $zero"
	expect_status 0
	expect_full_gate
	expect_units 0
}

# systemd-run's default Type=simple reports a unit started before its
# program runs, so an exec that fails would still read as started.
the_detached_gate_is_started_as_type_exec() {
	new_repo
	local sha
	sha="$(head_sha)"
	pre_push_lines "refs/heads/topic $sha refs/heads/topic $zero"
	expect_status 0
	expect_units 1
	expect_unit_args "--property=Type=exec "
}

a_failing_full_gate_on_main_starts_no_detached_gate() {
	new_repo
	write_script "$bin/nix" 'case "$*" in' \
		"*' build '*'#check-style '*) exec '$bin/style-build' \"\$@\" ;;" \
		'esac' 'exit 4'
	pre_push_lines "refs/heads/main $(head_sha) refs/heads/main $zero"
	expect_status 4
	expect_units 0
}

# A branch push runs the fast gate and starts the full gate detached.

a_branch_push_runs_the_fast_gate_and_starts_one_detached_gate() {
	new_repo
	local sha
	sha="$(head_sha)"
	pre_push_lines "refs/heads/topic $sha refs/heads/topic $zero"
	expect_status 0
	expect_said "all 3 steps passed"
	expect_no_gate
	expect_units 1
	expect_unit_for "$sha"
	expect_said "ravnix-gate-${sha:0:12}"
	expect_said "journalctl --user -fu ravnix-gate-${sha:0:12}"
}

each_pushed_branch_tip_gets_its_own_detached_gate() {
	new_repo
	local first second
	first="$(head_sha)"
	stage b.md 'on other'
	commit_without_hooks -m 'add b'
	second="$(head_sha)"
	# Two branches at one commit share its gate: a status is per commit.
	pre_push_lines "refs/heads/topic $first refs/heads/topic $zero" \
		"refs/heads/other $second refs/heads/other $zero" \
		"refs/heads/same $first refs/heads/same $zero"
	expect_status 0
	expect_no_gate
	expect_units 2
	expect_unit_for "$first"
	expect_unit_for "$second"
}

a_deleted_branch_starts_no_gate() {
	new_repo
	pre_push_lines "(delete) $zero refs/heads/topic $(head_sha)"
	expect_status 0
	expect_no_gate
	expect_units 0
}

a_deleted_branch_beside_a_pushed_one_starts_one_gate() {
	new_repo
	local sha
	sha="$(head_sha)"
	pre_push_lines "(delete) $zero refs/heads/old $sha" \
		"refs/heads/topic $sha refs/heads/topic $zero"
	expect_status 0
	expect_units 1
	expect_unit_for "$sha"
}

a_pushed_tag_starts_no_detached_gate() {
	new_repo
	git -C "$repo" tag v1
	pre_push_lines "refs/tags/v1 $(head_sha) refs/tags/v1 $zero"
	expect_status 0
	expect_no_gate
	expect_units 0
}

a_failing_fast_gate_starts_no_detached_gate() {
	new_repo
	printf '3\n' >"$bin/style.status"
	pre_push_lines "refs/heads/topic $(head_sha) refs/heads/topic $zero"
	expect_status 3
	expect_said "style failed"
	expect_units 0
}

a_leak_in_a_branch_push_starts_no_gate() {
	new_repo
	stage hosts.nix 'address = "198.51.100.7";'
	commit_without_hooks -m 'add hosts'
	pre_push_lines "refs/heads/topic $(head_sha) refs/heads/topic $zero"
	expect_status 1
	expect_no_gate
	expect_units 0
}

without_a_deny_list_a_branch_push_runs_fast_and_starts_its_gate() {
	new_repo
	git -C "$repo" config --unset ravnix.denyList
	pre_push_lines "refs/heads/topic $(head_sha) refs/heads/topic $zero"
	expect_status 0
	expect_said "SKIPPED"
	expect_no_gate
	expect_units 1
}

# The unit gets the push's PATH and the gate's settings, and never a token:
# gh reads its own from its config (lead ruling, 2026-12-11).
the_detached_gate_gets_the_gate_settings_and_no_token() {
	new_repo
	push_env=(GH_TOKEN=tok-secret GITHUB_TOKEN=tok-secret RAVNIX_CHECK_JOBS=4)
	pre_push_lines "refs/heads/topic $(head_sha) refs/heads/topic $zero"
	expect_status 0
	expect_units 1
	expect_unit_args "--setenv=PATH "
	expect_unit_args "--setenv=RAVNIX_CHECK_JOBS "
	expect_no_unit_args "TOKEN"
	expect_no_unit_args "tok-secret"
	expect_no_unit_args "RAVNIX_CHECK_REMOTE"
}

the_detached_gate_posts_to_the_github_repository_pushed_to() {
	local url
	for url in git@github.com:owner/repo.git https://github.com/owner/repo \
		https://github.com/owner/repo.git/ ssh://git@github.com/owner/repo.git; do
		new_repo
		push_url="$url"
		pre_push_lines "refs/heads/topic $(head_sha) refs/heads/topic $zero"
		expect_status 0
		expect_unit_args "--setenv=RAVNIX_GATE_REPO=owner/repo "
	done
	# Elsewhere gate-run.sh asks gh, which reads the checkout's remotes.
	new_repo
	push_url=https://example.invalid/repo.git
	pre_push_lines "refs/heads/topic $(head_sha) refs/heads/topic $zero"
	expect_status 0
	expect_units 1
	expect_no_unit_args "RAVNIX_GATE_REPO"
}

a_detached_gate_that_cannot_start_is_reported_and_the_push_goes_on() {
	new_repo
	local sha
	sha="$(head_sha)"
	printf '1\n' >"$bin/systemd-run.status"
	pre_push_lines "refs/heads/topic $sha refs/heads/topic $zero"
	expect_status 0
	expect_err "did not start"
	expect_err "scripts/gate-run.sh $sha"
}

# Fix round 1, item 2: the full gate of a push to main runs on the pushed
# commit in a clean worktree, under the lock the detached gates share, and
# posts nothing to GitHub.
a_push_to_main_gates_the_pushed_commit_under_the_lock() {
	new_repo
	local sha fd pid rc=0 out_file="$scratch/main-push.out"
	sha="$(head_sha)"
	stage b.md 'moved on'
	commit_without_hooks -m 'moved on'
	printf 'dirty\n' >"$repo/a.md"
	mkdir -p "$XDG_CACHE_HOME/ravnix/gate"
	exec {fd}>>"$XDG_CACHE_HOME/ravnix/gate/lock"
	flock "$fd"
	(cd "$repo" && env PATH="$bin:$PATH" .githooks/pre-push origin "$push_url" \
		< <(printf 'refs/heads/main %s refs/heads/main %s\n' "$sha" "$zero")) \
		>"$out_file" 2>&1 {fd}>&- &
	pid=$!
	local end=$((SECONDS + 20))
	until grep -qF waits "$out_file"; do
		((SECONDS < end)) || {
			exec {fd}>&-
			echo "  the gate did not wait for the lock: $(cat "$out_file")"
			return 1
		}
		sleep 0.05
	done
	sleep 0.3
	if [[ -e "$bin/prefetch.pwd" ]]; then
		exec {fd}>&-
		echo "  the full gate ran while another gate held the lock"
		return 1
	fi
	exec {fd}>&-
	wait "$pid" || rc=$?
	[[ "$rc" == 0 ]] || {
		echo "  the push exited $rc: $(cat "$out_file")"
		return 1
	}
	expect_full_gate
	[[ "$(sort -u "$bin/prefetch.pwd")" == "$XDG_CACHE_HOME/ravnix/gate/$sha" ]] || {
		echo "  expected the gate in the worktree of $sha, it ran in: $(cat "$bin/prefetch.pwd")"
		return 1
	}
	[[ ! -e "$bin/gh.log" && ! -e "$bin/notify.log" ]] || {
		echo "  the gate of a push to main called gh or ravnix-notify: $(cat "$bin/gh.log" "$bin/notify.log" 2>/dev/null)"
		return 1
	}
	expect_units 0
	[[ ! -e "$XDG_CACHE_HOME/ravnix/gate/$sha" ]] || {
		echo "  the gate's worktree is still there"
		return 1
	}
}

# Fix round 1, item 4: the same commit pushed again while its gate runs.
a_gate_that_already_runs_is_not_started_again() {
	new_repo
	local sha
	sha="$(head_sha)"
	: >"$bin/systemctl.active"
	pre_push_lines "refs/heads/topic $sha refs/heads/topic $zero"
	expect_status 0
	expect_units 0
	expect_said "already runs"
	expect_said "journalctl --user -fu ravnix-gate-${sha:0:12}"
	expect_no_err "did not start"
	[[ "$(cat "$bin/systemctl.log")" == *"--user is-active --quiet ravnix-gate-${sha:0:12}"* ]] || {
		echo "  expected systemctl to be asked about ravnix-gate-${sha:0:12}: $(cat "$bin/systemctl.log")"
		return 1
	}
}

tests=(
	the_hooks_are_executable
	a_clean_commit_goes_through
	a_commit_with_a_staged_leak_is_refused
	a_staged_leak_under_a_clean_work_tree_is_refused
	commit_all_with_an_unstaged_leak_is_refused
	a_commit_of_named_paths_is_checked
	without_a_deny_list_a_commit_goes_through_with_a_note
	a_message_holding_an_entry_is_refused
	an_entry_in_the_message_body_is_refused
	a_clean_message_goes_through
	an_entry_below_the_scissors_line_is_ignored
	an_entry_in_a_comment_above_the_scissors_line_is_refused
	a_cut_line_with_another_comment_character_is_not_a_cut
	a_line_that_only_resembles_the_cut_line_is_not_a_cut
	a_value_below_a_forged_cut_line_is_refused_at_the_push
	a_pushed_ref_name_holding_an_entry_is_refused
	the_commit_msg_hook_without_a_deny_list_passes_with_a_note
	the_commit_msg_hook_without_a_message_file_fails
	a_clean_push_runs_the_full_gate
	a_pushed_commit_with_a_leak_is_refused
	a_leak_added_and_removed_within_the_push_is_refused
	a_leak_in_a_pushed_message_is_refused
	commits_the_remote_has_are_not_checked_again
	an_unknown_remote_sha_falls_back_to_the_remote_tracking_refs
	a_push_to_a_url_checks_the_whole_history
	a_deletion_sends_nothing_to_check
	a_merge_resolution_that_adds_a_leak_is_refused
	a_license_in_a_pushed_commit_passes
	a_pushed_annotated_tag_with_a_leak_in_its_message_is_refused
	without_a_deny_list_the_push_check_is_skipped_and_the_gate_runs
	pre_push_leaves_no_files_behind
	a_failing_full_gate_fails_the_push
	a_push_to_main_runs_the_full_gate_and_starts_no_detached_gate
	a_push_of_main_and_a_branch_runs_only_the_full_gate
	another_local_branch_pushed_to_main_runs_the_full_gate
	a_failing_full_gate_on_main_starts_no_detached_gate
	the_detached_gate_is_started_as_type_exec
	a_branch_push_runs_the_fast_gate_and_starts_one_detached_gate
	each_pushed_branch_tip_gets_its_own_detached_gate
	a_deleted_branch_starts_no_gate
	a_deleted_branch_beside_a_pushed_one_starts_one_gate
	a_pushed_tag_starts_no_detached_gate
	a_failing_fast_gate_starts_no_detached_gate
	a_leak_in_a_branch_push_starts_no_gate
	without_a_deny_list_a_branch_push_runs_fast_and_starts_its_gate
	the_detached_gate_gets_the_gate_settings_and_no_token
	the_detached_gate_posts_to_the_github_repository_pushed_to
	a_detached_gate_that_cannot_start_is_reported_and_the_push_goes_on
	a_push_to_main_gates_the_pushed_commit_under_the_lock
	a_gate_that_already_runs_is_not_started_again
)

run_tests "${tests[@]}"
