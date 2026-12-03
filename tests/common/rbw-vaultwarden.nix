# rbw against the Vaultwarden of nixpkgs (1.37.5), in a VM: a throwaway
# account is registered the way the official clients do (rbw-ng's
# tools/scripting-check), then a user drives rbw as the hosts do, secrets on
# a pipe and no terminal: config, login, `rbw add`, `rbw edit`,
# `rbw generate`, each read back with `rbw get`, and rbw-agent's SSH socket
# answering `ssh-add -l` (exit 1, no keys, is an answer too).
#
# rbw 1.15.0 fails at `rbw add` with `api request returned error: 422`:
# Vaultwarden 1.37.5 refuses the cipher it posts, which lacks the field
# `encryptedFor` (doy/rbw#385). rbw-ng fixes that, and is what the check
# runs. `test` below takes the rbw to run, so setting it back to pkgs.rbw
# shows the 422.
{
  self,
  lib,
  pkgs,
  ...
}:
let
  user = "tester";
  email = "tester@example.test";
  password = "throwaway-master-password";
  server = "http://127.0.0.1:8000";

  # rbw-ng, the package the modules default to (packages/rbw-ng).
  rbwNg = (pkgs.extend self.overlays.default).ravnix.rbw-ng;
  rbwNgSrc = rbwNg.src;
  python = pkgs.python3.withPackages (p: [ p.cryptography ]);

  pinentryStub = pkgs.writeShellScript "pinentry-stub" (
    builtins.replaceStrings [ "@password@" ] [ (lib.escapeShellArg password) ] (
      builtins.readFile ./helpers/rbw-vaultwarden/pinentry-stub.sh
    )
  );

  test =
    { rbw }:
    assert lib.assertMsg (pkgs.vaultwarden.version == "1.37.5")
      "tests/common/rbw-vaultwarden.nix: nixpkgs' Vaultwarden is ${pkgs.vaultwarden.version}, not 1.37.5; check the 422 still shows on rbw 1.15.0 and update this test";
    pkgs.testers.runNixOSTest {
      name = "common-rbw-vaultwarden";

      nodes.machine = {
        services.vaultwarden = {
          enable = true;
          config = {
            SIGNUPS_ALLOWED = true;
            ROCKET_ADDRESS = "127.0.0.1";
            ROCKET_PORT = 8000;
          };
        };
        users.users.${user} = {
          isNormalUser = true;
          # the user manager, and so /run/user/UID, from boot
          linger = true;
          packages = [
            rbw
            python
          ];
        };
        environment.systemPackages = [ pkgs.openssh ];
      };

      testScript = ''
        import shlex

        def as_user(command):
            script = "export XDG_RUNTIME_DIR=/run/user/$(id -u); " + command
            return machine.succeed(f"su - ${user} -c {shlex.quote(script)}")

        machine.wait_for_unit("vaultwarden.service")
        machine.wait_for_open_port(8000)
        machine.wait_for_unit("user@1000.service")

        with subtest("register a throwaway account"):
            machine.succeed(
                "${lib.getExe python} ${./helpers/rbw-vaultwarden/register.py} "
                "${rbwNgSrc}/tools/scripting-check "
                "${server} ${email} ${password}"
            )

        with subtest("configure rbw and log in"):
            as_user("rbw config set base_url ${server}")
            as_user("rbw config set email ${email}")
            as_user("rbw config set pinentry ${pinentryStub}")
            as_user("rbw login")

        with subtest("rbw add, edit and generate, secrets on a pipe"):
            as_user("printf 'probe-secret\\n' | rbw add probe-item")
            assert as_user("rbw get probe-item").strip() == "probe-secret"
            as_user("printf 'changed-secret\\n' | rbw edit probe-item")
            assert as_user("rbw get probe-item").strip() == "changed-secret"
            as_user("rbw generate 24 generated-item")
            assert len(as_user("rbw get generated-item").strip()) == 24

        with subtest("rbw-agent's SSH socket answers"):
            as_user(
                "SSH_AUTH_SOCK=$XDG_RUNTIME_DIR/rbw/ssh-agent-socket ssh-add -l; "
                "test $? -le 1"
            )
      '';
    };
in
test { rbw = rbwNg; }
