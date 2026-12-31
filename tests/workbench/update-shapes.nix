# ravnix.update as a host makes it: off writes no file and installs no
# package; on, with example values, writes /etc/ravnix/update.json, which the
# tool's own --check-config accepts, and installs ravnix-update and the
# notify-send it calls; without a
# private checkout or hosts it is refused by name. The checkout of ravnix
# follows ravnix.dev.checkout. Evaluated, and the tool run on the file.
{
  self,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  base = {
    boot.loader.grub.enable = false;
    fileSystems."/" = {
      device = "none";
      fsType = "tmpfs";
    };
    system.stateVersion = "26.05";
    warnings = lib.mkForce [ ];
    ravnix.editor.languages = lib.mkForce [ "nix" ];
    ravnix.shape = "laptop";
  };
  host =
    modules:
    inputs.nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        self.nixosModules.common
        ../../modules/workbench/update.nix
        ../../templates/default/me.nix
        base
      ]
      ++ modules;
    };
  failed = h: map (a: a.message) (lib.filter (a: !a.assertion) h.config.assertions);
  etc = h: h.config.environment.etc;
  packages = h: map (p: p.name or "") h.config.environment.systemPackages;

  full = {
    ravnix.update = {
      enable = true;
      ravnixCheckout = "/home/alice/src/ravnix";
      privateCheckout = "/home/alice/src/private";
      hosts = [ "laptop" ];
    };
  };
  # The server reads the same me.nix.
  second.ravnix.laptop.secondDisk = lib.mkForce {
    model = "Example SSD 2TB";
    serial = "EXAMPLE1SERIAL";
  };
  off = host [ ];
  on = host [ full ];
  fromDev = host [
    {
      ravnix.dev.checkout = lib.mkForce "/home/alice/src/ravnix";
      ravnix.update = {
        enable = true;
        privateCheckout = "/home/alice/src/private";
        hosts = [ "laptop" ];
      };
    }
  ];
  noUnlock = host [
    full
    { ravnix.update.unlockCommand = [ ]; }
  ];
  noPrivate = host [
    {
      ravnix.update = {
        enable = true;
        ravnixCheckout = "/home/alice/src/ravnix";
        hosts = [ "laptop" ];
      };
    }
  ];
  noHosts = host [
    {
      ravnix.update = {
        enable = true;
        ravnixCheckout = "/home/alice/src/ravnix";
        privateCheckout = "/home/alice/src/private";
      };
    }
  ];
  noRavnix = host [
    {
      ravnix.update = {
        enable = true;
        privateCheckout = "/home/alice/src/private";
        hosts = [ "laptop" ];
      };
    }
  ];

  json = h: builtins.fromJSON h.config.environment.etc."ravnix/update.json".text;
  has = h: lib.any (n: lib.hasPrefix "ravnix-update" n) (packages h);
  notifies = h: lib.any (n: lib.hasPrefix "libnotify" n) (packages h);
  checks = [
    [
      (!(etc off ? "ravnix/update.json") && !(has off) && failed off == [ ])
      "ravnix.update off writes a file or installs the tool: ${toString (failed off)}"
    ]
    [
      (failed on == [ ] && has on)
      "ravnix.update on does not install the tool or fails: ${toString (failed on)}"
    ]
    [
      (notifies on && !(notifies off))
      "ravnix.update on does not install libnotify, or off does"
    ]
    [
      (
        let
          j = json on;
        in
        j.ravnixCheckout == "/home/alice/src/ravnix"
        && j.privateCheckout == "/home/alice/src/private"
        && j.hosts == [ "laptop" ]
        &&
          j.inputs == [
            "nixpkgs"
            "home-manager"
            "disko"
            "catppuccin"
          ]
        && j.applyCommands == [ ]
        && j.gateTimeoutMinutes == 90
      )
      "the config file does not carry the options and their defaults: ${builtins.toJSON (json on)}"
    ]
    [
      (
        (json on).unlockCommand == [
          "rbw"
          "unlock"
        ]
        && (json noUnlock).unlockCommand == [ ]
      )
      "unlockCommand is not rbw unlock by default, or cannot be emptied"
    ]
    [
      (
        !(json on).secondDisk
        && (json (host [
          full
          second
        ])).secondDisk
        && !(json (host [
          full
          second
          { ravnix.shape = lib.mkForce "server"; }
        ])).secondDisk
      )
      "secondDisk is not true on the laptop that has one, and only there"
    ]
    [
      (failed fromDev == [ ] && (json fromDev).ravnixCheckout == "/home/alice/src/ravnix")
      "ravnixCheckout does not follow ravnix.dev.checkout: ${toString (failed fromDev)}"
    ]
    [
      (lib.any (lib.hasInfix "privateCheckout") (failed noPrivate))
      "a missing privateCheckout is taken: ${toString (failed noPrivate)}"
    ]
    [
      (lib.any (lib.hasInfix "ravnixCheckout") (failed noRavnix))
      "a missing ravnixCheckout is taken: ${toString (failed noRavnix)}"
    ]
    [
      (lib.any (lib.hasInfix "hosts") (failed noHosts))
      "an empty hosts is taken: ${toString (failed noHosts)}"
    ]
  ];
  failures = map (c: lib.elemAt c 1) (lib.filter (c: !(lib.elemAt c 0)) checks);
  tool = on.pkgs.ravnix.ravnix-update;
in
pkgs.runCommand "workbench-update-shapes" { } ''
  ${lib.optionalString (failures != [ ]) ''
    printf '%s\n' ${lib.escapeShellArgs failures} >&2
    exit 1
  ''}
  ${tool}/bin/ravnix-update --check-config ${on.config.environment.etc."ravnix/update.json".source}
  touch $out
''
