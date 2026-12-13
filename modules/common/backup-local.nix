# The home's backup to the laptop's second disk, for NixOS, where
# ravnix.backup.local is set: restic, from a system unit and its timer, with
# neither the vault nor the network. The programs are in
# ./backup-local-scripts.nix.
#
# The unit is root's, not a dynamic user's as the NAS backup's is
# (./backup-system.nix): it mounts the partition, and the repository belongs
# to root. The hardening that DynamicUser= brings there is written out here.
# The mount lies in the unit's own mount namespace, below a directory only
# root can enter, so neither the desktop nor a process of the user sees it,
# and it is gone with the unit's last process, however that ended. restic
# itself gets no capability but CAP_DAC_READ_SEARCH.
#
# The timer fires every four hours, and ravnix-backup-local-due decides: on
# AC power the run goes ahead, on battery only when the newest snapshot is a
# day old. That needs both answers at once, so it is an ExecCondition= and
# not ConditionACPower=; a skipped run is no failure either way.
#
# A skipped run leaves no trace, so the user's part, ravnix-backup-local-watch,
# counts the days since the newest snapshot, not since the last result. It
# runs when the result of a run changes, which brings a failure to the desktop
# at once, and every five minutes, which brings it to the `backups` room soon
# after the vault is unlocked.
{ config, lib, pkgs, ... }:
let
  cfg = config.ravnix.backup.local;
  user = config.ravnix.user.username;
  scripts = import ./backup-local-scripts.nix { inherit lib pkgs; } {
    inherit cfg;
    inherit (config.users.users.${user}) home;
    host = config.networking.hostName;
  };
  name = "ravnix-backup-local";
  status = "/var/lib/${name}/status";
in
{
  config = lib.mkIf (cfg != null) {
    assertions =
      map (message: {
        assertion = false;
        inherit message;
      }) scripts.problems
      ++ [
        {
          assertion = config.networking.hostName != "";
          message = "ravnix.backup.local needs networking.hostName: the snapshots carry it.";
        }
      ];

    systemd.services.${name} = {
      description = "Backup of the home to the second disk (restic)";
      # A switch must not start a backup by restarting the unit.
      restartIfChanged = false;
      serviceConfig = {
        Type = "oneshot";
        ExecCondition = lib.getExe scripts.due;
        ExecStart = lib.getExe scripts.run;
        ExecStopPost = lib.getExe scripts.record;
        RuntimeDirectory = name;
        RuntimeDirectoryMode = "0700";
        StateDirectory = name;
        CacheDirectory = name;
        CacheDirectoryMode = "0700";
        # CAP_SYS_ADMIN mounts, CAP_SETPCAP gives it up for restic.
        CapabilityBoundingSet = [
          "CAP_DAC_READ_SEARCH"
          "CAP_SYS_ADMIN"
          "CAP_SETPCAP"
        ];
        PrivateMounts = true;
        ProtectSystem = "strict";
        # The lock of the second disk.
        ReadWritePaths = [ "/run/lock" ];
        ProtectHome = "read-only";
        PrivateTmp = true;
        PrivateNetwork = true;
        NoNewPrivileges = true;
        RestrictSUIDSGID = true;
        Nice = 10;
        IOSchedulingClass = "idle";
      };
    };
    systemd.timers.${name} = {
      description = "Backup of the home to the second disk, on its calendar";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.onAc;
        Persistent = true;
        RandomizedDelaySec = "10min";
      };
    };

    home-manager.users.${user}.systemd.user = {
      services."${name}-watch" = {
        Unit = {
          Description = "Tell about a local backup that failed or is too old";
          # Past the limit the path unit would fail too, and watch no more.
          StartLimitIntervalSec = 0;
        };
        Service = {
          Type = "oneshot";
          ExecStart = "${lib.getExe scripts.watch} ${status}";
          StateDirectory = name;
          # ravnix-notify takes up to 250 s for a message, and there are two.
          TimeoutStartSec = "10min";
        };
      };
      paths."${name}-watch" = {
        Unit.Description = "Watch the result of the local backup";
        Path.PathChanged = status;
        Install.WantedBy = [ "paths.target" ];
      };
      timers."${name}-watch" = {
        Unit.Description = "Look after the local backup's age and its messages";
        Timer = {
          OnStartupSec = "1min";
          OnUnitInactiveSec = "5min";
        };
        Install.WantedBy = [ "timers.target" ];
      };
    };
  };
}
