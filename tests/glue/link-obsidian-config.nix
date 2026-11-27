# The activation step that merges "cli": true into Obsidian's own config
# (modules/glue/link.nix, the laptop's ravnix-link carries it as
# obsidianCli), run in the sandbox on each state the file can be in; the
# cases are in helpers/link-obsidian-config.test.bash.
{
  self,
  inputs,
  lib,
  pkgs,
  system,
  ...
}:
let
  me = ../../templates/default/me.nix;
  huginn = inputs.nixpkgs.lib.nixosSystem {
    modules = [
      me
      {
        nixpkgs.hostPlatform = system;
        system.stateVersion = "26.05";
      }
      self.nixosModules.laptop
      self.nixosModules.hardware-ideapad-pro-5-16ahp9
    ];
  };
in
pkgs.runCommand "glue-link-obsidian-config"
  {
    nativeBuildInputs = [
      pkgs.bash
      pkgs.coreutils
      pkgs.jq
    ];
    STEP = lib.getExe huginn.config.ravnix.link.command.obsidianCli;
  }
  ''
    bash ${./helpers/link-obsidian-config.test.bash}
    touch $out
  ''
