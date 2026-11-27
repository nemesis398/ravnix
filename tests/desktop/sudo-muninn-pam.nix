# The PAM service of the password sudo key (modules/desktop/sudo-muninn-pam.
# nix), as the private flake builds the laptop:
#
#   - with a key of use "sudo-password" (and the sudo key it needs), the
#     laptop has /etc/pam.d/ravnix-sudo-muninn, and the built file is exactly
#     two lines, auth and account, both `required` and both the pam_unix of
#     security.pam.pam_unixModulePath, with no argument (no nullok);
#   - that pam_unix and the unix_chkpwd wrapper it asks come from the one
#     build of PAM, security.pam.package;
#   - the laptop's assertions hold with the key, so the case is a laptop that
#     builds;
#   - a laptop without such a key has neither the service nor the file.
#
# tests/desktop/sudo-muninn-pam-vm.nix runs the real check through the file.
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
  user = (import me).ravnix.user.username;
  keys = import ./helpers/sudo-muninn-pam-keys.nix user;

  laptop =
    modules:
    (inputs.nixpkgs.lib.nixosSystem {
      modules = [
        me
        self.nixosModules.laptop
        self.nixosModules.hardware-ideapad-pro-5-16ahp9
        {
          nixpkgs.hostPlatform = system;
          system.stateVersion = "26.05";
          warnings = lib.mkForce [ ];
        }
      ]
      ++ modules;
    }).config;

  withKey = laptop [
    {
      ravnix.skAgent.keys = lib.mkForce (
        (import me).ravnix.skAgent.keys
        ++ [
          keys.sudo
          keys.password
        ]
      );
    }
  ];
  withoutKey = laptop [ ];

  service = "ravnix-sudo-muninn";
  etcName = "pam.d/${service}";
  unix = withKey.security.pam.pam_unixModulePath;
  pamPackage = withKey.security.pam.package;
  expected = pkgs.writeText "expected-${service}" ''
    auth required ${unix}
    account required ${unix}
  '';

  check = cond: msg: lib.optional (!cond) msg;
  failedAssertions = c: map (a: a.message) (lib.filter (a: !a.assertion) c.assertions);

  failures =
    check (lib.any (k: k.use == "sudo-password") withKey.ravnix.skAgent.keys) "with the key: no key has use sudo-password, so the case reads nothing"
    ++ check (withKey.ravnix.shape == "laptop") "with the key: the host is not the laptop shape"
    ++ check (failedAssertions withKey == [ ]) "with the key: the laptop fails its assertions: ${lib.concatStringsSep " | " (failedAssertions withKey)}"
    ++ check (withKey.security.pam.services ? ${service}) "with the key: there is no PAM service ${service}"
    ++ check (withKey.environment.etc ? ${etcName}) "with the key: /etc/${etcName} is not in environment.etc"
    ++ check (unix == "${pamPackage}/lib/security/pam_unix.so") "with the key: pam_unixModulePath ${unix} is not security.pam.package's pam_unix"
    ++ check (
      (withKey.security.wrappers.unix_chkpwd.source or null) == "${pamPackage}/bin/unix_chkpwd"
    ) "with the key: the unix_chkpwd wrapper is not security.pam.package's"
    ++ check (!(withoutKey.security.pam.services ? ${service})) "without the key: there is a PAM service ${service}"
    ++ check (!(withoutKey.environment.etc ? ${etcName})) "without the key: /etc/${etcName} is there";

  # The file as the laptop installs it, built, when there is one to build.
  file = withKey.environment.etc.${etcName}.source or null;
in
pkgs.runCommand "desktop-sudo-muninn-pam" { } ''
  ${
    if failures == [ ] then
      ''
        if ! diff -u ${expected} ${file} >&2; then
          echo "with the key: /etc/${etcName} is not exactly its two lines" >&2
          exit 1
        fi
        echo '/etc/${etcName}: pam_unix alone, auth and account, only with a password key' > $out
      ''
    else
      ''
        cat >&2 <<'EOT'
        ${lib.concatStringsSep "\n" failures}
        EOT
        exit 1
      ''
  }
''
