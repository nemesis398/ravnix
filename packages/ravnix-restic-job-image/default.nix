# The OCI image of the NAS's maintenance job (tools/ravnix-restic-job), for the
# service `job` of deploy/compose/restic. It holds restic, rclone, the job,
# ravnix-retention, curl, coreutils, the time zone database and the CA bundle,
# and an entrypoint that runs the job daily at RESTIC_JOB_AT (default 03:00).
# It sets no user: the service runs as RESTIC_UID:RESTIC_GID, the owner of the
# repositories, who need not exist in the image; /tmp is open to every UID.
#
# The private flake builds its own, since the retention file and the hosts are
# its own:
#
#   ravnix.packages.${system}.ravnix-restic-job-image.override {
#     retentionFile = ./backups.toml;
#     jobConfig = {
#       hosts = [ ... ]; estate_names = [ ... ]; internxt_remote = "...";
#       min_free_gib = ...; warn_free_gib = ...;  # optional, 0 or left out: no limit
#     };
#   }
#
# jobConfig takes the keys of tools/ravnix-restic-job/README.md but data_dir,
# state_dir, secrets_dir and retention, which are the container's (/data, /state,
# /secrets) and cannot be moved. The defaults are a sample with no hosts, which
# `ravnix-restic-job check` accepts.
#
# Build and load (the tag is the one RESTIC_JOB_IMAGE names):
#   nix build .#ravnix-restic-job-image
#   docker load < result
{
  lib,
  dockerTools,
  buildEnv,
  writeShellApplication,
  writeText,
  tzdata,
  cacert,
  coreutils,
  curl,
  restic,
  rclone,
  ravnix,
  retentionFile ? ./sample-backups.toml,
  jobConfig ? {
    hosts = [ ];
    estate_names = [ ];
    internxt_remote = "internxt:Backups/sample";
  },
}:
let
  config = {
    stale_hours = 48;
  }
  // jobConfig
  // {
    data_dir = "/data";
    state_dir = "/state";
    secrets_dir = "/secrets";
    retention = "ravnix-retention";
  };
  jobConfigFile = writeText "ravnix-restic-job.json" (builtins.toJSON config);

  # Everything it needs comes from the image's PATH (/bin), so no runtime
  # inputs here: a test puts stubs on the PATH.
  entrypoint = writeShellApplication {
    name = "ravnix-restic-job-daily";
    bashOptions = [ ];
    runtimeInputs = [ ];
    text = builtins.replaceStrings [ "@config@" ] [ "/etc/ravnix/restic-job.json" ] (
      builtins.readFile ./daily.sh
    );
  };

  env = buildEnv {
    name = "ravnix-restic-job-env";
    paths = [
      restic
      rclone
      curl
      coreutils
      ravnix.ravnix-restic-job
      ravnix.ravnix-retention
      entrypoint
    ];
  };

  image = dockerTools.buildLayeredImage {
    name = "ravnix-restic-job";
    tag = "1";
    contents = [
      env
      tzdata
      cacert
    ];
    extraCommands = ''
      mkdir -p tmp etc/ravnix
      chmod 1777 tmp
      cp ${jobConfigFile} etc/ravnix/restic-job.json
      cp ${retentionFile} etc/ravnix/backups.toml
    '';
    config = {
      Entrypoint = [ (lib.getExe entrypoint) ];
      Env = [
        "PATH=/bin"
        "TZ=Europe/Berlin"
        "TZDIR=${tzdata}/share/zoneinfo"
        "SSL_CERT_FILE=${cacert}/etc/ssl/certs/ca-bundle.crt"
        "TMPDIR=/tmp"
        "HOME=/tmp"
        "RCLONE_CONFIG=/secrets/rclone.conf"
        "RAVNIX_RETENTION_FILE=/etc/ravnix/backups.toml"
        # restic's cache on the disk, not in /tmp, a tmpfs in RAM: it grows
        # with the repositories and saves Internxt reads from run to run.
        "RESTIC_CACHE_DIR=/state/cache"
      ];
      Labels = {
        "org.opencontainers.image.title" = "ravnix-restic-job";
        "org.opencontainers.image.description" = "Copies the hosts' restic repositories to Internxt and prunes both, daily";
        "org.opencontainers.image.licenses" = "AGPL-3.0-or-later";
      };
    };
  };
in
image.overrideAttrs (old: {
  passthru = (old.passthru or { }) // {
    inherit
      entrypoint
      env
      jobConfigFile
      retentionFile
      ;
  };
})
