# The sync units with their password in a file (ravnix.nextcloud.passwordFile,
# ravnix.calendar.passwordFile) and their beat to Uptime Kuma (heartbeatFile),
# without a VM: the programs of the evaluated server run here as its units
# start them, with nothing of the caller's environment.
#
# - The options: null by default, and refused when the path is relative, has
#   a blank, is a Nix path or lies in the store.
# - With the file and a locked vault both syncs run, and rbw is never called.
#   The CalDAV server (Radicale) takes only the right password.
# - Every refusal of the file: status 1, a message that names the file and
#   does not show the value, and nothing synced.
# - The password and the push URL are in no argument of any process (strace
#   records every execve), in nothing the programs print, which is what the
#   journal gets, and in none of vdirsyncer's files.
# - One beat after a run over all folders in which everything succeeded, none
#   after a failure, of one folder among several too, or a run for one folder;
#   a push address that is dead, refuses, redirects or is no push URL leaves
#   the sync green, with a line about it.
# - A Kuma that never answers holds a sync up for seconds, and the lock of the
#   Nextcloud sync not at all.
# - The commands of the option's description write the file, and say so when
#   they do not.
# - A file in the synced copy fails the build.
# - The beat without the password's file: the vault is asked as ever.
{
  self,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  me = import ../../templates/default/me.nix;
  user = me.ravnix.user.username;
  template = ../../templates/default/me.nix;

  build = "/build";
  home = "${build}/home";
  files = "${build}/files";
  davPort = 8021;
  feedPort = 8022;
  kumaPort = 8023;
  closedPort = 8024;
  silentPort = 8025;

  # The options alone.
  eval = import ../options/helpers/eval.nix { inherit lib self; };
  accepts =
    area: option: value:
    let
      e = eval [
        template
        { ravnix.${area}.${option} = lib.mkForce value; }
      ];
    in
    e.values.success && e.failed == [ ];
  refused = {
    "a relative path" = "secrets/password";
    "a path from ~" = "~/password";
    "an empty string" = "";
    "a path with a blank" = "/home/alice/my password";
    "a path with a line break" = "/home/alice/password\n";
    "a path in the store" = "${builtins.storeDir}/00000000000000000000000000000000-password";
    "a Nix path, which would be copied into the store" = ./password-file.nix;
  };
  defaults = (eval [ { ravnix = { inherit (minimal) nextcloud calendar; }; } ]).config.ravnix;
  minimal = {
    nextcloud = {
      url = "https://cloud.example.org";
      user = "alice";
      passwordItem = "item";
      folders = [ "/" ];
    };
    calendar = {
      caldavUrl = "https://cloud.example.org/remote.php/dav/";
      user = "alice";
      passwordItem = "item";
    };
  };
  # The commands a person pastes to write the file, from the description of
  # the option.
  pasted =
    let
      inherit ((eval [ ]).options.ravnix.nextcloud.type.getSubOptions [ ]) passwordFile;
      after = lib.elemAt (lib.splitString "```sh\n" passwordFile.description) 1;
    in
    pkgs.writeText "write-password-file" (lib.head (lib.splitString "```" after));

  # The options that a host refuses since their file would be in its synced
  # copy, with that copy at localRoot.
  uploaded =
    localRoot: files:
    let
      host = hostWith [
        {
          ravnix = lib.mkMerge [
            { nextcloud.localRoot = lib.mkForce localRoot; }
            (lib.mapAttrsRecursive (_: lib.mkForce) files)
          ];
        }
      ];
      messages = map (a: a.message) (lib.filter (a: !a.assertion) host.assertions);
    in
    lib.filter (option: lib.any (lib.hasPrefix "${option} is in the Nextcloud copy") messages) [
      "ravnix.nextcloud.passwordFile"
      "ravnix.nextcloud.heartbeatFile"
      "ravnix.calendar.passwordFile"
      "ravnix.calendar.heartbeatFile"
    ];
  inCopy = [
    {
      what = "the default copy";
      got = uploaded null {
        nextcloud.passwordFile = "${home}/Nextcloud/Documents/password";
        nextcloud.heartbeatFile = "${home}/Nextcloud";
        calendar.passwordFile = "${home}/Nextcloud-files/password";
        calendar.heartbeatFile = "${home}/files/../Nextcloud//push";
      };
      want = [
        "ravnix.nextcloud.passwordFile"
        "ravnix.nextcloud.heartbeatFile"
        "ravnix.calendar.heartbeatFile"
      ];
    }
    {
      what = "a copy at localRoot";
      got = uploaded "/srv/cloud/" {
        nextcloud.passwordFile = "${home}/Nextcloud/password";
        nextcloud.heartbeatFile = null;
        calendar.passwordFile = "/srv/cloud/password";
        calendar.heartbeatFile = "/srv/push";
      };
      want = [ "ravnix.calendar.passwordFile" ];
    }
  ];

  failures =
    lib.concatMap (
      {
        what,
        got,
        want,
      }:
      lib.optional (
        got != want
      ) "with ${what} a host refuses ${builtins.toJSON got}, not ${builtins.toJSON want}"
    ) inCopy
    ++
      lib.concatMap
        (
          { area, option }:
          lib.optional (defaults.${area}.${option} != null) "ravnix.${area}.${option} is not null by default"
          ++ lib.optional (
            !accepts area option "/home/alice/.config/ravnix/x"
          ) "ravnix.${area}.${option} refuses an absolute path"
          ++ lib.mapAttrsToList (what: _: "ravnix.${area}.${option} accepts ${what}") (
            lib.filterAttrs (_: accepts area option) refused
          )
        )
        (
          lib.cartesianProduct {
            area = [
              "nextcloud"
              "calendar"
            ];
            option = [
              "passwordFile"
              "heartbeatFile"
            ];
          }
        );

  # An rbw that records every call and answers each item with ~/vault-answer,
  # unless ~/rbw-locked exists.
  fakeRbw =
    (pkgs.writeShellScriptBin "rbw" ''
      echo "$*" >>"$HOME/rbw.log"
      [ ! -e "$HOME/rbw-locked" ] || exit 1
      if [ "$1" = get ]; then echo "$(<"$HOME/vault-answer")"; fi
    '')
    // {
      version = "1.15.0";
    };
  # A nextcloudcmd that records its folder and its password, and fails for the
  # folder that ~/nextcloud-fails names.
  fakeNextcloud = pkgs.writeShellScriptBin "nextcloudcmd" ''
    while [ "$1" != --path ]; do shift; done
    echo "$2 $NC_USER $NC_PASSWORD" >>"$HOME/nextcloudcmd.log"
    [ ! -e "$HOME/nextcloud-fails" ] || [ "$2" != "$(<"$HOME/nextcloud-fails")" ]
  '';

  hostWith =
    extra:
    (inputs.nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        self.nixosModules.server
        template
        {
          # Just enough of a host for its configuration to evaluate.
          boot.loader.grub.enable = false;
          fileSystems."/" = {
            device = "none";
            fsType = "tmpfs";
          };
          system.stateVersion = "26.05";
          warnings = lib.mkForce [ ];
          users.users.${user}.home = lib.mkForce home;
          home-manager.users.${user}.programs.rbw.package = lib.mkForce fakeRbw;
          ravnix = {
            editor.languages = lib.mkForce [ "nix" ];
            workbench.nextcloudSync.package = fakeNextcloud;
            calendar = {
              caldavUrl = lib.mkForce "http://127.0.0.1:${toString davPort}/";
              carddavUrl = lib.mkForce "http://127.0.0.1:${toString davPort}/";
              feeds = lib.mkForce { class.url = "http://127.0.0.1:${toString feedPort}/class.ics"; };
            };
          };
        }
      ]
      ++ extra;
    }).config;
  programsOf =
    passwords:
    let
      hm =
        (hostWith [
          {
            ravnix = {
              nextcloud = {
                passwordFile = lib.mkForce (if passwords then "${files}/nextcloud" else null);
                heartbeatFile = lib.mkForce "${files}/nextcloud-push";
              };
              calendar = {
                passwordFile = lib.mkForce (if passwords then "${files}/calendar" else null);
                heartbeatFile = lib.mkForce "${files}/calendar-push";
              };
            };
          }
        ]).home-manager.users.${user};
      exec = unit: toString hm.systemd.user.services.${unit}.Service.ExecStart;
    in
    {
      nextcloud = exec "nextcloud-sync";
      calendar = exec "vdirsyncer";
      vdirsyncer = pkgs.writeText "vdirsyncer-config" hm.xdg.configFile."vdirsyncer/config".text;
    };
  file = programsOf true;
  vault = programsOf false;

  # read_secret on any file, for the one refusal the build cannot make at the
  # units' paths: a file of another user.
  readSecret = pkgs.writeShellApplication {
    name = "read-secret";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      ${(import ../../modules/workbench/secret-file.nix { inherit lib; }).read}
      read_secret "$1" "the test's password"
      printf '%s\n' "$secret"
    '';
  };

  # The rbw of the pasted commands: prints the item as it is.
  pastedRbw = pkgs.writeShellScriptBin "rbw" ''cat "$HOME/item"'';

  event =
    uid: summary:
    pkgs.writeText "${uid}.ics" ''
      BEGIN:VCALENDAR
      VERSION:2.0
      PRODID:-//ravnix//workbench-password-file//EN
      BEGIN:VEVENT
      UID:${uid}@example.org
      DTSTAMP:20300101T000000Z
      DTSTART:20300615T090000Z
      DTEND:20300615T093000Z
      SUMMARY:${summary}
      END:VEVENT
      END:VCALENDAR
    '';
in
pkgs.runCommand "workbench-password-file"
  {
    nativeBuildInputs = [
      pkgs.curl
      pkgs.gawk
      pkgs.python3
      pkgs.radicale
      pkgs.strace
      pkgs.util-linux
    ];
  }
  (
    if failures != [ ] then
      ''
        printf 'FAIL: %s\n' ${lib.escapeShellArgs failures} >&2
        exit 1
      ''
    else
      ''
        fail() { echo "FAIL: $*" >&2; exit 1; }
        export HOME=${home}
        mkdir -p "$HOME/.config/vdirsyncer" ${files} ${build}/runtime ${build}/logs ${build}/feed ${build}/dav
        cd ${build}

        # Made here, so that no value is in the store.
        password="app-password-$RANDOM$RANDOM"
        token="push-token-$RANDOM$RANDOM"
        push_url="http://127.0.0.1:${toString kumaPort}/api/push/$token"
        # put FILE TEXT: a file as the options ask for it.
        put() {
          rm -rf -- "${files}/$1"
          printf '%s\n' "$2" >"${files}/$1"
          chmod 600 "${files}/$1"
        }
        good() {
          put nextcloud "$password"
          put calendar "$password"
          put nextcloud-push "$push_url/nextcloud"
          put calendar-push "$push_url/calendar"
        }
        good

        # run PROGRAM ARG...: its status in $status, all it prints in run.out,
        # and every program it starts, with its arguments, in run.trace. The
        # environment is empty, as a unit's is but for these.
        runs=0
        run() {
          status=0
          rm -f "$HOME/nextcloudcmd.log" "$HOME/rbw.log"
          : >kuma.log
          env -i HOME="$HOME" XDG_RUNTIME_DIR=${build}/runtime PATH=/nowhere \
            ${pkgs.strace}/bin/strace -f -qq -s 65536 -e trace=execve -e signal=none -o run.trace \
            "$@" >run.out 2>&1 </dev/null || status=$?
          runs=$((runs + 1))
          cp run.out "logs/$runs.out"
          cp run.trace "logs/$runs.trace"
        }
        green() { [ "$status" = 0 ] || fail "$1: status $status: $(cat run.out)"; }
        beats() { [ "$(cat kuma.log)" = "$2" ] || fail "$1: Kuma got '$(cat kuma.log)', not '$2'"; }
        beat_of() { printf '/api/push/%s/%s\tup\tsynced' "$token" "$1"; }
        no_rbw() { [ ! -e "$HOME/rbw.log" ] || fail "$1: rbw was called: $(cat "$HOME/rbw.log")"; }

        # The servers: Kuma, the feed, and Radicale with a login.
        python3 ${../common/helpers/kuma-server.py} ${toString kumaPort} ${build}/kuma.log ${build}/kuma.code &
        cp ${event "feed" "Lesson of the feed"} feed/class.ics
        python3 -m http.server ${toString feedPort} --bind 127.0.0.1 --directory feed >/dev/null 2>&1 &
        printf '%s:%s\n' ${lib.escapeShellArg me.ravnix.calendar.user} "$password" >dav/users
        printf '%s\n' \
          '[server]' 'hosts = 127.0.0.1:${toString davPort}' \
          '[auth]' 'type = htpasswd' 'htpasswd_filename = ${build}/dav/users' 'htpasswd_encryption = plain' 'delay = 0' \
          '[storage]' 'filesystem_folder = ${build}/dav/data' >dav/config
        radicale --config dav/config >dav/log 2>&1 &
        for port in ${toString davPort} ${toString feedPort} ${toString kumaPort}; do
          for _ in $(seq 200); do
            curl -s -o /dev/null "http://127.0.0.1:$port/" && continue 2
            sleep 0.1
          done
          fail "nothing answers on port $port: $(cat dav/log)"
        done
        dav=http://127.0.0.1:${toString davPort}/${me.ravnix.calendar.user}
        login=${lib.escapeShellArg me.ravnix.calendar.user}:$password
        curl -sf -o /dev/null -X MKCOL -u "$login" -H 'Content-Type: application/xml' --data \
          '<?xml version="1.0"?><create xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav"><set><prop><resourcetype><collection/><C:calendar/></resourcetype><displayname>personal</displayname></prop></set></create>' \
          "$dav/personal/" || fail "Radicale made no calendar: $(cat dav/log)"
        add() { curl -sf -o /dev/null -X PUT -u "$login" -H 'Content-Type: text/calendar' --data-binary "@$1" "$dav/personal/$2.ics"; }
        add ${event "standup" "Standup of the account"} standup
        [ "$(curl -s -o /dev/null -w '%{http_code}' -X PROPFIND -u ${lib.escapeShellArg me.ravnix.calendar.user}:wrong "$dav/")" = 401 ] ||
          fail "Radicale takes a wrong password, so the calendar's runs below prove nothing"
        calendars="$HOME/.local/share/calendars"

        nextcloud() { run ${file.nextcloud} "$@"; }
        calendar() { run ${file.calendar}; }
        cp --no-preserve=mode ${file.vdirsyncer} "$HOME/.config/vdirsyncer/config"

        # The vault stays locked for every run until the last part.
        touch "$HOME/rbw-locked"

        nextcloud
        green "the Nextcloud sync with a locked vault"
        no_rbw "the Nextcloud sync"
        printf '%s\n' ${
          lib.escapeShellArgs (map (f: "${f} ${me.ravnix.nextcloud.user}") me.ravnix.nextcloud.folders)
        } | sed "s/\$/ $password/" | cmp - "$HOME/nextcloudcmd.log" ||
          fail "the client was not started once per folder with the password: $(cat "$HOME/nextcloudcmd.log")"
        beats "a run over all folders" "$(beat_of nextcloud)"
        # What the search for the values at the end reads does hold arguments.
        grep -q '/bin/nextcloudcmd", "--non-interactive"' run.trace || fail "the trace has no client: $(cat run.trace)"
        grep -q '"curl", .*"status=up"' run.trace || fail "the trace has no curl: $(cat run.trace)"

        calendar
        green "the calendar sync with a locked vault"
        no_rbw "the calendar sync"
        grep -rqF 'Standup of the account' "$calendars" || fail "the account was not synced: $(cat run.out)"
        grep -rqF 'Lesson of the feed' "$HOME/.local/share/calendars-readonly/class" || fail "the feed was not copied"
        beats "a calendar run" "$(beat_of calendar)"

        # The last line of a file needs no line break.
        printf %s "$password" >${files}/nextcloud
        nextcloud
        green "a password without a line break at its end"
        good

        # One folder: synced, and no beat.
        nextcloud ${lib.escapeShellArg (lib.head me.ravnix.nextcloud.folders)}
        green "a run for one folder"
        [ "$(wc -l <"$HOME/nextcloudcmd.log")" = 1 ] || fail "a run for one folder synced: $(cat "$HOME/nextcloudcmd.log")"
        beats "a run for one folder" ""

        # The first folder fails and the others do not: no beat.
        echo ${lib.escapeShellArg (lib.head me.ravnix.nextcloud.folders)} >"$HOME/nextcloud-fails"
        nextcloud
        [ "$status" = 1 ] || fail "a client that fails for one folder gave $status"
        [ "$(wc -l <"$HOME/nextcloudcmd.log")" = ${toString (lib.length me.ravnix.nextcloud.folders)} ] &&
          [ "$(wc -l <"$HOME/nextcloudcmd.log")" -gt 1 ] ||
          fail "a folder that fails kept the others from syncing: $(cat "$HOME/nextcloudcmd.log")"
        beats "a run in which one folder failed" ""
        rm "$HOME/nextcloud-fails"
        # A feed that fails, with the account synced.
        add ${event "late" "Late event of the account"} late
        mv "$HOME/.local/share/calendars-readonly" aside
        touch "$HOME/.local/share/calendars-readonly"
        calendar
        [ "$status" = 1 ] || fail "a feed that fails gave $status: $(cat run.out)"
        grep -rqF 'Late event of the account' "$calendars" || fail "a feed that fails kept the account from syncing"
        beats "a run whose feed failed" ""
        rm "$HOME/.local/share/calendars-readonly"
        mv aside "$HOME/.local/share/calendars-readonly"
        # A password the server refuses.
        put calendar wrong-password-1
        calendar
        [ "$status" != 0 ] || fail "the calendar sync succeeds with a wrong password"
        beats "a calendar run with a wrong password" ""
        good

        # The refusals of the password's file: refused WHAT WORDS, for the
        # state that broken FILE puts the file in.
        refused() {
          local what=$1 words=$2 unit
          for unit in nextcloud calendar; do
            broken "${files}/$unit"
            "$unit"
            [ "$status" = 1 ] || fail "$unit, $what: status $status, not 1: $(cat run.out)"
            grep -F -- "${files}/$unit" run.out | grep -qF -- "$words" || fail "$unit, $what: the message is: $(cat run.out)"
            if grep -qF -- "$password" run.out; then fail "$unit, $what: the message shows the password"; fi
            [ ! -e "$HOME/nextcloudcmd.log" ] || fail "$unit, $what: the client was started"
            if grep -q '"calendars"' run.trace; then fail "$unit, $what: the account was synced"; fi
            beats "$unit, $what" ""
            no_rbw "$unit, $what"
            good
          done
        }
        broken() { rm "$1"; }
        refused "a missing file" "is missing"
        broken() { mv "$1" "$1.real" && ln -s "$1.real" "$1"; }
        refused "a symlink" "symbolic link"
        broken() { ln -sf /nowhere "$1"; }
        refused "a dangling symlink" "symbolic link"
        broken() { rm "$1" && mkdir "$1"; }
        refused "a directory" "no regular file"
        broken() { rm "$1" && mkfifo -m 600 "$1"; }
        refused "a pipe" "no regular file"
        for mode in 640 604 620 601 644; do
          broken() { chmod "$mode" "$1"; }
          refused "mode $mode" "mode $mode"
        done
        broken() { chmod 000 "$1"; }
        refused "a file its owner cannot read" "cannot be read"
        broken() { : >"$1"; }
        refused "an empty file" "is empty"
        broken() { echo >"$1"; }
        refused "a lone line break" "is empty"
        broken() { echo "   " >"$1"; }
        refused "blanks alone" "is empty"
        broken() { echo second >>"$1"; }
        refused "two lines" "more than one line"
        broken() { echo >>"$1"; }
        refused "an empty second line" "more than one line"
        broken() { printf '%s\r\n' "$password" >"$1"; }
        refused "a carriage return" "control character"
        broken() { printf '%s\0rest\n' "$password" >"$1"; }
        refused "a NUL byte" "NUL byte"
        broken() { printf '%s\0' "$password" >"$1"; }
        refused "a NUL byte at the end" "NUL byte"
        broken() { printf '\0%s\n' "$password" >"$1"; }
        refused "a NUL byte at the start" "NUL byte"

        run ${lib.getExe readSecret} /proc/version
        [ "$status" = 1 ] || fail "a file of another user gave $status: $(cat run.out)"
        grep -q '/proc/version.*not owned by' run.out || fail "a file of another user: $(cat run.out)"

        # A beat that cannot be sent: green, one line that says so, and no
        # word of the token.
        unsent() {
          local what=$1 words=$2 unit
          for unit in nextcloud calendar; do
            broken "${files}/$unit-push"
            "$unit"
            green "$unit, $what"
            grep -qF -- "$words" run.out || fail "$unit, $what: no line about '$words': $(cat run.out)"
            grep -qF "no beat" run.out || fail "$unit, $what: no line about the beat: $(cat run.out)"
            good
          done
        }
        broken() { echo "http://127.0.0.1:${toString closedPort}/api/push/$token" >"$1"; }
        unsent "a dead push address" "curl exit 7"
        echo 404 >kuma.code
        broken() { :; }
        unsent "a push address Kuma does not know" "curl exit 22"
        echo 301 >kuma.code
        unsent "a push address that redirects" "answered 301"
        rm kuma.code
        # A Kuma that takes the connection and never answers. The run is over
        # within seconds, and while it waits the sync's lock is free. SECONDS
        # counts whole ones, and a slow machine gets some more.
        python3 -c '
        import socket, sys
        server = socket.create_server(("127.0.0.1", int(sys.argv[1])))
        open("silent.ready", "w").close()
        held = []
        while True:
            held.append(server.accept())
            open("silent.asked", "w").close()
        ' ${toString silentPort} &
        for _ in $(seq 200); do
          [ -e silent.ready ] && break
          sleep 0.1
        done
        broken() { echo "http://127.0.0.1:${toString silentPort}/api/push/$token" >"$1"; }
        (
          for _ in $(seq 600); do
            [ -e silent.asked ] && break
            sleep 0.1
          done
          flock -n ${build}/runtime/ravnix-nextcloud-sync.lock true && touch lock-is-free
        ) &
        probe=$!
        broken ${files}/nextcloud-push
        nextcloud
        [ -e lock-is-free ] || fail "the sync holds its lock while Kuma does not answer"
        wait "$probe"
        good
        for unit in nextcloud calendar; do
          broken "${files}/$unit-push"
          SECONDS=0
          "$unit"
          [ "$SECONDS" -lt 15 ] || fail "$unit waited $SECONDS s for a Kuma that does not answer"
          green "$unit, a Kuma that does not answer"
          grep -qF "curl exit 28" run.out || fail "$unit does not say that Kuma did not answer: $(cat run.out)"
          good
        done
        # curl would read the bracket as a pattern and print the URL.
        for unit in nextcloud calendar; do
          echo "$push_url/$unit]" >"${files}/$unit-push"
          "$unit"
          if grep -qF -- "$token" run.out; then fail "$unit shows a push URL that ends in a bracket"; fi
          green "$unit, a push URL that ends in a bracket"
          beats "$unit, a push URL that ends in a bracket" "$(beat_of "$unit]")"
          good
        done
        broken() { rm "$1"; }
        unsent "a missing push URL" "is missing"
        broken() { chmod 644 "$1"; }
        unsent "a push URL others can read" "mode 644"
        broken() { echo "$push_url/x?status=up&msg=OK&ping=" >"$1"; }
        unsent "a push URL with Kuma's query" "is no push URL"
        broken() { echo "$token" >"$1"; }
        unsent "a token without its URL" "is no push URL"
        broken() { echo "$push_url/\"x" >"$1"; }
        unsent "a push URL with a quote" "is no push URL"

        # The commands of the description, pasted into a shell, with an item
        # that is right and with ones that are not.
        printf '#!%s\n' ${pkgs.runtimeShell} >ai-unlock
        chmod +x ai-unlock
        mkdir pasted
        paste() {
          printf "$1" >pasted/item
          status=0
          HOME=${build}/pasted PATH="${build}:${pastedRbw}/bin:$PATH" \
            ${pkgs.runtimeShell} ${pasted} >pasted/out 2>&1 </dev/null || status=$?
          [ ! -e pasted/.config/ravnix/nextcloud-password.new ] || fail "the pasted commands leave the .new file"
        }
        written=pasted/.config/ravnix/nextcloud-password
        paste 'app-password-1\n'
        [ "$status" = 0 ] || fail "the pasted commands failed ($status): $(cat pasted/out)"
        [ "$(cat "$written")" = app-password-1 ] || fail "the pasted commands wrote: $(cat "$written")"
        [ "$(stat -c %a "$written")" = 600 ] || fail "the pasted commands wrote mode $(stat -c %a "$written")"
        for item in "" '\n' '  \n' 'app-password-2\nsecond\n' 'app-password-2\n\n' 'app-password-2\r\n' 'app-password-2\0x\n'; do
          paste "$item"
          [ "$status" != 0 ] || fail "the pasted commands take the item '$item'"
          grep -q 'was not written' pasted/out || fail "the pasted commands do not say that the item '$item' was refused: $(cat pasted/out)"
          if grep -q app-password pasted/out; then fail "the pasted commands show the item '$item'"; fi
          [ "$(cat "$written")" = app-password-1 ] || fail "the item '$item' replaced the file"
        done

        # The beat with the password from the vault.
        cp --no-preserve=mode ${vault.vdirsyncer} "$HOME/.config/vdirsyncer/config"
        printf '%s\n' "$password" >"$HOME/vault-answer"
        rm ${files}/nextcloud ${files}/calendar
        for unit in nextcloud calendar; do
          case $unit in
            nextcloud) program=${vault.nextcloud} ;;
            calendar) program=${vault.calendar} ;;
          esac
          touch "$HOME/rbw-locked"
          run "$program"
          [ "$status" = 75 ] || fail "$unit without the file and with a locked vault: $status, not 75"
          beats "$unit with a locked vault" ""
          rm "$HOME/rbw-locked"
          run "$program"
          green "$unit with the password from the vault"
          grep -q '^get ' "$HOME/rbw.log" || fail "$unit did not ask the vault"
          beats "$unit with the password from the vault" "$(beat_of "$unit")"
        done

        # No value in an argument, in what was printed, or in vdirsyncer's
        # files.
        [ "$runs" -gt 40 ] || fail "only $runs runs were recorded"
        for value in "$password" "$token" wrong-password-1; do
          if grep -rlF -- "$value" logs "$HOME/.config" "$HOME/.local"; then
            fail "a secret is in the files above (.trace: arguments, .out: the journal)"
          fi
        done
        touch "$out"
      ''
  )
