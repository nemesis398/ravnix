# The real password check of the password sudo key on a running laptop
# (modules/desktop/sudo-muninn-pam.nix): the module alone, on a host of the
# laptop shape with a key of use "sudo-password". ravnix-tap-ask askpass
# checks the password only after its fuzzel popup, so this asks PAM the same
# question through the same service with pamtester (authenticate, then
# acct_mgmt, as the tool does), as the user, never as root:
#
#   - the user cannot read /etc/shadow, so pam_unix has to ask the setuid
#     unix_chkpwd, and the right password passes through it;
#   - a wrong one fails, and pam_unix logs the failure under this service;
#   - an empty password fails, and so does an account without a password
#     (no nullok);
#   - the user cannot check another user's password through it, even the
#     right one: unix_chkpwd checks only its caller's own.
{
  self,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  me = import ../../templates/default/me.nix;
  user = me.ravnix.user.username;
  keys = import ./helpers/sudo-muninn-pam-keys.nix user;
in
pkgs.testers.runNixOSTest {
  name = "desktop-sudo-muninn-pam-vm";

  node.pkgs = lib.mkForce (pkgs.extend self.overlays.default);

  nodes.machine = {
    imports = [
      self.nixosModules.options
      ../../modules/desktop/sudo-muninn-pam.nix
      ../../templates/default/me.nix
    ];
    warnings = lib.mkForce [ ];
    ravnix.shape = lib.mkForce "laptop";
    ravnix.skAgent.keys = lib.mkForce [
      keys.sudo
      keys.password
    ];
    # Test passwords of test accounts, nothing else.
    users.users.${user} = {
      isNormalUser = true;
      password = "right";
    };
    users.users.other = {
      isNormalUser = true;
      password = "others";
    };
    users.users.blank = {
      isNormalUser = true;
      hashedPassword = "";
    };
    environment.systemPackages = [ pkgs.pamtester ];
  };

  testScript = ''
    import shlex

    machine.wait_for_unit("multi-user.target")

    def check(answer, who="${user}", target="${user}"):
        cmd = f"printf '%s\\n' {shlex.quote(answer)} | pamtester ravnix-sudo-muninn {target} authenticate acct_mgmt"
        return f"su - {who} -s /bin/sh -c {shlex.quote(cmd)}"

    with subtest("the service is the module's two lines, and the user is no root"):
        lines = machine.succeed("cat /etc/pam.d/ravnix-sudo-muninn").splitlines()
        assert len(lines) == 2, lines
        assert lines[0].startswith("auth required /nix/store/") and lines[0].endswith("/pam_unix.so"), lines
        assert lines[1].startswith("account required /nix/store/") and lines[1].endswith("/pam_unix.so"), lines
        assert machine.succeed("su - ${user} -s /bin/sh -c 'id -u'").strip() != "0"
        machine.fail("su - ${user} -s /bin/sh -c 'cat /etc/shadow'")
        machine.succeed("test -u $(readlink -f /run/wrappers/bin/unix_chkpwd) || test -u /run/wrappers/bin/unix_chkpwd")

    with subtest("the right password passes, as the user"):
        machine.succeed(check("right"))

    with subtest("a wrong password fails and is logged under this service"):
        machine.fail(check("wrong"))
        machine.fail(check("righ"))
        machine.fail(check("right "))
        machine.wait_until_succeeds(
            "journalctl -o cat | grep -F 'pam_unix(ravnix-sudo-muninn:auth): authentication failure' | grep -F 'user=${user}'"
        )

    with subtest("no empty password, no account without one"):
        machine.fail(check(""))
        machine.fail(check("", who="blank", target="blank"))

    with subtest("only the caller's own password"):
        machine.fail(check("others", target="other"))
        machine.succeed(check("others", who="other", target="other"))

    with subtest("the right password still passes after the wrong ones"):
        machine.succeed(check("right"))
  '';
}
