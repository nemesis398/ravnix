# The laptop's second internal disk, for the rescue system and the local
# backup. Setting it gives the laptop the command ravnix-second-disk
# (hosts/laptop/second-disk-command.nix) and mounts, opens or waits for
# nothing: the layout, hosts/laptop/second-disk.nix, is no part of the
# laptop's own disko.devices.
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  inherit (config.ravnix.laptop) secondDisk diskSerial;
in
{
  options.ravnix.laptop.secondDisk = mkOption {
    type = types.nullOr (
      types.submodule {
        options = {
          model = mkOption {
            type = types.nonEmptyStr;
            example = "Example SSD 2TB";
            description = "The model of the second disk, as `lsblk -o MODEL` prints it.";
          };

          serial = mkOption {
            # As ravnix.laptop.diskSerial, and at least the four characters
            # that ravnix-second-disk asks for.
            type = types.strMatching "[0-9A-Za-z#+.:=@_-]{4,}";
            example = "EXAMPLE1SERIAL";
            description = ''
              The serial of the second disk, as `lsblk -o SERIAL` prints it:
              at least four letters, digits and `#+-.:=@_`. Never the serial
              of ravnix.laptop.diskSerial.
            '';
          };
        };
      }
    );
    default = null;
    example = {
      model = "Example SSD 2TB";
      serial = "EXAMPLE1SERIAL";
    };
    description = ''
      A second internal NVMe disk that `ravnix-second-disk format` may erase
      and partition for the rescue system and the local backup; null on a
      laptop without one. Like the install target it is named by model and
      serial, never by a device name such as nvme1n1. The laptop does not
      mount it.
    '';
  };

  config.assertions = lib.optional (secondDisk != null) {
    # Serials are compared without their case, the safe side.
    assertion = lib.toLower secondDisk.serial != lib.toLower diskSerial;
    message = "ravnix.laptop.secondDisk.serial is the serial of ravnix.laptop.diskSerial, the disk the laptop runs from. The second disk gets erased: give the serial of the other one.";
  };
}
