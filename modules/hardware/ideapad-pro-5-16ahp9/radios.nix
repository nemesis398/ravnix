# Bluetooth on after every boot: the ideapad-laptop driver registers no
# Bluetooth rfkill switch of its own.
#
# The driver has one beside the adapter's (hci0), and the two race at boot:
#
#   1. The driver sets its switch to what the EC reports. It is a persistent
#      switch to the kernel, so rfkill_register (net/rfkill/core.c, with
#      RFKILL_INPUT=y) applies its state to every Bluetooth switch that is
#      already registered.
#   2. systemd-rfkill then restores each switch as it is added. It sets the
#      driver's back to unblocked, and takes hci0's change for one to save.
#
# When hci0 is registered first and the EC reports the radio off, hci0 stays
# blocked: bluetoothd logs "Failed to set mode: Blocked through rfkill
# (0x12)" and nothing connects until `rfkill unblock bluetooth`. Seen on two
# boots out of two with kernel 7.3.8. That the EC reports it off is inferred:
# systemd-rfkill saved the driver's switches anew during such a boot, which it
# does only after a change.
#
# no_bt_rfkill=1 makes the driver switch the radio on in the EC and register
# nothing, so hci0's switch is the only one, and its saved state counts.
# Airplane mode still works: rfkill blocks hci0 itself. An unblock at boot was
# the alternative, but it would also undo an airplane mode that was left on.
#
# The kernel only logs an option it does not know, so tests/hardware/radios.nix
# asks the kernel's module for it.
{
  boot.extraModprobeConfig = ''
    options ideapad_laptop no_bt_rfkill=1
  '';
}
