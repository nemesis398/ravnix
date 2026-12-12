# Keeping the root disk from filling with the Nix store, on every host.
#
# Without this, nothing collects Nix's garbage: a server whose agents run VM
# tests and dev shells piled up 17 GiB of dead store paths in four weeks on a
# 63 GB root, and a reboot frees none of it. So, as the maintainer decided on
# 2026-12-06 and 2026-12-12:
#
#   - Nix collects garbage weekly, and only what no system needs any more: it
#     deletes no generation, so nix.gc.options stays empty. Which systems stay
#     is not a matter of age alone: ./generations.nix decides it, and runs
#     before each collection. A missed run (a laptop that was off) catches up
#     at the next boot, which is NixOS's default (persistent).
#   - The store is deduplicated weekly, by hard links.
#   - Between the runs, Nix collects garbage on its own once a build finds
#     less than 5 GiB free, until 15 GiB are free. Not in a NixOS test node
#     (it alone declares options.testing): the VM tests run on disks of 1 to
#     4 GiB, and a floor above the disk would collect garbage in the middle of
#     a test, paths that a test copied in without a root included.
#   - A container runs neither weekly job: its store is the host's, or it
#     comes with the image, where deleting or linking a path frees nothing and
#     fills the writable layer.
#   - /tmp is emptied at boot and stays on disk, not tmpfs: it was never the
#     space problem, a local build still has room in it, and the NVIDIA
#     suspend spill keeps off RAM (modules/hardware/*/nvidia.nix).
#
# NixOS's own timers run daily (03:15 and 03:45), hence the dates. Every value
# is a default: a host sets its own plainly, for example
# `nix.gc.options = "--max-freed 10G";`. An option that deletes generations
# does not belong there: it would run after ./generations.nix has written the
# boot menu, which then lists systems that are gone.
# tests/common/store-cleanup.nix checks both shapes, a host's override and a
# test node.
{
  config,
  lib,
  options,
  ...
}:
let
  ownStore = !config.boot.isContainer;
in
{
  nix.gc = {
    automatic = lib.mkIf ownStore (lib.mkDefault true);
    dates = lib.mkDefault [ "weekly" ];
    options = lib.mkDefault "";
  };

  nix.optimise = {
    automatic = lib.mkIf ownStore (lib.mkDefault true);
    dates = lib.mkDefault [ "weekly" ];
  };

  nix.settings = lib.mkIf (!(options ? testing)) {
    min-free = lib.mkDefault (5 * 1024 * 1024 * 1024);
    max-free = lib.mkDefault (15 * 1024 * 1024 * 1024);
  };

  boot.tmp.cleanOnBoot = lib.mkDefault true;
}
