# The terminal glue (modules/glue/terminal.nix) on the two shapes, evaluated
# as the private flake builds them, with the template's values and with the
# values a user may leave null. tests/glue/reconnect.nix runs both ends in
# VMs; this checks what a VM cannot vary:
#
#   - the laptop's main key runs ravnix-terminal, the main connection is a
#     unit of the graphical session that restarts forever and forwards both
#     sockets, the laptop's herdr reads the server's settings, and the
#     laptop runs a herdr server of its own (Local), which the graphical
#     session starts and does not end, while the server's runs from boot;
#   - what ssh makes of the generated block (`ssh -G`, which connects
#     nowhere): the NetBird address and the account, the key of its own and
#     no agent, a host key that is checked, pinned or not, the keepalive, no
#     prompt; with herdr's own configuration in front, as herdr runs ssh
#     for the saved server, the block's keepalive and host key check still win; without
#     an identity file, ssh's defaults and the agent stay; a key whose path
#     has a space and a % is the file at that path;
#   - against an sshd in the build sandbox, which takes no login there (the
#     sandbox's account has no shell), so what it tells is how far ssh got:
#     without a pinned host key, the laptop's main connection and the
#     server's machine in herdr stop at the host key until ~/.ssh/known_hosts has the server's
#     under ravnix-server, remember none, and go on to log in once it has;
#     with a pinned one, a key in ~/.ssh/known_hosts does not count; and the
#     main connection checks the host key even when the user's ssh
#     configuration says not to;
#   - the laptop warns while the server's host key is not pinned;
#   - the server's herdr settings are the laptop's and the shell of its
#     panes, merged key by key, and the shared ones set no shell;
#   - ghostty writes OSC 52 into the clipboard and does not let a pane read
#     it, and each ghostty is its own process;
#   - the server takes the key for a shell and forwarding and nothing more,
#     and drops a client that has gone quiet; without the key, none.
{
  self,
  inputs,
  lib,
  pkgs,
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
  laptop =
    modules:
    build (
      [
        self.nixosModules.laptop
        self.nixosModules.hardware-ideapad-pro-5-16ahp9
      ]
      ++ modules
    );
  server = modules: build ([ self.nixosModules.server ] ++ modules);

  hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnlyNotARealHostKeyExampleOnlyNotAReal";
  h = laptop [ ];
  pinned = laptop [ { ravnix.serverAccess.hostKey = lib.mkForce hostKey; } ];
  noKey = laptop [ { ravnix.serverAccess.identityFile = lib.mkForce null; } ];
  # A path with a space and a %, which ssh_config splits and expands unless
  # it is quoted and escaped. /build is the sandbox's home, where the check
  # puts a key.
  spacedKey = "/build/my keys/ravnix%server";
  spaced = laptop [ { ravnix.serverAccess.identityFile = lib.mkForce spacedKey; } ];
  m = server [ ];
  mNoKey = server [ { ravnix.serverAccess.publicKey = lib.mkForce null; } ];

  hm = c: c.home-manager.users.${user};
  units = c: (hm c).systemd.user.services;
  homeNamed = name: c: lib.filter (p: lib.getName p == name) (hm c).home.packages;
  text = p: p.text or "";
  plain = builtins.unsafeDiscardStringContext;
  infix = a: b: lib.hasInfix (plain a) (plain b);
  execOf = u: lib.concatStringsSep " " (lib.toList u.Service.ExecStart);
  check = cond: msg: lib.optional (!cond) msg;
  # Whether a command's text sets NAME to a word that matches the regex
  # VALUE (./terminal/scripts.nix fills each in as a shell word, which
  # lib.escapeShellArg leaves unquoted when it needs no quotes).
  sets =
    name: value: t:
    builtins.match "(.*\n)?${name}='?${value}'?\n.*" (plain t) != null;

  connection = (units h).ravnix-connection or null;
  localHerdr = (units h).herdr-server or null;
  connectionText = lib.concatMapStrings text (homeNamed "ravnix-connection" h);
  terminalText = lib.concatMapStrings text (homeNamed "ravnix-terminal" h);
  mailText = lib.concatMapStrings text (homeNamed "ravnix-mail" h);
  ghostty = (hm h).programs.ghostty.settings;
  herdrLaptop = (hm h).programs.herdr.settings;
  herdrServer = (hm m).programs.herdr.settings;
  pinWarnings = c: lib.filter (lib.hasPrefix "ravnix.serverAccess.hostKey is null") c.warnings;
  keyLine = "restrict,port-forwarding,pty ${template.serverAccess.publicKey}";
  forwardingKeys =
    c:
    lib.filter (k: lib.hasInfix "port-forwarding" k) c.users.users.${user}.openssh.authorizedKeys.keys;

  failures =
    # The laptop.
    check (
      infix "/bin/ravnix-terminal" h.ravnix.desktop.terminal.main
      && lib.hasPrefix "ghostty -e " h.ravnix.desktop.terminal.main
    ) "the main key does not run ravnix-terminal in ghostty: ${h.ravnix.desktop.terminal.main}"
    # The mail key: aerc on the server, in a ghostty of its own, built the
    # way the main key is (a store path of the command, after `ghostty -e `).
    ++ check (
      infix "/bin/ravnix-mail" (toString h.ravnix.desktop.terminal.mail)
      && lib.hasPrefix "ghostty -e " (toString h.ravnix.desktop.terminal.mail)
    ) "the mail key does not run ravnix-mail in ghostty: ${toString h.ravnix.desktop.terminal.mail}"
    ++ check (
      sets "alias" "ravnix-server" mailText && sets "ssh" "/nix/store/[a-z0-9]{32}-openssh-[^/]*/bin/ssh" mailText
    ) "ravnix-mail does not run ssh for ravnix-server"
    ++ check (
      m.ravnix.desktop.terminal.mail == null
    ) "the server has a mail key: ${toString m.ravnix.desktop.terminal.mail}"
    ++ check (
      h.ravnix.desktop.terminal.plain == "env NO_MUX=1 ghostty"
    ) "the second key is not the desktop's local shell: ${h.ravnix.desktop.terminal.plain}"
    # What the two commands do is tests/glue/terminal-scripts.nix's; here,
    # that the laptop's are built for the alias and with the real programs.
    ++ check (
      sets "alias" "ravnix-server" terminalText && sets "herdr" "/nix/store/[a-z0-9]{32}-herdr-[^/]*/bin/herdr" terminalText
    ) "ravnix-terminal does not run herdr for ravnix-server"
    ++ check (
      sets "label" "muninn" terminalText && sets "session" "default" terminalText
    ) "ravnix-terminal does not save the server as muninn, session default"
    # Local in the main key's window: the laptop's own herdr server, kept
    # across a switch, with the panes' shell. It starts after the graphical
    # session's target, when the user manager has Sway's WAYLAND_DISPLAY for
    # the panes to inherit, and no stop of a target reaches it: leaving Sway
    # does not stop it.
    ++ check (localHerdr != null) "the laptop has no herdr-server unit"
    ++ check (
      localHerdr != null
      && localHerdr.Service.Restart == "always"
      && localHerdr.Unit.X-SwitchMethod == "keep-old"
      && lib.hasSuffix "/herdr server" (execOf localHerdr)
    ) "the laptop's herdr server does not stay up, or a switch ends it"
    ++ check (
      localHerdr != null
      && lib.toList localHerdr.Install.WantedBy == [ "graphical-session.target" ]
      && lib.toList (localHerdr.Unit.After or [ ]) == [ "graphical-session.target" ]
    ) "the laptop's herdr server starts before the graphical session, so its panes have no WAYLAND_DISPLAY"
    ++ check (
      localHerdr != null
      && lib.all (key: !(localHerdr.Unit ? ${key})) [
        "PartOf"
        "BindsTo"
        "Requires"
        "Requisite"
      ]
    ) "the end of the graphical session ends the laptop's herdr server and its panes"
    ++ check (
      (units m).herdr-server.Install.WantedBy == [ "default.target" ]
      && !((units m).herdr-server.Unit ? After)
    ) "the server's herdr server does not run from boot"
    ++ check (
      localHerdr != null && lib.any (lib.hasPrefix "SHELL=/") localHerdr.Service.Environment
    ) "the laptop's herdr server has no shell for its panes"
    ++ check (
      sets "alias" "ravnix-server" connectionText && sets "ssh" "/nix/store/[a-z0-9]{32}-openssh-[^/]*/bin/ssh" connectionText
    ) "ravnix-connection does not run ssh for ravnix-server"
    ++ check (connection != null) "the laptop has no ravnix-connection unit"
    ++ check (
      connection != null && connection.Install.WantedBy == [ "graphical-session.target" ]
    ) "the main connection is not part of the graphical session"
    ++ check (
      connection != null
      && connection.Service.Restart == "always"
      && connection.Unit.StartLimitIntervalSec == 0
    ) "the main connection gives up"
    ++ check (
      connection != null && lib.hasSuffix "/bin/ravnix-connection" (plain (execOf connection))
    ) "the main connection does not run ravnix-connection"
    ++ lib.concatMap (s: check (infix s connectionText) "the main connection does not forward ${s}") [
      h.ravnix.link.socket
      h.ravnix.skAgent.socket
      "ExitOnForwardFailure=yes"
      "ControlMaster=no"
    ]
    ++ check (
      h.ravnix.link.socket == "ravnix-link.sock" && h.ravnix.skAgent.socket == "sk-agent.sock"
    ) "a socket's name changed: ${h.ravnix.link.socket}, ${h.ravnix.skAgent.socket}"
    # The server's settings are the shared ones with the panes' shell merged
    # in key by key: a `terminal` table of the shared settings keeps its
    # other keys on the server, and the shared settings never set the shell,
    # which the server's would replace without a word.
    ++ check (
      herdrServer == lib.recursiveUpdate herdrLaptop {
        terminal.default_shell = herdrServer.terminal.default_shell or null;
      }
    ) "the server's herdr settings are not the laptop's with the shell merged in"
    ++ check (
      !(herdrLaptop.terminal or { } ? default_shell)
    ) "the shared herdr settings set the panes' shell, which the server's replaces"
    ++ check (
      herdrServer.terminal.default_shell or null != null
    ) "the server's herdr has no shell of its panes"
    # Unpinned, the laptop says so; pinned, it does not.
    ++ check (
      lib.length (pinWarnings h) == 1 && lib.hasInfix "ssh_host_ed25519_key.pub" (lib.head (pinWarnings h ++ [ "" ]))
    ) "the laptop does not warn, naming the file to copy, while serverAccess.hostKey is null"
    ++ check (pinWarnings pinned == [ ]) "the laptop warns with a pinned host key"
    ++ check (
      lib.toList (ghostty.clipboard-write or [ ]) == [ "allow" ]
    ) "ghostty does not write OSC 52 into the clipboard"
    ++ check (
      lib.toList (ghostty.clipboard-read or [ ]) == [ "deny" ]
    ) "ghostty lets a pane read the clipboard"
    ++ check (
      lib.toList (ghostty.gtk-single-instance or [ ]) == [ false ]
    ) "ghostty hands a second window to the first process"
    ++ check (forwardingKeys h == [ ]) "the laptop takes the server's key"
    ++ check ((units m) ? ravnix-connection == false) "the server runs the main connection"
    ++ check (homeNamed "ravnix-terminal" m == [ ]) "the server has ravnix-terminal"

    # The server.
    ++ check (
      forwardingKeys m == [ keyLine ]
    ) "the server does not take the laptop's key as ${keyLine}: ${toString (forwardingKeys m)}"
    ++ check (forwardingKeys mNoKey == [ ]) "a server without serverAccess.publicKey takes a key for it"
    ++ check (
      m.services.openssh.settings.ClientAliveInterval == 10
      && m.services.openssh.settings.ClientAliveCountMax == 3
    ) "the server's sshd keeps a vanished client"
    ++ check (m.services.openssh.settings.StreamLocalBindUnlink or false
    ) "the server's sshd keeps a stale forwarded socket";

  sshConfig = c: (hm c).home.file.".ssh/config".source;
  ssh = lib.getExe' pkgs.openssh "ssh";
  laptopConnection = c: lib.getExe (lib.head (homeNamed "ravnix-connection" c));
  # The herdr that ravnix-terminal runs, which saves the server and
  # connects it (modules/glue/terminal/scripts.nix).
  laptopHerdr = lib.getExe pkgs.herdr;
in
pkgs.runCommand "glue-terminal-shapes"
  {
    nativeBuildInputs = [
      pkgs.openssh
      pkgs.util-linux
    ];
  }
  ''
      # Every check runs, and says what it found: no -e, which stdenv sets.
      set +e -uo pipefail
      failed=0
      fail() { echo "FAIL: $*" >&2; failed=1; }
      for f in ${lib.escapeShellArgs failures}; do fail "$f"; done
      # The sandbox's home is ssh's ~ (the account's home in /etc/passwd).
      export HOME=$TMPDIR
      [ "$HOME" = /build ] || fail "the sandbox's home is $HOME, not /build, where the key of spacedKey is"
      # ssh -G prints what it would use, and connects nowhere. It refuses a
      # file that is neither root's nor the user's, as the store's files are
      # in the sandbox, so it reads copies, each Include pointed at its copy.
      # An Include line names every file after it (home-manager joins the
      # Includes of the laptop's modules on one line), so each is copied and
      # the line is written again with the copies, in the same order. A store
      # path holds no space, so the line splits on whitespace. Each copy is
      # named by mktemp: a counter would not survive the subshell of $(...),
      # and two copies from one line would share a name.
      local_copy() {
        local out line inc copies incs
        out=$(mktemp "$PWD/copy-XXXXXX")
        : >"$out"
        while IFS= read -r line; do
          if [[ $line == Include\ * ]]; then
            copies=
            read -ra incs <<<"''${line#Include }"
            for inc in "''${incs[@]}"; do
              copies="$copies $(local_copy "$inc")"
            done
            line="Include$copies"
          fi
          printf '%s\n' "$line" >>"$out"
        done <"$1"
        chmod 600 "$out"
        echo "$out"
      }
      effective() { ${ssh} -F "$(local_copy "$1")" -G ravnix-server; }
      has() { grep -qxF -- "$2" <<<"$1" || fail "$3: no '$2' in: $1"; }
      hasnt() { ! grep -qxF -- "$2" <<<"$1" || fail "$3: '$2' in: $1"; }

      g=$(effective ${sshConfig h}) || fail "ssh refuses the laptop's configuration: $g"
      has "$g" "hostname ${template.server.netbirdAddress}" "the server's NetBird address"
      has "$g" "user ${user}" "the account"
      has "$g" "identityfile ${template.serverAccess.identityFile}" "the key of its own"
      has "$g" "identitiesonly yes" "only that key"
      has "$g" "identityagent none" "no agent"
      has "$g" "hostkeyalias ravnix-server" "the host key's name"
      has "$g" "stricthostkeychecking true" "without a pinned host key, one that is checked"
      has "$g" "batchmode yes" "no prompt"
      has "$g" "serveraliveinterval 1" "the keepalive"
      has "$g" "serveralivecountmax 3" "the keepalive's count"
      has "$g" "forwardagent no" "no agent forwarding"
      hasnt "$g" "remoteforward" "the terminal's connection forwards a socket"

      # As herdr runs ssh for the saved server: its configuration includes the user's
      # first and adds its own keepalive behind it.
      printf 'Include %s\nServerAliveInterval 15\nServerAliveCountMax 4\n' ${sshConfig h} >herdr-config
      g=$(effective herdr-config) || fail "ssh refuses herdr's configuration: $g"
      has "$g" "serveraliveinterval 1" "herdr's keepalive wins over the block's"
      has "$g" "identityagent none" "herdr's ssh asks an agent"
      has "$g" "stricthostkeychecking true" "herdr's ssh takes a host key unchecked"

      g=$(effective ${sshConfig pinned}) || fail "ssh refuses the pinned configuration: $g"
      has "$g" "stricthostkeychecking true" "the pinned host key"
      grep -qx 'userknownhostsfile /nix/store/[^ ]*-ravnix-server-known-hosts' <<<"$g" || fail "no pinned known_hosts: $g"
      known=$(sed -n 's/^userknownhostsfile //p' <<<"$g")
      grep -qxF "ravnix-server ${hostKey}" "$known" || fail "the pinned file is not the host key: $(cat "$known")"

      g=$(effective ${sshConfig noKey}) || fail "ssh refuses the configuration without a key: $g"
      hasnt "$g" "identityagent none" "without an identity file, the agent is refused"
      hasnt "$g" "identitiesonly yes" "without an identity file, ssh's own keys are refused"
      has "$g" "hostname ${template.server.netbirdAddress}" "the server's address without an identity file"

      # A key at a path with a space and a %: ssh reads the configuration,
      # and loads the file at exactly that path (ProxyCommand false: it
      # loads the keys and connects nowhere).
      mkdir -p "$(dirname ${lib.escapeShellArg spacedKey})"
      ssh-keygen -q -t ed25519 -N "" -f ${lib.escapeShellArg spacedKey}
      g=$(effective ${sshConfig spaced}) || fail "ssh refuses a key path with a space and a %: $g"
      has "$g" "identityfile /build/my keys/ravnix%%server" "the key path with a space and a %"
      loaded=$(${ssh} -v -F "$(local_copy ${sshConfig spaced})" -o ProxyCommand=false ravnix-server true 2>&1)
      # type -1 is a file that is not there; ssh ends its lines with CR LF.
      grep -qE '^debug1: identity file /build/my keys/ravnix%server type [0-9]+.?$' <<<"$loaded" ||
        fail "ssh does not load the key at the path with a space and a %: $loaded"

      # --- an sshd in the sandbox ----------------------------------------
      mkdir -p /build/sshd /build/run /build/.ssh
      ssh-keygen -q -t ed25519 -N "" -f /build/sshd/host
      printf '%s\n' 'ListenAddress 127.0.0.1:2222' 'HostKey /build/sshd/host' \
        'PidFile /build/sshd/pid' 'StrictModes no' 'UsePAM no' 'PerSourcePenalties no' \
        'LogLevel VERBOSE' >/build/sshd/config
      ${lib.getExe' pkgs.openssh "sshd"} -D -e -f /build/sshd/config 2>>/build/sshd/log &
      sshd=$!
      for _ in $(seq 50); do grep -q 'Server listening' /build/sshd/log && break; sleep 0.1; done
      grep -q 'Server listening' /build/sshd/log || fail "sshd does not start: $(cat /build/sshd/log)"
      serverKey="ravnix-server $(cat /build/sshd/host.pub)"

      # try KIND CONFIG [BEFORE]: the laptop's ravnix-connection (KIND
      # connection) of a configuration, or herdr saving the server as the
      # main key's window does (machine), for 3 s, against the sshd, with ~/.ssh/config pointing ravnix-server at
      # it, BEFORE in front of the configuration. What it said is in
      # $said, what sshd logged in $logged.
      try() {
        { printf 'Host ravnix-server\n  HostName 127.0.0.1\n  Port 2222\n%s\n' "''${3:-}"
          printf 'Include %s\n' "$(local_copy "$2")"; } >/build/.ssh/config
        chmod 600 /build/.ssh/config
        : >/build/sshd/log
        case $1 in
          connection) XDG_RUNTIME_DIR=/build/run timeout 3 "$4" >/build/said 2>&1 ;;
          machine) XDG_RUNTIME_DIR=/build/run timeout 3 "$4" machine add ravnix-server \
              --remote-session default --label muninn </dev/null >/build/said 2>&1 ;;
        esac
        said=$(cat /build/said)
        logged=$(cat /build/sshd/log)
        printf -- '--- %s of %s\n%s\n--- sshd:\n%s\n' "$1" "$2" "$said" "$logged"
      }
      # stopped_at_the_host_key WHAT: ssh reached the sshd and went no
      # further than its host key: no user named, nothing remembered.
      stopped_at_the_host_key() {
        grep -q 'Connection from 127.0.0.1' <<<"$logged" || fail "$1: never reached the sshd: $said"
        grep -qF 'Host key verification failed' <<<"$said" || fail "$1: no refused host key: $said"
        ! grep -qi 'user' <<<"$logged" || fail "$1: got past the host key to a login: $logged"
        [ ! -s /build/.ssh/known_hosts ] || fail "$1: remembered a host key: $(cat /build/.ssh/known_hosts)"
      }
      past_the_host_key() {
        ! grep -qF 'Host key verification failed' <<<"$said" || fail "$1: the host key is refused: $said"
        grep -q 'Invalid user ${user}' <<<"$logged" || fail "$1: no login after the host key: $logged"
      }

      rm -f /build/.ssh/known_hosts
      try connection ${sshConfig h} "" ${laptopConnection h}
      stopped_at_the_host_key "the main connection without a pinned or known host key"
      rm -f /build/.ssh/known_hosts
      try machine ${sshConfig h} "" ${laptopHerdr}
      stopped_at_the_host_key "the saved server without a pinned or known host key"
      rm -f /build/.ssh/known_hosts
      try connection ${sshConfig h} "Host *
        StrictHostKeyChecking no" ${laptopConnection h}
      stopped_at_the_host_key "the main connection when the user's ssh configuration says StrictHostKeyChecking no"

      printf '%s\n' "$serverKey" >/build/.ssh/known_hosts
      try connection ${sshConfig h} "" ${laptopConnection h}
      past_the_host_key "the main connection with the server's key in ~/.ssh/known_hosts"
      try machine ${sshConfig h} "" ${laptopHerdr}
      past_the_host_key "the saved server with the server's key in ~/.ssh/known_hosts"

      try connection ${sshConfig pinned} "" ${laptopConnection pinned}
      grep -qF 'Host key verification failed' <<<"$said" ||
        fail "a pinned host key gives way to one in ~/.ssh/known_hosts: $said"
      ! grep -qi 'user' <<<"$logged" || fail "a pinned host key gives way to one in ~/.ssh/known_hosts: $logged"

      kill "$sshd" 2>/dev/null || true
      [ "$failed" = 0 ] || exit 1
      touch $out
  ''
