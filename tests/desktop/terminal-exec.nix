# A file opens in a terminal program from a graphical one (xdg.terminal-exec in
# modules/desktop/apps.nix). It runs the way Thunar takes: GLib launches
# Neovim's own entry, which asks for a terminal, with the host's setting and
# the entries of the host's programs. A stand-in ghostty prints what it got.
#
#   - GLib finds the terminal, and it is ghostty with `-e nvim FILE`.
#   - A file name with a space stays one argument.
#   - Without the setting the launch fails, so the check can fail.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  hostModules = import ../flake/helpers/host-modules.nix { inherit lib; };
  host = inputs.nixpkgs.lib.nixosSystem {
    inherit system;
    modules = hostModules ++ [ self.nixosModules.desktop ];
  };
  hm = host.config.home-manager.users.${host.config.ravnix.user.username};
  list = pkgs.writeText "xdg-terminals.list" host.config.environment.etc."xdg/xdg-terminals.list".text;
  helper = lib.findFirst (
    p: lib.getName p == "xdg-terminal-exec"
  ) (throw "xdg-terminal-exec is not installed") host.config.environment.systemPackages;
  ghostty = pkgs.writeShellScriptBin "ghostty" ''
    for a in "$@"; do printf '[%s]' "$a"; done >"$OUT_FILE"
  '';
in
pkgs.runCommand "desktop-terminal-exec"
  {
    nativeBuildInputs = [
      pkgs.glib
      ghostty
      pkgs.neovim
    ];
  }
  ''
    failed=0
    fail() { printf 'FAIL: %s\n' "$*"; failed=1; }
    export HOME=$PWD/home OUT_FILE=$PWD/got XDG_CONFIG_DIRS=$PWD/xdg
    export XDG_DATA_DIRS=${hm.programs.ghostty.package}/share:${pkgs.neovim}/share
    mkdir -p "$HOME" xdg
    entry=${pkgs.neovim}/share/applications/org.neovim.nvim.desktop
    grep -q '^Terminal=true' "$entry" || fail "Neovim's entry asks for no terminal, so this checks nothing"
    open() { # FILE: launch, then wait for the stand-in
      rm -f got
      gio launch "$entry" "$1" 2>err || return 1
      for _ in $(seq 100); do [ -s got ] && return 0; sleep 0.1; done
      return 1
    }

    touch "a file.txt"
    open "$PWD/a file.txt" && fail "a terminal was found without the setting: $(cat got)"
    cp ${list} xdg/xdg-terminals.list
    export PATH=${helper}/bin:$PATH
    if open "$PWD/a file.txt"; then
      case "$(cat got)" in
        *"[-e][nvim][$PWD/a file.txt]") ;;
        *) fail "ghostty got $(cat got)" ;;
      esac
    else
      fail "the file did not open: $(cat err)"
    fi

    [ "$failed" = 0 ] && touch $out || exit 1
  ''
