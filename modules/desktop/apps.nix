# The graphical applications of huginn, and the terminal programs that control
# the laptop's own hardware. One row of the spec's "Apps on huginn" table each;
# the rows of Task 3.6 (printing and scanning, VPN, logiops and the udev rules
# of the peripherals) are not here, and the web apps are in webapps.nix.
#
#   Terminal       ghostty, and ghostty-float, the terminal that floats
#   Browser        Helium (packages/helium): default browser, PDF and image
#                  viewer; its policies install Stylus and the Bitwarden
#                  extension; its DevTools are in the theme
#                  (packages/helium-devtools-frontend); its native-messaging
#                  hosts reach Claude Code
#   Mail           Thunderbird, when ravnix.mail has an account (mail.nix)
#   Notes          Obsidian
#   Office         OnlyOffice, in the theme (onlyoffice/)
#   Passwords      the Bitwarden extension in Helium; rbw, in the common
#                  module, is the session's SSH agent; bitwarden-menu
#                  (bitwarden-menu.nix), when ravnix.apps.bitwardenMenu.enable
#                  is true, is a menu to the same vault, and the way to make
#                  new items (with `bw`; rbw's add gets HTTP 422 from
#                  Vaultwarden). The Bitwarden desktop app is not installed.
#   Dictation      Handy, pinned to the iGPU (packages/handy-launch), with its
#                  hold-to-talk driver (packages/handy-ptt) and wtype
#   Games          Steam, Prism Launcher, MangoHud, gamemode
#   Media          mpv, Blanket
#   Transfer       LocalSend, wl-mirror (presenting)
#   Study          Packet Tracer, Anki (cards sync through AnkiWeb)
#   Peripherals    Bazecor
#   Files          Thunar, with gvfs (the trash, smb:// and sftp:// locations,
#                  removable media through udisks) and tumbler (thumbnails);
#                  the default for folders; xarchiver behind its compress
#                  and extract, thunar-volman for removable media,
#                  git's state and actions, and two custom actions (a
#                  terminal here, Neovim). It replaced yazi on 2026-12-11:
#                  dragging files into the browser, Obsidian and LocalSend
#                  and working with the mouse need a graphical file manager.
#                  The internal disk the laptop keeps stays out of its side
#                  pane (hosts/laptop/hide-other-disks.nix).
#   Audio,         wiremix, bluetui, nmtui: run locally, in the floating
#   Bluetooth,     ghostty (`ghostty-float -e wiremix`), because they control
#   network        this laptop and not the server the main terminal reaches
#   Sync           the Nextcloud client
#
# Nothing here is Flatpak: the spec drops it, and it stays off.
#
# The keys that start Thunar, wiremix, bluetui and nmtui are the Sway
# configuration's (`bindsym ... exec $files`); this module makes the commands
# exist.
#
# --- Packet Tracer: one manual step ------------------------------------------
# Off unless ravnix.apps.packetTracer is true, because a host that installs it
# does not build until this is done. Cisco's download needs a login, so no
# build can fetch it. nixpkgs' cisco-packet-tracer_9 asks the Nix store for the
# file by name and hash, and stops with a message naming both when it is not
# there. On the machine that builds the host, download "Packet
# Tracer 9.2.0 for Linux (Ubuntu)" from https://www.netacad.com/resources/lab-downloads
# (a Networking Academy login), then add the file once:
#
#   nix-store --add-fixed sha256 CiscoPacketTracer_920_Ubuntu_64bit.deb
#
# The name must be exactly that, and the hash is
# sha256-vAr2GLLZC164n7FGFi70WE8IvsdP1j7V6nCouh+dkB0= (tests/desktop/apps.nix
# checks both against nixpkgs, and Cisco's .deb of 2026-12-31 has this hash).
# The version is pinned below, so that a newer default in nixpkgs, which needs
# another download, does not stop an update.
#
# --- Userstyles: one step in Stylus -------------------------------------------
# The web sites are themed by Catppuccin userstyles in Stylus (docs/style.md).
# The policy below installs Stylus into Helium. The styles cannot be declared:
# Stylus keeps them in the browser's own storage, offers no managed-storage
# schema (its manifest has no storage.managed_schema, so a policy cannot hand
# it data), and its only inputs are an import file, a sync service or an
# install click on a *.user.css address. So after the first start:
#
#   1. With ravnix.apps.userstylesImport set (the official import.json, as a
#      file in the store), ~/.local/share/ravnix/stylus-import.json is that
#      file with every flavor at Mocha and the accent of ravnix.theme.accent
#      (lib/stylus-import.nix). Import it in Stylus, Manage, Backup, Import:
#      one step, and no style's settings need opening. Without the option, open
#      the bookmarks "ravnix > Catppuccin userstyles", follow the usage page,
#      download the import.json of all userstyles, import it the same way, and
#      then set Mocha and the accent in each style's settings.
#   2. Open "ravnix > Your userstyles" (ravnix.apps.userstylesUrl in me.nix)
#      and click the install link of each style.
#
# The browser's frame needs no step: Helium loads its theme at every start
# (packages/helium-theme, `themeExtension`).
#
# --- Helium's language and dates ----------------------------------------------
# Chromium takes its date format from its interface language, never from
# LC_TIME. ravnix.apps.heliumLanguage sets that language for Helium alone, and
# ravnix.apps.heliumIsoDates makes web pages write 2026-12-13 where they leave
# the locale to the browser (packages/helium-iso-dates, whose README.md has what
# it cannot reach).
#
# --- GTK and Qt: the switch is here ------------------------------------------
# The theme module (modules/theme/gtk-qt.nix) styles GTK and Qt where
# home-manager's gtk.enable and qt.enable are on. This module installs the
# first GTK and Qt applications, so it turns both on (and the dconf service the
# GTK settings go through): the Catppuccin GTK theme, Papirus-Dark with folders
# in the accent, the Catppuccin cursor, and qt6ct with the Fusion style and
# Catppuccin's palette. tests/theme/apps.nix asserts what the theme module sets
# once the switch is on (the cursor, the accent folders, qt6ct's style and
# palette); tests/desktop/apps.nix asserts that the switch is on on a host with
# this module (gtk, qt, the qtct platform theme, the GTK theme, the icon theme in
# dconf, the dconf service). The variables that point Qt at qt6ct
# (QT_QPA_PLATFORMTHEME, with QT_PLUGIN_PATH and QML2_IMPORT_PATH) and the
# cursor's (XCURSOR_THEME, XCURSOR_SIZE) are home-manager session variables, in
# /etc/profiles/per-user/USER/etc/profile.d/hm-session-vars.sh. They reach
# systemd units, not what Sway starts, so the Sway session has to source that
# file whole before it execs Sway (Task 3.2a), and Sway's own cursor needs
# `seat * xcursor_theme` in its configuration.
#
# --- Exceptions to the style (docs/style.md, rule 9) -------------------------
# These applications cannot be made to follow it, or only partly. None was seen
# on screen yet; Task 3.7 judges them on huginn.
#   Obsidian          Electron, on purpose: it holds the vault. Its look is the
#                     vault's own setting (a community theme), which ravnix
#                     must not write into the synced vault.
#   OnlyOffice        in the theme (onlyoffice/, packages/onlyoffice): the
#                     window, the start page and the editors take the roles,
#                     the accent and the font, square and without shadows, and
#                     the editors' icons are recolored to Text and the accent.
#                     Documents, spreadsheets and PDFs open in the dark
#                     document mode: the page is Base, neutral content runs
#                     from Base to Text, and the scrollbars take the theme's
#                     neutrals; the View tab switches a kind back to light.
#                     What stays OnlyOffice's: it runs through XWayland (its
#                     bundled Qt has no Wayland plugin) and takes no qt6ct
#                     palette; a disabled control and the mask behind a dialog
#                     are alphas; the icons compiled into the binary (the tab
#                     bar's); colored content on the dark page keeps its hue
#                     with ONLYOFFICE's lightness; presentations have no dark
#                     mode, so a slide is drawn as designed; the templates on
#                     the start page are a page from ONLYOFFICE's web server,
#                     and the pictures in the AI tools' window are drawn in
#                     its own colors.
#   Steam             draws its own skin; Big Picture and the store follow Valve.
#   Packet Tracer     a Qt application with its own look (and its own Qt).
#   Bazecor           Electron, light/dark/system only. The keyboard's LEDs are
#                     the part that can follow the palette (dygma-catppuccin-leds).
#   Handy             in the theme (packages/handy/theme.nix): the palette is
#                     the roles (the accent included) in both of Handy's
#                     palettes, so its own light/dark setting changes nothing,
#                     and every corner is square. The log surface is Mantle,
#                     the scrollbar thumb a solid role, the tooltip Base with
#                     an accent frame. What stays Handy's:
#                     - motion: the 160-460 ms fades and pops, the spinner,
#                       the mascot's wave, the overlay's morph and the
#                       arming pulse of its waveform;
#                     - the shadows of menus, tooltips and dialogs;
#                     - alpha, which Tailwind or Handy builds from a color:
#                       hover:bg-logo-primary/10, the dialog scrim (bg-black/50,
#                       Crust at half alpha), the tooltip's second line
#                       (opacity-75), the overlay's arming states (opacity .35
#                       and .45), the fade of the live text into the overlay's
#                       top edge (a mask-image gradient from transparent) and
#                       the audio player's track (an inline gradient of grey
#                       at 20 % alpha);
#                     - the status washes (moss, warning and error each mixed
#                       12-14 % into the background): opaque, but not palette
#                       colors, a state tint behind a state color;
#                     - the mascot and wordmark (illustration: they take the
#                       accent as their fill but keep their shapes), the tray
#                       icon (Linux "Colored", pink), the CJK glyphs from
#                       Handy's bundled subset font (the Latin font is the
#                       theme's), and the onboarding's demo laptop and
#                       wallpaper.
#   Nextcloud client  in the theme (packages/nextcloud-client): the QML views
#                     (Activities, Search, Online status, the tray popup) take
#                     the roles and radius 0 from a patched Style.qml, and the
#                     settings window has Mantle panels with Text, radius 0 and
#                     one button look. What stays the client's: the tray and
#                     status icons, whose colors are in its images and offer no
#                     setting.
#   Blanket           libadwaita: follows the GTK theme's colors, and draws its
#                     own rounded corners (the same exception as in the theme
#                     module).
#   Prism Launcher    Qt: follows the qt6ct palette; the instance icons and the
#                     news art are the games' own.
#   LocalSend         Flutter: draws its own interface, follows only the
#                     light/dark preference.
#   nmtui             newt's own color scheme (NEWT_COLORS below maps it onto the
#                     terminal's palette, so it carries the Catppuccin colors
#                     but keeps newt's boxes). Its background is the terminal's
#                     default, Base.
#   Helium DevTools   in the theme in dark mode only; light mode stays stock.
#                     Three legacy tokens stay translucent, as the stock ones
#                     are: --color-background-opacity-50 and -80 and
#                     --app-color-strokestyle, which DevTools draws over its
#                     own Network, Performance and Profiler canvases, so an
#                     opaque value would hide the data beneath.
# Thunar and xarchiver are GTK 3 and take the GTK theme whole, with the
# square corners of gtk-qt.nix: no exception.
# Themed by catppuccin/nix in the accent: mpv. Generated from the roles:
# MangoHud, the Helium theme, Helium's DevTools, Handy's CSS, wiremix (./wiremix.nix).
# bluetui uses the terminal's palette.
{
  config,
  lib,
  options,
  pkgs,
  utils,
  ...
}:
let
  inherit (config.ravnix) apps theme;
  unfree = import ../../lib/unfree.nix { inherit lib; };

  # Read-only pkgs (nixos/modules/misc/nixpkgs/read-only.nix, as a NixOS VM
  # test node has it) declares nixpkgs.config as an option that no module may
  # define, and says so by the file that declares it. The probe asks for that
  # file and no other, as nixosModules.common does for the overlay, so a rename
  # upstream shows as the error of defining the option (tests/desktop/vm-node.nix),
  # not as unfree names that go missing quietly.
  readOnlyPkgs = lib.any (lib.hasSuffix "/misc/nixpkgs/read-only.nix") (
    map toString options.nixpkgs.config.declarations
  );
  inherit (theme) roles palette;
  user = config.ravnix.user.username;

  # Chromium extension ids, from the web store: Stylus, and the Bitwarden
  # password manager (the extension; the desktop app is not installed).
  extensions = {
    stylus = "clngdbkpkpeebahjckkjfobafhncgmne";
    bitwarden = "nngceckbapebfimnlniiiahkandclblb";
  };

  # Helium's native-messaging host: the manifest in
  # ~/.config/net.imput.helium/NativeMessagingHosts/ that lets an extension
  # start a program of the desktop. Claude Code writes none for Helium, so
  # ravnix does (tests/desktop/helium-bridges.nix). The Bitwarden desktop app
  # is not installed, so there is no bridge to it: the extension works on its
  # own, without biometric unlock through the app.
  #
  # Claude in Chrome: a home-manager link to the manifest below, whose path is
  # a wrapper that runs the claude of the user's profile. Claude Code is
  # updated twice a day (modules/workbench/claude-update.nix), and the
  # profile is the same path after every switch where a store path of one
  # build would go stale (bash.nix does the same for the shell). Claude Code
  # writes its own manifest only into the directories of the browsers it
  # knows (Chrome, Chromium, Brave, Edge, Vivaldi, Opera; checked in 2.1.325),
  # not Helium's, pointing at ~/.claude/chrome/chrome-native-host, a script it
  # rewrites at each session with the store path of the build that runs it.
  # This manifest does not use that script. Should a later Claude Code write
  # here, its write fails on the read-only link, which it only logs, and this
  # manifest stays. The native host serves a claude running on the laptop.
  # A claude elsewhere reaches Helium too, through Anthropic's relay
  # (wss://bridge.claudeusercontent.com) and the extension signed in to the
  # same claude.ai account: on 2026-12-02 a claude 2.1.319 on muninn, signed
  # in with /login, drove Helium on huginn that way, with no native host on
  # the server. A claude signed in by token (CLAUDE_CODE_OAUTH_TOKEN,
  # setup-token) gets no Chrome tools at all.
  #
  # The activation step below makes the profile and its hosts directory, 0700
  # as Helium makes them, before the link is made: home-manager would create
  # them 0755.
  nativeHostsDir = "net.imput.helium/NativeMessagingHosts";
  # PROFILE: create the profile and its hosts directory where they are
  # missing, private as Helium makes them (the Claude manifest's link would
  # otherwise create them 0755).
  heliumHosts = pkgs.writeShellScript "ravnix-helium-hosts" ''
    set -eu
    (umask 077 && ${pkgs.coreutils}/bin/mkdir -p "$1/NativeMessagingHosts")
  '';

  # The Catppuccin userstyles as one Stylus import file, Mocha and the host's
  # accent preset (lib/stylus-import.nix). Evaluated only when the user hands
  # over the official import.json (ravnix.apps.userstylesImport).
  stylusImport = pkgs.callPackage ../../lib/stylus-import.nix { } {
    src = apps.userstylesImport;
    accent = theme.accent;
  };

  # The Nextcloud client with the roles in its QML style and its settings
  # window (packages/nextcloud-client).
  nextcloudClient = pkgs.ravnix.nextcloud-client.override {
    theme = { inherit (theme) palette roles font; };
  };

  # The Nextcloud client's list of what it leaves out (R25), from
  # ravnix.nextcloud.exclude: the patterns as they are, relative to the
  # account root, which is the sync folder (~/Nextcloud). The client anchors a
  # file of this name at the sync folder, and a pattern with a `/` is matched
  # from there. The user's list replaces the client's own in the client
  # instead of adding to it, so the client's own (lock files, temporary
  # files) follows the patterns.
  nextcloudExclude = pkgs.runCommand "nextcloud-sync-exclude.lst" { } ''
    {
      cat ${
        pkgs.writeText "ravnix-nextcloud-exclude-header" ''
          # Written by ravnix from ravnix.nextcloud.exclude, which owns this
          # file. It is a link into the store, so the GUI (Settings, General,
          # Edit ignored files) cannot save it: change the option instead.
          # The patterns are relative to the account root, ~/Nextcloud. The
          # client's own list follows, because a list of the user replaces it.
        ''
      }
      printf '%s\n' ${lib.escapeShellArgs config.ravnix.nextcloud.exclude}
      echo
      cat ${nextcloudClient}/etc/Nextcloud/sync-exclude.lst
    } >$out
  '';

  # Helium's frame in the theme (packages/helium-theme): an unpacked Chromium
  # theme in the roles and the accent, which the wrapper of the Helium on the
  # PATH loads at every start (--load-extension), so there is no click at
  # helium://extensions. The headless Helium of the Chrome DevTools MCP server
  # does not load it.
  themeExtension = pkgs.ravnix.helium-theme.override {
    theme = { inherit (theme) palette roles; };
  };

  # Helium's DevTools in the theme (packages/helium-devtools-frontend): the
  # wrapper of the Helium on the PATH passes it, so helium.desktop and every
  # web app (webapps.nix runs `helium`) open DevTools in the roles and the
  # accent. The Chrome DevTools MCP server's headless Helium is
  # pkgs.ravnix.helium itself and keeps the stock DevTools.
  devtoolsFrontend = pkgs.ravnix.helium-devtools-frontend.override {
    theme = { inherit (theme) palette roles font; };
  };

  # MangoHud wants colors without the #.
  bare = lib.removePrefix "#";
in
{
  # The unfree packages of this module, allowed by name and nothing else
  # (lib/unfree.nix). steam-unwrapped is Steam's download. Packet Tracer's names
  # are allowed for a host that installs it (the .deb is its download, which
  # nixpkgs asks the store for by name), and widevine-cdm, the DRM library of
  # Helium, for a host that sets ravnix.apps.widevine: nothing unfree and not
  # redistributable is forced on every laptop. A host with a read-only pkgs (a
  # VM test node) takes no nixpkgs.config from a module; whoever hands it the
  # pkgs allows the same names, with `unfree.predicate` of lib/unfree.nix.
  nixpkgs.config = lib.mkIf (!readOnlyPkgs) {
    allowUnfreePackages = unfree.allowed apps;
  };

  # The dconf service, which home-manager's dconf settings (the GTK theme for
  # libadwaita, see the header) go through.
  programs.dconf.enable = lib.mkDefault true;

  # Handy is installed here, so ravnix-dict keeps its custom words in step
  # with the dictionary (tools/ravnix-dict, modules/common/dictionary.nix).
  ravnix.dictionary.adapters.handy = lib.mkDefault true;

  # No Flatpak at all on NixOS.
  services.flatpak.enable = lib.mkDefault false;

  environment.systemPackages = [
    (pkgs.ravnix.helium.override {
      widevineCdm = if apps.widevine then pkgs.widevine-cdm else null;
      inherit devtoolsFrontend themeExtension;
      language = apps.heliumLanguage;
      isoDatesExtension = if apps.heliumIsoDates then pkgs.ravnix.helium-iso-dates else null;
    })
    pkgs.ravnix.ghostty-float
    # Handy in the theme: its CSS is made from the host's roles and accent
    # (packages/handy/theme.nix), so another accent builds Handy again.
    (pkgs.ravnix.handy-launch.override { theme = { inherit (theme) palette roles font; }; })
    pkgs.ravnix.handy-ptt
    # The wtype of nixpkgs is 0.5, which has the fix for characters dropped in
    # long takes (tests/desktop/wtype.nix); handy-launch puts it first on PATH.
    pkgs.wtype
    pkgs.anki
    pkgs.obsidian
    # gio, for Electron's trash: Obsidian (and every Electron app) moves a
    # deleted file to the trash with `gio trash`, and without it refuses with
    # "failed to move <file> to system trash".
    pkgs.glib.bin
    pkgs.prismlauncher
    pkgs.blanket
    pkgs.wl-mirror
    pkgs.bazecor
    pkgs.wiremix
    pkgs.bluetui
    # The archive manager behind Thunar's compress and extract: GTK 3, so it
    # takes the theme, and it brings zip, 7-Zip, tar with gzip, bzip2, xz and
    # zstd, and unar, which extracts RAR.
    pkgs.xarchiver
    nextcloudClient
  ]
  # Pinned: each release is a manual download (see the header).
  ++ lib.optional apps.packetTracer (pkgs.cisco-packet-tracer_9.override { version = "9.2.0"; });

  # The link's daemon runs obsidian-cli of the Obsidian installed above, never
  # the Electron launcher beside it (modules/glue/link.nix, where the option
  # keeps a plain name so that a host without Obsidian reads no unfree package).
  # Only where the glue declares the option (ravnix.link.programs is the
  # glue's; ravnix.link.vault and the rest are not): a desktop without it has
  # no link daemon.
  ravnix.link = lib.optionalAttrs (options ? ravnix.link.programs) {
    programs.obsidian = lib.mkDefault (lib.getExe' pkgs.obsidian "obsidian-cli");
  };

  environment.sessionVariables = {
    # nixpkgs' Electron and Chromium wrappers start in native Wayland when
    # this is set (obsidian, bazecor, helium); otherwise they use
    # XWayland, with a blurred window at a fractional scale.
    NIXOS_OZONE_WL = "1";
    # nmtui's color scheme. newt names the 16 ANSI slots, which ghostty maps
    # onto Catppuccin Mocha (the theme module's palette), and it takes the name
    # `default` as well (tests/theme/nmtui.nix): the terminal's own foreground
    # and background, Text on Base. So the window is `default`, and the old
    # `black` background, which is slot 0 and so Surface1, is gone; `black`
    # stays only as the text on an accent fill, the darkest of the 16 slots
    # and the nearest to Crust. `black` is also the one wash the screen keeps,
    # Surface1: the entry field, the selected row of an unfocused list, the
    # empty part of a progress bar and the compact button. lightgray is slot 7,
    # Subtext1, the nearest slot to Text (white is slot 15, Subtext0, and
    # dimmer); gray is slot 8, Surface2; brightmagenta is slot 13, the accent.
    # The filled part of a scale is the fullscale background, so it is an
    # accent fill. The shadow is drawn in the
    # background's color, so there is none. Not seen on screen.
    NEWT_COLORS = lib.concatStringsSep " " [
      "root=lightgray,default"
      "window=lightgray,default"
      "border=brightmagenta,default"
      "title=brightmagenta,default"
      "button=black,brightmagenta"
      "actbutton=black,brightmagenta"
      "compactbutton=lightgray,black"
      "checkbox=lightgray,default"
      "actcheckbox=black,brightmagenta"
      "entry=lightgray,black"
      "disentry=gray,default"
      "label=lightgray,default"
      "listbox=lightgray,default"
      "actlistbox=black,brightmagenta"
      "sellistbox=lightgray,black"
      "actsellistbox=black,brightmagenta"
      "textbox=lightgray,default"
      "acttextbox=black,brightmagenta"
      "helpline=lightgray,default"
      "roottext=lightgray,default"
      "emptyscale=lightgray,black"
      "fullscale=black,brightmagenta"
      "shadow=default,default"
    ];
  };

  programs.steam = {
    enable = true;
    # MangoHud inside Steam's own file-system view, for `mangohud %command%`.
    # Games that should render on the RTX 4050 add `prime-run`:
    # `prime-run gamemoderun mangohud %command%`.
    extraPackages = [ pkgs.mangohud ];
  };
  programs.gamemode.enable = true;
  # The file manager (the header, "Files"). nixpkgs' module turns xfconf on,
  # where Thunar keeps its settings. gvfs gives it the trash, network
  # locations and the mounting of removable media; tumbler draws thumbnails
  # of images (WebP among them), video, PDF, EPUB and RAW photos. The plugins:
  # compress and extract in the context menu (through xarchiver, below),
  # removable media mounted and opened when plugged in (through the daemon and
  # the xfconf settings in the home part), and git's state and actions.
  programs.thunar = {
    enable = true;
    plugins = [
      pkgs.thunar-archive-plugin
      pkgs.thunar-volman
      pkgs.thunar-vcs-plugin
    ];
  };
  services.gvfs.enable = true;
  # home-manager's activation loads the dconf settings on a session bus of its
  # own, which ends with that step. `dconf` would start gvfsd there for nothing,
  # and gvfsd-fuse, left without its bus, crashed now and then. With GIO's own
  # file access it starts none. Only the activation has the variable.
  systemd.services."home-manager-${utils.escapeSystemdPath user}".environment.GIO_USE_VFS = "local";
  services.tumbler.enable = true;
  programs.localsend = {
    enable = true;
    # LocalSend finds the other devices by multicast on 53317, and receives on
    # the same port.
    openFirewall = true;
  };

  # What the terminal programs control. All three are defaults: a host that
  # configures its own stack wins.
  networking.networkmanager.enable = lib.mkDefault true;
  hardware.bluetooth.enable = lib.mkDefault true;
  services.pipewire = {
    enable = lib.mkDefault true;
    alsa.enable = lib.mkDefault true;
    pulse.enable = lib.mkDefault true;
  };
  # The Secret Service (the greeter's PAM unlocks it): the keyring of Helium and
  # of the other applications that keep a secret.
  services.gnome.gnome-keyring.enable = lib.mkDefault true;

  # Helium reads the policies of Chromium: the extensions it installs itself,
  # the bookmarks of the userstyles step (see the header), and no nag about
  # being the default browser (the MIME defaults below make it one).
  programs.chromium = {
    enable = true;
    extensions = [
      extensions.stylus
      extensions.bitwarden
    ];
    extraOpts = {
      DefaultBrowserSettingEnabled = false;
      ManagedBookmarks = [
        { toplevel_name = "ravnix"; }
        {
          name = "Catppuccin userstyles";
          url = "https://userstyles.catppuccin.com/getting-started/usage/";
        }
      ]
      ++ lib.optional (apps.userstylesUrl != null) {
        name = "Your userstyles";
        url = apps.userstylesUrl;
      };
    };
  };

  # A file opened from Thunar with a terminal program (nvim) needs a terminal
  # around it. GLib asks xdg-terminal-exec for one and otherwise knows only
  # GNOME's, so without this it stops with "Unable to find terminal required
  # for application". fuzzel names its terminal itself (fuzzel.nix).
  xdg.terminal-exec = {
    enable = true;
    settings.default = [ "com.mitchellh.ghostty.desktop" ];
  };

  home-manager.sharedModules = [
    {
      # The theme module's GTK and Qt part applies where these are on.
      gtk.enable = true;
      qt.enable = true;

      programs.ghostty = {
        enable = true;
        # Each window is its own process, as on Fedora: ghostty-float starts
        # one with a class of its own, and a shared service would ignore it.
        systemd.enable = lib.mkDefault false;
        # The prompt is starship's, and ghostty's own injection is off, so the
        # integration must not source it either.
        enableBashIntegration = false;
        # The look (fonts, colors, padding, cursor) is the theme module's; these
        # are the behavior of the Fedora terminal.
        settings = {
          # Each window its own process (see above), also without the
          # service: with ghostty's default a second `ghostty` hands its
          # window to the one that runs, which drops its command line and
          # its environment (`env NO_MUX=1`, `-e`), and opened no window at
          # all in tests/glue/reconnect.nix.
          gtk-single-instance = false;
          term = "xterm-256color";
          shell-integration = "none";
          confirm-close-surface = false;
          copy-on-select = false;
          title = "ghostty";
          window-subtitle = "";
          keybind = [
            # sway routes these through the compositor; the same keys inside a
            # pane that is ssh'd into something and not under sway.
            "ctrl+insert=copy_to_clipboard"
            "shift+insert=paste_from_clipboard"
            # Shift+Enter inserts a newline in Claude Code, also in herdr: ESC
            # then CR, the sequence both apps read as Alt+Enter.
            "shift+enter=text:\\x1b\\r"
            # Ghostty's default makes Ctrl+Enter toggle fullscreen.
            "ctrl+enter=unbind"
          ];
        };
      };

      programs.mpv.enable = true;
      catppuccin.mpv.enable = true;

      # Thunar's custom actions. Its own example calls exo-open, which is
      # not installed, and Thunar copies that example into the home at its
      # first start, so this file replaces it (force). An action edited in
      # Thunar's dialog lasts until the next switch. The terminal is the
      # local one with the auto-attach off (NO_MUX), as $mod+Alt+Return
      # opens it: a folder of the laptop is opened on the laptop.
      xdg.configFile."Thunar/uca.xml" = {
        force = true;
        text = ''
          <?xml version="1.0" encoding="UTF-8"?>
          <actions>
          <action>
          	<icon>utilities-terminal</icon>
          	<name>Open Terminal Here</name>
          	<submenu></submenu>
          	<unique-id>ravnix-terminal-here</unique-id>
          	<command>env NO_MUX=1 ghostty --working-directory=%f</command>
          	<description>A local terminal in this folder</description>
          	<range></range>
          	<patterns>*</patterns>
          	<directories/>
          </action>
          <action>
          	<icon>nvim</icon>
          	<name>Open in Neovim</name>
          	<submenu></submenu>
          	<unique-id>ravnix-neovim</unique-id>
          	<command>ghostty -e nvim %F</command>
          	<description>The selected files in Neovim, in a local terminal</description>
          	<range></range>
          	<patterns>*</patterns>
          	<text-files/>
          </action>
          </actions>
        '';
      };

      # Removable media: Thunar hands a plugged-in device to thunar-volman,
      # which mounts drives and media and opens them in a window. Running
      # programs from a medium (autorun, autoopen) stays off.
      xfconf.settings = {
        thunar."misc-volume-management" = true;
        thunar-volman = {
          "automount-drives/enabled" = true;
          "automount-media/enabled" = true;
          "autobrowse/enabled" = true;
        };
      };

      # Thunar sees a plugged-in device only while it runs, so it runs from
      # the login on, with no window: the daemon of its own unit, here part
      # of sway-session.target, which a logout stops (the session-units
      # check). A window opened later is the daemon's, and opens at once.
      systemd.user.services.thunar = {
        Unit = {
          Description = "Thunar, without a window, for removable media";
          PartOf = [
            "graphical-session.target"
            "sway-session.target"
          ];
          After = [ "graphical-session.target" ];
        };
        Service = {
          Type = "dbus";
          BusName = "org.xfce.FileManager";
          ExecStart = "${lib.getExe' config.programs.thunar.finalPackage "thunar"} --daemon";
          KillMode = "process";
          Restart = "on-failure";
          RestartSec = 2;
        };
        Install.WantedBy = [ "sway-session.target" ];
      };

      # Fedora's MangoHud.conf, from the roles. Two changes from there: the
      # background is fully opaque (the style design, 2026-11-07), and the
      # engine and Wine labels are Subtext1 where Fedora had Red, because warm
      # hues are for warnings and errors and nothing else (docs/style.md,
      # rule 4). The per-metric colors carry a meaning of their own (GPU
      # green, CPU blue, RAM pink, the FPS gradient red to green), and the
      # frame-time graph is the accent. It is switched on per title in Steam:
      # `gamemoderun mangohud %command%`.
      programs.mangohud = {
        enable = true;
        settings = {
          legacy_layout = false;
          round_corners = 0;
          background_alpha = 1;
          background_color = bare roles.canvas;
          table_columns = 3;
          font_size = 24;
          text_color = bare roles.text;
          text_outline_color = bare roles.wash;
          gpu_text = "GPU";
          gpu_stats = true;
          gpu_temp = true;
          gpu_color = bare palette.green;
          gpu_load_change = true;
          gpu_load_color = [
            (bare roles.text)
            (bare palette.peach)
            (bare palette.red)
          ];
          cpu_text = "CPU";
          cpu_stats = true;
          cpu_temp = true;
          cpu_color = bare palette.blue;
          cpu_load_change = true;
          cpu_load_color = [
            (bare roles.text)
            (bare palette.peach)
            (bare palette.red)
          ];
          ram = true;
          ram_color = bare palette.pink;
          engine_color = bare roles.label;
          fps = true;
          fps_color_change = [
            (bare palette.red)
            (bare palette.yellow)
            (bare palette.green)
          ];
          wine = true;
          wine_color = bare roles.label;
          winesync = true;
          frame_timing = true;
          frametime_color = bare roles.accent;
          arch = true;
          fps_limit_method = "early";
          toggle_fps_limit = "Shift_L+F1";
        };
      };

      # Nextcloud's sync client starts with the session, in the tray.
      services.nextcloud-client = {
        enable = true;
        package = nextcloudClient;
        startInBackground = true;
      };

      # The exclude list of the client; with no ravnix.nextcloud the client
      # keeps its own.
      xdg.configFile."Nextcloud/sync-exclude.lst" = lib.mkIf (config.ravnix.nextcloud != null) {
        source = nextcloudExclude;
      };

      # The userstyles for Stylus, Mocha and the accent preset, to import in
      # one step (the header, "Userstyles"). Only where the user gave the file.
      xdg.dataFile."ravnix/stylus-import.json" = lib.mkIf (apps.userstylesImport != null) {
        source = stylusImport;
      };

      # Helium opens web pages, PDFs and images; mpv opens video; Thunar opens
      # folders ("Show in folder" in the browser, a folder link in a note). A
      # MIME type without an entry here is opened by the first application
      # that claims it.
      xdg.mimeApps = {
        enable = true;
        defaultApplications =
          lib.genAttrs [
            "x-scheme-handler/http"
            "x-scheme-handler/https"
            "x-scheme-handler/about"
            "x-scheme-handler/unknown"
            "text/html"
            "application/xhtml+xml"
            "application/pdf"
            "image/png"
            "image/jpeg"
            "image/gif"
            "image/webp"
            "image/svg+xml"
          ] (_: [ "helium.desktop" ])
          // lib.genAttrs [
            "video/mp4"
            "video/x-matroska"
            "video/webm"
            "video/quicktime"
            "video/x-msvideo"
            "video/mpeg"
          ] (_: [ "mpv.desktop" ])
          // {
            "inode/directory" = [ "thunar.desktop" ];
          };
      };
    }

    # Helium's native-messaging hosts (see nativeHostsDir above).
    (
      { config, lib, ... }:
      let
        claudeOn = config.programs.claude-code.enable && config.programs.claude-code.package != null;
        # Helium passes the extension's origin as an argument; Claude Code's
        # own script passes nothing, and neither does this one.
        claudeHost = pkgs.writeShellScript "claude-chrome-native-host" ''
          exec ${lib.escapeShellArg "${config.home.profileDirectory}/bin/claude"} --chrome-native-host
        '';
      in
      {
        # Before linkGeneration, so the Claude manifest's link finds the
        # directories private. A failure only warns: the activation runs
        # under set -e, and a browser bridge is not worth the rest of the
        # home (the desktop's whole configuration comes after this step).
        home.activation.ravnixHeliumHosts = lib.mkIf claudeOn (
          lib.hm.dag.entryBetween [ "linkGeneration" ] [ "writeBoundary" ] ''
            run ${heliumHosts} ${lib.escapeShellArg "${config.xdg.configHome}/net.imput.helium"} \
              || warnEcho "Helium's native-messaging hosts directory was not made; Claude in Chrome may not reach the desktop."
          ''
        );

        xdg.configFile."${nativeHostsDir}/com.anthropic.claude_code_browser_extension.json" =
          lib.mkIf claudeOn
            {
              # The file is ravnix's: one left there by hand is replaced, where
              # home-manager would otherwise stop the whole activation.
              force = true;
              text = builtins.toJSON {
                name = "com.anthropic.claude_code_browser_extension";
                description = "Claude Code Browser Extension Native Host";
                path = "${claudeHost}";
                type = "stdio";
                allowed_origins = [ "chrome-extension://fcoeoabgfenejglbffodgkkbkcdhcgfn/" ];
              };
            };
      }
    )
  ];
}
