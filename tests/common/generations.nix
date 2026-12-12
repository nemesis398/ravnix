# The boot menu's module (modules/common/generations.nix) on both shapes, and
# where it must stay away. tests/common/generations-vm.nix shows that it
# works; this shows that each host gets it, and gets it right:
#
#   - both shapes name the entries after each install of the boot loader, where
#     the builder puts them, without waiting for the switch they run in, and a
#     failure there is caught;
#   - the garbage collection waits for the prune and does not run without it,
#     and the prune writes the menu of the profile, not of the running system,
#     before it releases the systems it deleted;
#   - the prune knows how many entries the builder shows;
#   - a garbage collection that deletes generations itself, after the prune
#     has written the menu, draws a warning, and no other option does;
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
  limited =
    limit:
    build [
      self.nixosModules.laptop
      { boot.loader.systemd-boot.configurationLimit = limit; }
    ];
  collecting =
    options:
    build [
      self.nixosModules.laptop
      { nix.gc.options = options; }
    ];
  warned = c: lib.any (lib.hasInfix "nix.gc.options") c.warnings;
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
  pruneOf = c: lib.head c.systemd.services.ravnix-generations-prune.serviceConfig.ExecStart;
  hasIt =
    name: c:
    let
      units = c.systemd.services;
      timer = c.systemd.timers.ravnix-generations-worked;
      exec = units.ravnix-generations-prune.serviceConfig.ExecStart;
      install = c.boot.loader.systemd-boot.extraInstallCommands;
    in
    check (lib.hasInfix "ravnix-generations titles --in-builder --esp /boot --host alpha ||" install) "${name}: the titles are set with: ${install}"
    ++ check (lib.elem prune units.nix-gc.requires) "${name}: garbage is collected when the prune failed"
    ++ check (lib.elem prune units.nix-gc.after) "${name}: garbage is collected before the prune is done"
    ++ check (
      lib.length exec == 3
      && lib.hasInfix "/bin/ravnix-generations prune" (lib.head exec)
      && lib.elemAt exec 1 == "/nix/var/nix/profiles/system/bin/switch-to-configuration boot"
      && lib.hasSuffix "/bin/ravnix-generations release" (lib.last exec)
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
    ++ check (lib.hasInfix "titles --in-builder --esp '/boot loader' --host alpha ||" xbootldr.boot.loader.systemd-boot.extraInstallCommands) "with an XBOOTLDR partition the titles are not set there"
    ++ check (lib.hasSuffix "/bin/ravnix-generations prune --limit 5" (pruneOf (limited 5))) "with a limit of 5 the prune runs ${pruneOf (limited 5)}"
    # The builder shows every generation for 0, as for null.
    ++
      lib.concatMap
        (
          limit:
          check (lib.hasSuffix "/bin/ravnix-generations prune" (pruneOf (limited limit))) "with the limit ${toString limit} the prune runs ${pruneOf (limited limit)}"
        )
        [
          0
          null
        ]
    ++ lib.concatMap (o: check (warned (collecting o)) "no warning for nix.gc.options = '${o}'") [
      "--delete-older-than 30d"
      "--max-freed 10G --delete-old"
      "-d"
    ]
    ++ lib.concatMap (o: check (!warned (collecting o)) "a warning for nix.gc.options = '${o}'") [
      ""
      "--max-freed 10G"
    ]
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
