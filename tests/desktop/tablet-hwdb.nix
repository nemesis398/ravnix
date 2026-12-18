# The buttons of the XP-Pen Deco 01 V2, from the kernel's scancode to the
# helper: the hwdb of huginn's configuration turns the pad's eight scancodes
# into F17 to F24 and marks the pad as a keyboard, and the Sway config binds
# the keycodes of those keys, for the pad only, to `sway-tablet button 1` to 8.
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
  for n in 1 2 3 4 5 6 7 8; do
    # KEY_F17 is evdev 187 and XKB's keycode is 8 more, so button 1 is 195.
    grep -qxF "KEYBOARD_KEY_9000$n=f$((16 + n))" <<<"$pad" || bad "button $n is not F$((16 + n))"
    line="bindcode --input-device=\"10429:2309:UGTABLET_10_inch_PenTablet_Pad\" $((194 + n)) exec sway-tablet button $n"
    grep -qxF -- "$line" ${swayConfig} || bad "the Sway config lacks: $line"
  done
  for node in '${device "Pen"}' '${device "Mouse"}'; do
    got=$(query "$node")
    ! grep -qE '^(ID_INPUT_KEY|KEYBOARD_KEY_9)' <<<"$got" || bad "$node gets the pad's keys: $got"
  done
  [ $fail = 0 ]
  echo "the eight buttons reach sway-tablet" > $out
''
