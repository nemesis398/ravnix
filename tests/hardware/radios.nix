# The IdeaPad Pro 5 16AHP9's Bluetooth after a boot. The ideapad-laptop driver
# must not register its own Bluetooth rfkill switch: it can start blocked and
# then takes the adapter (hci0) with it when hci0 was registered first
# (modules/hardware/ideapad-pro-5-16ahp9/radios.nix has the race).
#
# The check reads huginn's generated modprobe configuration the way modprobe
# does, and asks the kernel's own module whether it still knows the option: the
# kernel only logs an unknown one, so a renamed option would bring the race
# back without an error.
{
  self,
  inputs,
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
  modprobed = huginn.config.environment.etc."modprobe.d/nixos.conf".source;
  inherit (huginn.config.boot.kernelPackages) kernel;
  modules = kernel.modules or kernel;
in
pkgs.runCommand "hardware-radios" { nativeBuildInputs = [ pkgs.kmod ]; } ''
  set -u
  fail=0
  mkdir conf
  cp ${modprobed} conf/nixos.conf
  options=$(modprobe -C conf -c | grep '^options ideapad[_-]laptop ' || true)
  echo "options: $options"
  grep -qE ' no_bt_rfkill=(1|y|Y)( |$)' <<<"$options" || { echo "FAIL: ideapad_laptop registers its Bluetooth rfkill switch" >&2; fail=1; }

  ko=$(find ${modules}/lib/modules/ -name 'ideapad-laptop.ko*')
  [ -n "$ko" ] || { echo "FAIL: the kernel has no ideapad-laptop module" >&2; exit 1; }
  params=$(modinfo -p $ko)
  grep -q '^no_bt_rfkill:' <<<"$params" || { echo "FAIL: ideapad-laptop has no option no_bt_rfkill any more: $params" >&2; fail=1; }
  [ $fail = 0 ]
  echo "ideapad-laptop leaves Bluetooth to hci0's own switch" > $out
''
