# The boot menu: what its entries say, and which systems stay in it
# (tools/ravnix-generations), on every host that starts with systemd-boot.
#
#   - After each install of the boot loader, `titles` names the entries by
#     date, change, kernel and days worked. A title that cannot be set is a
#     warning: the entries start all the same, and a switch never fails for
#     it. `--in-builder`, because this runs inside the switch, whose lock the
#     command would wait for otherwise.
#   - ravnix-generations-worked.timer counts the hours of the booted system.
#     Its clock stands still while the machine sleeps.
#   - nix-gc.service pulls in ravnix-generations-prune.service and waits for
#     it: the prune deletes the generations that do not stay and makes a root
#     of the garbage collector for each of their systems, then the menu is
#     written again without them, then the roots go, and only then is garbage
#     collected. If a step fails, this unit collects nothing, and the roots
#     stay until a later run gets through: until then Nix's own collection for
#     a full disk (min-free) or one by hand leaves the systems alone whose
#     entries are still in the menu. The menu is written for the system that
#     the profile points to, not for the running one: after a rollback or a
#     `nixos-rebuild boot` the two differ, and the prune must not change what
#     starts next.
#   - With boot.loader.systemd-boot.configurationLimit the builder shows only
#     the last so many generations by number, so the prune gets the limit too
#     and leaves no more than that: the booted system would not be among them
#     otherwise.
#
# The text of the change comes from whoever switches: `ravnix-generations note
# TEXT`, as root, after the switch; `note -- TEXT` takes any text.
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
  # 0 is no limit for the builder either.
  limit = lib.optionalString (
    cfg.configurationLimit != null && cfg.configurationLimit > 0
  ) " --limit ${toString cfg.configurationLimit}";
  # Where the builder writes the entries.
  entriesOn =
    if cfg.xbootldrMountPoint != null then
      cfg.xbootldrMountPoint
    else
      config.boot.loader.efi.efiSysMountPoint;
  deletesGenerations = lib.any (word: lib.hasPrefix "--delete-old" word || word == "-d") (
    lib.splitString " " config.nix.gc.options
  );
in
{
  config = lib.mkIf (cfg.enable && !cfg.bootCounting.enable && config.nix.enable) {
    environment.systemPackages = [ tool ];

    warnings = lib.optional deletesGenerations ''
      nix.gc.options = "${config.nix.gc.options}" deletes generations after the boot menu
      is written, which then lists systems that no longer start. Leave these options
      out: ravnix-generations decides which systems stay.
    '';

    # One script with `set -e` runs this after the builder, so a failure has
    # to be caught here.
    boot.loader.systemd-boot.extraInstallCommands = ''
      ${lib.getExe tool} titles --in-builder --esp ${lib.escapeShellArg entriesOn} --host ${lib.escapeShellArg config.networking.hostName} ||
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
          "${lib.getExe tool} prune${limit}"
          "/nix/var/nix/profiles/system/bin/switch-to-configuration boot"
          "${lib.getExe tool} release"
        ];
      };
    };
    systemd.services.nix-gc = {
      requires = [ "ravnix-generations-prune.service" ];
      after = [ "ravnix-generations-prune.service" ];
    };
  };
}
