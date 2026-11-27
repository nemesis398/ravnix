# sudo on the server by a touch on the security key at the laptop. When a key
# of ravnix.skAgent.keys has `use = "sudo"`, the server's sudo authenticates
# with pam_rssh: it makes a fresh random challenge of 32 bytes, asks the
# agent the laptop forwards (modules/glue/sk-agent.nix) to sign it with one
# of those keys, and checks the signature itself. The laptop's agent asks
# before it signs (the key's label, "sudo on the server" by default) and
# the key wants a touch, so each sudo takes an Allow and a touch at the
# laptop. Without the laptop there is no agent, pam_rssh fails, and sudo
# falls through to the password the server's account does not have: it fails
# as before. Root by the deploy key (hosts/server/deploy.nix) stays as it is.
# Without a sudo key nothing here applies, on either shape.
#
# The fallback without the security key: one key of use = "sudo-password",
# a plain key whose popup on the laptop asks for the laptop's password
# (ravnix-tap-ask checks it with the laptop's PAM) instead of Allow and a
# touch. Its public half follows the security keys' in the key file.
# pam_rssh asks the agent to sign with each key it holds that is in the file,
# in the agent's order, and goes on to the next when one fails to sign; with
# the security key unplugged, the security key's signature fails and the
# password key's is asked for. The password is typed on the laptop alone,
# never on the server, so an agent on the server never sees it or the key.
# What it gives up: the key sits decrypted in the laptop's agent, so a
# program of the user's on the laptop can sign with it without a popup.
# Only one such key, and like the sudo keys it may sign in nowhere.
#
# What pam_rssh is given, and why:
#   - The keys: /etc/ravnix/sudo-keys, a file in the store linked from /etc,
#     so root's and read-only, holding exactly the public halves of the sudo
#     keys (type and base64, no comment). Not the account's login keys
#     (pam_rssh's default in NixOS, /etc/ssh/authorized_keys.d/$ruser), not
#     ~/.ssh/authorized_keys, which the account could write, and no key
#     command.
#   - The agent: /run/user/<uid>/sk-agent.sock, the path the forward writes
#     (ravnix.skAgent.socket), as a module argument in /etc/pam.d/sudo.
#     pam_rssh reads SSH_AUTH_SOCK only when ssh_agent_addr is not given, so
#     neither rbw's agent nor any agent the caller names in its environment
#     is asked, whatever sudo keeps of the environment (sudo -E, env_keep)
#     or the caller exports. pam_rssh's variables are PAM items alone
#     (service, user, tty, rhost, ruser), so the uid cannot come from them:
#     it comes from users.users.<user>.uid, which the host has to fix (the
#     uid `id -u` shows on the server), or the build fails.
#   - sudo alone: no other PAM service gets pam_rssh, so su, login and sshd
#     take no signature from the agent. The module serves sudo, not sudo-rs
#     or doas.
#   - No ticket (timestamp_timeout=0): sudo would otherwise let the account
#     in again without asking for five minutes after a touch, from the same
#     terminal, and every sudo is to show on the laptop. The deploy assertion
#     refuses a setting that would win over it (a later one, or one for a
#     user), a sudoers that includes other files, and an /etc/sudoers of
#     another module.
#   - `cue`: sudo says to go to the laptop, as the touch is waited for there.
# hosts/server/deploy.nix refuses pam_rssh in every other form, and
# pam_ssh_agent_auth in any.
#
# What a process of the account on the server can do, an agent among them:
#   - Ask for a sudo. The laptop shows the label and waits; nothing happens
#     without Allow and a touch. The popup cannot tell which command on the
#     server asked, so a process that runs a sudo of its own at the moment
#     the user runs one, or that puts a relay of its own at the socket (the
#     socket's directory is the account's), can get the touch meant for the
#     user's sudo, and the user's sudo then fails. A touch for "sudo on the
#     server" is a touch for any sudo of the account at that moment, as a
#     password typed into the account's terminal is for whatever reads it.
#     One touch opens one sudo, and a challenge is never asked twice, so a
#     signature cannot be kept for later.
#   - Ask the forwarded agent to sign anything else with the sudo key, and
#     the laptop shows "sudo on the server" for it. So the sudo key must sign
#     in nowhere: no authorized_keys, no git host (ssh on the server offers
#     it to none, modules/glue/sk-agent.nix). The server asserts what it
#     sees of that: the key is no user's authorized key, no deploy key, no
#     key for git and not the signing key. A git host or another machine
#     that takes it is beyond what the configuration sees.
#   - Put any socket or link at /run/user/<uid>/sk-agent.sock. sudo, as root,
#     connects to it and speaks the agent protocol to whatever is there: a
#     request for the keys and a request to sign the challenge, nothing else.
#     Only a signature over that challenge by a key of the file lets sudo
#     through. An agent of its own can hold sudo up for as long as it likes
#     (pam_rssh has no timeout; Ctrl-C ends it) or have it allocate what an
#     answer's length field claims, up to 4 GiB: that is its own sudo it
#     spoils, and the server's memory.
#   - Not: make sudo read another key file or ask another socket (both are in
#     /etc/pam.d/sudo, from the store), have rbw's agent or any agent but the
#     one at that path asked, or get in with a key that is not in the file.
#
# What pam_rssh does not check, and so rests on the key: a security key's
# signature carries a flag for the touch, which sshd requires and pam_rssh
# (1.2.1, nixpkgs) ignores. The touch is the authenticator's, which asks for
# it unless the handle was made with `ssh-keygen -O no-touch-required`, so
# make the sudo handle without that option. Nor does it check the PIN
# (verify-required). A sudo key that is no security key's would sign without
# a touch at all, so the build refuses it, on both shapes.
#
# nixpkgs adds `Defaults env_keep+=SSH_AUTH_SOCK` to sudoers while pam_rssh
# is on: the command sudo runs keeps the caller's SSH_AUTH_SOCK (rbw's
# agent). It plays no part in the authentication above.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.ravnix.skAgent;
  user = config.ravnix.user.username;
  uid = config.users.users.${user}.uid;

  bare = key: lib.concatStringsSep " " (lib.take 2 (lib.splitString " " key));
  indexed = lib.imap0 (i: k: k // { index = i; }) cfg.keys;
  sudoKeys = lib.filter (k: k.use == "sudo") indexed;
  passwordKeys = lib.filter (k: k.use == "sudo-password") indexed;
  # What the key file holds: the security keys first, then the password key.
  fileKeys = sudoKeys ++ passwordKeys;
  inherit (import ../options/types.nix { inherit lib; }) isSecurityKey;
  notSecurityKeys = lib.filter (k: !isSecurityKey k.publicKey) sudoKeys;
  typeOf = key: lib.head (lib.splitString " " key);
  server = config.ravnix.shape == "server" && fileKeys != [ ];

  # Every key line the server signs in with, or offers a git host: each
  # user's authorized keys, the deploy keys, the keys for git and the
  # signing key. A sudo key whose base64 is a word of one of them signs in
  # somewhere. (Key files that users.users.*.openssh.authorizedKeys.keyFiles
  # names are not read.)
  signInLines =
    lib.concatMap (u: u.openssh.authorizedKeys.keys) (lib.attrValues config.users.users)
    ++ config.ravnix.server.deployKeys
    ++ map (k: k.publicKey) (lib.filter (k: k.use == "git") cfg.keys)
    ++ [ config.ravnix.user.signingKey ];
  wordsOf = line: lib.filter (w: builtins.isString w && w != "") (builtins.split "[[:space:]]+" line);
  blobOf = key: lib.elemAt (lib.splitString " " key) 1;
  signsIn = k: lib.any (line: lib.elem (blobOf k.publicKey) (wordsOf line)) signInLines;
in
{
  config = lib.mkMerge [
    {
      assertions = map (k: {
        assertion = false;
        message = "ravnix.skAgent.keys[${toString k.index}] has use = \"sudo\" and is an ${typeOf k.publicKey} key${
          lib.optionalString (lib.hasPrefix "sk-" (typeOf k.publicKey)) " whose base64 holds another type"
        }, not a security key's (sk-, in its type word and its base64 alike): the server's sudo would take its signature without a touch at the laptop. Make the sudo key with ssh-keygen -t ed25519-sk.";
      }) notSecurityKeys
      ++ [
        {
          assertion = lib.length passwordKeys <= 1;
          message = "ravnix.skAgent.keys has ${toString (lib.length passwordKeys)} keys with use = \"sudo-password\" (${
            lib.concatMapStringsSep ", " (k: "[${toString k.index}]") passwordKeys
          }): the server's sudo takes at most one plain key, the one whose popup asks for the laptop's password. Keep one.";
        }
      ]
      ++ map (k: {
        assertion = sudoKeys != [ ];
        message = "ravnix.skAgent.keys[${toString k.index}] has use = \"sudo-password\", and no key has use = \"sudo\": the server's sudo would take the laptop's password alone, with no security key to come first. The password key is the fallback for the security key's sudo key: list that one too (ssh-keygen -t ed25519-sk), or drop the password key.";
      }) passwordKeys;
    }

    (lib.mkIf server {
      assertions = [
        {
          assertion = uid != null;
          message = "ravnix.skAgent.keys has a sudo key, and users.users.${user}.uid is not set: sudo asks the forwarded agent at /run/user/<uid>/${cfg.socket}, and pam_rssh cannot learn the uid by itself. Set it to the account's uid on the server (id -u).";
        }
      ]
      ++ map (k: {
        assertion = !signsIn k;
        message = "ravnix.skAgent.keys[${toString k.index}] is a sudo key (use = \"${k.use}\"), and the same key signs in on the server or is offered to a git host: it is among users.users.*.openssh.authorizedKeys.keys, ravnix.server.deployKeys, the keys with use = \"git\" or ravnix.user.signingKey. The laptop shows \"${k.label}\" for every signature the server asks of it, so a login with it would look like a sudo there. The sudo key is to sign in nowhere: give it a key of its own.";
      }) fileKeys;

      # hosts/server/deploy.nix builds the same file and compares the two.
      environment.etc."ravnix/sudo-keys".source = pkgs.writeText "ravnix-sudo-keys" (
        lib.concatLines (map (k: bare k.publicKey) fileKeys)
      );

      security.pam.rssh = {
        enable = true;
        settings = {
          auth_key_file = "/etc/ravnix/sudo-keys";
          ssh_agent_addr = "/run/user/${toString uid}/${cfg.socket}";
          cue = true;
          cue_prompt = "sudo waits for the laptop: allow it there, then touch the security key.";
        };
      };
      security.pam.services.sudo.rssh = true;

      security.sudo.extraConfig = ''
        # Every sudo takes a touch at the laptop (modules/glue/sk-sudo.nix).
        Defaults timestamp_timeout=0
      '';
    })
  ];
}
