#!/usr/bin/env bash
# Runs the daily loop of the restic job's image (packages/ravnix-restic-job-
# image) against stubs, for tests/deploy/restic-image.nix.
# Usage: restic-job-loop.sh SCRIPT
#
# The state directory of the script is moved into a scratch root. The stubs:
# `date` prints a fake clock; `sleep` moves the clock to the next of a list of
# times and, when the list is used up, ends the loop with SIGTERM, as `docker
# stop` does; `ravnix-restic-job` logs its arguments and RESTIC_JOB_PRUNE and
# exits with $STUB_JOB_RC, or, with STUB_JOB_TERM set, sends the loop SIGTERM
# itself and, on its own SIGTERM, takes a second to clean up, writes
# job-term and exits 143, as the job does when it stops restic.
set -euo pipefail
script=$(realpath -- "${1:?usage: restic-job-loop.sh SCRIPT}")
failed=0
fail() { echo "FAIL (job loop, $tc): $*" >&2; failed=1; }

work=$(mktemp -d -p "${TMPDIR:-/tmp}" job-loop.XXXXXX)
trap 'rm -rf -- "$work"' EXIT
stubs=$work/stubs
mkdir -p "$stubs"
stub() { # NAME, with its body on standard input
  { printf '#!%s\nset -euo pipefail\n' "$BASH"; cat; } > "$stubs/$1"
  chmod +x "$stubs/$1"
}
stub date <<'STUB_EOF'
read -r day time < "$STUB/clock"
case $* in
  +%F) echo "$day" ;;
  +%H:%M) echo "$time" ;;
  *) echo "date stub: unexpected arguments: $*" >&2; exit 2 ;;
esac
STUB_EOF
stub sleep <<'STUB_EOF'
echo "$*" >> "$STUB/sleeps"
if [ -s "$STUB/times" ]; then
  head -n 1 "$STUB/times" > "$STUB/clock"
  sed -i 1d "$STUB/times"
else
  kill -TERM "$PPID"
fi
STUB_EOF
stub ravnix-restic-job <<'STUB_EOF'
echo "$* prune=${RESTIC_JOB_PRUNE-unset}" >> "$STUB/job"
if [ -n "${STUB_JOB_TERM:-}" ]; then
  trap '"$REAL_SLEEP" 1; echo TERM > "$STUB/job-term"; exit 143' TERM
  kill -TERM "$PPID"
  "$REAL_SLEEP" 15 & wait $!
  exit 3
fi
exit "${STUB_JOB_RC:-0}"
STUB_EOF
REAL_SLEEP=$(command -v sleep)
export REAL_SLEEP

# run CASE START TIMES... : runs the loop from START, waking at each of TIMES.
# AT sets RESTIC_JOB_AT; STATE is the last day recorded before the start.
run() {
  tc=$1
  STUB=$work/$tc
  root=$STUB/root
  mkdir -p "$root"
  echo "$2" > "$STUB/clock"
  shift 2
  printf '%s\n' "$@" > "$STUB/times"
  [ $# -gt 0 ] || : > "$STUB/times"
  : > "$STUB/job"
  : > "$STUB/sleeps"
  sed "s|/state/|$root/|g" "$script" > "$STUB/loop.sh"
  [ -z "${STATE:-}" ] || echo "$STATE" > "$root/job.last"
  status=0
  export STUB
  if [ -n "${AT+x}" ]; then export RESTIC_JOB_AT=$AT; else unset RESTIC_JOB_AT; fi
  PATH=$stubs:$PATH RESTIC_JOB_PRUNE=${PRUNE-dry-run} STUB_JOB_RC=${RC:-0} STUB_JOB_TERM=${STUB_JOB_TERM:-} \
    timeout 20 "$BASH" "$STUB/loop.sh" > "$STUB/out" 2> "$STUB/err" || status=$?
  [ "$status" = "${WANT:-0}" ] || { fail "the loop exited $status"; cat "$STUB/out" "$STUB/err" >&2; }
}
runs() { # COUNT: the job ran COUNT times, each as `run --config PATH`
  local n
  n=$(wc -l < "$STUB/job")
  [ "$n" = "$1" ] || fail "the job ran $n times, not $1"
  if [ "$n" -gt 0 ] && grep -vE '^run --config /[^ ]+ prune=dry-run$' "$STUB/job"; then
    fail "the job ran another way"
  fi
}
sleeps_are_60() {
  if grep -vxF 60 "$STUB/sleeps"; then fail "the loop sleeps another time than 60 s"; fi
}

# Two days at the default 03:00: once a day, not before and not twice.
run daily '2026-03-10 01:00' '2026-03-10 02:59' '2026-03-10 03:00' '2026-03-10 03:01' \
  '2026-03-10 23:59' '2026-03-11 00:00' '2026-03-11 02:59' '2026-03-11 03:00' '2026-03-11 03:01'
runs 2
sleeps_are_60
grep -qx 2026-03-11 "$root/job.last" || fail "the last run's day is not recorded"

# RESTIC_JOB_AT moves the time; RESTIC_JOB_PRUNE reaches the job as it is.
AT=05:45 PRUNE=on run at '2026-03-10 05:44' '2026-03-10 05:45'
[ "$(grep -c 'prune=on$' "$STUB/job")" = 1 ] || fail "RESTIC_JOB_PRUNE=on did not reach the job"
AT=05:45 run at-before '2026-03-10 03:00' '2026-03-10 03:01' '2026-03-10 05:44'
runs 0

# A failed run is said, and not repeated every minute.
RC=1 run failure '2026-03-10 02:59' '2026-03-10 03:00' '2026-03-10 03:01' '2026-03-10 03:02'
runs 1
grep -q 'exit 1' "$STUB/err" || fail "a failed run is not reported"

# A restart after the day's run does not run again; one before it waits.
STATE=2026-03-10 run restart-after '2026-03-10 09:00' '2026-03-10 09:01'
runs 0
STATE=2026-03-09 run restart-before '2026-03-10 01:00' '2026-03-10 01:01'
runs 0

# A day it missed (the NAS was off at 03:00) is caught up when it starts.
STATE=2026-03-09 run catch-up '2026-03-10 09:00' '2026-03-10 09:01'
runs 1

# A docker stop during a run reaches the job, and the loop waits for it to
# end, so the job can stop restic and restic remove its lock (bash is PID 1).
STUB_JOB_TERM=1 run term '2026-03-10 03:00'
runs 1
[ -s "$STUB/job-term" ] || fail "the loop ended before the job it sent SIGTERM to"

# A time that is no HH:MM stops it with 2 and runs nothing.
for bad in '3:00' '25:00' '03:60' '0300' 'noon'; do
  AT=$bad WANT=2 run "bad-at-$bad" '2026-03-10 09:00'
  runs 0
  grep -q RESTIC_JOB_AT "$STUB/err" || fail "'$bad' is refused without a message naming RESTIC_JOB_AT"
done

[ "$failed" = 0 ]
