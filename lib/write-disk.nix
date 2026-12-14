# The program that erases a disk and writes a layout with one LUKS volume on
# it, and the options that make ravnix-second-disk run it after its checks
# (tools/ravnix-second-disk/README.md). Two use it: the laptop for its second
# disk (hosts/laptop/second-disk-command.nix) and the rescue system for
# huginn's own (hosts/rescue).
#
#   layout      { device }: a disko layout with one disk
#   model, serial
#               the disk
#   systemSerial
#               the disk the running system is on, which is refused
#   mountPoint  where the new file systems are left mounted, the LUKS volume
#               open; null closes it
{
  inputs,
  pkgs,
  lib,
}:
{
  layout,
  model,
  serial,
  systemSerial,
  mountPoint ? null,
}:
let
  device = import ./nvme-by-id.nix { inherit lib; } { inherit model serial; };
  plain = layout { inherit device; };
  name = lib.head (lib.attrNames plain.disko.devices.disk);

  # In disko's order, which makes the partition numbers: by priority, where a
  # partition that takes the rest of the disk comes last, and then by name.
  partitions = lib.imap1 (number: p: p // { device = "${device}-part${toString number}"; }) (
    lib.sortOn (p: [
      (p.content.priority or (if p.content.size == "100%" then 9001 else 1000))
      p.name
    ]) (lib.mapAttrsToList (name: content: { inherit name content; }) plain.disko.devices.disk.${name}.content.partitions)
  );
  luks = lib.findFirst (p: p.content.content.type == "luks") (throw "the layout has no LUKS volume") partitions;
  mapping = luks.content.content.name;

  # For the writing, each partition is the disk's own, by its by-id link, and
  # not whatever disk-NAME-* points at: another disk with the same labels, a
  # clone on USB for instance, would win that link half of the time. And
  # disko keeps a file system or a LUKS header it finds in a new partition, so
  # one left over from an older table, which wiping the disk's current
  # partitions misses, is wiped first. Only for the writing: a layout that
  # wipes is nothing a host should import.
  writing = lib.recursiveUpdate plain {
    disko.devices.disk.${name}.content.partitions = lib.listToAttrs (
      map (
        p:
        lib.nameValuePair p.name {
          inherit (p) device;
          content.preCreateHook = ''
            wipefs --all --force "${p.device}"
          '';
        }
      ) partitions
    );
  };
  disko = import inputs.disko (
    { inherit lib; } // lib.optionalAttrs (mountPoint != null) { rootMountPoint = mountPoint; }
  );

  # Not disko's own destroy step: it removes every LVM group and ZFS pool it
  # finds a member of on the disk, by the name of the group or pool, and so
  # writes to other disks too where one spans them or shares its name. Nothing
  # on this disk is open, the tool has made sure of that, so its partition
  # table is all that has to go; disko then writes a new one. Without --force
  # wipefs refuses a disk that came into use after the tool's last look.
  #
  # disko leaves the new LUKS volume open; it is closed again, also when the
  # formatting stops half-way, unless the new system is to stay mounted. The
  # tool has made sure that no mapping of that name was there before.
  format = pkgs.writeShellScript "ravnix-format-${name}" ''
    set -eu
    export PATH=${
      lib.makeBinPath [
        pkgs.bash
        pkgs.coreutils
      ]
    }
    close() {
      ${lib.optionalString (mountPoint != null) ''
        if ${lib.getExe' pkgs.util-linux "mountpoint"} -q "${mountPoint}"; then ${lib.getExe' pkgs.util-linux "umount"} -R "${mountPoint}"; fi
      ''}
      if [ -e /dev/mapper/${mapping} ]; then ${lib.getExe pkgs.cryptsetup} close ${mapping}; fi
    }
    trap close EXIT
    ${lib.getExe' pkgs.util-linux "wipefs"} --all "${device}"
    ${
      if mountPoint == null then
        "${disko._cliFormat writing pkgs}/bin/disko-format"
      else
        ''
          ${disko._cliFormatMount writing pkgs}/bin/disko-format-mount
          trap - EXIT
        ''
    }
  '';
in
{
  inherit device mapping partitions;

  arguments = [
    "--model"
    model
    "--serial"
    serial
    "--system-serial"
    systemSerial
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
    "disk-${name}-${p.name}=${p.content.size}"
  ]) partitions;
}
