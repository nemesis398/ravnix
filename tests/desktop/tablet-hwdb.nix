# The buttons of the XP-Pen Deco 01 V2, from the kernel's scancode to the
# helper: the hwdb of huginn's configuration turns the pad's eight scancodes
# into keys and marks the pad as a keyboard, and the Sway config binds the
# keycode of each key once, to `sway-tablet button 1` to 8. That one press runs
# nothing else, whatever binds the key's keysym, is the VM test of desktop-sway.
#
# The tablet's pen and mouse nodes share its USB id, and the mouse node its
# scancodes too, so both are asked as well and must get nothing.
{
  self,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  huginn = inputs.nixpkgs.lib.nixosSystem {
    modules = [
      ../../templates/default/me.nix
      { system.stateVersion = "26.05"; }
      self.nixosModules.laptop
      self.nixosModules.hardware-ideapad-pro-5-16ahp9
    ];
  };
  hwdb = huginn.config.environment.etc."udev/hwdb.bin".source;
  home = lib.head (lib.attrValues huginn.config.home-manager.users);
  swayConfig = home.xdg.configFile."sway/config".source;
  device =
    node:
    "evdev:name:UGTABLET 10 inch PenTablet ${node}:dmi:bvnLENOVO:bvrX:bd01/01/2025:br1.0:svnLENOVO:pnX:pvrX:rvnLENOVO:rnX:";
in
pkgs.runCommand "desktop-tablet-hwdb" { nativeBuildInputs = [ pkgs.systemd ]; } ''
  set -u
  mkdir -p root/etc/udev
  ln -s ${hwdb} root/etc/udev/hwdb.bin
  fail=0
  bad() { echo "FAIL: $*" >&2; fail=1; }
  query() { systemd-hwdb --root=$PWD/root query "$1"; }

  pad=$(query '${device "Pad"}')
  echo "Pad: $pad"
  grep -qxF ID_INPUT_KEY=1 <<<"$pad" || bad "libinput does not take the pad for a keyboard (ID_INPUT_KEY)"
  n=0
  # The key's name and its evdev code (input-event-codes.h); XKB's is 8 more.
  for key in msdos:151 hp:211 sound:213 question:214 chat:216 connect:218 sport:220 shop:221; do
    n=$((n + 1))
    code=$((''${key#*:} + 8))
    grep -qxF "KEYBOARD_KEY_9000$n=''${key%:*}" <<<"$pad" || bad "button $n is not the key ''${key%:*}"
    bound=$(grep -E "^ *bindcode (.* )?([^ ]*[+])?$code " ${swayConfig})
    [ "$bound" = "bindcode --no-repeat $code exec sway-tablet button $n" ] || bad "keycode $code of button $n is bound to: $bound"
  done
  for node in '${device "Pen"}' '${device "Mouse"}'; do
    got=$(query "$node")
    ! grep -qE '^(ID_INPUT_KEY|KEYBOARD_KEY_9)' <<<"$got" || bad "$node gets the pad's keys: $got"
  done
  [ $fail = 0 ]
  echo "the eight buttons reach sway-tablet" > $out
''
