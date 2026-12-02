# shellcheck shell=bash
# ravnix-restic-job-daily: runs `ravnix-restic-job run` once a day at
# RESTIC_JOB_AT (HH:MM in the container's TZ, 03:00 without it), then sleeps.
# The day of the last run is kept in the state directory, written before the
# run, so a failing run is not repeated every minute and a restart after the
# day's run does not run again; a day missed while the container was down is
# caught up when it starts. RESTIC_JOB_PRUNE reaches the job as it is.
# The paths are the container's; @config@ is the job's config, rendered by
# the image.

at=${RESTIC_JOB_AT:-03:00}
if [[ ! $at =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]]; then
  echo "restic-job: RESTIC_JOB_AT must be HH:MM, not '$at'" >&2
  exit 2
fi
state=/state/job.last
child=
# A docker stop sends SIGTERM to this shell, PID 1, and to nothing else: it
# goes on to the job, and the shell waits for the job to end, so the job can
# ask restic to end and restic can remove its lock (the compose file gives
# the container two minutes).
stop() {
  if [ -n "$child" ]; then
    kill -TERM "$child" 2>/dev/null
    wait "$child" 2>/dev/null
  fi
  exit 0
}
trap stop TERM INT
echo "restic-job: daily at $at ${TZ:-UTC}"
while :; do
  today=$(date +%F)
  if [[ ! $(date +%H:%M) < $at && $(cat "$state" 2>/dev/null) != "$today" ]]; then
    echo "$today" > "$state" || { echo "restic-job: cannot write $state" >&2; exit 1; }
    ravnix-restic-job run --config @config@ & child=$!
    rc=0
    wait "$child" || rc=$?
    child=
    if [ "$rc" = 0 ]; then
      echo "restic-job: run of $today done"
    else
      echo "restic-job: run of $today failed, exit $rc" >&2
    fi
  fi
  sleep 60 & child=$!
  wait "$child"
  child=
done
