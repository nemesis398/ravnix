# ravnix-update on this host: the one command that brings the flake inputs of
# your hosts up to date through a bump branch, the gate and the private flake
# (tools/ravnix-update/README.md). The module writes its config,
# /etc/ravnix/update.json, and installs the tool; it starts nothing, because
# the tool asks questions and waits for a key.
#
#   { ravnix.update = {
#       enable = true;
#       privateCheckout = "/home/alice/src/private";
#       hosts = [ "laptop" "server" ];
#       applyCommands = [ "update-laptop" "update-server" ];
#     }; }
#
# ravnixCheckout follows ravnix.dev.checkout.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib) mkOption types;
  cfg = config.ravnix.update;
  absolutePath = (import ../options/types.nix { inherit lib; }).absolutePath;
in
{
  _file = ./update.nix;
  key = "ravnix/modules/workbench/update.nix";

  options.ravnix.update = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Install ravnix-update and write its config.";
    };

    ravnixCheckout = mkOption {
      type = types.nullOr absolutePath;
      default = config.ravnix.dev.checkout;
      defaultText = lib.literalExpression "config.ravnix.dev.checkout";
      example = "/home/alice/src/ravnix";
      description = "Your checkout of ravnix, where the bump branch is made, as an absolute path in a string.";
    };

    privateCheckout = mkOption {
      type = types.nullOr absolutePath;
      default = null;
      example = "/home/alice/src/private";
      description = "Your checkout of the private flake, where the new ravnix is pinned, as an absolute path in a string.";
    };

    hosts = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "laptop" ];
      description = "The hosts of the private flake the update builds, by their names under nixosConfigurations.";
    };

    inputs = mkOption {
      type = types.listOf types.str;
      default = [
        "nixpkgs"
        "home-manager"
        "disko"
        "catppuccin"
      ];
      description = "The flake inputs the bump moves.";
    };

    applyCommands = mkOption {
      type = types.listOf types.str;
      default = [ ];
      example = [ "update-laptop" ];
      description = ''
        What the tool runs, in order, when you answer yes to switching: one
        command each, split at spaces (no shell). Each may ask for a
        password or a key first. Empty: it only reports.
      '';
    };

    unlockCommand = mkOption {
      type = types.listOf types.str;
      default = [
        "rbw"
        "unlock"
      ];
      description = ''
        The command that unlocks the vault whose SSH agent signs your
        commits, one word each (no shell). The tool runs it on the terminal
        before a signed commit when the agent does not hold the signing key.
        Empty: it only checks, and stops when the key is missing.
      '';
    };

    gateTimeoutMinutes = mkOption {
      type = types.ints.positive;
      default = 90;
      description = "How long the tool waits for the gate of the bump's pull request.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.ravnixCheckout != null;
        message = "ravnix.update needs ravnix.update.ravnixCheckout (it follows ravnix.dev.checkout, which is not set).";
      }
      {
        assertion = cfg.privateCheckout != null;
        message = "ravnix.update needs ravnix.update.privateCheckout, your checkout of the private flake.";
      }
      {
        assertion = cfg.hosts != [ ];
        message = "ravnix.update.hosts is empty; name the hosts of the private flake to build.";
      }
    ];

    environment.etc."ravnix/update.json".text = builtins.toJSON {
      inherit (cfg)
        ravnixCheckout
        privateCheckout
        hosts
        inputs
        applyCommands
        gateTimeoutMinutes
        unlockCommand
        ;
      # The disk that has a rescue system. A server may read the same me.nix.
      secondDisk = config.ravnix.shape == "laptop" && config.ravnix.laptop.secondDisk != null;
    };
    environment.systemPackages = [
      pkgs.ravnix.ravnix-update
      # notify-send, which calls you when a run waits for an answer.
      pkgs.libnotify
    ];
  };
}
