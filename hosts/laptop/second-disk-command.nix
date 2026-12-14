# ravnix-second-disk on a laptop that sets ravnix.laptop.secondDisk: the tool
# (tools/ravnix-second-disk/README.md) with the disk, huginn's serial and the
# programs that write ./second-disk.nix and the rescue system built in, so that
#
#   sudo ravnix-second-disk format [--dry-run]
#   sudo ravnix-second-disk install-rescue SYSTEM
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

  disk = import ../../lib/write-disk.nix { inherit inputs pkgs lib; } {
    layout = import ./second-disk.nix;
    inherit (secondDisk) model serial;
    systemSerial = diskSerial;
  };
  partition = name: lib.findFirst (p: p.name == name) null disk.partitions;
  mount =
    p: content: device:
    "mount -t ${content.format or content.type} -o ${lib.concatStringsSep "," content.mountOptions} ${device} \"$root\"${p}";
  esp = partition "ESP";
  rescue = partition "rescue";

  # Puts the system $1 onto the rescue partition. It runs in a mount namespace
  # of its own, so no other process sees the rescue system mounted. The mount
  # point is not for root alone, because nixos-install refuses one that other
  # users cannot enter.
  install = pkgs.writeShellScript "ravnix-install-rescue" ''
    set -eu
    export PATH=${
      lib.makeBinPath [
        pkgs.bash
        pkgs.coreutils
        pkgs.util-linux
        pkgs.cryptsetup
        pkgs.nixos-install
        config.nix.package
      ]
    }
    export HOME=/root
    umask 022
    if [ "$1" != --alone ]; then
      exec unshare --mount --propagation private -- "$0" --alone "$1"
    fi
    root=/run/ravnix-rescue-install
    close() {
      if mountpoint -q "$root"; then umount -R "$root"; fi
      if [ -e /dev/mapper/${disk.mapping} ]; then cryptsetup close ${disk.mapping}; fi
    }
    trap close EXIT
    cryptsetup open "${rescue.device}" ${disk.mapping}
    mkdir -p "$root"
    ${mount "" rescue.content.content.content "/dev/mapper/${disk.mapping}"}
    mkdir -p "$root${esp.content.content.mountpoint}"
    ${mount esp.content.content.mountpoint esp.content.content "\"${esp.device}\""}
    nixos-install --root "$root" --system "$2" --no-root-password --no-channel-copy
    sync
    close
    trap - EXIT
  '';

  arguments = disk.arguments ++ [
    "--install-program"
    "${install}"
  ];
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
