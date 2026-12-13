# ravnix-second-disk: erases the laptop's second disk and writes its layout,
# after every check that it is that disk and that the user means it
# (README.md). hosts/laptop/second-disk-command.nix gives it its options.
{
  buildOdinTool,
  pkgs,
  lib,
  ...
}:
buildOdinTool {
  name = "ravnix-second-disk";
  src = ./.;
  tests = ./tests;
  bench = ./bench;
  odinFlags = [ "-define:LSBLK=${lib.getExe' pkgs.util-linux "lsblk"}" ];
  # The bench reads a whole configuration and prints the usage: everything
  # after that needs root and a disk.
  benchArgs = [
    "--model"
    "Example SSD 2TB"
    "--serial"
    "EXAMPLE1SERIAL"
    "--system-serial"
    "EXAMPLE0SERIAL"
    "--device"
    "/dev/disk/by-id/nvme-Example_SSD_2TB_EXAMPLE1SERIAL"
    "--mapping"
    "rescue"
    "--guard"
    "/bin/guard"
    "--format-program"
    "/bin/format"
    "--install-program"
    "/bin/install"
    "--partition"
    "disk-second-ESP=1G"
    "--partition"
    "disk-second-rescue=40G"
    "--partition"
    "disk-second-backup=300G"
    "format"
    "--dry-run"
    "--help"
  ];
}
