# deploy/compose/restic/docker-compose.yaml, without a container (common-
# backup runs rest-server with its flags and shows what they do):
#
# - two services, rest-server and job. rest-server is started as the binary with --append-only,
#   --private-repos and the htpasswd file, and with no flag that turns the
#   login off (--no-auth) or lets a client delete;
# - the image is the version of nixpkgs' restic-rest-server, which the checks
#   run, by an exact tag;
# - the port is published on RESTIC_BIND_ADDRESS alone, not on every address
#   of the NAS;
# - it runs as RESTIC_UID with a read-only root, no capabilities and no new
#   privileges;
# - the file holds no address and no value of anyone's: every value comes
#   from .env, each variable it reads is described in its header, and each
#   required one stops `docker compose` with a message when it is missing.
{ pkgs, lib, ... }:
let
  compose = ../../deploy/compose/restic/docker-compose.yaml;
  version = pkgs.restic-rest-server.version;
  ports = "\${RESTIC_BIND_ADDRESS:?set RESTIC_BIND_ADDRESS in .env}:\${RESTIC_PORT:-8000}:8000";
  user = "\${RESTIC_UID:?set RESTIC_UID in .env}:\${RESTIC_GID:?set RESTIC_GID in .env}";
  volumes = "\${RESTIC_DATA_DIR:?set RESTIC_DATA_DIR in .env}:/data,./htpasswd:/etc/rest-server/htpasswd:ro";
  jobVolumes = "\${RESTIC_DATA_DIR:?set RESTIC_DATA_DIR in .env}:/data,./state:/state,./secrets:/secrets";
in
pkgs.runCommand "deploy-restic-compose" { nativeBuildInputs = [ pkgs.yq-go ]; } ''
  failed=0
  fail() { echo "FAIL: $*" >&2; failed=1; }
  is() { # EXPRESSION VALUE
    got=$(yq "$1" ${compose})
    [ "$got" = "$2" ] || fail "$1 is '$got', not '$2'"
  }
  s=.services.rest-server
  j=.services.job

  is '.services | keys | join(",")' rest-server,job
  is "$s.image" docker.io/restic/rest-server:${version}
  is "$s.entrypoint | join(\",\")" rest-server
  is "$s.command | join(\" \")" "--path=/data --listen=:8000 --append-only --private-repos --htpasswd-file=/etc/rest-server/htpasswd"
  is "$s.ports | length" 1
  is "$s.ports[0]" ${lib.escapeShellArg ports}
  is "$s.user" ${lib.escapeShellArg user}
  is "$s.volumes | join(\",\")" ${lib.escapeShellArg volumes}
  is "$s.read_only" true
  is "$s.cap_drop | join(\",\")" ALL
  is "$s.security_opt | join(\",\")" no-new-privileges:true
  for key in privileged network_mode cap_add devices pid environment env_file; do
    is "$s.$key // \"none\"" none
  done

  # The job: the maintenance container.
  is "$j.image" ${lib.escapeShellArg "\${RESTIC_JOB_IMAGE:?set RESTIC_JOB_IMAGE in .env}"}
  is "$j.pull_policy" never
  is "$j.restart" unless-stopped
  # A docker stop waits two minutes before SIGKILL: the job asks restic to
  # end and waits 30 s, stops rclone in up to 30 s, and reports.
  is "$j.stop_grace_period" 2m
  is "$j.user" ${lib.escapeShellArg user}
  is "$j.volumes | join(\",\")" ${lib.escapeShellArg jobVolumes}
  is "$j.environment.RCLONE_CONFIG" /secrets/rclone.conf
  is "$j.environment.RESTIC_JOB_PRUNE" ${lib.escapeShellArg "\${RESTIC_JOB_PRUNE:-dry-run}"}
  is "$j.environment.RESTIC_JOB_AT" ${lib.escapeShellArg "\${RESTIC_JOB_AT:-03:00}"}
  is "$j.environment | keys | sort | join(\",\")" RCLONE_CONFIG,RESTIC_JOB_AT,RESTIC_JOB_PRUNE
  is "$j.read_only" true
  is "$j.tmpfs | join(\",\")" /tmp
  is "$j.cap_drop | join(\",\")" ALL
  is "$j.security_opt | join(\",\")" no-new-privileges:true
  is "$j.logging" "$(yq "$s.logging" ${compose})"
  is "$j.logging.driver" json-file
  for key in ports privileged network_mode cap_add devices pid env_file entrypoint command; do
    is "$j.$key // \"none\"" none
  done

  # No address and no value of anyone's in the file itself.
  if grep -nE '([0-9]{1,3}\.){3}[0-9]{1,3}' ${compose}; then fail "the file holds an IPv4 address"; fi
  # Every variable the file reads is described in its header, and the
  # required ones stop compose with a message.
  for var in $(grep -oE '\$\{[A-Z_]+' ${compose} | cut -c3- | sort -u); do
    grep -qE "^#   $var( |$)" ${compose} || fail "$var is not described in the header"
    grep -qF "\''${$var:?set $var in .env}" ${compose} || grep -qF "\''${$var:-" ${compose} ||
      fail "$var has neither a message for when it is missing nor a default"
  done

  [ "$failed" = 0 ] || exit 1
  touch $out
''
