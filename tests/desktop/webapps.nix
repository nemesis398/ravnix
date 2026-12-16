# The Helium web apps (modules/desktop/webapps.nix): the app_id a window of
# `helium --app=URL` gets, which the .desktop file's StartupWMClass and sway's
# rules must match, derived from the URL (lib/webapp-app-id.nix); and the
# three launchers and what is in each.
#
# Chromium builds the app_id of an --app window from the URL: "chrome-", the
# host, "_", the path with every "/" turned into "_", "-" and the profile's
# directory name. Three values were measured on the running Fedora desktop
# with `swaymsg -t get_tree` (stow/README.md there) and are the oracle here:
#
#   https://cooking.<host>/   chrome-cooking.<host>__-Default
#   https://claude.ai/new     chrome-claude.ai__new-Default
#
# The rest of the cases are the same rule on the shapes of URL a user can type
# into me.nix: no path, a port, a query, a deep path, capitals, a login in
# front of the host.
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
  appId = import ../../lib/webapp-app-id.nix { inherit lib; };

  cases = [
    # measured
    {
      url = "https://cooking.example.org/";
      id = "chrome-cooking.example.org__-Default";
    }
    {
      url = "https://claude.ai/new";
      id = "chrome-claude.ai__new-Default";
    }
    # the same URL without its root path is the same window
    {
      url = "https://cloud.example.org";
      id = "chrome-cloud.example.org__-Default";
    }
    # the port is not part of the host
    {
      url = "https://ai.example.org:8443/";
      id = "chrome-ai.example.org__-Default";
    }
    # every slash of the path
    {
      url = "https://x.example.org/a/b/";
      id = "chrome-x.example.org__a_b_-Default";
    }
    # the query and the fragment are no part of the path
    {
      url = "https://x.example.org/a?q=1#top";
      id = "chrome-x.example.org__a-Default";
    }
    {
      url = "https://x.example.org?q=1";
      id = "chrome-x.example.org__-Default";
    }
    # hosts are lower case in a URL
    {
      url = "https://Cloud.Example.ORG/Files";
      id = "chrome-cloud.example.org__Files-Default";
    }
    # a login in front of the host is no part of it
    {
      url = "https://user:secret@x.example.org/";
      id = "chrome-x.example.org__-Default";
    }
    # characters a file name cannot hold
    {
      url = "https://x.example.org/a:b*c|d";
      id = "chrome-x.example.org__a_b_c_d-Default";
    }
    # plain http
    {
      url = "http://x.example.org/";
      id = "chrome-x.example.org__-Default";
    }
  ];
  refused = [
    ""
    "x.example.org"
    "ftp://x.example.org/"
    "https://"
    "https:///path"
  ];

  idFailures =
    lib.concatMap (
      c:
      let
        got = builtins.tryEval (appId c.url);
      in
      lib.optional (!got.success || got.value != c.id)
        "${c.url}: expected ${c.id}, got ${if got.success then got.value else "an error"}"
    ) cases
    ++ lib.concatMap (
      u:
      lib.optional (builtins.tryEval (appId u)).success "${builtins.toJSON u} is accepted, it is no http(s) URL with a host"
    ) refused;

  mkHost =
    extra:
    inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules = hostModules ++ [ self.nixosModules.desktop ] ++ extra;
    };
  host = mkHost [ ];

  launcherNames =
    h:
    lib.sort lib.lessThan (
      map lib.getName (
        lib.filter (p: lib.hasPrefix "webapp-" (lib.getName p)) h.config.environment.systemPackages
      )
    );
  setFailures = lib.optional (launcherNames host != [
    "webapp-claude.desktop"
    "webapp-element.desktop"
    "webapp-youtube-music.desktop"
  ]) "the host has the launchers ${toString (launcherNames host)}, not Claude, Element and YouTube Music";

  # What each launcher holds: file, address, name and the words fuzzel finds it by.
  expected = {
    webapp-claude = {
      url = "https://claude.ai/new";
      name = "Claude";
      keywords = "claude;anthropic;ai;ki;chat;assistant";
    };
    webapp-element = {
      url = "https://app.element.io/";
      name = "Element";
      keywords = "element;matrix;chat;nachrichten";
    };
    webapp-youtube-music = {
      url = "https://music.youtube.com/";
      name = "YouTube Music";
      keywords = "youtube;ytmusic;music;musik;player";
    };
  };
  checks = lib.concatStrings (
    lib.mapAttrsToList (file: e: ''
      check ${lib.escapeShellArg file} ${lib.escapeShellArg e.name} ${
        lib.escapeShellArg (e.exec or "helium --app=${e.url}")
      } ${lib.escapeShellArg (appId e.url)} ${lib.escapeShellArg e.keywords}
    '') expected
  );
in
pkgs.runCommand "desktop-webapps"
  {
    nativeBuildInputs = [ pkgs.gnugrep ];
    applications = pkgs.buildEnv {
      name = "webapps";
      paths = lib.filter (
        p: lib.hasPrefix "webapp-" (lib.getName p)
      ) host.config.environment.systemPackages;
      pathsToLink = [ "/share/applications" ];
    };
    failures = lib.concatMapStrings (f: "${f}\n") (idFailures ++ setFailures);
    passAsFile = [ "failures" ];
  }
  ''
    failed=0
    fail() { printf 'FAIL: %s\n' "$*"; failed=1; }
    while IFS= read -r line; do [ -n "$line" ] && fail "$line"; done < "$failuresPath"

    check() {
      file=$applications/share/applications/$1.desktop
      if [ ! -e "$file" ]; then fail "$1.desktop does not exist"; return; fi
      want() { grep -qxF -- "$1" "$file" || fail "$1.desktop lacks the line $1"; }
      want "Type=Application"
      want "Name=$2"
      want "Exec=$3"
      want "StartupWMClass=$4"
      want "Terminal=false"
      want "StartupNotify=true"
      want "Categories=Network"
      want "Keywords=$5"
      grep -q 'Icon=.' "$file" || fail "$1.desktop has no icon"
      # No field code: fuzzel drops them and an app window takes no argument.
      # (%% is a literal percent sign, not a field code.)
      if grep '^Exec=' "$file" | sed 's/%%//g' | grep -q '%'; then fail "$1.desktop has a field code in Exec"; fi
    }
    ${checks}

    [ "$failed" = 0 ] && touch $out || exit 1
  ''
