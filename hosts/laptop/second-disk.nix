# The layout of the laptop's second disk, for disko: an ESP for the rescue
# system's own boot files, LUKS2 (rescue) holding its btrfs, and a btrfs for
# the local backup, which is not encrypted because its restic repository is.
# The rest of the disk stays unallocated.
#
# Who imports it:
#
#   - ./second-disk-command.nix, whose command writes it;
#   - the rescue system, as its own disko.devices: it mounts the ESP at /boot
#     and rescue at /. The backup partition has no mount point, so no host
#     gets a file system entry for it.
#
# The laptop shape never puts it into its disko.devices: huginn would mount
# the disk at every boot and wait for it (tests/laptop/second-disk-script.nix).
#
# The GPT labels, which every reader finds the partitions by, are
# disk-second-ESP, disk-second-rescue and disk-second-backup; the LUKS mapping
# is rescue, and the backup's btrfs has the label ravnix-backup.
#
# As ./disko.nix does, it takes the disk as `device`, the /dev/disk/by-id path
# that ravnix-disk-guard printed, and refuses anything else.
{
  device ? throw "hosts/laptop/second-disk.nix needs device: the /dev/disk/by-id path that ravnix-disk-guard printed",
  ...
}:
let
  prefix = "/dev/disk/by-id/";
  link = builtins.substring (builtins.stringLength prefix) (builtins.stringLength device) device;
  isById =
    builtins.substring 0 (builtins.stringLength prefix) device == prefix
    && builtins.match "[0-9A-Za-z#+.:=@_-]+" link != null
    && link != "."
    && link != "..";
  disk =
    if isById then
      device
    else
      throw "hosts/laptop/second-disk.nix takes the disk as a /dev/disk/by-id path, the one ravnix-disk-guard printed, not ${builtins.toJSON device}";
in
{
  disko.devices.disk.second = {
    type = "disk";
    device = disk;
    content = {
      type = "gpt";
      # priority is the place on the disk and so the partition's number, which
      # ./second-disk-command.nix reads.
      partitions = {
        ESP = {
          priority = 1;
          size = "1G";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
        };
        rescue = {
          priority = 2;
          size = "40G";
          content = {
            type = "luks";
            name = "rescue";
            extraFormatArgs = [
              "--type"
              "luks2"
            ];
            # TRIM through to the SSD, as on huginn's own disk.
            settings.allowDiscards = true;
            content = {
              type = "btrfs";
              extraArgs = [ "-f" ];
              mountpoint = "/";
              mountOptions = [ "compress=zstd" ];
            };
          };
        };
        backup = {
          priority = 3;
          size = "300G";
          content = {
            type = "btrfs";
            extraArgs = [
              "-f"
              "--label"
              "ravnix-backup"
            ];
          };
        };
      };
    };
  };
}
