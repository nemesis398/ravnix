# The local backup (modules/common/backup-local.nix) without a VM:
#
#   - ravnix-backup-local-decide with a fixed clock: whether a run and a check
#     are due, which snapshot is the newest, and the days of use without a
#     new one, with a laptop that was off, a clock that was wrong and an empty
#     state file;
#   - ravnix-backup-local-record: what becomes of each way a run can end;
#   - ravnix-backup-local-watch with a clock and stand-ins for notify-send and
#     ravnix-notify: a failure is told once, at once on the desktop, and in
#     the room when the vault is open; a backup that is too old is told once
#     a day; a shutdown and a held lock are not told;
#   - ravnix-backup-local-gaps with what a real restic says about files that
#     vanish while it runs, that nobody may read, and both;
#   - the evaluated host: no unit without ravnix.backup.local, the unit, the
#     timer and what is left out with it, and the values that are refused.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  # The build directory, for the shell to expand: a builder without a sandbox
  # has another one than /build.
  build = "$NIX_BUILD_TOP";
  base = {
    partitionLabel = "disk-second-backup";
  };
  scripts = import ../../modules/common/backup-local-scripts.nix { inherit lib pkgs; } {
    cfg = base // {
      passwordFile = "/var/lib/ravnix/local-backup-password";
      exclude = [ ];
      maxAgeDays = 2;
    };
    home = "/home/me";
    host = "huginn";
    clock = "cat \"${build}/clock\"";
    notifySend = "${pkgs.writeShellScript "notify-send" ''
      [ ! -e ${build}/no-desktop ] || exit 1
      printf '%s\n' "$*" >>${build}/desktop
    ''}";
    ravnixNotify = "${pkgs.writeShellScript "ravnix-notify" ''
      rc=$(cat ${build}/room-status)
      [ "$rc" = 0 ] || exit "$rc"
      printf '%s: %s\n' "$*" "$(cat)" >>${build}/room
    ''}";
  };

  hostModules = import ../flake/helpers/host-modules.nix { inherit lib; };
  user = (import ../../templates/default/me.nix).ravnix.user.username;
  osWith =
    value:
    (inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules = hostModules ++ [
        self.nixosModules.common
        {
          networking.hostName = "huginn";
          ravnix.backup.local = value;
        }
      ];
    }).config;
  off = osWith null;
  on = osWith (base // { exclude = [ "~/Git/**/node_modules" ]; });
  unit = on.systemd.services.ravnix-backup-local;
  home = on.users.users.${user}.home;
  failedOf = os: map (a: a.message) (lib.filter (a: !a.assertion) os.assertions);
  refused =
    attrs:
    let
      os = osWith (base // attrs);
      tried = builtins.tryEval (builtins.deepSeq os.ravnix.backup.local (failedOf os != [ ]));
    in
    !tried.success || tried.value;

  facts = {
    "no unit without the option" =
      !(off.systemd.services ? ravnix-backup-local)
      && !(off.systemd.timers ? ravnix-backup-local)
      && !(off.home-manager.users.${user}.systemd.user.services ? ravnix-backup-local-watch);
    "a right value is accepted" = !(refused { });
    "a switch does not start a run" = !unit.restartIfChanged && unit.wantedBy == [ ];
    "the unit has its own mounts and no network" =
      unit.serviceConfig.PrivateMounts && unit.serviceConfig.PrivateNetwork;
    "the timer is the option's, and catches up" =
      on.systemd.timers.ravnix-backup-local.timerConfig.OnCalendar == "*-*-* 0/4:00"
      && on.systemd.timers.ravnix-backup-local.timerConfig.Persistent;
    "the user's part watches the status" =
      on.home-manager.users.${user}.systemd.user.paths.ravnix-backup-local-watch.Path.PathChanged
      == "/var/lib/ravnix-backup-local/status";
    "a password file in the store is refused" = refused {
      passwordFile = "${builtins.storeDir}/password";
    };
    "a relative password file is refused" = refused { passwordFile = "password"; };
    "a label with a blank is refused" = refused { partitionLabel = "a b"; };
    "an exclude that takes something back is refused" = refused { exclude = [ "!~/.cache" ]; };
    "an exclude of the whole home is refused" = refused { exclude = [ "~" ]; };
    "no day is refused" = refused { maxAgeDays = 0; };
  };
  broken = lib.attrNames (lib.filterAttrs (_: ok: !ok) facts);
in
assert lib.assertMsg (
  broken == [ ]
) "common-backup-local-scripts: ${lib.concatStringsSep "; " broken}";
pkgs.runCommand "common-backup-local-scripts"
  {
    nativeBuildInputs = [
      scripts.decide
      scripts.record
      scripts.watch
      scripts.gaps
      pkgs.jq
      pkgs.restic
    ];
    runScript =
      lib.getExe
        (import ../../modules/common/backup-local-scripts.nix { inherit lib pkgs; } {
          cfg = on.ravnix.backup.local;
          inherit home;
          host = "huginn";
        }).run;
    unitScript = unit.serviceConfig.ExecStart;
  }
  ''
    export TZ=UTC
    cd ${build}
    die() { echo "common-backup-local-scripts: $*" >&2; exit 1; }
    # want STATUS decide's arguments
    want() {
      local rc=0
      ravnix-backup-local-decide "''${@:2}" || rc=$?
      [ "$rc" = "$1" ] || die "decide ''${*:2}: $rc, not $1"
    }
    at() { date -d "$1" +%s; }
    hour=3600 day=86400
    now=$(at "2026-03-10 12:00")

    # A run.
    want 0 run "$now" ac "$now"
    want 1 run "$now" battery $((now - day + 1))
    want 0 run "$now" battery $((now - day))
    want 0 run "$now" battery 0
    want 0 run "$now" battery ""
    want 0 run "$now" battery garbage
    want 0 run "$now" battery $((now + hour))
    want 2 run "$now" ac
    want 2 run "" ac 0
    want 2 other "$now" ac
    # A check.
    want 1 check "$now" $((now - 7 * day + 1))
    want 0 check "$now" $((now - 7 * day))
    want 0 check "$now" ""
    want 0 check "$now" $((now + hour))

    # The newest snapshot: one from this second counts, a later one does not.
    newest() {
      local found
      found=$(ravnix-backup-local-decide newest "$now") || die "decide newest: $?"
      [ "$found" = "$1" ] || die "the newest snapshot: $found, not $1"
    }
    printf '%s\n' "2026-03-10T13:00:00.123456789+01:00 b 20 200" "2026-03-10T09:00:00Z a 10 100" \
      "2026-03-10T12:00:01Z c 30 300" "2027-03-10T12:00:00Z d 40 400" | newest "$now b 20 200"
    printf '%s\n' "2027-03-10T12:00:00Z d 40 400" | newest "0 - 0 0"
    echo | newest "0 - 0 0"
    if echo "garbage a 1 1" | ravnix-backup-local-decide newest "$now"; then die "a time that is none was taken"; fi

    # The days of use. The snapshot is from the 10th, 12:00.
    want 1 stale "$now" "$now" 2 days
    want 1 stale "$(at "2026-03-11 09:00")" "$now" 2 days
    want 1 stale "$(at "2026-03-11 20:00")" "$now" 2 days
    # The second day of use, but not yet two days old, then it is.
    want 1 stale "$(at "2026-03-12 09:00")" "$now" 2 days
    want 0 stale "$(at "2026-03-12 12:00")" "$now" 2 days
    [ "$(cat days)" = "since $now
    2026-03-11
    2026-03-12" ] || die "the days: $(cat days)"
    # A new snapshot starts the count again.
    new=$(at "2026-03-12 13:00")
    want 1 stale "$(at "2026-03-12 14:00")" "$new" 2 days
    # Off for three weeks: the first day back is one day of use.
    want 1 stale "$(at "2026-04-02 08:00")" "$new" 2 days
    want 0 stale "$(at "2026-04-03 08:00")" "$new" 2 days
    # Never a snapshot: the days count from the first look.
    want 1 stale "$now" 0 2 never
    want 0 stale $((now + day)) "" 2 never
    # A snapshot from a clock that ran ahead does not silence it for long.
    want 1 stale "$now" $((now + 900 * day)) 2 ahead
    want 0 stale $((now + day)) $((now + 900 * day)) 2 ahead

    # How a run can end.
    export STATE_DIRECTORY=${build}/system
    mkdir "$STATE_DIRECTORY"
    status=$STATE_DIRECTORY/status
    echo "$now" >clock
    echo "$now" >"$STATE_DIRECTORY/newest"
    record() { SERVICE_RESULT=$1 EXIT_STATUS=$2 ravnix-backup-local-record; }
    # is RESULT MESSAGE
    is() {
      [ "$(cat "$status")" = "result=$1
    finished=$now
    newest=$now
    message=$2" ] || die "the status is not $1, $2: $(cat "$status")"
      [ ! -e "$STATE_DIRECTORY/message" ] || die "the message was left"
    }
    record exec-condition 1
    [ ! -e "$status" ] || die "a skipped run wrote a status"
    record success 0
    is ok ""
    printf 'two\nlines\n' >"$STATE_DIRECTORY/message"
    record exit-code 1
    is failed "two lines"
    record signal KILL
    is failed "the run ended early (signal, KILL)"
    record exit-code 143
    is stopped "the run was stopped before its end"
    echo "the lock is held" >"$STATE_DIRECTORY/message"
    record exit-code 75
    is busy "the lock is held"

    # The user's part.
    export STATE_DIRECTORY=${build}/user
    mkdir "$STATE_DIRECTORY"
    touch desktop room
    # watch STATUS: the exit status of a look at the status file
    watch() {
      local rc=0
      ravnix-backup-local-watch "$status" || rc=$?
      [ "$rc" = "$1" ] || die "watch: $rc, not $1"
    }
    # told DESKTOP ROOM: how many messages have come out so far
    told() {
      [ "$(wc -l <desktop) $(wc -l <room)" = "$1 $2" ] ||
        die "line ''${BASH_LINENO[0]}: not $1 and $2: $(cat desktop room)"
    }
    result() { printf 'result=%s\nfinished=%s\nnewest=%s\nmessage=%s\n' "$@" >"$status"; }
    echo 75 >room-status
    # Neither a shutdown nor a held lock is told.
    watch 0
    result stopped "$now" "$now" "stopped"
    watch 0
    told 0 0
    # A failure, with a = in its sentence, while the vault is locked.
    result failed "$now" "$now" "a=b went wrong"
    watch 0
    told 1 0
    grep -qxF -- "-u critical -a backup Local backup The local backup failed: a=b went wrong. Now the newest snapshot is from 2026-03-10 12:00." desktop ||
      die "the desktop: $(cat desktop)"
    watch 0
    told 1 0
    # A token that is refused is the unit's failure, and nothing is lost.
    echo 77 >room-status
    watch 77
    echo 0 >room-status
    watch 0
    told 1 1
    grep -qF -- "--topic backups -: The local backup failed: a=b went wrong." room || die "the room: $(cat room)"
    watch 0
    told 1 1
    # A host without a room drops the message.
    echo 78 >room-status
    result failed $((now + 1)) "$now" "again"
    watch 0
    echo 0 >room-status
    watch 0
    told 2 1
    # No desktop yet: the message waits for it, and the room does not.
    touch no-desktop
    result failed $((now + 2)) "$now" "once more"
    watch 0
    told 2 2
    rm no-desktop
    watch 0
    told 3 2

    # Another failure in the same second is another one.
    result failed $((now + 2)) "$now" "something else"
    watch 0
    told 4 3

    # Too old: no run ends at all, and the last one was good.
    result ok "$now" "$now" ""
    at "2026-03-11 12:00" >clock
    watch 0
    told 4 3
    at "2026-03-12 12:00" >clock
    watch 0
    watch 0
    told 5 4
    grep -qF "No local backup for 2 days of use or more: the newest snapshot is from 2026-03-10 12:00." room ||
      die "the room: $(cat room)"
    at "2026-03-13 08:00" >clock
    watch 0
    told 6 5
    # A new snapshot ends it.
    result ok "$(cat clock)" "$(cat clock)" ""
    watch 0
    told 6 5
    # A host that never had a run.
    rm "$status"
    watch 0
    at "2026-03-14 08:00" >clock
    watch 0
    told 7 6
    tail -n 1 room | grep -qF "there is no snapshot yet" || die "the room: $(cat room)"

    # Files that vanish while restic runs. Its two readers are busy with two
    # huge files, so it has opened the third one and waits with it.
    export RESTIC_REPOSITORY=${build}/repository RESTIC_PASSWORD=x RESTIC_CACHE_DIR=${build}/cache
    restic init >/dev/null
    tree=${build}/tree
    # backup [COMMAND ARGUMENTS]: one run over a new tree, with the command
    # while it stands still. It sets rc to restic's status and gaps to the
    # program's, and writes what they said to errors and said.
    backup() {
      local i
      rm -rf "$tree"
      mkdir -p "$tree"/5
      for i in 3 4 5/file 6; do echo "$i" >"$tree/$i"; done
      truncate -s 8G "$tree"/{1,2}
      restic backup --json --quiet -- "$tree" >/dev/null 2>errors &
      for ((i = 0; ; i++)); do
        if [ -n "$(find "/proc/$!/fd" -lname "$tree/3" 2>/dev/null)" ]; then break; fi
        [ "$i" -lt 3000 ] || die "restic never waited with the third file"
        sleep 0.01
      done
      kill -STOP $!
      "$@"
      truncate -s 0 "$tree"/{1,2}
      kill -CONT $!
      rc=0 gaps=0
      wait $! || rc=$?
      ravnix-backup-local-gaps errors 2>said || gaps=$?
    }
    ended() { [ "$rc $gaps" = "$1" ] || die "line ''${BASH_LINENO[0]}: restic and gaps ended with $rc $gaps, not $1: $(cat errors)"; }
    # Gone before restic came to them: not even a message.
    backup rm -r "$tree"/{4,5,6}
    ended "0 1"
    [ ! -s errors ] || die "restic said something: $(cat errors)"
    # Gone while it waited.
    backup rm "$tree"/{3,4}
    ended "3 0"
    grep -qF "$tree/3: no such file or directory" said || die "gaps does not name the file: $(cat said)"
    cp errors vanished
    # Nobody may read it.
    backup chmod 000 "$tree/4"
    ended "3 1"
    grep -qxF "open $tree/4: permission denied" said || die "gaps does not name the file: $(cat said)"
    both() { rm "$tree/3"; chmod 000 "$tree/6"; }
    backup both
    ended "3 1"

    # gaps STATUS: what it makes of the vanished file and the lines on stdin.
    gaps() {
      local rc=0
      cat vanished - | ravnix-backup-local-gaps /dev/stdin 2>said || rc=$?
      [ "$rc" = "$1" ] || die "line ''${BASH_LINENO[0]}: gaps: $rc, not $1: $(cat said)"
    }
    # error DURING ITEM MESSAGE
    error() { jq -nc '{message_type: "error", error: {message: $ARGS.positional[2]}, during: $ARGS.positional[0], item: $ARGS.positional[1]}' --args "$@"; }
    gaps 0 </dev/null
    error archival /home/me/d "openfile for readdirnames failed: open /home/me/d: no such file or directory" | gaps 0
    error archival "/home/me/ä b" "xattr.get /home/me/ä b user.tag: no such file or directory" | gaps 0
    error scan /home/me/x "lstat /home/me/x: permission denied" | gaps 0
    # A file of the repository is missing, not one of the home.
    error archival /home/me/d "/home/me/d: tree 1234 could not be loaded: open /run/ravnix-backup-local/data/12/1234: no such file or directory" | gaps 1
    error archival /home/me/d "open /run/ravnix-backup-local/data/12/1234: no such file or directory" | gaps 1
    error archival "" "no such file or directory" | gaps 1
    error archival /home/me/d "open /home/me/d: transport endpoint is not connected" | gaps 1
    echo "a line that is no JSON" | gaps 1
    grep -qxF "a line that is no JSON" said || die "gaps hides a line: $(cat said)"
    for line in 123 true '"permission denied"' '[1]'; do
      echo "$line" | gaps 1
    done
    # The last line is restic's own, about its end. Without it, or with
    # another code, errors can be missing: a full disk cuts the file off.
    grep -v '"exit_error"' vanished >cut && [ -s cut ] || die "the vanished file's run has only its end: $(cat vanished)"
    ! ravnix-backup-local-gaps cut 2>said || die "a list of errors without its end passes"
    sed '/"exit_error"/s/"code":3/"code":1/' vanished >other
    ! cmp -s vanished other || die "no exit_error with the code 3: $(cat vanished)"
    ! ravnix-backup-local-gaps other 2>said || die "a run that ended with another code passes"

    # What the host's unit leaves out, and what it keeps.
    [ "$runScript" = "$unitScript" ] || die "the unit runs another script: $unitScript"
    for left in .cache .local/share/Steam/steamapps .local/share/containers 'Git/**/node_modules'; do
      grep -qF -- "--exclude=${home}/$left" "$runScript" || die "$left is not left out"
    done
    grep -qF -- "--exclude-caches" "$runScript" || die "CACHEDIR.TAG is ignored"
    grep -qxF -- "    -- ${home} >/dev/null 2>\"\$errors\" || saved=\$?" "$runScript" || die "the home is not what is backed up"
    grep -qF -- "restic backup --json --quiet --host " "$runScript" || die "the unit's restic does not report in JSON"
    touch "$out"
  ''
