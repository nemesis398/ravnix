# cdp-drive (packages/cdp-drive) against a headless Helium that has a debug
# port, started the way tests/desktop/chrome-devtools-mcp.nix starts the
# browser, but with a port instead of a pipe: every command of its usage on a
# local page with a form, a link and a file input; the clipboard command with
# a stub wl-paste, whose secret appears on no command line; the usage and exit
# code 2 for no argument; and a port with no browser and a browser that dies
# mid-command, which both end with an error in 10 seconds. The script is
# tests/desktop/cdp-drive/test.sh.
{
  self,
  pkgs,
  system,
  ...
}:
let
  cdpDrive = self.packages.${system}.cdp-drive;
  helium = self.packages.${system}.helium;
in
pkgs.runCommand "desktop-cdp-drive"
  {
    nativeBuildInputs = [
      pkgs.bash
      pkgs.coreutils
      pkgs.curl
      pkgs.gnugrep
      pkgs.procps
    ];
    CDP_DRIVE = pkgs.lib.getExe cdpDrive;
    HELIUM = pkgs.lib.getExe helium;
    PAGES = ./cdp-drive;
    SERVER_PY = ./cdp-drive/server.py;
    # Chromium aborts at the first text it draws when there is no font.
    FONTCONFIG_FILE = pkgs.makeFontsConf { fontDirectories = [ pkgs.dejavu_fonts ]; };
    PYTHON = pkgs.lib.getExe pkgs.python3;
  }
  ''
    bash ${./cdp-drive/test.sh}
    touch $out
  ''
