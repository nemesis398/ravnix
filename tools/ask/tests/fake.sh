#!/bin/sh
# The stand-in for the programs that ask starts. A test links it into its own
# directory as wiki, nvidia-smi, journalctl or open. It adds its arguments to
# NAME-log, one per line, ending each call with "--". Then the files beside the
# link say what it does: WHAT-out is printed, WHAT-fail is printed as an error
# with exit status 1, and with WHAT-slow a child of it waits two seconds and
# leaves WHAT-late. WHAT is NAME, and search or refresh for wiki.
dir=${0%/*}
name=${0##*/}
{
	for word in "$@"; do
		printf '%s\n' "$word"
	done
	echo "--"
} >>"$dir/$name-log"
what=$name
if [ "$name" = wiki ]; then
	what=search
	if [ "$5" = refresh ]; then
		what=refresh
	fi
fi
if [ -e "$dir/$what-slow" ]; then
	(
		sleep 2
		: >"$dir/$what-late"
	) &
	wait
fi
if [ -e "$dir/$what-out" ]; then
	cat "$dir/$what-out"
fi
if [ -e "$dir/$what-fail" ]; then
	cat "$dir/$what-fail" >&2
	exit 1
fi
