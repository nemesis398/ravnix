# The server shape's swap: zram alone, as the maintainer decided on
# 2026-12-02 (hosts/server/zram.nix): half the RAM with no cap, zstd,
# priority 100. The shape is evaluated on its own and as the VM form builds
# it, and zram-generator's own settings are checked too, because it reads
# the size as an expression of the RAM in MiB.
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
    inputs.nixpkgs.lib.nixosSystem {
      modules = [
        ../../templates/default/me.nix
        {
          system.stateVersion = "26.11";
          nixpkgs.hostPlatform = system;
        }
      ]
      ++ modules;
    };
  bare = build [ self.nixosModules.server ];
  vm = build [
    self.nixosModules.server
    self.nixosModules.server-vm
  ];

  zramAsDecided =
    s:
    let
      z = s.config.zramSwap;
      gen = s.config.services.zram-generator.settings.zram0 or { };
    in
    z.enable
    && z.memoryPercent == 50
    && z.memoryMax == null
    && z.algorithm == "zstd"
    && z.priority == 100
    && (gen.zram-size or null) == "50 / 100 * ram"
    && (gen.compression-algorithm or null) == "zstd";

  check = cond: msg: lib.optional (!cond) msg;
  failures =
    check (zramAsDecided bare) "the server shape has no zram of half the RAM with zstd at priority 100"
    ++ check (zramAsDecided vm) "the server VM has no zram of half the RAM with zstd at priority 100"
    ++ check (vm.config.swapDevices == [ ]) "the server VM has a swap device; zram is its only swap";
in
pkgs.runCommand "server-zram" { } (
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
