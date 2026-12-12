#!/usr/bin/env bash
# ravnix-mail: what the mail key runs in its ghostty (modules/glue/terminal.nix):
# aerc on the server, over the ssh alias, with a terminal of its own (`ssh -t`),
# since aerc draws on a terminal and the key's window has none of the server's.
# aerc and ssh both end with 0 on a normal quit. With another status the window
# would close at once and take the reason with it, so it stays until a key is
# pressed.

# Filled in when the command is built (./scripts.nix), a shell word each: the
# ssh to run and the server's ssh alias.
ssh=@ssh@
alias=@alias@

status=0
"$ssh" -t "$alias" aerc || status=$?
if ((status != 0)); then
	printf '\nssh or aerc ended with %s. Press any key to close this window.\n' "$status" >&2
	read -r -n 1 -s || true
	exit "$status"
fi
