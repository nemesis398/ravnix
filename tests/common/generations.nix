# The boot menu's module (modules/common/generations.nix) on both shapes, and
# where it must stay away. tests/common/generations-vm.nix shows that it
# works; this shows that each host gets it, and gets it right:
#
#   - both shapes name the entries after each install of the boot loader, where
#     the builder puts them, and a failure there is caught;
#   - the garbage collection waits for the prune and does not run without it,
#     and the prune writes the menu of the profile, not of the running system;
#   - a host without systemd-boot, with boot counting or without Nix gets
#     nothing.
{
  self,
  inputs,
  lib,
  pkgs,
  system,
  ...
}:
let
  build =
    modules:
    (inputs.nixpkgs.lib.nixosSystem {
      modules = [
        ../../templates/default/me.nix
        {
          system.stateVersion = "26.11";
          nixpkgs.hostPlatform = system;
          networking.hostName = lib.mkForce "alpha";
        }
      ]
      ++ modules;
    }).config;

  laptop = build [ self.nixosModules.laptop ];
  server = build [
    self.nixosModules.server
    self.nixosModules.server-vm
  ];
  xbootldr = build [
    self.nixosModules.laptop
    {
      boot.loader.efi.efiSysMountPoint = "/efi";
      boot.loader.systemd-boot.xbootldrMountPoint = "/boot loader";
    }
  ];
  # The bare server shape names no boot loader.
  without = {
    "a host without systemd-boot" = build [ self.nixosModules.server ];
    "a host with boot counting" = build [
      self.nixosModules.laptop
      { boot.loader.systemd-boot.bootCounting.enable = true; }
    ];
    "a host without Nix" = build [
      self.nixosModules.laptop
      { nix.enable = false; }
    ];
  };

  check = cond: msg: lib.optional (!cond) msg;
  prune = "ravnix-generations-prune.service";
  hasIt =
    name: c:
    let
      units = c.systemd.services;
      timer = c.systemd.timers.ravnix-generations-worked;
      exec = units.ravnix-generations-prune.serviceConfig.ExecStart;
      install = c.boot.loader.systemd-boot.extraInstallCommands;
    in
    check (lib.hasInfix "ravnix-generations titles --esp /boot --host alpha ||" install) "${name}: the titles are set with: ${install}"
    ++ check (lib.elem prune units.nix-gc.requires) "${name}: garbage is collected when the prune failed"
    ++ check (lib.elem prune units.nix-gc.after) "${name}: garbage is collected before the prune is done"
    ++ check (
      lib.length exec == 2
      && lib.hasSuffix "/bin/ravnix-generations prune" (lib.head exec)
      && lib.last exec == "/nix/var/nix/profiles/system/bin/switch-to-configuration boot"
    ) "${name}: the prune runs ${toString exec}"
    ++ check (
      timer.timerConfig.OnBootSec == "1h" && timer.timerConfig.OnUnitActiveSec == "1h"
    ) "${name}: the hours are not counted hourly"
    ++ check (lib.elem "timers.target" timer.wantedBy) "${name}: nothing starts the hourly timer"
    ++ check (lib.any (
      p: lib.getName p == "ravnix-generations"
    ) c.environment.systemPackages) "${name}: root cannot run ravnix-generations note";
  hasNothing =
    name: c:
    check (
      !lib.any (lib.hasPrefix "ravnix-generations") (
        lib.attrNames c.systemd.services ++ lib.attrNames c.systemd.timers
      )
    ) "${name} gets a unit"
    ++ check (
      !lib.hasInfix "ravnix-generations" c.boot.loader.systemd-boot.extraInstallCommands
    ) "${name} gets titles"
    ++ check (
      !lib.elem prune (c.systemd.services.nix-gc.requires or [ ])
    ) "${name}: the garbage collection waits for a prune that is not there";

  failures =
    hasIt "laptop" laptop
    ++ hasIt "server" server
    ++ check (lib.hasInfix "titles --esp '/boot loader' --host alpha ||" xbootldr.boot.loader.systemd-boot.extraInstallCommands) "with an XBOOTLDR partition the titles are not set there"
    ++ lib.concatLists (lib.mapAttrsToList hasNothing without);
in
pkgs.runCommand "common-generations" { } (
  if failures == [ ] then
    ''
      touch $out
    ''
  else
    ''
      printf '%s\n' ${lib.escapeShellArgs failures} >&2
      exit 1
    ''
)
