# ravnix.nextcloud.exclude on the server (R25): what the sync unit hands
# nextcloudcmd, and what the real client then does with it.
#
# The test evaluates the server shape with a list of patterns, takes the sync
# unit's script, and runs the real nextcloudcmd of nixpkgs (a Qt program,
# headless) once per folder with the exclude file that the script names, on a
# local copy of an account tree, against a Nextcloud that holds nothing
# (helpers/nextcloud-server.py). The server's log of uploads says which files
# the client left out. So the ruling in the module's header, how a path
# pattern is anchored for a --path run, is the client's own behavior, not a
# reading of its source.
{
  self,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  me = import ../../templates/default/me.nix;
  user = me.ravnix.user.username;

  host = inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    modules = [
      self.nixosModules.server
      ../../templates/default/me.nix
      {
        boot.loader.grub.enable = false;
        fileSystems."/" = {
          device = "none";
          fsType = "tmpfs";
        };
        system.stateVersion = "26.05";
        warnings = lib.mkForce [ ];
        ravnix.editor.languages = lib.mkForce [ "nix" ];
        ravnix.nextcloud.folders = lib.mkForce [
          "/Documents"
          "/Documents/Vault"
          "/"
        ];
        ravnix.nextcloud.exclude = lib.mkForce [
          ".git"
          "node_modules/"
          "*.tmp"
          "Documents/Vault/.obsidian/workspace.json"
          "Documents/Vault/.obsidian/plugins/remotely-save"
          "Documents/Notes/.obsidian/workspace.json"
          "Documents/Vault2/x.txt"
          "Elsewhere/skip.txt"
        ];
      }
    ];
  };
  sync = lib.head (lib.toList host.config.home-manager.users.${user}.systemd.user.services.nextcloud-sync.Service.ExecStart);
in
pkgs.runCommand "workbench-nextcloud-exclude" { nativeBuildInputs = [ pkgs.python3 ]; } ''
  mkdir work
  python3 -I ${./helpers/nextcloud-exclude.py} ${sync} ${pkgs.nextcloud-client}/bin/nextcloudcmd \
    ${./helpers/nextcloud-server.py} "$PWD/work"
  touch $out
''
