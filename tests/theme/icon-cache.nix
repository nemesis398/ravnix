# The Papirus icons the laptop shape installs carry an icon-theme.cache in
# every theme directory, folders still in the user's accent and flavor.
# Without the cache GTK opens all of the theme's directories on every start
# of an application, which held ghostty's startup for minutes in the test
# VMs. Builds the icon package, no VM.
{
  self,
  inputs,
  lib,
  pkgs,
  system,
  ...
}:
let
  laptop =
    (inputs.nixpkgs.lib.nixosSystem {
      modules = [
        ../../templates/default/me.nix
        { system.stateVersion = "26.05"; }
        self.nixosModules.laptop
        { nixpkgs.hostPlatform = system; }
      ];
    }).config;
  hm = laptop.home-manager.users.${laptop.ravnix.user.username};
  icons = hm.gtk.iconTheme;
  folder = "cat-${hm.catppuccin.gtk.icon.flavor}-${hm.catppuccin.gtk.icon.accent}";

  failures =
    lib.optional (icons.name != "Papirus-Dark") "the icon theme is ${icons.name}"
    ++ lib.optional (
      !lib.elem icons.package hm.home.packages
    ) "the icon theme's package is not installed";
in
pkgs.runCommand "theme-icon-cache" { } (
  if failures != [ ] then
    ''
      printf '%s\n' ${lib.escapeShellArgs failures} >&2
      exit 1
    ''
  else
    ''
      status=0
      for theme in Papirus Papirus-Dark Papirus-Light; do
        dir=${icons.package}/share/icons/$theme
        if [ ! -s "$dir/icon-theme.cache" ]; then
          echo "$theme has no icon-theme.cache" >&2
          status=1
        fi
      done
      target=$(readlink ${icons.package}/share/icons/Papirus-Dark/64x64/places/folder.svg || true)
      case $target in
        *${folder}*) ;;
        *)
          echo "Papirus-Dark's folder is $target, not ${folder}" >&2
          status=1
          ;;
      esac
      [ "$status" = 0 ] && touch $out
      exit $status
    ''
)
