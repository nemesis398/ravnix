# nextcloud-sync-now (modules/workbench/nextcloud-sync-now.bash): it starts
# the user unit nextcloud-sync.service and waits for it, says when the sync
# is done, and on a failed run shows the unit's last journal lines and fails.
# systemctl and journalctl are stand-ins that record their arguments.
{ pkgs, ... }:
let
  now = import ../../modules/workbench/nextcloud-sync-now.nix { inherit pkgs; };
in
pkgs.runCommand "workbench-nextcloud-sync-now" { nativeBuildInputs = [ pkgs.coreutils ]; } ''
  set -u
  failed=0
  fail() { printf 'FAIL: %s\n' "$*"; failed=1; }
  fakes=$PWD/fakes log=$PWD/log
  mkdir -p "$fakes"
  cat >"$fakes/systemctl" <<'EOF'
  #!/bin/sh
  echo "systemctl $*" >>"$LOG"
  exit "''${FAKE_RC:-0}"
  EOF
  cat >"$fakes/journalctl" <<'EOF'
  #!/bin/sh
  echo "journalctl $*" >>"$LOG"
  echo "the vault is locked"
  EOF
  chmod +x "$fakes/systemctl" "$fakes/journalctl"
  export LOG=$log
  run() { : >"$log"; rc=0; PATH=$fakes:$PATH ${now}/bin/nextcloud-sync-now "$@" >out 2>err </dev/null || rc=$?; }

  # A good run: the unit is started (and waited for: a oneshot), and says so.
  run
  [ "$rc" = 0 ] || fail "a good sync exits $rc"
  [ "$(cat "$log")" = "systemctl --user start nextcloud-sync.service" ] || fail "a good sync ran: $(cat "$log")"
  grep -q 'synced' out || fail "a good sync does not say it is done: $(cat out)"

  # A failed run (the vault locked): exit 1, the journal's last lines on stderr.
  FAKE_RC=1 run
  [ "$rc" = 1 ] || fail "a failed sync exits $rc"
  grep -q '^journalctl --user -u nextcloud-sync.service' "$log" || fail "a failed sync shows no journal: $(cat "$log")"
  grep -q 'the vault is locked' err || fail "a failed sync hides the unit's words: $(cat err)"

  # An argument is bad usage and starts nothing; --help is the usage.
  run --now
  [ "$rc" = 64 ] || fail "an argument exits $rc, not 64"
  [ ! -s "$log" ] || fail "an argument ran: $(cat "$log")"
  run --help
  [ "$rc" = 0 ] && grep -q '^usage: nextcloud-sync-now' out || fail "--help exits $rc: $(cat out)"

  [ "$failed" = 0 ] || exit 1
  touch "$out"
''
