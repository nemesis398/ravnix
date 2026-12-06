# The laptop's git hosts through the local agent, in two VMs: huginn (the
# common module, the glue and modules/desktop/git-hosts.nix, shape
# "laptop") runs sk-agent-local for ravnix.laptop.gitKeys, and forge stands
# in for GitHub, under github.com and ssh.github.com, with a user git that
# accepts ssh keys and logs every key offered and every login (LogLevel
# VERBOSE).
#
# gitKeys lists one handle for both github.com and ssh.github.com, and a
# second, for the template's Forgejo host, that is not there. The handle is
# a plain key, nixpkgs' ed25519 test key, which the forge accepts: a
# signature from the file instead of the agent needs no touch and no
# passphrase, so it would log in and show in the forge's log. ravnix-tap-ask
# is stood in for by a script that logs how its askpass was called and
# exits with the number in /tmp/askpass/answer: the popup's Allow is 0, its
# Deny 1 (as in tests/glue/sk-agent.nix). rbw's agent, at the socket
# SSH_AUTH_SOCK names, is stood in for by an ssh-agent in debug mode that
# holds a key the forge also accepts, so that a request to it shows in its
# log and a login with it in the forge's.
#
# The subtests:
#   - loads: the local agent holds the handle once, under the label that
#     names both hosts, on a socket of mode 600, and its loader fails and
#     names the missing handle;
#   - allow: a connection asks the askpass once, with the label, and logs
#     in with the handle; SSH_AUTH_SOCK's agent is not asked;
#   - reuse: a second connection within ControlPersist asks nothing, and
#     after `ssh -O exit` the next one asks again;
#   - deny: after Deny, ssh fails with Permission denied and does not fall
#     through to the handle file: the forge logs no accepted login;
#   - down: with the local agent stopped, ssh logs in from the file, with no
#     window.
{
  self,
  pkgs,
  lib,
  ...
}:
let
  me = import ../../templates/default/me.nix;
  user = me.ravnix.user.username;
  home = "/home/${user}";
  forgejo = lib.last me.ravnix.skAgent.hosts;
  snakeoil = import "${pkgs.path}/nixos/tests/ssh-keys.nix" pkgs;
  bare = key: lib.concatStringsSep " " (lib.take 2 (lib.splitString " " key));

  standIn = rec {
    handle = "${home}/.ssh/keys/stand-in-sk";
    private = snakeoil.snakeOilEd25519PrivateKey;
    publicKey = snakeoil.snakeOilEd25519PublicKey;
    pub = pkgs.writeText "stand-in.pub" "${publicKey}\n";
  };
  missing = "${home}/.ssh/keys/missing-sk";

  # ravnix-tap-ask, stood in for, as in tests/glue/sk-agent.nix.
  tapAsk = pkgs.writeShellScriptBin "ravnix-tap-ask" ''
    d=/tmp/askpass
    [ "$1" = askpass ] || exit 2
    shift
    printf 'ARGS=%s PROMPT=%s\n%s\n--\n' "$#" "''${SSH_ASKPASS_PROMPT-}" "$*" >>"$d/log" || exit 1
    answer=$(<"$d/answer") || exit 1
    exit "$answer"
  '';

  # The key in the stand-in for rbw's agent, which the forge accepts too.
  vault = pkgs.runCommand "git-hosts-vm-vault-key" { nativeBuildInputs = [ pkgs.openssh ]; } ''
    mkdir "$out"
    ssh-keygen -q -t ed25519 -N "" -C vault -f "$out/vault"
  '';
in
pkgs.testers.runNixOSTest {
  name = "laptop-git-hosts-vm";
  # The nodes read pkgs.ravnix; runNixOSTest sets node.pkgs itself. The
  # stand-in takes ravnix-tap-ask's place.
  node.pkgs = lib.mkForce (
    (pkgs.extend self.overlays.default).extend (
      _: prev: { ravnix = prev.ravnix // { ravnix-tap-ask = tapAsk; }; }
    )
  );

  nodes.forge =
    { pkgs, ... }:
    {
      services.openssh = {
        enable = true;
        settings = {
          PasswordAuthentication = false;
          KbdInteractiveAuthentication = false;
          # Every connection, every key offered and every login, with its
          # fingerprint.
          LogLevel = "VERBOSE";
        };
      };
      users.users.git = {
        isNormalUser = true;
        shell = pkgs.bashInteractive;
      };
      virtualisation.memorySize = 768;
      system.stateVersion = "26.05";
    };

  nodes.huginn =
    { lib, nodes, ... }:
    {
      imports = [
        ../../templates/default/me.nix
        self.nixosModules.common
        self.nixosModules.glue
        ../../modules/desktop/git-hosts.nix
      ];
      ravnix.shape = "laptop";
      warnings = lib.mkForce [ ];
      ravnix.editor.languages = lib.mkForce [ "nix" ];
      # The handle is listed in gitKeys alone, so its label is the one for
      # a handle ravnix.skAgent.keys does not list; and with no keys there,
      # sk-agent itself does not run.
      ravnix.skAgent.keys = lib.mkForce [ ];
      ravnix.laptop.gitKeys = lib.mkForce {
        "github.com" = [ standIn.handle ];
        "ssh.github.com" = [ standIn.handle ];
        ${forgejo} = [ missing ];
      };
      # The template's key for muninn's laptop access would ask for NetBird,
      # which this test has no use for.
      ravnix.laptopAccess.publicKey = lib.mkForce null;
      # Keep rbw's agent from starting: the stand-in takes its socket.
      home-manager.users.${user}.systemd.user.services.rbw-agent.Install.WantedBy = lib.mkForce [ ];
      users.users.${user}.linger = true;
      networking.hosts.${nodes.forge.networking.primaryIPAddress} = [
        "github.com"
        "ssh.github.com"
      ];
      # The forge's host keys are made at its first boot; the test takes
      # them on first use. The system's file is read after the user's, so
      # this overrides nothing of the module's.
      programs.ssh.extraConfig = ''
        StrictHostKeyChecking accept-new
      '';
      virtualisation = {
        cores = 2;
        memorySize = 1536;
      };
      system.stateVersion = "26.05";
    };

  testScript =
    { nodes, ... }:
    ''
      import datetime
      import shlex

      USER = "${user}"
      STAND_IN = "${standIn.handle}"
      MISSING = "${missing}"
      LABEL = "git from ${nodes.huginn.networking.hostName}: github.com, ssh.github.com"
      ASKPASS = "/tmp/askpass"
      ERR = "/tmp/ssh.err"


      def uid():
          return huginn.succeed("id -u " + USER).strip()


      def as_user(cmd, check=True):
          script = (
              "su - " + USER + " -c "
              + shlex.quote("export XDG_RUNTIME_DIR=/run/user/" + uid() + "; " + cmd)
          )
          return huginn.succeed(script) if check else huginn.execute(script)


      def sock():
          return "/run/user/" + uid() + "/sk-agent-local.sock"


      def rbw():
          return "/run/user/" + uid() + "/rbw/ssh-agent-socket"


      def keys_unit(prop):
          return as_user("systemctl --user show -p " + prop + " --value sk-agent-local-keys.service").strip()


      def after_loading(action):
          """Runs action, waits for the next run of sk-agent-local-keys to
          end, and returns how it ended: active or failed."""
          before = keys_unit("InvocationID")
          action()

          def ended(_):
              return keys_unit("InvocationID") not in ("", before) and keys_unit("ActiveState") in ("active", "failed")

          retry(ended, timeout=datetime.timedelta(seconds=60))
          return keys_unit("ActiveState")


      def loader_log():
          return huginn.succeed("journalctl -o cat --no-pager _SYSTEMD_USER_UNIT=sk-agent-local-keys.service")


      def answer(code):
          """What the stand-in askpass answers from now on: 0 allows, 1 refuses."""
          as_user("echo " + str(code) + " >" + ASKPASS + "/answer")


      def asked():
          """What the stand-in askpass was called with, since the last call."""
          out = huginn.succeed("cat " + ASKPASS + "/log 2>/dev/null || true; rm -f " + ASKPASS + "/log")
          entries = [e + "--\n" for e in out.split("--\n") if e]
          print("askpass entries:", entries)
          return entries


      def prompt():
          """The stand-in's log of ssh-agent's confirm prompt for the handle."""
          return (
              "ARGS=1 PROMPT=confirm\nAllow use of key " + LABEL + "?\n"
              + "Key fingerprint " + STAND_IN_FP + ".\n--\n"
          )


      def forge_log():
          return forge.succeed("journalctl -u sshd.service -o cat --no-pager")


      def decoy_requests():
          """The requests the stand-in for rbw's agent has had."""
          huginn.sleep(1)
          out = huginn.succeed("journalctl -o cat --no-pager _SYSTEMD_USER_UNIT=decoy-rbw.service")
          return out.count("process_message:")


      def git_ssh(args):
          """ssh as the user, with SSH_AUTH_SOCK at the stand-in for rbw's
          agent as in a session; returns the exit code and ssh's stderr.
          Nothing is read from a pipe the control master could hold open."""
          status, _ = as_user(
              "SSH_AUTH_SOCK=" + rbw() + " ssh " + args + " </dev/null >/dev/null 2>" + ERR,
              check=False,
          )
          err = huginn.succeed("cat " + ERR)
          print(f"ssh {args}: exit {status}\n{err}")
          return status, err


      def since(before, needle):
          """The forge's log since before, once needle is in it."""
          new = [""]

          def seen(_):
              new[0] = forge_log()[len(before):]
              return needle in new[0]

          retry(seen, timeout=datetime.timedelta(seconds=10))
          print("forge logged:\n" + new[0])
          return new[0]


      def logs_in(args):
          """ssh logs in to the forge with the handle, and with no other key."""
          before = forge_log()
          decoys = decoy_requests()
          status, err = git_ssh(args)
          assert status == 0, err
          new = since(before, "Accepted publickey for git")
          assert STAND_IN_FP in new, new
          assert VAULT_FP not in new, new
          assert decoy_requests() == decoys, "the stand-in for rbw's agent was asked"


      start_all()
      huginn.wait_for_unit("multi-user.target")
      huginn.wait_for_unit("user@" + uid() + ".service")
      forge.wait_for_unit("sshd.service")

      with subtest("the forge, the handle and the stand-in for rbw's agent"):
          forge.succeed(
              "install -d -m 700 -o git -g users ~git/.ssh"
              + " && cat ${standIn.pub} ${vault}/vault.pub >~git/.ssh/authorized_keys"
              + " && chown git ~git/.ssh/authorized_keys && chmod 600 ~git/.ssh/authorized_keys"
          )
          STAND_IN_FP = huginn.succeed("ssh-keygen -lf ${standIn.pub}").split()[1]
          VAULT_FP = huginn.succeed("ssh-keygen -lf ${vault}/vault.pub").split()[1]
          as_user("mkdir -m 700 " + ASKPASS)
          answer(0)
          # A session's SSH_AUTH_SOCK is rbw's agent: the stand-in sits there.
          as_user(
              "mkdir -p -m 700 $XDG_RUNTIME_DIR/rbw"
              + " && systemd-run --user --unit=decoy-rbw ssh-agent -d -a " + rbw()
          )
          huginn.wait_until_succeeds("test -S " + rbw())
          as_user("install -m 600 ${vault}/vault ~/vault && SSH_AUTH_SOCK=" + rbw() + " ssh-add -q ~/vault")
          # The count sees a request, which the checks below rely on.
          before = decoy_requests()
          as_user("SSH_AUTH_SOCK=" + rbw() + " ssh-add -l")
          assert decoy_requests() > before
          # Without the module's configuration, ssh takes the stand-in's key.
          before = forge_log()
          status, err = git_ssh("-F /dev/null -o StrictHostKeyChecking=accept-new git@github.com true")
          assert status == 0, err
          assert VAULT_FP in since(before, "Accepted publickey for git")
          # The handle goes in at run time, and the agent loads it anew.
          huginn.wait_for_unit("sk-agent-local.service", user=USER)
          as_user("install -D -m 600 ${standIn.private} " + STAND_IN)

      with subtest("loads"):
          state = after_loading(lambda: huginn.systemctl("restart sk-agent-local.service", user=USER))
          assert state == "failed", state
          retry(lambda _: MISSING in loader_log(), timeout=datetime.timedelta(seconds=10))
          print("loader logged:\n" + loader_log())
          held = as_user("SSH_AUTH_SOCK=" + sock() + " ssh-add -L").splitlines()
          print("sk-agent-local holds:", held)
          assert held == ["${bare standIn.publicKey} " + LABEL], held
          mode = huginn.succeed("stat -c %a " + sock()).strip()
          assert mode == "600", mode

      with subtest("allow"):
          asked()
          answer(0)
          logs_in("git@github.com true")
          assert asked() == [prompt()]

      with subtest("reuse"):
          logs_before = forge_log()
          status, err = git_ssh("git@github.com true")
          assert status == 0, err
          assert asked() == []
          assert "Connection from" not in forge_log()[len(logs_before):], "a second connection was made"
          status, err = git_ssh("-O check git@github.com")
          assert status == 0, err
          status, err = git_ssh("-O exit git@github.com")
          assert status == 0, err
          logs_in("git@github.com true")
          assert asked() == [prompt()]

      with subtest("deny"):
          status, err = git_ssh("-O exit git@github.com")
          assert status == 0, err
          answer(1)
          before = forge_log()
          decoys = decoy_requests()
          status, err = git_ssh("-v git@github.com true")
          assert status != 0, err
          assert "Permission denied" in err, err
          assert asked() == [prompt()]
          new = since(before, "authenticating user git")
          assert "Accepted publickey" not in new, new
          assert decoy_requests() == decoys, "the stand-in for rbw's agent was asked"
          status, err = git_ssh("-O check git@github.com")
          assert status != 0, "a control master is up after Deny"

      with subtest("down"):
          answer(0)
          huginn.systemctl("stop sk-agent-local.service", user=USER)
          huginn.wait_until_fails("systemctl --user -M " + USER + "@ is-active sk-agent-local.service")
          logs_in("git@github.com true")
          assert asked() == []
    '';
}
