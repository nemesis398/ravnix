# Which end of the security key's agent each shape is, evaluated, with the
# template's values: the laptop shape runs the agent and its loader as user
# units, on ravnix.skAgent.socket, and leaves ssh alone; the server shape
# runs no agent, lets sshd replace a forwarded socket left behind, and puts
# the configuration for the git hosts first in the user's ~/.ssh/config,
# before anything another module adds there. A host with no values does
# nothing at either end; a server with git hosts and no keys is refused by
# name, and so is one whose keys are all for sudo; a key that is not a
# security key's gets a warning that names it. The laptop's agent runs
# ravnix-tap-ask's askpass for every signature (SSH_ASKPASS, forced), and the
# server offers the git hosts the keys whose use is "git" and no other.
# The laptop shape with ravnix.laptop.gitKeys also runs sk-agent-local, the
# same pair of units on ravnix.skAgent.localSocket, with each handle of
# gitKeys once and its label naming the laptop; the main connection never
# forwards it. tests/glue/sk-agent.nix runs the server's end, and
# tests/laptop/git-hosts-vm.nix the local agent with the git hosts.
{
  self,
  inputs,
  lib,
  pkgs,
  system,
  ...
}:
let
  hostModules = import ../flake/helpers/host-modules.nix { inherit lib; };
  user = (import ../../templates/default/me.nix).ravnix.user.username;
  quiet = {
    system.stateVersion = "26.05";
    warnings = lib.mkForce [ ];
  };
  build =
    modules:
    inputs.nixpkgs.lib.nixosSystem {
      modules = hostModules ++ [ { nixpkgs.hostPlatform = lib.mkDefault system; } ] ++ modules;
    };
  # The laptop brings its own boot and disks, so only the template's values.
  buildLaptop =
    modules:
    inputs.nixpkgs.lib.nixosSystem {
      modules = [
        ../../templates/default/me.nix
        quiet
        self.nixosModules.laptop
        self.nixosModules.hardware-ideapad-pro-5-16ahp9
      ]
      ++ modules;
    };

  # The laptop with its warnings, which the helper's mkForce [ ] hides.
  laptopWarned =
    modules:
    inputs.nixpkgs.lib.nixosSystem {
      modules = [
        ../../templates/default/me.nix
        { system.stateVersion = "26.05"; }
        self.nixosModules.laptop
        self.nixosModules.hardware-ideapad-pro-5-16ahp9
      ]
      ++ modules;
    };
  github = "/home/${user}/.ssh/keys/github-sk";
  forge = "/home/${user}/.ssh/keys/forge-sk";
  # A gitKeys handle that ravnix.skAgent.keys lists only for sudo, or only
  # as the password key.
  sudoListed = {
    ravnix.skAgent.keys = lib.mkForce [
      {
        handle = forge;
        publicKey = "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tSudoKeyExampleOnly sudo";
        use = "sudo";
      }
    ];
  };
  passwordListed = {
    ravnix.skAgent.keys = lib.mkForce [
      {
        handle = github;
        publicKey = "ssh-ed25519 ${passwordBlob} pw";
        use = "sudo-password";
      }
    ];
  };

  none = {
    ravnix.skAgent = {
      keys = lib.mkForce [ ];
      hosts = lib.mkForce [ ];
    };
  };
  # A plain key where a security key's belongs, as tests/glue/sk-agent.nix
  # has it.
  plainKey = publicKey: {
    ravnix.skAgent.keys = lib.mkForce [
      {
        handle = "/home/${user}/.ssh/keys/plain";
        inherit publicKey;
      }
    ];
  };
  plainBlob = "AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnlyNotARealKeyExampleOnlyNotARealKey";
  # Not the template's: its keys use plainBlob.
  passwordBlob = "AAAAC3NzaC1lZDI1NTE5AAAAIExampleOnlyPasswordKeyExampleOnlyPasswordKey";

  # A git key and a sudo key, as a server with both lists them. A sudo key
  # needs the account's uid fixed (modules/glue/sk-sudo.nix).
  mixed = use: {
    users.users.${user}.uid = 1000;
    ravnix.skAgent.keys = lib.mkForce (
      [
        {
          handle = "/home/${user}/.ssh/keys/sudo-sk";
          publicKey = "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tSudoKeyExampleOnly sudo";
          use = "sudo";
        }
      ]
      ++ lib.optional (use == "both") {
        handle = "/home/${user}/.ssh/keys/git-sk";
        publicKey = "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tGitKeyExampleOnly git";
      }
    );
  };

  # The password key first, the plain key that huginn's password stands in
  # for the touch with (use = "sudo-password"), then a git key and the sudo
  # key it is the fallback for.
  withPassword = {
    users.users.${user}.uid = 1000;
    ravnix.skAgent.keys = lib.mkForce [
      {
        handle = "/home/${user}/.ssh/keys/muninn-sudo-pw";
        publicKey = "ssh-ed25519 ${passwordBlob} muninn-sudo-pw";
        use = "sudo-password";
      }
      {
        handle = "/home/${user}/.ssh/keys/git-sk";
        publicKey = "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tGitKeyExampleOnly git";
      }
      {
        handle = "/home/${user}/.ssh/keys/sudo-sk";
        publicKey = "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tSudoKeyExampleOnly sudo";
        use = "sudo";
      }
    ];
  };

  # A git key and a sudo key whose labels carry the password key's prefix:
  # ravnix-tap-ask would ask for the laptop's password for them.
  prefixed = {
    users.users.${user}.uid = 1000;
    ravnix.skAgent.keys = lib.mkForce [
      {
        handle = "/home/${user}/.ssh/keys/git-sk";
        publicKey = "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tGitKeyExampleOnly git";
        label = "ravnix-password: git";
      }
      {
        handle = "/home/${user}/.ssh/keys/sudo-sk";
        publicKey = "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tSudoKeyExampleOnly sudo";
        use = "sudo";
        label = "ravnix-password: sudo on the server";
      }
    ];
  };

  laptop = buildLaptop [ ];
  laptopPrefixed = buildLaptop [ prefixed ];
  laptopPassword = buildLaptop [ withPassword ];
  serverPassword = build [
    self.nixosModules.server
    withPassword
  ];
  laptopNone = buildLaptop [ none ];
  laptopNoHost = buildLaptop [ { networking.hostName = lib.mkForce ""; } ];
  laptopSudoListed = buildLaptop [ sudoListed ];
  laptopSudoWarned = laptopWarned [ sudoListed ];
  laptopPasswordWarned = laptopWarned [ passwordListed ];
  # Many hosts on one handle that ravnix.skAgent.keys does not list: its
  # label, "git from HOST: " and every host, outgrows the 300 bytes that
  # keep ssh-agent's prompt within ravnix-tap-ask's askpass limit.
  longHosts = map (n: "git${toString n}.long-host-name.example.org") (lib.range 10 40);
  longHandle = "/home/${user}/.ssh/keys/many-sk";
  laptopLongLabel = buildLaptop [
    { ravnix.laptop.gitKeys = lib.mkForce (lib.genAttrs longHosts (_: [ longHandle ])); }
  ];
  laptopNoGit = buildLaptop [ { ravnix.laptop.gitKeys = lib.mkForce { }; } ];
  server = build [ self.nixosModules.server ];
  serverNone = build [ self.nixosModules.server none ];
  serverNoKeys = build [
    self.nixosModules.server
    { ravnix.skAgent.keys = lib.mkForce [ ]; }
  ];
  serverMixed = build [
    self.nixosModules.server
    (mixed "both")
  ];
  serverSudoOnly = build [
    self.nixosModules.server
    (mixed "sudo")
  ];
  # The warnings of a host, without the helper's mkForce [ ], which hides
  # them.
  serverWarned =
    module:
    inputs.nixpkgs.lib.nixosSystem {
    modules = [
      ../../templates/default/me.nix
      {
        system.stateVersion = "26.05";
        boot.loader.grub.enable = false;
        fileSystems."/" = {
          device = "none";
          fsType = "tmpfs";
        };
        nixpkgs.hostPlatform = lib.mkDefault system;
      }
      self.nixosModules.server
      module
    ];
  };
  serverPlainWith = publicKey: serverWarned (plainKey publicKey);
  # The password key is plain by design: no warning for it.
  serverPasswordWarned = serverWarned withPassword;
  serverPlain = serverPlainWith "ssh-ed25519 ${plainBlob} plain";
  # A security key's type word on a plain key's base64: ssh reads the type
  # the base64 holds, so this is a plain key too.
  serverDisguised = serverPlainWith "sk-ssh-ed25519@openssh.com ${plainBlob} disguised";

  home = s: s.config.home-manager.users.${user};
  units = s: (home s).systemd.user.services;
  sshConfig = s: (home s).home.file.".ssh/config".text or "";
  hasAgent = s: (units s) ? sk-agent || (units s) ? sk-agent-keys;
  firstLine = s: lib.head (lib.splitString "\n" (sshConfig s));
  includesOurs =
    s:
    (home s).programs.ssh.enable && builtins.match "Include /nix/store/[a-z0-9]{32}-sk-agent-ssh-config" (firstLine s) != null;
  failedOf = s: map (a: a.message) (lib.filter (a: !a.assertion) s.config.assertions);
  unlink = s: s.config.services.openssh.settings.StreamLocalBindUnlink or null;

  agent = (units laptop).sk-agent or { };
  # home-manager keeps a directive as a list of its values.
  agentStart = lib.concatStringsSep " " (lib.toList (agent.Service.ExecStart or [ ]));
  loader = (units laptop).sk-agent-keys or { };
  loaderStart = lib.concatStringsSep " " (lib.toList (loader.Service.ExecStart or [ ]));
  agentEnv = lib.toList (agent.Service.Environment or [ ]);
  askpassOf = lib.findFirst (lib.hasPrefix "SSH_ASKPASS=") "SSH_ASKPASS=" agentEnv;
  passwordLoaderStart = lib.concatStringsSep " " (
    lib.toList ((units laptopPassword).sk-agent-keys.Service.ExecStart or [ ])
  );

  # The local agent, for the laptop's own git hosts. The labels name the
  # laptop by its networking.hostName, which the template sets.
  hostName = laptop.config.networking.hostName;
  hasLocal = s: (units s) ? sk-agent-local || (units s) ? sk-agent-local-keys;
  local = (units laptop).sk-agent-local or { };
  localStart = lib.concatStringsSep " " (lib.toList (local.Service.ExecStart or [ ]));
  localPre = lib.concatStringsSep " " (lib.toList (local.Service.ExecStartPre or [ ]));
  localEnv = lib.toList (local.Service.Environment or [ ]);
  localLoader = (units laptop).sk-agent-local-keys or { };
  localLoaderStart = lib.concatStringsSep " " (lib.toList (localLoader.Service.ExecStart or [ ]));
  noneLoaderStart = lib.concatStringsSep " " (
    lib.toList ((units laptopNone).sk-agent-local-keys.Service.ExecStart or [ ])
  );
  startOf = s: lib.concatStringsSep " " (lib.toList ((units s).sk-agent-local-keys.Service.ExecStart or [ ]));
  noHostLoaderStart = startOf laptopNoHost;
  sudoListedLoaderStart = startOf laptopSudoListed;
  boundTo = d: lib.elem "sk-agent-local.service" (lib.toList (localLoader.Unit.${d} or [ ]));
  connectionStart = lib.concatStringsSep " " (
    lib.toList ((units laptop).ravnix-connection.Service.ExecStart or [ ])
  );

  check = cond: msg: lib.optional (!cond) msg;
  failures =
    check (hasAgent laptop) "the laptop shape runs no sk-agent with the template's keys"
    ++ check (lib.hasInfix "/bin/ssh-agent -D -P none -a %t/sk-agent.sock" agentStart)
      "sk-agent does not run ssh-agent in the foreground on %t/sk-agent.sock: ${agentStart}"
    ++ check (lib.elem "sk-agent-keys.service" (lib.toList (agent.Unit.Wants or [ ]))) "sk-agent does not pull in its loader"
    ++ check (lib.elem "sk-agent.service" (lib.toList (loader.Unit.BindsTo or [ ]))) "sk-agent-keys is not bound to sk-agent"
    ++ check (lib.toList (loader.Unit.StartLimitIntervalSec or [ ]) == [ 0 ])
      "sk-agent-keys has a start limit, so restarting it by hand, or the agent after reset-failed, can leave the agent without its keys"
    ++ check (lib.elem "default.target" (lib.toList (agent.Install.WantedBy or [ ]))) "sk-agent does not start with the user's session"
    ++ check (!lib.hasInfix "sk-agent-ssh-config" (sshConfig laptop)) "the laptop's ~/.ssh/config has the server's sk-agent configuration"
    ++ check (!(hasAgent server)) "the server shape runs an sk-agent of its own"
    ++ check (includesOurs server) "the server's ~/.ssh/config does not begin with the sk-agent configuration: ${firstLine server}"
    ++ check (unlink server == true) "the server's sshd does not replace a forwarded socket left behind"
    ++ check (failedOf server == [ ]) "the server shape with the template's values fails: ${lib.concatStringsSep "; " (failedOf server)}"
    ++ check (failedOf laptop == [ ]) "the laptop shape with the template's values fails: ${lib.concatStringsSep "; " (failedOf laptop)}"
    ++ check (!(hasAgent laptopNone)) "a laptop without keys runs an sk-agent"
    ++ check (!(includesOurs serverNone)) "a server without git hosts includes the sk-agent configuration"
    ++ check (lib.any (lib.hasInfix "ravnix.skAgent.keys") (failedOf serverNoKeys))
      "a server with git hosts and no keys is not refused by ravnix.skAgent.keys"
    ++ check (lib.any (lib.hasPrefix "ravnix.skAgent.keys[0].publicKey is an ssh-ed25519 key") serverPlain.config.warnings)
      "a plain key in ravnix.skAgent.keys gets no warning that names it"
    ++ check (lib.any (lib.hasPrefix "ravnix.skAgent.keys[0].publicKey is an sk-ssh-ed25519@openssh.com key whose base64 holds another type") serverDisguised.config.warnings)
      "a key with a security key's type word on a plain key's base64 gets no warning"
    ++ check (!lib.any (lib.hasInfix "keys[0]") serverPasswordWarned.config.warnings)
      "the password key, plain by design, gets a warning: ${toString serverPasswordWarned.config.warnings}"
    ++ check (lib.elem "SSH_ASKPASS_REQUIRE=force" agentEnv)
      "sk-agent does not force its askpass, so with no display it refuses every key it must confirm: ${toString agentEnv}"
    ++ check (lib.hasPrefix "SSH_ASKPASS=/nix/store/" askpassOf) "sk-agent has no askpass of its own: ${toString agentEnv}"
    ++ check (includesOurs serverMixed) "a server with a git key and a sudo key does not include the sk-agent configuration"
    ++ check (failedOf serverMixed == [ ]) "a server with a git key and a sudo key fails: ${lib.concatStringsSep "; " (failedOf serverMixed)}"
    ++ check (failedOf laptopPassword == [ ]) "a laptop with a password key fails: ${lib.concatStringsSep "; " (failedOf laptopPassword)}"
    ++ check (lib.any (m: lib.hasPrefix "ravnix.skAgent.keys[0] " m && lib.hasInfix "ravnix-password: " m) (failedOf laptopPrefixed))
      "a git key whose label starts with \"ravnix-password: \" is not refused: ${lib.concatStringsSep "; " (failedOf laptopPrefixed)}"
    ++ check (lib.any (m: lib.hasPrefix "ravnix.skAgent.keys[1] " m && lib.hasInfix "ravnix-password: " m) (failedOf laptopPrefixed))
      "a sudo key whose label starts with \"ravnix-password: \" is not refused: ${lib.concatStringsSep "; " (failedOf laptopPrefixed)}"
    ++ check (failedOf serverPassword == [ ]) "a server with a password key fails: ${lib.concatStringsSep "; " (failedOf serverPassword)}"
    ++ check (lib.any (lib.hasInfix "use") (failedOf serverSudoOnly))
      "a server with git hosts and only a sudo key is not refused: ssh could offer the git hosts no key"
    ++ check (laptop.config.ravnix.skAgent.localSocket or null == "sk-agent-local.sock")
      "ravnix.skAgent.localSocket is not \"sk-agent-local.sock\""
    ++ check (hasLocal laptop) "the laptop shape with the template's gitKeys runs no sk-agent-local"
    ++ check (lib.hasInfix "/bin/ssh-agent -D -P none -a %t/sk-agent-local.sock" localStart)
      "sk-agent-local does not run ssh-agent in the foreground on %t/sk-agent-local.sock: ${localStart}"
    ++ check (lib.hasInfix "rm -f %t/sk-agent-local.sock" localPre)
      "sk-agent-local does not remove a socket left behind: ${localPre}"
    ++ check (localEnv == agentEnv && agentEnv != [ ])
      "sk-agent-local's askpass is not sk-agent's, forced: ${toString localEnv}"
    ++ check (lib.elem "sk-agent-local-keys.service" (lib.toList (local.Unit.Wants or [ ])))
      "sk-agent-local does not pull in its loader"
    ++ check (lib.elem "default.target" (lib.toList (local.Install.WantedBy or [ ])))
      "sk-agent-local does not start with the user's session"
    ++ check (boundTo "BindsTo" && boundTo "PartOf" && boundTo "After")
      "sk-agent-local-keys is not bound to, part of and after sk-agent-local"
    ++ check (lib.toList (localLoader.Unit.StartLimitIntervalSec or [ ]) == [ 0 ])
      "sk-agent-local-keys has a start limit"
    ++ check (lib.hasInfix " %t/sk-agent-local.sock" localLoaderStart)
      "sk-agent-local-keys does not load into %t/sk-agent-local.sock: ${localLoaderStart}"
    ++ check (hasLocal laptopNone)
      "a laptop with gitKeys and no ravnix.skAgent.keys runs no sk-agent-local"
    ++ check (!(hasLocal laptopNoGit)) "a laptop without gitKeys runs an sk-agent-local"
    ++ check (!(hasLocal server)) "the server shape runs an sk-agent-local"
    ++ check (!lib.any (lib.hasInfix "sudo-password") laptopSudoWarned.config.warnings)
      "a gitKeys handle listed only for sudo gets the password key's warning"
    ++ check (lib.any (m: lib.hasInfix github m && lib.hasInfix "\"sudo-password\"" m) laptopPasswordWarned.config.warnings)
      "a gitKeys handle that is the password key's gets no warning that names it: ${toString laptopPasswordWarned.config.warnings}"
    ++ check (!lib.any (lib.hasInfix "sudo-password") (laptopWarned [ ]).config.warnings)
      "the template's laptop gets the password key's warning"
    ++ check (
      lib.any (m: lib.hasInfix longHandle m && lib.hasInfix "bytes" m && lib.hasInfix "300" m) (
        failedOf laptopLongLabel
      )
    ) "a local label over 300 bytes is not refused by an assertion that names the handle: ${lib.concatStringsSep "; " (failedOf laptopLongLabel)}"
    ++ check (lib.all (m: !(lib.hasInfix "300" m)) (failedOf laptop))
      "the template's labels trip the label limit"
    ++ check (failedOf laptopNoGit == [ ]) "a laptop without gitKeys fails: ${lib.concatStringsSep "; " (failedOf laptopNoGit)}";
in
pkgs.runCommand "glue-sk-agent-shapes" { } (
  if failures == [ ] then
    ''
      # What the server's ssh reads, built: the git hosts' block and its guard.
      config=${lib.removePrefix "Include " (firstLine server)}
      grep -qx 'Match host github.com,git.example.org !exec ".*/bin/sk-agent-check /run/user/%i/sk-agent.sock %h"' "$config"
      # The identity block matches as the guard does, without regard to case.
      [ "$(grep -cx 'Match host github.com,git.example.org' "$config")" = 1 ]
      if grep -q '^Host ' "$config"; then exit 1; fi
      grep -qx '  IdentityAgent /run/user/%i/sk-agent.sock' "$config"
      grep -qx '  IdentitiesOnly yes' "$config"
      [ "$(grep -c '^  IdentityFile /nix/store/' "$config")" = 1 ]

      # The laptop's askpass is ravnix-tap-ask's, run as ssh-agent runs one:
      # the prompt as the one argument.
      askpass=${lib.removePrefix "SSH_ASKPASS=" askpassOf}
      grep -qxF 'exec ${laptop.pkgs.ravnix.ravnix-tap-ask}/bin/ravnix-tap-ask askpass "$@"' "$askpass"

      # The loader reads each handle once, into its copy, and checks the
      # public half of the copy, which is what it labels and loads: a handle
      # replaced between a check and the copy cannot get in.
      load=${lib.head (lib.splitString " " loaderStart)}
      copied=$(grep -n 'install -m 600 "$handle" "$copy"' "$load" | cut -d: -f1)
      checked=$(grep -n 'ssh-keygen -y -f "$copy"' "$load" | cut -d: -f1)
      labelled=$(grep -n 'ssh-keygen -q -c -C' "$load" | cut -d: -f1)
      [ -n "$copied" ] && [ -n "$checked" ] && [ -n "$labelled" ]
      [ "$copied" -lt "$checked" ] && [ "$checked" -lt "$labelled" ]
      if grep -q 'ssh-keygen [^|]*"$handle"' "$load"; then exit 1; fi

      # The password key is loaded under "ravnix-password: LABEL", the comment
      # that makes ravnix-tap-ask ask for huginn's password, and after every
      # other key, though the list names it first; every other key under its
      # label alone.
      load=${lib.head (lib.splitString " " passwordLoaderStart)}
      labels=$(sed -n 's/^[[:space:]]*mapfile -t labels <//p' "$load")
      [ -f "$labels" ]
      [ "$(wc -l <"$labels")" = 3 ]
      [ "$(sed -n 1p "$labels")" = git ]
      [ "$(sed -n 2p "$labels")" = "sudo on the server" ]
      [ "$(sed -n 3p "$labels")" = "ravnix-password: sudo on the server (password)" ]
      grep -q "^handles=(.*/git-sk .*/sudo-sk .*/muninn-sudo-pw)$" "$load"

      # sk-agent keeps the template's one key under its own label.
      load=${lib.head (lib.splitString " " loaderStart)}
      grep -qx 'handles=(/home/${user}/.ssh/keys/github-sk)' "$load"
      labels=$(sed -n 's/^[[:space:]]*mapfile -t labels <//p' "$load")
      [ "$(cat "$labels")" = "git: GitHub" ]

      # sk-agent-local holds each handle of gitKeys once, in the order of
      # the first host that names it (Nix orders the hosts by name). A
      # handle that ravnix.skAgent.keys lists for git keeps its label and
      # its public half, with the laptop's name; any other is named by its
      # hosts, and its public half is not checked ("").
      load=${lib.head (lib.splitString " " localLoaderStart)}
      grep -qx 'handles=(/home/${user}/.ssh/keys/forge-sk /home/${user}/.ssh/keys/github-sk)' "$load"
      grep -qxF "publics=(''' 'sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tExampleOnlyNotARealKey')" "$load"
      labels=$(sed -n 's/^[[:space:]]*mapfile -t labels <//p' "$load")
      [ "$(wc -l <"$labels")" = 2 ]
      [ "$(sed -n 1p "$labels")" = ${lib.escapeShellArg "git from ${hostName}: git.example.org"} ]
      [ "$(sed -n 2p "$labels")" = ${lib.escapeShellArg "git: GitHub (${hostName})"} ]
      if grep -q '^ravnix-password: ' "$labels"; then exit 1; fi

      # With no ravnix.skAgent.keys, the handle of two hosts is loaded once,
      # and its label names both.
      load=${lib.head (lib.splitString " " noneLoaderStart)}
      grep -qx 'handles=(/home/${user}/.ssh/keys/forge-sk /home/${user}/.ssh/keys/github-sk)' "$load"
      grep -qxF "publics=(''' ''')" "$load"
      labels=$(sed -n 's/^[[:space:]]*mapfile -t labels <//p' "$load")
      [ "$(wc -l <"$labels")" = 2 ]
      [ "$(sed -n 1p "$labels")" = ${lib.escapeShellArg "git from ${hostName}: git.example.org"} ]
      [ "$(sed -n 2p "$labels")" = ${lib.escapeShellArg "git from ${hostName}: github.com, ssh.github.com"} ]

      # An empty networking.hostName is "this laptop" in the labels.
      load=${lib.head (lib.splitString " " noHostLoaderStart)}
      labels=$(sed -n 's/^[[:space:]]*mapfile -t labels <//p' "$load")
      [ "$(sed -n 1p "$labels")" = "git from this laptop: git.example.org" ]
      [ "$(sed -n 2p "$labels")" = "git: GitHub (this laptop)" ]

      # A handle listed only with use = "sudo" lends its public half, and is
      # labelled by its hosts and the laptop, not by the sudo entry.
      load=${lib.head (lib.splitString " " sudoListedLoaderStart)}
      grep -qxF "publics=('sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tSudoKeyExampleOnly' ''')" "$load"
      labels=$(sed -n 's/^[[:space:]]*mapfile -t labels <//p' "$load")
      [ "$(sed -n 1p "$labels")" = ${lib.escapeShellArg "git from ${hostName}: git.example.org"} ]

      # The main connection forwards sk-agent's socket and never the local
      # one.
      connection=${lib.head (lib.splitString " " connectionStart)}
      grep -q '^sockets=(.*sk-agent[.]sock' "$connection"
      if grep -q 'sk-agent-local' "$connection"; then exit 1; fi

      # A git key, a sudo key and the password key: the git hosts are offered
      # the git key alone.
      config=${lib.removePrefix "Include " (firstLine serverPassword)}
      files=$(sed -n 's/^  IdentityFile //p' "$config")
      [ "$(printf '%s\n' "$files" | wc -l)" = 1 ]
      grep -q GitKeyExampleOnly $files
      if grep -q ${passwordBlob} $files; then exit 1; fi

      # A git key and a sudo key: the git hosts are offered the git key alone.
      config=${lib.removePrefix "Include " (firstLine serverMixed)}
      files=$(sed -n 's/^  IdentityFile //p' "$config")
      [ "$(printf '%s\n' "$files" | wc -l)" = 1 ]
      grep -q GitKeyExampleOnly $files
      if grep -q SudoKeyExampleOnly $files; then exit 1; fi
      touch $out
    ''
  else
    ''
      printf '%s\n' ${lib.escapeShellArgs failures} >&2
      exit 1
    ''
)
