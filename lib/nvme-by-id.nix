# udev's /dev/disk/by-id link of an NVMe disk, from the model and the serial
# as lsblk prints them: nvme-<model>_<serial>, where each run of white space
# is one "_" and every character but letters, digits and #+-.:=@_ is "_" too
# (udev's string_escape=replace, for ASCII). It names the disk by what the
# private flake says and never by a kernel name, which can be the other disk
# after the next boot. tests/laptop/disko.nix and tests/laptop/second-disk.nix
# hold it against udev's own links, on a VM's NVMe disks.
{ lib }:
{ model, serial }:
let
  udevName =
    s:
    lib.concatMapStrings (c: if builtins.match "[0-9A-Za-z#+.:=@_-]" c != null then c else "_") (
      lib.stringToCharacters (
        lib.concatStringsSep "_" (
          lib.filter (w: builtins.isString w && w != "") (builtins.split "[[:space:]]+" s)
        )
      )
    );
in
"/dev/disk/by-id/nvme-${udevName model}_${udevName serial}"
