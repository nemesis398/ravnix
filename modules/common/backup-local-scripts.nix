# The programs of the local backup (./backup-local.nix). Not a module: it
# and the tests call it as
#
#   import ./backup-local-scripts.nix { inherit lib pkgs; } { cfg; home; host; ... }
#   => { problems = [ messages ]; decide; due; gaps; run; record; watch; }
#
# cfg is ravnix.backup.local. The other programs have defaults, and a test
# hands in stand-ins and a clock.
#
# What the programs tell each other lies in the unit's StateDirectory=, which
# everyone may read and only root writes:
#
#   newest   the time of the newest snapshot, in seconds; 0: there is none
#            from before now
#   checked  the time of the last `restic check` without a finding
#   status   the last run: result= (ok, failed, stopped or busy), finished=,
#            newest= and message=, one sentence, empty for ok. Only failed is
#            an alarm: stopped is a shutdown, and busy means that the lock
#            of the disk was held.
{ lib, pkgs }:
{
  cfg,
  home,
  host,
  restic ? pkgs.restic,
  notifySend ? lib.getExe' pkgs.libnotify "notify-send",
  ravnixNotify ? "${pkgs.ravnix.ravnix-notify}/bin/ravnix-notify",
  # Prints the time in seconds.
  clock ? "${pkgs.coreutils}/bin/date +%s",
}:
let
  parts = import ./backup-parts.nix { inherit lib pkgs; };
  excludes = import ./backup-excludes.nix { inherit lib; } {
    inherit home;
    inherit (cfg) exclude;
    paths = [ "~" ];
    keep = [ ];
    always = [
      "~/.cache"
      "~/.local/share/Steam/steamapps"
      "~/.local/share/containers"
    ];
    option = "ravnix.backup.local";
  };
  what = "the local backup's password file";
  check = parts.fileCheck {
    inherit what;
    option = "ravnix.backup.local.passwordFile";
  };
  fsLabel = "ravnix-backup";

  # put FILE VALUE: a reader, or a power cut, finds the old value or the new
  # one, never half of it.
  put = ''
    put() {
      printf '%s\n' "$2" >"$1.new"
      mv -f -- "$1.new" "$1"
    }
  '';

  # The decisions that depend on the time, with the time as an argument.
  # Exit 0: yes, 1: no, 2: wrong usage. A time that is no number, such as
  # what an empty file holds, means "never".
  #
  #   run NOW ac|battery NEWEST    is a run due? On AC always, on battery
  #                                when the newest snapshot is a day old
  #   check NOW CHECKED            is a check of the data due? Once a week
  #   newest NOW                   prints the newest of the snapshots on
  #                                stdin, lines of TIME ID FILES BYTES, with
  #                                the time in seconds; 0 - 0 0 for none
  #   stale NOW NEWEST DAYS FILE   are there DAYS days of use without a new
  #                                snapshot? It notes today in FILE, which
  #                                holds the days used since NEWEST
  #
  # A time after NOW is a clock that was wrong once; waiting for it could
  # take years, so it counts as long ago, and such a snapshot is never the
  # newest one.
  decide = pkgs.writeShellApplication {
    name = "ravnix-backup-local-decide";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      day=86400
      seconds() {
        if [[ $1 =~ ^[0-9]{1,12}$ ]]; then echo "$((10#$1))"; else echo 0; fi
      }
      # older THEN SECONDS
      older() {
        (($1 == 0 || $1 > now || now - $1 >= $2))
      }
      ${put}
      if ! [[ $# -ge 2 && $2 =~ ^[1-9][0-9]{0,11}$ ]]; then
        echo "usage: ravnix-backup-local-decide run NOW ac|battery NEWEST | check NOW CHECKED | newest NOW | stale NOW NEWEST DAYS FILE" >&2
        exit 2
      fi
      now=$2
      case "$1 $#" in
        "run 4")
          [[ $3 != battery ]] || older "$(seconds "$4")" "$day" || exit 1
          ;;
        "check 3")
          older "$(seconds "$3")" "$((7 * day))" || exit 1
          ;;
        "newest 2")
          newest=0
          rest="- 0 0"
          while read -r stamp others; do
            if [[ -z $stamp ]]; then continue; fi
            stamp=$(date -d "$stamp" +%s)
            if ((stamp <= now && stamp >= newest)); then
              newest=$stamp
              rest=$others
            fi
          done
          echo "$newest $rest"
          ;;
        "stale 5")
          newest=$(seconds "$3")
          max=$4
          file=$5
          today=$(date -d "@$now" +%F)
          days=()
          if [[ -e $file ]]; then mapfile -t days <"$file"; fi
          # The first line says which snapshot the days are counted from.
          if [[ ''${days[0]:-} != "since $newest" ]]; then days=("since $newest"); fi
          last=''${days[-1]}
          if [[ $last != "$today" ]] && { ((newest == 0)) || [[ $today != "$(date -d "@$newest" +%F)" ]]; }; then
            days+=("$today")
          fi
          put "$file" "$(printf '%s\n' "''${days[@]}")"
          if ((''${#days[@]} - 1 < max)); then exit 1; fi
          older "$newest" "$((max * day))" || exit 1
          ;;
        *)
          echo "ravnix-backup-local-decide: unknown decision: $*" >&2
          exit 2
          ;;
      esac
    '';
  };

  # ExecCondition=: 1 skips the run without a failure, 255 fails it.
  due = pkgs.writeShellApplication {
    name = "ravnix-backup-local-due";
    runtimeInputs = [
      decide
      pkgs.coreutils
      pkgs.systemd
    ];
    text = ''
      power=ac
      rc=0
      systemd-ac-power || rc=$?
      if ((rc == 1)); then power=battery; fi
      newest=$(cat -- "$STATE_DIRECTORY/newest" 2>/dev/null) || newest=0
      rc=0
      ravnix-backup-local-decide run "$(${clock})" "$power" "$newest" || rc=$?
      case $rc in
        0) ;;
        1)
          echo "on battery, and the newest snapshot is less than a day old: no run"
          exit 1
          ;;
        *) exit 255 ;;
      esac
    '';
  };

  # ravnix-backup-local-gaps FILE: what `restic backup --json` wrote to
  # stderr. It prints that as plain text to stderr, and exits 0 when files are
  # missing in the snapshot only because they vanished during the run.
  #
  # restic ends with 3 for both. A file that is gone before restic comes to it
  # is left out without a word, but one that it has listed and that is gone
  # when its turn to be read comes is an error like one without permission.
  # In a home in use that happens now and then (browser profiles, builds).
  # Vanished means: the system's "no such file" for the very path restic was
  # at. The same words about a file of the repository are damage. Any line
  # that is something else counts against it, and so does a list without
  # restic's own last line, since a full disk may have cut it off.
  #
  # A FUSE mount without allow_root or allow_other (rclone, sshfs) is not
  # readable for root either, so it fails every run until
  # ravnix.backup.local.exclude names it; restic does not touch what is
  # excluded. tests/common/backup-local-scripts.nix and backup-local.nix hold
  # all of this against the real restic.
  gaps = pkgs.writeShellApplication {
    name = "ravnix-backup-local-gaps";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      said=$(cat -- "$1")
      jq -Rr '. as $line | try (fromjson | .error.message // .message // $line) catch $line' <<<"$said" >&2
      jq -nRe '
        def vanished:
          .item as $item | $item != "" and (.error.message | split($item)
            | length > 1 and (last | test("\\A( [^/]*)?: no such file or directory\n*\\z")));
        def ended: type == "object" and .message_type == "exit_error" and .code == 3;
        def noted: type == "object" and .message_type == "error" and .during == "scan";
        [inputs | select(. != "") | try fromjson catch null]
        | any(.[]; ended)
          and (map(select((ended or noted) | not))
            | length > 0 and all(.[];
              type == "object" and .message_type == "error" and .during == "archival" and vanished))
      ' <<<"$said" >/dev/null
    '';
  };

  # The run, as root in the unit's own mount namespace.
  run = pkgs.writeShellApplication {
    name = "ravnix-backup-local";
    runtimeInputs = [
      check
      decide
      gaps
      restic
      pkgs.coreutils
      pkgs.findutils
      pkgs.gnugrep
      pkgs.jq
      pkgs.util-linux
    ];
    text = ''
      label=${lib.escapeShellArg cfg.partitionLabel}
      file=${lib.escapeShellArg cfg.passwordFile}
      home=${lib.escapeShellArg home}
      lock=/run/lock/ravnix-huginn-disk.lock
      mnt=$RUNTIME_DIRECTORY
      state=$STATE_DIRECTORY
      ${put}
      # fail SENTENCE [STATUS]: the sentence goes to the journal and, through
      # ravnix-backup-local-record, to the user.
      fail() {
        echo "$1" >&2
        put "$state/message" "$1"
        exit "''${2:-1}"
      }
      # 143: systemctl stop, a shutdown included; ravnix-backup-local-record
      # knows the number. However the script ends, it unmounts while it still
      # holds the lock. A killed one cannot; its mount ends with its
      # namespace.
      trap 'exit 143' TERM
      trap 'if mountpoint -q "$mnt"; then umount -- "$mnt" || true; fi' EXIT

      # 1. The password.
      if [[ ! -e $file ]]; then
        fail "${what} $file is not there: write it once as root, as ravnix.backup.local.passwordFile says"
      fi
      said=$(ravnix-backup-check "$file" 2>&1) || fail "$said"

      # 2. The lock of ravnix-second-disk, ravnix-rescue and the install,
      # until the end and without waiting. While the disk is formatted and the
      # tool waits for the passphrase, the old backup partition can show up
      # again in its old place, and must not be mounted. Bash cannot open a
      # file without following a symlink: dd creates it that way, the open
      # below creates nothing, and the descriptor must be the file that has the
      # name.
      (umask 077 && dd if=/dev/null of="$lock" oflag=nofollow conv=notrunc status=none) ||
        fail "the disk's lock file $lock could not be opened"
      exec {held}<"$lock"
      if [[ $(stat -L -c '%d:%i %F' "/proc/self/fd/$held") != "$(stat -c '%d:%i %F' "$lock")" ]]; then
        fail "the disk's lock file $lock is not a plain file"
      fi
      flock --nonblock "$held" ||
        fail "the lock $lock is held, by ravnix-second-disk, ravnix-rescue or an install, so there was no local backup this time" 75

      # 3. The partition: the only one with either label, with both, and not
      # on USB. The kernel takes two btrfs with one UUID for one file system,
      # so a copy is refused before anything is mounted.
      disks=$(lsblk --json --list -o PATH,KNAME,PARTLABEL,FSTYPE,LABEL) ||
        fail "lsblk could not list the disks"
      mapfile -t found < <(jq -r --arg p "$label" --arg l ${fsLabel} \
        '[.blockdevices[] | select(.partlabel == $p or .label == $l)] | unique_by(.path)[] |
         "\(.path) \(.kname) \(.partlabel == $p and .label == $l and .fstype == "btrfs")"' <<<"$disks")
      case ''${#found[@]} in
        0)
          # With the remains of a second file system on a partition, udev and
          # lsblk say nothing about it, not even its label. The kernel does.
          for entry in /sys/class/block/*; do
            if grep -qxF -- "PARTNAME=$label" "$entry/uevent"; then
              fail "the file system on the backup partition $label, /dev/''${entry##*/}, is not recognized: remains of another file system beside the btrfs can be the cause, and sudo wipefs /dev/''${entry##*/} lists them"
            fi
          done
          fail "the backup partition $label is not there: no partition of any disk has that label"
          ;;
        1) read -r dev kname both <<<"''${found[0]}" ;;
        *) fail "''${#found[@]} partitions have the label $label or hold a file system labelled ${fsLabel}, so which one is the backup is unclear: ''${found[*]%% *}" ;;
      esac
      if [[ $both != true ]]; then
        fail "$dev is not the backup partition: that one has the partition label $label and a btrfs labelled ${fsLabel}"
      fi
      if [[ $(readlink -f "/sys/class/block/$kname") == */usb[0-9]*/* ]]; then
        fail "the only partition with the label $label, $dev, is on a USB disk and so a copy, not the laptop's second disk"
      fi

      # 4. The mount, which no other namespace sees.
      said=$(mount -t btrfs -o noatime,nodev,nosuid,noexec -- "$dev" "$mnt" 2>&1) ||
        fail "the backup partition $dev could not be mounted: ''${said//$'\n'/ }"

      # 5. The repository. restic is root, so the files are root's, but it
      # gets no other capability than to read every file.
      restic() {
        setpriv --inh-caps=-all --bounding-set=-all,+dac_read_search -- restic "$@"
      }
      export RESTIC_REPOSITORY=$mnt
      export RESTIC_PASSWORD_FILE=$file
      export RESTIC_CACHE_DIR=$CACHE_DIRECTORY
      # .ravnix-init stands there from before the init until it is complete,
      # so what an interrupted one left is known as ours.
      if [[ -e $mnt/.ravnix-init ]]; then
        if [[ -n $(ls -A "$mnt/snapshots" 2>/dev/null) ]]; then
          fail "the backup partition $dev has both .ravnix-init and snapshots, which no run leaves: look at it by hand"
        fi
        rm -rf -- "''${mnt:?}"/{config,data,index,keys,locks,snapshots}
      fi
      if [[ ! -e $mnt/config ]]; then
        other=$(find "$mnt" -mindepth 1 -maxdepth 1 ! -name .ravnix-init -printf '%f\n' -quit)
        if [[ -n $other ]]; then
          fail "the backup partition $dev holds something other than a restic repository ($other), so it was not touched"
        fi
        : >"$mnt/.ravnix-init"
        sync -f "$mnt"
        restic init || fail "restic could not create the repository on $dev (status $?)"
        chmod 700 "$mnt"
        sync -f "$mnt"
        rm -- "''${mnt:?}/.ravnix-init"
        sync -f "$mnt"
      fi
      rc=0
      restic --no-lock cat config >/dev/null || rc=$?
      case $rc in
        0) ;;
        12) fail "the password in $file does not open the repository on $dev" ;;
        *) fail "restic cannot open the repository on $dev (status $rc)" ;;
      esac
      # Removes only the locks of runs that are gone.
      restic unlock || fail "restic could not remove old locks (status $?)"

      # Sets id, files and bytes to the newest snapshot's, and notes its time.
      note_newest() {
        local list newest
        list=$(restic snapshots --json | jq -r '.[] |
          "\(.time) \(.id) \(.summary.total_files_processed // 0) \(.summary.total_bytes_processed // 0)"') || return 1
        newest=$(ravnix-backup-local-decide newest "$(${clock})" <<<"$list") || return 1
        read -r newest id files bytes <<<"$newest"
        put "$state/newest" "$newest"
      }
      note_newest || fail "restic could not list the snapshots on $dev"
      old_id=$id old_files=$files old_bytes=$bytes

      # 6. The backup. An empty home is one that is not mounted.
      if [[ -z $(ls -A "$home" 2>/dev/null) ]]; then
        fail "the home $home is empty or not there, so there is nothing to back up"
      fi
      saved=0
      errors=$(mktemp)
      ${
        parts.resticBackup {
          inherit home host;
          paths = [ "~" ];
          inherit (excludes) patterns;
          json = true;
        }
      } >/dev/null 2>"$errors" || saved=$?
      # 3: the snapshot is saved, but some files could not be read. Files that
      # vanished meanwhile are no gap.
      vanished=0
      ravnix-backup-local-gaps "$errors" || vanished=$?
      rm -f -- "$errors"
      if ((saved == 3 && vanished == 0)); then
        echo "the files named above were deleted while the backup ran; that is no failure" >&2
        saved=0
      fi
      if ((saved != 0 && saved != 3)); then
        free=$(df --output=avail -BM "$mnt" | tail -n 1)
        # The data it had written belongs to no snapshot, and on a full
        # partition every later run would fail for it. Without repacking,
        # the prune needs next to no room itself.
        left=""
        restic prune --max-repack-size 0 ||
          left=", but what this run had written could not be removed (restic's status $?)"
        fail "the backup stopped (restic's status $saved, ''${free// /} free on the partition); the older snapshots are kept$left"
      fi
      note_newest || fail "restic could not list the snapshots on $dev"

      echo "snapshot ''${id:0:8}: $files files, $(numfmt --to=iec "$bytes")"

      # A home that lost most of its data: the older snapshots may be needed,
      # so nothing is pruned. The next run compares with this snapshot, so a
      # deletion that was meant is told once.
      if [[ $id != "$old_id" ]] && ((files * 2 < old_files || bytes * 2 < old_bytes)); then
        unread=""
        if ((saved == 3)); then unread=" (some files could not be read)"; fi
        fail "the home shrank: the new snapshot has $files files and $(numfmt --to=iec "$bytes") where the one before it has $old_files and $(numfmt --to=iec "$old_bytes")$unread; no old snapshot was pruned this time"
      fi

      # 7. What stays; after a snapshot with gaps, everything.
      # ravnix.backup.retentionFile is the NAS's.
      if ((saved == 0)); then
        restic forget --prune --keep-last 12 --keep-daily 7 --keep-weekly 4 --keep-monthly 12 ||
          fail "the snapshot is saved, but the old ones could not be pruned (restic's status $?)"
      fi

      checked=$(cat -- "$state/checked" 2>/dev/null) || checked=0
      rc=0
      ravnix-backup-local-decide check "$(${clock})" "$checked" || rc=$?
      if ((rc == 0)); then
        restic check --read-data-subset=5% ||
          fail "the weekly check found the repository on $dev damaged (restic's status $?)"
        put "$state/checked" "$(${clock})"
      elif ((rc != 1)); then
        fail "whether the weekly check is due could not be decided (status $rc)"
      fi

      said=$(umount -- "$mnt" 2>&1) || fail "the backup partition $dev could not be unmounted: ''${said//$'\n'/ }"
      if ((saved == 3)); then
        fail "the snapshot is saved, but some files could not be read and are not in it, so no old snapshot was pruned; the journal of ravnix-backup-local names them, and ravnix.backup.local.exclude leaves out what root can never read" 3
      fi
    '';
  };

  # ExecStopPost=: writes status, however the run ended.
  record = pkgs.writeShellApplication {
    name = "ravnix-backup-local-record";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      state=$STATE_DIRECTORY
      ${put}
      message=$(cat -- "$state/message" 2>/dev/null) || message=""
      rm -f -- "''${state:?}/message"
      case $SERVICE_RESULT in
        exec-condition) exit 0 ;;
        success)
          result=ok
          message=""
          ;;
        *)
          case ''${EXIT_STATUS:-} in
            143)
              result=stopped
              message="the run was stopped before its end"
              ;;
            75) result=busy ;;
            *)
              result=failed
              message=''${message:-"the run ended early ($SERVICE_RESULT, ''${EXIT_STATUS:-no status})"}
              ;;
          esac
          ;;
      esac
      newest=$(cat -- "$state/newest" 2>/dev/null) || newest=0
      put "$state/status" "result=$result
      finished=$(${clock})
      newest=$newest
      message=''${message//$'\n'/ }"
    '';
  };

  # ravnix-backup-local-watch STATUS, as the user: tells about a failed run
  # once, and about a backup that is too old once a day. What was not
  # delivered yet lies in the user's StateDirectory=, KIND.desktop and
  # KIND.room, and goes out with a later call. A newer message of the same
  # kind replaces it.
  watch = pkgs.writeShellApplication {
    name = "ravnix-backup-local-watch";
    runtimeInputs = [
      decide
      pkgs.coreutils
    ];
    text = ''
      status=$1
      state=$STATE_DIRECTORY
      max=${toString cfg.maxAgeDays}
      now=$(${clock})
      ${put}
      result="" finished="" newest=0 message=""
      if [[ -e $status ]]; then
        while IFS='=' read -r key value; do
          case $key in
            result) result=$value ;;
            finished) finished=$value ;;
            newest) newest=$value ;;
            message) message=$value ;;
          esac
        done <"$status"
      fi
      if [[ $newest =~ ^[1-9][0-9]{0,11}$ ]]; then
        since="the newest snapshot is from $(date -d "@$newest" '+%Y-%m-%d %H:%M')"
      else
        newest=0
        since="there is no snapshot yet"
      fi

      # tell KIND ID TEXT: queues the text unless ID was the last one told.
      tell() {
        if [[ $(cat -- "$state/$1.id" 2>/dev/null) != "$2" ]]; then
          put "$state/$1.desktop" "$3"
          put "$state/$1.room" "$3"
          put "$state/$1.id" "$2"
        fi
      }
      if [[ $result == failed ]]; then
        tell failed "$finished $message" "The local backup failed: $message. Now $since."
      fi
      rc=0
      ravnix-backup-local-decide stale "$now" "$newest" "$max" "$state/days" || rc=$?
      if ((rc == 0)); then
        tell stale "$(date -d "@$now" +%F) $newest" "No local backup for $max days of use or more: $since."
      fi

      for kind in failed stale; do
        if [[ -e $state/$kind.desktop ]] &&
          timeout 10 ${notifySend} -u critical -a backup "Local backup" "$(cat -- "$state/$kind.desktop")"; then
          rm -- "''${state:?}/''${kind:?}.desktop"
        fi
      done
      failed=0
      if ((rc > 1)); then failed=$rc; fi
      for kind in failed stale; do
        if [[ ! -e $state/$kind.room ]]; then continue; fi
        rc=0
        ${ravnixNotify} --topic backups - <"$state/$kind.room" || rc=$?
        case $rc in
          # 64, 65, 78: the host has no room for it, or the message is
          # refused as it is.
          0 | 64 | 65 | 78) rm -- "''${state:?}/''${kind:?}.room" ;;
          # The vault is locked, or the homeserver is out of reach.
          75) ;;
          *) failed=$rc ;;
        esac
      done
      exit "$failed"
    '';
  };
in
{
  inherit (excludes) problems;
  inherit
    decide
    due
    gaps
    run
    record
    watch
    ;
}
