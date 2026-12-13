# The two terminal keys and the main connection: the laptop, huginn, reaches
# the server, muninn, where the terminal applications run in herdr, so that
# a closed lid ends nothing there. Which end a host is comes from
# ravnix.shape; the values are ravnix.serverAccess (modules/options/
# server-access.nix) and the server's NetBird address
# (ravnix.server.netbirdAddress), which reaches it from any network the
# laptop roams to.
#
# The laptop end.
#
#   ssh       The user's ~/.ssh/config begins with the Includes of the
#             modules that write one. This module's is one block,
#             `Host ravnix-server`; on a laptop with ravnix.laptop.gitKeys the
#             git hosts' pin (modules/desktop/git-hosts.nix) is the other.
#             home-manager writes both on one line, `Include PIN BLOCK`,
#             which ssh reads as two files. The pin matches the git hosts by
#             name (`Match host`, `Match final host`) and this block matches
#             ravnix-server, so neither sets anything for the other's hosts
#             and their order changes no value (tests/glue/terminal-shapes.nix
#             reads the laptop's configuration with both).
#             The block holds the server's NetBird address, the user's
#             account (the same on both hosts), and the key of
#             serverAccess.identityFile with no agent, so neither the YubiKey
#             nor rbw's agent is asked and a reconnect after a suspend
#             finds nothing locked. The host key is always checked
#             (StrictHostKeyChecking yes): against serverAccess.hostKey,
#             pinned, or, without one, against what ~/.ssh/known_hosts holds
#             under the name ravnix-server, which the user puts there once by
#             hand (modules/options/server-access.nix says how; the laptop
#             warns until the key is pinned). Nothing takes the first key it
#             is shown: the main connection would hand that host the security
#             key's agent and the link, and the main window would show its
#             shell. ravnix-connection says StrictHostKeyChecking=yes on its
#             command line too, so no ssh configuration of the user turns it
#             off. A dead connection is noticed within 3 to 4 s (ServerAlive),
#             and BatchMode keeps every prompt out: nobody may be there to
#             answer.
#   ~/.ssh/config is home-manager's on the laptop (programs.ssh), so that
#             the Includes above come first. home-manager replaces no file
#             it did not write: an existing ~/.ssh/config stops the switch
#             ("Existing file ... would be clobbered"), or, where the
#             private flake sets home-manager.backupFileExtension, is renamed
#             to ~/.ssh/config.<extension>, with a warning in the journal of
#             the home-manager-<user> unit, and nothing reads the hosts it
#             named from then on. A backup file that exists already stops the
#             switch too (home-manager.overwriteBackup replaces it);
#             home-manager.backupCommand runs a command on the file instead
#             of renaming it, and the switch goes on if the command fails; a
#             symlink is never backed up. That matters most for the git
#             hosts: their blocks say IdentityAgent none and name the
#             security key's handle, and without them ssh offers those hosts
#             the keys of SSH_AUTH_SOCK, rbw's agent. Such blocks go into
#             programs.ssh.matchBlocks of the private flake, before the first
#             switch (docs/install-from-another-distro.md, the last section).
#   the main key ($mod+Return; ravnix.desktop.terminal.main, which the Sway
#             config and its session layout read) opens ghostty running
#             ravnix-terminal: herdr's client on the laptop, whose sidebar
#             holds two machines (herdr's saved machines, `herdr machine`):
#             Local, the laptop's own herdr server, and the server, saved
#             once under the label muninn with the alias ravnix-server and
#             the one session of the server's herdr-server unit (`default`).
#             One window, so a shell on the laptop needs no second terminal.
#             The laptop's server is a user unit like the server's
#             (herdr-server, below), but starts with the graphical session
#             and not at the login, so its panes have Sway's environment and
#             the clipboard; they outlive the window and a switch, and the
#             end of Sway does not stop the server. herdr connects the saved
#             server by itself and keeps it connected; a lost connection
#             greys its workspaces out until herdr is back, and Local stays
#             usable. ravnix-terminal saves the server when no machine names
#             its alias, in the background, waits for the laptop's server
#             rather than let herdr start a second one, and attaches again
#             whenever herdr ends with another status than 0, until a detach
#             (prefix+d) ends herdr with 0 and the window closes
#             (./terminal/ravnix-terminal.bash).
#             What it costs, measured on huginn on 2026-12-02 (herdr 0.9.5):
#             herdr retries a dropped machine at once only when its
#             connection had stayed up for a minute, and otherwise after a
#             wait that doubles up to 2 minutes. One drop came back in about
#             1 s; four in a row after 1, 2.5, 4 and 8.6 s; three minutes
#             offline 30 to 54 s after the network returned; a real lid
#             closed for a minute 13 to 15 s after it opened, a network
#             change 12 to 25 s. In tests/glue/reconnect.nix's VMs, each drop
#             after a minute of connection: a killed TCP connection 2.8 s, a
#             suspend of 60 s 0.2 s, and an IP change 77 s, since herdr's
#             health check notices the dead connection after about 15 s and
#             then waits about 62 s for the next attempt; the test allows the
#             IP change 90 s and the others 10 (the maintainer's choice).
#             `herdr --remote ravnix-server`, which this replaced, attached
#             again within 8 s of the network's return, but showed the
#             server alone. Disabling and enabling the
#             machine (`herdr machine disable`/`enable`, 1.5 s apart) brings
#             it back within 2 s, but moves the window to Local; it is left
#             out until the wait matters more than that.
#             Not mosh: herdr's client is what bridges the laptop's clipboard
#             and notifications, and mosh would run the UI on the server, and
#             needs UDP ports open there.
#   the second key ($mod+Alt+Return; ravnix.desktop.terminal.plain) stays
#             the desktop's: a ghostty with a bash on the laptop.
#   herdr     The laptop's herdr reads the server's settings
#             (modules/workbench/herdr-settings.nix): the theme, the keys and
#             the UI are drawn and read on the laptop, for both machines.
#   OSC 52    A program in a pane, the server's or the laptop's, copies into
#             the laptop's clipboard with OSC 52: herdr's client writes it
#             with wl-copy (seen on huginn on 2026-12-02 for a pane of the
#             saved server), and ghostty takes what reaches it
#             (clipboard-write). Reading the clipboard that
#             way is refused (clipboard-read): an agent in a pane could read
#             what you copied elsewhere, and ghostty's default would ask in a
#             dialog each time.
#   the main connection, ravnix-connection, a user unit of the graphical
#             session: one ssh connection that forwards the glue's sockets to
#             the server, each from the laptop's runtime directory to the
#             server's under the same name (ravnix.link.socket, the link's;
#             ravnix.skAgent.socket, the security key agent's). ssh needs
#             absolute paths, and the account's uid on the server is not
#             known here, so it asks the server first, over a short
#             connection of its own, and then forwards
#
#               /run/user/<uid on muninn>/NAME  ->  $XDG_RUNTIME_DIR/NAME
#
#             The server's sshd replaces a socket that a dropped connection
#             left behind (StreamLocalBindUnlink, set by link.nix and
#             sk-agent.nix), and the connection ends when a forward fails
#             (ExitOnForwardFailure). ravnix-connection then connects again,
#             for as long as the session runs: at once after a connection
#             that held 10 s or more, and otherwise after a wait that
#             doubles from 1 s to 8 s, saying each reason once in the
#             journal rather than once per attempt
#             (./terminal/ravnix-connection.bash, which says why the loop is
#             not systemd's). A laptop that was asleep gets its forwards back
#             as soon as it reaches the server, and one that was offline
#             within 8 s of the network's return. Until then the socket
#             on the server is still the one of the dead connection, and a
#             program that connects to it in those seconds is taken and gets
#             no answer until the server's sshd ends that session (below,
#             30 to 40 s); the security key's check gives up after 3 s, and
#             tests/glue/reconnect.nix asks again. A socket of the
#             laptop that nobody listens on is forwarded too; whoever
#             connects to it on the server gets an error, which the link and
#             the security key's check report. It is not the terminal's
#             connection: the forwards are there as long as the session runs,
#             not as long as some window does, and one window or five make no
#             second forward of the same socket.
#
# The server end: the public half of the key (serverAccess.publicKey) is a
# key of the account, for a shell, commands and forwarding, and for neither
# an agent nor a display (`restrict,port-forwarding,pty`). sshd checks a
# client that has gone quiet every 10 s and ends it after 30 s, so a laptop
# that vanished (a closed lid, another network) leaves no session behind
# that would hold an old forward or keep herdr sized for a window that is
# gone.
#
# Left out on purpose: the shell's terminal auto-attach of the Fedora
# laptop (ravnix.shell.autoAttach stays empty). The main key opens herdr
# itself; any other terminal on the laptop is a local shell, so a laptop
# without the server still has one.
{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  os = config;
  cfg = os.ravnix.serverAccess;
  user = os.ravnix.user.username;
  alias = "ravnix-server";
  profile = "/etc/profiles/per-user/${user}/bin";
  # The login shell of the account, by its stable path: the shell of the
  # laptop's panes.
  shell = utils.toShellPath os.users.users.${user}.shell;

  sockets = [
    os.ravnix.link.socket
    os.ravnix.skAgent.socket
  ];

  knownHosts = pkgs.writeText "ravnix-server-known-hosts" "${alias} ${toString cfg.hostKey}\n";

  hostBlock = pkgs.writeText "ravnix-server.ssh_config" (
    lib.concatStringsSep "\n" (
      [
        "Host ${alias}"
        "  HostName ${os.ravnix.server.netbirdAddress}"
        "  User ${user}"
        "  HostKeyAlias ${alias}"
      ]
      ++ lib.optionals (cfg.identityFile != null) [
        # Quoted, for a space; % is a token there (the path's type
        # refuses what quotes cannot hold).
        "  IdentityFile \"${lib.replaceStrings [ "%" ] [ "%%" ] cfg.identityFile}\""
        "  IdentitiesOnly yes"
        "  IdentityAgent none"
      ]
      # The host key is checked, pinned or not: against the pinned one, or
      # against ~/.ssh/known_hosts, and never taken because it is the first.
      ++ lib.optionals (cfg.hostKey != null) [
        "  UserKnownHostsFile ${knownHosts}"
        "  GlobalKnownHostsFile /dev/null"
      ]
      ++ [
        "  StrictHostKeyChecking yes"
        "  BatchMode yes"
        "  ConnectTimeout 5"
        "  ServerAliveInterval 1"
        "  ServerAliveCountMax 3"
        "  ForwardAgent no"
        "  ForwardX11 no"
        ""
      ]
    )
  );

  # The two commands, Bash in ./terminal/ (./terminal/scripts.nix).
  inherit
    (import ./terminal/scripts.nix {
      inherit lib pkgs sockets alias;
      openssh = os.programs.ssh.package;
    })
    terminal
    connection
    ;
in
{
  config = lib.mkMerge [
    (lib.mkIf (os.ravnix.shape == "laptop") {
      ravnix.desktop.terminal.main = "ghostty -e ${lib.getExe terminal}";

      warnings = lib.optional (cfg.hostKey == null) (
        "ravnix.serverAccess.hostKey is null, so the laptop reaches the server only once "
        + "~/.ssh/known_hosts holds the server's host key under the name ravnix-server: until "
        + "then the main key's window says \"Host key verification failed\" and the main "
        + "connection forwards nothing. Copy /etc/ssh/ssh_host_ed25519_key.pub from the server "
        + "into ravnix.serverAccess.hostKey, or add the key by hand once, as the option's "
        + "description says."
      );

      home-manager.users.${user} =
        { config, ... }:
        {
          home.packages = [
            terminal
            connection
          ];

          programs.ssh = {
            enable = true;
            # Its defaults are ssh's own, but for a warning on every build
            # that they will go.
            enableDefaultConfig = lib.mkDefault false;
            includes = [ "${hostBlock}" ];
          };

          programs.herdr = {
            enable = true;
            settings = import ../workbench/herdr-settings.nix {
              accent = config.ravnix.theme.roles.accent;
            };
          };

          programs.ghostty.settings = {
            clipboard-write = "allow";
            clipboard-read = "deny";
          };

          # The laptop's own herdr server, Local in the main key's window,
          # built as the server's is (modules/workbench/herdr.nix, which
          # says why): a switch keeps the running server (a restart would end
          # every pane), herdr through the profile, and the panes' shell and
          # PATH set here, since a user unit has neither.
          #
          # Unlike the server's it starts with the graphical session: every
          # pane inherits the server's environment, and the user manager has
          # WAYLAND_DISPLAY, SWAYSOCK and DISPLAY only once Sway has imported
          # them, which it does before it starts sway-session.target and with
          # it graphical-session.target. Started at the login, from
          # default.target, the server came first and no pane reached the
          # clipboard. It is not PartOf the target: leaving Sway does not stop
          # it, and it ends with the user manager, after the last session.
          #
          # So after a logout and a new login while the user manager lives
          # (an ssh session keeps it, or the login came within seconds), the
          # server still has the SWAYSOCK of the Sway that is gone. A pane
          # opened then inherits it, and only an interactive bash corrects it
          # for itself (modules/common/bash.nix); a pane that was open keeps
          # it. `systemctl --user restart herdr-server` gives the server the
          # new one, and ends every pane.
          systemd.user.services.herdr-server = {
            Unit = {
              Description = "herdr server: the laptop's terminal sessions and their agents";
              After = [ "graphical-session.target" ];
              X-SwitchMethod = "keep-old";
            };
            Service = {
              ExecStart = "${profile}/herdr server";
              Restart = "always";
              RestartSec = 2;
              # A process of a pane that runs out of memory dies alone; the
              # default, stop, would end every pane with it.
              OOMPolicy = "continue";
              Environment = [
                "SHELL=${shell}"
                "PATH=${profile}:/run/current-system/sw/bin"
              ];
            };
            Install.WantedBy = [ "graphical-session.target" ];
          };

          systemd.user.services.ravnix-connection = {
            Unit = {
              Description = "ravnix: the main connection, which forwards the glue's sockets to the server";
              PartOf = [ "graphical-session.target" ];
              After = [ "graphical-session.target" ];
              # Never give up: the server is away for as long as the laptop
              # is offline.
              StartLimitIntervalSec = 0;
            };
            Service = {
              Type = "simple";
              ExecStart = lib.getExe connection;
              # The command connects again by itself; this is for the
              # command, should it end, as slowly as its own longest wait.
              Restart = "always";
              RestartSec = 8;
            };
            Install.WantedBy = [ "graphical-session.target" ];
          };
        };
    })

    (lib.mkIf (os.ravnix.shape == "server") {
      users.users.${user}.openssh.authorizedKeys.keys = lib.optional (
        cfg.publicKey != null
      ) "restrict,port-forwarding,pty ${cfg.publicKey}";
      services.openssh.settings = {
        ClientAliveInterval = lib.mkDefault 10;
        ClientAliveCountMax = lib.mkDefault 3;
      };
    })
  ];
}
