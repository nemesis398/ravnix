# The colemak-dh layout on a running machine (modules/hardware/
# ideapad-pro-5-16ahp9/layout.nix), under the unit huginn gets, hardening and
# all, beside keys.nix as on huginn. QEMU's PS/2 keyboard is an "AT Translated
# Set 2 keyboard", as the laptop's is, and sendkey's names
# are the US ones of the places: `bracket_left` is the printed Ü, `less` the
# printed <, `backslash` the printed #. evtest watches kanata's output.
#
# helpers/laptop-layout.py holds the tests, each under a subtest of its own:
# the unit, the login screen, every key of the base layer, other keyboards left
# alone, the Copilot key at its measured timing (the 30 symbols, several in one
# hold, rolls, keys held across it, the keys it leaves alone), with no key left
# down after each and no line in the journal, F7 and F10 at their measured
# timing and the same keys by hand, EurKEY and the umlauts in a real Sway with
# the input blocks of our config, F7 and F10 there with its bindings and a lock
# screen, a keyboard that is unreadable or
# missing at the start, one that goes away and comes back, a killed kanata, the
# quit chord, and a kanata that keeps dying.
#
# What only the laptop can show: whether its keyboard reports the quit chord's
# three keys together, and how the Super and Shift that the Copilot key sends
# for a moment feel on the desktop.
{
  pkgs,
  lib,
  self,
  ...
}:
let
  ravnixPkgs = pkgs.extend self.overlays.default;
  # The Input section of Sway's config, up to the pointers.
  config = builtins.readFile ../../modules/desktop/sway/config;
  inputs = "input type:keyboard {" + lib.head (
    lib.splitString "\n# Pointer" (lib.elemAt (lib.splitString "\ninput type:keyboard {" config) 1)
  );
  # The bindings of F7 and F10, outside of the game mode.
  hotkeys = lib.filter (
    line: lib.hasPrefix "bindsym --no-repeat $mod+l " line || lib.hasPrefix "bindsym --no-repeat $mod+p " line
  ) (lib.splitString "\n" (builtins.readFile ../../modules/desktop/sway/50-laptop.conf));
  # What they run only says so in /tmp/fired, and the lock is a bare swaylock.
  fire = name: pkgs.writeShellScriptBin name "echo \${1:-mirror} >> /tmp/fired";
  testLock = pkgs.writeShellScriptBin "test-lock" ''
    echo lock >> /tmp/fired
    swaylock --daemonize --color 000000 && echo locked >> /tmp/fired
  '';
  # udev takes 3 s for the keyboard at boot, once. Until it is done, only root
  # can read the node, and a kanata that starts then finds no keyboard. A busy
  # machine does the same now and then.
  slowOnce = pkgs.writeShellScript "slow-once" ''
    [ -e /run/slow-keyboard ] || { : > /run/slow-keyboard; ${pkgs.coreutils}/bin/sleep 3; }
  '';
in
assert lib.length hotkeys == 2;
pkgs.testers.runNixOSTest {
  name = "hardware-laptop-layout-vm";
  node.pkgs = lib.mkForce ravnixPkgs;

  nodes.machine = {
    imports = [
      ../../modules/options/laptop.nix
      ../../modules/hardware/ideapad-pro-5-16ahp9/keys.nix
      ../../modules/hardware/ideapad-pro-5-16ahp9/layout.nix
    ];
    ravnix.laptop.keyboardLayout = "colemak-dh";
    virtualisation.qemu.virtioKeyboard = false;
    services.greetd = {
      enable = true;
      useTextGreeter = true;
      settings.default_session.command = "${pkgs.tuigreet}/bin/tuigreet --cmd false";
    };
    services.udev.extraRules = ''
      SUBSYSTEM=="input", KERNEL=="event*", ATTRS{name}=="AT Translated Set 2 keyboard", PROGRAM="${slowOnce}"
    '';
    environment.systemPackages = [
      pkgs.evtest
      pkgs.foot
      pkgs.libinput
      pkgs.sway
      pkgs.swaylock
      (fire "sway-mirror")
      testLock
      (pkgs.python3.withPackages (p: [ p.evdev ]))
    ];
    security.pam.services.swaylock = { };
    fonts.packages = [ pkgs.dejavu_fonts ];
    environment.etc = {
      "second-keyboard.py".source = ./helpers/second-keyboard.py;
      "sway-test".text = ''
        ${inputs}
        set $mod Mod4
        set $lock test-lock
        ${lib.concatStringsSep "\n" hotkeys}
        bindsym $mod+equal exec sway-mirror wider
        exec foot sh -c 'cat > /tmp/typed'
      '';
    };
  };

  testScript = builtins.readFile ./helpers/laptop-layout.py;
}
