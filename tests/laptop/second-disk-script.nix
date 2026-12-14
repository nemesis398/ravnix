# The second disk without a VM: what ravnix.laptop.secondDisk changes on the
# laptop, and what the program that ravnix-second-disk runs may write.
#
#   - hosts/laptop/second-disk.nix takes a /dev/disk/by-id path and nothing
#     else, as hosts/laptop/disko.nix does.
#   - A laptop with secondDisk has the command and is otherwise the same: no
#     file system, LUKS device, swap or disko disk comes from that disk, so
#     no boot waits for it. Without secondDisk there is no command.
#   - huginn's own serial as the second disk's is an evaluation error.
#   - The program names the disk, its partitions by the disk's own by-id
#     links, the mapping rescue and /dev/null, and no other device.
#
# Nothing here runs the program; tests/laptop/second-disk.nix does, in a VM.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  layout = ../../hosts/laptop/second-disk.nix;
  second = {
    model = "Example SSD 2TB";
    serial = "EXAMPLE1SERIAL";
  };
  device = "/dev/disk/by-id/nvme-Example_SSD_2TB_EXAMPLE1SERIAL";

  laptop =
    secondDisk:
    (inputs.nixpkgs.lib.nixosSystem {
      modules = [
        self.nixosModules.laptop
        ../../templates/default/me.nix
        {
          nixpkgs.hostPlatform = system;
          system.stateVersion = "26.05";
          ravnix.laptop.secondDisk = lib.mkForce secondDisk;
        }
      ];
    }).config;
  without = laptop null;
  with' = laptop second;
  commands =
    config: lib.filter (p: lib.getName p == "ravnix-second-disk") config.environment.systemPackages;

  # By device and not whole: both option sets have removed options that throw.
  devices = lib.mapAttrs (_: d: d.device);
  storage = config: {
    fileSystems = devices config.fileSystems;
    swapDevices = map (s: s.device) config.swapDevices;
    luks = devices config.boot.initrd.luks.devices;
    disks = devices config.disko.devices.disk;
  };
  # Where a disk could also be named besides those options.
  unitsOf = config: {
    mounts = map (m: [
      m.what
      m.where
    ]) config.systemd.mounts;
    automounts = map (m: m.where) config.systemd.automounts;
    crypttab = config.environment.etc.crypttab.text or "";
    fstab = config.environment.etc.fstab.text or "";
  };

  complaints =
    serial:
    map (a: a.message) (
      lib.filter (a: !a.assertion && lib.hasInfix "secondDisk" a.message)
        (laptop (second // { inherit serial; })).assertions
    );
  ownSerial = without.ravnix.laptop.diskSerial;

  accepts = dev: (builtins.tryEval (builtins.deepSeq (import layout { device = dev; }) true)).success;
  refused = [
    "/dev/nvme0n1"
    "/dev/nvme1n1"
    "/dev/sda"
    "nvme1n1"
    "/dev/disk/by-id/"
    "/dev/disk/by-id/.."
    "/dev/disk/by-id/../../nvme1n1"
    "/dev/disk/by-partlabel/disk-second-rescue"
    "/dev/mapper/rescue"
    ""
    "/dev/disk/by-id/nvme-x;rm"
    "/dev/disk/by-id/nvme-a b"
    "/dev/disk/by-id/nvme-$(x)"
    "/dev/disk/by-id/nvme-x*"
    "/dev/disk/by-id/nvme-x\ny"
  ];

  failures =
    lib.optional (!accepts device) "the layout refuses the by-id path ${device}"
    ++ map (dev: "the layout accepts ${builtins.toJSON dev}, which is no by-id path") (
      lib.filter accepts refused
    )
    ++ lib.optional ((builtins.tryEval (builtins.deepSeq (import layout { }) true)).success
    ) "the layout evaluates without a device"
    ++ lib.concatMap (
      name:
      lib.optional (
        (storage with').${name} != (storage without).${name}
      ) "with secondDisk the laptop's ${name} are others than without"
    ) (lib.attrNames (storage with'))
    ++ lib.concatMap (
      name:
      lib.optional (
        (unitsOf with').${name} != (unitsOf without).${name}
      ) "with secondDisk the laptop's ${name} are others than without"
    ) (lib.attrNames (unitsOf with'))
    ++
      lib.optional (lib.attrNames with'.disko.devices.disk != [ "huginn" ])
        "the laptop's disko disks are ${toString (lib.attrNames with'.disko.devices.disk)}, not huginn alone"
    ++ lib.optional (
      lib.length (commands with') != 1
    ) "a laptop with secondDisk lacks ravnix-second-disk"
    ++ lib.optional (commands without != [ ]) "a laptop without secondDisk has ravnix-second-disk"
    ++
      lib.concatMap
        (
          serial:
          lib.optional (
            complaints serial == [ ]
          ) "secondDisk takes ${serial}, the serial of the disk the laptop runs from"
        )
        [
          ownSerial
          (lib.toLower ownSerial)
        ]
    ++ lib.optional (complaints second.serial != [ ]) "secondDisk refuses another disk's serial";
in
pkgs.runCommand "laptop-second-disk-script"
  {
    nativeBuildInputs = [ pkgs.ripgrep ];
    inherit device;
    command = lib.getExe' (lib.head (commands with')) "ravnix-second-disk";
    failures = lib.concatStringsSep "\n" failures;
  }
  ''
    fail() { echo "laptop-second-disk-script: $*" >&2; status=1; }
    status=0
    [ -z "$failures" ] || fail "$failures"

    program=$(rg -o -e '--format-program (\S+)' -r '$1' "$command")
    tr -d "'" < "$command" | rg -q -F -- "--partition disk-second-ESP=1G --partition disk-second-rescue=40G --partition disk-second-backup=300G" ||
      fail "the command does not announce the three partitions in order"
    format=$(rg -o '\S+/bin/disko-format' "$program")
    [ -f "$format" ] || fail "no disko script in $program"
    echo "the scripts: $program $format"

    for s in "$program" "$format"; do
      others=$(rg -v '^\s*#' "$s" | rg -o '/dev/[A-Za-z0-9_./-]+' | sort -u |
        rg -v -x -F -e "$device" -e "$device-part1" -e "$device-part2" -e "$device-part3" \
          -e /dev/mapper/rescue -e /dev/null || true)
      [ -z "$others" ] || fail "$s names other devices: $others"
      if rg -q -e 'mkswap|swapon' "$s"; then fail "$s makes swap"; fi
      # What acts on a name finds it on other disks too, and what unmounts or
      # closes would end a use that the command refuses.
      if rg -v '^\s*#' "$s" | rg -v 'export PATH=' | rg -e 'disko-destroy|disk-deactivate|vgremove|zpool|mdadm|umount'; then
        fail "$s reaches beyond the disk"
      fi
    done

    i=0
    for p in ESP:1G rescue:40G backup:300G; do
      i=$((i + 1))
      rg -q -F -- "--new=$i:0:+''${p#*:}" "$format" || fail "partition $i is not ''${p#*:}"
      rg -q -F -- "--change-name=\"$i:disk-second-''${p%:*}\"" "$format" || fail "partition $i is not disk-second-''${p%:*}"
    done
    if rg -q -F -- "--new=4:" "$format"; then fail "there is a fourth partition"; fi
    rg -q -F -- "--typecode=1:EF00" "$format" || fail "the first partition is no ESP"
    rg -q -F -- "Enter password for $device-part2" "$format" || fail "it does not ask for the passphrase"

    [ "$status" = 0 ] && touch "$out"
    exit "$status"
  ''
