# onlyoffice-select-theme CONF THEME: set `UITheme=THEME` in [General] of
# ONLYOFFICE's DesktopEditors.conf, and nothing else.
#
# ONLYOFFICE keeps its own settings in that file (the last folder, the title
# bar, the port of its single instance), so the file cannot be a home-manager
# link; the activation step of modules/desktop/onlyoffice runs this at every
# switch instead. crudini changes the one key and keeps every other line,
# section and value as it is, `key=value` with no spaces, as Qt writes it. A
# missing file or directory is created.
#
# It never fails a switch: a file it cannot write (read-only, a link into the
# store, a directory in its place) is a warning on stderr and exit 0, and
# OnlyOffice keeps the theme it had.
{ writeShellApplication, crudini }:
writeShellApplication {
  name = "onlyoffice-select-theme";
  runtimeInputs = [ crudini ];
  text = ''
    if [ "$#" -ne 2 ] || [ -z "$1" ] || [ -z "$2" ]; then
      echo "usage: onlyoffice-select-theme CONF THEME" >&2
      exit 2
    fi
    conf=$1 theme=$2
    warn() { echo "onlyoffice-select-theme: $*; OnlyOffice keeps its theme" >&2; exit 0; }
    [ -L "$conf" ] && warn "$conf is a link, not ONLYOFFICE's own file"
    [ -e "$conf" ] && [ ! -f "$conf" ] && warn "$conf is not a file"
    mkdir -p -- "$(dirname -- "$conf")" 2>/dev/null || warn "cannot create the directory of $conf"
    crudini --ini-options=nospace --set "$conf" General UITheme "$theme" 2>/dev/null \
      || warn "cannot write $conf"
  '';
}
