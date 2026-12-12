#!/usr/bin/env bash
# Tests for the terminal glue's three commands (modules/glue/terminal/):
# ravnix-terminal, which the main key runs, ravnix-connection, the main
# connection, and ravnix-mail, the mail key's window. They run against
# stand-ins for herdr, ssh and sleep (terminal-stand-in.sh), which record each
# call and answer from files in FAKE_DIR, so a wait is recorded instead of
# waited for. The commands come from modules/glue/terminal/scripts.nix, built
# with the stand-ins; the environment names the builds:
#
#   TERMINAL           ravnix-terminal, with the stand-ins for herdr and sleep
#   TERMINAL_NOHERDR   the same with a herdr that does not exist
#   CONNECTION         ravnix-connection, with the stand-ins for ssh and
#                      sleep, forwarding ravnix-link.sock and sk-agent.sock
#   CONNECTION_NOSSH   the same with an ssh that does not exist
#   CONNECTION_ODD     the same forwarding `odd name.sock` and `it's.sock`
#   MAIL               ravnix-mail, with the stand-in for ssh
#
#   bash tests/glue/helpers/terminal.test.bash
#
# It prints PASS or FAIL per test and exits non-zero if any test failed. Two
# tests take about 11 s each: a herdr and a connection that ran a while are
# real time, measured by the command.

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/tests/lib.sh
. "$here/../../../scripts/tests/lib.sh"

: "${TERMINAL:?}" "${TERMINAL_NOHERDR:?}" "${CONNECTION:?}" "${CONNECTION_NOSSH:?}" "${CONNECTION_ODD:?}" "${MAIL:?}"

# The clear-screen sequence ravnix-terminal writes before an attempt that
# follows a wait.
clear=$'\033[H\033[2J\033[3J'

fresh() {
	local d
	for d in fake run tmp; do
		if [[ -e "${scratch:?}/$d" ]]; then rm -r -- "${scratch:?}/$d"; fi
		mkdir -p "$scratch/$d"
	done
	export FAKE_DIR="$scratch/fake" XDG_RUNTIME_DIR="$scratch/run" TMPDIR="$scratch/tmp"
}

# answer NAME K FIELD VALUE: call K of NAME answers with VALUE (run, out,
# err, status).
answer() { printf '%s' "$4" >"$FAKE_DIR/$1.$2.$3"; }
# The number of calls of NAME.
calls() { if [[ -f "$FAKE_DIR/$1.calls" ]]; then wc -l <"$FAKE_DIR/$1.calls"; else echo 0; fi; }
# The waits, in order, on one line.
sleeps() { if [[ -f "$FAKE_DIR/sleep.calls" ]]; then paste -sd' ' "$FAKE_DIR/sleep.calls"; fi; }
# The arguments of call K of NAME, in ARGV.
argv() { mapfile -d '' -t ARGV <"$FAKE_DIR/$1.$2.argv"; }
# has_args ARG...: ARGV holds these arguments, one after the other.
has_args() {
	local i j n=$#
	local want=("$@")
	for ((i = 0; i + n <= ${#ARGV[@]}; i++)); do
		for ((j = 0; j < n; j++)); do
			[[ ${ARGV[i + j]} == "${want[j]}" ]] || continue 2
		done
		return 0
	done
	echo "  expected the arguments '${want[*]}' in a row, got: ${ARGV[*]}"
	return 1
}
expect_calls() {
	[[ "$(calls "$1")" == "$2" ]] || {
		echo "  expected $2 call(s) of $1, got $(calls "$1")"
		return 1
	}
}
expect_sleeps() {
	[[ "$(sleeps)" == "$1" ]] || {
		echo "  expected the waits '$1', got '$(sleeps)'"
		return 1
	}
}
# count_of TEXT IN: how often TEXT occurs in IN.
count_of() {
	local rest="$2" n=0
	while [[ $rest == *"$1"* ]]; do
		rest="${rest#*"$1"}"
		n=$((n + 1))
	done
	echo "$n"
}
expect_err_times() {
	local n
	n="$(count_of "$2" "$err")"
	[[ "$n" == "$1" ]] || {
		echo "  expected '$2' $1 time(s) on stderr, got $n: $err"
		return 1
	}
}

# --- ravnix-terminal ---------------------------------------------------------

test_terminal_detach_closes_the_window() {
	fresh
	capture timeout 60 "$TERMINAL"
	expect_status 0
	expect_calls herdr 1
	argv herdr 1
	# The local client, with no target: the server is a saved machine.
	[[ ${#ARGV[@]} == 0 ]] || {
		echo "  herdr got: ${ARGV[*]}"
		return 1
	}
	expect_sleeps ""
	expect_no_out "$clear"
}

test_terminal_shows_what_herdr_says() {
	fresh
	answer herdr 1 err "lost connection to remote Herdr: broken pipe"
	answer herdr 1 status 1
	capture timeout 60 "$TERMINAL"
	expect_status 0
	expect_err "lost connection to remote Herdr: broken pipe"
	expect_calls herdr 2
}

test_terminal_fast_failures_back_off_to_a_cap() {
	fresh
	local k
	for k in 1 2 3 4 5 6; do answer herdr "$k" status 1; done
	capture timeout 60 "$TERMINAL"
	expect_status 0
	expect_calls herdr 7
	expect_sleeps "1 2 4 8 8 8"
	expect_err "trying again in 8 s"
}

test_terminal_attaches_again_after_any_other_status() {
	fresh
	answer herdr 1 status 2
	answer herdr 2 status 127
	answer herdr 3 status 130
	answer herdr 4 status 255
	capture timeout 60 "$TERMINAL"
	expect_status 0
	expect_calls herdr 5
	local s
	for s in 2 127 130 255; do expect_err "herdr ended with $s"; done
}

test_terminal_clears_the_window_before_each_attempt_after_a_wait() {
	fresh
	local k
	for k in 1 2 3 4; do answer herdr "$k" out "attempt-$k"; done
	answer herdr 1 status 1
	answer herdr 2 status 1
	answer herdr 3 status 1
	capture timeout 60 "$TERMINAL"
	expect_status 0
	expect_sleeps "1 2 4"
	# One clear after each wait, none before the first attempt: the window
	# opens on herdr itself, and shows the last attempt only.
	[[ $out == "attempt-1${clear}attempt-2${clear}attempt-3${clear}attempt-4" ]] || {
		echo "  the window got: $(printf '%q' "$out")"
		return 1
	}
}

test_terminal_attaches_at_once_after_a_session_and_starts_the_waits_over() {
	fresh
	answer herdr 1 status 1
	answer herdr 2 status 1
	# A session that ran, then dropped.
	answer herdr 3 run 11
	answer herdr 3 status 1
	answer herdr 4 status 1
	capture timeout 60 "$TERMINAL"
	expect_status 0
	expect_calls herdr 5
	# 1 and 2 before the session, none after it, then 1 again, not 4.
	expect_sleeps "1 2 1"
	expect_err "attaching again"
}

test_terminal_without_herdr_keeps_trying_and_says_why() {
	fresh
	echo 3 >"$FAKE_DIR/sleep.max"
	capture timeout 60 "$TERMINAL_NOHERDR"
	# Ended by the stand-in for sleep, at the third wait: it never stops by
	# itself, and never closes the window with an error nobody read.
	expect_status 143
	expect_sleeps "1 2 4"
	expect_err "herdr ended with 127"
	expect_err "No such file or directory"
}

test_terminal_two_windows_at_once_are_two_attaches() {
	fresh
	local a="$scratch/fake/a" b="$scratch/fake/b" sa=0 sb=0
	mkdir -p "$a" "$b"
	printf 1 >"$a/herdr.1.status"
	printf 1 >"$b/herdr.1.status"
	printf 1 >"$a/herdr.1.run"
	FAKE_DIR="$a" timeout 60 "$TERMINAL" >/dev/null 2>&1 &
	local pa=$!
	FAKE_DIR="$b" timeout 60 "$TERMINAL" >/dev/null 2>&1 &
	local pb=$!
	wait "$pa" || sa=$?
	wait "$pb" || sb=$?
	[[ $sa == 0 && $sb == 0 ]] || {
		echo "  the windows ended with $sa and $sb"
		return 1
	}
	[[ $(wc -l <"$a/herdr.calls") == 2 && $(wc -l <"$b/herdr.calls") == 2 ]] || {
		echo "  herdr calls: $(wc -l <"$a/herdr.calls") and $(wc -l <"$b/herdr.calls")"
		return 1
	}
}

# not_running FROM TO: herdr's status calls FROM to TO say that no server runs.
not_running() {
	local k
	for ((k = $1; k <= $2; k++)); do
		answer herdr-status "$k" out '{"status":"not_running","running":false}'
	done
}

# A herdr that finds no server starts one of its own, which then holds the
# socket of the herdr-server unit: so no herdr before the unit's server is up.
test_terminal_waits_for_the_laptops_server() {
	fresh
	not_running 1 3
	capture timeout 60 "$TERMINAL"
	expect_status 0
	expect_calls herdr-status 4
	argv herdr-status 1
	has_args status server --json || return 1
	expect_calls herdr 1
	expect_sleeps "0.2 0.2 0.2"
	# A short wait, as at a login, is not worth a word.
	[[ -z $err ]] || {
		echo "  it said: $err"
		return 1
	}
}

test_terminal_never_starts_herdr_without_a_server_and_says_why_once() {
	fresh
	not_running 1 60
	echo 40 >"$FAKE_DIR/sleep.max"
	capture timeout 60 "$TERMINAL"
	# Ended by the stand-in for sleep: the window stays open until then.
	expect_status 143
	expect_calls herdr 0
	expect_err_times 1 "systemctl --user status herdr-server"
	# Asked less often once it takes long.
	[[ "$(sleeps)" == "0.2 "*" 1 1" ]] || {
		echo "  the waits: $(sleeps)"
		return 1
	}
}

test_terminal_waits_for_a_server_that_restarts() {
	fresh
	# Lost after a while, as when the server restarts: the unit brings it
	# back after 2 s, and the window does not start another meanwhile.
	answer herdr 1 run 11
	answer herdr 1 status 1
	not_running 2 4
	capture timeout 60 "$TERMINAL"
	expect_status 0
	expect_calls herdr 2
	expect_sleeps "0.2 0.2 0.2"
}

test_terminal_attaches_when_the_status_is_unclear() {
	fresh
	# A status that fails or is no JSON is no "not running": herdr itself
	# says what is wrong.
	answer herdr-status 1 status 1
	answer herdr-status 1 out 'not json'
	capture timeout 60 "$TERMINAL"
	expect_status 0
	expect_calls herdr 1
	expect_sleeps ""
}

# until_calls NAME N: wait up to 10 s for N calls of NAME, made by a job in
# the background.
until_calls() {
	local i
	for ((i = 0; i < 100; i++)); do
		[[ "$(calls "$1")" -ge "$2" ]] && return 0
		sleep 0.1
	done
	echo "  expected $2 call(s) of $1 within 10 s, got $(calls "$1")"
	return 1
}

test_terminal_saves_the_server_when_no_machine_names_it() {
	fresh
	answer herdr-machine 1 out '[{"id":"a1","label":"other","target":"elsewhere","session":"default","enabled":true}]'
	capture timeout 60 "$TERMINAL"
	expect_status 0
	until_calls herdr-machine 2 || return 1
	argv herdr-machine 1
	has_args machine list --json || return 1
	argv herdr-machine 2
	[[ "${ARGV[*]}" == "machine add ravnix-server --remote-session default --label muninn" ]] || {
		echo "  the add got: ${ARGV[*]}"
		return 1
	}
}

test_terminal_leaves_a_saved_server_as_it_is() {
	fresh
	# Disabled and renamed by the user: still the server's machine.
	answer herdr-machine 1 out '[{"id":"a1","label":"mine","target":"ravnix-server","session":"default","enabled":false}]'
	capture timeout 60 "$TERMINAL"
	expect_status 0
	sleep 1
	expect_calls herdr-machine 1
}

test_terminal_saves_the_server_when_the_list_fails() {
	fresh
	answer herdr-machine 1 status 1
	answer herdr-machine 1 out 'not json'
	capture timeout 60 "$TERMINAL"
	expect_status 0
	until_calls herdr-machine 2 || return 1
	argv herdr-machine 2
	has_args machine add ravnix-server || return 1
}

test_terminal_does_not_wait_for_the_server_to_be_saved() {
	fresh
	answer herdr-machine 1 out '[]'
	# An add that hangs, as one does on a laptop that is offline.
	answer herdr-machine 2 run 30
	local t0=$SECONDS
	capture timeout 60 "$TERMINAL"
	expect_status 0
	expect_calls herdr 1
	((SECONDS - t0 < 10)) || {
		echo "  the window waited $((SECONDS - t0)) s for the add"
		return 1
	}
	# Nothing of the add on the window: its output is not the user's.
	expect_no_out "machine"
}

# --- ravnix-connection -------------------------------------------------------

test_connection_forwards_both_sockets_on_a_connection_of_its_own() {
	fresh
	answer ssh 1 out 1000
	answer ssh 2 status 255
	echo 1 >"$FAKE_DIR/sleep.max"
	capture timeout 60 "$CONNECTION"
	expect_calls ssh 2
	argv ssh 1
	has_args -o ControlMaster=no
	has_args -o ControlPath=none
	has_args ravnix-server id -u
	argv ssh 2
	has_args -N
	has_args -o ControlMaster=no
	has_args -o ControlPath=none
	has_args -o ExitOnForwardFailure=yes
	has_args -R "/run/user/1000/ravnix-link.sock:$XDG_RUNTIME_DIR/ravnix-link.sock"
	has_args -R "/run/user/1000/sk-agent.sock:$XDG_RUNTIME_DIR/sk-agent.sock"
	[[ ${ARGV[-1]} == ravnix-server ]] || {
		echo "  the forwarding ssh does not end with the alias: ${ARGV[*]}"
		return 1
	}
}

test_connection_checks_the_host_key_whatever_the_configuration_says() {
	fresh
	answer ssh 1 out 1000
	answer ssh 2 status 255
	echo 1 >"$FAKE_DIR/sleep.max"
	capture timeout 60 "$CONNECTION"
	local k
	for k in 1 2; do
		argv ssh "$k"
		has_args -o StrictHostKeyChecking=yes
		has_args -o BatchMode=yes
	done
}

test_connection_refuses_what_is_no_uid() {
	local bad
	for bad in "" abc -1 "1000 1001" $'1000\n1001' ../0 "1000;id"; do
		fresh
		answer ssh 1 out "$bad"
		echo 1 >"$FAKE_DIR/sleep.max"
		capture timeout 60 "$CONNECTION"
		expect_calls ssh 1 || {
			echo "  for the uid '$bad'"
			return 1
		}
		expect_err "the server gave no uid" || {
			echo "  for the uid '$bad'"
			return 1
		}
	done
}

test_connection_backs_off_quietly_while_the_server_is_away() {
	fresh
	local k
	for k in 1 2 3 4 5 6; do
		answer ssh "$k" err "ssh: connect to host 198.51.100.20 port 22: Network is unreachable"
		answer ssh "$k" status 255
	done
	echo 6 >"$FAKE_DIR/sleep.max"
	capture timeout 60 "$CONNECTION"
	expect_calls ssh 6
	expect_sleeps "1 2 4 8 8 8"
	expect_err_times 1 "Network is unreachable"
}

test_connection_says_a_new_reason_once() {
	fresh
	answer ssh 1 err "ssh: connect to host 198.51.100.20 port 22: Network is unreachable"
	answer ssh 1 status 255
	answer ssh 2 err "ssh: connect to host 198.51.100.20 port 22: Network is unreachable"
	answer ssh 2 status 255
	answer ssh 3 err $'** WARNING: connection is not using a post-quantum key exchange algorithm.\nHost key verification failed.\r\n'
	answer ssh 3 status 255
	answer ssh 4 err "Host key verification failed."
	answer ssh 4 status 255
	echo 4 >"$FAKE_DIR/sleep.max"
	capture timeout 60 "$CONNECTION"
	expect_err_times 1 "Network is unreachable"
	expect_err_times 1 "Host key verification failed."
	# The last line is the reason, not the warning before it.
	expect_no_err "post-quantum"
}

test_connection_quiet_when_a_forward_fails_each_time() {
	fresh
	local k
	for k in 1 3 5; do
		answer ssh "$k" out 1000
		answer ssh $((k + 1)) err "Error: remote port forwarding failed for listen path /run/user/1000/sk-agent.sock"
		answer ssh $((k + 1)) status 255
	done
	echo 3 >"$FAKE_DIR/sleep.max"
	capture timeout 60 "$CONNECTION"
	expect_calls ssh 6
	expect_sleeps "1 2 4"
	expect_err_times 1 "remote port forwarding failed"
	expect_err_times 1 "forwarding the sockets"
}

test_connection_connects_at_once_after_a_drop_and_starts_over() {
	fresh
	answer ssh 1 err "ssh: connect to host 198.51.100.20 port 22: Network is unreachable"
	answer ssh 1 status 255
	answer ssh 2 out 1000
	# A connection that ran, then dropped.
	answer ssh 3 run 11
	answer ssh 3 err "Timeout, server ravnix-server not responding."
	answer ssh 3 status 255
	answer ssh 4 err "ssh: connect to host 198.51.100.20 port 22: Network is unreachable"
	answer ssh 4 status 255
	echo 2 >"$FAKE_DIR/sleep.max"
	capture timeout 60 "$CONNECTION"
	expect_calls ssh 4
	# None after the drop, and 1 again after it, not 2.
	expect_sleeps "1 1"
	expect_err "the connection ended after"
	expect_err "Timeout, server ravnix-server not responding."
	# Said again after the connection that ran.
	expect_err_times 2 "Network is unreachable"
}

test_connection_tries_again_after_any_status() {
	fresh
	local k s=(0 1 127)
	for k in 0 1 2; do
		answer ssh $((2 * k + 1)) out 1000
		answer ssh $((2 * k + 2)) status "${s[k]}"
	done
	echo 3 >"$FAKE_DIR/sleep.max"
	capture timeout 60 "$CONNECTION"
	expect_status 143
	expect_calls ssh 6
	expect_sleeps "1 2 4"
}

test_connection_without_ssh_keeps_trying_and_says_why_once() {
	fresh
	echo 3 >"$FAKE_DIR/sleep.max"
	capture timeout 60 "$CONNECTION_NOSSH"
	expect_status 143
	expect_sleeps "1 2 4"
	expect_err_times 1 "No such file or directory"
}

test_connection_needs_a_runtime_directory() {
	fresh
	capture timeout 60 env -u XDG_RUNTIME_DIR "$CONNECTION"
	[[ $status != 0 && $status != 143 ]] || {
		echo "  expected a failure of its own, got $status"
		return 1
	}
	expect_err XDG_RUNTIME_DIR
	expect_calls ssh 0
}

test_connection_leaves_no_file_behind() {
	fresh
	answer ssh 1 out 1000
	answer ssh 2 status 255
	echo 2 >"$FAKE_DIR/sleep.max"
	capture timeout 60 "$CONNECTION"
	expect_status 143
	[[ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]] || {
		echo "  left in the runtime directory: $(ls -A "$XDG_RUNTIME_DIR")"
		return 1
	}
}

test_connection_passes_each_socket_name_as_one_word() {
	fresh
	answer ssh 1 out 1000
	answer ssh 2 status 255
	echo 1 >"$FAKE_DIR/sleep.max"
	capture timeout 60 "$CONNECTION_ODD"
	argv ssh 2
	has_args -R "/run/user/1000/odd name.sock:$XDG_RUNTIME_DIR/odd name.sock"
	has_args -R "/run/user/1000/it's.sock:$XDG_RUNTIME_DIR/it's.sock"
}

test_connection_two_at_once_keep_apart() {
	fresh
	local a="$scratch/fake/a" b="$scratch/fake/b" p q
	mkdir -p "$a" "$b"
	for p in "$a" "$b"; do
		printf 1000 >"$p/ssh.1.out"
		printf 1 >"$p/ssh.2.run"
		printf 255 >"$p/ssh.2.status"
		echo 1 >"$p/sleep.max"
	done
	FAKE_DIR="$a" timeout 60 "$CONNECTION" >/dev/null 2>&1 &
	p=$!
	FAKE_DIR="$b" timeout 60 "$CONNECTION" >/dev/null 2>&1 &
	q=$!
	wait "$p" || true
	wait "$q" || true
	[[ $(wc -l <"$a/ssh.calls") == 2 && $(wc -l <"$b/ssh.calls") == 2 ]] || {
		echo "  ssh calls: $(wc -l <"$a/ssh.calls") and $(wc -l <"$b/ssh.calls")"
		return 1
	}
	[[ -z "$(ls -A "$XDG_RUNTIME_DIR")" ]] || {
		echo "  left in the runtime directory: $(ls -A "$XDG_RUNTIME_DIR")"
		return 1
	}
}

# --- ravnix-mail -------------------------------------------------------------

test_mail_runs_aerc_on_the_server_with_a_terminal_of_its_own() {
	fresh
	capture timeout 60 "$MAIL" <<<""
	expect_status 0
	expect_calls ssh 1
	argv ssh 1
	# ssh -t, so aerc has a terminal on the server; the alias, then the command.
	has_args -t ravnix-server aerc
	[[ ${ARGV[0]} == -t && ${#ARGV[@]} == 3 ]] || {
		echo "  ssh got: ${ARGV[*]}"
		return 1
	}
	# A clean end closes the window with no question.
	expect_no_out "Press any key"
	[[ $err != *"Press any key"* ]] || {
		echo "  asked for a key after a clean end: $err"
		return 1
	}
}

test_mail_stays_until_a_key_when_ssh_or_aerc_fails() {
	fresh
	answer ssh 1 status 255
	answer ssh 1 err "ssh: connect to host failed"
	# One key press ends the wait; the status is ssh's.
	capture timeout 60 "$MAIL" <<<"x"
	expect_status 255
	expect_err "ssh: connect to host failed"
	expect_err "ended with 255"
	expect_err "Press any key"
	# Without a key it keeps the window open: the command is still waiting.
	fresh
	answer ssh 1 status 1
	status=0
	(sleep 3 | timeout 2 "$MAIL" >/dev/null 2>&1) || status=$?
	[[ $status == 124 ]] || {
		echo "  the command ended (status $status) before a key was pressed"
		return 1
	}
}

tests=(
	test_mail_runs_aerc_on_the_server_with_a_terminal_of_its_own
	test_mail_stays_until_a_key_when_ssh_or_aerc_fails
	test_terminal_detach_closes_the_window
	test_terminal_shows_what_herdr_says
	test_terminal_fast_failures_back_off_to_a_cap
	test_terminal_attaches_again_after_any_other_status
	test_terminal_clears_the_window_before_each_attempt_after_a_wait
	test_terminal_attaches_at_once_after_a_session_and_starts_the_waits_over
	test_terminal_without_herdr_keeps_trying_and_says_why
	test_terminal_two_windows_at_once_are_two_attaches
	test_terminal_saves_the_server_when_no_machine_names_it
	test_terminal_leaves_a_saved_server_as_it_is
	test_terminal_saves_the_server_when_the_list_fails
	test_terminal_does_not_wait_for_the_server_to_be_saved
	test_terminal_waits_for_the_laptops_server
	test_terminal_never_starts_herdr_without_a_server_and_says_why_once
	test_terminal_waits_for_a_server_that_restarts
	test_terminal_attaches_when_the_status_is_unclear
	test_connection_forwards_both_sockets_on_a_connection_of_its_own
	test_connection_checks_the_host_key_whatever_the_configuration_says
	test_connection_refuses_what_is_no_uid
	test_connection_backs_off_quietly_while_the_server_is_away
	test_connection_says_a_new_reason_once
	test_connection_quiet_when_a_forward_fails_each_time
	test_connection_connects_at_once_after_a_drop_and_starts_over
	test_connection_tries_again_after_any_status
	test_connection_without_ssh_keeps_trying_and_says_why_once
	test_connection_needs_a_runtime_directory
	test_connection_leaves_no_file_behind
	test_connection_passes_each_socket_name_as_one_word
	test_connection_two_at_once_keep_apart
)
run_tests "${tests[@]}"
