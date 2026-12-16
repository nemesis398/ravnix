# The Antigravity update's units as a host makes them, evaluated and never
# built: ravnix.antigravity.pins must be set and lie inside
# ravnix.claudeUpdate.flake, the pin file is passed relative to the flake
# root (nested paths included), and the timer defaults to 06:30 and 18:30,
# half an hour after Claude Code's.
{
  self,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  me = import ../../templates/default/me.nix;
  user = me.ravnix.user.username;
  remote = "https://git.example.org/${user}/private.git";
  flake = "/nix/store/00000000000000000000000000000000-source";
  pins = "${flake}/antigravity-pins.json";
  nestedPins = "${flake}/pins/antigravity.json";
  outsidePins = "/nix/store/00000000000000000000000000000001-other/antigravity-pins.json";

  base = {
    boot.loader.grub.enable = false;
    fileSystems."/" = {
      device = "none";
      fsType = "tmpfs";
    };
    system.stateVersion = "26.05";
    warnings = lib.mkForce [ ];
    ravnix.editor.languages = lib.mkForce [ "nix" ];
  };
  token = {
    ravnix.secrets.gitTokens = lib.mkForce [
      {
        url = remote;
        username = user;
        item = "Forge - API token (private)";
      }
    ];
  };
  update = {
    ravnix.antigravity.enable = true;
    ravnix.claudeUpdate = {
      inherit flake remote;
      runningVersion = "2.1.0";
    };
    ravnix.antigravityUpdate.enable = true;
  };
  updateWithoutAntigravity = {
    ravnix.claudeUpdate = update.ravnix.claudeUpdate;
    ravnix.antigravityUpdate.enable = true;
  };

  server =
    modules:
    inputs.nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        self.nixosModules.server
        ../../templates/default/me.nix
        base
      ]
      ++ modules;
    };

  failed = h: map (a: a.message) (lib.filter (a: !a.assertion) h.config.assertions);
  exec = h: h.config.systemd.services.ravnix-antigravity-update.serviceConfig.ExecStart;
  prepareExec =
    h:
    lib.concatStringsSep "\n" (
      lib.toList h.config.home-manager.users.${user}.systemd.user.services.ravnix-antigravity-update-prepare.Service.ExecStart
    );
  has =
    s: word:
    lib.hasInfix (builtins.unsafeDiscardStringContext word) (builtins.unsafeDiscardStringContext s);

  ok = server [
    token
    update
    { ravnix.antigravity.pins = pins; }
  ];
  nested = server [
    token
    update
    { ravnix.antigravity.pins = nestedPins; }
  ];
  missing = server [
    token
    update
  ];
  outside = server [
    token
    update
    { ravnix.antigravity.pins = outsidePins; }
  ];
  disabled = server [
    token
    updateWithoutAntigravity
    { ravnix.antigravity.pins = pins; }
  ];

  checks = [
    [
      (failed ok == [ ])
      "the update with its pins inside the flake fails: ${toString (failed ok)}"
    ]
    [
      (has (exec ok) "--pins antigravity-pins.json")
      "root does not get the pin file relative to the flake root: ${exec ok}"
    ]
    [
      (has (prepareExec ok) "--pins antigravity-pins.json")
      "prepare does not get the pin file relative to the flake root: ${prepareExec ok}"
    ]
    [
      (
        ok.config.systemd.timers.ravnix-antigravity-update.timerConfig == {
          OnCalendar = [
            "06:30"
            "18:30"
          ];
          Persistent = true;
        }
      )
      "the timer is not 06:30 and 18:30, Persistent"
    ]
    [
      (failed nested == [ ])
      "a nested pin path inside the flake fails: ${toString (failed nested)}"
    ]
    [
      (has (exec nested) "--pins pins/antigravity.json")
      "root does not get the nested pin path relative to the flake root: ${exec nested}"
    ]
    [
      (lib.any (lib.hasInfix "ravnix.antigravity.pins") (failed missing))
      "an update without ravnix.antigravity.pins is taken: ${toString (failed missing)}"
    ]
    [
      (lib.any (lib.hasInfix "must lie inside") (failed outside))
      "a pin file outside the private flake is taken: ${toString (failed outside)}"
    ]
    [
      (lib.any (lib.hasInfix "ravnix.antigravity.enable") (failed disabled))
      "an update with ravnix.antigravity.enable off is taken: ${toString (failed disabled)}"
    ]
  ];
  failures = map (c: lib.elemAt c 1) (lib.filter (c: !(lib.elemAt c 0)) checks);
in
pkgs.runCommand "workbench-antigravity-update-shapes" { } ''
  ${lib.optionalString (failures != [ ]) ''
    printf '%s\n' ${lib.escapeShellArgs failures} >&2
    exit 1
  ''}
  touch $out
''
