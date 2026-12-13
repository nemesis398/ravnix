# The personal values behind printing and the VPNs: the printers a user has,
# the NetBird management server, the NordVPN account's Bitwarden items and
# country, and the home VPN gateway. They are read by modules/desktop/
# printing.nix and vpn.nix and by the nord and vpn-home commands those build;
# ravnix itself sets none of them, and none has a default that could pass for
# a real value. templates/default/me.nix lists every option with a comment.
#
# A Bitwarden item is only ever named here, by its name or its id; rbw reads
# the secret at the moment a command needs it, and no value reaches a file or
# the Nix store. The one exception is the Paperless token: skrá's service runs
# with nobody there to unlock Bitwarden, so it reads a file that you make with
# mode 0600, and only the path of that file is named here.
{ lib, config, ... }:
let
  inherit (lib) mkOption types;
  ravnix = import ./types.nix { inherit lib; };

  # A CUPS device URI as `lpinfo -v` prints it: a scheme CUPS has a backend
  # for, then the rest with no white space (a space in a printer's name is
  # written %20 in the URI). `dnssd://` and `ipp://NAME._ipp._tcp.local/`
  # name a printer by its DNS-SD service, which survives a change of its
  # address. No `@` is allowed before the first `/` after the scheme, which is
  # where a user name and password would go: the URI lands in the Nix store and
  # in the journal, and neither is a place for a credential.
  printerUri =
    types.strMatching "(ipp|ipps|dnssd|socket|lpd|http|https|usb)://[^@/[:space:]]+(/[^[:space:]]*)?"
    // {
      description = "CUPS device URI without credentials (ipp://, ipps://, dnssd://, socket://, lpd://, http(s):// or usb://)";
    };

  # What the NetBird client takes as its management server: scheme, host and
  # an optional port, with no path.
  managementUrl =
    types.strMatching "https?://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?/?"
    // {
      description = "http or https URL of a host, with an optional port and no path";
    };

  printer = types.submodule {
    options = {
      uri = mkOption {
        type = printerUri;
        example = "ipp://printer.example.org/ipp/print";
        description = ''
          Where CUPS reaches the printer: the URI `lpinfo -v` shows for it
          while it is on the network, or `lpstat -v` on a machine that has
          its queue. No user name or password: the URI is written into the
          Nix store and the journal.

          A DNS-SD URI (`dnssd://` or `ipp://NAME._ipp._tcp.local/`) should
          carry the printer's `?uuid=`, which `lpinfo -v` shows for a printer
          that announces one: CUPS then refuses an answer from another device.
          Without it, whatever answers that service name on the network the
          laptop is on gets a queue made from its attributes, and the queue
          keeps the driver it was made with. A printer announced by ipp-usb
          shows no uuid until it is plugged in; `avahi-browse -rt _ipp._tcp`
          then lists its `UUID=` in the TXT record.
        '';
      };

      model = mkOption {
        type = types.nonEmptyStr;
        default = "everywhere";
        example = "everywhere";
        description = ''
          The `lpadmin -m` argument that picks the driver. `everywhere` asks
          the printer itself (IPP Everywhere, also called driverless), which
          every printer from the last decade answers and needs no package;
          `lpinfo -m` lists the others.
        '';
      };
    };
  };

  # A path skrá reads or writes as the user: absolute, or under the home with a
  # leading ~/, which skrá expands itself. Never in the Nix store, which every
  # user of the machine reads: that is what a Nix path literal, or a secret
  # made with writeText, would turn into.
  skraPath = types.addCheck (types.strMatching "(~/|/)[^[:space:]]([^\n]*[^[:space:]])?") (
    path: !lib.hasPrefix builtins.storeDir path
  ) // {
    description = "absolute path or one that starts with ~/, as a string, outside the Nix store";
  };

  skraPaperless = types.submodule {
    options = {
      url = mkOption {
        # A host and an optional port, over https because the API token travels
        # to it. skrá (internal/config) takes a little more, such as an IPv6
        # address; whatever passes here, it takes too.
        type = types.strMatching "https://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?/?" // {
          description = "https URL of a host, with an optional port and no path";
        };
        example = "https://paperless.example.org";
        description = "The address of your Paperless-ngx, with no path behind the host.";
      };

      tokenFile = mkOption {
        type = skraPath;
        default = "~/.config/skra/paperless-token";
        example = "~/.config/skra/paperless-token";
        description = ''
          The file that holds the API token of your Paperless account (its
          profile page, *API Auth Token*). You make it once, before the first
          rebuild with this option, with mode 0600, for example from
          Bitwarden: `install -D -m 0600 /dev/null FILE && rbw get ITEM > FILE`
          (`-D` makes the folder, which a new machine does not have yet).
          skrá does not start while the file is missing, empty or open to
          others.
        '';
      };
    };
  };

  skraScanFolder = types.submodule {
    options = {
      name = mkOption {
        type = types.strMatching "[^[:space:]]([^\n]*[^[:space:]])?" // {
          description = "one line of text without white space at its ends";
        };
        example = "Scans";
        description = "The name the Scan tab shows for the folder.";
      };

      path = mkOption {
        type = skraPath;
        example = "~/Documents/Scans";
        description = ''
          The folder: an absolute path, or one that starts with `~/`. skrá
          makes it on the first save. It needs a file system with hard links.
        '';
      };
    };
  };

  nord = types.submodule {
    options = {
      countryId = mkOption {
        type = types.ints.positive;
        example = 81;
        description = ''
          Nord's id for the country the servers are chosen from (81 is
          Germany). The list is at
          `https://api.nordvpn.com/v1/servers/countries`.
        '';
      };

      tokenItem = mkOption {
        type = types.nonEmptyStr;
        example = "NordVPN - access token";
        description = ''
          The Bitwarden item, by name or id, that holds the access token
          `nord setup` uses once to fetch the account's WireGuard key. The
          token is made in the Nord account (NordVPN, Set up NordVPN
          manually, Access token), kept in this item for the few minutes
          the setup takes, and revoked after it.
        '';
      };

      keyItem = mkOption {
        type = types.nonEmptyStr;
        example = "NordVPN - NordLynx private key";
        description = ''
          The name `nord setup` gives the Bitwarden item that receives a
          copy of the WireGuard key, as the record outside this machine.
          NetworkManager holds the working copy.
        '';
      };
    };
  };

  home = types.submodule {
    options = {
      apiUrl = mkOption {
        type = ravnix.url;
        example = "http://gateway.example.org:8080";
        description = ''
          The switch of the VPN gateway at home that `vpn-home on|off|status`
          calls, with its port and no trailing slash.
        '';
      };

      tokenItem = mkOption {
        type = types.nonEmptyStr;
        example = "VPN gateway - switch token";
        description = ''
          The Bitwarden item, by name or id (an id is the safer one: renaming
          the item never breaks it), that holds the switch's bearer token.
        '';
      };
    };
  };
in
{
  options.ravnix.printing = {
    printers = mkOption {
      type = types.attrsOf printer;
      default = { };
      example = lib.literalExpression ''
        {
          office = { uri = "ipp://printer.example.org/ipp/print"; };
        }
      '';
      description = ''
        Your printers, by the name of the CUPS queue (letters, digits, `.`,
        `_` and `-`). Each queue is created once the printer can be reached,
        which is when a network comes up with it on, so a laptop that is
        away from home neither fails nor retries.
      '';
    };

    defaultPrinter = mkOption {
      type = types.nullOr types.nonEmptyStr;
      default = null;
      example = "office";
      description = "The name of the printer that prints when none is chosen: one of `printers`, or null for CUPS's own choice.";
    };

    skra.enable = mkOption {
      type = types.bool;
      default = true;
      example = false;
      description = ''
        skrá, the web interface for CUPS at `http://127.0.0.1:7631/`: your
        printers with their ink levels, the queue, the CUPS log, and a launcher
        that opens it in a window of its own. It runs as your user, and a
        socket unit starts it on the first request; it exits after five idle
        minutes, so nothing runs while the page is closed. It marks the queues
        of `printers` as declared, so it shows them read-only. Turn it off when
        you want `lpadmin` and nothing else.
      '';
    };

    skra.paperless = mkOption {
      type = types.nullOr skraPaperless;
      default = null;
      example = lib.literalExpression ''{ url = "https://paperless.example.org"; }'';
      description = ''
        The Paperless-ngx that skrá's Scan tab can send a scan to, with a
        title, a document type and a correspondent; null leaves the choice out
        and scans go into a folder.
      '';
    };

    skra.scanFolders = mkOption {
      type = types.listOf skraScanFolder;
      default = [ ];
      example = lib.literalExpression ''
        [
          { name = "Scans"; path = "~/Documents/Scans"; }
          { name = "Household"; path = "/mnt/nas/household/Inbox"; }
        ]
      '';
      description = ''
        The folders a scan can be saved to, each under a name of its own; the
        first is the default. An empty list leaves skrá's own default, one
        folder `~/Nextcloud/Documents/Scans`.
      '';
    };
  };

  options.ravnix.vpn = {
    netbird.managementUrl = mkOption {
      type = managementUrl;
      example = "https://netbird.example.org";
      description = ''
        The NetBird management server the client enrolls with and talks to.
        For NetBird's cloud that is `https://api.netbird.io:443`; the port
        defaults to 443 for https and 80 for http.
      '';
    };

    nord = mkOption {
      type = types.nullOr nord;
      default = null;
      description = "Your NordVPN account, for the `nord` command; null leaves the command out.";
    };

    home = mkOption {
      type = types.nullOr home;
      default = null;
      description = "The VPN gateway at home, for the `vpn-home` command; null leaves the command out.";
    };
  };

  # A scan names its folder to skrá, which does not start on a name twice.
  config.assertions =
    let
      names = map (folder: folder.name) config.ravnix.printing.skra.scanFolders;
    in
    [
      {
        assertion = lib.allUnique names;
        message = "ravnix.printing.skra.scanFolders has a name twice: ${lib.concatStringsSep ", " names}. Give each folder a name of its own.";
      }
    ];
}
