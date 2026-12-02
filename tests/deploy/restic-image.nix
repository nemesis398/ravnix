# packages/ravnix-restic-job-image, the NAS's maintenance image, without a
# container:
#
# - the image builds with the sample retention file and holds what the job
#   needs in /bin (restic, rclone, ravnix-retention, ravnix-restic-job, curl,
#   the entrypoint, coreutils), the time zone database and the CA bundle;
# - it sets no user (the compose names it), TZ Europe/Berlin, PATH=/bin and
#   the retention file and the job's config at the paths the job reads;
# - the job's config is the one of 6.1 with the container's paths, and an
#   `.override` of jobConfig and retentionFile changes what it holds;
# - `ravnix-restic-job check` against that config, with no hosts, ends 0
#   (the unpacked image's own programs, its paths moved into a scratch root);
# - the image's restic, rclone and curl run, its rclone has the internxt
#   backend and `serve restic` takes the job's log flags, and restic's cache is in
#   /state/cache, on the disk, not in the tmpfs /tmp;
# - the entrypoint's loop runs the job daily at RESTIC_JOB_AT (default 03:00),
#   records the day, catches a missed day up, refuses a bad time, and passes
#   a SIGTERM on to the job and waits for it (its loop is run here, against
#   stubs).
{ pkgs, lib, self, system, ... }:
let
  image = self.packages.${system}.ravnix-restic-job-image;
  entrypoint = "${image.entrypoint}/bin/ravnix-restic-job-daily";
  other = image.override {
    jobConfig = {
      hosts = [ "alpha" "bravo" ];
      estate_names = [ "estate-nas" ];
      internxt_remote = "offsite:Backups/estate-other";
      stale_hours = 72;
    };
    retentionFile = pkgs.writeText "other.toml" "[targets.nas]\ndaily = 1\n";
  };
in
pkgs.runCommand "deploy-restic-image"
  { nativeBuildInputs = [ pkgs.jq pkgs.gnutar pkgs.gzip pkgs.coreutils ]; }
  ''
    # The image's programs are symlinks into the store: ${image.env} is their closure.
    failed=0
    fail() { echo "FAIL: $*" >&2; failed=1; }

    mkdir root
    tar -xf ${image} -C root
    jq -e 'length == 1' root/manifest.json > /dev/null || fail "the image is not one image"
    cfg=root/$(jq -r '.[0].Config' root/manifest.json)
    cj() { jq -r "$1" "$cfg"; }
    [ "$(cj '.config.Entrypoint | join(" ")')" = ${entrypoint} ] || fail "the entrypoint is not the daily loop"
    [ "$(cj '.config.User // "none"')" = none ] || fail "the image sets a user"
    for e in PATH=/bin TZ=Europe/Berlin RCLONE_CONFIG=/secrets/rclone.conf \
        RAVNIX_RETENTION_FILE=/etc/ravnix/backups.toml RESTIC_CACHE_DIR=/state/cache; do
      cj '.config.Env[]' | grep -qxF "$e" || fail "the image's environment lacks $e"
    done

    # The files of the image, from its layers.
    mkdir fs
    for layer in $(jq -r '.[0].Layers[]' root/manifest.json); do tar -xf root/$layer -C fs 2>/dev/null; done
    chmod -R u+w fs
    for bin in restic rclone ravnix-retention ravnix-restic-job curl date sleep ravnix-restic-job-daily; do
      [ -e fs/bin/$bin ] || fail "/bin/$bin is not in the image"
    done
    [ -e fs/etc/ravnix/restic-job.json ] || fail "the job's config is not in the image"
    cmp -s fs/etc/ravnix/backups.toml ${image.retentionFile} || fail "the retention file is not the one given"
    [ -d fs/etc/ssl/certs ] && [ -d fs/share/zoneinfo -o -d fs/nix ] || fail "no CA bundle or time zone database"
    [ -d fs/tmp ] || fail "no /tmp"

    # The image's own programs run, and the job's rclone has what the job
    # asks of it: the Internxt backend and the log rotation flags.
    export HOME=$PWD/home RCLONE_CONFIG=/dev/null
    mkdir -p home
    fs/bin/restic version > restic.out 2>&1 || { cat restic.out >&2; fail "/bin/restic version"; }
    fs/bin/rclone help backends > backends.out 2>&1 || { cat backends.out >&2; fail "/bin/rclone help backends"; }
    grep -qw internxt backends.out || fail "the image's rclone has no internxt backend"
    # The log flags are global flags: `serve restic --help` does not list
    # them, `help flags` does, and `serve restic` with them exits 0 where an
    # rclone without them refuses an unknown flag with 2.
    fs/bin/rclone help flags > flags.out 2>&1 || { cat flags.out >&2; fail "/bin/rclone help flags"; }
    grep -q -- --log-file-max-size flags.out || fail "the image's rclone has no --log-file-max-size"
    fs/bin/rclone serve restic --log-file-max-size 1M --log-file-max-backups 1 --help > serve.out 2>&1 ||
      { cat serve.out >&2; fail "the image's rclone serve restic refuses the job's log flags"; }
    fs/bin/curl --version > curl.out 2>&1 || { cat curl.out >&2; fail "/bin/curl --version"; }

    # The config: 6.1's keys with the container's paths.
    jq -e '. == {
      hosts: [], estate_names: [], data_dir: "/data", state_dir: "/state",
      secrets_dir: "/secrets", internxt_remote: "internxt:Backups/sample",
      retention: "ravnix-retention", stale_hours: 48
    }' fs/etc/ravnix/restic-job.json > /dev/null || {
      jq . fs/etc/ravnix/restic-job.json >&2; fail "the default config is not the sample's"; }
    jq -e '.hosts == ["alpha","bravo"] and .data_dir == "/data" and .state_dir == "/state"
      and .secrets_dir == "/secrets" and .stale_hours == 72 and .internxt_remote == "offsite:Backups/estate-other"' \
      ${other.jobConfigFile} > /dev/null || fail ".override of jobConfig did not take"
    grep -q 'daily = 1' ${other.retentionFile} || fail ".override of retentionFile did not take"

    # A job config cannot move the container's paths.
    jq -e '.data_dir == "/data"' ${(image.override { jobConfig.data_dir = "/elsewhere"; }).jobConfigFile} > /dev/null ||
      fail "a jobConfig moved data_dir"

    # `check` with no hosts, with the image's own programs and a scratch root.
    scratch=$PWD/scratch
    mkdir -p $scratch/state $scratch/tmp
    jq --arg s $scratch '.data_dir = $s + "/data" | .state_dir = $s + "/state" | .secrets_dir = $s + "/secrets"' \
      fs/etc/ravnix/restic-job.json > check.json
    mkdir -p $scratch/data $scratch/secrets
    echo test > $scratch/secrets/internxt.pass
    PATH=$PWD/fs/bin TMPDIR=$scratch/tmp RCLONE_CONFIG=$scratch/secrets/rclone.conf \
      RAVNIX_RETENTION_FILE=$PWD/fs/etc/ravnix/backups.toml \
      ravnix-restic-job check --config check.json > check.out 2> check.err || {
        echo "ravnix-restic-job check exited $?" >&2; cat check.err >&2; fail "check with no hosts"; }

    # The entrypoint's loop.
    bash ${./helpers/restic-job-loop.sh} ${entrypoint} || fail "the entrypoint's loop"

    [ "$failed" = 0 ] || exit 1
    touch $out
  ''
