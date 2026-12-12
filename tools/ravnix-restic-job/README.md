# ravnix-restic-job

The NAS's maintenance job for the hosts' restic repositories. For each host
it knows, it copies the host's snapshots from the host's repository on the
NAS into the one Internxt repository the estate shares, records them in the
host's ledger, and then prunes the host's repository on the NAS and the
host's snapshots on Internxt by the retention file. The design is
`deploy/compose/restic/README.md`, "Pruning and the copy to Internxt
(Step 6)"; this tool is its run logic.

```sh
ravnix-restic-job run --config FILE
ravnix-restic-job check --config FILE
```

`run` does the whole job. `check` makes the same checks (the names, the
lock, rclone, the chunker polynomials, the ledger, the retention flags) and
copies, forgets, writes and reports nothing.

## The config

`FILE` is a JSON object with these keys; any other key is refused:

| Key | What it is |
| --- | --- |
| `hosts` | the host names, a list; each has its repository at `data_dir/HOST` |
| `estate_names` | the names other jobs back up under into the Internxt repository, the NAS's own among them; no host may have one |
| `data_dir` | the directory that holds one repository per host |
| `state_dir` | the job's state: the ledgers in `copied/HOST` and the lock file `lock` |
| `secrets_dir` | `HOST.pass` per host, `internxt.pass`, and optionally `kuma-push-url` |
| `internxt_remote` | the rclone remote of the Internxt repository, as `REMOTE:PATH` |
| `retention` | the path of `ravnix-retention`, or its name on the `PATH` |
| `stale_hours` | how old a host's newest snapshot may be, 1 to 8760; 48 when left out |
| `min_free_gib` | the free space in GiB Internxt must keep, 0 to 1048576; below it no host runs. Left out or 0: no limit |
| `warn_free_gib` | the free space in GiB below which the run reports a warning, 0 to 1048576. Left out or 0: none. Below `min_free_gib` and not 0 is refused |

Every key but `stale_hours`, `min_free_gib` and `warn_free_gib` is required,
and the strings must not be empty. The two limits are whole numbers (a
string, a fraction or a negative number is refused, naming the key).
A host name is letters, digits, `.`, `-` and `_`, not starting with `.` or
`-`, at most 253 bytes: it names a file and a directory and goes into
restic's arguments. The name `internxt` is refused, since its password file
would be `internxt.pass`, the Internxt repository's.

`kuma-push-url` holds the Uptime Kuma push URL without a query (no
`?status=...`). Every repository password reaches restic through
`--password-file` or `--from-password-file`, never in an argument.

The environment:

- `RESTIC_JOB_PRUNE=on` prunes for real (`--prune`). Any other value, and no
  value, is a dry run (`--dry-run`). Only the forget is a dry run; the copy
  and the ledger write happen either way.
- `RCLONE_CONFIG` is read by rclone as usual. rclone writes a refreshed
  token into it, so the file must be writable.
- `TMPDIR` is where rclone's socket goes, `/tmp` without it.
- `PATH` must hold `restic`, `rclone` and, for the report, `curl`.

## Exit codes

| Exit | Means |
| --- | --- |
| 0 | every host is fine, or the config names no host |
| 1 | a host failed or is stale, Internxt could not be reached, or its free space is below `min_free_gib` or cannot be read (a free space below `warn_free_gib` alone does not change the exit) |
| 2 | bad usage, a config that cannot be read or is wrong (also a limit that is not a whole number from 0 to 1048576, and a `warn_free_gib` below `min_free_gib`), or a check before any host: the host name `internxt`, a name twice in `hosts`, a host that is one of `estate_names`, another run holding the lock, a missing `state_dir`, `restic`, `rclone`, `retention` or `internxt.pass` |

## The order of a run

Before any host, the job refuses with exit 2 on the host name `internxt`, a
host named twice, a host
that is one of the estate's names, or a lock another run holds (`flock` on
`state_dir/lock`, held until the job ends). A config with no hosts ends
there with exit 0, starting nothing.

Then, when `min_free_gib` or `warn_free_gib` is set (see "The free space"),
the free-space guard runs `rclone about REMOTE: --json` and waits for it to
end, before rclone serve starts, since both may write `rclone.conf`.

Then it starts `rclone serve restic --addr unix://SOCK` for
`internxt_remote`, with the socket and rclone's log in a private directory
under `TMPDIR`, and waits up to 120 s for the socket to take a connection.
rclone logs at `--log-level NOTICE` into `--log-file rclone.log`, which it
rotates at 1 MiB keeping one old log (`--log-file-max-size 1M
--log-file-max-backups 1`, flags of rclone's recent releases; 1.75 has
them, and an rclone without them exits at once), so the log holds at most
about 2 MiB; its standard output and error go to `rclone.out`, which gets
only what comes before the log is open and a panic. An rclone that exits
first fails at once, with the end of both. restic
reaches Internxt at `rest:http+unix://SOCK:/` with `-o
rest.connections=4`; its own `rclone:` backend does not work with Internxt
(`deploy/compose/restic/README.md`). If rclone does not listen, no host
runs, each is reported as `internxt unreachable`, and the exit is 1. At the
end of the run rclone is asked to stop, killed after 30 s, and its
directory removed.

Then each host in the order of `hosts`. A host's failure ends that host's
steps and never stops the next host:

1. Its repository directory and password file exist. **The stale locks**:
   `restic unlock` on its NAS repository and on Internxt, without
   `--remove-all`, so only stale locks go (a lock not refreshed for 30
   minutes, or whose process on this machine is gone) and a live run's or
   backup's lock stays. A restic that was killed leaves its exclusive lock,
   which on the shared Internxt repository would block every later copy and
   the other machines' backups. A failed unlock is a warning, and the host
   goes on. Then its NAS snapshots are listed. The staleness (step 8) is
   read from this list.
2. **The chunker polynomial.** `restic cat config --json` of `data_dir/HOST`
   must give the same `chunker_polynomial` as the Internxt repository's
   (read once per run), else the host is refused: a copy would store every
   snapshot again in full.
3. **The ledger check** (below).
4. **The copy.** `restic -r INTERNXT copy --from-repo data_dir/HOST --host
   HOST`. A failed copy prunes nothing.
5. **The ledger write** (below). A failed write prunes nothing.
6. **The retention flags.** `ravnix-retention flags --target nas --host
   HOST` and `--target internxt`, each forget with its own target's. A
   non-zero exit fails the host before either forget runs, and so do flags
   that hold anything but exactly one host selector `--host HOST`: no
   `--host`, a second `--host`, `--host=...` or `-H`.
7. **The prunes.** `restic forget --retry-lock 30m FLAGS --prune` (or
   `--dry-run`) on the NAS repository, then the same on Internxt with the
   Internxt flags. A failed NAS forget skips the Internxt one.
8. **The staleness.** A host whose newest snapshot on the NAS is older than
   `stale_hours`, or which has none, fails, after its copy and prune.

Every restic call but `cat config` and `unlock` takes `--retry-lock 30m`.
A copy or a forget may run for 24 hours, every other call for 30 minutes.
A call over its time, or that prints more than 64 MiB, gets SIGINT, on
which restic removes its lock and ends, and SIGKILL if it has not ended 30
s later.

`check` runs steps 1 to 3 and 6 and the staleness, and nothing else: it
removes no lock either.

## The free space

Internxt must keep room, and a job that writes there asks first. With
`min_free_gib` or `warn_free_gib` set, `run` and `check` run `rclone about
REMOTE: --json` before rclone serve, with `REMOTE` the part of
`internxt_remote` before the first colon, under the short timeout (30
minutes), and no retry. It must have ended before `rclone serve restic`
starts. Without the keys, or with both 0, rclone is not asked. The compare is
in bytes, on `free`, with a GiB of 2^30 bytes:

- **Below `min_free_gib`**, or no answer: no restic and no rclone serve runs.
  Every host is reported as `internxt below N GiB free` (N is the minimum),
  the exit is 1 and the push is `down`. The log says how much was free.
- **`about` fails**, prints no JSON, prints JSON without a whole number
  `free` of 0 or more, prints more than 1 MiB, or takes longer than the
  timeout (it is interrupted): the same, with `internxt free space
  unreadable` and rclone's own words in the log.
- **A stop signal** during `about`: nothing runs, the hosts are `not run
  (stopped)`, as for any stop.
- **Below `warn_free_gib`** (and not below the minimum): the hosts run as
  usual, the log has a warning, and the report gets one more item, last,
  `internxt low: N GiB free` (N rounded down), pushed as `down`. The exit is
  what the hosts make it.
- Exactly on a limit is not below it.

`check` reports the same items on standard output and pushes nothing.

## Stopping

SIGTERM or SIGINT (a `docker stop`, which the image's entrypoint passes on
and then waits for) stops a run: the running restic gets SIGINT and 30 s to
end before SIGKILL, no further restic call and no further host starts,
rclone is asked to stop and killed after 30 s, and the report goes out with
`stopped: ` before its items, the interrupted host as `stopped` and the
hosts after it as `not run (stopped)`. The exit is 1. The ledger is never
half written (below). A lock that a killed restic leaves is stale, and the
next run's unlock removes it.

## The ledger

`state_dir/copied/HOST` holds the full Internxt id of every snapshot of the
host that the job has copied there, one per line, sorted. It tells the
host's own copies from another machine's snapshots under the same name,
after the NAS has let the originals go.

The check before the copy:

- **No ledger, nothing on Internxt** for `--host HOST`: the job starts an
  empty ledger (in `check`, it only says so).
- **No ledger, but snapshots on Internxt**: the host is refused, and the
  message names the three ways out: restore the ledger from the backup of
  the state directory; or, once every one of them is checked to be this
  host's, write their ids into it (`restic snapshots --host HOST --json` on
  the Internxt repository); or give the host another name. No empty ledger
  is started.
- **A ledger**: every Internxt snapshot of the host must be in it, or have
  as its `original` the id of a snapshot still in `data_dir/HOST`. The
  second is the host's own copy that a run made and did not record, because
  it stopped between the copy and the ledger write. Anything else is a
  foreign snapshot, and nothing is copied or pruned for the host.

A NAS snapshot that is itself a copy is matched by its own `original`,
since `restic copy` keeps the first original. A ledger line that is not a
full snapshot id fails the host (`ledger unreadable`).

The write after the copy lists the NAS repository and the host's Internxt
snapshots again and applies the same rule to them: each must be in the
ledger or have as its `original` a snapshot of `data_dir/HOST` in either
NAS listing (this run's copies are; a backup that landed on the NAS during
the copy is in the second listing, and so is the copy restic made of it). A snapshot
that came in under the name during the copy is a foreign snapshot: the host
fails before the ledger is written and before any forget. Otherwise the new
ledger is exactly the old set, plus the ids of the copies, minus the ids
Internxt no longer lists. It goes to
`copied/.HOST.new`, is synced, and is renamed over the old file, so a stop
leaves the old ledger or the new one, never half of one.

## The report

After a `run`, when `secrets_dir/kuma-push-url` exists, the job calls the
URL with `status=up` (every host fine) or `status=down`, and `msg`, one
item per host joined by `, `: `huginn ok`, `muninn stale 52h`, `alpha copy
failed`, `bravo no snapshot`, then `internxt low: 212 GiB free` when the free
space is below `warn_free_gib`, which makes the push `down` with every host ok. The message is URL-encoded. The URL reaches
`curl` on its standard input (`--config -`), never in an argument, since
its path is the monitor's secret. A push that fails, a URL with a query or
a blank, and a missing `curl` are warnings; the exit stays what the hosts
make it. Without the file, standard output says that no report goes out.
The same line goes to standard output, and the reasons go to standard
error, one per failure.

## Tests

`nix build .#checks.x86_64-linux.ravnix-restic-job-tests` runs 55 tests
against fake `restic`, `rclone`, `curl` and `ravnix-retention` programs on the `PATH` that
record their arguments and answer from fixtures (`tests/fakes.odin`). The
fake `restic` refuses a password file other than the repository's own, and
the fake `ravnix-retention` gives each target different flags. The
bench (`bench/config.json`) checks a config with no hosts.

## Findings not fixed

- **A run refused before any host pushes nothing.** A wrong config, a held
  lock or a missing program exits 2 without a report, so Uptime Kuma sees
  only a missing push and alerts on its own heartbeat timeout.
- **A SIGKILL leaves locks.** A job killed outright (SIGKILL, or a `docker
  stop` that outlasts the grace) leaves rclone and its private directory
  until the container ends, and restic's lock in the repository it held.
  The job's own lock goes with it, and the next run's unlock removes the
  restic lock once it is stale; until then the shared Internxt repository's
  writers wait for it, up to 30 minutes after its last refresh.
- **Internxt's polynomial is read once per run.** When that read fails, every
  host of the run fails with `internxt unreadable`, also those after a
  passing moment.
- **Staleness reads only the NAS.** A host whose copy fails day after day is
  reported by that failure, not by the age of its newest copy on Internxt.
- **`check` needs the network and the lock.** It starts rclone and lists
  Internxt, so it fails without Internxt, and it waits for no running job:
  it exits 2 while a run holds the lock.
- **The bench measures little.** Its `PATH` holds no programs, so it checks
  a config of no hosts and measures reading the config, not a run.
- **rclone's output file has no cap.** `rclone.out` gets only what rclone
  prints before its log is open and a panic, so it stays small, but nothing
  but rclone's own behavior bounds it.
