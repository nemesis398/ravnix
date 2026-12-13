# The graphical applications of the laptop (modules/desktop/apps.nix and
# webapps.nix): the values in them that are the user's own. A self-hosted
# service is a web app only when the user says where it runs, and the
# userstyles repository is the user's own, so neither has a default that
# could pass for a real one.
{ lib, ... }:
let
  inherit (lib) mkOption types;
  ravnix = import ./types.nix { inherit lib; };

  # The address of a web app goes into the Exec line of a launcher, where a
  # double quote, a backslash, a dollar sign and a backtick would need escapes
  # inside quotes. An address that holds one writes it percent-encoded.
  webappUrl = types.strMatching "https?://[^[:space:]\"\\`$]+" // {
    description = "http or https URL without a quote, backslash, dollar sign or backtick";
  };

  # The values of bitwarden-menu's config.ini (modules/desktop/bitwarden-menu.nix)
  # go through Python's configparser, which reads a line break as a new key, a
  # section header or a continuation, and a percent sign as interpolation. So
  # neither, nor a space, may be in them.
  iniValue = re: description: types.strMatching re // { inherit description; };

  # A folder below the home directory, without `.` and `..`. A `~` in front is
  # refused, because nothing here would turn it into the home directory.
  homeFolder =
    types.addCheck (types.strMatching "[^/~[:cntrl:]][^/[:cntrl:]]*(/[^/[:cntrl:]]+)*") (
      folder: !lib.any (part: part == "." || part == "..") (lib.splitString "/" folder)
    )
    // {
      description = "folder below the home directory, `name/name` without a leading `~`, a leading or trailing slash or a `.` or `..` component";
    };

  # The web apps whose address is the user's. Claude and Apple Music are on
  # the public internet and need no option. There is none for the password
  # vault: the browser extension and bitwarden-menu are its clients.
  selfHosted = {
    mealie = "recipes";
    nextcloud = "cloud";
    openwebui = "ai";
  };
in
{
  options.ravnix.apps = {
    packetTracer = mkOption {
      type = types.bool;
      default = false;
      example = true;
      description = ''
        Install Cisco Packet Tracer. Cisco's download needs a login, so no
        build can fetch it, and a host that asks for it stops with a message
        until the file is in the Nix store. That is why it is off unless you
        say so. The one step is in the header of `modules/desktop/apps.nix`:
        download `CiscoPacketTracer_901_Ubuntu_64bit.deb` from the Networking
        Academy and run `nix-store --add-fixed sha256` on it, on the machine
        that builds the host.
      '';
    };

    widevine = mkOption {
      type = types.bool;
      default = false;
      example = true;
      description = ''
        Give Helium the Widevine library, so that sites with DRM play. Apple
        Music in a web app streams full tracks only under DRM; without the
        library it plays 30-second previews. The library is Google's, unfree
        and not redistributable: nixpkgs refuses it unless it is allowed, ravnix
        allows that one name only when you set this, and the built host must not
        be pushed to a binary cache other people read.
      '';
    };

    heliumLanguage = mkOption {
      type = types.nullOr (
        types.strMatching "[a-z]{2,3}(_([A-Z]{2}|[0-9]{3}))?"
        // {
          description = "language with an optional region, such as en_GB";
        }
      );
      default = null;
      example = "en_GB";
      description = ''
        The language of Helium's interface, for Helium alone. Chromium takes
        its date and time format from this language and never from `LC_TIME`:
        `en_GB` gives 13/12/2026 and a 24-hour clock, `en_US` 12/13/2026 and
        AM and PM. It knows no other English, and none of the two writes
        2026-12-13 (`heliumIsoDates` does). ravnix sets the variable
        `LANGUAGE` in Helium's wrapper, so every way to start the browser gets
        it, and so does a program that Helium itself starts. Null leaves the
        language of the session.
      '';
    };

    heliumIsoDates = mkOption {
      type = types.bool;
      default = false;
      example = true;
      description = ''
        Let web pages in Helium write 2026-12-13 and 15:04 where they leave the
        format to the browser, through a small extension that Helium loads at
        every start (`packages/helium-iso-dates`). It needs an English
        interface (`heliumLanguage`) and leaves any other alone. A page that
        names a language, even the browser's own, or writes its dates itself
        keeps its format, and so do the browser's own date fields: those stay
        dd/mm/yyyy (mm/dd/yyyy in `en_US`).
      '';
    };

    onlyofficeTemplates = mkOption {
      type = types.nullOr homeFolder;
      default = null;
      example = "Nextcloud/Templates";
      description = ''
        The folder of your home directory with your own templates for
        ONLYOFFICE: documents, spreadsheets, presentations and PDF files. The
        start page shows each one below "Create new", without hidden files
        and files of other kinds, and opens it as a new document, so the
        template itself stays as it is. The folder is yours: ravnix only
        links to it (from `~/.local/share/onlyoffice/desktopeditors/templates`,
        which must not be a folder of its own), and a file you put there shows
        after the next start of ONLYOFFICE. Without the folder, or with null,
        the start page shows no row.
      '';
    };

    onlyofficeFonts = mkOption {
      type = types.listOf types.package;
      default = [ ];
      example = lib.literalExpression "[ pkgs.libre-baskerville ]";
      description = ''
        Packages with fonts for your documents in ONLYOFFICE. It does not see
        the fonts of the system, and a document whose font is missing is shown
        in another one. A font that is not in nixpkgs can lie as a file in
        `~/.local/share/fonts`; ONLYOFFICE reads files there, but no links.
      '';
    };

    userstylesUrl = mkOption {
      type = types.nullOr ravnix.url;
      default = null;
      example = "https://github.com/alice-example/catppuccin-userstyles";
      description = ''
        The web address of your own Catppuccin userstyles repository, the
        styles for the sites the official collection does not cover. Helium
        gets a managed bookmark to it, beside one to the official collection,
        for the step that installs the styles into Stylus (the header of
        `modules/desktop/apps.nix` says why that step cannot be declarative).
        Null when you have no repository of your own.
      '';
    };

    userstylesImport = mkOption {
      type = types.nullOr types.path;
      default = null;
      example = lib.literalExpression ''
        pkgs.fetchurl {
          url = "https://github.com/catppuccin/userstyles/releases/download/all-userstyles-export/import.json";
          hash = "sha256-...";
        }
      '';
      description = ''
        The `import.json` of the official Catppuccin userstyles (the release
        asset of github.com/catppuccin/userstyles), as a file in the Nix store.
        ravnix presets it to Mocha and your accent
        (`lib/stylus-import.nix`) and puts the result at
        `~/.local/share/ravnix/stylus-import.json`, so Stylus takes all styles
        in one step: Manage, Backup, Import. ravnix pins no copy of the file:
        a `fetchurl` with your own hash does. Upstream replaces the asset in
        place under the same release tag (`all-userstyles-export`), so the
        address never changes while the content does: a hash that held
        yesterday fails on a fresh machine or after a garbage collection, once
        the export has been redone. Keep your own copy of the file (in your
        private flake, `./import.json`) if you need the build to stay
        reproducible, and fetch a new one when you want newer styles.
        Null leaves the manual step of the bookmark (the header of
        `modules/desktop/apps.nix`).
      '';
    };

    bitwardenMenu = mkOption {
      description = ''
        bitwarden-menu (`bwm`), a keyboard-driven menu to your Bitwarden or
        Vaultwarden vault in fuzzel, next to the browser extension and rbw, which
        it leaves as they are. The Bitwarden desktop app is not installed, so
        this is how new items are made. It drives the official CLI, which sends
        what a current Vaultwarden asks for when it adds or edits an item (rbw's
        `add` gets HTTP 422). Off by default;
        when on, the three values must be set in me.nix (an assertion says so).
      '';
      default = { };
      type = types.submodule {
        options = {
          enable = mkOption {
            type = types.bool;
            default = false;
            example = true;
            description = "Install bwm, write its configuration and add its launcher.";
          };
          server = mkOption {
            type = types.nullOr (
              iniValue "https?://[^[:space:]%]+" "http or https URL without a space or percent sign"
            );
            default = null;
            example = "https://vault.example.org";
            description = ''
              The address of your Bitwarden or Vaultwarden server, as `bw
              config server` takes it. Null until you set it; required when
              the menu is on.
            '';
          };
          email = mkOption {
            type = types.nullOr (
              iniValue "[^@[:space:]%]+@[^@[:space:]%]+[.][^@[:space:]%]+" "mail address without a percent sign"
            );
            default = null;
            example = "alice@example.org";
            description = ''
              The mail address of your vault account. Null until you set it;
              required when the menu is on.
            '';
          };
          twoFactor = mkOption {
            type = types.nullOr (
              types.enum [
                0
                1
                3
              ]
            );
            default = null;
            example = 0;
            description = ''
              How the account's second factor is given, by bwm's number for
              it: 0 for an authenticator app (TOTP), 1 for a code by mail,
              3 for a YubiKey. Null until you set it; required when the menu
              is on. An account without two-factor login is not supported by
              this option.
            '';
          };
        };
      };
    };

    webapps = lib.mapAttrs (
      name: subdomain:
      mkOption {
        description = "The ${name} web app, a Helium window without browser chrome.";
        default = { };
        type = types.submodule {
          options.url = mkOption {
            type = types.nullOr webappUrl;
            default = null;
            example = "https://${subdomain}.example.org/";
            description = ''
              Where your ${name} runs, with the path the window opens on.
              Null installs no ${name} web app.
            '';
          };
        };
      }
    ) selfHosted;
  };
}
