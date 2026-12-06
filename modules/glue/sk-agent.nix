# The security key for git, used from the server: git and ssh on muninn sign
# in to the git hosts with the key handles of a dedicated agent on huginn,
# whose socket the main connection forwards. Every signature takes an Allow
# in a popup on the laptop that names the key, then a touch on the security
# key, so the server can use the key only while someone is there to answer.
# A key whose use is "sudo" or "sudo-password" is loaded the same way, the
# latter under the comment "ravnix-password: LABEL", so that its popup asks
# for the laptop's password; ssh offers neither to a git host, and the
# server's sudo asks for them (modules/glue/sk-sudo.nix). The values are ravnix.skAgent
# (modules/options/sk-agent.nix); which end a host is comes from
# ravnix.shape, and a host does nothing for an end it is not.
#
# The laptop end. sk-agent, a user unit from the start of the user's session,
# runs ssh-agent on $XDG_RUNTIME_DIR/sk-agent.sock (mode 600), a socket of its
# own: not SSH_AUTH_SOCK, which on both hosts is rbw's agent
# (modules/common/rbw.nix) and keeps the keys that need no touch (commit
# signing, the servers), and not any other. It refuses to load a PKCS#11 or
# FIDO library that a client names (-P none): the socket is reachable from the
# server, and the security key needs only ssh's own FIDO support.
# sk-agent-keys, bound to it, loads the handles of ravnix.skAgent.keys into it
# each time it starts, and only those: it empties the agent first, and loads a
# handle only if the public half of the file is the listed one. A handle that
# is missing, unreadable, has a passphrase (nobody is there to type it) or is
# another key is left out, and the unit fails naming it, while the agent keeps
# the others. A socket left behind by an agent that was killed is removed
# before the next one starts, since ssh-agent will not bind over it.
#
# Every key is loaded with confirm (ssh-add -c), so before each signature
# the agent runs its SSH_ASKPASS, ravnix-tap-ask's askpass
# (tools/ravnix-tap-ask), with SSH_ASKPASS_PROMPT=confirm and one argument,
# and signs only when it exits 0 and prints nothing or "yes" (readpass.c,
# ask_permission). SSH_ASKPASS_REQUIRE=force, since without it ssh-agent
# runs no askpass while neither DISPLAY nor WAYLAND_DISPLAY is set, and
# refuses; the popup finds the session itself. The argument is ssh-agent's
# own text (ssh-agent.c, confirm_key):
#
#   Allow use of key COMMENT?
#   Key fingerprint SHA256:....
#
# with a third line only for a key loaded with a destination (ssh-add -h),
# which these are not. COMMENT is the comment the key was loaded with, which
# ssh-add takes from the file it reads (its name, if the file has none) and
# has no option to replace. So the loader gives each key its label there:
# it copies the handle into a directory of its own in $XDG_RUNTIME_DIR
# (mode 700), checks the public half of the copy against the listed one,
# sets the copy's comment to the label (ssh-keygen -c), loads the copy and
# removes it; the handle itself is read once and never written. A
# certificate beside a handle (HANDLE-cert.pub) is not loaded with it.
# SSH_ASKPASS is a program that ssh-agent runs with the prompt alone, so it
# is a two-line script that execs `ravnix-tap-ask askpass`; exec keeps the
# popup the process that ssh-agent ends with SIGTERM when it is done with it.
#
# For a key that wants a touch, ssh-agent also runs the same askpass while
# it waits for the touch, as a notice that it ends itself: with
# SSH_ASKPASS_PROMPT=none and "Confirm user presence for key TYPE SHA256:..."
# (readpass.c, notify_start, as forced as the confirm). What the askpass
# shows for that is ravnix-tap-ask's to decide; its answer counts for
# nothing.
#
# The forward is not made here. The main connection (modules/glue/
# terminal.nix, Task 5.2) forwards ravnix.skAgent.socket as it forwards
# ravnix.link.socket, with absolute paths, as ssh needs them:
#
#   RemoteForward /run/user/<uid on muninn>/sk-agent.sock
#                 /run/user/<uid on huginn>/sk-agent.sock
#
# sshd never removes a forwarded socket when the connection ends, so the
# server's sshd replaces one that is in the way (StreamLocalBindUnlink),
# and the next connection can forward it again.
#
# The local agent. ssh on the laptop itself reaches the hosts of
# ravnix.laptop.gitKeys (modules/desktop/git-hosts.nix) through a second
# agent, built by the same code and loaded the same way, with confirm:
# sk-agent-local on $XDG_RUNTIME_DIR/sk-agent-local.sock
# (ravnix.skAgent.localSocket), and its loader sk-agent-local-keys. So the
# laptop's own git gets the same popup before the touch. It is an agent of
# its own, not sk-agent, so that its popup names the laptop, and a popup
# open for the laptop's git does not hold up a signature the server waits
# for (an agent answers one request at a time). It is never forwarded: the
# main connection forwards ravnix.skAgent.socket alone, so the server
# cannot reach it. It runs on the laptop shape when gitKeys is not empty,
# with or without ravnix.skAgent.keys, and holds each handle of gitKeys
# once, in the order of the first host that names it (Nix orders the hosts
# by name). Its labels name the laptop by networking.hostName: a handle that
# ravnix.skAgent.keys lists with use = "git" is loaded under that label
# followed by " (HOSTNAME)"; any other under "git from HOSTNAME: " followed
# by the hosts it logs in to, joined by ", ". Neither can start with
# "ravnix-password: ", so no popup of this agent asks for the password. A
# handle that ravnix.skAgent.keys lists is checked against the public half
# listed there; for any other the loader checks only that it reads without
# a passphrase.
#
# The server end. For the hosts of ravnix.skAgent.hosts, the user's
# ~/.ssh/config begins with an Include of the configuration below, ahead of
# every block another module or the user adds there, since ssh takes the
# first value it finds for each option. Both of its blocks are `Match host`
# with the same list, which ssh compares without regard to case, as DNS
# does: a `Host` line would let GitHub.com past the second block while the
# first one caught it.
#
#   - IdentityAgent is the forwarded socket, at /run/user/%i (the path the
#     forward writes, also where XDG_RUNTIME_DIR is unset), so neither
#     SSH_AUTH_SOCK (rbw's agent) nor any other agent is asked;
#     IdentitiesOnly and an IdentityFile for the public half of each listed
#     key whose use is "git" make ssh offer those keys and no other the
#     agent holds (a sudo key is never offered to a git host), and none of
#     the server's default key files (~/.ssh/id_*); only publickey
#     authentication is tried, so nothing asks for a password.
#   - A Match exec runs sk-agent-check before ssh connects, and only for
#     those hosts. While the laptop's agent is not there, it says why, naming
#     the laptop, and the Match sends ssh to a ProxyCommand that exits at
#     once, with ssh's own messages off: ssh fails within a few seconds,
#     before any connection, and git with it. A wrapper around ssh would
#     miss every caller that does not go through it (git with GIT_SSH unset
#     runs ssh from the PATH, and so do other tools); ssh_config is what
#     they all read. A test of the socket file alone (`test -S`) would pass
#     a socket that a dropped connection left behind, so the check asks the
#     agent for its keys, with a timeout of 3 s for a laptop that sleeps
#     behind a forward that is still up. It refuses, each with its own
#     message: no socket; a socket nobody answers on; no answer in time (a
#     laptop asleep or offline, or an agent busy with another signature:
#     ssh-agent answers one request at a time, and a security key's
#     signature holds it until the popup's answer and the touch); an agent
#     with no key, or a locked one; a forward with no agent behind it
#     (sk-agent not running); an agent with none of the listed git keys.
#
# What still gets past both blocks, since ssh matches the name it was given
# and no other:
#   - the name with a trailing dot (github.com.), an address of the host,
#     and an ssh alias whose HostName is a listed host (`Host gh` with
#     `HostName github.com`): list such a name or address in
#     ravnix.skAgent.hosts too, or do not write one;
#   - an IdentityFile from any later block that matches these hosts (a
#     `Host *` of the user's own): ssh adds every IdentityFile it finds, and
#     IdentitiesOnly lets it offer each one. No ravnix module sets one.
#   - what the command line overrides: -F, which leaves out ~/.ssh/config and
#     its Include; -o IdentityAgent= naming rbw's agent, together with
#     -o IdentitiesOnly=no or an IdentityFile for a vault key (its public
#     half, or its path with the .pub beside it: -o IdentityFile=, a later
#     block's, or -i naming the .pub; IdentitiesOnly yes still lets ssh offer
#     that key), and, while the laptop is away, with a ProxyCommand or a -J
#     of its own (-o ProxyCommand=none will do, -o ProxyJump=none will not);
#     GIT_SSH_COMMAND, which carries any of those. Alone, -o IdentityAgent=
#     fails closed: the second block's IdentitiesOnly yes and its
#     security-key IdentityFiles still apply, so ssh offers no key that agent
#     holds, and the first block refuses first while the laptop is away.
#
# Except for the second bullet's IdentityFile on its own, each of these
# reaches the agent of SSH_AUTH_SOCK or, with -o IdentityAgent=, the one it
# names. On the server SSH_AUTH_SOCK is rbw's: modules/common/rbw.nix puts
# it into the session variables, which ~/.bashrc reads in every bash shell
# of the user (modules/common/bash.nix), and into the user manager. rbw's
# agent serves every SSH key item of the vault without a touch, so if the
# vault holds a key the git host accepts, such a command logs in without one
# while the vault is unlocked.
# modules/workbench/ssh-agent.nix says so for the server, and so does
# "The vault and the keys" in modules/workbench/README.md.
#
# Left as it is: the rest of ssh's configuration, and every other host. What
# a signature needs is asked for on the laptop, not on the server: first the
# popup, which names the key by its label (a git push and a sudo on the
# server look the same to the agent, so the label is what tells them apart),
# then, after Allow, the touch, which the key's light asks for. Meanwhile
# git on the server waits quietly; after Deny its ssh fails with "Permission
# denied (publickey)", as the agent refused the signature.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.ravnix.skAgent;
  shape = config.ravnix.shape;
  openssh = config.programs.ssh.package;

  laptop = shape == "laptop" && cfg.keys != [ ];
  gitHosts = config.ravnix.laptop.gitKeys;
  local = shape == "laptop" && gitHosts != { };
  # What the popups call the laptop; an empty networking.hostName would
  # leave "git: GitHub ()" and "git from : ...".
  hostName = if config.networking.hostName == "" then "this laptop" else config.networking.hostName;
  server = shape == "server" && cfg.hosts != [ ];

  # A public key as ssh-add -L and ssh-keygen -y print it, without the
  # comment: its type and its base64.
  bare = key: lib.concatStringsSep " " (lib.take 2 (lib.splitString " " key));
  # The keys ssh on the server offers the git hosts: a sudo key is not one.
  gitKeys = lib.filter (k: k.use == "git") cfg.keys;
  gitListed = map (k: bare k.publicKey) gitKeys;
  isSecurityKey = k: (import ../options/types.nix { inherit lib; }).isSecurityKey k.publicKey;
  typeOf = key: lib.head (lib.splitString " " key);

  # The comment each key is loaded under. The password key's carries the
  # prefix that makes ravnix-tap-ask ask for the laptop's password instead
  # of Allow/Deny (tools/ravnix-tap-ask): a key some other client adds with
  # that prefix is asked for the password for its own key, which signs
  # nothing the server's sudo accepts.
  comment = k: if k.use == "sudo-password" then "ravnix-password: ${k.label}" else k.label;
  # The order the loader adds the keys in, which is the agent's: the
  # password key after every other, wherever the list names it. pam_rssh on
  # the server tries the keys in the agent's order (modules/glue/sk-sudo.nix),
  # so with the security key plugged in its signature is asked for first and
  # the password popup never comes up.
  loaded =
    lib.filter (k: k.use != "sudo-password") cfg.keys ++ lib.filter (k: k.use == "sudo-password") cfg.keys;

  # What each agent loads, in order: the handle, its public half as
  # `bare` gives it ("" for none to check against) and the comment its
  # popup names it by.
  keys = map (k: {
    inherit (k) handle;
    publicKey = bare k.publicKey;
    label = comment k;
  }) loaded;
  localKeys = map (
    handle:
    let
      listedAs = lib.filter (k: k.handle == handle) cfg.keys;
      git = lib.findFirst (k: k.use == "git") null listedAs;
      hosts = lib.filter (host: lib.elem handle gitHosts.${host}) (lib.attrNames gitHosts);
    in
    {
      inherit handle;
      publicKey =
        if git != null then
          bare git.publicKey
        else if listedAs != [ ] then
          bare (lib.head listedAs).publicKey
        else
          "";
      label =
        if git != null then
          "${git.label} (${hostName})"
        else
          "git from ${hostName}: ${lib.concatStringsSep ", " hosts}";
    }
  ) (lib.unique (lib.concatLists (lib.attrValues gitHosts)));

  # The loader of the agent NAME: it empties the agent at the socket it is
  # given and loads KEYS into it, each with confirm.
  loadFor =
    name: keys:
    pkgs.writeShellApplication {
      name = "${name}-load";
      runtimeInputs = [
        openssh
        pkgs.coreutils
      ];
      text = ''
        sock=$1
        export SSH_AUTH_SOCK=$sock
        # Nobody is there to type a passphrase: a handle that wants one fails.
        export SSH_ASKPASS_REQUIRE=never
        handles=(${lib.escapeShellArgs (map (k: k.handle) keys)})
        publics=(${lib.escapeShellArgs (map (k: k.publicKey) keys)})
        # One label a line, as a label is one line: words, whatever they hold.
        mapfile -t labels <${pkgs.writeText "${name}-labels" (lib.concatLines (map (k: k.label) keys))}

        say() { printf '${name}-keys: %s\n' "$*" >&2; }

        # The agent's process is up; its socket may not be there yet. ssh-add
        # -l exits 2 while nothing answers, 1 for an empty agent.
        rc=2
        for _ in $(seq 100); do
          rc=0
          ssh-add -l >/dev/null 2>&1 || rc=$?
          [ "$rc" = 2 ] || break
          sleep 0.05
        done
        if [ "$rc" = 2 ]; then
          say "nothing answers at $sock"
          exit 1
        fi

        # The list and nothing else, also when this runs on an agent that has
        # been running: a key added by hand goes.
        if ! ssh-add -D >/dev/null 2>&1; then
          say "the agent at $sock does not let its keys go; it may be locked (ssh-add -X unlocks it)"
          exit 1
        fi

        # Where each handle is copied to be given its label, the user's alone.
        copies=$(mktemp -d "''${sock%/*}/${name}-load.XXXXXX")
        trap 'rm -rf "$copies"' EXIT

        failed=0
        for i in "''${!handles[@]}"; do
          handle=''${handles[i]}
          if [ ! -f "$handle" ] || [ ! -r "$handle" ]; then
            say "$handle is missing or unreadable, so its key is not loaded"
            failed=1
            continue
          fi
          # The handle is read once, into the copy; what is checked, labelled
          # and loaded is the copy, so a handle replaced meanwhile changes
          # nothing.
          copy=$copies/$i
          if ! install -m 600 "$handle" "$copy"; then
            say "$handle could not be copied, so its key is not loaded"
            failed=1
            continue
          fi
          if ! got=$(ssh-keygen -y -f "$copy" </dev/null 2>&1); then
            say "$handle cannot be read as a key without a passphrase (''${got//$'\n'/ }), so it is not loaded"
            rm -f "$copy"
            failed=1
            continue
          fi
          got=$(printf '%s\n' "$got" | tail -n 1 | cut -d ' ' -f 1,2)
          if [ -n "''${publics[i]}" ] && [ "$got" != "''${publics[i]}" ]; then
            say "$handle is not the key ravnix.skAgent.keys lists for it (its public half is $got), so it is not loaded"
            rm -f "$copy"
            failed=1
            continue
          fi
          if ! ssh-keygen -q -c -C "''${labels[i]}" -P "" -f "$copy" </dev/null >/dev/null; then
            say "$handle could not be given its label in a copy, so it is not loaded"
            rm -f "$copy" "$copy.pub"
            failed=1
            continue
          fi
          if ! ssh-add -q -c "$copy" </dev/null; then
            say "ssh-add did not load $handle"
            failed=1
          fi
          rm -f "$copy" "$copy.pub"
        done
        exit "$failed"
      '';
    };

  # The user units of one agent: NAME runs ssh-agent on %t/SOCKET, and
  # NAME-keys loads KEYS into it.
  agentUnits =
    {
      name,
      socket,
      keys,
      description,
    }:
    {
      ${name} = {
        Unit = {
          Description = description.agent;
          Wants = [ "${name}-keys.service" ];
        };
        Service = {
          Type = "simple";
          # One that was killed leaves its socket, and ssh-agent will not
          # bind over it.
          ExecStartPre = "${pkgs.coreutils}/bin/rm -f %t/${socket}";
          ExecStart = "${openssh}/bin/ssh-agent -D -P none -a %t/${socket}";
          # The popup before each signature, also with no display in
          # the unit's environment.
          Environment = [
            "SSH_ASKPASS=${askpass}"
            "SSH_ASKPASS_REQUIRE=force"
          ];
          Restart = "always";
          RestartSec = 1;
        };
        Install.WantedBy = [ "default.target" ];
      };
      "${name}-keys" = {
        Unit = {
          Description = description.loader;
          # Stopped with the agent, restarted with it, and started
          # again with each new agent, which holds nothing.
          BindsTo = [ "${name}.service" ];
          PartOf = [ "${name}.service" ];
          After = [ "${name}.service" ];
          # Each new agent needs its keys, however often it starts: a
          # loader restarted by hand a few times, or an agent started
          # again after reset-failed, would otherwise hit the loader's
          # start limit. The agent's own limit bounds how often it runs.
          StartLimitIntervalSec = 0;
        };
        Service = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${lib.getExe (loadFor name keys)} %t/${socket}";
        };
      };
    };

  check = pkgs.writeShellApplication {
    name = "sk-agent-check";
    runtimeInputs = [
      openssh
      pkgs.coreutils
    ];
    text = ''
      sock=$1
      host=$2
      listed=(${lib.escapeShellArgs gitListed})

      refuse() {
        printf 'sk-agent: ssh to %s needs the security key at the laptop, huginn, and %s\n' "$host" "$1" >&2
        exit 1
      }

      [ -e "$sock" ] ||
        refuse "huginn is not connected: there is no agent at $sock. Open the main terminal on huginn, then try again."

      # The keys go to standard output, ssh-add's complaints to standard
      # error; both are read, since exit 1 is both "no identities" and a
      # forward with no agent behind it ("error fetching identities").
      rc=0
      held=$(SSH_AUTH_SOCK=$sock timeout -k 1 3 ssh-add -L 2>&1) || rc=$?
      case $rc in
      0) ;;
      1)
        case $held in
        *"no identities"*) refuse "huginn's agent holds no key, or is locked. On huginn, systemctl --user status sk-agent-keys says why." ;;
        *) refuse "the forward is up, and no agent answers behind it: sk-agent is not running on huginn. On huginn, systemctl --user status sk-agent says why." ;;
        esac
        ;;
      124 | 137) refuse "huginn does not answer at $sock within 3 s: it is asleep or offline, or its agent is waiting for its popup or a touch for another signature." ;;
      *) refuse "huginn is not connected: nothing answers at $sock, the connection that forwarded it is gone. Open the main terminal on huginn, then try again." ;;
      esac

      while read -r type key _; do
        for want in "''${listed[@]}"; do
          [ "$type $key" != "$want" ] || exit 0
        done
      done <<<"$held"
      refuse "huginn's agent holds none of the keys of ravnix.skAgent.keys for git. On huginn, systemctl --user restart sk-agent loads them again."
    '';
  };

  # ssh-agent runs SSH_ASKPASS with the prompt as its one argument, so the
  # subcommand needs a program of its own.
  askpass = pkgs.writeShellScript "sk-agent-askpass" ''
    exec ${lib.getExe' pkgs.ravnix.ravnix-tap-ask "ravnix-tap-ask"} askpass "$@"
  '';

  socketOnServer = "/run/user/%i/${cfg.socket}";
  identityFiles = lib.imap0 (
    i: k: pkgs.writeText "sk-agent-key-${toString i}.pub" "${k.publicKey}\n"
  ) gitKeys;
  sshConfig = pkgs.writeText "sk-agent-ssh-config" (
    lib.concatLines (
      [
        "# ravnix: the git hosts sign in with the security key at the laptop,"
        "# through its forwarded agent (modules/glue/sk-agent.nix)."
        ''Match host ${lib.concatStringsSep "," cfg.hosts} !exec "${lib.getExe check} ${socketOnServer} %h"''
        "  ProxyCommand ${pkgs.coreutils}/bin/false"
        "  LogLevel QUIET"
        "Match host ${lib.concatStringsSep "," cfg.hosts}"
        "  IdentityAgent ${socketOnServer}"
        "  IdentitiesOnly yes"
      ]
      ++ map (file: "  IdentityFile ${file}") identityFiles
      ++ [
        "  PreferredAuthentications publickey"
        "  PasswordAuthentication no"
        "  KbdInteractiveAuthentication no"
      ]
    )
  );
in
{
  config = lib.mkMerge [
    {
      warnings = lib.optionals (laptop || server) (
        lib.concatLists (
          lib.imap0 (
            i: k:
            # The password key is plain by design (modules/glue/sk-sudo.nix).
            lib.optional (!isSecurityKey k && k.use != "sudo-password") "ravnix.skAgent.keys[${toString i}].publicKey is an ${typeOf k.publicKey} key${
              lib.optionalString (lib.hasPrefix "sk-" (typeOf k.publicKey)) " whose base64 holds another type"
            }, not a security key's: the server can sign in with it through the laptop's agent without a touch."
          ) cfg.keys
        )
      );
    }

    # ravnix-tap-ask's askpass refuses a prompt over 400 bytes, and ssh-agent's
    # is "Allow use of key LABEL?\nKey fingerprint SHA256:<43 characters>.":
    # a label past 300 bytes (many hosts on one handle) would leave a key
    # that can never be allowed.
    {
      assertions = lib.optionals local (
        map (k: {
          assertion = builtins.stringLength k.label <= 300;
          message = "ravnix.laptop.gitKeys: the label of ${k.handle} in sk-agent-local is ${toString (builtins.stringLength k.label)} bytes, over the 300 that keep the prompt within ravnix-tap-ask's limit of 400: list fewer hosts for that handle, or give it a short label in ravnix.skAgent.keys.";
        }) localKeys
      );
    }

    # The password key signs without the security key's touch: a gitKeys
    # handle that is its handle is signed on Allow alone.
    {
      warnings = lib.optionals local (
        map (
          k:
          "ravnix.laptop.gitKeys names ${k.handle}, the handle of the ravnix.skAgent.keys entry whose use is \"sudo-password\": the local agent signs with it on Allow alone, with no touch and no password."
        ) (lib.filter (k: k.use == "sudo-password" && lib.elem k.handle (lib.concatLists (lib.attrValues gitHosts))) cfg.keys)
      );
    }

    (lib.mkIf laptop {
      home-manager.sharedModules = [
        {
          systemd.user.services = agentUnits {
            name = "sk-agent";
            inherit (cfg) socket;
            inherit keys;
            description = {
              agent = "ssh-agent for the security key's handles alone (ravnix.skAgent)";
              loader = "Load the security key's handles into sk-agent";
            };
          };
        }
      ];
    })

    (lib.mkIf local {
      home-manager.sharedModules = [
        {
          systemd.user.services = agentUnits {
            name = "sk-agent-local";
            socket = cfg.localSocket;
            keys = localKeys;
            description = {
              agent = "ssh-agent for the laptop's own git hosts (ravnix.laptop.gitKeys)";
              loader = "Load the handles of ravnix.laptop.gitKeys into sk-agent-local";
            };
          };
        }
      ];
    })

    (lib.mkIf server {
      assertions = [
        {
          assertion = gitKeys != [ ];
          message = "ravnix.skAgent.hosts lists git hosts, and ravnix.skAgent.keys has no key whose use is \"git\": ssh on the server offers those hosts the git keys listed there and no other, so with none it cannot sign in to them. List the security key's handles for git, or leave ravnix.skAgent.hosts empty.";
        }
      ];

      services.openssh.settings.StreamLocalBindUnlink = true;

      home-manager.sharedModules = [
        {
          programs.ssh = {
            enable = true;
            # Its defaults are ssh's own, but for a warning on every build
            # that they will go.
            enableDefaultConfig = lib.mkDefault false;
            includes = [ "${sshConfig}" ];
          };
        }
      ];
    })
  ];
}
