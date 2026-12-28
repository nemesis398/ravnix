# A copy of your Nextcloud on the server, without a window: a user unit runs
# `nextcloudcmd`, the command-line client that is part of Nextcloud's own, for
# each folder of ravnix.nextcloud.folders, and a timer starts it every five
# minutes (and two minutes after boot, and once for a run missed while the
# server was off). It speaks the sync protocol of the desktop client on the
# laptop, so the two sides see each other's changes the same way, and a
# conflict leaves a "conflicted copy" file as it does there.
#
# Hidden files are part of the copy (`-h`). The command-line client leaves
# them out unless it is told, while a desktop client set to sync them copies
# them, so without -h the copy here would lack the dot directories of a
# folder, such as the .obsidian, .claude and .agents of a notes vault, and a
# commit made from the copy would record them as deleted.
#
# The password. It is the app password named by ravnix.nextcloud.passwordItem,
# read from the vault by rbw at the moment of each run, or the one in the file
# ravnix.nextcloud.passwordFile. Either way it goes to nextcloudcmd in the
# NC_PASSWORD variable of that one process (the client reads it with
# --non-interactive), never on its command line, which any process could read,
# and never into the unit; this module writes it to no file. The unit stays
# quiet about it: no xtrace.
#
# When the vault is locked. With passwordItem alone nothing can read the
# item, so the run stops before it starts anything, says that the vault is
# locked, and exits with status 75 (./unlocked.nix). The unit then shows as
# failed, which is true, and the next run after `ai-unlock` works. The vault
# locks itself some hours after each unlock (ravnix.rbw.lockAfter), so on a server that nobody unlocks daily a
# good part of the runs fails like that. passwordFile is for such a server:
# the run reads the file and never looks at the vault. It puts one secret on
# the disk, which is why the file holds an app password of its own, one that
# opens nothing else and can be revoked alone, and why the run refuses a file
# that anyone but the user may touch (./secret-file.nix).
#
# The beat. With ravnix.nextcloud.heartbeatFile, a run over all folders (one
# without arguments, as the timer starts it) in which every folder succeeded
# sends one beat to an Uptime Kuma push monitor. A run that failed sends none,
# and neither does a run for named folders, so Kuma reports the silence. A
# beat that cannot be sent is a line in the journal, not a failed sync. The
# unit stays active until the beat is over, 5 s at most, and a
# nextcloud-sync-now in that time joins the run whose sync is over.
#
# What stays out of the copy: ravnix.nextcloud.exclude, patterns the way the
# desktop client reads them relative to the account root (default `.git`:
# Git repositories travel through git, never through Nextcloud, since two
# machines in one synced .git corrupt it). Since hidden files are synced, the
# bare `.git` pattern is the only thing that keeps `.git` out. The client's
# own list (lock files, temporary files) applies as well.
#
# How a path pattern is anchored (read in nextcloud-client's csync_exclude.cpp
# and cmd.cpp, and run against the real nextcloudcmd by
# tests/workbench/nextcloud-exclude.nix). A pattern without a `/` is a name,
# matched at any depth. A pattern with a `/` is matched from the start of the
# path, and a leading `/` makes it match nothing, silently. The start is the
# base of the exclude file: `--exclude-anchored FILE` always anchors at the
# local folder of the run (the plain `--exclude FILE` only does for a file
# named sync-exclude.lst, and otherwise anchors at the file's own directory,
# which is why this module does not use it). The local folder of a run is the
# one `--path` names, so the paths of a run are relative to that folder, not
# to the account root: the pattern `Documents/Vault/x` never matches in the run
# for `--path /Documents`, where the file is `Vault/x`. Each run therefore gets
# its own exclude file: the bare patterns, and each path pattern under the
# run's folder with the folder's name and its `/` taken off. A path pattern
# outside the folder is left out, since nothing there is synced by that run.
# What is left of a path pattern after the strip is read by the client as a
# line of its own, so ravnix.nextcloud.exclude refuses, for each folder, a
# pattern whose rest would be a comment, a `]` line, a lone `*`, or padded with
# spaces, and one whose rest has no `/` left, which would match at any depth
# here and at one level on the desktop (modules/options/workbench.nix).
# A pattern whose first components are wildcards (`*/Vault/x`) is not
# recognized as under a folder, so it applies to a run only for the folder `/`.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  os = config;
  user = os.ravnix.user.username;
  cfg = os.ravnix.nextcloud;
  home = os.users.users.${user}.home;
  root = if cfg.localRoot != null then cfg.localRoot else "${home}/Nextcloud";

  # The patterns of the exclude file of the run for one folder: the bare ones
  # as they are, the path ones under the folder with its prefix taken off, as
  # the header says. A pattern is a path pattern when it has a `/` before its
  # last character (a trailing `/` only means directories).
  patternsFor =
    folder:
    let
      prefix = if folder == "/" then "" else "${lib.removePrefix "/" folder}/";
      isPath = p: lib.hasInfix "/" (lib.removeSuffix "/" p);
      under = p: lib.hasPrefix prefix p && lib.stringLength p > lib.stringLength prefix;
    in
    lib.concatMap (
      p:
      if !isPath p then
        [ p ]
      else if under p then
        [ (lib.removePrefix prefix p) ]
      else
        [ ]
    ) cfg.exclude;

  # A path as its components, without the empty ones, `.` and `..`.
  components =
    path:
    lib.foldl' (
      done: c:
      if c == "" || c == "." then
        done
      else if c == ".." then
        lib.dropEnd 1 done
      else
        done ++ [ c ]
    ) [ ] (lib.splitString "/" path);
  # The files with a secret of the syncs, the calendar's too, by option.
  secretFiles = lib.concatMapAttrs (
    area: values:
    lib.optionalAttrs (values != null) {
      "ravnix.${area}.passwordFile" = values.passwordFile;
      "ravnix.${area}.heartbeatFile" = values.heartbeatFile;
    }
  ) { inherit (os.ravnix) nextcloud calendar; };

  excludeFile =
    folder:
    pkgs.writeText "ravnix-nextcloud-exclude.lst" ''
      # Written by ravnix from ravnix.nextcloud.exclude for the run on ${folder}.
      # Patterns are relative to that folder.
      ${lib.concatStringsSep "\n" (patternsFor folder)}
    '';
in
{
  options.ravnix.workbench.nextcloudSync.package =
    lib.mkPackageOption pkgs "nextcloud-client" { }
    // {
      description = ''
        The package that provides `nextcloudcmd`, the command-line client of
        Nextcloud.
      '';
    };

  config = lib.mkIf (cfg != null) {
    assertions = lib.mapAttrsToList (option: file: {
      assertion = file == null || !lib.lists.hasPrefix (components root) (components file);
      message = "${option} is in the Nextcloud copy (ravnix.nextcloud.localRoot, or Nextcloud in your home directory), so the sync would upload the secret: name a file outside of it.";
    }) secretFiles;

    home-manager.users.${user} =
      { config, ... }:
      let
        rbw = lib.getExe' config.programs.rbw.package "rbw";
        secretFile = import ./secret-file.nix { inherit lib; };
        fromFile = cfg.passwordFile != null;
        beats = cfg.heartbeatFile != null;
        nextcloudcmd = lib.getExe' os.ravnix.workbench.nextcloudSync.package "nextcloudcmd";

        # One run of the client for a folder: the remote folder is synced with
        # the same path under the root.
        syncFolder =
          folder:
          let
            local = if folder == "/" then root else "${root}${folder}";
          in
          ''
            mkdir -p -- ${lib.escapeShellArg local}
            NC_USER=${lib.escapeShellArg cfg.user} NC_PASSWORD=$password \
              ${nextcloudcmd} --non-interactive -h --exclude-anchored ${excludeFile folder} \
              --path ${lib.escapeShellArg folder} ${lib.escapeShellArg local} ${lib.escapeShellArg cfg.url} ||
              status=1
          '';

        # Sets $password, or stops with a message and status 1.
        readPassword =
          if fromFile then
            ''
              read_secret ${lib.escapeShellArg cfg.passwordFile} "the Nextcloud app password" || exit 1
              password=$secret''
          else
            ''
              password=$(${rbw} get -- ${lib.escapeShellArg cfg.passwordItem}) || {
                echo "rbw could not read the item ${lib.escapeShellArg cfg.passwordItem}" >&2
                exit 1
              }
              if [ -z "$password" ]; then
                echo "the item ${lib.escapeShellArg cfg.passwordItem} has no password" >&2
                exit 1
              fi'';

        caseFor =
          body:
          lib.concatMapStrings (folder: ''
            ${lib.escapeShellArg folder})
              ${body folder}
              ;;
          '') cfg.folders;

        sync = pkgs.writeShellApplication {
          name = "ravnix-nextcloud-sync";
          runtimeInputs = [
            pkgs.coreutils
            pkgs.util-linux
          ]
          ++ lib.optional beats pkgs.curl;
          text =
            lib.optionalString (fromFile || beats) secretFile.read
            + lib.optionalString beats ''
              all=0
              if [ "$#" -eq 0 ]; then
                all=1
              fi
            ''
            + ''
              if [ "$#" -eq 0 ]; then
                set -- ${lib.escapeShellArgs cfg.folders}
              fi
              for folder in "$@"; do
                case "$folder" in
                  ${caseFor (_: ":")}
                  *)
                    echo "ravnix-nextcloud-sync: $folder is not in ravnix.nextcloud.folders" >&2
                    exit 64
                    ;;
                esac
              done
              ${lib.optionalString (!fromFile) (
                import ./unlocked.nix {
                  inherit rbw;
                  what = "the Nextcloud app password";
                }
              )}
              exec 9>>"''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/ravnix-nextcloud-sync.lock"
              flock -w 170 9 || {
                echo "ravnix-nextcloud-sync: another run has held the lock for 170 seconds" >&2
                exit 1
              }
              ${readPassword}
              # A failed folder does not keep the others from syncing; the unit
              # fails if any did.
              status=0
              for folder in "$@"; do
                case "$folder" in
                  ${caseFor syncFolder}
                esac
              done
              ${lib.optionalString beats ''
                if [ "$all" -eq 1 ] && [ "$status" -eq 0 ]; then
                  # The unit is active until the beat is over, but a sync
                  # by hand (ravnix-nextcloud-sync) need not wait for it.
                  flock -u 9
                  ${secretFile.beat cfg.heartbeatFile}
                fi
              ''}exit "$status"
            '';
        };
      in
      {
        # The sync now instead of in up to five minutes (./nextcloud-sync-now.nix),
        # and the sync itself for one folder or all of them.
        home.packages = [
          (import ./nextcloud-sync-now.nix { inherit pkgs; })
          sync
        ];
        systemd.user.services.nextcloud-sync = {
          Unit = {
            Description = "Nextcloud: sync ${lib.concatStringsSep ", " cfg.folders} with the copy here";
            # A switch must not start a sync by restarting the unit.
            X-SwitchMethod = "keep-old";
          };
          Service = {
            Type = "oneshot";
            ExecStart = lib.getExe sync;
          };
        };
        systemd.user.timers.nextcloud-sync = {
          Unit.Description = "Nextcloud: sync every five minutes";
          Timer = {
            OnCalendar = "*:0/5";
            OnBootSec = "2min";
            Persistent = true;
          };
          Install.WantedBy = [ "timers.target" ];
        };
      };
  };
}
