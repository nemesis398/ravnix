# skrá, the web interface for CUPS, as the user's own units: a socket on
# 127.0.0.1:7631, a service that the first request starts, the configuration,
# and a launcher that opens the page in a window of its own. The program is
# packages/skra; the units are dist/skra.socket and dist/skra.service of its
# repository, with the binary from the store instead of ~/.local/bin.
#
# Nothing runs while the page is closed: only the socket is wanted, and the
# service has no [Install] section. The service exits after skrá's idle_exit
# (five minutes by default, and only when systemd started it) and the socket
# starts it again. MemoryMax=1G, Restart=on-failure and NoNewPrivileges are
# the units' own. Under socket activation skrá refuses a socket that is not
# TCP on 127.0.0.1, and the module never names another address.
#
# The helper programs skrá looks up on its PATH: tesseract (German, English
# and the orientation data that turning a page upright needs), ZXingReader
# (packages/zxing-reader) and Poppler's pdftoppm and pdfinfo. The unit's PATH
# is these and then the directories the user manager's PATH holds, taken from
# environment.profiles, so journalctl and whatever else the service finds by
# name stays where it was.
#
# ~/.config/skra/config.json holds what NixOS knows and nothing else:
#
#   declared_queues     the queues of ravnix.printing.printers, which
#                       ravnix-printers.service makes (printing.nix) and which
#                       come back after a rebuild; skrá shows them read-only
#                       and refuses to remove or re-address them
#   cupsd_conf_managed  NixOS writes /etc/cups/cupsd.conf, so skrá's switch for
#                       debug logging, which edits that file, is off
#
#   paperless           the address and the token file of
#                       ravnix.printing.skra.paperless. The token itself is in
#                       that file only, which the user makes: skrá exits at
#                       its start while the file is missing, empty or open to
#                       others, and says so in its journal
#   scan_folders        ravnix.printing.skra.scanFolders
#   folder_roots        ravnix.printing.skra.folderRoots; an empty list is
#                       written as one and turns skrá's folder picker off
#   asn_range           ravnix.printing.skra.asnRange
#   asn_elsewhere       ravnix.printing.skra.asnElsewhere, only when true
#   title_ai            ravnix.printing.skra.titleAi; its token file follows
#                       the rules of the Paperless one
#
# Each key from paperless on is left out while its option is unset: skrá
# refuses an empty scan_folders, without scan_folders and folder_roots it has
# defaults of its own, and a skrá older than a key refuses the file that names
# it.
#
# The presets for scans and prints are the user's: skrá writes
# ~/.config/skra/presets.json itself at its first start and on every change on
# its Settings tab, and NixOS leaves that file alone.
#
# listen, cups_socket, user, state_dir and idle_exit stay at skrá's defaults:
# the socket unit decides the address, CUPS is at /run/cups/cups.sock, and the
# user and the state directory come from the user manager's environment.
#
# The rights it needs, and where they come from on this system:
#   - CUPS admin over /run/cups/cups.sock. skrá sends `Authorization: PeerCred
#     USER`; NixOS writes `SystemGroup root wheel lpadmin` into
#     cups-files.conf (nixos/modules/services/printing/cupsd.nix), and the
#     account is in wheel (modules/common/nixos.nix). The unit needs nothing
#     added.
#   - The CUPS log is `journalctl -u cups.service`. systemd gives the system
#     journal's read ACL to wheel and adm, so the same group is enough;
#     tests/desktop/skra.nix reads it as the user in a VM.
#
# Launcher: `skra` opens the page in a Helium app window like the web apps
# (webapps.nix), by gtk-launch or the launcher menu. It is no webapp-NAME entry
# because that set is the sites the user chooses (tests/desktop/webapps.nix).
# Opening the page is the first request, which starts the service.
#
# Style exception (docs/style.md, rule 9): the page follows the style's shape,
# with square corners, JetBrainsMono Nerd Font and no animation, but its
# Catppuccin Mocha palette and mauve accent are hard-coded in the program's
# stylesheet. ravnix.theme's flavor and accent do not reach it, and cannot
# without a patch to the program or a theme setting upstream.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.ravnix.printing;
  package = pkgs.ravnix.skra;
  appId = import ../../lib/webapp-app-id.nix { inherit lib; };
  url = "http://127.0.0.1:7631/";

  helpers = [
    # osd is no language: it is the data of --psm 0, which turns pages.
    (pkgs.tesseract.override {
      enableLanguages = [
        "eng"
        "deu"
        "osd"
      ];
    })
    pkgs.poppler-utils
    pkgs.ravnix.zxing-reader
  ];
  # A unit expands no $HOME or $USER, but has specifiers for them.
  profileDir =
    profile:
    lib.replaceStrings [ "$HOME" "$USER" "\${XDG_STATE_HOME}" ] [ "%h" "%u" "%S" ] profile + "/bin";
  path = lib.concatStringsSep ":" (
    [
      (lib.makeBinPath helpers)
      "/run/wrappers/bin"
    ]
    ++ map profileDir config.environment.profiles
  );
in
{
  config = lib.mkIf cfg.skra.enable {
    environment.systemPackages = [
      (pkgs.makeDesktopItem {
        name = "skra";
        desktopName = "skrá";
        genericName = "Printing";
        comment = "Printers, ink levels, the queue and the CUPS log";
        exec = "helium --app=${url}";
        icon = "printer";
        terminal = false;
        startupNotify = true;
        startupWMClass = appId url;
        categories = [
          "Office"
          "Settings"
        ];
        keywords = [
          "skra"
          "skrá"
          "print"
          "printer"
          "drucker"
          "drucken"
          "cups"
          "ink"
          "tinte"
        ];
      })
    ];

    home-manager.sharedModules = [
      {
        xdg.configFile."skra/config.json".text = builtins.toJSON (
          {
            declared_queues = lib.attrNames cfg.printers;
            cupsd_conf_managed = true;
          }
          // lib.optionalAttrs (cfg.skra.paperless != null) {
            paperless = {
              inherit (cfg.skra.paperless) url;
              token_file = cfg.skra.paperless.tokenFile;
            };
          }
          // lib.optionalAttrs (cfg.skra.scanFolders != [ ]) {
            scan_folders = map (folder: { inherit (folder) name path; }) cfg.skra.scanFolders;
          }
          // lib.optionalAttrs (cfg.skra.folderRoots != null) {
            folder_roots = map (folder: { inherit (folder) name path; }) cfg.skra.folderRoots;
          }
          // lib.optionalAttrs (cfg.skra.asnRange != null) {
            asn_range = lib.filterAttrs (_: number: number != null) {
              inherit (cfg.skra.asnRange) from to printed;
            };
          }
          // lib.optionalAttrs cfg.skra.asnElsewhere { asn_elsewhere = true; }
          // lib.optionalAttrs (cfg.skra.titleAi != null) {
            title_ai = {
              inherit (cfg.skra.titleAi) url model;
            }
            // lib.optionalAttrs (cfg.skra.titleAi.tokenFile != null) {
              token_file = cfg.skra.titleAi.tokenFile;
            };
          }
        );

        systemd.user.sockets.skra = {
          Unit.Description = "skrá print service socket";
          Socket.ListenStream = "127.0.0.1:7631";
          Install.WantedBy = [ "sockets.target" ];
        };

        systemd.user.services.skra = {
          Unit = {
            Description = "skrá print service";
            Requires = [ "skra.socket" ];
            After = [ "skra.socket" ];
          };
          # No Install: the first request to the socket starts it.
          Service = {
            Type = "simple";
            ExecStart = lib.getExe package;
            Environment = [ "PATH=${path}" ];
            # Idle it stays under 50 MB. The helper programs that read a page
            # run in the service's cgroup and count too: an A3 page in color at
            # 600 dpi took 665 MB at its peak, measured on 2026-12-22. The limit
            # is the one of dist/.
            MemoryMax = "1G";
            Restart = "on-failure";
            NoNewPrivileges = true;
          };
        };
      }
    ];
  };
}
