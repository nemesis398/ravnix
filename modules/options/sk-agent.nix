# The security key for git (modules/glue/sk-agent.nix): the key handles the
# laptop's own agent holds, and the git hosts that ssh on the server reaches
# with them, through that agent. A handle is the file `ssh-keygen -t
# ed25519-sk` writes: it holds no secret, only the reference the security
# key needs, so it is useless without the key itself, and every signature
# takes a touch on it. Nothing here is a secret; the handles stay files on
# the laptop, and only their paths and public halves are written here.
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  ravnix = import ./types.nix { inherit lib; };

  # One line of a .pub file. A security key's types are the ones meant here;
  # the others are accepted so that a test can stand a plain key in for one,
  # and the module warns about each (the server could use it without a
  # touch).
  publicKey =
    types.strMatching "(sk-ssh-ed25519@openssh[.]com|sk-ecdsa-sha2-nistp256@openssh[.]com|ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)) [A-Za-z0-9+/]+=*( [^\n]*)?"
    // {
      description = "SSH public key, one line of a .pub file";
    };
in
{
  # ravnix-tap-ask asks for the laptop's password when a key's comment
  # starts with this, and the loader gives it to the password key alone
  # (modules/glue/sk-agent.nix): another key with such a label would get the
  # password popup in place of Allow and a touch.
  config.assertions = lib.concatLists (
    lib.imap0 (
      i: k:
      lib.optional (k.use != "sudo-password" && lib.hasPrefix "ravnix-password: " k.label) {
        assertion = false;
        message = "ravnix.skAgent.keys[${toString i}] (${k.handle}) has use = \"${k.use}\" and a label that starts with \"ravnix-password: \": the laptop's popup would ask for the laptop's password for it, in place of Allow and a touch. Only the password key's popup does that; give this key another label.";
      }
    ) config.ravnix.skAgent.keys
  );

  options.ravnix.skAgent = {
    socket = mkOption {
      type = types.str;
      default = "sk-agent.sock";
      readOnly = true;
      description = ''
        The agent's socket, as a name in `$XDG_RUNTIME_DIR`, the same on both
        hosts: on the laptop the agent listens on
        `$XDG_RUNTIME_DIR/sk-agent.sock` (mode 600), and the main connection
        forwards it to the server, where it is `$XDG_RUNTIME_DIR/sk-agent.sock`
        of the same user (an ssh `RemoteForward` of the server's path to the
        laptop's, which reads this value). The server's sshd replaces a socket
        that a dropped connection left behind (`StreamLocalBindUnlink`).
      '';
    };

    localSocket = mkOption {
      type = types.str;
      default = "sk-agent-local.sock";
      readOnly = true;
      description = ''
        The socket of the laptop's local agent, as a name in
        `$XDG_RUNTIME_DIR`: `$XDG_RUNTIME_DIR/sk-agent-local.sock` (mode
        600). That agent holds the handles of `ravnix.laptop.gitKeys` for
        ssh on the laptop itself, with the same popup before each signature
        as the agent on `ravnix.skAgent.socket`, and it is never forwarded:
        the server cannot reach it.
      '';
    };

    keys = mkOption {
      type = types.listOf (
        types.submodule (
          { config, ... }:
          {
          options = {
            handle = mkOption {
              type = ravnix.absolutePath;
              example = "/home/alice/.ssh/keys/github-sk";
              description = ''
                The key handle on the laptop, as an absolute path in a string
                (a Nix path would copy it into the store): the file without
                `.pub` that `ssh-keygen -t ed25519-sk` wrote. Without a
                passphrase, since the agent loads it with nobody to type one.
              '';
            };
            publicKey = mkOption {
              type = publicKey;
              example = "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tExampleOnlyNotARealKey alice@example.org";
              description = ''
                The handle's public half, the one line of its `.pub` file. The
                laptop's agent loads the handle only if its public half is this
                one, and ssh on the server offers the git hosts this key and no
                other that the agent may hold.
              '';
            };
            label = mkOption {
              type = types.strMatching "[^\n]{1,60}";
              example = "git: GitHub and Forgejo";
              default =
                {
                  git = "git";
                  sudo = "sudo on the server";
                  sudo-password = "sudo on the server (password)";
                }
                .${config.use};
              defaultText = lib.literalExpression ''{ git = "git"; sudo = "sudo on the server"; sudo-password = "sudo on the server (password)"; }.''${use}'';
              description = ''
                What the key is for, in words: the laptop's popup shows it
                before each signature the agent makes with this key, so a
                touch can be told apart (a git push from a sudo on the
                server). One line of at most 60 characters. Only a
                `sudo-password` key's may start with `ravnix-password: `,
                the prefix the popup asks for the laptop's password by.
              '';
            };
            use = mkOption {
              type = types.enum [
                "git"
                "sudo"
                "sudo-password"
              ];
              default = "git";
              description = ''
                What the server uses the key for. `git`: ssh on the server
                offers it to `ravnix.skAgent.hosts`. `sudo`: the server's sudo
                accepts a signature by it through the forwarded agent (and
                only by such a key), and ssh offers it to no host. Only a
                security key (`sk-` type) may be `sudo`. `sudo-password`:
                the fallback for when the security key is not there, a plain
                key (`ssh-keygen -t ed25519`) that the laptop's agent signs
                with only after the laptop's own password is typed into its
                popup there, never on the server; the server's sudo accepts
                its signature as a `sudo` key's, tried after them, and ssh
                offers it to no host. At most one key may be
                `sudo-password`, and like a `sudo` key it may sign in
                nowhere. It costs this: a program of the user's on the
                laptop could read the key and sudo on the server without a
                popup.
              '';
            };
          };
          }
        )
      );
      default = [ ];
      description = ''
        The security key's handles. The laptop runs an agent of their own on
        `ravnix.skAgent.socket`, apart from rbw's (the one `SSH_AUTH_SOCK`
        names) and from any other, that holds these and nothing else. Empty:
        the laptop runs no such agent.
      '';
    };

    hosts = mkOption {
      type = types.listOf ravnix.address;
      default = [ ];
      example = [
        "github.com"
        "git.example.org"
      ];
      description = ''
        The git hosts that ssh on the server reaches with the security key,
        as git's remotes name them (`git@HOST:...`, `ssh://git@HOST:PORT/...`).
        For these, ssh uses the laptop's agent through the forwarded socket
        and no other agent, rbw's included, and offers the keys of
        `ravnix.skAgent.keys` alone; while the laptop is not connected it
        stops at once with a message that says so. Empty: the server leaves
        ssh as it is.
      '';
    };
  };
}
