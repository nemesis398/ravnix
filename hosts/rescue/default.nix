# The rescue system: a small NixOS on the laptop's second disk
# (../laptop/second-disk.nix) that boots without anything of the first one,
# with a text console, the programs to repair a system with, and
# ravnix-rescue, which opens huginn's disk, restores from the backups and
# reinstalls huginn (tools/ravnix-rescue/README.md, which also says how a
# private flake builds it and how it gets onto the disk).
#
# It is a host of its own and takes nothing from the two shapes: no
# home-manager, no desktop, no SSH server and no secret. From the private
# configuration it reads the laptop's two disks, the user's name and the
# rest-server's address.
#
# The sources of the private flake and of every input are in its store, so
# that `nixos-install` there needs the network for packages alone, and neither
# a Git host nor a login to one.
{ self, inputs }:
{
  config,
  lib,
  pkgs,
  options,
  ...
}:
let
  cfg = config.ravnix.rescue;
  inherit (config.ravnix.laptop) diskModel diskSerial secondDisk;
  inherit (lib) mkOption types;

  byId = import ../../lib/nvme-by-id.nix { inherit lib; };
  second = byId { inherit (secondDisk) model serial; };

  mountPoint = "/mnt/huginn";
  huginn = import ../../lib/write-disk.nix { inherit inputs pkgs lib; } {
    layout = import ../laptop/disko.nix;
    model = diskModel;
    serial = diskSerial;
    # ravnix-second-disk refuses the disk with this serial, the one that the
    # rescue system itself is on.
    systemSerial = secondDisk.serial;
    inherit mountPoint;
  };
  # What ravnix-rescue open mounts, out of the same layout: each subvolume of
  # the LUKS volume's btrfs and each file system beside it, the root first.
  mountsOf =
    p:
    if p.content.content.type == "luks" then
      lib.mapAttrsToList (subvolume: s: {
        source = "/dev/mapper/${huginn.mapping}";
        target = lib.removeSuffix "/" s.mountpoint;
        type = p.content.content.content.type;
        options = lib.concatStringsSep "," (s.mountOptions ++ [ "subvol=${subvolume}" ]);
      }) p.content.content.content.subvolumes
    else
      [
        {
          source = p.device;
          target = p.content.content.mountpoint;
          type = p.content.content.format;
          options = lib.concatStringsSep "," p.content.content.mountOptions;
        }
      ];
  luks = lib.findFirst (p: p.content.content.type == "luks") null huginn.partitions;

  settings = pkgs.writers.writeJSON "ravnix-rescue.json" {
    model = diskModel;
    serial = diskSerial;
    inherit (huginn) device mapping;
    partition = luks.device;
    inherit mountPoint;
    mounts = lib.sortOn (m: m.target) (lib.concatMap mountsOf huginn.partitions);
    # disk-second-backup, by the disk and not by its label, which a clone of
    # the disk has too.
    backup = "${second}-part3";
    repository = if cfg.repository == null then "" else cfg.repository;
    login = cfg.host;
    flake = cfg.flake.outPath;
    # YYYYMMDDhhmmss in UTC; a flake given as a plain attribute set has none.
    flakeDate =
      let
        date = cfg.flake.lastModifiedDate or "";
        part = from: length: builtins.substring from length date;
      in
      lib.optionalString (date != "") "${part 0 4}-${part 4 2}-${part 6 2}";
    inherit (cfg) host home;
    erase = [ (lib.getExe pkgs.ravnix.ravnix-second-disk) ] ++ huginn.arguments ++ [ "format" ];
    guard = lib.getExe pkgs.ravnix.ravnix-disk-guard;
    cryptsetup = lib.getExe pkgs.cryptsetup;
    mount = lib.getExe' pkgs.util-linux "mount";
    umount = lib.getExe' pkgs.util-linux "umount";
    restic = lib.getExe pkgs.restic;
    nixosInstall = lib.getExe pkgs.nixos-install;
  };

  restServer = config.ravnix.services.restic-server or null;

  # The flake and its inputs, and theirs, each once.
  sources = map (f: f.value.outPath) (
    lib.genericClosure {
      startSet = [
        {
          key = "${cfg.flake.outPath}";
          value = cfg.flake;
        }
      ];
      operator =
        f:
        lib.mapAttrsToList (_: input: {
          key = "${input.outPath}";
          value = input;
        }) (f.value.inputs or { });
    }
  );
in
{
  _file = ./default.nix;

  imports = [
    inputs.disko.nixosModules.disko
    self.nixosModules.options
  ];

  options.ravnix.rescue = {
    flake = mkOption {
      type = types.addCheck types.raw (f: f ? outPath) // {
        description = "flake";
      };
      example = lib.literalExpression "self";
      description = ''
        The flake that `ravnix-rescue reinstall` installs the laptop from:
        `self` of the private flake. Its source and that of all its inputs
        lie in the rescue system's store.
      '';
    };
    host = mkOption {
      type = types.strMatching "[A-Za-z0-9][A-Za-z0-9_-]{0,55}";
      default = "huginn";
      description = ''
        The laptop's name among that flake's nixosConfigurations, which is
        also its repository and its login at the NAS.
      '';
    };
    home = mkOption {
      type = types.strMatching "(/[^/]+)+";
      default = "/home/${config.ravnix.user.username}";
      defaultText = lib.literalExpression ''"/home/''${ravnix.user.username}"'';
      description = "The directory that `ravnix-rescue reinstall` restores from the backup.";
    };
    repository = mkOption {
      type = types.nullOr (types.strMatching "rest:https?://[^/@]+(/.*)?");
      default =
        if restServer != null && restServer.enable then "rest:${restServer.url}/${cfg.host}/" else null;
      defaultText = lib.literalExpression ''"rest:''${ravnix.services.restic-server.url}/''${ravnix.rescue.host}/"'';
      description = ''
        The laptop's repository on the NAS's rest-server, without a login;
        null makes `ravnix-rescue restore --from nas` ask for the address.
      '';
    };
  };

  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = secondDisk != null;
          message = "nixosModules.rescue lives on the laptop's second disk: set ravnix.laptop.secondDisk = { model; serial; }.";
        }
      ];

      networking.hostName = lib.mkDefault "${cfg.host}-rescue";

      # The disk's own ESP, with the fallback path EFI/BOOT/BOOTX64.EFI beside
      # systemd-boot's. No program writes a boot entry of the firmware: the
      # one for this system is made by hand (tools/ravnix-rescue/README.md).
      boot = {
        loader = {
          systemd-boot = {
            enable = true;
            configurationLimit = 2;
          };
          efi.canTouchEfiVariables = false;
        };
        supportedFilesystems = {
          btrfs = true;
          vfat = true;
        };
      };
      # Any machine that the disk is put into.
      hardware = {
        enableAllHardware = true;
        enableRedistributableFirmware = true;
      };

      # In the initrd too, where the disk's passphrase is typed.
      console.keyMap = lib.mkDefault "de";
      networking.networkmanager.enable = true;

      # Whoever has typed the disk's passphrase is root, also where a unit
      # that the boot needs has failed.
      services.getty = {
        autologinUser = "root";
        helpLine = ''

          ravnix-rescue open         opens huginn's disk, read-only
          ravnix-rescue snapshots    lists the backups
          ravnix-rescue restore      brings files back from a backup
          ravnix-rescue reinstall    erases huginn's disk and installs huginn
          nmtui                      connects a Wi-Fi
        '';
      };
      systemd.services.emergency.environment.SYSTEMD_SULOGIN_FORCE = "1";
      systemd.services.rescue.environment.SYSTEMD_SULOGIN_FORCE = "1";

      nix.settings.experimental-features = [
        "nix-command"
        "flakes"
      ];

      # As modules/common/nixos.nix does it, and for its reason.
      nixpkgs.overlays = lib.mkIf (
        !lib.any (lib.hasSuffix "/misc/nixpkgs/read-only.nix") (
          map toString options.nixpkgs.overlays.declarations
        )
      ) [ self.overlays.default ];

      # nixos-install and nixos-enter come with every NixOS, and nmtui with
      # NetworkManager.
      environment.systemPackages = [
        pkgs.btrfs-progs
        pkgs.cryptsetup
        pkgs.dosfstools
        pkgs.efibootmgr
        pkgs.git
        pkgs.restic
        pkgs.smartmontools
        pkgs.ravnix.ravnix-disk-guard
        inputs.disko.packages.${pkgs.stdenv.hostPlatform.system}.disko
      ];

      system.extraDependencies = sources;
      environment.etc."ravnix/flake".source = cfg.flake.outPath;
    }

    (lib.mkIf (secondDisk != null) {
      inherit (import ../laptop/second-disk.nix { device = second; }) disko;

      # ravnix-second-disk install-rescue reads here which disk the system is
      # for, and installs it on no other.
      environment.etc."ravnix/rescue-disk".text = "${second}\n";

      environment.systemPackages = [
        (pkgs.writeShellScriptBin "ravnix-rescue" ''
          exec ${lib.getExe pkgs.ravnix.ravnix-rescue} --config ${settings} "$@"
        '')
      ];
    })
  ];
}
