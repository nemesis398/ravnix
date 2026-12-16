# The web apps: sites that open in a Helium window of their own, without the
# browser's address bar and tabs, and are found by the launcher and bound to
# keys like any other application. Claude, Element and YouTube Music are public
# sites, so no address of a user is in this repository. The password vault has
# no web app: the spec drops it, and the browser extension and bitwarden-menu
# are its clients (tests/desktop/apps.nix checks that none exists).
#
# Each launcher is a file webapp-NAME.desktop in the system profile, so
# `gtk-launch webapp-NAME` starts it (gtk-launch is on the PATH: sway.nix
# installs it, and tests/desktop/apps.nix checks every id the Sway config
# names). The window shares the browser's default
# profile, so a login in the browser is a login in the app. The launcher holds
# no %U or other field code (the launcher drops them, and an app window takes
# no argument).
#
# StartupWMClass is the app_id of the window, which Chromium derives from the
# address (lib/webapp-app-id.nix), so a window rule in the compositor can match
# it. All of them end in -Default, the profile's directory: a rule for them
# all is `^chrome-.*-Default$`.
#
# YouTube Music replaced the Apple Music web app, which replaced Sidra, an
# Electron client. Helium answers the media keys through MPRIS as a Chromium
# browser, so playerctl bindings need `chromium` or the generic player rather
# than the name of a music client.
#
# Icons are Papirus-Dark's where it has one; Claude has none there, and gets a
# generic icon of the theme.
{
  lib,
  pkgs,
  ...
}:
let
  appId = import ../../lib/webapp-app-id.nix { inherit lib; };

  apps = {
    claude = {
      url = "https://claude.ai/new";
      name = "Claude";
      genericName = "AI Chat";
      comment = "Claude in a window of its own";
      icon = "internet-chat";
      keywords = [
        "claude"
        "anthropic"
        "ai"
        "ki"
        "chat"
        "assistant"
      ];
    };
    element = {
      url = "https://app.element.io/";
      name = "Element";
      genericName = "Chat";
      comment = "Matrix in a window of its own";
      icon = "element";
      keywords = [
        "element"
        "matrix"
        "chat"
        "nachrichten"
      ];
    };
    youtube-music = {
      url = "https://music.youtube.com/";
      name = "YouTube Music";
      genericName = "Music Player";
      comment = "YouTube Music in a window of its own";
      icon = "youtube-music";
      keywords = [
        "youtube"
        "ytmusic"
        "music"
        "musik"
        "player"
      ];
    };
  };

  launcher =
    id: a:
    pkgs.makeDesktopItem {
      name = "webapp-${id}";
      desktopName = a.name;
      genericName = a.genericName;
      comment = a.comment;
      exec = "helium --app=${a.url}";
      icon = a.icon;
      terminal = false;
      startupNotify = true;
      startupWMClass = appId a.url;
      categories = [ "Network" ];
      keywords = a.keywords;
    };
in
{
  environment.systemPackages = lib.mapAttrsToList launcher apps;
}
