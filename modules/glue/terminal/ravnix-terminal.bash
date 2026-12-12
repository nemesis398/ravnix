#!/usr/bin/env bash
# ravnix-terminal: what the main key runs in its ghostty, herdr's client on
# the laptop (modules/glue/terminal.nix). Its sidebar holds two machines:
# Local, the laptop's own herdr server (a user unit), and the server, a
# machine herdr saved over ssh, which herdr connects and reconnects by
# itself. herdr ends with 0 on a detach, which closes the window, and with
# another status when it loses the laptop's own server: then it attaches
# again.
#
# Before each attach it waits for the laptop's herdr server to answer. The
# unit (herdr-server) starts with the graphical session, at the moment the
# login's own window opens, and a herdr that finds no server starts one of
# its own: that one would hold the socket, and the unit would fail against
# it for as long as it runs. So as long as herdr says that none runs, the
# window waits, and after about 5 s says so and names the unit. When herdr
# cannot tell, it attaches, and herdr's own error says why.
#
# The server is saved once, when no machine of the client names its ssh
# alias: `herdr machine add`, in the background, so a window opens at once
# whether the server answers or not. herdr saves nothing when the server
# does not answer; the next window tries again. A machine that names the
# alias, enabled or disabled, renamed or not, is left as it is: what the
# user did with it stands.
#
#   - After a herdr that ran a while, which was attached and lost the
#     connection, at once.
#   - After one that ended at the start, after a wait that doubles from 1 s
#     up to `cap`, so a server that does not come up is not asked every
#     second.
#   - Before each attempt after a wait, it clears the window: it then shows
#     the last attempt's error and one line of this command, not a page of
#     the same error. herdr's own error stays on the screen: it is what says
#     why.
#
# Ctrl+C during a wait ends the command, and the window with it.

# Filled in when the command is built (./scripts.nix), a shell word each:
# the herdr, jq and sleep to run, the server's ssh alias, and the label and
# herdr session the server is saved with.
herdr=@herdr@
jq=@jq@
sleep=@sleep@
alias=@alias@
label=@label@
session=@session@

# A herdr that ran this many seconds was attached.
attached=10
# The longest wait between two attempts, in seconds.
cap=8

saved() {
	# $target is jq's variable, not the shell's.
	# shellcheck disable=SC2016
	"$herdr" machine list --json 2>/dev/null |
		"$jq" -e --arg target "$alias" 'any(.[]; .target == $target)' >/dev/null 2>&1
}
if ! saved; then
	"$herdr" machine add "$alias" --remote-session "$session" --label "$label" \
		</dev/null >/dev/null 2>&1 &
fi

# Whether herdr says that no server runs; false when it cannot say.
absent() {
	"$herdr" status server --json 2>/dev/null |
		"$jq" -e '.running == false' >/dev/null 2>&1
}
wait_for_server() {
	local asked=0 pause=0.2
	while absent; do
		asked=$((asked + 1))
		if ((asked == 25)); then
			pause=1
			printf "ravnix-terminal: waiting for the laptop's herdr server, which does not run: systemctl --user status herdr-server (Ctrl+C closes the window)\n" >&2
		fi
		"$sleep" "$pause"
	done
}

delay=0
while :; do
	wait_for_server
	started=$SECONDS
	status=0
	"$herdr" || status=$?
	if ((status == 0)); then
		exit 0
	fi
	if ((SECONDS - started >= attached)); then
		delay=0
		printf 'ravnix-terminal: herdr ended with %s; attaching again\n' "$status" >&2
		continue
	fi
	if ((delay == 0)); then
		delay=1
	else
		delay=$((delay * 2 > cap ? cap : delay * 2))
	fi
	printf 'ravnix-terminal: herdr ended with %s at the start; trying again in %s s (Ctrl+C closes the window)\n' "$status" "$delay" >&2
	"$sleep" "$delay"
	# The next attempt's error on a clear window: \e[3J drops the
	# scrollback as well, where the earlier ones would pile up.
	printf '\033[H\033[2J\033[3J'
done
