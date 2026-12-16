# The Antigravity desktop App on the laptop (modules/desktop), installed when
# ravnix.antigravity.app.enable is set. It is the laptop's alone: the server
# shape has no desktop module and runs only the CLI. The package is
# packages/antigravity-app, built with the app pin of ravnix.antigravity.pins
# when that is set and with ravnix's own pin otherwise.
#
# The App is unfree; modules/desktop/apps.nix owns the desktop's unfree names
# (lib/unfree.nix) and allows it there. The App shares the CLI's config under
# ~/.gemini (packages/antigravity-app/README.md has the facts).
#
# Style (docs/style.md): the App is themed at build time from ravnix.theme by
# modules/desktop/antigravity-app-theme.nix, whose stylesheet is passed to the
# package as themeCss and injected into the App's windows (ravnix-theme.js,
# packages/antigravity-app/README.md). Its ~/.gemini/config/config.json is
# never written.
#
# Style exception (docs/style.md rule 9): the App cannot be made to follow
# every rule. The stylesheet switches CSS transitions and animations off,
# but motion the App drives from JavaScript (a WebGL effect, a scripted
# scroll) cannot be reached from CSS and stays. The App's translucent overlays and illustration
# variables listed in antigravity-app-theme.nix's skip set keep the App's
# values: the palette has no translucent color and the illustrations are
# artwork, each with its one-line reason there.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.ravnix.antigravity;
  ravnixPackages = import ../../lib/ravnix-packages.nix { inherit lib; } {
    packagesDir = ../../packages;
    toolsDir = ../../tools;
  };
  ravnix = pkgs.ravnix or (pkgs.extend ravnixPackages.overlay).ravnix;
  appPackage = ravnix.antigravity-app.override (
    { inherit (cfg.app) themeCss; }
    // lib.optionalAttrs (cfg.pins != null) { pin = (lib.importJSON cfg.pins).app; }
  );
in
{
  config = lib.mkIf cfg.app.enable {
    environment.systemPackages = [ appPackage ];
  };
}
