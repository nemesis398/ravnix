# ravnix-second-disk on a laptop that sets ravnix.laptop.secondDisk: the tool
# (tools/ravnix-second-disk/README.md) with the disk, huginn's serial and the
# program that writes ./second-disk.nix built in, so that
#
#   sudo ravnix-second-disk format [--dry-run]
#
# is all there is to type, and nothing typed can name another disk. Only the
# command comes from the layout: no file system, LUKS device or swap.
{ inputs }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.ravnix.laptop) secondDisk diskSerial;

  device = import ../../lib/nvme-by-id.nix { inherit lib; } {
    inherit (secondDisk) model serial;
  };
  layout = import ./second-disk.nix { inherit device; };
  inherit (layout.disko.devices.disk.second.content) partitions;
  mapping = partitions.rescue.content.name;

  # For the writing, each partition is the disk's own, by its by-id link, and
  # not whatever disk-second-* points at: a second disk with the same labels,
  # a clone on USB for instance, would win that link half of the time. And
  # disko keeps a file system or a LUKS header it finds in a new partition, so
  # one left over from an older table, which wiping the disk's current
  # partitions misses, is wiped first. Only for the writing: a layout that
  # wipes is nothing a host should import.
  writing = lib.recursiveUpdate layout {
    disko.devices.disk.second.content.partitions = lib.mapAttrs (
      _: p:
      let
        partition = "${device}-part${toString p.priority}";
      in
      {
        device = partition;
        content.preCreateHook = ''
          wipefs --all --force "${partition}"
        '';
      }
    ) partitions;
  };
  disko = import inputs.disko { inherit lib; };

  # Not disko's own destroy step: it removes every LVM group and ZFS pool it
  # finds a member of on the disk, by the name of the group or pool, and so
  # writes to other disks too where one spans them or shares its name. Nothing
  # on this disk is open, the tool has made sure of that, so its partition
  # table is all that has to go; disko then writes a new one.
  #
  # disko leaves the new LUKS volume open; it is closed again, also when the
  # formatting stops half-way. The tool has made sure that no mapping of that
  # name was there before.
  format = pkgs.writeShellScript "ravnix-second-disk-format" ''
    set -eu
    export PATH=${
      lib.makeBinPath [
        pkgs.bash
        pkgs.coreutils
      ]
    }
    trap 'if [ -e /dev/mapper/${mapping} ]; then ${lib.getExe pkgs.cryptsetup} close ${mapping}; fi' EXIT
    ${lib.getExe' pkgs.util-linux "wipefs"} --all --force "${device}"
    ${disko._cliFormat writing pkgs}/bin/disko-format
  '';

  arguments = [
    "--model"
    secondDisk.model
    "--serial"
    secondDisk.serial
    "--system-serial"
    diskSerial
    "--device"
    device
    "--mapping"
    mapping
    "--guard"
    (lib.getExe pkgs.ravnix.ravnix-disk-guard)
    "--format-program"
    "${format}"
  ]
  ++ lib.concatMap (p: [
    "--partition"
    "disk-second-${p.name}=${p.size}"
  ]) (lib.sortOn (p: p.priority) (lib.mapAttrsToList (name: p: p // { inherit name; }) partitions));
in
{
  config = lib.mkIf (secondDisk != null) {
    environment.systemPackages = [
      (pkgs.writeShellScriptBin "ravnix-second-disk" ''
        exec ${lib.getExe pkgs.ravnix.ravnix-second-disk} ${lib.escapeShellArgs arguments} "$@"
      '')
    ];
  };
}
