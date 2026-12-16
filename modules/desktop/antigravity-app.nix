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
# Style (docs/style.md, rule 9): Task 2.9 decides the App's theme — either a
# theme hook from ravnix.theme in a new modules/desktop/antigravity-app-theme.nix
# or the closest built-in dark theme with the style exception recorded here.
# This comment is the placeholder for that decision, naming Task 2.9.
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
  appPackage =
    if cfg.pins == null then
      ravnix.antigravity-app
    else
      ravnix.antigravity-app.override { pin = (lib.importJSON cfg.pins).app; };
in
{
  config = lib.mkIf cfg.app.enable {
    environment.systemPackages = [ appPackage ];
  };
}
