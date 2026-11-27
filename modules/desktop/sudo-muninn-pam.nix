# The PAM service that checks the password for the server's password sudo
# key (ravnix.skAgent.keys, use "sudo-password"). The laptop's sk-agent loads
# that key with ssh-add -c and a comment that starts with "ravnix-password: ",
# and for such a key its askpass, ravnix-tap-ask askpass (tools/ravnix-tap-
# ask), asks on the laptop's own screen for the user's own password and lets
# the agent sign only when this service takes it. So the password is typed
# on the laptop, never on the server, and the server gets only a signature.
#
# THE STACK is pam_unix alone: the password of the user who runs the agent,
# and that the account is still valid. The askpass runs as that user, so
# pam_unix reads no shadow file itself and asks the setuid helper
# unix_chkpwd, which checks only the caller's own password. No nullok: an
# account without a password never passes. No pam_u2f, no tap-ask line, no
# session or password part: this service authenticates and does nothing
# else, and it is not a way into a login. The file is the whole text, so
# NixOS's default rules (pam_u2f with ravnix.security.u2f among them) never
# enter it.
#
# Without this file the askpass refuses the password key with no popup;
# libpam alone would fall back to "other", and the tool checks the file
# first rather than rely on that.
#
# Only on the laptop, and only while a key asks for it.
{
  config,
  lib,
  ...
}:
let
  wanted =
    config.ravnix.shape == "laptop" && lib.any (k: k.use == "sudo-password") config.ravnix.skAgent.keys;
  # The pam_unix of every default service: that of security.pam.package,
  # from which NixOS also builds the unix_chkpwd wrapper, so the module and
  # its helper never come from two builds of PAM.
  unix = config.security.pam.pam_unixModulePath;
in
{
  config = lib.mkIf wanted {
    security.pam.services.ravnix-sudo-muninn.text = ''
      auth required ${unix}
      account required ${unix}
    '';
  };
}
