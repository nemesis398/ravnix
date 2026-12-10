# ONLYOFFICE Desktop Editors in the ravnix theme, made from the host's roles
# and accent (packages/onlyoffice/theme.nix):
#
#   - The package is packages/onlyoffice: nixpkgs' ONLYOFFICE with the
#     editors' CSS and icon sprites patched to the theme, since the editors
#     do not apply the theme file (that package says why). It is built from
#     the host's roles, so another accent builds it again.
#   - The theme file is
#     ~/.local/share/onlyoffice/desktopeditors/uithemes/ravnix.json, a
#     home-manager link, for the window and the start page. ONLYOFFICE reads
#     that directory only at start, so a new accent shows after a restart.
#   - The selection is `UITheme=ravnix.json` in [General] of
#     ~/.config/onlyoffice/DesktopEditors.conf. ONLYOFFICE writes that file
#     itself (the last folder, the title bar, the instance port), so it cannot
#     be a link: an activation step sets the one key at every switch and
#     leaves every other line alone. Picking another theme in OnlyOffice's
#     settings holds until the next switch.
{
  config,
  pkgs,
  ...
}:
let
  inherit (config.ravnix) theme;
  # The file and the package's CSS come from one evaluation of the theme.
  onlyoffice = pkgs.ravnix.onlyoffice.override { theme = { inherit (theme) palette roles font; }; };
  inherit (onlyoffice.passthru) uiTheme;
in
{
  environment.systemPackages = [ onlyoffice ];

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
