# nextcloud-sync-now: run the server's Nextcloud sync now instead of waiting
# for its timer (every five minutes), and wait for it. A thin wrapper around
# the user unit nextcloud-sync.service (./nextcloud-sync.nix): it is a oneshot,
# so `systemctl --user start` returns when the run has ended, and a run the
# timer already started is joined rather than doubled. On a failed run it
# shows the unit's last journal lines (a locked vault says so there; run
# ai-unlock) and exits 1. systemctl and journalctl are the session's, so the
# test (tests/workbench/nextcloud-sync-now.nix) can stand in for them.
{ pkgs }:
pkgs.writeShellApplication {
  name = "nextcloud-sync-now";
  runtimeInputs = [ ];
  text = ''
    usage() {
      echo "usage: nextcloud-sync-now"
      echo
      echo "Sync the Nextcloud folders of this host now and wait for the run."
    }
    case $# in
    0) ;;
    1)
      if [ "$1" = --help ] || [ "$1" = -h ]; then
        usage
        exit 0
      fi
      usage >&2
      exit 64
      ;;
    *)
      usage >&2
      exit 64
      ;;
    esac
    if systemctl --user start nextcloud-sync.service; then
      echo "nextcloud-sync-now: synced"
      exit 0
    fi
    echo "nextcloud-sync-now: the sync failed; the unit's last lines:" >&2
    journalctl --user -u nextcloud-sync.service -n 15 --no-pager -o cat >&2 || true
    exit 1
  '';
}
