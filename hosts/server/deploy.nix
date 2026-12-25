# How a deploy logs in to the server: as root, over ssh, with a key from
# ravnix.server.deployKeys, and only from an address in
# ravnix.server.deployFrom. Each deploy key becomes a line of root's
# authorized keys with `from="ADDRESSES",restrict` in front of it: sshd
# takes the key only from those addresses, and the session gets no
# terminal and no forwarding of ports, agent or X11, which nixos-rebuild
# and nix copy do not need (tests/server/deploy-login-vm.nix, where a
# terminal and port forwarding are refused). A security key's line (sk-)
# also gets `verify-required`: sshd then takes only a signature made after
# the key's PIN, one PIN per login, and a security key made without
# `ssh-keygen -O verify-required` does not log in. With no deploy key, root
# takes no key at all.
#
# from= compares the address a connection comes from and nothing else. So
# the key does not get in from the server itself, from another host, or
# through a hop over another host (ssh -J), unless that host is one of
# deployFrom. It does not keep whoever holds the key from deploying from an
# allowed address, and whoever holds it is every process that runs as the
# deploying user on the deploying machine: whatever can read a key file or
# ask an agent there, and, with a security key, whatever rides a connection
# the user touched for. nixos-rebuild keeps one connection open for a whole
# deploy (its ControlMaster, a socket in the user's temporary directory)
# unless NIX_SSHOPTS="-o ControlPath=none" turns it off, at one touch per
# connection. So if the server may run commands as that user on the
# deploying machine, a login on the laptop for the server's agents for
# example, the server's agents can deploy too, and the deploy login no
# longer keeps them from root. The key has to stay off the server, and the
# best key is one a person has to unlock for every login: on a security
# key, with its PIN as well (ssh-keygen -t ed25519-sk -O verify-required),
# and no agent session in the deploying user's shell while a deploy runs.
# Where the private half lives is beyond what the configuration sees.
#
# What the configuration does see, it asserts, so that a host cannot open
# another way to root by accident: no deploy key is one the account logs in
# or signs with; root's keys are the deploy keys and no others, and sshd
# reads keys from the configuration alone (no ~/.ssh/authorized_keys, no
# other key file, no key command, no user CA for certificates and no
# included file, neither in the options nor in sshd's settings or extra
# configuration); neither the account nor root has a
# password in the configuration (one set by hand with passwd stays in
# /etc/shadow, since users.mutableUsers stays on: set none); Nix trusts root
# alone and checks signatures (trusted-users, extra-trusted-users,
# require-sigs, and nix.extraOptions with no such line and no file it
# includes); no sudo, sudo-rs or doas rule lets anyone in without a
# password; sudo takes no signature from an ssh agent for one, except, with
# a sudo key, a security key's signature (or that of the one plain key of
# use = "sudo-password", whose popup asks for huginn's password) through the
# laptop's forwarded agent in exactly the form modules/glue/sk-sudo.nix gives, with no sudo
# ticket (which says what that lets a process of the account do); and the account is in no group
# that is root by another door.
{
  config,
  options,
  lib,
  pkgs,
  modulesPath,
  ...
}:
let
  cfg = config.ravnix.server;
  user = config.ravnix.user.username;
  account = config.users.users.${user};
  root = config.users.users.root.openssh.authorizedKeys;

  # A security key's line also wants the PIN: with verify-required, sshd
  # takes only a signature the authenticator made after the PIN, so a key
  # made without `ssh-keygen -O verify-required` does not log in at all.
  lines = map (
    key:
    "from=\"${lib.concatStringsSep "," cfg.deployFrom}\",restrict${
      lib.optionalString (lib.hasPrefix "sk-" key) ",verify-required"
    } ${key}"
  ) cfg.deployKeys;

  # The key itself, the second word of a public key line: what makes two
  # lines the same key, whatever their comments.
  blob = line: lib.elemAt (lib.splitString " " line) 1;
  # Every word of the account's own key lines, options or not, and of its
  # signing key: a deploy key whose blob is among them is a key the account
  # logs in or signs with. (Key files the account names are not read.)
  accountWords = lib.concatMap (lib.splitString " ") (
    account.openssh.authorizedKeys.keys ++ [ config.ravnix.user.signingKey ]
  );
  accountsKeys = lib.filter (key: lib.elem (blob key) accountWords) cfg.deployKeys;

  # Groups whose members are root by another door: the disk devices, a
  # container or VM daemon that runs what they ask as root, and root's own
  # group.
  rootEquivalent = [
    "root"
    "disk"
    "docker"
    "lxd"
    "incus-admin"
    "libvirtd"
  ];
  groups = lib.unique (
    [ account.group ]
    ++ account.extraGroups
    ++ lib.attrNames (lib.filterAttrs (_: g: lib.elem user g.members) config.users.groups)
  );
  badGroups = lib.intersectLists rootEquivalent groups;

  # A user's ways to a password, each null on the server, for the account
  # and for root. A password set by hand (passwd) lives in /etc/shadow,
  # which users.mutableUsers keeps across deploys and no assertion sees.
  passwordsOf =
    u:
    lib.filter (option: u.${option} != null) [
      "hashedPassword"
      "password"
      "hashedPasswordFile"
      "initialPassword"
      "initialHashedPassword"
    ];
  passwords = passwordsOf account;
  rootPasswords = passwordsOf config.users.users.root;

  # Every way nix.conf can name a user Nix trusts or turn signatures off, and
  # a file it includes, which could do either out of sight.
  trustedUsers = config.nix.settings.trusted-users;
  extraTrustedUsers = config.nix.settings.extra-trusted-users or [ ];
  trustedLine = lib.hasInfix "trusted-users" config.nix.extraOptions;
  sigsLine = lib.hasInfix "require-sigs" config.nix.extraOptions;
  includes = lib.filter (line: builtins.match "[[:space:]]*!?include([[:space:]].*)?" line != null) (
    lib.splitString "\n" config.nix.extraOptions
  );

  sshd = config.services.openssh;
  # sshd takes the first value of a keyword, case-insensitively, and reads
  # services.openssh.settings before extraConfig, which starts with the
  # module's own AuthorizedKeysFile line: a key source anywhere else wins
  # over it, a Match block included. TrustedUserCAKeys lets in any
  # certificate of that CA naming root, without from= or restrict; an
  # Include brings in lines no assertion sees.
  keySourceKeywords = [
    "authorizedkeysfile"
    "authorizedkeyscommand"
    "trustedusercakeys"
    "include"
  ];
  keySourceSettings = lib.filter (name: lib.elem (lib.toLower name) keySourceKeywords) (
    lib.attrNames (lib.filterAttrs (_: value: value != null) sshd.settings)
  );
  keySourceLines = lib.filter (
    line:
    builtins.match "[[:space:]]*(authorizedkeysfile|authorizedkeyscommand|trustedusercakeys|include)([[:space:]=].*)?" (lib.toLower line)
    != null
  ) (lib.splitString "\n" sshd.extraConfig);

  # Users that are root by themselves or by a group: root, whoever has uid 0,
  # and the members of wheel and of rootEquivalent. A user this configuration
  # does not know counts as one.
  leadsToRoot =
    name:
    let
      other = config.users.users.${name} or null;
      othersGroups = [
        other.group
      ]
      ++ other.extraGroups
      ++ lib.attrNames (lib.filterAttrs (_: g: lib.elem name g.members) config.users.groups);
    in
    other == null
    || name == "root"
    || other.uid == 0
    || lib.intersectLists ([ "wheel" ] ++ rootEquivalent) othersGroups != [ ];
  # A sudoers text that lets someone in without a password: a NOPASSWD tag,
  # or authentication turned off. One form of rule passes, because it leads
  # to no root: one named user may start one program of the store, given with
  # its full path and no wildcard, as one other named user who is not root by
  # any door. A rule spelled in any other way does not pass, nor does any in
  # a text with a line continued by a backslash, which could join two lines.
  passwordless =
    text:
    let
      passes =
        line:
        let
          other = builtins.match "[a-z_][a-z0-9_-]*[[:space:]]+ALL=\\(([a-z_][a-z0-9_-]*)\\)[[:space:]]+NOPASSWD: /nix/store/[a-z0-9]{32}-[A-Za-z0-9/._+-]+[[:space:]]*" line;
        in
        other != null && !lib.hasInfix ".." line && !leadsToRoot (lib.head other);
    in
    lib.hasInfix "!authenticate" text
    || lib.any (line: lib.hasInfix "NOPASSWD" line && !(passes line && !lib.hasInfix "\\\n" text)) (
      lib.splitString "\n" text
    );
  # pam_rssh, in the one form modules/glue/sk-sudo.nix gives it and no
  # other: only with a sudo key (ravnix.skAgent.keys, use = "sudo" or
  # "sudo-password"), and then only in sudo's PAM file, once, as nixpkgs'
  # pam_rssh with the root-owned store file /etc/ravnix/sudo-keys that holds
  # exactly the sudo keys, each a security key's but for at most one plain
  # key of use = "sudo-password", and the forwarded agent's socket of the account's fixed
  # uid. Everything else would let sudo take a signature from an agent the
  # account controls, or from a key without a touch: the account's login
  # keys, a file or command the account can steer, SSH_AUTH_SOCK (rbw's
  # agent, which signs without a touch), another socket. The PAM files are
  # read as written, so a text that replaces the rules is seen too, and only
  # what comes before a # counts: PAM takes the rest as a comment. A line
  # continued by a backslash is refused, words inside a bracketed argument
  # count for nothing, the settings are compared themselves, and
  # /etc/pam.d/sudo must be the text read. And sudo
  # must be nixpkgs' sudo (sudo-rs reads the same PAM file) with no ticket,
  # so that each sudo asks the laptop: every timestamp_timeout in its
  # sudoers is `Defaults timestamp_timeout=0` (a later one, or one for a
  # user, a group or a command, would win), sudoers includes no other file,
  # and /etc/sudoers is security.sudo's text and nothing else.
  skAgent = config.ravnix.skAgent;
  # The key file's keys: the security keys of use = "sudo", then the keys of
  # use = "sudo-password". Of all of them, one at most may be no security
  # key's, and only one of use = "sudo-password" (the plain key huginn's
  # password stands in for the touch with, modules/glue/sk-sudo.nix).
  fileKeys = lib.filter (k: k.use == "sudo") skAgent.keys ++ lib.filter (k: k.use == "sudo-password") skAgent.keys;
  sudoKeys = map (k: k.publicKey) fileKeys;
  plainFileKeys = lib.filter (k: !isSecurityKey k.publicKey) fileKeys;
  plainOk = lib.length plainFileKeys <= 1 && lib.all (k: k.use == "sudo-password") plainFileKeys;
  inherit (import ../../modules/options/types.nix { inherit lib; }) isSecurityKey;
  bareKey = key: lib.concatStringsSep " " (lib.take 2 (lib.splitString " " key));
  rssh = config.security.pam.rssh;
  rsshSo = "${pkgs.pam_rssh}/lib/libpam_rssh.so";
  agentSocket = "/run/user/${toString account.uid}/${skAgent.socket}";
  pamFiles =
    lib.mapAttrsToList (name: svc: {
      inherit name;
      inherit (svc) text;
    }) (lib.filterAttrs (_: svc: svc.enable && svc.text != null) config.security.pam.services)
    ++ map (file: {
      name = lib.removePrefix "pam.d/" (etcPlace file.target);
      inherit (file) text;
    }) (lib.filter (file: lib.hasPrefix "pam.d/" (etcPlace file.target) && file.enable && file.text != null) (lib.attrValues config.environment.etc));
  # A PAM file's lines as PAM reads them: what comes before a #, and a line
  # that ends in a backslash joined with the next, as one line that is
  # marked continued.
  pamLines =
    text:
    let
      continues = line: builtins.match ".*[\\][[:space:]]*" line != null;
      step =
        acc: line:
        if acc.open then
          {
            lines = lib.init acc.lines ++ [
              {
                text = (lib.last acc.lines).text + line;
                continued = true;
              }
            ];
            open = continues line;
          }
        else
          {
            lines = acc.lines ++ [
              {
                text = line;
                continued = continues line;
              }
            ];
            open = continues line;
          };
    in
    (lib.foldl' step {
      lines = [ ];
      open = false;
    } (map (line: lib.head (lib.splitString "#" line)) (lib.splitString "\n" text))).lines;
  rsshLines = lib.concatMap (
    file:
    map (line: {
      inherit (file) name;
      inherit (line) continued;
      # The arguments PAM reads, with a space at the end to match a word.
      args = "${line.text} ";
    }) (lib.filter (line: lib.hasInfix "rssh" line.text) (pamLines file.text))
  ) pamFiles;
  occurrences = word: text: lib.length (lib.splitString word text) - 1;
  # The arguments outside brackets: PAM takes [ ... ] (with \] for a ]) as
  # one argument, so words inside one, in cue_prompt's text say, set
  # nothing. A [ left over is a bracket PAM would read to the end.
  unbracketed =
    args:
    lib.concatStringsSep " " (lib.filter builtins.isString (builtins.split "\\[([^]\\\\]|\\\\.)*]" args));
  rsshLineOk =
    l:
    let
      words = unbracketed l.args;
    in
    l.name == "sudo"
    && !l.continued
    && lib.hasPrefix "auth sufficient ${rsshSo} " l.args
    && !lib.hasInfix "[" words
    && occurrences "auth_key_file=" words == 1
    && lib.hasInfix " auth_key_file=/etc/ravnix/sudo-keys " words
    && occurrences "ssh_agent_addr=" words == 1
    && lib.hasInfix " ssh_agent_addr=${agentSocket} " words
    && !lib.hasInfix "authorized_keys_command" l.args;
  # The settings themselves, pam_rssh's and those of sudo's rule, which
  # nixpkgs writes into the line.
  settingsOk = lib.all (
    settings:
    (settings.auth_key_file or null) == "/etc/ravnix/sudo-keys"
    && (settings.ssh_agent_addr or null) == agentSocket
    && (settings.authorized_keys_command or null) == null
  ) [
    rssh.settings
    (config.security.pam.services.sudo.rules.auth.rssh.settings or { })
  ];
  # /etc/pam.d/sudo is the text read above: nixpkgs' PAM module alone puts
  # it there, and nothing replaces /etc/pam.d as a whole.
  pamSudoOk = etcOnlyFrom "pam.d/sudo" "security/pam.nix" && etcAt "pam.d" == [ ];
  sudoKeysFile = pkgs.writeText "ravnix-sudo-keys" (lib.concatLines (map bareKey sudoKeys));
  keyFiles = lib.filter (
    file: file.enable && lib.elem file.target [
      "ravnix"
      "ravnix/sudo-keys"
    ]
  ) (lib.attrValues config.environment.etc);
  keyFileOk =
    map (file: file.target) keyFiles == [ "ravnix/sudo-keys" ]
    && (lib.head keyFiles).mode == "symlink"
    && "${(lib.head keyFiles).source}" == "${sudoKeysFile}";

  # Where /etc/NAME comes from: the files of the modules that define
  # environment.etc.NAME, through mkIf, mkMerge and priorities, and the names
  # of the entries that land at the same place ("pam.d//sudo" and
  # "./pam.d/sudo" are pam.d/sudo). etcOnlyFrom holds when nixpkgs' MODULE
  # alone defines it, so what the options say is what /etc holds.
  etcFlat =
    v:
    let
      type = v._type or null;
    in
    if type == "override" || type == "order" then
      etcFlat v.content
    else if type == "if" then
      (if v.condition then etcFlat v.content else [ ])
    else if type == "merge" then
      lib.concatMap etcFlat v.contents
    else
      [ v ];
  etcDefiners =
    name:
    lib.unique (
      map (d: d.file) (
        lib.filter (
          d: lib.any (v: builtins.isAttrs v && v ? ${name}) (etcFlat d.value)
        ) options.environment.etc.definitionsWithLocations
      )
    );
  etcPlace =
    target: lib.concatStringsSep "/" (lib.filter (p: p != "" && p != ".") (lib.splitString "/" target));
  etcAt =
    place:
    lib.attrNames (lib.filterAttrs (_: f: f.enable && etcPlace f.target == place) config.environment.etc);
  etcOnlyFrom =
    name: module: etcAt name == [ name ] && etcDefiners name == [ "${toString modulesPath}/${module}" ];

  # sudoers as sudo reads it, a line continued by a backslash joined.
  sudoersLines = lib.splitString "\n" (builtins.replaceStrings [ "\\\n" ] [ " " ] sudo.configFile);
  ticketLines = lib.filter (lib.hasInfix "timestamp_timeout") sudoersLines;
  sudoersIncludes = lib.filter (
    line: builtins.match "[[:space:]]*[@#]include(dir)?([[:space:]].*)?" line != null
  ) sudoersLines;
  noTicket =
    ticketLines != [ ]
    && lib.all (
      line:
      builtins.match "[[:space:]]*Defaults[[:space:]]+timestamp_timeout[[:space:]]*=[[:space:]]*0[[:space:]]*" line != null
    ) ticketLines
    && sudoersIncludes == [ ]
    && etcOnlyFrom "sudoers" "security/sudo.nix";

  nixpkgsSudo = sudo.enable && !sudoRs.enable;
  rsshProblems =
    if sudoKeys == [ ] then
      lib.optional (rssh.enable || rsshLines != [ ]) "pam_rssh with no sudo key"
    else
      lib.optional (!plainOk) "a sudo key that is no security key's, other than one plain key of use = \"sudo-password\""
      ++ lib.optional (account.uid == null) "users.users.${user}.uid is not set"
      ++ lib.optional (!nixpkgsSudo) "sudo is not nixpkgs' sudo (security.sudo on, security.sudo-rs off)"
      ++ lib.optional (nixpkgsSudo && !noTicket) "sudo may keep a ticket (every timestamp_timeout in its sudoers is to be Defaults timestamp_timeout=0, with no file included, and /etc/sudoers security.sudo's)"
      ++ lib.optional (lib.length rsshLines != 1 || !lib.all rsshLineOk rsshLines) "not one pam_rssh line, for sudo, in the one form"
      ++ lib.optional (lib.any (l: l.continued) rsshLines) "a pam_rssh line continued on the next (a backslash at its end)"
      ++ lib.optional (!settingsOk) "security.pam.rssh.settings, or those of sudo's rule, do not name /etc/ravnix/sudo-keys and the forwarded socket alone, without a key command"
      ++ lib.optional (!pamSudoOk) "/etc/pam.d/sudo is not security.pam.services.sudo's (another module defines it, or another entry of environment.etc lands on it or on /etc/pam.d)"
      ++ lib.optional (!keyFileOk) "/etc/ravnix/sudo-keys is not the store file of exactly the sudo keys";
  rsshOk = rsshProblems == [ ];

  sudo = config.security.sudo;
  sudoRs = config.security.sudo-rs;
  doas = config.security.doas;
in
{
  services.openssh.settings.PermitRootLogin = "prohibit-password";
  # Keys come from the configuration alone: a key in ~/.ssh/authorized_keys
  # would take no from= and no restrict, and an agent could plant one for
  # the account.
  services.openssh.authorizedKeysInHomedir = false;
  users.users.root.openssh.authorizedKeys.keys = lines;

  assertions = [
    {
      assertion = accountsKeys == [ ];
      message = "ravnix.server.deployKeys holds a key of the account (one it logs in with, or ravnix.user.signingKey): ${toString accountsKeys}. A deploy key is root's; give it a key of its own that the account and its agent never hold.";
    }
    {
      assertion =
        lib.subtractLists lines root.keys == [ ]
        && root.keyFiles == [ ]
        && sshd.authorizedKeysFiles == [ "/etc/ssh/authorized_keys.d/%u" ]
        && sshd.authorizedKeysCommand == "none"
        && keySourceSettings == [ ]
        && keySourceLines == [ "AuthorizedKeysFile /etc/ssh/authorized_keys.d/%u" ];
      message = "root takes a key that is not in ravnix.server.deployKeys: through users.users.root.openssh.authorizedKeys, a key file sshd reads besides /etc/ssh/authorized_keys.d (services.openssh.authorizedKeysInHomedir or authorizedKeysFiles), services.openssh.authorizedKeysCommand, or AuthorizedKeysFile, AuthorizedKeysCommand, TrustedUserCAKeys (certificates, which take no from= or restrict) or an Include in services.openssh.settings or extraConfig (a Match block included). Put deploy keys in ravnix.server.deployKeys, which limits each to ravnix.server.deployFrom.";
    }
    {
      assertion = passwords == [ ];
      message = "the account ${user} has a password (users.users.${user}.${lib.concatStringsSep ", " passwords}). With one, wheel's sudo opens with it, and an agent that runs as the account can catch it the first time it is typed. Leave the account without; the way into a server that refuses every key is the hypervisor's guest agent.";
    }
    {
      assertion = rootPasswords == [ ];
      message = "root has a password (users.users.root.${lib.concatStringsSep ", " rootPasswords}). Typed into su in a session of the account, an agent can catch it, as it can the account's. Leave root without; the way into a server that refuses every key is the hypervisor's guest agent. In a NixOS test, the test framework sets users.users.root.hashedPasswordFile to an empty password: set it to lib.mkForce null there.";
    }
    {
      assertion = config.nix.settings.require-sigs != false && !sigsLine;
      message = "require-sigs is off (nix.settings.require-sigs, or a require-sigs line in nix.extraOptions). Nix then takes unsigned store paths from every user, the right that makes a trusted user root: an agent on the server could put a path of its own into the next system. Keep it on; root, whom Nix trusts, copies unsigned paths with --no-check-sigs.";
    }
    {
      assertion = includes == [ ];
      message = "nix.extraOptions includes another file (${lib.concatStringsSep "; " includes}), which could name trusted users or turn require-sigs off where the server's assertions cannot see it. Put trusted-users and require-sigs in nix.settings; a secret such as access-tokens goes outside the store, in root's ~/.config/nix/nix.conf or the NIX_CONFIG of the unit that needs it, never in nix.settings or nix.extraOptions, which end up in the world-readable store.";
    }
    {
      assertion = trustedUsers == [ "root" ] && extraTrustedUsers == [ ] && !trustedLine;
      message = "Nix trusts more users than root: trusted-users is ${toString trustedUsers}${
        lib.optionalString (extraTrustedUsers != [ ]) ", extra-trusted-users is ${toString extraTrustedUsers}"
      }${
        lib.optionalString trustedLine ", and nix.extraOptions has a trusted-users line"
      }. A trusted Nix user can have the daemon run code as root; deploy as root instead (ravnix.server.deployKeys).";
    }
    {
      assertion = !(sudo.enable && (!sudo.wheelNeedsPassword || passwordless sudo.configFile));
      message = "sudo lets someone in without a password (wheelNeedsPassword, a NOPASSWD rule, or !authenticate). Only a rule for one program of the store as one named user without a way to root may do that. On the server any other makes the account root, and with it every agent; deploy as root instead (ravnix.server.deployKeys).";
    }
    {
      assertion = !(sudoRs.enable && (!sudoRs.wheelNeedsPassword || passwordless sudoRs.configFile));
      message = "sudo-rs lets someone in without a password (wheelNeedsPassword, a NOPASSWD rule, or !authenticate). Only a rule for one program of the store as one named user without a way to root may do that. On the server any other makes the account root; deploy as root instead (ravnix.server.deployKeys).";
    }
    {
      assertion =
        !(
          doas.enable
          && (
            !doas.wheelNeedsPassword
            || lib.any (r: r.noPass or false) doas.extraRules
            || lib.hasInfix "nopass" doas.extraConfig
          )
        );
      message = "doas lets someone in without a password (wheelNeedsPassword, noPass, or nopass). On the server that makes the account root; deploy as root instead (ravnix.server.deployKeys).";
    }
    {
      assertion = !config.security.pam.sshAgentAuth.enable;
      message = "security.pam.sshAgentAuth lets sudo take a signature from the ssh agent instead of a password, from keys the account can add and from the agent the caller names. On the server the agent is the account's, so that makes the account root. For sudo by the security key, give a key of ravnix.skAgent.keys use = \"sudo\" (modules/glue/sk-sudo.nix).";
    }
    {
      assertion = rsshOk;
      message = "security.pam.rssh is on in a form other than modules/glue/sk-sudo.nix gives it: ${lib.concatStringsSep "; " rsshProblems}. pam_rssh is allowed only with a sudo key (ravnix.skAgent.keys with use = \"sudo\", each a security key's, sk- in its type word and its base64 alike, and beside them at most one plain key, of use = \"sudo-password\"), and then only for sudo, once, as auth sufficient ${rsshSo}, with auth_key_file=/etc/ravnix/sudo-keys (the store file of exactly those keys, a link, root's) and ssh_agent_addr=${agentSocket} (the forwarded agent, with users.users.${user}.uid set), no key command, and in no other PAM file, and with nixpkgs' sudo keeping no ticket (Defaults timestamp_timeout=0), so that every sudo asks the laptop. Any other form lets sudo take a signature the account controls: from its own keys or a file or command it steers, from SSH_AUTH_SOCK (rbw's agent, which signs without a touch), or from a key that needs no touch. Found: ${
        if rsshLines == [ ] then "no pam_rssh line" else lib.concatMapStringsSep "; " (l: "${l.name}: ${l.args}") rsshLines
      }.";
    }
    {
      assertion = badGroups == [ ];
      message = "the account ${user} is in ${toString badGroups}, which is root by another door. Leave it out of the group on the server.";
    }
  ];
}
