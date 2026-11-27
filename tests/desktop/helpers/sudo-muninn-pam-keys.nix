# The keys of tests/desktop/sudo-muninn-pam*.nix: the server's sudo key (a
# security key's public half) and the password key that switches on the PAM
# service ravnix-sudo-muninn on the laptop. Neither is a real key.
user: {
  sudo = {
    handle = "/home/${user}/.ssh/keys/sudo-sk";
    publicKey = "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tExampleOnlySudoKeyOne alice@example.org";
    use = "sudo";
  };
  password = {
    handle = "/home/${user}/.ssh/keys/muninn-sudo-pw";
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnlyPasswordKeyOneExampleOnlyPasswordKey pw";
    use = "sudo-password";
  };
}
