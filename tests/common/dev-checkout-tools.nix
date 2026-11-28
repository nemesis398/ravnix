# What the ravnix checkout's gate needs on the PATH. scripts/check.sh --fast
# (the pre-commit hook and the Claude Code Stop hook run it) stops with
# "shellcheck not found" when there is none, and a host that does not turn the
# editor's bash language on has none. So a host that names a checkout
# (ravnix.dev.checkout) gets shellcheck from the home-manager packages, on
# both shapes, and a host without a checkout is not made to carry it.
{
  self,
  inputs,
  lib,
  pkgs,
  system,
  ...
}:
let
  user = (import ../../templates/default/me.nix).ravnix.user.username;
  hostModules = import ../flake/helpers/host-modules.nix { inherit lib; };
  checkout = {
    home-manager.users.${user}.ravnix.dev.checkout = lib.mkForce "/home/alice/src/ravnix";
  };
  laptop =
    extra:
    inputs.nixpkgs.lib.nixosSystem {
      modules = [
        ../../templates/default/me.nix
        { system.stateVersion = "26.05"; }
        self.nixosModules.laptop
        self.nixosModules.hardware-ideapad-pro-5-16ahp9
      ]
      ++ extra;
    };
  server =
    extra:
    inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules = hostModules ++ [ self.nixosModules.server ] ++ extra;
    };
  has = s: lib.any (p: (p.meta.mainProgram or "") == "shellcheck") s.config.home-manager.users.${user}.home.packages;

  failures =
    lib.optional (!has (laptop [ checkout ])) "huginn with a checkout: shellcheck is not among the home packages, so the gate cannot run"
    ++ lib.optional (!has (server [ checkout ])) "muninn with a checkout: shellcheck is not among the home packages, so the gate cannot run"
    ++ lib.optional (has (laptop [ ])) "huginn without a checkout: shellcheck is installed for nothing"
    ++ lib.optional (has (server [ ])) "muninn without a checkout: shellcheck is installed for nothing";
in
pkgs.runCommand "common-dev-checkout-tools" { } (
  if failures == [ ] then
    ''
      touch $out
    ''
  else
    ''
      printf '%s\n' ${lib.escapeShellArgs failures} >&2
      exit 1
    ''
)
