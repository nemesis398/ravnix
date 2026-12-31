# The applications of huginn (modules/desktop/apps.nix): every app of the spec's
# "Apps on huginn" table that this task owns resolves on PATH or as a .desktop
# file in the profile of huginn; none of the dropped apps is in the system's
# closure; Flatpak is off, its command is not on the system's PATH, and its
# store path is reached only through xdg-desktop-portal, which nixpkgs always
# builds against libflatpak (the portal identifies sandboxed apps with it);
# the only unfree packages are the ones the
# module names, and Packet Tracer's and Widevine's only for a host that asks
# for them; the wtype is 0.5 or later; Handy is pinned to the iGPU; MangoHud
# has no transparent background; and Helium gets its policies.
#
# The rows of the table that belong to other tasks are not checked here: CUPS,
# scanning, NetBird, NordVPN, logiops and the udev rules are Task 3.6's
# (desktop-printing), and the CCNA deck tooling of the Study row is Task 3.2b's
# (packages/ccna-deck). Packet Tracer, the other Study tool, is here.
#
# The host is huginn as the private flake builds it: the laptop shape and the
# IdeaPad Pro 5 16AHP9 module, with the template's values, so what the shape and
# the hardware bring (the NVIDIA driver, the boot loader, the disk layout) is in
# the closure and in the list of unfree names. The closure is built, not only
# evaluated; the kernel is a download, the NVIDIA driver is fetched from NVIDIA.
#
# Packet Tracer cannot be built without Cisco's download, which no build can
# fetch. The system under test gets an empty package of the same name for it, so
# the closure can be built; the real package is checked for the file name and
# hash it asks the user to add to the store (see "packet tracer" below).
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  # What a host needs besides ravnix's modules: the template's me.nix and a
  # state version (as tests/laptop/shape.nix does). The shape brings its own
  # file systems and boot loader, so tests/flake/helpers/host-modules.nix, which
  # stubs both, would collide with it.
  hostModules = [
    ../../templates/default/me.nix
    {
      system.stateVersion = "26.05";
      # The template's values are placeholders and warn about it.
      warnings = lib.mkForce [ ];
    }
  ];

  stubPacketTracer = _final: prev: {
    # Overridable, because the module picks the version.
    cisco-packet-tracer_9 = lib.makeOverridable (
      {
        version ? "9.2.0",
      }:
      prev.runCommand "cisco-packet-tracer-stub" { } ''
        mkdir -p $out/bin $out/share/applications
        printf '#!/bin/sh\n' > $out/bin/packettracer9
        chmod +x $out/bin/packettracer9
        printf '[Desktop Entry]\nType=Application\nName=Packet Tracer\nExec=packettracer9\n' \
          > $out/share/applications/cisco-packet-tracer-9.desktop
      ''
    ) { };
  };

  mkHost =
    extra:
    inputs.nixpkgs.lib.nixosSystem {
      modules =
        hostModules
        ++ [
          self.nixosModules.laptop
          self.nixosModules.hardware-ideapad-pro-5-16ahp9
        ]
        ++ extra;
    };
  host = mkHost [
    {
      nixpkgs.overlays = [ stubPacketTracer ];
      ravnix.apps.packetTracer = lib.mkForce true;
    }
  ];
  # The desktop module alone, on a stubbed host (tests/flake/helpers): what this
  # module installs and nothing the shape or the hardware adds.
  desktopOnly = inputs.nixpkgs.lib.nixosSystem {
    inherit system;
    modules = (import ../flake/helpers/host-modules.nix { inherit lib; }) ++ [
      self.nixosModules.desktop
    ];
  };
  hasPackage = name: h: lib.any (p: lib.getName p == name) h.config.environment.systemPackages;
  # The default: Packet Tracer is not asked for, so the host builds without
  # Cisco's download, and Widevine is not either.
  withoutPacketTracer = mkHost [ ];
  withWidevine = mkHost [ { ravnix.apps.widevine = lib.mkForce true; } ];
  heliumOf = h: lib.findFirst (p: lib.getName p == "helium") null h.config.environment.systemPackages;
  config = host.config;
  user = config.ravnix.user.username;
  hm = config.home-manager.users.${user};
  roles = config.ravnix.theme.roles;

  # Everything a user of the laptop shape has on PATH or in the application
  # menu: the system profile and the user's.
  profile = pkgs.buildEnv {
    name = "huginn-apps";
    paths = config.environment.systemPackages ++ config.users.users.${user}.packages;
    pathsToLink = [
      "/bin"
      "/share/applications"
    ];
    ignoreCollisions = true;
  };

  closure = pkgs.closureInfo { rootPaths = [ config.system.build.toplevel ]; };

  # The rows of the table, with what proves each one is there.
  apps = [
    {
      app = "ghostty";
      bins = [
        "ghostty"
        "ghostty-float"
      ];
    }
    {
      app = "helium";
      bins = [ "helium" ];
      desktops = [ "helium" ];
    }
    {
      app = "obsidian";
      # Electron moves a deleted note to the trash with `gio trash`; without
      # gio on the PATH Obsidian refuses ("failed to move to system trash").
      bins = [
        "obsidian"
        "gio"
      ];
      desktops = [ "md.obsidian.Obsidian" ];
    }
    {
      app = "onlyoffice";
      bins = [ "onlyoffice-desktopeditors" ];
      desktops = [ "onlyoffice-desktopeditors" ];
    }
    {
      app = "rbw";
      bins = [ "rbw" ];
    }
    {
      app = "handy";
      bins = [
        "handy-launch"
        "handy-ptt"
      ];
      desktops = [ "Handy" ];
    }
    {
      app = "steam";
      bins = [ "steam" ];
      desktops = [ "steam" ];
    }
    {
      app = "prismlauncher";
      bins = [ "prismlauncher" ];
    }
    {
      app = "mangohud";
      bins = [ "mangohud" ];
    }
    {
      app = "gamemode";
      bins = [ "gamemoderun" ];
    }
    {
      app = "mpv";
      bins = [ "mpv" ];
      desktops = [ "mpv" ];
    }
    {
      app = "blanket";
      bins = [ "blanket" ];
    }
    {
      app = "localsend";
      bins = [ "localsend_app" ];
    }
    {
      app = "wl-mirror";
      bins = [ "wl-mirror" ];
    }
    {
      app = "packet tracer";
      bins = [ "packettracer9" ];
    }
    {
      app = "bazecor";
      bins = [ "bazecor" ];
    }
    {
      app = "thunar";
      bins = [ "thunar" ];
      desktops = [ "thunar" ];
    }
    {
      app = "xarchiver";
      bins = [ "xarchiver" ];
      desktops = [ "xarchiver" ];
    }
    {
      app = "wiremix";
      bins = [ "wiremix" ];
    }
    {
      app = "bluetui";
      bins = [ "bluetui" ];
    }
    {
      app = "nmtui";
      bins = [ "nmtui" ];
    }
    {
      app = "nextcloud client";
      bins = [ "nextcloud" ];
    }
    {
      app = "wtype";
      bins = [ "wtype" ];
    }
    {
      app = "anki";
      bins = [ "anki" ];
      desktops = [ "anki" ];
    }
  ];
  appLine =
    a:
    lib.concatStringsSep " " (
      [ (lib.escapeShellArg a.app) ]
      ++ map (b: "bin:${b}") (a.bins or [ ])
      ++ map (d: "desktop:${d}") (a.desktops or [ ])
    );

  # The three web apps, by the file name of their launcher. The Vaultwarden web
  # app is on the spec's list of dropped apps: the browser extension and
  # bitwarden-menu take its place, so no launcher and no option for it may exist.
  webapps = [
    "webapp-claude"
    "webapp-element"
    "webapp-youtube-music"
  ];
  droppedWebapps = [ "webapp-vaultwarden" ];

  # The dropped apps, as the brief lists them. Each is the start of the
  # package name in a store path, followed by a version.
  dropped = {
    Chromium = [
      "chromium"
      "ungoogled-chromium"
    ];
    Joplin = [
      "joplin"
      "joplin-desktop"
    ];
    "Bitwarden desktop" = [ "bitwarden-desktop" ];
    Element = [ "element-desktop" ];
    Sidra = [ "sidra" ];
    pavucontrol = [ "pavucontrol" ];
    blueman = [ "blueman" ];
    nm-connection-editor = [
      "nm-connection-editor"
      "network-manager-applet"
    ];
    foot = [ "foot" ];
    tmux = [ "tmux" ];
    zathura = [ "zathura" ];
    httpie = [ "httpie" ];
    opencode = [ "opencode" ];
    MakeMKV = [ "makemkv" ];
    FreeRDP = [ "freerdp" ];
    Flatpak = [ "flatpak" ];
    # From the spec's longer list of what the laptop no longer carries.
    mkvtoolnix = [ "mkvtoolnix" ];
    llama-cpp = [ "llama-cpp" ];
    networkmanager-openvpn = [ "NetworkManager-openvpn" ];
    borgbackup = [ "borgbackup" ];
    snapper = [ "snapper" ];
    sddm = [ "sddm" ];
    plymouth = [ "plymouth" ];
  };
  droppedPatterns = lib.concatStringsSep "\n" (
    lib.concatLists (lib.mapAttrsToList (label: names: map (n: "${label}\t${n}") names) dropped)
  );

  # What each host allows, by name. Packet Tracer's names are allowed only for
  # a host that asks for it, and Widevine's only for one that asks for that.
  unfreeBase = [
    # The hardware module's: the NVIDIA driver of the RTX 4050.
    "nvidia-x11"
    # The Antigravity CLI and App, allowed by lib/unfree.nix.
    "antigravity-cli"
    "antigravity-app"
    "obsidian"
    "steam"
    "steam-unwrapped"
  ];
  unfreePacketTracer = [
    "CiscoPacketTracer_920_Ubuntu_64bit.deb"
    "cisco-packet-tracer"
  ];
  unfree = unfreeBase ++ unfreePacketTracer;
  allowedBy = h: lib.sort lib.lessThan (h.config.nixpkgs.config.allowUnfreePackages or [ ]);

  # Failures that need no build, found while evaluating.
  policy = builtins.fromJSON (
    (config.environment.etc."chromium/policies/managed/default.json" or { text = "{}"; }).text
  );
  mango = (hm.xdg.configFile."MangoHud/MangoHud.conf" or { text = ""; }).text;
  mangoColor = hex: lib.removePrefix "#" hex;
  handyLaunch = host.pkgs.ravnix.handy-launch;

  evalFailures =
    lib.optional config.services.flatpak.enable "Flatpak is enabled"
    ++ lib.optional (hasPackage "prime-run" desktopOnly) "this module installs a prime-run, which would collide with the hardware module's"
    ++ lib.optional (!hasPackage "prime-run" host) "huginn has no prime-run from the hardware module"
    # The theme module's GTK and Qt part (modules/theme/gtk-qt.nix) applies
    # where a host turns gtk and qt on. This module installs the first GTK and
    # Qt applications (Blanket, Prism Launcher, the Nextcloud client), so it
    # owns the switch.
    ++ lib.optional (
      !hm.gtk.enable
    ) "home-manager gtk.enable is off: the GTK theme, icons and cursor do not apply"
    ++ lib.optional (!hm.qt.enable) "home-manager qt.enable is off: the Qt theme does not apply"
    ++
      lib.optional (hm.qt.platformTheme.name or null != "qtct")
        "Qt's platform theme is ${builtins.toJSON (hm.qt.platformTheme.name or null)}, not qtct"
    ++
      lib.optional
        (hm.gtk.theme.name or null != "catppuccin-mocha-${config.ravnix.theme.accent}-standard")
        "the GTK theme is ${
          builtins.toJSON (hm.gtk.theme.name or null)
        }, not Catppuccin Mocha in the accent"
    ++ lib.optional (
      hm.dconf.settings."org/gnome/desktop/interface".icon-theme or null != "Papirus-Dark"
    ) "libadwaita's interface settings do not name the Papirus-Dark icons"
    # HM's dconf settings reach the user's database only where NixOS runs the
    # dconf service.
    ++ lib.optional (
      !config.programs.dconf.enable
    ) "programs.dconf is off: the dconf settings of the theme never apply"
    ++ lib.optional (lib.any (
      p: lib.hasPrefix "webapp-vaultwarden" (lib.getName p)
    ) config.environment.systemPackages) "a webapp-vaultwarden launcher is installed"
    ++ lib.optional (lib.any (p: lib.getName p == "cisco-packet-tracer")
      withoutPacketTracer.config.environment.systemPackages
    ) "Packet Tracer is installed although ravnix.apps.packetTracer is not set"
    ++ lib.optional (
      !lib.any (p: lib.getName p == "cisco-packet-tracer-stub") config.environment.systemPackages
    ) "Packet Tracer is not installed although ravnix.apps.packetTracer is set"
    ++ lib.optional (
      (config.nixpkgs.config.allowUnfree or false) != false
    ) "nixpkgs.config.allowUnfree is set; the module names the unfree packages it needs"
    ++
      lib.optional (allowedBy host != lib.sort lib.lessThan unfree)
        "allowUnfreePackages is ${builtins.toJSON (allowedBy host)}, expected ${builtins.toJSON (lib.sort lib.lessThan unfree)}"
    ++
      lib.optional (allowedBy withoutPacketTracer != lib.sort lib.lessThan unfreeBase)
        "without Packet Tracer, allowUnfreePackages is ${builtins.toJSON (allowedBy withoutPacketTracer)}, expected ${builtins.toJSON (lib.sort lib.lessThan unfreeBase)}"
    ++ lib.optional (
      allowedBy withWidevine != lib.sort lib.lessThan (unfreeBase ++ [ "widevine-cdm" ])
    ) "with ravnix.apps.widevine, allowUnfreePackages is ${builtins.toJSON (allowedBy withWidevine)}"
    # Widevine is a non-redistributable DRM blob: only a host that says so gets it.
    ++ lib.optional (
      (heliumOf host).withWidevine or null != false
    ) "Helium carries Widevine although ravnix.apps.widevine is not set"
    ++ lib.optional (
      (heliumOf withWidevine).withWidevine or null != true
    ) "Helium has no Widevine although ravnix.apps.widevine is set"
    ++
      lib.optional (!lib.versionAtLeast host.pkgs.wtype.version "0.5")
        "wtype ${host.pkgs.wtype.version} is older than 0.5, which holds atx/wtype 82bca82 (printable keycodes for literal text)"
    ++ lib.optional (
      !(lib.hasInfix "background_alpha=1\n" (mango + "\n"))
    ) "MangoHud background_alpha is not 1"
    ++ lib.optional (
      !(lib.hasInfix "background_color=${mangoColor roles.canvas}" mango)
    ) "MangoHud background is not the canvas role"
    ++ lib.optional (
      !(lib.hasInfix "frametime_color=${mangoColor roles.accent}" mango)
    ) "MangoHud frametime graph is not the accent"
    # The engine and the Wine version are labels, not warnings: no warm hue.
    ++ lib.optional (
      !(lib.hasInfix "engine_color=${mangoColor roles.label}" mango)
    ) "MangoHud's engine label is not the label role"
    ++ lib.optional (
      !(lib.hasInfix "wine_color=${mangoColor roles.label}" mango)
    ) "MangoHud's Wine label is not the label role"
    # nmtui: newt's `lightgray` is ANSI 7 and `white` ANSI 15; ghostty's palette
    # makes 7 the label role (Subtext1), the nearest slot to Text.
    ++ lib.optional (
      !lib.elem "7=${roles.label}" hm.programs.ghostty.settings.palette
    ) "ghostty's palette slot 7 is not the label role: the nmtui colors assume it"
    ++ lib.optional (
      !(lib.hasInfix "root=lightgray,default" config.environment.sessionVariables.NEWT_COLORS)
    ) "nmtui's text is not lightgray (ANSI 7, the label role)"
    ++ lib.optional (
      !lib.elem "clngdbkpkpeebahjckkjfobafhncgmne" (policy.ExtensionInstallForcelist or [ ])
    ) "Stylus is not force-installed in Helium"
    ++ lib.optional (
      !lib.elem "nngceckbapebfimnlniiiahkandclblb" (policy.ExtensionInstallForcelist or [ ])
    ) "the Bitwarden extension is not force-installed in Helium"
    ++ lib.optional (
      hm.xdg.mimeApps.defaultApplications."x-scheme-handler/https" or null != [ "helium.desktop" ]
    ) "Helium is not the default browser"
    ++ lib.optional (
      hm.xdg.mimeApps.defaultApplications."application/pdf" or null != [ "helium.desktop" ]
    ) "Helium is not the default PDF viewer"
    ++ lib.optional (
      hm.xdg.mimeApps.defaultApplications."image/png" or null != [ "helium.desktop" ]
    ) "Helium is not the default image viewer"
    ++ lib.optional (
      hm.xdg.mimeApps.defaultApplications."inode/directory" or null != [ "thunar.desktop" ]
    ) "Thunar is not the default for folders"
    # Without gvfs Thunar has no trash, no network locations and mounts no
    # removable media; without tumbler it draws no thumbnails.
    ++ lib.optional (!config.services.gvfs.enable) "gvfs is off: Thunar has no trash and mounts nothing"
    ++ lib.optional (!config.services.tumbler.enable) "tumbler is off: Thunar draws no thumbnails"
    # Thunar's plugins, its actions, and removable media (2026-12-11).
    ++ lib.concatMap (
      plugin:
      lib.optional (
        !lib.elem plugin (map lib.getName config.programs.thunar.plugins)
      ) "Thunar lacks ${plugin}"
    ) [
      "thunar-archive-plugin"
      "thunar-volman"
      "thunar-vcs-plugin"
    ]
    ++ lib.optional (
      !(hm.xdg.configFile."Thunar/uca.xml".force or false)
      || !lib.hasInfix "env NO_MUX=1 ghostty --working-directory=%f" (hm.xdg.configFile."Thunar/uca.xml".text or "")
      || lib.hasInfix "exo-open" (hm.xdg.configFile."Thunar/uca.xml".text or "")
    ) "Thunar's actions do not replace its example with a local terminal here"
    ++ lib.optional (
      (hm.xfconf.settings.thunar-volman or { }) != {
        "automount-drives/enabled" = true;
        "automount-media/enabled" = true;
        "autobrowse/enabled" = true;
      }
    ) "thunar-volman does not mount and open removable media, or runs something from them"
    ++ lib.optional (
      !lib.elem "sway-session.target" (hm.systemd.user.services.thunar.Install.WantedBy or [ ])
    ) "Thunar's daemon does not start with the session: removable media go unseen";

  # A user with no userstyles repository, and another accent. The browser's
  # theme follows the accent, and the bookmark to the repository is there only
  # when the repository is.
  other = mkHost [
    {
      nixpkgs.overlays = [ stubPacketTracer ];
      ravnix.apps.packetTracer = lib.mkForce true;
    }
    {
      ravnix.apps.userstylesUrl = lib.mkForce null;
      ravnix.theme.accent = lib.mkForce "teal";
    }
  ];
  # The browser's theme is loaded by Helium's wrapper (tests/desktop/helium-theme.nix
  # runs it); here it is the manifest of the theme directory the host's Helium
  # is built with.
  themeOf = h: (builtins.fromJSON (builtins.readFile "${(heliumOf h).themeExtension}/manifest.json")).theme.colors;
  bookmarkUrls =
    h:
    map (b: b.url or "") (
      # extraOpts go to extra.json; Chromium reads every file of the directory.
      (builtins.fromJSON h.config.environment.etc."chromium/policies/managed/extra.json".text)
      .ManagedBookmarks or [ ]
    );
  rgbOf =
    hex:
    map (i: lib.fromHexString (builtins.substring i 2 (lib.removePrefix "#" hex))) [
      0
      2
      4
    ];
  themeFailures =
    # The strip that frames the work is Mantle (style rule 1), and text on a
    # fill takes Crust only inside a role that says so.
    lib.optional ((themeOf host).frame or null != rgbOf roles.dock)
      "the browser's frame is not the dock role (Mantle): ${
        builtins.toJSON ((themeOf host).frame or null)
      }"
    ++ lib.optional (
      (themeOf host).omnibox_background or null != rgbOf roles.dock
    ) "the browser's address bar is not the dock role (Mantle)"
    ++
      lib.optional
        (
          (themeOf host).toolbar_button_icon or null != [
            203
            166
            247
          ]
        )
        "the browser theme's icons are not Mauve, the default accent: ${
          builtins.toJSON ((themeOf host).toolbar_button_icon or null)
        }"
    ++
      lib.optional
        (
          (themeOf other).toolbar_button_icon or null != [
            148
            226
            213
          ]
        )
        "the browser theme's icons do not follow the accent (teal): ${
          builtins.toJSON ((themeOf other).toolbar_button_icon or null)
        }"
    ++ lib.optional (
      (themeOf other).toolbar or null != (themeOf host).toolbar
    ) "the accent changed the browser theme's toolbar"
    ++ lib.optional (
      !lib.elem config.ravnix.apps.userstylesUrl (bookmarkUrls host)
    ) "the bookmark to the user's userstyles repository is missing"
    ++ lib.optional (lib.any (u: lib.hasPrefix "https://git" u) (
      bookmarkUrls other
    )) "a bookmark to a userstyles repository is there for a user with none"
    ++
      lib.optional (lib.length (bookmarkUrls other) != 2)
        "the bookmarks of a user with no repository are ${builtins.toJSON (bookmarkUrls other)}, not the folder and the official page";

  # Packet Tracer as nixpkgs has it: a requireFile of Cisco's .deb. The name and
  # hash are what the user adds to the store by hand.
  realPacketTracer = (pkgs.cisco-packet-tracer_9.override { version = "9.2.0"; }).src.src;
in
pkgs.runCommand "desktop-apps"
  {
    nativeBuildInputs = [
      pkgs.gnugrep
      pkgs.coreutils
      pkgs.gnused
    ];
    passAsFile = [
      "evalFailures"
      "droppedPatterns"
    ];
    evalFailures = lib.concatMapStrings (f: "${f}\n") (
      evalFailures
      ++ themeFailures
      ++ lib.optional (
        realPacketTracer.name != "CiscoPacketTracer_920_Ubuntu_64bit.deb"
      ) "Packet Tracer asks for ${realPacketTracer.name}"
      ++ lib.optional (
        (realPacketTracer.outputHash or "") != "sha256-vAr2GLLZC164n7FGFi70WE8IvsdP1j7V6nCouh+dkB0="
      ) "Packet Tracer's hash changed: ${realPacketTracer.outputHash or "none"}"
    );
    inherit droppedPatterns;
    inherit profile handyLaunch;
    # Thunar's thumbnails: the tumbler that the desktop runs.
    inherit (pkgs) tumbler;
    # The Sway config as generated, which the bindings and the login layout
    # read, and the one place that names the apps by their .desktop id.
    swayConfig = hm.xdg.configFile."sway/config".source;
    closureStorePaths = "${closure}/store-paths";
    closureRegistration = "${closure}/registration";
    systemToplevel = "${config.system.build.toplevel}";
    appLines = lib.concatMapStrings (a: "${appLine a}\n") apps;
    webappFiles = lib.concatStringsSep " " webapps;
    droppedWebappFiles = lib.concatStringsSep " " droppedWebapps;
  }
  ''
    failed=0
    fail() { printf 'FAIL: %s\n' "$*"; failed=1; }

    # --- what the evaluation found
    while IFS= read -r line; do
      [ -n "$line" ] && fail "$line"
    done < "$evalFailuresPath"

    # --- WebP thumbnails in Thunar: nixpkgs' tumbler brings the loader itself,
    # so the module adds none.
    grep -q 'webp-pixbuf-loader' "$tumbler/lib/tumbler-1/tumblerd" ||
      fail "tumbler no longer brings a WebP loader: Thunar draws no WebP thumbnails"

    # --- every app resolves on PATH or as a .desktop file
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      eval "set -- $line"
      app=$1; shift
      for item in "$@"; do
        case $item in
          bin:*)     f="$profile/bin/''${item#bin:}";;
          desktop:*) f="$profile/share/applications/''${item#desktop:}.desktop";;
        esac
        if [ ! -e "$f" ]; then
          fail "$app: $item not found"
        else
          case $item in bin:*) [ -x "$f" ] || fail "$app: $item is not executable";; esac
        fi
      done
    done < <(printf '%s' "$appLines")

    # --- the apps the Sway config starts by `gtk-launch ID` (the bindings and,
    # through $browser and the like, the login layout): gtk-launch is on the
    # session's PATH, and each ID is a .desktop file of the profile. A bare
    # `gtk-launch` that is not installed, or an id the package does not use
    # (obsidian's is md.obsidian.Obsidian), is a key that does nothing.
    [ -x "$profile/bin/gtk-launch" ] || fail "sway: gtk-launch is not on the session's PATH, so the bindings that start an app by its .desktop id do nothing"
    ids=$(grep -v '^ *#' "$swayConfig" | grep -oE 'gtk-launch +[A-Za-z0-9_.+-]+' | awk '{print $2}' | sort -u)
    [ "$(printf '%s\n' "$ids" | wc -l)" -ge 7 ] || fail "sway: fewer than seven gtk-launch calls found in the Sway config: $ids"
    for id in $ids; do
      [ -e "$profile/share/applications/$id.desktop" ] || fail "sway: gtk-launch $id: there is no $id.desktop in the profile"
    done

    # The login layout finds a window by its exact app_id, which is what
    # `swaymsg -t get_tree` reports, and for Obsidian that is the Flatpak-style
    # md.obsidian.Obsidian. Plain `obsidian` never matches: the layout waits 30
    # seconds, gives up, and never places the window.
    grep -qE '^set +[$]layout-notes +3 +md[.]obsidian[.]Obsidian +' "$swayConfig" || fail "sway: the notes row of the login layout does not name Obsidian by its app_id md.obsidian.Obsidian, so the layout never finds its window"

    # Handy's launcher pins the iGPU through Mesa's EGL vendor file and RADV's
    # ICD file, and names no GPU by cardN (the numbers can swap between boots).
    # The script is read here, in the build, and not at evaluation.
    script=$handyLaunch/bin/handy-launch
    ! grep -Eq 'card[0-9]' "$script" || fail "handy-launch names a GPU by cardN"
    grep -q '50_mesa[.]json' "$script" || fail "handy-launch does not pin the EGL vendor to Mesa"
    grep -q 'radeon_icd[.]x86_64[.]json' "$script" || fail "handy-launch does not pin Vulkan to RADV"

    # NixOS's offload command is prime-run, and the hardware module has it on
    # huginn (the one in this profile). This module must not add a second one,
    # which would collide with it: a host with the desktop alone has none (see
    # evalFailures).
    [ -e "$profile/bin/prime-run" ] || fail "huginn has no prime-run: the hardware module's offload command is missing"

    for w in $webappFiles; do
      [ -e "$profile/share/applications/$w.desktop" ] || fail "webapp: $w.desktop not found"
    done
    for w in $droppedWebappFiles; do
      [ ! -e "$profile/share/applications/$w.desktop" ] || fail "webapp: $w.desktop exists, but that web app is dropped"
    done

    # --- the matcher for the dropped apps, tried on made-up store paths first
    # so that a wrong pattern cannot pass by finding nothing
    names() { sed 's|^/nix/store/[a-z0-9]\{32\}-||' "$1"; }
    hits() {
      # $1: file of store paths. Prints "label name" for each dropped app found.
      names "$1" > names.txt
      while IFS=$'\t' read -r label name; do
        [ -n "$label" ] || continue
        if grep -Eq "^$name(-[A-Za-z][A-Za-z0-9_]*)*-[0-9]" names.txt; then
          printf '%s\n' "$label ($name)"
        fi
      done < "$droppedPatternsPath"
    }
    : > probe-paths
    while IFS=$'\t' read -r label name; do
      [ -n "$label" ] || continue
      printf '/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-%s-1.2.3\n' "$name" >> probe-paths
    done < "$droppedPatternsPath"
    printf '/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-foot-terminfo-1.2.3-man\n' >> probe-paths
    expected=$(wc -l < "$droppedPatternsPath")
    found=$(hits probe-paths | wc -l)
    [ "$found" -ge "$expected" ] || fail "the dropped-app matcher found $found of $expected made-up paths"
    : > clean-paths
    printf '/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-footprint-1.0\n/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-tmuxinator-1.0\n/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-chromium-codecs-x\n' >> clean-paths
    [ -z "$(hits clean-paths | grep -v '^$' || true)" ] || fail "the dropped-app matcher flags names that only start alike: $(hits clean-paths)"

    # --- the system's closure, which must be a real one
    names "$closureStorePaths" > closure-names.txt
    for must in ghostty helium obsidian steam nvidia-x11; do
      grep -Eq "^$must(-[A-Za-z][A-Za-z0-9_]*)*-[0-9]" closure-names.txt || fail "closure: $must is not in the system's closure"
    done
    for h in $(hits "$closureStorePaths" | tr ' ' '_'); do
      # Flatpak's library comes with xdg-desktop-portal; the walk below
      # decides whether anything else brings it.
      case "$h" in Flatpak_*) continue ;; esac
      fail "closure: dropped app $h is in the system's closure"
    done
    # The paths reached from $2 in the reference graph $1 (closureInfo's
    # registration: path, deriver, count, references) without passing
    # through xdg-desktop-portal itself (its -wlr and -gtk backends are
    # walked), that are a flatpak package.
    flatpakElsewhere() {
      awk -v root="$2" '
        { line[NR] = $0 }
        END {
          i = 1
          while (i <= NR) {
            p = line[i]; n = line[i + 2] + 0
            for (j = 1; j <= n; j++) refs[p] = refs[p] " " line[i + 2 + j]
            i += 3 + n
          }
          q[1] = root; head = 1; tail = 1; seen[root] = 1
          while (head <= tail) {
            p = q[head++]
            if (p ~ /-xdg-desktop-portal-[0-9][^\/]*$/) continue
            if (p ~ /-flatpak-[0-9][^\/]*$/) { print p; continue }
            m = split(refs[p], r, " ")
            for (k = 1; k <= m; k++) if (!(r[k] in seen)) { seen[r[k]] = 1; q[++tail] = r[k] }
          }
        }' "$1"
    }
    # The walk, tried on a made-up graph first: Flatpak behind the portal is
    # allowed, Flatpak behind anything else is found.
    s=/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
    printf '%s\n' "$s-top" "" 2 "$s-xdg-desktop-portal-1.22.1" "$s-other-1.0" \
      "$s-xdg-desktop-portal-1.22.1" "" 1 "$s-flatpak-1.18.4" \
      "$s-other-1.0" "" 0 \
      "$s-flatpak-1.18.4" "" 0 > graph-portal
    [ -z "$(flatpakElsewhere graph-portal "$s-top")" ] || fail "the Flatpak walk flags Flatpak behind xdg-desktop-portal"
    printf '%s\n' "$s-top" "" 2 "$s-xdg-desktop-portal-1.22.1" "$s-other-1.0" \
      "$s-xdg-desktop-portal-1.22.1" "" 0 \
      "$s-other-1.0" "" 1 "$s-flatpak-1.18.4" \
      "$s-flatpak-1.18.4" "" 0 > graph-other
    [ -n "$(flatpakElsewhere graph-other "$s-top")" ] || fail "the Flatpak walk misses Flatpak behind another package"
    elsewhere=$(flatpakElsewhere "$closureRegistration" "$systemToplevel")
    [ -z "$elsewhere" ] || fail "closure: Flatpak is reached other than through xdg-desktop-portal: $elsewhere"
    [ ! -e "$systemToplevel/sw/bin/flatpak" ] || fail "closure: the flatpak command is on the system's PATH"
    for w in $droppedWebappFiles; do
      ! grep -q "^$w" closure-names.txt || fail "closure: $w is in the system's closure"
    done
    # One rbw. An rbw of another version refuses the agent that runs and starts
    # its own, with the vault locked, so a command that brings nixpkgs' rbw
    # beside the user's breaks both.
    rbws=$(grep -E '^rbw(-ng)?-[0-9][0-9.]*$' closure-names.txt || true)
    [ "$(printf '%s\n' "$rbws" | grep -c .)" -eq 1 ] || fail "closure: not exactly one rbw: $(printf '%s' "$rbws" | tr '\n' ' ')"
    # Widevine is off by default (ravnix.apps.widevine): this host's closure is
    # the default one.
    ! grep -q '^widevine-cdm-' closure-names.txt || fail "closure: widevine-cdm is in the closure of a host that did not ask for it"

    if [ "$failed" = 0 ]; then
      echo "all apps resolve; no dropped app in $(wc -l < "$closureStorePaths") store paths"
      touch $out
    else
      exit 1
    fi
  ''
