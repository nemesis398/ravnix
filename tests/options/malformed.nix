# Malformed values are refused, by their type when they are read or by an
# assertion, not passed on to the tools that would choke on them later; and
# the unusual values that are right (an umlaut in a name, a security-key
# signing key, a room id without a server part) are accepted, so the checks
# are not stricter than the world.
{
  self,
  pkgs,
  lib,
  ...
}:
let
  eval = import ./helpers/eval.nix { inherit lib self; };
  template = ../../templates/default/me.nix;
  # Each case replaces the template's value instead of adding a second,
  # conflicting one, which would be refused for the wrong reason.
  # An attribute set that is forced already is left whole: the way to replace
  # a null of the template, which a value forced inside the set would meet as
  # a conflict.
  force = lib.mapAttrsRecursiveCond (v: !(v ? _type)) (
    _: v: if v ? _type then v else lib.mkForce v
  );
  accepted =
    module:
    let
      e = eval [
        template
        (force module)
      ];
    in
    e.values.success && e.failed == [ ];

  room = roomId: botUser: {
    ravnix.matrix.rooms.sessions = { inherit roomId botUser; };
  };
  host = attrs: {
    ravnix.hosts.box = {
      address = "192.0.2.50";
      runtime = "docker";
    }
    // attrs;
  };
  port = n: {
    ravnix.services.paperless = {
      enable = true;
      host = "nas";
      port = n;
    };
  };
  server = attrs: { ravnix.server = attrs; };
  paperless = attrs: {
    ravnix.printing.skra.paperless = lib.mkForce (
      {
        url = "https://paperless.example.org";
      }
      // attrs
    );
  };
  scanFolder = path: {
    ravnix.printing.skra.scanFolders = [
      {
        name = "Scans";
        inherit path;
      }
    ];
  };
  folderRoot = path: {
    ravnix.printing.skra.folderRoots = [
      {
        name = "Home";
        inherit path;
      }
    ];
  };
  asn = attrs: {
    ravnix.printing.skra.asnRange = lib.mkForce (
      {
        from = 100;
        to = 300;
      }
      // attrs
    );
  };
  titleAi = attrs: {
    ravnix.printing.skra.titleAi = lib.mkForce (
      {
        url = "https://api.example.org/v1";
        model = "small";
      }
      // attrs
    );
  };
  nextcloud = attrs: { ravnix.nextcloud = attrs; };
  mail = attrs: { ravnix.mail.main = attrs; };
  sender =
    attrs:
    mail {
      senders.web = lib.recursiveUpdate {
        address = "alice@example.com";
        smtp.host = "smtp.example.com";
      } attrs;
    };
  signatures = ./fixtures/signature;
  calendar = attrs: { ravnix.calendar = attrs; };
  retention = name: {
    ravnix.backup.retentionFile = ./fixtures/retention + "/${name}.toml";
  };
  output = attrs: {
    ravnix.laptop.kanshiProfiles = [
      {
        name = "desk";
        outputs = [
          (
            {
              criteria = "eDP-1";
            }
            // attrs
          )
        ];
      }
    ];
  };

  refused = {
    "a Paperless over plain http, where its token would travel" = paperless {
      url = "http://paperless.example.org";
    };
    "a Paperless address with a path" = paperless { url = "https://example.org/paperless"; };
    "a Paperless address with a user name" = paperless { url = "https://alice@example.org"; };
    "a Paperless token file relative to nothing" = paperless { tokenFile = "paperless-token"; };
    "a Paperless token file in the store" = paperless {
      tokenFile = "${builtins.storeDir}/00000000000000000000000000000000-token";
    };
    "a Paperless token file as a Nix path" = paperless { tokenFile = ./malformed.nix; };
    "a scan folder relative to nothing" = scanFolder "Documents/Scans";
    "a scan folder in the store" = scanFolder "${builtins.storeDir}/scans";
    "two scan folders of one name" = {
      ravnix.printing.skra.scanFolders = [
        {
          name = "Scans";
          path = "~/a";
        }
        {
          name = "Scans";
          path = "~/b";
        }
      ];
    };
    "a folder root relative to nothing" = folderRoot "Documents";
    "a folder root that is the ~ of another user" = folderRoot "~bob/";
    "a folder root in the store" = folderRoot "${builtins.storeDir}/scans";
    "a folder root without a name" = {
      ravnix.printing.skra.folderRoots = [
        {
          name = "";
          path = "~/";
        }
      ];
    };
    "two folder roots of one name" = {
      ravnix.printing.skra.folderRoots = [
        {
          name = "Home";
          path = "~/";
        }
        {
          name = "Home";
          path = "/mnt/nas";
        }
      ];
    };
    "a label range from 0" = asn { from = 0; };
    "a label range to 100000" = asn { to = 100000; };
    "a label range one number short of a sheet" = asn { to = 287; };
    "a label range that runs backwards" = asn { to = 99; };
    "a printed number two below the label range" = asn { printed = 98; };
    "a printed number above the label range" = asn { printed = 301; };
    "asnElsewhere given as a string" = {
      ravnix.printing.skra.asnElsewhere = "yes";
    };
    "a title model over plain http on another machine" = titleAi {
      url = "http://api.example.org/v1";
    };
    "a title model over http to a name that only starts like loopback" = titleAi {
      url = "http://127.0.0.1.example.org/v1";
    };
    "a title model over http to a name that starts with localhost" = titleAi {
      url = "http://localhost.example.org/v1";
    };
    "a title model address with a user name" = titleAi { url = "https://alice@api.example.org/v1"; };
    "a title model address with a password" = titleAi {
      url = "http://alice:secret@127.0.0.1:8080/v1";
    };
    "a title model address without a scheme" = titleAi { url = "api.example.org/v1"; };
    "a title model address with another scheme" = titleAi { url = "ftp://api.example.org/v1"; };
    "a title model address without a host" = titleAi { url = "https:///v1"; };
    "a title model address with a space" = titleAi { url = "https://api.example.org/v 1"; };
    "a title model address with a query" = titleAi { url = "https://api.example.org/v1?key=x"; };
    "an empty title model" = titleAi { model = ""; };
    "a title model of blanks" = titleAi { model = "  "; };
    "a title token file relative to nothing" = titleAi { tokenFile = "title-token"; };
    "a title token file in the store" = titleAi {
      tokenFile = "${builtins.storeDir}/00000000000000000000000000000000-token";
    };
    "a title token file as a Nix path" = titleAi { tokenFile = ./malformed.nix; };
    "an empty name" = {
      ravnix.user.name = "";
    };
    "a name of blanks" = {
      ravnix.user.name = "   ";
    };
    "a mail address without @" = {
      ravnix.user.email = "alice.example.org";
    };
    "a user name with a capital and a space" = {
      ravnix.user.username = "Alice Example";
    };
    "a user name longer than 32 characters" = {
      ravnix.user.username = "a234567890123456789012345678901234";
    };
    "a GitHub user name with a space" = {
      ravnix.user.githubUser = "alice example";
    };
    "a signing key with git's key:: prefix" = {
      ravnix.user.signingKey = "key::ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnly";
    };
    "a signing key without its type" = {
      ravnix.user.signingKey = "AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnly";
    };
    "a checkout given as a Nix path, which would copy it into the store" = {
      ravnix.dev.checkout = ./.;
    };
    "a relative deny list path" = {
      ravnix.dev.denyList = "deny-list.txt";
    };
    "a dictionary given as a Nix path, a read-only copy in the store" = {
      ravnix.dictionary.file = ./helpers/eval.nix;
    };
    "a relative dictionary path" = {
      ravnix.dictionary.file = "dictionary.txt";
    };
    "a host runtime ravnix does not know" = host { runtime = "kubernetes"; };
    "a host address with a scheme" = host { address = "http://192.0.2.50"; };
    "a host address with a prefix length" = host { address = "192.0.2.50/24"; };
    "an IPv4 host address with a port" = host { address = "192.0.2.50:8080"; };
    "a host name with a port" = host { address = "nas.example.org:22"; };
    "an empty host address" = host { address = ""; };
    "a host address with a leading dash, which ssh reads as an option" = host { address = "-v"; };
    "a NetBird address with the /16 that netbird status prints" = server {
      netbirdAddress = "100.64.1.2/16";
    };
    "a NetBird address with a scheme" = server { netbirdAddress = "http://100.64.1.2"; };
    "an ssh target with options after it" = server { sshTarget = "alice@host -p 22"; };
    "an ssh command instead of a target" = server { sshTarget = "ssh alice@192.0.2.20 -p 22"; };
    "an ssh target with a leading dash" = server { sshTarget = "-oProxyCommand=evil"; };
    "an ssh target with another scheme" = server { sshTarget = "https://muninn.example.org"; };
    "an ssh target with two @" = server { sshTarget = "alice@bob@host"; };
    "an ssh URL with a port of six digits" = server { sshTarget = "ssh://alice@host:220022"; };
    "an ssh URL with an IPv6 address outside brackets" = server {
      sshTarget = "ssh://alice@2001:db8::1:22";
    };
    "a host's ssh target with options after it" = host { sshTarget = "admin@nas -p 22"; };
    "a retention file given as an absolute path in a string" = {
      ravnix.backup.retentionFile = "/etc/hostname";
    };
    "a negative retention count" = retention "negative";
    "a retention count with a fraction" = retention "fraction";
    "a retention file without the internxt target" = retention "missing-target";
    "a retention target ravnix does not back up to" = retention "unknown-target";
    "a misspelt retention key" = retention "misspelt-key";
    "a target that keeps nothing" = retention "keeps-nothing";
    "a host override that keeps nothing" = retention "host-keeps-nothing";
    "a misspelt key in a host override" = retention "host-misspelt-key";
    "a host entry that is a number, not a table" = retention "host-not-table";
    "a hosts entry that is a number, not a table" = retention "hosts-not-table";
    "a target that is a number, not a table" = retention "target-not-table";
    "targets that is a string, not a table" = retention "targets-not-table";
    "a retention key outside targets" = retention "key-outside-targets";
    "a disabled service on an undeclared host" = {
      ravnix.services.paperless = {
        enable = false;
        host = "nowhere";
        port = 8000;
      };
    };
    "port 0" = port 0;
    "port 65536" = port 65536;
    "a homeserver without a scheme" = {
      ravnix.matrix.homeserver = "matrix.example.org";
    };
    "an rbw base URL with a space" = {
      ravnix.secrets.rbwBaseUrl = "https://vault example.org";
    };
    "a room id without the leading !" = room "sessions" "@ravnix-sessions:example.org";
    "an empty room id instead of null" = room "" "@ravnix-sessions:example.org";
    "a bot user without its server" = room null "@ravnix-sessions";
    "a bot user without the leading @" = room null "ravnix-sessions:example.org";
    "a kanshi scale of 0" = output { scale = 0; };
    "a kanshi position without a comma" = output { position = "0x0"; };
    "a kanshi mode that is no mode" = output { mode = "big"; };
    "a kanshi profile without outputs" = {
      ravnix.laptop.kanshiProfiles = [
        {
          name = "none";
          outputs = [ ];
        }
      ];
    };
    "an editor language ravnix does not know" = {
      ravnix.editor.languages = [ "cobol" ];
    };
    "a skill value that is a function, which JSON cannot hold" = {
      ravnix.claude.skillValues.hook = x: x;
    };
    "a Nextcloud URL that ends in /remote.php/dav, which nextcloudcmd refuses" = nextcloud {
      url = "https://cloud.example.org/remote.php/dav";
    };
    "a Nextcloud URL with /dav in it, in capitals" = nextcloud {
      url = "https://cloud.example.org/DAV";
    };
    "a Nextcloud URL without a scheme" = nextcloud { url = "cloud.example.org"; };
    "a Nextcloud account with no folder to sync" = nextcloud { folders = [ ]; };
    "a Nextcloud folder without the leading /" = nextcloud { folders = [ "Documents" ]; };
    "a Nextcloud folder with a trailing /" = nextcloud { folders = [ "/Documents/" ]; };
    "a Nextcloud folder with an empty component" = nextcloud { folders = [ "/Docs//Notes" ]; };
    "a Nextcloud folder that climbs out with .." = nextcloud { folders = [ "/Documents/../.." ]; };
    "a Nextcloud folder that is a ." = nextcloud { folders = [ "/." ]; };
    "a Nextcloud folder with a newline" = nextcloud { folders = [ "/Docs\n/etc" ]; };
    "a Nextcloud local root given as a Nix path" = nextcloud { localRoot = ./.; };
    "a relative Nextcloud local root" = nextcloud { localRoot = "Nextcloud"; };
    "an empty Nextcloud password item" = nextcloud { passwordItem = ""; };
    "an empty Nextcloud user" = nextcloud { user = ""; };
    "a mail account address without @" = mail { address = "alice.example.org"; };
    "a mail server with a port" = mail { imap.host = "imap.example.org:993"; };
    "a mail server with a scheme" = mail { smtp.host = "smtps://smtp.example.org"; };
    "a mail port of 0" = mail { smtp.port = 0; };
    "a mail port of 65536" = mail { imap.port = 65536; };
    "STARTTLS given as a string" = mail { smtp.starttls = "yes"; };
    "STARTTLS on port 465, where TLS is from the start" = mail { smtp.starttls = true; };
    "a sender with STARTTLS and no port" = sender { smtp.starttls = true; };
    "an empty mail login" = mail { login = ""; };
    "a mail signature with a tab, which Thunderbird cannot read" = mail { signature = "Alice\t1"; };
    "a sender's signature with a carriage return" = sender { signature = "Alice\r\n1"; };
    "a signature file that is not there" = mail { signatureFile = signatures + "/missing.html"; };
    "a signature file that is not there, as self + a string" = mail {
      signatureFile = self + "/tests/options/fixtures/signature/missing.html";
    };
    "a signature file that is a directory" = mail { signatureFile = signatures + "/folder.html"; };
    "a signature file named by a relative string" = mail { signatureFile = "signature.html"; };
    "a signature file given as the signature itself" = mail { signatureFile = "<b>Alice</b>"; };
    "an empty signature file name" = mail { signatureFile = ""; };
    "a sender without an address" = mail {
      senders.web = lib.mkForce { smtp.host = "smtp.example.com"; };
    };
    "a sender without a server" = mail { senders.web.address = "alice@example.com"; };
    "a sender address without @" = sender { address = "alice.example.com"; };
    "a sender with a port in its server" = sender { smtp.host = "smtp.example.com:465"; };
    "a sender port of 0" = sender { smtp.port = 0; };
    "a sender with an empty login" = sender { login = ""; };
    "a sender that names its sign-in by a string" = sender { smtp.oauth2 = "yes"; };
    "a calendar URL without a scheme" = calendar { caldavUrl = "cloud.example.org/dav"; };
    "a contacts URL with a space" = calendar { carddavUrl = "https://cloud.example.org/a b"; };
    "an empty calendar password item" = calendar { passwordItem = ""; };
    "a calendar feed with a space in its name" = calendar {
      feeds."two words".url = "https://calendar.example.org/class.ics";
    };
    "a calendar feed named like a path" = calendar {
      feeds."../x".url = "https://calendar.example.org/class.ics";
    };
    "a calendar feed without a URL" = calendar {
      feeds.class.url = "ftp://calendar.example.org/x.ics";
    };
    # Complete but for its topic: only the unknown topic can refuse it.
    "a Matrix room for a topic ravnix does not have" = {
      ravnix.matrix.rooms.gossip = {
        roomId = null;
        botUser = "@ravnix-gossip:example.org";
        tokenItem = "Matrix - access token (ravnix-gossip)";
      };
    };
    "an empty Matrix token item" = {
      ravnix.matrix.rooms.sessions.tokenItem = "";
    };
    "a Matrix token item with a line break" = {
      ravnix.matrix.rooms.sessions.tokenItem = "Matrix\ntoken";
    };
    "a Matrix token item with a control character" = {
      ravnix.matrix.rooms.sessions.tokenItem = "Matrix\ttoken";
    };
    "a room id with a quote" = room "!abc\"def:example.org" null;
    "a room id with a backslash" = room "!abc\\def:example.org" null;
    "a room id with a blank" = room "!abc def:example.org" null;
    "a room id with a line break" = room "!abc\ndef:example.org" null;
    "a room id that is only the !" = room "!" null;
    "a deploy key with options before its type" = server {
      deployKeys = [ ''from="*" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnly deploy'' ];
    };
    "a deploy key with a forced command before its type" = server {
      deployKeys = [ ''command="/bin/sh" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnly'' ];
    };
    "a deploy key of two lines" = server {
      deployKeys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnly a\nssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnlyToo b"
      ];
    };
    "a deploy key without its type" = server {
      deployKeys = [ "AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnly" ];
    };
    "a deploy key given as one string, not a list" = server {
      deployKeys = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnly";
    };
    "deploy keys with no address to deploy from" = server {
      deployKeys = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnly deploy" ];
      deployFrom = [ ];
    };
    "a deploy address that is a name" = server { deployFrom = [ "huginn.example.org" ]; };
    "a deploy address that is a wildcard" = server { deployFrom = [ "*" ]; };
    "a deploy address with a wildcard in it" = server { deployFrom = [ "192.0.2.*" ]; };
    "a negated deploy address" = server { deployFrom = [ "!192.0.2.10" ]; };
    "two deploy addresses in one string" = server { deployFrom = [ "192.0.2.10,192.0.2.11" ]; };
    "a deploy address with a quote, which would end from=" = server {
      deployFrom = [ ''192.0.2.10" ssh-ed25519'' ];
    };
    "a deploy address with a prefix length" = server { deployFrom = [ "192.0.2.0/24" ]; };
    "an IPv6 deploy address with a prefix length" = server { deployFrom = [ "2001:db8::/64" ]; };
    "a deploy address with an octet above 255" = server { deployFrom = [ "192.0.2.256" ]; };
    "a deploy address of three octets" = server { deployFrom = [ "192.0.2" ]; };
    "an empty deploy address" = server { deployFrom = [ "" ]; };
    # The server key's path goes into ssh_config, quoted: ssh would expand
    # ${NAME} in it, and a quote, a backslash or a line break would end the
    # value or the line.
    "a server key path with \${NAME} in it" = {
      ravnix.serverAccess.identityFile = "/home/alice/.ssh/\${HOME}/key";
    };
    "a server key path with a $" = {
      ravnix.serverAccess.identityFile = "/home/alice/.ssh/$key";
    };
    "a server key path with a double quote" = {
      ravnix.serverAccess.identityFile = "/home/alice/.ssh/a\"b";
    };
    "a server key path with a backslash" = {
      ravnix.serverAccess.identityFile = "/home/alice/.ssh/a\\b";
    };
    "a server key path with a line break" = {
      ravnix.serverAccess.identityFile = "/home/alice/.ssh/a\nIdentityFile /etc/key";
    };
    "a server key path with a tab" = {
      ravnix.serverAccess.identityFile = "/home/alice/.ssh/a\tb";
    };
    "a relative server key path" = {
      ravnix.serverAccess.identityFile = ".ssh/ravnix-server";
    };
    "a relative Remote Control directory" = server {
      remoteControlFolders = [ { path = "src/project"; } ];
    };
    "a Remote Control directory given as a Nix path" = server {
      remoteControlFolders = [ { path = ./.; } ];
    };
  };

  allowed = {
    "a Paperless with a port and the default token file" = paperless {
      url = "https://paperless.example.org:8443";
    };
    "a scan folder under the home with a space in it" = scanFolder "~/My Documents/Scans";
    "a scan folder on a mounted share" = scanFolder "/mnt/nas/Inbox";
    "the home folder as a folder root" = folderRoot "~/";
    "a folder root on a mounted share" = folderRoot "/mnt/nas";
    "no folder root, which turns the picker off" = {
      ravnix.printing.skra.folderRoots = [ ];
    };
    "a label range without a printed number" = asn { };
    "a label range with nothing printed from it yet" = asn { printed = 99; };
    "a label range that is used up" = asn { printed = 300; };
    "a label range of exactly one sheet" = asn { to = 288; };
    "the widest label range" = asn {
      from = 1;
      to = 99999;
      printed = 0;
    };
    "labels printed elsewhere" = {
      ravnix.printing.skra.asnElsewhere = true;
    };
    "a title model with a path and a port" = titleAi { url = "https://api.example.org:8443/openai/v1/"; };
    "a title model over http on 127.0.0.1" = titleAi { url = "http://127.0.0.1:11434/v1"; };
    "a title model over http on localhost" = titleAi { url = "http://localhost:11434/v1"; };
    "a title model over http on ::1" = titleAi { url = "http://[::1]:11434/v1"; };
    "a title model with a token file and a tag in its name" = titleAi {
      model = "vendor/small:latest";
      tokenFile = "~/.config/skra/title-token";
    };
    "the template as it is" = { };
    "a name with umlauts" = {
      ravnix.user.name = "Zoë Ångström-Ünal";
    };
    "a user name with _ and -" = {
      ravnix.user.username = "_alice-2";
    };
    "a security-key signing key with a comment" = {
      ravnix.user.signingKey = "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tExampleOnly alice@laptop";
    };
    "an IPv6 host address" = host { address = "2001:db8::50"; };
    "a host name as address" = host { address = "nas.example.org"; };
    "a host reached over ssh" = host { sshTarget = "admin@nas.example.org"; };
    "a host reached by an ssh alias" = host { sshTarget = "nas"; };
    "a host reached as user@IPv4" = host { sshTarget = "admin@192.0.2.50"; };
    "a bare NetBird address" = server { netbirdAddress = "100.64.1.2"; };
    "an IPv6 NetBird address" = server { netbirdAddress = "fd00:1234::5"; };
    "no deploy key and no deploy address" = server {
      deployKeys = [ ];
      deployFrom = [ ];
    };
    "deploy keys of each kind, a security key's among them, from IPv4 and IPv6" = server {
      deployKeys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnly deploy@laptop"
        "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tExampleOnly deploy@yubikey"
        "sk-ecdsa-sha2-nistp256@openssh.com AAAAInNrLWVjZHNhLXNoYTItbmlzdHAyNTZAb3BlbnNzaC5jb20ExampleOnly"
        "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYExampleOnly="
      ];
      deployFrom = [
        "192.0.2.10"
        "100.64.0.1"
        "2001:db8::10"
        "fd00:1234::5"
      ];
    };
    "a server key path with a space and a %" = {
      ravnix.serverAccess.identityFile = "/home/alice/My Keys/ravnix%server";
    };
    "an ssh target with a user" = server { sshTarget = "alice@host"; };
    "an ssh target with an underscore in the user" = server { sshTarget = "nas_admin@192.0.2.20"; };
    "an ssh alias as target" = server { sshTarget = "muninn"; };
    "an ssh target at an IPv6 address" = server { sshTarget = "alice@2001:db8::1"; };
    "an ssh URL with a port" = server { sshTarget = "ssh://alice@host:2222"; };
    "an ssh URL with an IPv6 address in brackets" = server {
      sshTarget = "ssh://alice@[2001:db8::1]:22";
    };
    "a retention file with a host override" = retention "host-override";
    "a disabled service on a declared host" = {
      ravnix.services.paperless = {
        enable = false;
        host = "nas";
        port = 8000;
      };
    };
    "port 65535" = port 65535;
    "an editor of two languages" = {
      ravnix.editor.languages = [
        "lua"
        "nix"
      ];
    };
    "an editor with no language tools" = {
      ravnix.editor.languages = [ ];
    };
    "a room id of room version 12, without a server part" =
      room "!Abc_123-xyz" "@ravnix-sessions:example.org";
    "a room id with a server part" = room "!abcdef:example.org" "@ravnix-sessions:example.org";
    "a room that does not exist yet" = room null "@ravnix-sessions:example.org";
    "a bot that is left out" = room "!abc:example.org" null;
    "a token item with blanks, brackets and an umlaut" = {
      ravnix.matrix.rooms.sessions.tokenItem = "Matrix - Zugangstoken (ravnix-sessions) [Bot Ü]";
    };
    "a kanshi output disabled, by description" = output {
      criteria = "Example Corp Monitor 0x00000000";
      status = "disable";
    };
    "a kanshi output at a negative position, scale 1" = output {
      position = "-1920,0";
      scale = 1;
      mode = "1920x1080@59.94Hz";
    };
    "a kanshi mode with its rate but no Hz" = output { mode = "1920x1080@60"; };
    "no Nextcloud and no calendar" = {
      ravnix.nextcloud = null;
      ravnix.calendar = null;
    };
    "no Remote Control" = {
      ravnix.server.remoteControlFolders = [ ];
    };
    "the whole Nextcloud account as a folder" = nextcloud { folders = [ "/" ]; };
    "a Nextcloud folder with a space and an umlaut" = nextcloud {
      folders = [ "/Büro Dokumente/Ablage 2" ];
    };
    "a Nextcloud folder that starts with a dot" = nextcloud { folders = [ "/.hidden/..x" ]; };
    "a Nextcloud under a path" = nextcloud { url = "https://example.org/nextcloud"; };
    "a Nextcloud local root" = nextcloud { localRoot = "/srv/cloud"; };
    "a mail login that is not the address" = mail { login = "alice"; };
    "a mail signature of several lines, with an umlaut" = mail {
      signature = "Zoë <alice@example.org>\n\n\"Tea\" & more\n";
    };
    "a signature file of HTML" = mail { signatureFile = signatures + "/alice.html"; };
    "a signature file of HTML, as self + a string" = mail {
      signatureFile = self + "/tests/options/fixtures/signature/alice.html";
    };
    "a signature file of plain text" = sender { signatureFile = signatures + "/alice.txt"; };
    "a signature file that a derivation makes, with its type in capitals" = mail {
      signatureFile = "${pkgs.writeText "alice.HTM" "<b>Alice</b>"}";
    };
    "a signature file beside a sender's signature text" = {
      ravnix.mail.main = {
        signatureFile = signatures + "/alice.html";
        senders.web = {
          address = "alice@example.com";
          smtp.host = "smtp.example.com";
          signature = "Alice";
        };
      };
    };
    "STARTTLS on port 587" = mail {
      smtp.port = 587;
      smtp.starttls = true;
    };
    "a sender with STARTTLS on port 587" = sender {
      smtp.port = 587;
      smtp.starttls = true;
    };
    "a sender with an address and a server alone" = sender { };
    "a sender that signs in on the provider's page" = sender {
      login = "alice.example@example.com";
      smtp.oauth2 = true;
    };
    "contacts left out" = calendar { carddavUrl = null; };
    "a calendar without a default and without feeds" = calendar {
      defaultCalendar = null;
      feeds = { };
    };
    "a feed with a dot and a dash in its name" = calendar {
      feeds."class-2.0".url = "http://calendar.example.org/class.ics";
    };
    "nested JSON skill values" = {
      ravnix.claude.skillValues = {
        vault.root = "/home/alice/notes";
        plane.projects = [
          "a"
          null
          1
          true
          1.5
        ];
      };
    };
  };

  # A retention entry of the wrong kind is named in the message, not left
  # to a raw type error that names neither the key nor the file.
  notTable = {
    host-not-table = "targets.nas.hosts.muninn is not a table";
    hosts-not-table = "targets.nas.hosts is not a table";
    target-not-table = "targets.nas is not a table";
    targets-not-table = "targets is not a table";
  };
  unnamed = lib.filterAttrs (
    name: message:
    !(lib.any (lib.hasInfix message)
      (eval [
        template
        (force (retention name))
      ]).failed
    )
  ) notTable;

  # What an older ravnix had, and a pair that cannot connect, are refused with
  # a message that says what to do.
  told = {
    "the password item of a mail account" = {
      module = mail { passwordItem = "Mail - app password"; };
      message = "ravnix.mail.main.passwordItem is no longer used";
    };
    "STARTTLS on port 465 of a mail account" = {
      module = mail { smtp.starttls = true; };
      message = "ravnix.mail.main.smtp has starttls = true on port 465";
    };
    "STARTTLS on port 465 of a sender" = {
      module = sender { smtp.starttls = true; };
      message = "ravnix.mail.main.senders.web.smtp has starttls = true on port 465";
    };
    "a signature and a signature file of a mail account" = {
      module = mail {
        signature = "Alice";
        signatureFile = signatures + "/alice.html";
      };
      message = "ravnix.mail.main has both signature and signatureFile";
    };
    "a signature and a signature file of a sender" = {
      module = sender {
        signature = "Alice";
        signatureFile = signatures + "/alice.html";
      };
      message = "ravnix.mail.main.senders.web has both signature and signatureFile";
    };
    "a signature file of another type" = {
      module = mail { signatureFile = signatures + "/alice.pdf"; };
      message = "ravnix.mail.main.signatureFile is alice.pdf, which is neither";
    };
    "a signature file that is not there, of a sender" = {
      module = sender { signatureFile = signatures + "/missing.html"; };
      message = "ravnix.mail.main.senders.web.signatureFile is ${toString signatures}/missing.html, which";
    };
    "a signature file outside the store" = {
      module = mail { signatureFile = "/home/alice/signature.html"; };
      message = "ravnix.mail.main.signatureFile is /home/alice/signature.html, which";
    };
  };
  untold = lib.filterAttrs (
    _: case:
    let
      said =
        builtins.tryEval
          (lib.any (lib.hasInfix case.message)
            (eval [
              template
              (force case.module)
            ]).failed
          );
    in
    !(said.success && said.value)
  ) told;

  failures =
    lib.mapAttrsToList (what: case: "${what}: no message says \"${case.message}\"") untold
    ++ lib.mapAttrsToList (
      name: message: "retention fixture ${name}: no message says \"${message}\""
    ) unnamed
    ++ lib.mapAttrsToList (what: _: "accepted ${what}") (lib.filterAttrs (_: accepted) refused)
    ++ lib.mapAttrsToList (what: _: "refused ${what}") (lib.filterAttrs (_: m: !(accepted m)) allowed);
in
pkgs.runCommand "options-malformed" { } (
  if failures == [ ] then
    "touch $out"
  else
    ''
      printf '%s\n' ${lib.escapeShellArgs failures} >&2
      exit 1
    ''
)
