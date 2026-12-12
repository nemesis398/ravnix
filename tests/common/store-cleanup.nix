# The store cleanup that both shapes share (modules/common/store-cleanup.nix),
# as the maintainer decided on 2026-12-06 and 2026-12-12: Nix collects garbage
# weekly and deletes no generation with it, dedups the store weekly (NixOS's
# own default for both is daily), collects mid-build below 5 GiB free until
# 15 GiB are free, and empties /tmp at boot, which stays on disk.
#
# Each shape is evaluated on its own. A host that sets a value plainly must
# get its own value, not a conflict, since every value is a default. A NixOS
# test node gets no low-disk floor: the VM tests run on disks of 1 to 4 GiB,
# where a 5 GiB floor would collect garbage in the middle of a test. A
# container collects and dedups nothing by the week: its store is the host's
# or the image's.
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
    stateVersion: modules:
    inputs.nixpkgs.lib.nixosSystem {
      modules = [
        ../../templates/default/me.nix
        {
          system.stateVersion = stateVersion;
          nixpkgs.hostPlatform = system;
        }
      ]
      ++ modules;
    };
  # The server as its VM form builds it: the bare shape names no root file
  # system and no boot loader, so it evaluates but its system does not.
  server = build "26.11" [
    self.nixosModules.server
    self.nixosModules.server-vm
  ];
  laptop = build "26.05" [ self.nixosModules.laptop ];
  overridden = build "26.11" [
    self.nixosModules.server
    {
      nix.gc.options = "--max-freed 10G";
      nix.settings.min-free = 1073741824;
      boot.tmp.cleanOnBoot = false;
    }
  ];
  testNode = build "26.11" [
    self.nixosModules.server
    "${inputs.nixpkgs}/nixos/modules/testing/test-instrumentation.nix"
  ];

  container = build "26.11" [
    self.nixosModules.server
    { boot.isContainer = true; }
  ];

  evaluates =
    s:
    (builtins.tryEval (builtins.unsafeDiscardStringContext s.config.system.build.toplevel.drvPath))
    .success;

  check = cond: msg: lib.optional (!cond) msg;
  asDecided =
    name: s:
    let
      c = s.config;
    in
    check c.nix.gc.automatic "${name}: nix.gc is not automatic"
    ++ check (c.nix.gc.dates == [ "weekly" ]) "${name}: nix.gc.dates is ${toString c.nix.gc.dates}, not weekly"
    ++ check (
      c.nix.gc.options == ""
    ) "${name}: nix.gc.options is '${c.nix.gc.options}', so the weekly run deletes generations"
    ++ check c.nix.gc.persistent "${name}: a missed GC run does not catch up at the next boot"
    ++ check c.nix.optimise.automatic "${name}: nix.optimise is not automatic"
    ++ check (
      c.nix.optimise.dates == [ "weekly" ]
    ) "${name}: nix.optimise.dates is ${toString c.nix.optimise.dates}, not weekly"
    ++ check (
      (c.nix.settings.min-free or null) == 5368709120
    ) "${name}: min-free is ${toString (c.nix.settings.min-free or "unset")}, not 5 GiB"
    ++ check (
      (c.nix.settings.max-free or null) == 16106127360
    ) "${name}: max-free is ${toString (c.nix.settings.max-free or "unset")}, not 15 GiB"
    ++ check c.boot.tmp.cleanOnBoot "${name}: /tmp is not emptied at boot"
    ++ check (lib.elem "D! /tmp 1777 root root" c.systemd.tmpfiles.rules) "${name}: no tmpfiles rule that empties /tmp at boot"
    ++ check (evaluates s) "${name}: the system does not evaluate";

  o = overridden.config;
  t = testNode.config;
  n = container.config;
  failures =
    asDecided "server" server
    ++ asDecided "laptop" laptop
    ++ check (
      o.nix.gc.options == "--max-freed 10G"
    ) "a host's own nix.gc.options does not win: ${o.nix.gc.options}"
    ++ check (
      (o.nix.settings.min-free or null) == 1073741824
    ) "a host's own min-free does not win: ${toString (o.nix.settings.min-free or "unset")}"
    ++ check (!o.boot.tmp.cleanOnBoot) "a host's own boot.tmp.cleanOnBoot = false does not win"
    ++ check o.nix.gc.automatic "a host that sets its own nix.gc.options loses the GC timer"
    ++ check (!(t.nix.settings ? min-free)) "a NixOS test node has a min-free"
    ++ check (!(t.nix.settings ? max-free)) "a NixOS test node has a max-free"
    ++ check t.nix.gc.automatic "a NixOS test node has no GC timer"
    ++ check (evaluates container) "a container does not evaluate"
    ++ check (!n.nix.gc.automatic) "a container collects garbage weekly"
    ++ check (!n.nix.optimise.automatic) "a container dedups its store weekly";
in
pkgs.runCommand "common-store-cleanup" { } (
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
