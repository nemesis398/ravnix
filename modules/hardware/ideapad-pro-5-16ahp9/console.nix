# The firmware's errors off the login screen.
#
# The kernel logs some ACPI errors at every boot: names that the firmware's
# tables define twice, and `EC.GPUP`, which they use and never define. They
# come from the firmware, appear with BIOS NQCN32WW and NQCN33WW alike, and
# harm nothing: the GPU still sleeps. At NixOS's level 4 the console prints
# errors, on top of the greeter; at 3 it prints only what is critical or
# worse. The journal keeps all of them: `journalctl -k -b -p err`.
# A default, because NixOS's VM tests set their own level.
# tests/hardware/console-log-level.nix checks the level.
{ lib, ... }:
{
  boot.consoleLogLevel = lib.mkDefault 3;
}
