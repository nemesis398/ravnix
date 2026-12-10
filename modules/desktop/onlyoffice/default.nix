# ONLYOFFICE Desktop Editors in the ravnix theme: the interface theme of
# ./theme.nix, made from the host's roles and accent, and the setting that
# selects it.
#
#   - The theme is ~/.local/share/onlyoffice/desktopeditors/uithemes/ravnix.json,
#     a home-manager link. ONLYOFFICE reads that directory only at start, so a
#     new accent shows after OnlyOffice is restarted.
#   - The selection is `UITheme=ravnix.json` in [General] of
#     ~/.config/onlyoffice/DesktopEditors.conf. ONLYOFFICE writes that file
#     itself (the last folder, the title bar, the instance port), so it cannot
#     be a link: an activation step sets the one key at every switch and leaves
#     every other line alone. Picking another theme in OnlyOffice's settings
#     holds until the next switch.
#
# The package itself is installed by ../apps.nix.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.ravnix) theme;
  uiTheme = import ./theme.nix { inherit (theme) palette roles font; };
in
{
  home-manager.sharedModules = [
    (
      { config, lib, ... }:
      {
        xdg.dataFile."onlyoffice/desktopeditors/uithemes/ravnix.json".text = builtins.toJSON uiTheme;

        home.activation.ravnixOnlyofficeTheme = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          run ${lib.getExe pkgs.ravnix.onlyoffice-select-theme} \
            "${config.xdg.configHome}/onlyoffice/DesktopEditors.conf" ravnix.json
        '';
      }
    )
  ];
}
