# The boot menu: what its entries say, and which systems stay in it
# (tools/ravnix-generations), on every host that starts with systemd-boot.
#
#   - After each install of the boot loader, `titles` names the entries by
#     date, change, kernel and days worked. A title that cannot be set is a
#     warning: the entries start all the same, and a switch never fails for
#     it.
#   - ravnix-generations-worked.timer counts the hours of the booted system.
#     Its clock stands still while the machine sleeps.
#   - nix-gc.service pulls in ravnix-generations-prune.service and waits for
#     it: the prune deletes the generations that do not stay, then the menu is
#     written again without them, and only then is garbage collected. If one of
#     the first two fails, nothing is collected, so every entry that is still
#     in the menu starts. The menu is written for the system that the profile
#     points to, not for the running one: after a rollback or a
#     `nixos-rebuild boot` the two differ, and the prune must not change what
#     starts next.
#
# The text of the change comes from whoever switches: `ravnix-generations note
# TEXT`, as root, after the switch.
#
# With boot.loader.systemd-boot.bootCounting this module does nothing: the
# builder finds a counted entry by the hash of what is in it, so a changed
# title would make it write the entry anew and reset its counter at every
# switch.
#
# tests/common/generations.nix checks both shapes, and
# tests/common/generations-vm.nix boots what a prune leaves.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.boot.loader.systemd-boot;
  tool = pkgs.ravnix.ravnix-generations;
  # Where the builder writes the entries.
  entriesOn =
    if cfg.xbootldrMountPoint != null then
      cfg.xbootldrMountPoint
    else
      config.boot.loader.efi.efiSysMountPoint;
in
{
  config = lib.mkIf (cfg.enable && !cfg.bootCounting.enable && config.nix.enable) {
    environment.systemPackages = [ tool ];

    # One script with `set -e` runs this after the builder, so a failure has
    # to be caught here.
    boot.loader.systemd-boot.extraInstallCommands = ''
      ${lib.getExe tool} titles --esp ${lib.escapeShellArg entriesOn} --host ${lib.escapeShellArg config.networking.hostName} ||
        echo "warning: the boot menu keeps the titles it has; every entry starts" >&2
    '';

    systemd.services.ravnix-generations-worked = {
      description = "Count an hour for the booted system";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${lib.getExe tool} worked";
      };
    };
    systemd.timers.ravnix-generations-worked = {
      description = "Count the hours of the booted system";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "1h";
        OnUnitActiveSec = "1h";
      };
    };

    systemd.services.ravnix-generations-prune = {
      description = "Delete the systems that do not stay in the boot menu";
      # nix-env, which deletes them.
      path = [ config.nix.package ];
      # A switch that runs at the same time must not stop it half way.
      restartIfChanged = false;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = [
          "${lib.getExe tool} prune"
          "/nix/var/nix/profiles/system/bin/switch-to-configuration boot"
        ];
      };
    };
    systemd.services.nix-gc = {
      requires = [ "ravnix-generations-prune.service" ];
      after = [ "ravnix-generations-prune.service" ];
    };
  };
}
