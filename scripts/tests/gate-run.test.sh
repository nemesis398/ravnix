#!/usr/bin/env bash
# Tests for scripts/gate-run.sh, the full gate of one pushed commit, which
# pre-push starts detached. Each test builds a git repository in a temporary
# directory that holds gate-run.sh and a fake scripts/check.sh, committed, so
# the gate that runs is the commit's own. The fake gate records where and on
# what it ran, and the files in $ctl decide how it ends. A fake gh and a fake
# ravnix-notify record what they are asked to post; a fake systemd-run and a
# fake nix fail, so nothing here reaches GitHub, Matrix, systemd or nix. A
# fake sleep (RAVNIX_GATE_SLEEP) records each pause and returns at once. Run
# it with:
#
#   bash scripts/tests/gate-run.test.sh

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
src="$(cd "$here/../.." && pwd)"
# shellcheck source=scripts/tests/lib.sh
. "$here/lib.sh"

# Set by new_repo for the test that is running.
repo=""
bin=""
ctl=""
cache=""

# The fake gate. It logs "start SHA DIR [ARGS]" and "end SHA" to gate.log,
# its pid to gate.pid, a.md as it found it to seen-a.md, and the worktree's
# branch, status and files to seen-tree; it marks overlap when another fake
# gate runs at the same time. While hold exists it waits (30 s at most).
# With fail present it prints fail-output to stderr and exits with fail's
# number.
fake_gate() {
	# shellcheck disable=SC2016 # the fake gate's code, for its own shell
	write_script "$repo/scripts/check.sh" "c='$ctl'" \
		'sha="$(git rev-parse HEAD)"
printf "start %s %s [%s]\n" "$sha" "$PWD" "$*" >>"$c/gate.log"
echo $$ >"$c/gate.pid"
printf "%s\n" "${RAVNIX_GATE_LOCK_HELD-unset}" >"$c/lock-held"
[[ ! -e /proc/$$/fd/9 ]] || : >"$c/fd9-gate"
[[ ! -e "$c/running" ]] || : >"$c/overlap"
: >"$c/running"
cp a.md "$c/seen-a.md"
{ git symbolic-ref -q HEAD || echo detached; git status --porcelain; LC_ALL=C ls -A; } >"$c/seen-tree"
end=$((SECONDS + 30))
while [[ -e "$c/hold" ]] && ((SECONDS < end)); do sleep 0.05; done
rm -f "$c/running"
[[ ! -e "$c/progress-output" ]] || cat "$c/progress-output"
printf "end %s\n" "$sha" >>"$c/gate.log"
if [[ -e "$c/fail" ]]; then
	[[ ! -e "$c/fail-output" ]] || cat "$c/fail-output" >&2
	exit "$(cat "$c/fail")"
fi
echo "check.sh: all 5 steps passed"'
}

new_repo() {
	local dir
	dir="$(mktemp -d -p "$scratch")"
	repo="$dir/repo"
	bin="$dir/bin"
	ctl="$dir/ctl"
	cache="$dir/cache"
	mkdir -p "$ctl"
	git init -q -b main "$repo"
	git -C "$repo" config user.name test
	git -C "$repo" config user.email test@example.invalid
	mkdir -p "$repo/scripts"
	cp -p "$src/scripts/gate-run.sh" "$repo/scripts/"
	fake_gate
	printf 'committed\n' >"$repo/a.md"
	git -C "$repo" add -A
	git -C "$repo" commit -qm 'the commit under test'
	# One line per status: SHA|STATE|CONTEXT|REPO|DESCRIPTION. It counts its
	# calls in gh.count and fails each call whose number gh-fail-calls lists,
	# as gh does for a commit GitHub does not have yet. A commit is found
	# (repos/R/commits/SHA, logged to lookups) unless gh-no-commit exists; a
	# status post fails as gh does without a network while gh-post-fail
	# exists. A call that inherited the gate's lock marks fd9-gh.
	# shellcheck disable=SC2016 # the fake's code, for its own shell
	write_script "$bin/gh" "c='$ctl'" \
		'printf "%s\n" "$*" >>"$c/gh.log"
n=$(($(cat "$c/gh.count" 2>/dev/null || echo 0) + 1))
echo "$n" >"$c/gh.count"
[[ ! -e /proc/$$/fd/9 ]] || : >"$c/fd9-gh"
if [[ -f "$c/gh-fail-calls" ]] && grep -qx "$n" "$c/gh-fail-calls"; then
	echo "gh: No commit found for SHA (HTTP 422)" >&2
	exit 1
fi
sha="" state="" context="" desc="" slug="" kind=""
for a; do
	case "$a" in
	repos/*/commits/*) kind=commit sha="${a##*/}" ;;
	repos/*/statuses/*) kind=status sha="${a##*/}" slug="${a#repos/}" slug="${slug%/statuses/*}" ;;
	state=*) state="${a#state=}" ;;
	context=*) context="${a#context=}" ;;
	description=*) desc="${a#description=}" ;;
	esac
done
if [[ "$kind" == commit ]]; then
	[[ ! -e "$c/gh-no-commit" ]] || { echo "gh: No commit found for SHA: $sha (HTTP 422)" >&2; exit 1; }
	printf "%s\n" "$sha" >>"$c/lookups"
	exit 0
fi
[[ "$kind" == status ]] || { echo "the fake gh knows no $*" >&2; exit 64; }
[[ ! -e "$c/gh-post-fail" ]] || { echo "error connecting to api.github.com" >&2; exit 1; }
printf "%s|%s|%s|%s|%s\n" "$sha" "$state" "$context" "$slug" "$desc" >>"$c/statuses"
printf "%s\n" "$PWD" >>"$c/gh.pwd"'
	# shellcheck disable=SC2016 # the fake's code, for its own shell
	write_script "$bin/ravnix-notify" "c='$ctl'" \
		'printf "%s\n" "$*" >>"$c/notify.log"
[[ ! -e /proc/$$/fd/9 ]] || : >"$c/fd9-notify"
[[ ! -e "$c/notify-fail" ]] || exit 78'
	# Logs each pause it is asked for and returns at once; with slow-sleep
	# present it sleeps for real (30 s at most).
	# shellcheck disable=SC2016 # the fake's code, for its own shell
	write_script "$bin/fake-sleep" "c='$ctl'" \
		'printf "%s\n" "$1" >>"$c/sleeps"
[[ ! -e "$c/slow-sleep" ]] || exec sleep 30'
	write_script "$bin/systemd-run" "echo 'gate-run.sh called systemd-run' >&2" 'exit 99'
	write_script "$bin/nix" "echo 'the fake gate calls no nix' >&2" 'exit 99'
}

head_sha() {
	git -C "$repo" rev-parse HEAD
}
next_commit() {
	printf '%s\n' "$1" >"$repo/a.md"
	git -C "$repo" commit -qam "$1"
}

# Runs gate-run.sh from outside the checkout, as a systemd unit does.
gate_run() {
	capture env -C "$scratch" PATH="$bin:$PATH" XDG_CACHE_HOME="$cache" \
		RAVNIX_GATE_SLEEP="$bin/fake-sleep" "$repo/scripts/gate-run.sh" "$@" 9>&-
}
# The same in the background, its output in $ctl/out-NAME and its pid in
# bg_pid (not printed, so it stays a child of the test that waits for it).
bg_pid=""
gate_run_bg() {
	local name="$1"
	shift
	env -C "$scratch" PATH="$bin:$PATH" XDG_CACHE_HOME="$cache" \
		RAVNIX_GATE_SLEEP="$bin/fake-sleep" "$repo/scripts/gate-run.sh" "$@" \
		>"$ctl/out-$name" 2>&1 9>&- &
	bg_pid=$!
}

wait_for() {
	local end=$((SECONDS + 20))
	until [[ -f "$1" ]] && grep -qF -e "$2" "$1"; do
		((SECONDS < end)) || {
			echo "  timed out waiting for '$2' in $1: $(cat "$1" 2>/dev/null)"
			return 1
		}
		sleep 0.05
	done
}

# The states posted for the commit $1, in order, each followed by a blank.
states_of() {
	[[ ! -f "$ctl/statuses" ]] ||
		awk -F'|' -v s="$1" '$1 == s { printf "%s ", $2 }' "$ctl/statuses"
}
expect_states() {
	[[ "$(states_of "$1")" == "$2" ]] || {
		echo "  expected the states '$2' for $1, got '$(states_of "$1")'"
		echo "  statuses: $(cat "$ctl/statuses" 2>/dev/null)"
		return 1
	}
}
# The description of the last status $2 posted for $1.
desc_of() {
	awk -F'|' -v s="$1" -v t="$2" '$1 == s && $2 == t { d = $0; sub(/^([^|]*\|){4}/, "", d) } END { print d }' \
		"$ctl/statuses"
}
expect_desc() {
	local d
	d="$(desc_of "$1" "$2")"
	[[ "$d" == *"$3"* ]] || {
		echo "  expected the $2 description of $1 to contain '$3', got '$d'"
		return 1
	}
}
expect_no_status() {
	[[ ! -s "$ctl/statuses" ]] || {
		echo "  expected no status, got: $(cat "$ctl/statuses")"
		return 1
	}
}
expect_notified_once() {
	local n=0
	[[ ! -f "$ctl/notify.log" ]] || n="$(awk 'END { print NR }' "$ctl/notify.log")"
	[[ "$n" == 1 ]] || {
		echo "  expected one Matrix message, got $n: $(cat "$ctl/notify.log" 2>/dev/null)"
		return 1
	}
	local s
	for s in "--topic builds" "$@"; do
		[[ "$(cat "$ctl/notify.log")" == *"$s"* ]] || {
			echo "  expected the Matrix message to contain '$s', got: $(cat "$ctl/notify.log")"
			return 1
		}
	done
}
# The gate's worktree is gone, from the disk and from git's list.
expect_worktree_removed() {
	[[ ! -e "$cache/ravnix/gate/$1" ]] || {
		echo "  the worktree $cache/ravnix/gate/$1 is still there"
		return 1
	}
	[[ "$(git -C "$repo" worktree list --porcelain | grep -c '^worktree ')" == 1 ]] || {
		echo "  git still lists a gate worktree: $(git -C "$repo" worktree list)"
		return 1
	}
	[[ ! -e "$cache/ravnix/gate/$1.log" ]] || {
		echo "  the gate's log $cache/ravnix/gate/$1.log is still there"
		return 1
	}
}

a_passing_gate_posts_pending_then_success() {
	new_repo
	local sha
	sha="$(head_sha)"
	gate_run "$sha"
	expect_status 0
	expect_states "$sha" "pending pending success "
	[[ -z "$(awk -F'|' '$3 != "ravnix/gate"' "$ctl/statuses")" ]] || {
		echo "  a status went to another context: $(cat "$ctl/statuses")"
		return 1
	}
	[[ "$(cat "$ctl/gh.log")" == *"api --method POST repos/"* ]] || {
		echo "  expected POSTs to the statuses API, got: $(cat "$ctl/gh.log")"
		return 1
	}
	expect_desc "$sha" success "passed in "
	# A pending status that never ends says how to rerun the gate.
	expect_desc "$sha" pending "scripts/gate-run.sh ${sha:0:12}"
	expect_desc "$sha" pending "running since"
	[[ "$(cat "$ctl/lookups")" == "$sha" ]] || {
		echo "  expected one look for $sha on GitHub before the first status, got: $(cat "$ctl/lookups")"
		return 1
	}
	[[ ! -e "$ctl/sleeps" ]] || {
		echo "  a gate whose commit and statuses went through paused: $(cat "$ctl/sleeps")"
		return 1
	}
	expect_notified_once "passed" "${sha:0:12}"
	# The full gate, not the fast one.
	[[ "$(cat "$ctl/gate.log")" == "start $sha $cache/ravnix/gate/$sha []"*"end $sha" ]] || {
		echo "  expected the full gate in the cache's worktree, got: $(cat "$ctl/gate.log")"
		return 1
	}
	expect_worktree_removed "$sha"
}

a_failing_gate_posts_failure_naming_the_failed_checks() {
	new_repo
	local sha
	sha="$(head_sha)"
	printf '%s\n' 'flake: building' 'check.sh: 2 of 9 checks failed:' '  vm-login (exit 1)' \
		'  tool-bench (exit 100)' '' 'check.sh: flake failed (exit 1)' >"$ctl/fail-output"
	printf '1\n' >"$ctl/fail"
	gate_run "$sha"
	expect_status 1
	expect_states "$sha" "pending pending failure "
	expect_desc "$sha" failure "failed in "
	expect_desc "$sha" failure "flake: vm-login, tool-bench"
	expect_notified_once "failed" "${sha:0:12}" "vm-login, tool-bench"
	expect_worktree_removed "$sha"
}

progress_lines_are_not_failures() {
	new_repo
	local sha plain with
	sha="$(head_sha)"
	printf '%s\n' 'flake: building' 'check.sh: 2 of 9 checks failed:' '  vm-login (exit 1)' \
		'  tool-bench (exit 100)' '' 'check.sh: flake failed (exit 1)' >"$ctl/fail-output"
	printf '1\n' >"$ctl/fail"
	gate_run "$sha"
	plain="$(desc_of "$sha" failure)"
	printf '%s\n' 'check.sh: progress 0 of 9, running vm-login tool-bench' 'check.sh: progress 8 of 9' \
		'check.sh: progress 9 of 9' >"$ctl/progress-output"
	gate_run "$sha"
	with="$(desc_of "$sha" failure)"
	expect_status 1
	[[ "$plain" == *"flake: vm-login, tool-bench"* && "${plain#*flake: }" == "${with#*flake: }" ]] || {
		printf '  expected the same description with progress lines:\n  %s\n  %s\n' "$plain" "$with"
		return 1
	}
}

a_failed_step_without_checks_is_named() {
	new_repo
	local sha
	sha="$(head_sha)"
	printf '%s\n' '' 'check.sh: style failed (exit 3)' >"$ctl/fail-output"
	printf '3\n' >"$ctl/fail"
	gate_run "$sha"
	expect_status 3
	expect_states "$sha" "pending pending failure "
	expect_desc "$sha" failure ": style"
	# A gate that says nothing of what failed still says how it ended.
	new_repo
	sha="$(head_sha)"
	printf '5\n' >"$ctl/fail"
	gate_run "$sha"
	expect_status 5
	expect_desc "$sha" failure "exit 5"
}

the_description_fits_in_140_characters() {
	new_repo
	local sha i
	sha="$(head_sha)"
	{
		echo 'check.sh: 30 of 200 checks failed:'
		for i in $(seq 10 39); do echo "  nixos-test-something-rather-long-$i (exit 1)"; done
		echo 'check.sh: flake failed (exit 1)'
	} >"$ctl/fail-output"
	printf '1\n' >"$ctl/fail"
	gate_run "$sha"
	expect_status 1
	local d
	d="$(desc_of "$sha" failure)"
	((${#d} <= 140)) || {
		echo "  the description has ${#d} characters: $d"
		return 1
	}
	[[ "$d" == "failed in "*"nixos-test-something-rather-long-10"*... ]] || {
		echo "  expected a cut description that starts with the first check, got: $d"
		return 1
	}
	((${#d} >= 130)) || {
		echo "  expected the description cut near 140, not at ${#d}: $d"
		return 1
	}
	(($(desc_of "$sha" pending | wc -m) <= 141)) || {
		echo "  the pending description is too long: $(desc_of "$sha" pending)"
		return 1
	}
}

# Review Focus 1: the gate checks the pushed commit and nothing else, never
# the working tree that may have moved on or holds uncommitted changes.
the_gate_runs_on_the_pushed_commit_in_a_clean_worktree() {
	new_repo
	local pushed now
	pushed="$(head_sha)"
	next_commit 'moved on'
	now="$(head_sha)"
	printf 'dirty\n' >"$repo/a.md"
	printf 'staged\n' >"$repo/b.md"
	git -C "$repo" add b.md
	printf 'new\n' >"$repo/untracked.md"
	gate_run "$pushed"
	expect_status 0
	[[ "$(cat "$ctl/gate.log")" == "start $pushed $cache/ravnix/gate/$pushed "* ]] || {
		echo "  expected the gate on $pushed in its own worktree, got: $(cat "$ctl/gate.log")"
		return 1
	}
	[[ "$(cat "$ctl/seen-a.md")" == committed ]] || {
		echo "  the gate saw a.md as: $(cat "$ctl/seen-a.md")"
		return 1
	}
	[[ "$(cat "$ctl/seen-tree")" == "detached"$'\n'.git$'\n'a.md$'\n'scripts ]] || {
		echo "  expected a clean detached worktree of the commit, got: $(cat "$ctl/seen-tree")"
		return 1
	}
	expect_states "$pushed" "pending pending success "
	expect_states "$now" ""
	# The user's work is as it was.
	[[ "$(head_sha)" == "$now" && "$(cat "$repo/a.md")" == dirty && -e "$repo/untracked.md" ]] || {
		echo "  the gate changed the working tree"
		return 1
	}
	[[ "$(git -C "$repo" diff --cached --name-only)" == b.md ]] || {
		echo "  the gate changed the index"
		return 1
	}
	expect_worktree_removed "$pushed"
}

# Review Focus 2: a second gate waits for the first, so two never share the
# RAM, and each posts for its own commit only.
a_second_gate_waits_for_the_first() {
	new_repo
	local a b pid_a pid_b rc_a=0 rc_b=0
	a="$(head_sha)"
	next_commit 'second push'
	b="$(head_sha)"
	: >"$ctl/hold"
	gate_run_bg a "$a"
	pid_a="$bg_pid"
	wait_for "$ctl/gate.log" "start $a"
	gate_run_bg b "$b"
	pid_b="$bg_pid"
	# The second posts pending at once, then waits.
	wait_for "$ctl/statuses" "$b|pending|"
	wait_for "$ctl/out-b" "waits"
	sleep 0.5
	if grep -qF -e "start $b" "$ctl/gate.log"; then
		echo "  the second gate started while the first ran: $(cat "$ctl/gate.log")"
		rm -f "$ctl/hold"
		return 1
	fi
	rm -f "$ctl/hold"
	wait "$pid_a" || rc_a=$?
	wait "$pid_b" || rc_b=$?
	[[ "$rc_a $rc_b" == "0 0" ]] || {
		echo "  the gates exited $rc_a and $rc_b: $(cat "$ctl/out-a" "$ctl/out-b")"
		return 1
	}
	[[ ! -e "$ctl/overlap" ]] || {
		echo "  two gates ran at once"
		return 1
	}
	[[ "$(cat "$ctl/gate.log")" == "start $a "*"end $a"*"start $b "*"end $b" ]] || {
		echo "  expected the gates one after the other, got: $(cat "$ctl/gate.log")"
		return 1
	}
	expect_states "$a" "pending pending success "
	expect_states "$b" "pending pending success "
	# The second pending of b goes out once b holds the lock, after a ended.
	[[ "$(awk -F'|' '{ printf "%s %s,", substr($1, 1, 7), $2 }' "$ctl/statuses")" == *"${a:0:7} success,${b:0:7} pending,"* ]] || {
		echo "  expected b's second pending after a's success: $(cat "$ctl/statuses")"
		return 1
	}
	expect_worktree_removed "$a"
	expect_worktree_removed "$b"
}

it_refuses_what_is_not_a_commit() {
	new_repo
	git -C "$repo" tag -a -m 'a release' v1
	local arg
	for arg in "" main HEAD --help "$(git -C "$repo" rev-parse HEAD:a.md)" \
		"$(git -C "$repo" rev-parse 'HEAD^{tree}')" "$(git -C "$repo" rev-parse v1)" \
		0123456789abcdef0123456789abcdef01234567 "$(head_sha) "; do
		gate_run "$arg"
		[[ "$status" == 2 ]] || {
			echo "  '$arg' gave exit $status, not 2: $out $err"
			return 1
		}
	done
	gate_run
	expect_status 2
	gate_run "$(head_sha)" "$(head_sha)"
	expect_status 2
	expect_no_status
	[[ ! -e "$ctl/gate.log" && ! -e "$ctl/notify.log" ]] || {
		echo "  a gate ran or a message went out for something that is no commit"
		return 1
	}
}

a_short_hash_is_posted_as_the_full_one() {
	new_repo
	local sha
	sha="$(head_sha)"
	gate_run "${sha:0:12}"
	expect_status 0
	expect_states "$sha" "pending pending success "
}

the_status_goes_to_the_repository_named() {
	new_repo
	local sha
	sha="$(head_sha)"
	capture env -C "$scratch" PATH="$bin:$PATH" XDG_CACHE_HOME="$cache" \
		RAVNIX_GATE_SLEEP="$bin/fake-sleep" RAVNIX_GATE_REPO=owner/repo "$repo/scripts/gate-run.sh" "$sha"
	expect_status 0
	[[ "$(awk -F'|' '{ print $4 }' "$ctl/statuses" | sort -u)" == owner/repo ]] || {
		echo "  expected every status to go to owner/repo: $(cat "$ctl/statuses")"
		return 1
	}
	# Without it gh finds the repository from the checkout's remotes.
	new_repo
	sha="$(head_sha)"
	gate_run "$sha"
	expect_status 0
	[[ "$(awk -F'|' '{ print $4 }' "$ctl/statuses" | sort -u)" == '{owner}/{repo}' &&
		"$(sort -u "$ctl/gh.pwd")" == "$repo" ]] || {
		echo "  expected gh's {owner}/{repo} from the checkout: $(cat "$ctl/statuses" "$ctl/gh.pwd")"
		return 1
	}
	# Anything else is refused before a status goes out.
	new_repo
	capture env -C "$scratch" PATH="$bin:$PATH" XDG_CACHE_HOME="$cache" \
		RAVNIX_GATE_REPO='owner/repo/../x' "$repo/scripts/gate-run.sh" "$(head_sha)"
	expect_status 2
	expect_no_status
}

a_stale_worktree_of_a_dead_gate_is_replaced() {
	new_repo
	local sha
	sha="$(head_sha)"
	git -C "$repo" worktree add -q --detach "$cache/ravnix/gate/$sha" "$sha"
	printf 'left over\n' >"$cache/ravnix/gate/$sha/junk.md"
	printf 'left over\n' >"$cache/ravnix/gate/$sha/a.md"
	gate_run "$sha"
	expect_status 0
	[[ "$(cat "$ctl/seen-a.md")" == committed && "$(cat "$ctl/seen-tree")" != *junk.md* ]] || {
		echo "  the gate ran in the dead gate's worktree: $(cat "$ctl/seen-tree")"
		return 1
	}
	expect_worktree_removed "$sha"
}

a_status_that_cannot_be_posted_does_not_change_the_verdict() {
	new_repo
	local sha
	sha="$(head_sha)"
	: >"$ctl/gh-post-fail"
	gate_run "$sha"
	expect_status 0
	expect_err "could not post"
	expect_notified_once "passed"
	new_repo
	sha="$(head_sha)"
	: >"$ctl/gh-post-fail"
	printf '4\n' >"$ctl/fail"
	gate_run "$sha"
	expect_status 4
}

a_message_that_cannot_be_sent_does_not_change_the_verdict() {
	new_repo
	local sha
	sha="$(head_sha)"
	: >"$ctl/notify-fail"
	gate_run "$sha"
	expect_status 0
	expect_err "Matrix"
	expect_states "$sha" "pending pending success "
}

# Review Focus 5: a gate stopped before it ends (a reboot, systemctl stop)
# leaves its status pending, which blocks the merge, and says so on Matrix
# with the command that reruns it.
a_stopped_gate_leaves_its_status_pending_and_says_how_to_rerun() {
	new_repo
	local sha pid rc=0
	sha="$(head_sha)"
	: >"$ctl/hold"
	gate_run_bg stopped "$sha"
	pid="$bg_pid"
	wait_for "$ctl/gate.log" "start $sha"
	wait_for "$ctl/gate.pid" ""
	kill -TERM "$pid"
	wait "$pid" || rc=$?
	rm -f "$ctl/hold"
	[[ "$rc" == 143 ]] || {
		echo "  expected exit 143, got $rc: $(cat "$ctl/out-stopped")"
		return 1
	}
	expect_states "$sha" "pending pending "
	expect_notified_once "pending" "scripts/gate-run.sh $sha"
	# The gate itself was stopped too, not left running on its own.
	! kill -0 "$(cat "$ctl/gate.pid")" 2>/dev/null || {
		echo "  the gate still runs after its runner stopped"
		return 1
	}
	! grep -qF -e "end $sha" "$ctl/gate.log" || {
		echo "  the gate ran to its end"
		return 1
	}
	expect_worktree_removed "$sha"
}

a_gate_stopped_while_it_waits_leaves_its_status_pending() {
	new_repo
	local sha pid rc=0 fd
	sha="$(head_sha)"
	mkdir -p "$cache/ravnix/gate"
	exec {fd}>>"$cache/ravnix/gate/lock"
	flock "$fd"
	gate_run_bg queued "$sha"
	pid="$bg_pid"
	wait_for "$ctl/out-queued" "waits"
	kill -TERM "$pid"
	wait "$pid" || rc=$?
	exec {fd}>&-
	[[ "$rc" == 143 ]] || {
		echo "  expected exit 143, got $rc: $(cat "$ctl/out-queued")"
		return 1
	}
	expect_states "$sha" "pending "
	expect_notified_once "pending" "scripts/gate-run.sh $sha"
	[[ ! -e "$ctl/gate.log" ]] || {
		echo "  the gate ran although it never got the lock"
		return 1
	}
}

# Fix round 1, item 1: pre-push runs before git sends the objects, so the
# commit may not be on GitHub yet when the gate starts. The gate waits for it
# with a backoff of about 10 minutes, and a commit that never arrives means
# the push failed: no gate, no status, one message.
a_commit_github_does_not_have_yet_is_waited_for() {
	new_repo
	local sha
	sha="$(head_sha)"
	printf '%s\n' 1 2 3 >"$ctl/gh-fail-calls"
	gate_run "$sha"
	expect_status 0
	expect_states "$sha" "pending pending success "
	[[ "$(awk 'END { print NR }' "$ctl/sleeps")" == 3 && "$(cat "$ctl/lookups")" == "$sha" ]] || {
		echo "  expected three pauses and then one look that found $sha: $(cat "$ctl/sleeps" "$ctl/lookups" 2>/dev/null)"
		return 1
	}
	# The pauses grow.
	[[ "$(sort -n "$ctl/sleeps")" == "$(cat "$ctl/sleeps")" && "$(head -1 "$ctl/sleeps")" != "$(tail -1 "$ctl/sleeps")" ]] || {
		echo "  expected growing pauses, got: $(cat "$ctl/sleeps")"
		return 1
	}
}

a_commit_that_never_reaches_github_runs_no_gate() {
	new_repo
	local sha total
	sha="$(head_sha)"
	: >"$ctl/gh-no-commit"
	gate_run "$sha"
	expect_status 3
	expect_no_status
	[[ ! -e "$ctl/gate.log" ]] || {
		echo "  a gate ran for a commit GitHub never had: $(cat "$ctl/gate.log")"
		return 1
	}
	expect_notified_once "${sha:0:12}" "GitHub" "no gate ran" "scripts/gate-run.sh $sha"
	expect_err "GitHub"
	# Bounded at about 10 minutes, in more than a few tries.
	total="$(awk '{ t += $1 } END { print t }' "$ctl/sleeps")"
	local tries
	tries="$(awk 'END { print NR }' "$ctl/sleeps")"
	((total >= 540 && total <= 660 && tries >= 5)) || {
		echo "  expected pauses of about 600 s in all, got $total: $(cat "$ctl/sleeps")"
		return 1
	}
	[[ ! -e "$ctl/lookups" ]] || return 1
	[[ ! -e "$cache/ravnix/gate/$sha" ]] || {
		echo "  a worktree was made for a commit GitHub never had"
		return 1
	}
}

a_gate_stopped_while_it_waits_for_github_says_no_status_went_out() {
	new_repo
	local sha pid rc=0
	sha="$(head_sha)"
	: >"$ctl/gh-no-commit"
	: >"$ctl/slow-sleep"
	gate_run_bg waiting "$sha"
	pid="$bg_pid"
	wait_for "$ctl/sleeps" ""
	kill -TERM "$pid"
	wait "$pid" || rc=$?
	[[ "$rc" == 143 ]] || {
		echo "  expected exit 143, got $rc: $(cat "$ctl/out-waiting")"
		return 1
	}
	expect_no_status
	expect_notified_once "no status" "scripts/gate-run.sh $sha"
}

the_final_status_is_retried() {
	new_repo
	local sha
	sha="$(head_sha)"
	# The look for the commit, two pendings, then the success fails once.
	printf '4\n' >"$ctl/gh-fail-calls"
	gate_run "$sha"
	expect_status 0
	expect_states "$sha" "pending pending success "
	expect_no_err "could not post"
	[[ "$(awk 'END { print NR }' "$ctl/sleeps")" == 1 ]] || {
		echo "  expected one pause before the retry, got: $(cat "$ctl/sleeps" 2>/dev/null)"
		return 1
	}
	# A status that keeps failing is given up after a few short tries.
	new_repo
	sha="$(head_sha)"
	: >"$ctl/gh-post-fail"
	gate_run "$sha"
	expect_status 0
	local total
	total="$(awk '{ t += $1 } END { print t }' "$ctl/sleeps")"
	((total > 0 && total <= 3 * 60)) || {
		echo "  expected a few short retries per status, got: $(cat "$ctl/sleeps")"
		return 1
	}
}

# Fix round 1, item 5.
a_failed_checkout_posts_failure_and_says_so() {
	new_repo
	local sha real
	sha="$(head_sha)"
	real="$(command -v git)"
	# shellcheck disable=SC2016 # the fake's code, for its own shell
	write_script "$bin/git" "real='$real'" \
		'if [[ "$1 $2" == "worktree add" ]]; then echo "fatal: could not create the worktree" >&2; exit 128; fi' \
		'exec "$real" "$@"'
	gate_run "$sha"
	expect_status 128
	expect_states "$sha" "pending pending failure "
	expect_desc "$sha" failure "worktree"
	expect_notified_once "${sha:0:12}" "worktree" "scripts/gate-run.sh $sha"
	[[ ! -e "$ctl/gate.log" ]] || {
		echo "  a gate ran without its worktree"
		return 1
	}
}

the_lock_is_not_inherited_by_what_the_gate_runs() {
	[[ -d /proc/self/fd ]] || {
		echo "  /proc/self/fd is missing, so this test cannot look"
		return 1
	}
	new_repo
	local sha
	sha="$(head_sha)"
	gate_run "$sha"
	expect_status 0
	local f
	for f in fd9-gate fd9-gh fd9-notify; do
		[[ ! -e "$ctl/$f" ]] || {
			echo "  the lock's fd 9 reached ${f#fd9-}"
			return 1
		}
	done
}

# Whole-branch fix round, item 2: under errexit, a step that fails between
# the pending post and the verdict must still end in a failure and a
# message, never in a pending status nobody hears of.
a_failed_prune_posts_failure_and_says_so() {
	new_repo
	local sha real
	sha="$(head_sha)"
	real="$(command -v git)"
	# shellcheck disable=SC2016 # the fake's code, for its own shell
	write_script "$bin/git" "real='$real'" \
		'if [[ "$1 $2" == "worktree prune" ]]; then echo "fatal: cannot prune" >&2; exit 128; fi' \
		'exec "$real" "$@"'
	gate_run "$sha"
	expect_status 128
	expect_states "$sha" "pending pending failure "
	expect_desc "$sha" failure "prune"
	expect_notified_once "${sha:0:12}" "prune" "scripts/gate-run.sh $sha"
	[[ ! -e "$ctl/gate.log" ]] || {
		echo "  a gate ran without its worktree"
		return 1
	}
}

a_gate_that_never_wrote_its_log_posts_failure() {
	new_repo
	local sha
	sha="$(head_sha)"
	# setsid fails before the gate starts, so nothing writes the log.
	write_script "$bin/setsid" 'echo "setsid: failed to execute" >&2' 'exit 1'
	gate_run "$sha"
	expect_status 1
	expect_states "$sha" "pending pending failure "
	expect_desc "$sha" failure "exit 1"
	expect_notified_once "${sha:0:12}" "failed" "exit 1"
	expect_worktree_removed "$sha"
}

# Whole-branch fix round, item 4: check.sh takes the gate's lock in full
# mode, so the gate tells its own check.sh, in both modes, that it holds it.
the_gate_tells_its_check_that_it_holds_the_lock() {
	new_repo
	local sha
	sha="$(head_sha)"
	gate_run "$sha"
	expect_status 0
	[[ "$(cat "$ctl/lock-held")" == "$cache/ravnix/gate/lock" ]] || {
		echo "  expected RAVNIX_GATE_LOCK_HELD=$cache/ravnix/gate/lock, got: $(cat "$ctl/lock-held")"
		return 1
	}
	rm -f "$ctl/lock-held"
	gate_run --local "$sha"
	expect_status 0
	[[ "$(cat "$ctl/lock-held")" == "$cache/ravnix/gate/lock" ]] || {
		echo "  expected the local gate to name its lock, got: $(cat "$ctl/lock-held")"
		return 1
	}
}

# Fix round 1, item 2: the gate of a push to main runs in the foreground,
# with the lock and a clean worktree, and posts and waits for nothing.
the_local_mode_posts_nothing_and_waits_for_no_commit() {
	new_repo
	local pushed
	pushed="$(head_sha)"
	next_commit 'moved on'
	printf 'dirty\n' >"$repo/a.md"
	: >"$ctl/gh-no-commit"
	gate_run --local "$pushed"
	expect_status 0
	[[ "$(cat "$ctl/gate.log")" == "start $pushed $cache/ravnix/gate/$pushed []"*"end $pushed" &&
		"$(cat "$ctl/seen-a.md")" == committed ]] || {
		echo "  expected the full gate of $pushed in its own worktree, got: $(cat "$ctl/gate.log")"
		return 1
	}
	[[ ! -e "$ctl/gh.log" && ! -e "$ctl/notify.log" && ! -e "$ctl/sleeps" ]] || {
		echo "  the local gate called gh, ravnix-notify or paused: $(cat "$ctl/gh.log" "$ctl/notify.log" "$ctl/sleeps" 2>/dev/null)"
		return 1
	}
	expect_worktree_removed "$pushed"
	# It exits with the gate's status, and waits on the lock.
	new_repo
	pushed="$(head_sha)"
	printf '6\n' >"$ctl/fail"
	gate_run --local "$pushed"
	expect_status 6
	[[ ! -e "$ctl/gh.log" && ! -e "$ctl/notify.log" ]] || return 1
	new_repo
	pushed="$(head_sha)"
	local fd pid rc=0
	mkdir -p "$cache/ravnix/gate"
	exec {fd}>>"$cache/ravnix/gate/lock"
	flock "$fd"
	# The gate must not inherit the test's hold on the lock.
	gate_run_bg local --local "$pushed" {fd}>&-
	pid="$bg_pid"
	wait_for "$ctl/out-local" "waits"
	sleep 0.3
	[[ ! -e "$ctl/gate.log" ]] || {
		exec {fd}>&-
		echo "  the local gate ran while another held the lock"
		return 1
	}
	exec {fd}>&-
	wait "$pid" || rc=$?
	[[ "$rc" == 0 && -e "$ctl/gate.log" ]] || {
		echo "  the local gate exited $rc: $(cat "$ctl/out-local")"
		return 1
	}
	gate_run --local
	expect_status 2
}

tests=(
	a_passing_gate_posts_pending_then_success
	a_failing_gate_posts_failure_naming_the_failed_checks
	progress_lines_are_not_failures
	a_failed_step_without_checks_is_named
	the_description_fits_in_140_characters
	the_gate_runs_on_the_pushed_commit_in_a_clean_worktree
	a_second_gate_waits_for_the_first
	it_refuses_what_is_not_a_commit
	a_short_hash_is_posted_as_the_full_one
	the_status_goes_to_the_repository_named
	a_stale_worktree_of_a_dead_gate_is_replaced
	a_status_that_cannot_be_posted_does_not_change_the_verdict
	a_message_that_cannot_be_sent_does_not_change_the_verdict
	a_stopped_gate_leaves_its_status_pending_and_says_how_to_rerun
	a_gate_stopped_while_it_waits_leaves_its_status_pending
	a_commit_github_does_not_have_yet_is_waited_for
	a_commit_that_never_reaches_github_runs_no_gate
	a_gate_stopped_while_it_waits_for_github_says_no_status_went_out
	the_final_status_is_retried
	a_failed_checkout_posts_failure_and_says_so
	the_lock_is_not_inherited_by_what_the_gate_runs
	the_local_mode_posts_nothing_and_waits_for_no_commit
	a_failed_prune_posts_failure_and_says_so
	a_gate_that_never_wrote_its_log_posts_failure
	the_gate_tells_its_check_that_it_holds_the_lock
)

run_tests "${tests[@]}"
