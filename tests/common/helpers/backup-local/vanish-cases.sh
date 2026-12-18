#!/usr/bin/env bash
# vanish-cases.sh FIXTURE: ravnix-backup-local-gaps against what a real restic
# says about files that vanish while it runs, that nobody may read, and both.
# The VM test common-backup-local runs it as a user other than root (root
# reads a file of mode 000 all the same) in a scratch directory, because the
# Nix sandbox answers listxattr with ENOTSUP even for a path that is gone,
# and restic then never notices a vanished file.
#
# It ends by comparing restic's words about the vanished file, with the tree
# written as @tree@, to FIXTURE, which the sandbox check
# common-backup-local-scripts feeds to ravnix-backup-local-gaps in turn.
set -uo pipefail
fixture=$1
die() { echo "vanish-cases: $*" >&2; exit 1; }

export RESTIC_REPOSITORY=$PWD/repository RESTIC_PASSWORD=x RESTIC_CACHE_DIR=$PWD/cache
restic init >/dev/null || die "restic init failed"
tree=$PWD/tree
# backup [COMMAND ARGUMENTS]: one run over a new tree, with the command while
# it stands still. Its two readers are busy with two huge files, so it has
# opened the third one and waits with it. It sets rc to restic's status and
# gaps to the program's, and writes what they said to errors and said.
backup() {
  local i pid
  rm -rf -- "$tree"
  mkdir -p "$tree"/5
  for i in 3 4 5/file 6; do echo "$i" >"$tree/$i"; done
  truncate -s 8G "$tree"/{1,2}
  restic backup --json --quiet -- "$tree" >/dev/null 2>errors &
  pid=$!
  for ((i = 0; ; i++)); do
    if [ -n "$(find "/proc/$pid/fd" -lname "$tree/3" 2>/dev/null)" ]; then break; fi
    [ "$i" -lt 3000 ] || die "restic never waited with the third file"
    sleep 0.01
  done
  kill -STOP "$pid"
  "$@"
  truncate -s 0 "$tree"/{1,2}
  kill -CONT "$pid"
  rc=0 gaps=0
  wait "$pid" || rc=$?
  ravnix-backup-local-gaps errors 2>said || gaps=$?
}
ended() { [ "$rc $gaps" = "$1" ] || die "line ${BASH_LINENO[0]}: restic and gaps ended with $rc $gaps, not $1: $(cat errors)"; }

# Gone before restic came to them: not even a message.
backup rm -r "$tree"/{4,5,6}
ended "0 1"
[ ! -s errors ] || die "restic said something: $(cat errors)"
# Gone while it waited.
backup rm "$tree"/{3,4}
ended "3 0"
grep -qF "$tree/3: no such file or directory" said || die "gaps does not name the file: $(cat said)"
sed "s|$tree|@tree@|g" errors >vanished
# Nobody may read it.
backup chmod 000 "$tree/4"
ended "3 1"
grep -qxF "open $tree/4: permission denied" said || die "gaps does not name the file: $(cat said)"
both() { rm "$tree/3"; chmod 000 "$tree/6"; }
backup both
ended "3 1"

cmp -s vanished "$fixture" || die "restic says other words about a vanished file than $fixture:
$(diff "$fixture" vanished)"
echo "vanish-cases: all passed"
