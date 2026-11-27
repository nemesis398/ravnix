# Whether `bwm -C` (copy instead of type) holds for that one invocation
# (packages/bitwarden-menu). bwm 0.6.0's daemon keeps the mode of every
# request with `CLIPBOARD = dargs.get("clipboard") or CLIPBOARD`, and a plain
# `bwm` sends the daemon nothing, so one copy left every later menu copying,
# the typing key ($mod+Shift+p) included. The package resets the mode after
# each run of the menu.
#
# The check runs bwm's own daemon loop of the package, with the interpreter
# and the site directories of its own `bwm`, on scripted requests (a plain
# `bwm` and `bwm -C`, after a daemon started either way), with the menu
# replaced by a recorder of the mode, and requires copy exactly in the rounds
# of a `bwm -C` (tests/desktop/helpers/bwm-clipboard-mode.py).
#
# The same probe drives the copy menu's two keys: bwm's real dmenu_select runs a
# stand-in for fuzzel that exits 0 (Enter) or 10 (fuzzel's custom-1, which the
# config binds to Shift+Enter), and bwm's real dmenu_run must copy the user name
# on 0 and the password on 10 in copy mode, and type as before in typing mode.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  hostPkgs = inputs.nixpkgs.legacyPackages.${system};
  host = inputs.nixpkgs.lib.nixosSystem {
    inherit system;
    modules = (import ../flake/helpers/host-modules.nix { inherit lib; }) ++ [
      self.nixosModules.desktop
    ];
  };
in
pkgs.runCommand "desktop-bitwarden-menu-clipboard-mode"
  {
    nativeBuildInputs = [
      hostPkgs.coreutils
      hostPkgs.gnugrep
    ];
    package = host.pkgs.ravnix.bitwarden-menu;
    probe = ./helpers/bwm-clipboard-mode.py;
  }
  ''
    export HOME=$TMPDIR/home XDG_RUNTIME_DIR=$TMPDIR/run XDG_CACHE_HOME=$TMPDIR/cache XDG_CONFIG_HOME=$TMPDIR/config
    mkdir -p "$HOME" "$XDG_RUNTIME_DIR" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME"
    chmod 700 "$XDG_RUNTIME_DIR"

    # The interpreter and the site directories of bwm itself: the first three
    # lines of its entry script are the shebang and the path set-up.
    entry="$package/bin/.bwm-wrapped"
    python=$(sed -n '1s/^#! *//p' "$entry")
    { sed -n '3p' "$entry" | sed 's/^import sys;import site;import functools;sys.argv\[0\] = [^;]*;/import sys;import site;import functools;/'; cat "$probe"; } > "$TMPDIR/probe.py"
    if "$python" -I "$TMPDIR/probe.py" "$TMPDIR" > "$TMPDIR/probe.out" 2>&1; then
      cat "$TMPDIR/probe.out"
      touch $out
    else
      cat "$TMPDIR/probe.out"
      echo "FAIL: bwm's clipboard mode"
      exit 1
    fi
  ''
