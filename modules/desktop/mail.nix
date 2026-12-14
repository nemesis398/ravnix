# Mail, in Thunderbird on the laptop. The accounts are ravnix.mail
# (modules/options/workbench.nix); with none, Thunderbird is not installed,
# mailto: links have no handler and $mod+Shift+e is free. The server has no
# mail program.
#
# An account is an IMAP server and an identity. A sender of it
# (ravnix.mail.<name>.senders) is one more identity below the same account,
# with an SMTP server and a login of its own: it is in the From menu of a new
# message, and has no folders.
#
# PASSWORDS are not here. Thunderbird asks for each one, once when it first
# receives and once when it first sends. The box in its question that keeps
# the answer starts unticked: tick it, or it asks again after every start. It
# is kept in the profile (~/.thunderbird/ravnix, logins.json), by the server's
# name and the login, so two senders on one server keep a password each. A
# sender with smtp.oauth2 logs in on a page of the provider instead, which
# opens in a window of Thunderbird or in the browser.
#
# WHAT IS DECLARED WINS. home-manager writes the accounts to the profile's
# user.js, which Thunderbird reads at every start. So these do not stay when
# you set them in Thunderbird's settings:
#   - a name, an address, a signature, a login, a server or a port of a
#     declared account or sender, and a preference below: the declared value
#     is back at the next start. A signature belongs in `signature` or
#     `signatureFile`: without them the text is written as empty, and a file
#     that was chosen in the window is no longer attached;
#   - an account, a feed, an identity of a declared account or an SMTP server
#     added there: the lists of them are written whole, so the next start
#     drops it. Which account is the default is written too.
# What home-manager does not write stays: how the folders and columns look,
# the calendars that are not declared, the address books, the filters.
#
# The ids of an account and its identities come from the account's name and
# the sender's address (home-manager hashes them), so another account beside
# it changes none of them, and the folders and local settings stay with it.
# Renaming an account in ravnix.mail makes a new one, which fetches its mail
# again.
#
# A SIGNATURE FILE is a link in the profile, signatures/ID.html or .txt, to
# the copy in the store, so its path stays the same when the file changes or
# the store is cleaned, also for a Thunderbird that is running. Two
# preferences name it. Thunderbird 162 goes by sig_file-rel, which it stores
# itself when it first reads sig_file, and from then on it ignores sig_file,
# without a fallback when the older file is gone. So both are written.
#
# THE CALENDAR is ravnix.calendar, the account vdirsyncer copies on the
# server, as one more calendar of the same profile: home-manager's own
# accounts.calendar, written to user.js with the mail accounts. Its address is
# the CalDAV root with calendars/USER/NAME/ below it, which is where Nextcloud
# keeps a calendar (NAME is defaultCalendar, and "personal" when that is null,
# which is the name Nextcloud gives the first one); Thunderbird takes the
# address of one calendar, not of the root. The names in shownCalendars are
# more calendars of the account, to look at only, each with a cool color of
# the palette that tells them apart. Any other is added in Thunderbird's window, where it stays, like every calendar that the
# profile has already: user.js names the declared ones, and no other is touched
# or deleted. Only a calendar that was added by hand with the very address
# declared here is there twice, and one of them is removed in the window. The
# password is not here either: Thunderbird asks for it when it first loads
# the calendar (the app password of the account, the one the server's
# vdirsyncer uses), and keeps it in the profile when the box in its question
# is ticked. A click on Waybar's clock runs `thunderbird -calendar`
# (waybar.nix). Without ravnix.calendar Thunderbird has no calendar of ours.
#
# THE LOOK (docs/style.md) is ./mail/style.nix, from the roles.
#
# EXCEPTIONS (docs/style.md, rule 9). The body of a message looks as its
# sender wrote it: on white in a light flavor, and adapted by Thunderbird
# itself in a dark one, where what the sender left open (ground, text, links)
# is from the roles. Radio buttons stay round, because that is how they differ
# from checkboxes.
{
  config,
  lib,
  ...
}:
let
  os = config;
  inherit (os.ravnix)
    mail
    calendar
    user
    theme
    ;
  profile = "ravnix";
  calendarUrl =
    name: "${lib.removeSuffix "/" calendar.caldavUrl}/calendars/${calendar.user}/${name}/";
  # Not the warm ones, which mean that something is wrong (docs/style.md).
  calendarColors = with theme.palette; [
    teal
    blue
    pink
    sky
    lavender
    sapphire
  ];
  primaries = lib.attrNames (lib.filterAttrs (_: account: account.primary) mail);

  orAddress = sender: if sender.login != null then sender.login else sender.address;
  signatureOf = sender: {
    text = sender.signature;
    showSignature = "append";
  };
  # Text by its name, and HTML otherwise (the options allow nothing else).
  signatureLink =
    id: sender:
    "signatures/${id}.${
      if lib.hasSuffix ".txt" (lib.toLower (toString sender.signatureFile)) then "txt" else "html"
    }";
  # The senders of an account, and itself, by the id home-manager gives their
  # identity (getId in its thunderbird.nix, which no option of it tells). An
  # id that is computed another way one day is missing here, and the build
  # stops instead of signing with the signature of another sender.
  identitiesOf =
    name: account:
    {
      ${builtins.hashString "sha256" name} = account;
    }
    // lib.mapAttrs' (
      _: sender: lib.nameValuePair (builtins.hashString "sha256" (sender.address + user.name)) sender
    ) account.senders;
  signatureFiles = lib.concatMapAttrs (
    name: account: lib.filterAttrs (_: sender: sender.signatureFile != null) (identitiesOf name account)
  ) mail;
  profileDir = ".thunderbird/${profile}";

  smtpOf = server: {
    inherit (server) host port;
    tls = {
      enable = true;
      useStartTls = server.starttls;
    };
  };

  style = import ./mail/style.nix {
    inherit lib;
    inherit (theme) palette roles;
  };
in
{
  config = lib.mkIf (mail != { }) {
    home-manager.users.${user.username} = {
      programs.thunderbird = {
        enable = true;
        profiles.${profile} = {
          isDefault = true;
          # The primary account is at the top, the others by name.
          accountsOrder = primaries ++ lib.subtractLists primaries (lib.attrNames mail);
          userChrome = style.chrome;
          userContent = style.content;
          settings = {
            # Nothing is reported to Mozilla or Thunderbird, and nothing is
            # fetched from them to be shown (the appeals and notes in the
            # window).
            "datareporting.healthreport.uploadEnabled" = false;
            "datareporting.policy.dataSubmissionEnabled" = false;
            "datareporting.usage.uploadEnabled" = false;
            "toolkit.telemetry.unified" = false;
            "mail.inappnotifications.enabled" = false;
            # Pictures and styles that a message loads from the web tell its
            # sender that it was read: blocked until you allow them, message
            # by message or for a sender.
            "mailnews.message_display.disable_remote_image" = true;
            "mailnews.start_page.enabled" = false;
            # The desktop is declared, so there is nothing to ask.
            "mail.shell.checkDefaultClient" = false;
            # No bar about the program's license at the first start; it stays
            # under Help, About.
            "mail.rights.override" = true;

            # Dates and times as the system writes them (LC_TIME), not as the
            # language of the program does.
            "intl.regional_prefs.use_os_locales" = true;

            # userChrome.css and userContent.css are read only with this.
            "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
            # Sway closes and moves windows; no buttons for it in the window.
            "mail.tabs.drawInTitlebar" = false;
            # Nothing moves (docs/style.md).
            "ui.prefersReducedMotion" = 1;
          };
        };
      };

      home.file = lib.mapAttrs' (
        id: sender:
        lib.nameValuePair "${profileDir}/${signatureLink id sender}" { source = sender.signatureFile; }
      ) signatureFiles;

      accounts.email.accounts = lib.mapAttrs (name: account: {
        primary = account.primary || lib.length (lib.attrNames mail) == 1;
        inherit (account) address;
        realName = user.name;
        userName = orAddress account;
        signature = signatureOf account;
        imap = {
          inherit (account.imap) host port;
          tls.enable = true;
        };
        smtp = smtpOf account.smtp;
        aliases = map (sender: {
          inherit (sender) address;
          realName = user.name;
          userName = orAddress sender;
          signature = signatureOf sender;
          smtp = smtpOf sender.smtp // {
            authentication = if sender.smtp.oauth2 then "xoauth2" else "plain";
          };
        }) (lib.attrValues account.senders);
        thunderbird = {
          enable = true;
          perIdentitySettings =
            id:
            let
              sender =
                (identitiesOf name account).${id}
                  or (throw "ravnix.mail.${name}: Thunderbird has an identity (${id}) that is none of the account's senders. Either accounts.email.accounts.${name}.aliases holds an address of its own, which belongs into ravnix.mail.${name}.senders, or home-manager changed how it numbers identities, and identitiesOf in modules/desktop/mail.nix has to follow");
            in
            {
              # `signature` is plain text, also where HTML was once ticked for
              # it in the window: home-manager writes this only when it is
              # true.
              "mail.identity.id_${id}.htmlSigFormat" = false;
              # An attached file wins over the text, so false has to be said.
              "mail.identity.id_${id}.attach_signature" = sender.signatureFile != null;
            }
            // lib.optionalAttrs (sender.signatureFile != null) {
              "mail.identity.id_${id}.sig_file" = "${
                os.home-manager.users.${user.username}.home.homeDirectory
              }/${profileDir}/${signatureLink id sender}";
              "mail.identity.id_${id}.sig_file-rel" = "[ProfD]${signatureLink id sender}";
            };
        };
      }) mail;

      # One name for it, whatever its address, user or calendar, so that its
      # id (home-manager hashes the name) and with it what Thunderbird stored
      # for it stay when those change. basePath is for khal and vdirsyncer
      # and not read here; the account has no local copy.
      accounts.calendar = lib.mkIf (calendar != null) {
        basePath = ".local/share/calendars";
        accounts = {
          nextcloud = {
            primary = true;
            remote = {
              type = "caldav";
              url = calendarUrl (
                if calendar.defaultCalendar != null then calendar.defaultCalendar else "personal"
              );
              userName = calendar.user;
            };
            thunderbird.enable = true;
          };
        }
        // lib.listToAttrs (
          lib.imap0 (
            i: name:
            lib.nameValuePair name {
              remote = {
                type = "caldav";
                url = calendarUrl name;
                userName = calendar.user;
              };
              thunderbird = {
                enable = true;
                readOnly = true;
                color = lib.elemAt calendarColors (lib.mod i (lib.length calendarColors));
              };
            }
          ) calendar.shownCalendars
        );
      };

      # A mailto: link in the browser writes a message.
      xdg.mimeApps.defaultApplications."x-scheme-handler/mailto" = [ "thunderbird.desktop" ];
    };
  };
}
