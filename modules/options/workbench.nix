# What your Nextcloud, your calendar and your mail accounts are. The server's
# terminal programs read the first two, the laptop's Thunderbird the third.
# Each is unset (null, or no account) until you set it; a terminal program is
# then installed without an account, and Thunderbird is not installed. Where a
# value is a password, the option holds only the name of the Bitwarden item
# that has it, which rbw reads at the moment it is needed, or the path of a
# file on the server; the password is in neither flake nor store. Mail has no such option: Thunderbird asks for a
# password itself.
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  ravnix = import ./types.nix { inherit lib; };

  item =
    what:
    mkOption {
      type = types.nonEmptyStr;
      example = "Nextcloud - app password";
      description = ''
        The name of the Bitwarden item whose password is ${what}. Only the
        name is here; rbw reads the password when it is needed, so the
        unit that needs it fails, and says so, while the vault is locked,
        unless `passwordFile` is set.
      '';
    };

  # A file with a secret that a sync unit reads itself, or null. A string, not
  # a path: a path would copy the secret into the store.
  secretFile =
    { example, description }:
    mkOption {
      type = types.nullOr (
        types.strMatching "/[^[:space:]]+"
        // {
          description = "absolute path without blanks, as a string";
        }
      );
      default = null;
      inherit example description;
    };

  # The commands that write such a file from the vault. The value goes through
  # a pipe and is on no command line.
  writeSecretFile = file: ''
    ```sh
    ai-unlock && (
      set -euo pipefail
      umask 077
      f=${file}
      mkdir -p -- "''${f%/*}"
      trap 'rm -f -- "''${f:?}.new"' EXIT
      rm -f -- "$f.new"
      rbw get -- "<the item>" >"$f.new"
      awk '/[[:cntrl:]]/ { bad = 1 } NF { n++ } END { exit !(NR == 1 && n == 1 && !bad) }' "$f.new" || {
        echo "$f was not written: the item is empty, has more than one line or has a control character" >&2
        exit 1
      }
      mv -f -- "$f.new" "$f"
    )
    ```
  '';

  passwordFile =
    { unit, file }:
    secretFile {
      example = "/home/alice/.config/ravnix/${file}";
      description = ''
        A file on the server that holds the app password: one line, owned by
        you, with mode 0600, outside the Nix store and outside every synced
        folder. With it `${unit}` never asks the vault, and `passwordItem` is
        not read. The unit refuses, with status 1 and a message, a file that
        is missing, a symbolic link or no regular file, that is not yours or
        open to group or others, and one that is empty, has more than one
        line or has a control character, a carriage return for one. The build
        refuses a path in the Nextcloud copy (`ravnix.nextcloud.localRoot`),
        which would be uploaded. Null: rbw reads `passwordItem`.

        The password is on disk because the sync has to run while the vault
        is locked, which it is some hours after each unlock
        (`ravnix.rbw.lockAfter`). Every program that runs as you can read it.
        So make an app password for this file alone, one that opens nothing
        else and that you can revoke without touching another device.

        ravnix does not write the file. Put the app password into an item of
        the vault, then write the file from it, once, on the server:

        ${writeSecretFile "~/.config/ravnix/${file}"}
      '';
    };

  heartbeatFile =
    {
      unit,
      file,
      when,
    }:
    secretFile {
      example = "/home/alice/.config/ravnix/${file}";
      description = ''
        A file on the server that holds the push URL of an Uptime Kuma push
        monitor (`https://HOST/api/push/TOKEN`, without the `?status=...`
        Kuma shows after it), under the same rules as `passwordFile`: one
        line, owned by you, mode 0600, not written by ravnix. `${unit}` sends
        one beat after ${when}.
        A failed sync sends none, so that Kuma reports the silence. A beat that cannot be sent, a refused
        file included, is a line in the journal and does not make the sync
        fail. Null: no beat.
      '';
    };

  # The SMTP server of a mail account, and of a further sender of it.
  smtp = {
    host = mkOption {
      type = ravnix.address;
      example = "smtp.example.org";
      description = "The SMTP server.";
    };
    port = mkOption {
      type = types.ints.between 1 65535;
      default = 465;
      description = "Its port: 465, or 587 with `starttls`.";
    };
    starttls = mkOption {
      type = types.bool;
      default = false;
      description = "Whether the connection starts in the clear and is upgraded with STARTTLS (port 587), instead of TLS from the start (port 465). With it, set the port too.";
    };
  };

  # What an account and a sender write below a mail.
  signature = mkOption {
    type =
      types.addCheck types.str (
        s: builtins.match "[^[:cntrl:]]*" (lib.replaceStrings [ "\n" ] [ "" ] s) != null
      )
      // {
        description = "plain text of one or more lines, without tabs or other control characters";
      };
    default = "";
    example = ''
      Alice Example
      Example Street 1
    '';
    description = ''
      The signature below what is written from this address: plain text, in
      as many lines as you like, without tabs: Thunderbird's preferences
      file cannot hold one. Thunderbird sets the line `-- ` above it itself.
      Empty is no signature. One typed in Thunderbird's settings does not
      stay; this is the place for it. A designed one is a file, in
      `signatureFile`.
    '';
  };
  signatureFile = mkOption {
    type = types.nullOr types.path;
    default = null;
    example = lib.literalExpression "./signature.html";
    description = ''
      A file with the signature instead of `signature`, for this address
      alone: `.html` or `.htm` for a designed one, or `.txt`. It is a path of
      your flake (`./signature.html`; git has to track it) or a store path
      that comes from a derivation. What your home directory holds is not
      read: a flake cannot see it.

      Of an HTML file a new message takes what is in the head and the body, a
      `<style>` with `@media (prefers-color-scheme: dark)` included, but not
      the attributes of `<html>` and `<body>`: put a style on the table
      instead. Leave out `<title>`: its text gets into the plain text version
      of the mail. Save the file as UTF-8. It is copied alone, so a picture
      beside it is not found. Thunderbird sets the line `-- ` above it, and
      turns it into text in a message that is written as plain text.
    '';
  };

  # Every address mail is sent from, an account's or a sender's, in small
  # letters: `A@example.org` and `a@example.org` are one address.
  mailAddresses = map lib.toLower (
    lib.concatMap (account: [ account.address ] ++ map (s: s.address) (lib.attrValues account.senders)) (
      lib.attrValues config.ravnix.mail
    )
  );

  # Every account and sender of ravnix.mail, by the option that holds it.
  mailWriters = lib.concatLists (
    lib.mapAttrsToList (
      name: account:
      [ (lib.nameValuePair "ravnix.mail.${name}" account) ]
      ++ lib.mapAttrsToList (
        sender: lib.nameValuePair "ravnix.mail.${name}.senders.${sender}"
      ) account.senders
    ) config.ravnix.mail
  );

  # What is wrong with a signature file, or null. A path value, and a string
  # that is a place in a source (`self + "/signature.html"`), are looked up
  # here: a pure evaluation answers "not there" for a path it may not read. A
  # string that comes from a derivation is taken as it is, because looking
  # would build it, and one without string context is refused, because
  # home-manager could not copy it. Without this, the build stops with an error
  # that names no option, or Thunderbird writes without a signature and says
  # nothing (modules/desktop/sway-radial.nix has more on the two).
  signatureFileProblem =
    file:
    let
      context = lib.attrValues (builtins.getContext "${file}");
      readable =
        if builtins.isPath file || (context != [ ] && lib.all (c: c.path or false) context) then
          lib.pathIsRegularFile file
        else
          context != [ ];
    in
    if builtins.match ".*[.](html?|txt)" (lib.toLower (baseNameOf (toString file))) == null then
      "${baseNameOf (toString file)}, which is neither .html, .htm nor .txt"
    else if !readable then
      "${toString file}, which the configuration cannot read. It takes a file of your flake as a path without quotes (./signature.html), which has to be a regular file (no link, no directory) and tracked by git (`git add` a new one), or a store path that comes from a derivation. A file elsewhere, such as in your home directory, has to be copied into the flake"
    else
      null;

  # A directory of the Nextcloud account: `/`, or a path that starts with `/`,
  # has no trailing `/`, and no `.` or `..` component.
  remoteFolder = types.strMatching "/|(/[^/[:cntrl:]]+)+" // {
    description = "folder of the Nextcloud account, `/` for all of it, otherwise `/name/name` without a trailing slash";
  };
  badComponent = f: lib.any (c: c == "." || c == "..") (lib.splitString "/" f);

  # A folder below the root of the local copy: `name` or `name/name`, with
  # no leading or trailing `/` and no `.` or `..` component.
  localFolder =
    types.addCheck (types.strMatching "[^/[:cntrl:]]+(/[^/[:cntrl:]]+)*") (f: !badComponent f)
    // {
      description = "folder below the root of the Nextcloud copy, `name/name` without a leading or trailing slash or a `.` or `..` component";
    };

  # A line of the Nextcloud clients' exclude list: not empty, and no control
  # character (a line break would make it two lines). The rest, what the
  # client would skip or never match, is refused by assertions below, each
  # with its own message.
  excludePattern = types.strMatching "[^[:cntrl:]]+" // {
    description = "exclude pattern of the Nextcloud client, one line";
  };
  # Why a pattern is refused, or null.
  excludeProblem =
    p:
    if builtins.match "[[:space:]]*" p != null then
      "is blank"
    else if builtins.match "[[:space:]].*|.*[[:space:]]" p != null then
      "starts or ends with a space, which the client trims"
    else if lib.hasPrefix "/" p then
      "starts with a /, which the client never matches; a path starts at the account root without one"
    else if p == "*" then
      "is a lone *, which the client skips"
    else if lib.hasPrefix "#" p then
      "starts with a #, which the client reads as a comment"
    else if lib.hasPrefix "]" p then
      "starts with a ], which makes the client delete the local copy"
    else if badComponent p then
      "has a . or .. component, which never matches"
    else
      null;

  # A path pattern has a `/` before its last character (a trailing `/` only
  # means directories). muninn's run for a folder takes the folder's prefix
  # off the path patterns under it (modules/workbench/nextcloud-sync.nix), so
  # the client reads the rest, not the pattern as written. Why that rest is
  # refused for a folder, or null: it must be a pattern on its own, and it
  # must still be a path, or muninn would match it at any depth where the
  # desktop client matches it at one level.
  isPath = p: lib.hasInfix "/" (lib.removeSuffix "/" p);
  prefixOf = folder: "${lib.removePrefix "/" folder}/";
  restProblem =
    folder: p:
    let
      prefix = prefixOf folder;
      rest = lib.removePrefix prefix p;
    in
    if folder == "/" || !isPath p || !lib.hasPrefix prefix p || rest == "" then
      null
    else if excludeProblem rest != null then
      "leaves ${builtins.toJSON rest} for muninn's run on ${folder}, which ${excludeProblem rest}"
    else if !isPath rest then
      "is one component below ${folder}, where muninn would match ${builtins.toJSON rest} at any depth and the desktop client at that level only; write it as the bare pattern ${builtins.toJSON rest} if any depth is meant, or name a deeper path"
    else
      null;

  feed = types.submodule {
    options = {
      url = mkOption {
        type = ravnix.url;
        example = "https://calendar.example.org/class.ics";
        description = "The calendar feed, an iCalendar file that vdirsyncer reads over http or https.";
      };

      color = mkOption {
        type = types.nullOr types.nonEmptyStr;
        default = null;
        example = "light magenta";
        description = "The color khal draws the feed's events in, one of its color names such as `light magenta`; null keeps khal's own.";
      };
    };
  };
in
{
  options.ravnix = {
    nextcloud = mkOption {
      default = null;
      description = ''
        Your Nextcloud, whose files muninn keeps a copy of. The sync runs
        without a window (`nextcloudcmd`), every few minutes, as your user.
        Null: no sync is set up.
      '';
      type = types.nullOr (
        types.submodule {
          options = {
            url = mkOption {
              type = ravnix.url;
              example = "https://cloud.example.org";
              description = "The address of the Nextcloud: the base URL only, without `/remote.php` or `/dav`.";
            };

            user = mkOption {
              type = types.nonEmptyStr;
              example = "alice";
              description = "The login name of the Nextcloud account.";
            };

            passwordItem = item "an app password of that account (Settings, Security, Create new app password)";

            passwordFile = passwordFile {
              unit = "nextcloud-sync";
              file = "nextcloud-password";
            };

            heartbeatFile = heartbeatFile {
              unit = "nextcloud-sync";
              file = "nextcloud-push-url";
              when = "a run over all of `folders` in which each one succeeded";
            };

            folders = mkOption {
              type = types.nonEmptyListOf remoteFolder;
              example = [
                "/Documents"
                "/Notes"
              ];
              description = ''
                The folders to keep a copy of, as paths in the account. Each
                is copied to the same path under `localRoot`. `/` is the
                whole account.
              '';
            };

            exclude = mkOption {
              type = types.listOf excludePattern;
              default = [ ".git" ];
              example = [
                ".git"
                "Documents/Vault/.obsidian/plugins/remotely-save"
              ];
              description = ''
                What the Nextcloud clients leave out of the sync, as patterns
                the way the desktop client reads them, relative to the root of
                the account. A pattern without a `/` (`.git`, `*.tmp`) matches
                a name at any depth. A pattern with a `/` is a path from the
                account root (`Documents/Vault/.obsidian/workspace.json`); a
                trailing `/` makes a pattern match directories only.
                Excluding stops the sync of a file but deletes no copy: a copy
                that is already there stays, and deleting it by hand does not
                reach the server. A pattern that starts with `/`, `#` or `]`,
                that is a lone `*`, that has a `.` or `..` component, that is
                blank or has a line break, fails the build, since the client
                would skip it, never match it or read it as something else.
                muninn runs the client once per folder, with the path
                patterns under the folder written relative to it, so the same
                holds for what is left of a pattern after the folder's name
                (`Documents/]x` under the folder `/Documents`), and a path
                pattern exactly one component below a folder
                (`Documents/secret.txt`, `Documents/*.tmp`) fails the build
                for that folder: muninn would match it at any depth where the
                desktop client matches it at that level only. Write it as a
                bare pattern (`secret.txt`) if any depth is meant. Git
                repositories are never synced, so the default is `.git`
                alone.
              '';
            };

            localRoot = mkOption {
              type = types.nullOr ravnix.absolutePath;
              default = null;
              example = "/home/alice/Nextcloud";
              description = "Where the copies live, as an absolute path in a string; null is `Nextcloud` in your home directory.";
            };

            homeDirs = mkOption {
              default = { };
              example = {
                documents = "Documents";
                download = "Downloads";
                pictures = "Photos";
              };
              description = ''
                The home folders that live in the Nextcloud copy: each one
                named here (`documents` is ~/Documents, `download`
                ~/Downloads, `pictures` ~/Pictures, `publicShare` ~/Public)
                becomes a link to the folder given, below `localRoot`, and
                user-dirs.dirs is written for them. A folder is linked only
                while it is missing or empty; one that holds files is left as
                it is, with a warning at the switch, until its files are moved
                by hand. On the server the folder must be in `folders`, or
                what lands in it stays local. With `pictures`, screenshots go
                to `Screenshots` inside it. Empty: the home folders stay
                plain folders.
              '';
              type = types.submodule {
                options = lib.genAttrs [
                  "desktop"
                  "documents"
                  "download"
                  "music"
                  "pictures"
                  "projects"
                  "publicShare"
                  "templates"
                  "videos"
                ] (name: mkOption {
                  type = types.nullOr localFolder;
                  default = null;
                  description = "The folder of the copy that the home's ${name} folder links to; null leaves it a plain folder.";
                });
              };
            };
          };
        }
      );
    };

    mail = mkOption {
      default = { };
      description = ''
        Your mail accounts, read and written in Thunderbird on the laptop, by
        a name of your choice (letters, digits, `_` and `-`), which is also
        what Thunderbird calls the account. Each server must speak IMAP with
        TLS from the start (port 993 unless you say otherwise) and SMTP either
        with TLS from the start (465) or with STARTTLS (587). Several accounts
        that share a server are several entries. With none, Thunderbird is not
        installed, and the mail key is free.

        No password is declared: Thunderbird asks for it, once to receive and
        once to send, and keeps it in its profile if you tick the box for
        that in its question, which starts unticked.

        What is declared here wins over Thunderbird's settings at every start
        of it: a change to the name, the address, the signature or a server
        of an account is undone, and an account, a feed, an identity or an
        SMTP server that was added in the window is gone from it. Add an
        account or a sender here instead; for a feed there is no option.
      '';
      type = types.attrsOf (
        types.submodule {
          options = {
            address = mkOption {
              type = ravnix.mail;
              example = "alice@example.org";
              description = "The address mail is sent from.";
            };

            primary = mkOption {
              type = types.bool;
              default = false;
              description = "Whether this is the account Thunderbird opens first and writes from. One account is primary; with a single account it is that one.";
            };

            login = mkOption {
              type = types.nullOr types.nonEmptyStr;
              default = null;
              example = "alice";
              description = "The login name of the mail servers; null is the address.";
            };

            # Until ravnix read mail in Thunderbird, this named the password's
            # item in Bitwarden. Still an option, so that an assertion can say
            # what became of it.
            passwordItem = mkOption {
              type = types.raw;
              default = null;
              internal = true;
            };

            imap = {
              host = mkOption {
                type = ravnix.address;
                example = "imap.example.org";
                description = "The IMAP server.";
              };
              port = mkOption {
                type = types.ints.between 1 65535;
                default = 993;
                description = "Its port, with TLS from the start.";
              };
            };

            inherit signature signatureFile smtp;

            senders = mkOption {
              default = { };
              description = ''
                Further addresses you write from, by a name of your choice
                (only this configuration uses it). Each is an entry of the
                From menu and sends through an SMTP server of its own, with a
                login of its own. A sender is not read: its mail has to arrive
                in this account, and what it sends is kept in this account's
                folder for sent mail.
              '';
              example = {
                office = {
                  address = "office@example.org";
                  smtp.host = "smtp.example.org";
                };
              };
              type = types.attrsOf (
                types.submodule {
                  options = {
                    address = mkOption {
                      type = ravnix.mail;
                      example = "office@example.org";
                      description = "The address mail is sent from. No other account or sender may have it.";
                    };

                    login = mkOption {
                      type = types.nullOr types.nonEmptyStr;
                      default = null;
                      example = "office";
                      description = "The login name of the SMTP server; null is the address.";
                    };

                    inherit signature signatureFile;

                    smtp = smtp // {
                      oauth2 = mkOption {
                        type = types.bool;
                        default = false;
                        description = ''
                          Whether the login is OAuth2, on a page of the
                          provider (in a window of Thunderbird or in the
                          browser), instead of a password. Thunderbird can do
                          this only for the providers it knows, such as Gmail
                          (`smtp.gmail.com`).
                        '';
                      };
                    };
                  };
                }
              );
            };
          };
        }
      );
    };

    calendar = mkOption {
      default = null;
      description = ''
        Your calendar and contacts, kept in a local copy by vdirsyncer and
        read in khal. Null: khal and vdirsyncer are installed without an
        account. The laptop's Thunderbird gets the calendar named by
        `defaultCalendar` ("personal" when null) of the same server, under
        `<caldavUrl>/calendars/<user>/`, which is Nextcloud's layout; it asks
        for the password itself, once, and `passwordItem` is not used there.
      '';
      type = types.nullOr (
        types.submodule {
          options = {
            caldavUrl = mkOption {
              type = ravnix.url;
              example = "https://cloud.example.org/remote.php/dav/";
              description = "The CalDAV server, or its root: vdirsyncer finds every calendar of the account under it. For Nextcloud it is `<url>/remote.php/dav/`.";
            };

            carddavUrl = mkOption {
              type = types.nullOr ravnix.url;
              default = null;
              example = "https://cloud.example.org/remote.php/dav/";
              description = "The CardDAV server, the same way; null keeps no contacts.";
            };

            user = mkOption {
              type = types.nonEmptyStr;
              example = "alice";
              description = "The login name of the account.";
            };

            passwordItem = item "an app password of that account";

            passwordFile = passwordFile {
              unit = "vdirsyncer";
              file = "calendar-password";
            };

            heartbeatFile = heartbeatFile {
              unit = "vdirsyncer";
              file = "calendar-push-url";
              when = "a run in which everything succeeded, the feeds too";
            };

            defaultCalendar = mkOption {
              type = types.nullOr types.nonEmptyStr;
              default = null;
              example = "personal";
              description = "The calendar khal puts a new event in, by its name on the server; null leaves it to khal.";
            };

            shownCalendars = mkOption {
              type = types.listOf (types.strMatching "[A-Za-z0-9._-]+");
              default = [ ];
              example = [ "birthdays" ];
              description = "More calendars of the account that the laptop's Thunderbird shows and never writes to, by their names on the server. khal has every calendar anyway.";
            };

            feeds = mkOption {
              type = types.attrsOf feed;
              default = { };
              example = {
                class = {
                  url = "https://calendar.example.org/class.ics";
                  color = "light magenta";
                };
              };
              description = ''
                Calendars that are published as a file and that you only read,
                by a name of your choice (letters, digits, `.`, `_` and `-`).
                khal shows them, and vdirsyncer never writes to them or to
                their server.
              '';
            };
          };
        }
      );
    };
  };

  config.assertions =
    lib.concatMap
      (
        area:
        map
          (option: {
            assertion =
              config.ravnix.${area} == null
              || config.ravnix.${area}.${option} == null
              || !lib.hasPrefix "${builtins.storeDir}/" config.ravnix.${area}.${option};
            message = "ravnix.${area}.${option} is \"${
              toString config.ravnix.${area}.${option}
            }\", in the Nix store, which every user of the host can read. Point it at a file only you can read.";
          })
          [
            "passwordFile"
            "heartbeatFile"
          ]
      )
      [
        "nextcloud"
        "calendar"
      ]
    ++ lib.optionals (config.ravnix.nextcloud != null) [
      {
        # nextcloudcmd refuses a URL with these in it, and says so only when
        # it runs.
        assertion =
          let
            url = lib.toLower config.ravnix.nextcloud.url;
          in
          !(lib.hasInfix "/dav" url || lib.hasInfix "/webdav" url || lib.hasInfix "/remote.php" url);
        message = "ravnix.nextcloud.url is \"${config.ravnix.nextcloud.url}\", which has /dav, /webdav or /remote.php in it; give the base address of the Nextcloud only.";
      }
    ]
    ++ lib.optionals (config.ravnix.nextcloud != null) (
      map (f: {
        assertion = !badComponent f;
        message = "ravnix.nextcloud.folders has \"${f}\", which has a . or .. component; name the folder itself.";
      }) config.ravnix.nextcloud.folders
    )
    ++ lib.optionals (config.ravnix.nextcloud != null) (
      map (p: {
        assertion = excludeProblem p == null;
        message = "ravnix.nextcloud.exclude has ${builtins.toJSON p}, which ${excludeProblem p}.";
      }) config.ravnix.nextcloud.exclude
    )
    ++ lib.optionals (config.ravnix.nextcloud != null) (
      lib.concatMap (
        folder:
        map (p: {
          assertion = excludeProblem p != null || restProblem folder p == null;
          message = "ravnix.nextcloud.exclude has ${builtins.toJSON p}, which ${restProblem folder p}.";
        }) config.ravnix.nextcloud.exclude
      ) config.ravnix.nextcloud.folders
    )
    ++ map (name: {
      assertion = builtins.match "[A-Za-z0-9][A-Za-z0-9_-]*" name != null;
      message = "ravnix.mail has the account \"${name}\", which is not letters, digits, `_` and `-` (not starting with a symbol).";
    }) (lib.attrNames config.ravnix.mail)
    ++ lib.optional (config.ravnix.mail != { }) {
      assertion =
        let
          primaries = lib.filter (a: a.primary) (lib.attrValues config.ravnix.mail);
        in
        if lib.length (lib.attrNames config.ravnix.mail) == 1 then
          lib.length primaries <= 1
        else
          lib.length primaries == 1;
      message = "ravnix.mail has several accounts, so exactly one needs primary = true (it is the account Thunderbird opens first and writes from).";
    }
    ++ lib.mapAttrsToList (name: account: {
      assertion = account.passwordItem == null;
      message = "ravnix.mail.${name}.passwordItem is no longer used: mail is now read in Thunderbird on the laptop, which asks for the password itself. Delete the line.";
    }) config.ravnix.mail
    ++ map (address: {
      assertion = false;
      message = "ravnix.mail has the address ${address} more than once. An account and a sender need an address of their own, because the address decides which server sends the mail.";
    }) (lib.unique (lib.filter (a: lib.count (b: b == a) mailAddresses > 1) mailAddresses))
    ++ lib.concatMap (
      { name, value }:
      [
        {
          assertion = !(value.smtp.starttls && value.smtp.port == 465);
          message = "${name}.smtp has starttls = true on port 465, where a server speaks TLS from the start, so they would not connect. Set port = 587, or leave starttls out.";
        }
        {
          assertion = value.signature == "" || value.signatureFile == null;
          message = "${name} has both signature and signatureFile, and a mail has one signature. Keep the text in signature or the file in signatureFile, and delete the other line.";
        }
      ]
      ++ lib.optional (value.signatureFile != null) {
        assertion = signatureFileProblem value.signatureFile == null;
        message = "${name}.signatureFile is ${signatureFileProblem value.signatureFile}.";
      }
    ) mailWriters
    # A name becomes a directory and a section of khal's configuration.
    ++ lib.optionals (config.ravnix.calendar != null) (
      map (name: {
        assertion = builtins.match "[A-Za-z0-9][A-Za-z0-9._-]*" name != null;
        message = "ravnix.calendar.feeds has the name \"${name}\", which is not letters, digits, `.`, `_` and `-` (not starting with a symbol).";
      }) (lib.attrNames config.ravnix.calendar.feeds)
    );
}
