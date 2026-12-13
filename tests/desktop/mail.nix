# Mail in Thunderbird on the laptop (modules/desktop/mail.nix), evaluated with
# the template's me.nix and read from the files home-manager writes: the
# preferences in user.js are what Thunderbird starts with, so this checks
# them and not the options that make them.
#
#   - an account with two senders, one of them with OAuth2: three identities,
#     each with its own SMTP server and login, and one IMAP server;
#   - two senders on one SMTP host keep a login each, and so a password each;
#   - the signature of an account and of each sender arrives as it was typed,
#     as plain text, and one without a signature has none;
#   - a signature from a file is attached for that identity alone, from a link
#     in the profile whose name does not change with the file, and the path
#     Thunderbird stored for an earlier one is written over; every other
#     identity attaches none, whatever was chosen for it in the window;
#   - the only account is the default one without saying so;
#   - the ids of an account, its identities and its SMTP servers stay when an
#     account or a sender is added beside it (Thunderbird keeps its folders,
#     and what you set in its window, under them);
#   - nothing is reported, no remote content is loaded, no start page, no
#     question about the default client, no unified folders;
#   - dates and times follow the system's LC_TIME;
#   - Thunderbird opens mailto: links, and $mod+Shift+e goes to its window or
#     opens it;
#   - without an account there is no Thunderbird, no key and no handler;
#   - an address that is used twice is refused, whoever uses it;
#   - the server has no mail program at all: neither Thunderbird nor aerc.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  me = ../../templates/default/me.nix;
  template = (import me).ravnix;
  user = template.user.username;
  build =
    modules:
    (inputs.nixpkgs.lib.nixosSystem {
      modules = [
        me
        {
          nixpkgs.hostPlatform = system;
          system.stateVersion = "26.05";
        }
      ]
      ++ modules;
    }).config;
  withMail = mail: { ravnix.mail = lib.mkForce mail; };
  laptop =
    modules:
    build (
      [
        self.nixosModules.laptop
        self.nixosModules.hardware-ideapad-pro-5-16ahp9
      ]
      ++ modules
    );

  # Several lines, with what HTML, a string of the preferences file, Nix and a
  # shell would each read as their own.
  signature = ''
    Alice Example <alice@example.org>
    Tea & "coffee", isn't it? <b>5 > 4</b> &amp; C:\new $HOME ''${x} Ünal

      -- indented, after an empty line'';

  # A path of the flake, as ./signature.html is in a me.nix, and a string that
  # comes from a derivation.
  designed = ../options/fixtures/signature/alice.html;
  made = "${pkgs.writeText "club.TXT" "The club\n"}";

  main = {
    address = "alice@example.org";
    primary = true;
    login = "alice";
    inherit signature;
    imap.host = "imap.example.org";
    smtp.host = "smtp.example.org";
    senders = {
      office = {
        address = "office@example.org";
        signature = "The office\n";
        smtp = {
          host = "smtp.example.org";
          port = 587;
          starttls = true;
        };
      };
      web = {
        address = "alice@example.com";
        login = "alice.web@example.com";
        signatureFile = designed;
        smtp = {
          host = "smtp.example.com";
          oauth2 = true;
        };
      };
    };
  };
  club = {
    address = "club@example.net";
    imap.host = "imap.example.net";
    smtp.host = "smtp.example.net";
  };

  one = laptop [ (withMail { inherit main; }) ];
  # The same account, with another account that sorts before it and a sender
  # more.
  more = laptop [
    (withMail {
      a-club = club;
      main = lib.recursiveUpdate main {
        senders.a-first = {
          address = "first@example.org";
          smtp.host = "smtp.example.org";
        };
      };
    })
  ];
  # The only account, which does not say that it is primary.
  lone = laptop [
    (withMail {
      club = club // {
        signatureFile = made;
      };
    })
  ];
  none = laptop [ (withMail { }) ];
  server = build [
    self.nixosModules.server
    {
      # Just enough of a host for its configuration to evaluate.
      boot.loader.grub.enable = false;
      fileSystems."/" = {
        device = "none";
        fsType = "tmpfs";
      };
    }
    (withMail { inherit main; })
  ];
  # An address twice: an account's and a sender's of another account (in
  # other letters, which is the same address), and two senders'.
  twice = [
    (withMail {
      inherit main;
      club = club // {
        address = "Office@Example.org";
      };
    })
    (withMail {
      main = lib.recursiveUpdate main { senders.web.address = "office@example.org"; };
    })
    (withMail {
      main = lib.recursiveUpdate main { senders.web.address = "alice@example.org"; };
    })
  ];

  hm = c: c.home-manager.users.${user};
  failed = c: map (a: a.message) (lib.filter (a: !a.assertion) c.assertions);
  files = c: (hm c).home.file;
  profile = ".thunderbird/ravnix";

  # user_pref("NAME", VALUE); as NAME -> VALUE, the last one of a name, as
  # Thunderbird reads the file.
  prefsOf =
    c:
    let
      text = (files c)."${profile}/user.js".text or "";
      read = line: builtins.match ''user_pref\("([^"]+)", (.*)\);'' line;
    in
    lib.listToAttrs (
      lib.reverseList (
        map (m: lib.nameValuePair (lib.head m) (builtins.fromJSON (lib.last m))) (
          lib.filter (m: m != null) (map read (lib.splitString "\n" text))
        )
      )
    );

  p = prefsOf one;
  q = prefsOf more;
  l = prefsOf lone;

  # The ids Thunderbird goes by, found from the mail address.
  split = s: lib.filter (x: x != "") (lib.splitString "," s);
  identityOf =
    prefs: address:
    let
      found = lib.filter (
        k: lib.hasPrefix "mail.identity." k && lib.hasSuffix ".useremail" k && prefs.${k} == address
      ) (lib.attrNames prefs);
    in
    if lib.length found == 1 then
      lib.removeSuffix ".useremail" (lib.removePrefix "mail.identity." (lib.head found))
    else
      "${toString (lib.length found)} identities for ${address}";
  smtpOf =
    prefs: address: prefs."mail.identity.${identityOf prefs address}.smtpServer" or "no SMTP server";
  smtp = prefs: address: key: prefs."mail.smtpserver.${smtpOf prefs address}.${key}" or null;
  accountOf =
    prefs: address:
    let
      id = identityOf prefs address;
      found = lib.filter (
        k: builtins.match "mail\\.account\\.[^.]+\\.identities" k != null && lib.elem id (split prefs.${k})
      ) (lib.attrNames prefs);
    in
    if lib.length found == 1 then
      lib.removeSuffix ".identities" (lib.removePrefix "mail.account." (lib.head found))
    else
      "${toString (lib.length found)} accounts for ${address}";
  imap =
    prefs: address: key:
    prefs."mail.server.${
      prefs."mail.account.${accountOf prefs address}.server" or "no server"
    }.${key}" or null;

  expect =
    what: got: want:
    lib.optional (got != want) "${what} is ${builtins.toJSON got}, want ${builtins.toJSON want}";
  check = cond: msg: lib.optional (!cond) msg;

  addresses = [
    "alice@example.org"
    "office@example.org"
    "alice@example.com"
  ];
  # socketType and try_ssl: 2 is STARTTLS, 3 is TLS from the start.
  # authMethod: 3 is the password, 10 is OAuth2.
  servers = {
    "alice@example.org" = {
      hostname = "smtp.example.org";
      port = 465;
      try_ssl = 3;
      username = "alice";
      authMethod = 3;
    };
    "office@example.org" = {
      hostname = "smtp.example.org";
      port = 587;
      try_ssl = 2;
      username = "office@example.org";
      authMethod = 3;
    };
    "alice@example.com" = {
      hostname = "smtp.example.com";
      port = 465;
      try_ssl = 3;
      username = "alice.web@example.com";
      authMethod = 10;
    };
  };
  # Whether an identity attaches a file, and which: the preferences name a link
  # home-manager puts into the profile, by its path and, as Thunderbird stores
  # it and believes it first, relative to the profile.
  attached =
    c: prefs: address: suffix:
    let
      identity = "mail.identity.${identityOf prefs address}";
      name = "signatures/${lib.removePrefix "id_" (identityOf prefs address)}${suffix}";
    in
    {
      attach = prefs."${identity}.attach_signature" or null;
      file = prefs."${identity}.sig_file" or null;
      rel = prefs."${identity}.sig_file-rel" or null;
      source = toString ((files c)."${profile}/${name}".source or "no link");
    };
  attaches = c: prefs: address: suffix: source: {
    attach = true;
    file = "${(hm c).home.homeDirectory}/${profile}/signatures/${lib.removePrefix "id_" (identityOf prefs address)}${suffix}";
    rel = "[ProfD]signatures/${lib.removePrefix "id_" (identityOf prefs address)}${suffix}";
    source = toString source;
  };
  attachesNone = {
    attach = false;
    file = null;
    rel = null;
    source = "no link";
  };
  signatures = {
    "alice@example.org" = signature;
    "office@example.org" = "The office\n";
    "alice@example.com" = "";
  };
  quiet = {
    "datareporting.healthreport.uploadEnabled" = false;
    "datareporting.policy.dataSubmissionEnabled" = false;
    "datareporting.usage.uploadEnabled" = false;
    "toolkit.telemetry.unified" = false;
    "mail.inappnotifications.enabled" = false;
    "mailnews.message_display.disable_remote_image" = true;
    "mailnews.start_page.enabled" = false;
    "mail.shell.checkDefaultClient" = false;
    "toolkit.legacyUserProfileCustomizations.stylesheets" = true;
  };

  swayText = c: builtins.readFile (hm c).xdg.configFile."sway/config".source;
  lines = text: lib.splitString "\n" text;
  binds = c: lib.filter (l: lib.hasPrefix "bindsym $mod+Shift+e " l) (lines (swayText c));
  programs =
    c: map lib.getName ((hm c).home.packages ++ c.environment.systemPackages ++ c.users.users.${user}.packages);
  hasProgram = c: name: lib.elem name (programs c);
  handler = c: type: (hm c).xdg.mimeApps.defaultApplications.${type} or null;

  failures =
    expect "the laptop's failed assertions" (failed one) [ ]
    ++ check (hasProgram one "thunderbird") "Thunderbird is not installed on the laptop"
    # One IMAP server, the account's, and the senders below that account.
    ++ expect "the IMAP host" (imap p "alice@example.org" "hostname") "imap.example.org"
    ++ expect "the IMAP port" (imap p "alice@example.org" "port") 993
    ++ expect "the IMAP connection" (imap p "alice@example.org" "socketType") 3
    ++ expect "the IMAP login" (imap p "alice@example.org" "userName") "alice"
    ++ expect "the identities of the account, in number" (lib.length (
      split (p."mail.account.${accountOf p "alice@example.org"}.identities" or "")
    )) 3
    ++ expect "the first identity of the account" (lib.head (
      split (p."mail.account.${accountOf p "alice@example.org"}.identities" or "none")
    )) (identityOf p "alice@example.org")
    ++ lib.concatMap (
      a:
      expect "the account of ${a}" (accountOf p a) (accountOf p "alice@example.org")
      ++ expect "the name of ${a}" (p."mail.identity.${identityOf p a}.fullName" or null
      ) template.user.name
      ++ expect "the signature of ${a}" (p."mail.identity.${identityOf p a}.htmlSigText" or null
      ) signatures.${a}
      # Not set, it would be what was last ticked in the window.
      ++ expect "the signature of ${a} as HTML" (p."mail.identity.${identityOf p a}.htmlSigFormat" or null
      ) false
      ++ lib.concatLists (
        lib.mapAttrsToList (key: want: expect "${key} of ${a}" (smtp p a key) want) servers.${a}
      )
    ) addresses
    ++ expect "the signature file of the sender that has one" (attached one p "alice@example.com"
      ".html"
    ) (attaches one p "alice@example.com" ".html" designed)
    ++ expect "the signature file of the account without one" (attached one p "alice@example.org"
      ".html"
    ) attachesNone
    ++ expect "the signature file of the sender without one" (attached one p "office@example.org"
      ".html"
    ) attachesNone
    ++ expect "the signature file of an account, as text" (attached lone l "club@example.net" ".txt") (
      attaches lone l "club@example.net" ".txt" made
    )
    # A server of its own for each, so two logins on one host stay apart.
    ++ expect "the SMTP servers, in number" (lib.length (lib.unique (map (smtpOf p) addresses))) 3
    ++ expect "the listed SMTP servers" (lib.sort (a: b: a < b) (split (p."mail.smtpservers" or ""))) (
      lib.sort (a: b: a < b) (map (smtpOf p) addresses)
    )
    ++ expect "the default account" (p."mail.accountmanager.defaultaccount" or null) (
      accountOf p "alice@example.org"
    )

    # A single account is the primary one.
    ++ expect "the failed assertions with one account that is not primary" (failed lone) [ ]
    ++ expect "the default account with one account that is not primary" (l."mail.accountmanager.defaultaccount"
      or null
    ) (accountOf l "club@example.net")

    # Another account and another sender move no id.
    ++ expect "the larger laptop's failed assertions" (failed more) [ ]
    ++ expect "the accounts of the larger laptop, apart" (
      accountOf q "club@example.net" != accountOf q "alice@example.org"
    ) true
    ++ expect "the account's id beside another account" (accountOf q "alice@example.org") (
      accountOf p "alice@example.org"
    )
    ++ expect "the default account beside another account" (q."mail.accountmanager.defaultaccount" or null
    ) (accountOf p "alice@example.org")
    ++ lib.concatMap (
      a:
      expect "the identity of ${a} beside another account" (identityOf q a) (identityOf p a)
      ++ expect "the SMTP server of ${a} beside another account" (smtpOf q a) (smtpOf p a)
    ) addresses

    # What it is asked not to do.
    ++ lib.concatLists (lib.mapAttrsToList (key: want: expect key (p.${key} or null) want) quiet)
    ++ check (
      !lib.any (lib.hasInfix "smart") (lib.filter lib.isString (lib.attrValues p))
    ) "a unified folder is configured"

    ++ expect "dates by the system's LC_TIME" (p."intl.regional_prefs.use_os_locales" or null) true

    # The links and the key.
    ++ expect "the handler of mailto:" (handler one "x-scheme-handler/mailto") [ "thunderbird.desktop" ]
    ++ expect "the mail key" (binds one) [ "bindsym $mod+Shift+e exec $mail" ]
    ++ expect "the mail key's command" (lib.filter (lib.hasPrefix "set $mail ") (
      lines (swayText one)
    )) [
      "set $mail swaymsg -q '[app_id=\"^thunderbird$\" title=\"Mozilla Thunderbird$\"] focus' || gtk-launch thunderbird"
    ]

    # No account, no program.
    ++ expect "the failed assertions without an account" (failed none) [ ]
    ++ check (!hasProgram none "thunderbird") "Thunderbird is installed without an account"
    ++ expect "the handler of mailto: without an account" (handler none "x-scheme-handler/mailto") null
    ++ expect "the mail key without an account" (binds none) [ ]

    # An address is one sender's.
    ++ lib.concatMap (
      module:
      let
        said = failed (laptop [ module ]);
      in
      check (lib.any (
        m: lib.hasInfix "ravnix.mail" m && lib.hasInfix "more than once" m
      ) said) "an address that is used twice is accepted; failed: ${builtins.toJSON said}"
    ) twice

    # The server reads no mail.
    ++ expect "the server's failed assertions" (failed server) [ ]
    ++ lib.concatMap (
      name: check (!hasProgram server name) "the server has ${name}"
    ) [
      "aerc"
      "thunderbird"
    ]
    ++ expect "the server's mail accounts" (lib.attrNames (hm server).accounts.email.accounts) [ ];
in
pkgs.runCommand "desktop-mail" { } (
  if failures == [ ] then
    "touch $out"
  else
    ''
      printf '%s\n' ${lib.escapeShellArgs failures} >&2
      exit 1
    ''
)
