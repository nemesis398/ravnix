#!/usr/bin/env bash
# The full gate of one pushed commit, run apart from the push. pre-push
# starts it as a transient user unit for each branch tip it sends
# (systemd-run --user --unit ravnix-gate-SHORT --collect), and it reruns a
# gate by hand:
#
#   scripts/gate-run.sh SHA
#
# SHA is the hash of a commit, in full or abbreviated; a branch name, a tag
# or anything else that is not a commit is refused (exit 2), since a name can
# move between the push and the gate. The script:
#
#   1. posts the commit status ravnix/gate as pending on SHA, through
#      gh api, to the repository RAVNIX_GATE_REPO names (OWNER/REPO, which
#      pre-push takes from the URL it pushed to) or else to the one gh finds
#      from this checkout's remotes ({owner}/{repo});
#   2. takes the lock ravnix/gate/lock under ${XDG_CACHE_HOME:-~/.cache}, so
#      a second gate waits for the first: each full gate builds up to
#      RAVNIX_CHECK_JOBS checks at once, sized to the machine's RAM, and two
#      at once would take twice that;
#   3. checks SHA out into a fresh detached worktree, ravnix/gate/SHA in the
#      same cache directory, never the working tree, which may have moved on
#      or hold changes that were not pushed; a worktree left there by a gate
#      that died is removed first;
#   4. runs that commit's own scripts/check.sh there, in a session of its
#      own, so a signal to this script reaches every process of the gate;
#   5. posts success or failure on SHA with the gate's duration and, for a
#      failure, the step and the checks that failed, cut to GitHub's 140
#      characters, and sends one line to Matrix with
#      ravnix-notify --topic builds;
#   6. removes the worktree, and exits with the gate's status.
#
# Each gate posts for its own commit only, so an older gate that ends after
# a newer push never touches the newer commit's status. A status or a
# message that cannot be sent is said on stderr and changes nothing else: a
# commit without a status is as blocked as one with a failure.
#
# A gate that is stopped (a reboot, systemctl --user stop, Ctrl-C) stops the
# check, says on Matrix that the status stays pending and how to rerun it,
# and exits 128 plus the signal's number. A gate killed outright (SIGKILL,
# the OOM killer) can say nothing: its status stays pending. Pending is not
# success, so either way the merge stays blocked until a rerun passes.
#
# gh reads its token from its own config; this script passes none.

set -euo pipefail
shopt -s inherit_errexit

usage() {
	echo "usage: scripts/gate-run.sh SHA" >&2
	exit 2
}

# Prints a duration of $1 seconds, as 12s, 41m 3s or 1h 2m.
duration() {
	local s="$1"
	if ((s >= 3600)); then
		printf '%dh %dm' $((s / 3600)) $((s % 3600 / 60))
	elif ((s >= 60)); then
		printf '%dm %ds' $((s / 60)) $((s % 60))
	else
		printf '%ds' "$s"
	fi
}

# Prints what failed, read from the gate's output in $1: the step that
# failed, and the checks check.sh names under "N of M checks failed:", as
# "flake: a, b". Prints nothing when the output names neither.
failed_list() {
	local line step="" in_list=0 checks=()
	while IFS= read -r line; do
		line="${line%$'\r'}"
		if [[ "$line" =~ ^check\.sh:\ [0-9]+\ of\ [0-9]+\ checks\ failed:$ ]]; then
			in_list=1
			continue
		fi
		if ((in_list)) && [[ "$line" =~ ^\ \ (.+)\ \(exit\ [0-9]+\)$ ]]; then
			checks+=("${BASH_REMATCH[1]}")
			continue
		fi
		in_list=0
		if [[ "$line" =~ ^check\.sh:\ the\ other\ outputs\ failed ]]; then
			checks=(outputs "${checks[@]}")
		elif [[ "$line" =~ ^check\.sh:\ ([a-z-]+)\ failed\ \(exit\ [0-9]+\)$ ]]; then
			step="${BASH_REMATCH[1]}"
		fi
	done <"$1"
	local list=""
	if ((${#checks[@]} > 0)); then
		list="$(printf '%s, ' "${checks[@]}")"
		list="${list%, }"
	fi
	if [[ -n "$step" && -n "$list" ]]; then
		printf '%s: %s' "$step" "$list"
	else
		printf '%s' "$step$list"
	fi
}

# Posts the status $1 with the description $2 on the commit.
post() {
	local desc="$2"
	((${#desc} <= 140)) || desc="${desc:0:137}..."
	if ! (cd "$root" && gh api --method POST "repos/$repo/statuses/$sha" \
		-f "state=$1" -f context=ravnix/gate -f "description=$desc" >/dev/null); then
		printf 'gate-run.sh: could not post the status %s of %s to GitHub (%s).\n' \
			"$1" "$short" "$desc" >&2
	fi
}

# Sends the line $1 to the Matrix room of the topic builds.
notify() {
	if ! ravnix-notify --topic builds "$1" >/dev/null; then
		printf 'gate-run.sh: could not send this to Matrix (topic builds): %s\n' "$1" >&2
	fi
}

# Set once the commit is known; the traps read them.
root=""
sha=""
short=""
repo=""
worktree=""
log=""
gate_pid=""
lock_pid=""

# shellcheck disable=SC2329 # the EXIT trap calls it
cleanup() {
	if [[ -n "$worktree" && -e "$worktree" ]]; then
		git -C "$root" worktree remove --force --force "$worktree" 2>/dev/null ||
			rm -rf -- "$worktree"
	fi
	[[ -z "$root" ]] || git -C "$root" worktree prune 2>/dev/null || true
	[[ -z "$log" ]] || rm -f -- "$log"
}

# shellcheck disable=SC2329 # the traps of INT, TERM and HUP call it
stopped() {
	local signal="$1" code="$2"
	trap - INT TERM HUP
	if [[ -n "$gate_pid" ]]; then
		kill -TERM -- "-$gate_pid" 2>/dev/null || kill -TERM "$gate_pid" 2>/dev/null || true
		wait "$gate_pid" 2>/dev/null || true
	fi
	if [[ -n "$lock_pid" ]]; then
		kill -TERM "$lock_pid" 2>/dev/null || true
		wait "$lock_pid" 2>/dev/null || true
	fi
	notify "ravnix gate on $short was stopped ($signal) before it ended. Its GitHub status ravnix/gate stays pending, which blocks the merge. Rerun it: scripts/gate-run.sh $sha"
	exit "$code"
}

main() {
	(($# == 1)) || usage
	root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
	cd "$root"
	local tool
	for tool in git flock setsid; do
		command -v "$tool" >/dev/null 2>&1 || {
			echo "gate-run.sh: $tool not found." >&2
			exit 2
		}
	done

	local arg="$1" type
	if [[ ! "$arg" =~ ^[0-9a-f]{4,64}$ ]]; then
		printf 'gate-run.sh: %q is no commit hash. Give the hash of the commit to gate, such as the one git rev-parse BRANCH prints.\n' \
			"$arg" >&2
		exit 2
	fi
	type="$(git cat-file -t "$arg" 2>/dev/null)" || type=""
	if [[ "$type" != commit ]]; then
		printf 'gate-run.sh: %s is %s, not a commit of this repository.\n' \
			"$arg" "${type:+a $type}${type:-unknown or ambiguous}" >&2
		exit 2
	fi
	sha="$(git rev-parse --verify --quiet "$arg^{commit}")"
	short="${sha:0:12}"

	repo="${RAVNIX_GATE_REPO:-}"
	if [[ -z "$repo" ]]; then
		repo='{owner}/{repo}'
	elif [[ ! "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ || "$repo" == *..* ]]; then
		printf 'gate-run.sh: RAVNIX_GATE_REPO is %q; it is OWNER/REPO on GitHub.\n' "$repo" >&2
		exit 2
	fi

	local cache="${XDG_CACHE_HOME:-}"
	# A relative XDG_CACHE_HOME is to be ignored (XDG Base Directory).
	[[ "$cache" == /* ]] || cache="$HOME/.cache"
	local dir="$cache/ravnix/gate"
	mkdir -p "$dir"

	trap cleanup EXIT
	trap 'stopped INT 130' INT
	trap 'stopped TERM 143' TERM
	trap 'stopped HUP 129' HUP

	post pending "queued or running since $(date +%H:%M). Pending for hours means it died; rerun: scripts/gate-run.sh $short"

	# flock runs in the background, so a signal while it waits reaches the
	# trap at once; the lock belongs to the open file, so it stays held
	# after flock exits.
	exec 9>>"$dir/lock"
	if ! flock -n 9; then
		echo "gate-run.sh: another gate holds $dir/lock; the gate of $short waits for it."
		flock 9 &
		lock_pid=$!
		wait "$lock_pid"
		lock_pid=""
	fi

	worktree="$dir/$sha"
	log="$dir/$sha.log"
	if [[ -e "$worktree" ]]; then
		git worktree remove --force --force "$worktree" 2>/dev/null || rm -rf -- "$worktree"
	fi
	git worktree prune
	git worktree add --quiet --detach "$worktree" "$sha"

	echo "gate-run.sh: the full gate of $short, in $worktree"
	local start=$SECONDS status=0
	# shellcheck disable=SC2016 # the gate's command, for its own shell
	setsid -w "$BASH" -c 'set -o pipefail; cd "$1" && "$BASH" scripts/check.sh 2>&1 | tee "$2"' \
		gate "$worktree" "$log" 9>&- &
	gate_pid=$!
	wait "$gate_pid" || status=$?
	gate_pid=""
	local took subject failed
	took="$(duration $((SECONDS - start)))"
	subject="$(git log -1 --format=%s "$sha")"

	if ((status == 0)); then
		post success "passed in $took"
		notify "ravnix gate passed on $short ($subject) in $took."
	else
		failed="$(failed_list "$log")"
		post failure "failed in $took: ${failed:-exit $status}"
		notify "ravnix gate failed on $short ($subject) after $took: ${failed:-exit $status}. The log is in the journal of the unit ravnix-gate-$short."
	fi
	exit "$status"
}

# All of the script is read before it runs, since main exits: bash reads a
# script as it goes, and the working tree's copy can change during a gate of
# an hour.
main "$@"
