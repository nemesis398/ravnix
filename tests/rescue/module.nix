# What nixosModules.rescue makes of a host, read from its configuration as a
# private flake builds it: with firmware and all, which the VM test
# (./system.nix) leaves out. It builds nothing of the system itself.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  # Three flakes deep, with one input that two of them share.
  shared.outPath = "${pkgs.writeTextDir "shared" ""}";
  ravnix = {
    outPath = "${pkgs.writeTextDir "ravnix" ""}";
    inputs = {
      inherit shared;
      deep.outPath = "${pkgs.writeTextDir "deep" ""}";
    };
  };
  flake = {
    outPath = "${pkgs.writeTextDir "private" ""}";
    inputs = { inherit ravnix shared; };
  };

  build =
    extra:
    (inputs.nixpkgs.lib.nixosSystem {
      modules = [
        self.nixosModules.rescue
        ../../templates/default/me.nix
        {
          nixpkgs.hostPlatform = system;
          system.stateVersion = "26.05";
          ravnix.rescue = { inherit flake; };
        }
        extra
      ];
    }).config;
  withDisk = {
    ravnix.laptop.secondDisk = lib.mkForce {
      model = "Example SSD 2TB";
      serial = "EXAMPLE1SERIAL";
    };
  };
  config = build withDisk;
  without = build { };

  failed = c: map (a: a.message) (lib.filter (a: !a.assertion) c.assertions);
  names = map lib.getName config.environment.systemPackages;
  facts = {
    "it evaluates without a failed assertion" = failed config == [ ];
    "without a second disk it says which option is missing" = lib.any (lib.hasInfix "ravnix.laptop.secondDisk") (
      failed without
    );
    "no SSH server" = !config.services.openssh.enable;
    "no graphical target" =
      config.systemd.defaultUnit == "multi-user.target" && !config.services.xserver.enable;
    "no EFI variable is written" = !config.boot.loader.efi.canTouchEfiVariables;
    "systemd-boot" = config.boot.loader.systemd-boot.enable;
    "the German keymap, at the passphrase too" =
      config.console.keyMap == "de"
      && lib.hasInfix "KEYMAP=de" "${config.boot.initrd.systemd.contents."/etc/vconsole.conf".source.text or ""}";
    "root is logged in" = config.services.getty.autologinUser == "root";
    "NetworkManager" = config.networking.networkmanager.enable;
    "firmware for real hardware" =
      config.hardware.enableRedistributableFirmware && config.hardware.enableAllHardware;
    "Nix with flakes" =
      lib.all (f: lib.elem f config.nix.settings.experimental-features) [ "nix-command" "flakes" ];
    "the host name" = config.networking.hostName == "huginn-rescue";
    "its root is the rescue partition" =
      config.fileSystems."/".device == "/dev/mapper/rescue"
      && config.boot.initrd.luks.devices.rescue.device == "/dev/disk/by-partlabel/disk-second-rescue";
    "no file system of huginn's or the backup's" = lib.sort lib.lessThan (lib.attrNames config.fileSystems) == [
      "/"
      "/boot"
    ];
    "the sources of every flake, each once" =
      lib.sort lib.lessThan (map toString config.system.extraDependencies)
      == lib.sort lib.lessThan (map (f: f.outPath) [
        flake
        ravnix
        shared
        ravnix.inputs.deep
      ]);
  }
  // lib.genAttrs' [
    "cryptsetup"
    "btrfs-progs"
    "restic"
    "git"
    "disko"
    "ravnix-disk-guard"
    "ravnix-rescue"
    "nixos-install"
    "smartmontools"
    "efibootmgr"
    "networkmanager"
  ] (name: lib.nameValuePair "the program ${name}" (lib.elem name names));
  wrong = lib.attrNames (lib.filterAttrs (_: ok: !ok) facts);
in
pkgs.runCommand "rescue-module" { } (
  if wrong == [ ] then
    "touch $out"
  else
    ''
      echo ${lib.escapeShellArg "not so: ${lib.concatStringsSep "; " wrong}"} >&2
      exit 1
    ''
)
