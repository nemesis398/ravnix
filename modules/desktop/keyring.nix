# The login keyring after a login that gave PAM no password
# (ravnix.desktop.keyring.autoUnlock, modules/options/desktop.nix has the
# setup command).
#
# WHY. A password login unlocks the keyring through pam_gnome_keyring
# (greetd.nix): PAM hands the daemon the password the user typed. A YubiKey
# tap gives PAM no password, so the daemon starts with the keyring locked,
# and Helium asks for the keyring's password at every start. A keyring
# without a password would open without one, but gnome-keyring 50 writes a
# passwordless keyring in a plain text format that it cannot read back when
# a secret has a line break, and then loses every item.
#
# HOW. The password is a systemd credential of the user,
# ~/.config/credstore.encrypted/ravnix-keyring-login, which the user manager
# decrypts (through systemd-creds' Varlink service, which holds the host
# key) into the service's $CREDENTIALS_DIRECTORY while it runs and removes
# when it exits. The service runs ravnix-keyring-unlock, which asks the
# running daemon over the session bus whether the login collection is
# locked and, when it is, unlocks it with gnome-keyring's own
# UnlockWithMasterPassword: no second daemon, no prompt, nothing in argv or
# the environment. tools/ravnix-keyring-unlock/README.md has the details.
#
# SETUP. `ravnix-keyring-unlock setup` makes the credential once, from a
# terminal of the session (modules/options/desktop.nix has the steps): it
# gives the keyring the password of the Bitwarden item that
# ravnix.desktop.keyring.autoUnlock.rbwItem names and stores it. The tool is
# on the user's PATH for that, wrapped so that it knows the item
# (RAVNIX_KEYRING_RBW_ITEM, which --item overrides); it finds rbw,
# systemd-ask-password and systemd-creds on the PATH of the terminal. The
# service runs the tool itself, not the wrapper.
#
# WHEN. ravnix-keyring.target stands for "the unlock has run" in this
# graphical session. It pulls the service in and waits for it, and it is
# wanted by, and ordered before, graphical-session-pre.target (which Sway's
# sway-session.target starts) and xdg-desktop-autostart.target (the tray
# applets, the Nextcloud client among them). The login layout, which starts
# Helium from the Sway config, waits for it through
# ravnix.desktop.sessionLayout.after, whose wrapper starts
# ravnix-session-layout-after.target (sway.nix). The target stays active for
# the session, and each of the three reaches it as a dependency, so they run
# the service once: a `systemctl start` of ravnix-keyring.target itself
# would make it the anchor of its transaction, which systemd keeps while
# the target is active, and run the oneshot again. The service does not
# stay active (no RemainAfterExit), so the decrypted password does not stay
# in its credentials directory. The target is part of
# graphical-session-pre.target, which stops at a logout, so the next login
# runs the service again. (graphical-session.target does not stop then: a
# target that was only part of it stayed active, the second login of a boot
# ran no unlock, the keyring stayed locked, and typing its password into the
# prompt made gnome-keyring re-key it to the login password.)
#
# The service needs nothing of the graphical session, only the session bus,
# and the Secret Service on it. The daemon that PAM started for the login
# (--daemonize --login) runs without its secrets component until a
# gnome-keyring-daemon --start initializes it. Started through D-Bus, that
# is gnome-keyring's service file, --start --foreground: it hands the work
# to PAM's daemon and then sleeps beside it until the logout, a second
# daemon in every session. So ravnix-keyring-secrets.service runs the
# --start itself, without --foreground, before graphical-session-pre.target
# and in every graphical session, also without autoUnlock: it initializes
# PAM's daemon, which takes org.freedesktop.secrets, and exits. Without
# PAM's daemon the --start runs one of its own, which stays in the unit (it
# remains active) until the logout stops it. The unlock waits for the name
# without starting anything and starts the Secret Service through D-Bus
# only when it has no owner after 10 s.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.ravnix.desktop.keyring.autoUnlock;
  tool = pkgs.ravnix.ravnix-keyring-unlock;
  # The setup's command, with the item of rbwItem as its default.
  setupCommand =
    if cfg.rbwItem == null then
      tool
    else
      pkgs.runCommand "ravnix-keyring-unlock"
        {
          nativeBuildInputs = [ pkgs.makeWrapper ];
          inherit (tool) meta;
        }
        ''
          makeWrapper ${lib.getExe tool} "$out/bin/ravnix-keyring-unlock" \
            --set-default RAVNIX_KEYRING_RBW_ITEM ${lib.escapeShellArg cfg.rbwItem}
        '';
in
{
  config = lib.mkMerge [
    (lib.mkIf config.services.gnome.gnome-keyring.enable {
      systemd.user.services.ravnix-keyring-secrets = {
        description = "Start the Secret Service in the login's gnome-keyring daemon";
        wantedBy = [ "graphical-session-pre.target" ];
        before = [ "graphical-session-pre.target" ];
        # It stops at a logout, so the next login runs it again for its own
        # daemon.
        partOf = [ "graphical-session-pre.target" ];
        serviceConfig = {
          Type = "oneshot";
          # The binary that pam_gnome_keyring starts at the login. nixpkgs
          # has no wrapper with CAP_IPC_LOCK for it any more: PAM's daemon
          # never had the capability, and mlock() works without it.
          ExecStart = "${pkgs.gnome-keyring}/bin/gnome-keyring-daemon --start --components=secrets";
          RemainAfterExit = true;
          # It prints the daemon's environment, which nothing here reads.
          StandardOutput = "null";
          # It comes before graphical-session-pre.target, so a --start that
          # hangs would hold the login for systemd's default of 90 s. The
          # unlock after it waits for the name anyway.
          TimeoutStartSec = "10s";
        };
      };
    })
    (lib.mkIf cfg.enable {
      assertions = [
        {
          assertion = config.services.gnome.gnome-keyring.enable;
          message = "ravnix.desktop.keyring.autoUnlock needs gnome-keyring: services.gnome.gnome-keyring.enable is off.";
        }
      ];

      systemd.user.targets.ravnix-keyring = {
        description = "The login keyring's unlock has run";
        wants = [ "ravnix-keyring-unlock.service" ];
        after = [ "ravnix-keyring-unlock.service" ];
        # graphical-session.target is said here although it follows from the
        # pre target: a target that is PartOf another is ordered after it by
        # systemd's implicit target dependencies unless the unit orders itself
        # otherwise, and after graphical-session.target while before its pre
        # target is a cycle, which systemd breaks by dropping this target's start.
        before = [
          "graphical-session-pre.target"
          "graphical-session.target"
          "xdg-desktop-autostart.target"
        ];
        wantedBy = [
          "graphical-session-pre.target"
          "xdg-desktop-autostart.target"
        ];
        # graphical-session-pre.target too: it is the one that stops at a logout
        # (graphical-session.target stays active), and without it the target
        # outlived the logout, so a second login in the same boot ran no unlock.
        partOf = [
          "graphical-session.target"
          "graphical-session-pre.target"
        ];
      };

      systemd.user.services.ravnix-keyring-unlock = {
        description = "Unlock the login keyring with its stored password";
        wants = [ "ravnix-keyring-secrets.service" ];
        after = [ "ravnix-keyring-secrets.service" ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = lib.getExe tool;
          # Found by name in ~/.config/credstore.encrypted/ (the user
          # manager's $XDG_CONFIG_HOME/credstore.encrypted); a missing file is
          # not an error, the tool reports it.
          LoadCredentialEncrypted = "ravnix-keyring-login";
          # With the 10 s of ravnix-keyring-secrets.service before it, this
          # bounds the wait of the session and the login layout if the bus
          # does not answer. It holds the tool's wait of 10 s for the Secret
          # Service's name (NAME_WAIT) and one call after it that gets no
          # answer for 10 s (TIMEOUT), which the eval stage checks against
          # the tool's source. It does not hold the worst case: each phase
          # has 10 s of its own (connecting, each ask of the wait, the calls
          # after it), so a bus that answers just in time in every phase, an
          # ask begun just before the wait ends and the credential's
          # decryption add up to 40 s and more. systemd then kills the tool:
          # the keyring stays locked and nothing leaks.
          TimeoutStartSec = "25s";
          # The tool's line carries this name, which journald takes from the
          # stream the user manager opens, so `journalctl --user -t` always
          # finds it. `-u` does not: the tool exits right after its line, and
          # when journald reads the process's cgroup only after that, the line
          # has no _SYSTEMD_USER_UNIT.
          SyslogIdentifier = "ravnix-keyring-unlock";
          # No core dump with the password in it; the tool also makes itself
          # undumpable, which keeps ptrace and /proc/PID/mem out as well.
          LimitCORE = 0;
          UMask = "0077";
          NoNewPrivileges = true;
          LockPersonality = true;
          MemoryDenyWriteExecute = true;
          RestrictAddressFamilies = [ "AF_UNIX" ];
          RestrictRealtime = true;
          SystemCallArchitectures = "native";
        };
      };

      environment.systemPackages = [ setupCommand ];

      ravnix.desktop.sessionLayout.after = [ "ravnix-keyring.target" ];
    })
  ];
}
