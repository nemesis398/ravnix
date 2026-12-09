# sudo on the server by a touch on the security key at the laptop
# (modules/glue/sk-sudo.nix, and its assertion in hosts/server/deploy.nix).
#
# Evaluated, it checks: a server with a key of ravnix.skAgent.keys whose use
# is "sudo" gives sudo, and sudo alone, pam_rssh with the root-owned
# /etc/ravnix/sudo-keys (the public halves of exactly those keys, a store
# file) and the forwarded agent's socket /run/user/<uid>/sk-agent.sock, and
# takes no sudo ticket; without such a key, or on the laptop, nothing of it
# is there. A sudo key that is no security key's fails, on either shape, by
# its type word or by the type its base64 holds (an sk- word on a plain key),
# and so does a server whose account has no fixed uid, or where the sudo key
# signs in somewhere: a user's authorized key, a deploy key, a git key. And
# the deploy assertion
# refuses every other form: security.pam.sshAgentAuth, pam_rssh for another
# service or in a file of /etc/pam.d of its own, another key file or a key
# command, the agent of SSH_AUTH_SOCK or another socket, another key in the
# file or a file the account owns, a second pam_rssh line or one whose
# arguments are commented out, inside a bracketed argument (the cue prompt's
# text) or continued on the next line, settings that only a decoy in the
# line names, an /etc/pam.d/sudo that is not sudo's PAM text, another build
# of the module, and pam_rssh with no sudo key at all. With a sudo key, sudo
# keeps no ticket: a later or narrower timestamp_timeout, a sudoers that
# includes other files, another /etc/sudoers and sudo-rs are refused.
# Beside the security keys, the file may hold one key more, a plain one, and
# only one whose use is "sudo-password" (huginn's password stands in for the
# touch): it comes after the security keys, a second such key fails on either
# shape and at the deploy assertion, and so does one that signs in somewhere
# (a git key, a deploy key), and a plain key of another use still fails.
#
# On a running server (one VM, the server shape), with a stand-in agent that
# signs as a security key would (an sk-ssh-ed25519 key made of nixpkgs' test
# ed25519 key, with the user-presence flag set and no touch): sudo opens with
# the stand-in at the socket holding the listed key, and asks it again for the
# next sudo, also for a second sudo from the same shell on the same terminal,
# where a ticket would let it in; it stays shut, and falls through to the
# password, which the account has none of, when the agent there holds another
# key, signs something other than the challenge, is not there, or left a dead
# socket;
# and a willing agent with the listed key somewhere else is never asked, also
# with SSH_AUTH_SOCK naming it, while the socket holds another key or
# nothing. The key file is root's, and the account cannot write it. With the
# password key in the agent as well: while the security key signs, sudo
# takes its signature and the askpass is not run; with the security key's
# signature refused (no security key plugged in), pam_rssh goes on to the
# password key, whose signature the stand-in makes only after a stand-in
# askpass allows it, and sudo opens; with the askpass refusing, it stays shut.
{
  self,
  inputs,
  lib,
  pkgs,
  system,
  ...
}:
let
  me = import ../../templates/default/me.nix;
  user = me.ravnix.user.username;
  snakeoil = import "${pkgs.path}/nixos/tests/ssh-keys.nix" pkgs;
  bare = key: lib.concatStringsSep " " (lib.take 2 (lib.splitString " " key));

  # nixpkgs' test ed25519 key (snakeOilEd25519PublicKey) as a security key's
  # public half: the same 32 bytes in an sk-ssh-ed25519 blob, with the
  # application "ssh:". The stand-in agent below builds the same blob from
  # the private key, and the VM test checks that it does.
  skStandIn = "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIDPQXmEVMVLmeFRyafKMVWgPDkv8/uRBTwmcEDatZzMDAAAABHNzaDo= sudo-stand-in";

  gitKey = {
    handle = "/home/${user}/.ssh/keys/github-sk";
    publicKey = "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tExampleOnlyNotARealKey alice@example.org";
  };
  sudoKey = {
    handle = "/home/${user}/.ssh/keys/sudo-sk";
    publicKey = "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tExampleOnlySudoKeyOne alice@example.org";
    use = "sudo";
  };
  sudoKey2 = {
    handle = "/home/${user}/.ssh/keys/sudo2-sk";
    publicKey = "sk-ecdsa-sha2-nistp256@openssh.com AAAAInNrLWVjZHNhLXNoYTItbmlzdHAyNTZAb3BlbnNzaC5jb20ExampleOnlySudoKeyTwo alice@example.org";
    use = "sudo";
  };
  # The fallback by huginn's password: a plain key, which the laptop's agent
  # signs with after the password is typed there.
  passwordKey = {
    handle = "/home/${user}/.ssh/keys/muninn-sudo-pw";
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnlyPasswordKeyOneExampleOnlyPasswordKey pw";
    use = "sudo-password";
  };
  passwordKey2 = {
    handle = "/home/${user}/.ssh/keys/muninn-sudo-pw2";
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnlyPasswordKeyTwoExampleOnlyPasswordKey pw2";
    use = "sudo-password";
  };
  plainSudoKey = {
    handle = "/home/${user}/.ssh/keys/plain";
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnlyNotARealKeyExampleOnlyNotARealKey plain";
    use = "sudo";
  };
  # A security key's type word in front of another key's base64. ssh and
  # pam_rssh read the type the base64 holds, so the first is a plain ed25519
  # key, which signs without a touch, and the second an sk-ssh-ed25519 key
  # under the sk-ecdsa word.
  disguisedSudoKey = {
    handle = "/home/${user}/.ssh/keys/disguised";
    publicKey = "sk-ssh-ed25519@openssh.com AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnlyNotARealKeyExampleOnlyNotARealKey disguised";
    use = "sudo";
  };
  swappedSudoKey = {
    handle = "/home/${user}/.ssh/keys/swapped";
    publicKey = "sk-ecdsa-sha2-nistp256@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tExampleOnlySwappedKey swapped";
    use = "sudo";
  };

  quiet = {
    warnings = lib.mkForce [ ];
    ravnix.editor.languages = lib.mkForce [ "nix" ];
  };
  server =
    extra:
    inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules = [
        self.nixosModules.server
        ../../templates/default/me.nix
        quiet
        {
          boot.loader.grub.enable = false;
          fileSystems."/" = {
            device = "none";
            fsType = "tmpfs";
          };
          system.stateVersion = "26.11";
        }
        extra
      ];
    };
  laptop =
    extra:
    inputs.nixpkgs.lib.nixosSystem {
      modules = [
        ../../templates/default/me.nix
        quiet
        { system.stateVersion = "26.05"; }
        self.nixosModules.laptop
        self.nixosModules.hardware-ideapad-pro-5-16ahp9
        extra
      ];
    };
  failedOf = s: map (a: a.message) (lib.filter (a: !a.assertion) s.config.assertions);

  withSudo = {
    ravnix.skAgent.keys = lib.mkForce [
      gitKey
      sudoKey
    ];
    users.users.${user}.uid = 1000;
  };
  rsshSo = "${pkgs.pam_rssh}/lib/libpam_rssh.so";

  plain = server { };
  sudoHost = server withSudo;
  twoSudo = server {
    imports = [ withSudo ];
    ravnix.skAgent.keys = lib.mkForce [
      sudoKey
      gitKey
      sudoKey2
    ];
  };
  passwordHost = server {
    imports = [ withSudo ];
    ravnix.skAgent.keys = lib.mkForce [
      gitKey
      sudoKey
      passwordKey
    ];
  };
  laptopPasswords = laptop {
    ravnix.skAgent.keys = lib.mkForce [
      sudoKey
      passwordKey
      passwordKey2
    ];
  };
  laptopSudo = laptop { ravnix.skAgent.keys = lib.mkForce [ gitKey sudoKey ]; };
  laptopPlain = laptop { ravnix.skAgent.keys = lib.mkForce [ plainSudoKey ]; };
  laptopDisguised = laptop { ravnix.skAgent.keys = lib.mkForce [ disguisedSudoKey ]; };

  # Every PAM file of a host, and its lines that name rssh.
  pamTexts =
    s:
    lib.mapAttrsToList (name: svc: {
      inherit name;
      text = svc.text;
    }) (lib.filterAttrs (_: svc: svc.enable && svc.text != null) s.config.security.pam.services);
  rsshLines =
    s:
    lib.concatMap (
      f:
      map (line: {
        inherit (f) name;
        inherit line;
      }) (lib.filter (lib.hasInfix "rssh") (lib.splitString "\n" f.text))
    ) (pamTexts s);
  etcKeys = s: s.config.environment.etc."ravnix/sudo-keys" or null;
  sudoConfig = s: s.config.security.sudo.extraConfig;

  # A server with a sudo key that breaks one promise, and the words the
  # message of the assertion that stops it must hold.
  breaks = {
    "a sudo key that is no security key's" = {
      module.ravnix.skAgent.keys = lib.mkForce [
        gitKey
        plainSudoKey
      ];
      says = "not a security key's";
    };
    "a sudo key that is no security key's, at the deploy assertion" = {
      module.ravnix.skAgent.keys = lib.mkForce [
        gitKey
        plainSudoKey
      ];
      says = "security.pam.rssh";
    };
    "a sudo key with a security key's type word on a plain key's base64" = {
      module.ravnix.skAgent.keys = lib.mkForce [
        gitKey
        disguisedSudoKey
      ];
      says = "not a security key's";
    };
    "a sudo key with a security key's type word on a plain key's base64, at the deploy assertion" = {
      module.ravnix.skAgent.keys = lib.mkForce [
        gitKey
        disguisedSudoKey
      ];
      says = "security.pam.rssh is on in a form other";
    };
    "a sudo key whose type word is not the type its base64 holds" = {
      module.ravnix.skAgent.keys = lib.mkForce [
        gitKey
        swappedSudoKey
      ];
      says = "not a security key's";
    };
    "the sudo key among the account's login keys" = {
      module.users.users.${user}.openssh.authorizedKeys.keys = [
        "from=\"192.0.2.1\" ${sudoKey.publicKey}"
      ];
      says = "to sign in nowhere";
    };
    "the sudo key as another user's login key" = {
      module.users.users.ravnix-other = {
        isNormalUser = true;
        openssh.authorizedKeys.keys = [ (bare sudoKey.publicKey) ];
      };
      says = "to sign in nowhere";
    };
    "the sudo key as a deploy key" = {
      module.ravnix.server.deployKeys = [ sudoKey.publicKey ];
      says = "to sign in nowhere";
    };
    "the sudo key listed again for git" = {
      module.ravnix.skAgent.keys = lib.mkForce [
        gitKey
        sudoKey
        (sudoKey // {
          handle = "/home/${user}/.ssh/keys/sudo-again";
          use = "git";
        })
      ];
      says = "to sign in nowhere";
    };
    "an account with no fixed uid" = {
      module.users.users.${user}.uid = lib.mkForce null;
      says = "users.users.${user}.uid";
    };
    "sudo by pam_ssh_agent_auth as well" = {
      module.security.pam.sshAgentAuth.enable = true;
      says = "security.pam.sshAgentAuth";
    };
    "pam_rssh for login too" = {
      module.security.pam.services.login.rssh = true;
      says = "security.pam.rssh";
    };
    "pam_rssh for sshd too" = {
      module.security.pam.services.sshd.rssh = true;
      says = "security.pam.rssh";
    };
    "pam_rssh with the account's login keys" = {
      module.security.pam.rssh.settings.auth_key_file = lib.mkForce "/etc/ssh/authorized_keys.d/$ruser";
      says = "security.pam.rssh";
    };
    "pam_rssh with a key command" = {
      module.security.pam.rssh.settings.authorized_keys_command = "/run/current-system/sw/bin/cat";
      says = "security.pam.rssh";
    };
    "pam_rssh asking the agent of SSH_AUTH_SOCK" = {
      module.security.pam.rssh.settings.ssh_agent_addr = lib.mkForce null;
      says = "security.pam.rssh";
    };
    "pam_rssh asking another socket" = {
      module.security.pam.rssh.settings.ssh_agent_addr = lib.mkForce "/tmp/agent.sock";
      says = "security.pam.rssh";
    };
    "pam_rssh from another build" = {
      module.security.pam.services.sudo.rules.auth.rssh.modulePath = lib.mkForce "/run/current-system/sw/lib/libpam_rssh.so";
      says = "security.pam.rssh";
    };
    "a second pam_rssh rule for sudo" = {
      module.security.pam.services.sudo.rules.auth.rssh-home = {
        order = 100;
        control = "sufficient";
        modulePath = rsshSo;
        settings.auth_key_file = "/home/${user}/.ssh/authorized_keys";
      };
      says = "security.pam.rssh";
    };
    "sudo's PAM file with the arguments commented out" = {
      module.security.pam.services.sudo.text = lib.mkForce ''
        auth sufficient ${rsshSo} # auth_key_file=/etc/ravnix/sudo-keys ssh_agent_addr=/run/user/1000/sk-agent.sock
        auth required pam_deny.so
        account required pam_unix.so
      '';
      says = "security.pam.rssh";
    };
    "pam_rssh's key file and socket only as words in its cue prompt" = {
      module.security.pam.rssh.settings = {
        auth_key_file = lib.mkForce null;
        ssh_agent_addr = lib.mkForce null;
        cue_prompt = lib.mkForce "go auth_key_file=/etc/ravnix/sudo-keys ssh_agent_addr=/run/user/1000/sk-agent.sock ";
      };
      says = "do not name /etc/ravnix/sudo-keys";
    };
    "sudo's rule alone asking the agent of SSH_AUTH_SOCK" = {
      module.security.pam.services.sudo.rules.auth.rssh.settings.ssh_agent_addr = lib.mkForce null;
      says = "do not name /etc/ravnix/sudo-keys";
    };
    "sudo's PAM file with the arguments inside a bracketed argument" = {
      module.security.pam.services.sudo.text = lib.mkForce ''
        auth sufficient ${rsshSo} [cue_prompt=go auth_key_file=/etc/ravnix/sudo-keys ssh_agent_addr=/run/user/1000/sk-agent.sock ]
        auth required pam_deny.so
        account required pam_unix.so
      '';
      says = "not one pam_rssh line, for sudo, in the one form";
    };
    "sudo's pam_rssh line continued on the next" = {
      module.security.pam.services.sudo.text = lib.mkForce ''
        auth sufficient ${rsshSo} auth_key_file=/etc/ravnix/sudo-keys ssh_agent_addr=/run/user/1000/sk-agent.sock \
          authorized_keys_command=/run/current-system/sw/bin/cat
        auth required pam_deny.so
        account required pam_unix.so
      '';
      says = "continued on the next";
    };
    "/etc/pam.d/sudo from somewhere else" = {
      module.environment.etc."pam.d/sudo".source = lib.mkForce (
        pkgs.writeText "other-sudo-pam" ''
          auth sufficient pam_permit.so
          account required pam_unix.so
        ''
      );
      says = "/etc/pam.d/sudo is not security.pam.services.sudo's";
    };
    "another entry of /etc put at pam.d/sudo" = {
      module.environment.etc.ravnix-sudo-pam = {
        target = "pam.d//sudo";
        text = ''
          auth sufficient pam_permit.so
        '';
      };
      says = "/etc/pam.d/sudo is not security.pam.services.sudo's";
    };
    "/etc/pam.d as a whole from somewhere else" = {
      module.environment.etc."pam.d".source = "/home/${user}/pam.d";
      says = "/etc/pam.d/sudo is not security.pam.services.sudo's";
    };
    "pam_rssh in a PAM file put into /etc under another name" = {
      module.environment.etc.ravnix-direct = {
        target = "pam.d/ravnix-direct";
        text = ''
          auth sufficient ${rsshSo} auth_key_file=/etc/ravnix/sudo-keys ssh_agent_addr=/run/user/1000/sk-agent.sock
        '';
      };
      says = "not one pam_rssh line, for sudo, in the one form";
    };
    "a PAM file of its own with pam_rssh" = {
      module.security.pam.services.ravnix-other = {
        text = ''
          auth sufficient ${rsshSo} auth_key_file=/etc/ravnix/sudo-keys ssh_agent_addr=/run/user/1000/sk-agent.sock
        '';
      };
      says = "security.pam.rssh";
    };
    "pam_rssh in a PAM file put into /etc directly" = {
      module.environment.etc."pam.d/ravnix-direct".text = ''
        auth sufficient ${rsshSo} auth_key_file=/etc/ravnix/sudo-keys ssh_agent_addr=/run/user/1000/sk-agent.sock
      '';
      says = "security.pam.rssh";
    };
    "another key in the sudo key file" = {
      module.environment.etc."ravnix/sudo-keys".source = lib.mkForce (
        pkgs.writeText "other-sudo-keys" "${bare plainSudoKey.publicKey}\n"
      );
      says = "security.pam.rssh";
    };
    "a sudo key file the account owns" = {
      module.environment.etc."ravnix/sudo-keys" = {
        mode = "0644";
        inherit user;
      };
      says = "security.pam.rssh";
    };
    "a later timestamp_timeout in sudo's configuration" = {
      module.security.sudo.extraConfig = lib.mkAfter ''
        Defaults timestamp_timeout=5
      '';
      says = "sudo may keep a ticket";
    };
    "a ticket for the account alone" = {
      module.security.sudo.extraConfig = lib.mkBefore ''
        Defaults:${user} timestamp_timeout=5
      '';
      says = "sudo may keep a ticket";
    };
    "a sudoers that includes other files" = {
      module.security.sudo.extraConfig = lib.mkAfter ''
        @includedir /etc/sudoers.d
      '';
      says = "sudo may keep a ticket";
    };
    "/etc/sudoers from somewhere else" = {
      module.environment.etc.sudoers.source = lib.mkForce (
        pkgs.writeText "other-sudoers" ''
          root ALL=(ALL:ALL) SETENV: ALL
          %wheel ALL=(ALL:ALL) SETENV: ALL
        ''
      );
      says = "sudo may keep a ticket";
    };
    "sudo-rs in place of sudo" = {
      module = {
        security.sudo.enable = lib.mkForce false;
        security.sudo-rs.enable = true;
      };
      says = "sudo is not nixpkgs' sudo";
    };
    "two password keys" = {
      module.ravnix.skAgent.keys = lib.mkForce [
        gitKey
        sudoKey
        passwordKey
        passwordKey2
      ];
      says = "keys with use = \"sudo-password\"";
    };
    "two password keys, at the deploy assertion" = {
      module.ravnix.skAgent.keys = lib.mkForce [
        gitKey
        sudoKey
        passwordKey
        passwordKey2
      ];
      says = "security.pam.rssh is on in a form other";
    };
    "a password key that is also a git key" = {
      module.ravnix.skAgent.keys = lib.mkForce [
        gitKey
        sudoKey
        passwordKey
        {
          handle = "/home/${user}/.ssh/keys/pw-as-git";
          publicKey = "${bare passwordKey.publicKey} as-git";
        }
      ];
      says = "signs in on the server";
    };
    "a password key that is also a deploy key" = {
      module = {
        ravnix.skAgent.keys = lib.mkForce [
          gitKey
          sudoKey
          passwordKey
        ];
        ravnix.server.deployKeys = lib.mkForce [ "${bare passwordKey.publicKey} deploy" ];
      };
      says = "signs in on the server";
    };
    "a password key beside a plain sudo key, at the deploy assertion" = {
      module.ravnix.skAgent.keys = lib.mkForce [
        gitKey
        plainSudoKey
        passwordKey
      ];
      says = "security.pam.rssh is on in a form other";
    };
    "a password key and no sudo key" = {
      # Above withSudo's mkForce, which would add its sudo key to these.
      module.ravnix.skAgent.keys = lib.mkOverride 40 [
        gitKey
        passwordKey
      ];
      says = "and no key has use = \"sudo\"";
    };
    "/etc/ravnix as a whole from somewhere else" = {
      module.environment.etc."ravnix".source = "/home/${user}/ravnix-etc";
      says = "security.pam.rssh";
    };
  };
  notCaught = lib.filterAttrs (
    _: b:
    !(lib.any (lib.hasInfix b.says) (failedOf (server {
      imports = [
        withSudo
        b.module
      ];
    })))
  ) breaks;

  # And without a sudo key, pam_rssh is refused in any form.
  plainBreaks = {
    "pam_rssh with no sudo key" = {
      module.security.pam.rssh.enable = true;
      says = "security.pam.rssh";
    };
    "pam_rssh for sudo with no sudo key" = {
      module = {
        security.pam.rssh.enable = true;
        security.pam.services.sudo.rssh = true;
        security.pam.rssh.settings.auth_key_file = "/etc/ravnix/sudo-keys";
      };
      says = "security.pam.rssh";
    };
  };
  plainNotCaught = lib.filterAttrs (
    _: b: !(lib.any (lib.hasInfix b.says) (failedOf (server b.module)))
  ) plainBreaks;

  sudoLines = rsshLines sudoHost;
  sudoLine = (lib.head (sudoLines ++ [ { line = ""; } ])).line;

  check = cond: msg: lib.optional (!cond) msg;
  failures =
    check (failedOf plain == [ ]) "the server shape with the template's values fails: ${toString (failedOf plain)}"
    ++ check (!plain.config.security.pam.rssh.enable) "a server with no sudo key turns pam_rssh on"
    ++ check (rsshLines plain == [ ]) "a server with no sudo key has pam_rssh in a PAM file: ${builtins.toJSON (rsshLines plain)}"
    ++ check (etcKeys plain == null) "a server with no sudo key has /etc/ravnix/sudo-keys"
    ++ check (!lib.hasInfix "timestamp_timeout" (sudoConfig plain)) "a server with no sudo key changes sudo's ticket"
    ++ check (failedOf sudoHost == [ ]) "a server with a sudo key fails: ${toString (failedOf sudoHost)}"
    ++ check sudoHost.config.security.pam.rssh.enable "a server with a sudo key does not turn pam_rssh on"
    ++ check (map (l: l.name) sudoLines == [ "sudo" ])
      "pam_rssh is not in sudo's PAM file alone, and once: ${builtins.toJSON sudoLines}"
    ++ check (lib.hasPrefix "auth sufficient ${rsshSo} " sudoLine) "sudo's pam_rssh line is not `auth sufficient` with nixpkgs' pam_rssh: ${sudoLine}"
    ++ check (lib.hasInfix " auth_key_file=/etc/ravnix/sudo-keys " sudoLine) "sudo's pam_rssh does not read /etc/ravnix/sudo-keys: ${sudoLine}"
    ++ check (lib.hasInfix " ssh_agent_addr=/run/user/1000/sk-agent.sock " sudoLine)
      "sudo's pam_rssh does not ask the forwarded agent at /run/user/1000/sk-agent.sock: ${sudoLine}"
    ++ check (!lib.hasInfix "authorized_keys_command" sudoLine) "sudo's pam_rssh runs a key command: ${sudoLine}"
    ++ check ((etcKeys sudoHost).mode or null == "symlink") "/etc/ravnix/sudo-keys is no link into the store"
    ++ check (lib.hasInfix "Defaults timestamp_timeout=0" (sudoConfig sudoHost))
      "sudo keeps a ticket, so a sudo within its time takes no touch"
    ++ check (failedOf twoSudo == [ ]) "a server with two sudo keys fails: ${toString (failedOf twoSudo)}"
    ++ check (failedOf passwordHost == [ ]) "a server with a sudo key and a password key fails: ${toString (failedOf passwordHost)}"
    ++ check (map (l: l.name) (rsshLines passwordHost) == [ "sudo" ])
      "with a password key, pam_rssh is not in sudo's PAM file alone, and once: ${builtins.toJSON (rsshLines passwordHost)}"
    ++ check (map (k: k.label) (lib.filter (k: k.use == "sudo-password") passwordHost.config.ravnix.skAgent.keys) == [ "sudo on the server (password)" ])
      "a password key's label is not \"sudo on the server (password)\" by default"
    ++ check (lib.any (lib.hasInfix "keys with use = \"sudo-password\"") (failedOf laptopPasswords))
      "a laptop with two password keys is not refused"
    ++ check (failedOf laptopSudo == [ ]) "a laptop with a sudo key fails: ${toString (failedOf laptopSudo)}"
    ++ check (!laptopSudo.config.security.pam.rssh.enable) "a laptop with a sudo key turns pam_rssh on"
    ++ check (etcKeys laptopSudo == null) "a laptop with a sudo key has /etc/ravnix/sudo-keys"
    ++ check (lib.any (lib.hasInfix "not a security key's") (failedOf laptopPlain))
      "a laptop with a sudo key that is no security key's is not refused"
    ++ check (lib.any (lib.hasInfix "not a security key's") (failedOf laptopDisguised))
      "a laptop with a sudo key that has a security key's type word on a plain key's base64 is not refused"
    ++ lib.mapAttrsToList (
      name: b: "no assertion stops a server with ${name} (wanted a message with \"${b.says}\")"
    ) (notCaught // plainNotCaught);

  # A stand-in for the laptop's agent behind the forward: it holds the
  # ed25519 keys it is given as security keys (sk-ssh-ed25519, application
  # ssh:) and signs as a security key signs, with the user-presence flag set
  # and a counter, but takes no touch. "forge" signs other data than it was
  # asked to; "nosk" refuses every security key's signature, as the laptop's
  # agent does with no security key plugged in. A key given as plain:PATH is
  # held as a plain ssh-ed25519 key, and signed with only after the program
  # SSH_ASKPASS names, run with a confirm prompt as ssh-agent runs it, exits
  # 0. Each request is a line of its log.
  standInAgent = pkgs.writers.writePython3Bin "sk-stand-in" {
    libraries = [ pkgs.python3Packages.cryptography ];
    flakeIgnore = [
      "E501"
      "W503"
    ];
  } ''
    import hashlib
    import os
    import socket
    import struct
    import subprocess
    import sys
    import threading

    from cryptography.hazmat.primitives import serialization

    SK = b"sk-ssh-ed25519@openssh.com"
    PLAIN = b"ssh-ed25519"
    APP = b"ssh:"


    def string(b):
        return struct.pack(">I", len(b)) + b


    def read_string(buf, off):
        (n,) = struct.unpack_from(">I", buf, off)
        return buf[off + 4:off + 4 + n], off + 4 + n


    def recv_exact(conn, n):
        data = b""
        while len(data) < n:
            chunk = conn.recv(n - len(data))
            if not chunk:
                raise EOFError
            data += chunk
        return data


    mode, path, log = sys.argv[1:4]
    keys = []
    for name in sys.argv[4:]:
        plain = name.startswith("plain:")
        with open(name[len("plain:"):] if plain else name, "rb") as f:
            private = serialization.load_ssh_private_key(f.read(), None)
        raw = private.public_key().public_bytes(
            serialization.Encoding.Raw, serialization.PublicFormat.Raw
        )
        if plain:
            keys.append((string(PLAIN) + string(raw), private))
        else:
            keys.append((string(SK) + string(raw) + string(APP), private))
    counter = [0]
    lock = threading.Lock()


    def note(line):
        with lock, open(log, "a") as f:
            f.write(line + "\n")


    def answer(conn, payload):
        conn.sendall(struct.pack(">I", len(payload)) + payload)


    def serve(conn):
        try:
            while True:
                (n,) = struct.unpack(">I", recv_exact(conn, 4))
                msg = recv_exact(conn, n)
                if msg[0] == 11:
                    note("list")
                    body = struct.pack(">I", len(keys))
                    for blob, _ in keys:
                        body += string(blob) + string(b"stand-in")
                    answer(conn, bytes([12]) + body)
                elif msg[0] == 13:
                    blob, off = read_string(msg, 1)
                    data, off = read_string(msg, off)
                    found = [k for b, k in keys if b == blob]
                    if not found:
                        note("sign unknown")
                        answer(conn, bytes([5]))
                        continue
                    if blob.startswith(string(PLAIN)):
                        prompt = "Allow use of key ravnix-password: stand-in?\nKey fingerprint SHA256:stand-in"
                        allowed = subprocess.run([os.environ["SSH_ASKPASS"], prompt]).returncode == 0
                        note("sign plain " + ("allowed" if allowed else "refused"))
                        if not allowed:
                            answer(conn, bytes([5]))
                            continue
                        sig = found[0].sign(data)
                        answer(conn, bytes([14]) + string(string(PLAIN) + string(sig)))
                        continue
                    if mode == "nosk":
                        note("sign refused")
                        answer(conn, bytes([5]))
                        continue
                    note("sign " + mode)
                    if mode == "forge":
                        data = os.urandom(32)
                    with lock:
                        counter[0] += 1
                        count = counter[0]
                    flags = 0x01
                    signed = (
                        hashlib.sha256(APP).digest()
                        + bytes([flags])
                        + struct.pack(">I", count)
                        + hashlib.sha256(data).digest()
                    )
                    sig = found[0].sign(signed)
                    sigblob = string(SK) + string(sig) + bytes([flags]) + struct.pack(">I", count)
                    answer(conn, bytes([14]) + string(sigblob))
                else:
                    note("other %d" % msg[0])
                    answer(conn, bytes([5]))
        except (EOFError, ConnectionError):
            pass
        finally:
            conn.close()


    if os.path.lexists(path):
        os.unlink(path)
    server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    old = os.umask(0o177)
    server.bind(path)
    os.umask(old)
    server.listen(8)
    while True:
        conn, _ = server.accept()
        threading.Thread(target=serve, args=(conn,), daemon=True).start()
  '';

  # Stand-ins for the laptop's askpass for the password key: one allows (the
  # password was right), one refuses. Each logs its prompt.
  askpass =
    code:
    pkgs.writeShellScript "askpass-${toString code}" ''
      printf '%s\n' "$1" >>/tmp/askpass.log
      exit ${toString code}
    '';

  vm = pkgs.testers.runNixOSTest {
    name = "glue-sk-sudo";
    node.pkgs = lib.mkForce (pkgs.extend self.overlays.default);

    nodes.muninn = {
      imports = [
        ../../templates/default/me.nix
        self.nixosModules.server
        quiet
      ];
      ravnix.skAgent.keys = lib.mkForce [
        {
          handle = "/home/${user}/.ssh/keys/sudo-sk";
          publicKey = skStandIn;
          use = "sudo";
        }
        {
          handle = "/home/${user}/.ssh/keys/muninn-sudo-pw";
          publicKey = snakeoil.snakeOilEd25519PublicKey;
          use = "sudo-password";
        }
      ];
      # No git key, so no git hosts: sk-agent refuses hosts that no key
      # could reach (tests/glue/sk-agent.nix covers the git side).
      ravnix.skAgent.hosts = lib.mkForce [ ];
      users.users.${user} = {
        uid = 1000;
        linger = true;
      };
      # The test framework gives root an empty password; the server shape
      # refuses one, and the driver needs none.
      users.users.root.hashedPasswordFile = lib.mkForce null;
      ravnix.server.remoteControlFolders = lib.mkForce [ ];
      ravnix.nextcloud = lib.mkForce null;
      environment.systemPackages = [ standInAgent ];
      system.stateVersion = "26.05";
      virtualisation = {
        cores = 2;
        memorySize = 2048;
        diskSize = 4096;
      };
    };

    testScript = ''
      import shlex
      import time

      USER = "${user}"
      SOCK = "/run/user/1000/sk-agent.sock"
      ELSEWHERE = "/run/user/1000/elsewhere.sock"
      LISTED = "${bare skStandIn}"
      PASSWORD = "${bare snakeoil.snakeOilEd25519PublicKey}"
      ALLOWS = "${askpass 0}"
      REFUSES = "${askpass 1}"
      ASKED = "/tmp/askpass.log"
      KEY = "${snakeoil.snakeOilEd25519PrivateKey}"
      OTHER = "/tmp/other-key"


      def as_user(cmd):
          return muninn.execute(
              "su - " + USER + " -c "
              + shlex.quote("export XDG_RUNTIME_DIR=/run/user/1000; " + cmd)
          )


      agents = []


      def agent(path, key, mode="good", askpass=REFUSES):
          name = "stand-in-%d" % len(agents)
          log = "/tmp/" + name + ".log"
          muninn.succeed(
              "systemd-run --unit=" + name + " -p User=" + USER
              + " -E SSH_ASKPASS=" + askpass
              + " sk-stand-in " + mode + " " + path + " " + log + " " + key
          )
          muninn.wait_until_succeeds("test -S " + path)
          agents.append(name)
          return log


      def stop_agents():
          for name in agents:
              muninn.execute("systemctl stop " + name)
          muninn.execute("rm -f " + SOCK + " " + ELSEWHERE)


      def requests(log):
          return muninn.succeed("cat " + log + " 2>/dev/null || true").split("\n")[:-1]


      def sudo(env="", flags=""):
          start = time.monotonic()
          status, out = as_user(env + " timeout 20 sudo " + flags + " -- id -u </dev/null 2>&1")
          took = time.monotonic() - start
          return status, out, took


      def opens(env=""):
          status, out, _ = sudo(env)
          assert status == 0, out
          assert "0" in out.strip().split("\n"), out
          return out


      def stays_shut(why, env="", flags=""):
          status, out, took = sudo(env, flags)
          assert status != 0, (why, out)
          assert status != 124 and took < 15, (why, "sudo hung", took, out)
          assert "a terminal is required" in out or "password" in out, (why, out)


      muninn.wait_for_unit("multi-user.target")
      muninn.wait_for_unit("user@1000.service")
      muninn.succeed("ssh-keygen -q -t ed25519 -N ''' -f " + OTHER + " && chmod 644 " + OTHER)

      with subtest("the key file is root's, holds the listed keys, and the account cannot write it"):
          held = muninn.succeed("cat /etc/ravnix/sudo-keys").strip().split("\n")
          assert held == [LISTED, PASSWORD], held
          assert muninn.succeed("stat -L -c %U /etc/ravnix/sudo-keys").strip() == "root"
          status, _ = as_user("test -w /etc/ravnix/sudo-keys || test -w /etc/ravnix")
          assert status != 0, "the account can write the sudo key file"

      with subtest("with the listed key at the forwarded socket, sudo opens, and asks again next time"):
          log = agent(SOCK, KEY)
          held = as_user("SSH_AUTH_SOCK=" + SOCK + " ssh-add -L")[1].strip()
          assert held.startswith(LISTED + " "), (held, LISTED)
          out = opens()
          assert "touch" in out, out
          assert requests(log).count("sign good") == 1, requests(log)
          # Two sudos from one shell on one terminal, as a user types them:
          # there sudo's ticket would let the second in without asking, and
          # each is to take a signature. (Each sudo above runs in a shell of
          # its own with no terminal, where no ticket would match.)
          status, out = as_user(
              "timeout 40 script -qec "
              + shlex.quote("sudo -- id -u && sudo -- id -u")
              + " /dev/null </dev/null 2>&1"
          )
          # The terminal shows a ^@ before the first answer.
          lines = [line.replace("^@", "").strip() for line in out.split("\n")]
          assert status == 0, out
          assert requests(log).count("sign good") == 3, (requests(log), out)
          assert lines.count("0") == 2, out
          stop_agents()

      with subtest("with the security key signing, sudo does not ask for the password"):
          muninn.execute("rm -f " + ASKED)
          log = agent(SOCK, KEY + " plain:" + KEY, askpass=ALLOWS)
          opens()
          assert requests(log).count("sign good") == 1, requests(log)
          assert not any(r.startswith("sign plain") for r in requests(log)), requests(log)
          muninn.fail("test -e " + ASKED)
          stop_agents()

      with subtest("without the security key, the password key signs once the askpass allows"):
          log = agent(SOCK, KEY + " plain:" + KEY, "nosk", askpass=ALLOWS)
          opens()
          signs = [r for r in requests(log) if r.startswith("sign")]
          assert signs == ["sign refused", "sign plain allowed"], requests(log)
          asked = muninn.succeed("cat " + ASKED)
          assert asked.startswith("Allow use of key ravnix-password: "), asked
          stop_agents()

      with subtest("without the security key, and the askpass refusing, sudo stays shut"):
          log = agent(SOCK, KEY + " plain:" + KEY, "nosk", askpass=REFUSES)
          stays_shut("password refused")
          signs = [r for r in requests(log) if r.startswith("sign")]
          assert signs == ["sign refused", "sign plain refused"], requests(log)
          stop_agents()

      with subtest("a signature over something else is refused"):
          log = agent(SOCK, KEY, "forge")
          stays_shut("forged signature")
          assert "sign forge" in requests(log), requests(log)
          stop_agents()

      with subtest("another key at the forwarded socket is refused"):
          log = agent(SOCK, OTHER)
          stays_shut("another key")
          assert "list" in requests(log), requests(log)
          assert not any(r.startswith("sign") for r in requests(log)), requests(log)
          stop_agents()

      with subtest("no agent, and a dead socket, are refused"):
          stays_shut("no agent")
          agent(SOCK, KEY)
          muninn.succeed("systemctl kill -s KILL " + agents[-1])
          muninn.wait_until_fails("systemctl is-active " + agents[-1])
          muninn.succeed("test -S " + SOCK)
          stays_shut("dead socket")
          stop_agents()

      with subtest("a willing agent elsewhere is never asked, SSH_AUTH_SOCK or not"):
          for where in [ELSEWHERE, "/tmp/willing.sock"]:
              willing = agent(where, KEY)
              stays_shut("agent elsewhere, no agent at the socket", "SSH_AUTH_SOCK=" + where)
              stays_shut("agent elsewhere, sudo -E", "SSH_AUTH_SOCK=" + where, "-E")
              other = agent(SOCK, OTHER)
              stays_shut("agent elsewhere, another key at the socket", "SSH_AUTH_SOCK=" + where)
              assert requests(willing) == [], requests(willing)
              assert "list" in requests(other), requests(other)
              stop_agents()
              muninn.execute("rm -f /tmp/willing.sock")
    '';
  };
in
if failures == [ ] then
  vm
else
  pkgs.runCommand "glue-sk-sudo" { passthru = { inherit vm; }; } ''
    printf '%s\n' ${lib.escapeShellArgs failures} >&2
    exit 1
  ''
