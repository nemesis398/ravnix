# restic: the NAS's side of the backups

Every ravnix host backs its home up to the rest-server of
`docker-compose.yaml`, on the NAS, and to nothing else
(`modules/common/backup.nix`, `ravnix.backup.nas`). The NAS keeps one
repository per host in the shared folder `restic`, prunes each by the
retention file, and copies every host's snapshots into the one restic
repository on Internxt that the whole estate shares. No host has the
Internxt credential, and no host can delete anything on the NAS.

```
huginn ──┐  restic backup, append-only        NAS                       Internxt
         ├──────────────────────────────▶  /volume1/restic/HOST  ──copy──▶  estate repo
muninn ──┘  (LAN, or NetBird's route)        prune by nas policy          prune by internxt
                                                                         policy, --host HOST
```

The hosts find the server through the service registry, as they find the
Nix cache and builder: `ravnix.services.restic-server = { enable = true;
host = "<the NAS in ravnix.hosts>"; port = <RESTIC_PORT>; }`. A host's
repository is derived from it, `rest:<url>/<host>/`, so a new address of
the NAS is a change of one line.

**One name per host.** `ravnix.backup.nas.host` is the name the snapshots
carry, the repository's path (`/volume1/restic/HOST`), the login's user in
`htpasswd`, the retention file's `[targets.<target>.hosts.<host>]`, and the
`--host` of every job below. The module derives the path and the user from
it, so they cannot differ; it refuses a name that `ravnix.hosts` gives to
a machine that is not a ravnix host, such as the NAS, which may back
itself up under its own name into the same Internxt repository.

What exists: the server (`docker-compose.yaml`), the host side, and
`ravnix-retention` (`tools/ravnix-retention`), which turns the retention
file into the flags of `restic forget`; `ravnix-restic-job`
(`tools/ravnix-restic-job`), the NAS's copy and prune job, and its image and
the compose service `job` (`packages/ravnix-restic-job-image`). What follows
is the deploy (Step 5, not done yet) and the design of the job (Step 6, whose
tool and image are built and not yet deployed).

## Deploy (Step 5)

1. **The share.** Make the UGOS shared folder `restic` and note its owner's
   uid and gid. Make `/volume1/docker/restic/` for the compose file, its
   `.env` (the variables in the compose file's header) and `htpasswd`,
   readable by that owner only.
2. **The logins.** One line per host, `HOST:BCRYPT`, where `HOST` is the
   host's `ravnix.backup.nas.host` and the password is its `loginItem`'s
   from Bitwarden: `htpasswd -B -i htpasswd HOST`, the password on standard
   input from `rbw get` on a machine that has the vault, never on a command
   line. With `--private-repos` the user reaches only `/HOST/`, the path the
   module derives.
3. **The repositories, on the NAS.** A host never runs `restic init`. Each
   host's repository is made beside the server, with the chunker parameters
   of the Internxt repository, so that `restic copy` deduplicates into it
   (below):

   ```sh
   restic init --repo /data/HOST --from-repo INTERNXT --copy-chunker-params
   ```

   with the host's repository password (its `passwordItem`) and the Internxt
   repository's password, both from the maintenance container's secrets.
4. **The server.** `docker compose up -d`. The NAS's firewall allows the port
   from the LAN and the NetBird range only; the router forwards nothing.
   The same `up` starts the service `job` (Step 6), so before it: load the
   job's image (`docker load < result`, from the private flake's build,
   below) and set its tag in `RESTIC_JOB_IMAGE` in `.env`, without which
   compose stops with an error naming it; and make `state/` and `secrets/`
   beside the compose file, owned by `RESTIC_UID` and readable by it alone
   (`mkdir -p state secrets`, `chown RESTIC_UID:RESTIC_GID state secrets`,
   `chmod 700 state secrets`). A directory that does not exist Docker makes
   itself, owned by root, and then the job can write neither its ledger nor
   restic's cache, and rclone not its refreshed token.
5. **The root-only file, on each host with `secrets = "file"`** (muninn).
   The two secrets are in a file only root can read, written once from the
   password manager, without a secret in a command line, the environment
   or the shell's history. The command writes the file only when both
   items gave a password, each on its own line; a locked vault, an item
   rbw cannot get or one without a password leave the old file as it was:

   ```sh
   rbw unlock && sudo -v && (
     set -euo pipefail
     f=/var/lib/ravnix/backup-secrets
     sudo install -d -m 700 -- "$(dirname -- "$f")"
     trap 'sudo rm -f -- "$f.new"' EXIT
     { printf 'repository='; rbw get -- "<passwordItem>"
       printf 'login='; rbw get -- "<loginItem>"; } |
       sudo install -m 600 /dev/stdin "$f.new"
     sudo awk 'NR == 1 && /^repository=./ { r = 1 }
       NR == 2 && /^login=./ { l = 1 }
       END { exit !(NR == 2 && r && l) }' "$f.new"
     sudo mv -f -- "$f.new" "$f"
   )
   ```

   This is a deliberate exception to secrets from rbw at runtime, the same
   as the Nix builder's key (`ravnix.nixBuilder.sshKey`): the backup runs
   unattended while rbw is locked, so the secrets have to be on disk. The
   system unit `ravnix-backup` refuses the file unless it is root's and
   mode 600, loads it as a systemd credential, and runs the backup under a
   UID of its own (`DynamicUser=`) that reads the home through
   `CAP_DAC_READ_SEARCH` alone, so the login user's processes, agents
   among them, cannot read the file or the credential.

   On muninn's container shape only `/home` outlives an image swap, and
   the default `/var/lib/ravnix/backup-secrets` is gone with every new
   image: set `secretsFile` in a directory of root's beside the home, as
   sshd's host key is (`/home/.muninn-ssh`), for example
   `/home/.ravnix/backup-secrets`, and run the command with that path in
   `f`. `ravnix.backup.nas.secretsFile` has the rest.
6. **Verify**, from each host, and record the output in the private flake:
   - `systemctl --user start ravnix-backup` (with rbw) or `sudo systemctl
     start ravnix-backup` (with the file), then `restic snapshots` on the
     NAS shows the host's snapshot with its `host` name;
   - a forget is refused: with the host's login,
     `restic -r REPOSITORY forget SNAPSHOT` fails (the server answers 403),
     and the snapshot is still listed;
   - another host's repository is refused: `restic -r
     rest:http://NAS:PORT/OTHER/ snapshots` with this host's login fails.

   `tests/common/backup.nix` shows all three against a rest-server with the
   compose file's flags, in the sandbox; the deploy shows them on the NAS.
7. **Before the job's first run for a host**, look in the Internxt
   repository for snapshots under its name: `restic -r INTERNXT snapshots
   --host HOST`. None: the ledger starts empty. Some, as an older setup
   that backed machines up to Internxt directly, which ravnix replaces,
   may have left: the job refuses to start for the host until one of these
   is done, by hand and decided by the owner:
   - **adopt them**, when they are this machine's own older backups: put
     their ids into the ledger (`restic -r INTERNXT snapshots --host HOST
     --json | jq -r '.[].id'`). From then on the Internxt prune thins them
     with the new ones as one group (`--group-by host`); run it with
     `--dry-run` first and record what it would delete;
   - **forget them**, by id, after a `--dry-run`, when they are not worth
     keeping;
   - **give the host another name**, when they belong to someone else:
     `ravnix.backup.nas.host` with `ignoreHostName = true`, and that name
     in the retention file, `htpasswd` and the job's list.

## Pruning and the copy to Internxt (Step 6)

One maintenance container, the service `job` of the compose file, does both
jobs. It opens the repositories in `RESTIC_DATA_DIR` directly, not through
the rest-server, which stays append-only: no endpoint on the network can
delete. The run logic is the Odin tool `ravnix-restic-job`
(`tools/ravnix-restic-job/README.md` has its config keys, exit codes and
ledger rules and wins where this section is shorter); this section says how
it is deployed and why.

**The image.** The NAS has no Nix, so the container is an image that Nix
builds with its whole closure (`dockerTools.buildLayeredImage`,
`packages/ravnix-restic-job-image`): restic, rclone, `ravnix-restic-job`,
`ravnix-retention`, curl, coreutils, the time zone database, the CA bundle,
the retention file and the job's config. The private flake builds it, since
the hosts and the retention file are its own, from the function ravnix
exports:

```nix
ravnix.packages.${system}.ravnix-restic-job-image.override {
  retentionFile = ./backups.toml;
  jobConfig = {
    hosts = [ "huginn" "muninn" ];       # the hosts' ravnix.backup.nas.host
    estate_names = [ "the-nas" ];        # other jobs' names in the Internxt repository
    internxt_remote = "internxt:Backups/restic";
  };
}
```

`jobConfig` takes the keys of the tool's config (`stale_hours` too, and
`min_free_gib` and `warn_free_gib`, the free space on Internxt below which
no host runs and below which the report says so; neither is set by itself)
but not `data_dir`, `state_dir`, `secrets_dir` or `retention`: the image
renders those with the container's paths, `/data`, `/state` and `/secrets`.
A change of the hosts or of the retention file is a new image, and so a new
tag in `RESTIC_JOB_IMAGE`. The deploy loads it with `docker load < result`,
as the muninn image is loaded; compose never pulls it. A plain `nix build
.#ravnix-restic-job-image` builds one with a sample retention file and no
hosts, which the check `deploy-restic-image` runs `ravnix-restic-job check`
in.

**The schedule.** The image's entrypoint is a Bash loop, as the Paperless
exporter's is: it runs `ravnix-restic-job run` once a day at `RESTIC_JOB_AT`
(default `03:00`, in `Europe/Berlin`), writes the day to `state/job.last`
before the run, so a failing run is not repeated every minute and a restart
after the day's run does not run again, and catches up a day it missed while
the container was down. The hosts back up at their `onCalendar` plus up to
10 minutes; set `RESTIC_JOB_AT` after that window and before the NAS's own
`restic-offsite` (05:15 UTC), which shares the Internxt repository: a copy
or a prune waits for the other's lock (`--retry-lock 30m`) but the two are
better apart.

**The secrets** stay on the NAS in `secrets/`, beside the compose file, in
files only `RESTIC_UID` reads, written by the deploy from Bitwarden:
`HOST.pass` per host (that host's repository password), `internxt.pass`
(the Internxt repository's), `rclone.conf` (the remote of
`internxt_remote`; rclone writes a refreshed token into it, so the job's
copy is writable and the estate's other jobs keep their own) and optionally
`kuma-push-url`. The job runs as `RESTIC_UID`, never as root, because the
repositories belong to that uid. No host gets any of them. restic's cache
is in `state/cache` (`RESTIC_CACHE_DIR=/state/cache` in the image), on the
disk: `/tmp` is a tmpfs in RAM, and the cache grows with the repositories
and saves Internxt reads from one run to the next.

**The Internxt repository** is reached only through `rclone serve restic
--addr unix://SOCK`, which the job starts for its run, and `rest:http+unix://
SOCK:/` with `-o rest.connections=4`; restic's own `rclone:` backend does
not work with Internxt. Its chunker polynomial is `2b5f81c3e94a07`, as both
NAS repositories'.

**The hosts it knows.** The config lists the host names, and the job
refuses to run, naming the problem, when:

- a name is in the list twice: two machines under one name would be
  pruned as one group, `--group-by host`, and one machine's dailies would
  push out the other's;
- a name is one of `estate_names`: a name that another job backs up under
  into the Internxt repository, the NAS's own host name among them (the
  estate's offsite job forgets with `--host <the NAS's name> --group-by
  host`);
- a name has snapshots in the Internxt repository that this job did not
  copy: another machine is using it. "Did not copy" is read from a ledger,
  not from the NAS repository: one file per host, `state/copied/HOST`
  (`/state/copied/HOST` in the container), beside the job's secrets and
  outside what the rest-server serves, with the Internxt id of every
  snapshot the job has copied there. Every Internxt snapshot of
  `restic snapshots --host HOST` must be in it, or have as its `original`
  the id of a snapshot that is still in `/data/HOST`. The second is a copy
  of the host's own that a run made and did not get to record, because it
  stopped between the copy and the ledger write; without it, one such stop
  would refuse the host for good. The next run's ledger write records it.

  Why a ledger. Internxt keeps snapshots the NAS has already let go (12
  monthlies and 2 yearlies against the NAS's 6 and 0), so after about half
  a year a comparison with the NAS repository's ids would take the host's
  own old monthlies for another machine's and stop its copy and prune for
  good. A comparison only with snapshots newer than the host's oldest on
  the NAS would not, but it would miss exactly the snapshots that matter:
  another machine's, or an older setup's, from before that date, and it
  hangs on snapshot times that each host's clock sets. The ledger is exact.
  Its cost is state. The job writes it right after each copy, before
  anything is pruned, as exactly this set: the old ledger, plus this run's
  copies (the ids of the Internxt snapshots whose `original` is a snapshot
  of `/data/HOST`), minus the ids that `restic snapshots --host HOST` on
  Internxt no longer lists, because the Internxt prune has forgotten them.
  Nothing else enters it, and nothing else leaves it. It goes to a new file
  that is renamed over the old one, so a stop leaves the old ledger or the
  new one and never half of one. A lost ledger makes every snapshot look
  foreign, so the job refuses, loudly, until it is rebuilt (Deploy, 7).

**One run**, for each host in the order of the config. A host's failure
ends that host's steps and never stops the next host. Each host starts with
`restic unlock` on its NAS repository and on Internxt, without
`--remove-all`, so that only stale locks go: a restic that was killed
leaves its exclusive lock, which on the shared Internxt repository would
block every later copy and the other machines' backups.

1. **The chunker polynomial.** The NAS repository's and the Internxt
   repository's must be equal, else the host is refused ("Checking the
   chunker parameters" below).
2. **The ledger check** above.
3. **Copy first.** `restic -r INTERNXT copy --from-repo /data/HOST --host
   HOST`. restic copies only the snapshots the destination lacks. Copying
   before the NAS prunes means a snapshot that Internxt keeps longer (12
   monthlies against the NAS's 6) has reached Internxt before the NAS lets
   it go, even after days in which the copy failed. A failed copy prunes
   nothing. Then the ledger write; a failed write prunes nothing either.
4. **The flags.** `ravnix-retention flags --target nas --host HOST` and
   `--target internxt`. A non-zero exit, or flags without `--host HOST`,
   fails the host before either forget runs.
5. **Prune the NAS.** `restic -r /data/HOST forget --retry-lock 30m FLAGS
   --prune`. The flags carry `--host HOST --group-by host`.
6. **Prune Internxt.** `restic -r INTERNXT forget --retry-lock 30m FLAGS
   --prune`. `--host` keeps the forget to this host's snapshots in the
   shared repository. The prune that follows is repository-wide, which is
   safe: it removes only data no snapshot of any host refers to, and it
   takes restic's exclusive lock, so it waits for another machine's backup
   or copy that holds its lock. A failed NAS forget skips this one.
7. **The staleness.** A host whose newest snapshot on the NAS is older than
   `stale_hours` (48), or which has none, fails, after its copy and prune.

**Stopping.** A `docker stop` sends SIGTERM to the entrypoint, PID 1,
which passes it on to a running job and waits for it; the compose file
gives the container `stop_grace_period: 2m`. The job asks the running
restic to end with SIGINT, on which restic removes its lock, kills it 30 s
later if it has not, starts nothing more, stops rclone, and reports the run
as `stopped`. The job's own time limits end restic the same way, SIGINT
first. A lock left by a SIGKILL is stale, and the next run's unlock removes
it.

**The dry run is the default.** `RESTIC_JOB_PRUNE` in `.env` is `dry-run`
until it is set to `on`: the forgets run with `--dry-run` instead of
`--prune`, the copy and the ledger write happen. Before the first real
prune, read the output of a dry run for each host and target
(`docker compose logs job`) into the private
flake's deploy notes, and only then set `on`.

**How a run reports.** Uptime Kuma, by a push monitor: when
`secrets/kuma-push-url` exists, the job calls it after every run with
`status=up` or `status=down` and a message of one item per host (`huginn
ok`, `muninn stale 52h`), the URL reaching `curl` on its standard input. The
NAS cannot run `ravnix-notify` (it reads the Matrix token from rbw). Give
the push monitor a heartbeat of 36 hours: the push comes at the end of a
run, so two pushes can lie 24 hours plus the longest run apart, and a run
after some days off, or a first copy to Internxt, takes hours; 36 hours
keeps such a run from alarming, while a day with no run, and a run that
stopped before any host (a wrong config, a held lock, a missing program,
which push nothing), still alarm as a missing push. A host whose newest
snapshot is older than two days is `down` either way. `docker compose logs
job` has the reasons.

### How a host's forget is refused

By the server, not by the host: `--append-only` refuses every DELETE and
every overwrite but a lock file's, so `restic forget` and `restic prune`
fail with 403 whatever the host runs, and its own unit runs neither.
Only the NAS's maintenance container, which opens `/volume1/restic`
directly, can delete. What the host can still do: add rubbish (disk space),
remove lock files, which can make a running prune notice its lock is gone
and stop, and read its own repository.

### Checking the chunker parameters

`restic copy` deduplicates only between repositories with the same chunker
polynomial; with different ones it still copies, but every snapshot is
stored again in full. Each NAS repository is made with
`--copy-chunker-params` from the Internxt repository (Deploy, 3). Before the
first copy, and in the job before each, compare:

```sh
restic -r INTERNXT cat config --json | jq -r .chunker_polynomial
restic -r /data/HOST cat config --json | jq -r .chunker_polynomial
```

They must be equal; the job refuses to copy a host whose polynomial
differs, and says so. A repository made with other parameters cannot be
changed: make a new one with the right ones and `restic copy` the old one
into it, or start fresh.

## Open points

- **The ledger is state.** It must survive like the job's secrets; the
  NAS's own backup should hold `/volume1/docker/restic/state` (the job's
  `./state`). Losing it
  stops the job, never deletes anything.
- **A host name in two places.** Each host's evaluation sees only its own
  `ravnix.backup.nas.host`, so the module cannot see that two hosts chose
  one name; the job's checks above can, and the template says to set the
  value per host, never in me.nix.
- **The estate's other jobs on the Internxt repository** must prune with
  `--host` too. A forget without it, from the estate's existing restic job,
  would apply that job's policy to huginn's and muninn's snapshots. Check
  the existing jobs' commands before the first copy.
- **A locked vault means no backup, where the secrets come from rbw.** A
  host with `ravnix.backup.nas.secrets = "rbw"` (the laptop) fails with
  status 75 while its vault is locked and tries again every 30 minutes.
  The server cannot wait for that: its vault locks 12 hours after each
  unlock (`ravnix.rbw.lockAfter`). So muninn uses `secrets = "file"`, the
  root-only file below, and backs up every day.
- **Plain HTTP on the LAN.** The data is encrypted by restic, and the logins
  open only append-only repositories, but a login can be read on the LAN.
  rest-server takes `--tls` with a certificate if that matters.
- **The image digest.** The compose file pins the tag of the rest-server;
  pin the digest at deploy time. The job's image is loaded, not pulled,
  and has no digest to pin.
- **Findings of the tool, not fixed:** a signal leaves rclone running until
  the container ends; `check` needs the network and the lock; a run refused
  before any host pushes nothing. `tools/ravnix-restic-job/README.md`, "Findings
  not fixed", has the list.
