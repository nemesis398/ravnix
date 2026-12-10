# What development on the server needs: Podman, which runs the dev containers
# as the user (rootless, no daemon), and the toolchains: uv for Python, node,
# cargo with rustc and a C compiler to link with, and go. lazygit comes with
# the common module. Nothing of the laptop's graphical side is installed.
#
# Odin is not here: the editor module (modules/common/nvim.nix) installs it on
# every host whose ravnix.editor.languages contain odin, laptop and server
# alike, as odinDev of lib/odin.nix.
#
# Podman keeps its images and containers in the user's home directory, so on
# the OCI form they live on the home volume. There is no `docker` command on
# purpose; a tool that wants one is a reason to add dockerCompat, not a
# default.
{
  config,
  pkgs,
  ...
}:
let
  user = config.ravnix.user.username;
in
{
  virtualisation.podman.enable = true;

  home-manager.users.${user}.home.packages = [
    pkgs.uv
    pkgs.nodejs
    pkgs.cargo
    pkgs.rustc
    pkgs.gcc
    pkgs.go
  ];
}
