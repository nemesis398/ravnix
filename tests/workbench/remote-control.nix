# Remote Control with several folders (ravnix.server.remoteControlFolders):
# the server shape with the template's me.nix and a list of three folders,
# the vault among them, evaluated; and a VM in which the units run, with a
# stand-in for claude, for what only a running unit shows.
#
#   - one user unit per listed folder, and none besides: the first folder
#     keeps the unit and the name it had as the one folder of
#     remoteControlDir (claude-remote-control, the host's name on claude.ai),
#     and every other one is claude-remote-control-<folder name>, named
#     <host>-<folder name>, so claude.ai tells them apart;
#   - the vault's folder never gets `--spawn worktree`, and the module refuses
#     a vault entry with worktree on, as written, with a trailing slash too;
#     in the VM, a folder that is the vault through a symlink (as
#     ~/Documents is one to ~/Nextcloud/Documents on muninn) with worktree on
#     is skipped at its start and says why;
#   - the update's roll restarts every unit, not the first alone;
#   - each unit's start condition checks the trust of its own folder;
#   - two folders with the same last name, or one whose name cannot name a
#     unit, are refused;
#   - in the VM, a process of a unit reaches no rbw: neither SSH_AUTH_SOCK
#     nor RBW_AGENT is in its environment, and $XDG_RUNTIME_DIR/rbw/, where
#     the rbw on the PATH finds its agent by itself, cannot be read, whether
#     it existed before the start or not, while a shell of the user reaches
#     it.
{
  self,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  me = import ../../templates/default/me.nix;
  user = me.ravnix.user.username;
  home = "/home/${user}";
  vault = "${home}/notes";

  host =
    folders:
    inputs.nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        self.nixosModules.server
        ../../templates/default/me.nix
        {
          boot.loader.grub.enable = false;
          fileSystems."/" = {
            device = "none";
            fsType = "tmpfs";
          };
          system.stateVersion = "26.05";
          warnings = lib.mkForce [ ];
          ravnix.editor.languages = lib.mkForce [ "nix" ];
          ravnix.link.vault = lib.mkForce vault;
          ravnix.server.remoteControlFolders = lib.mkForce folders;
          # The update, for its roll unit.
          ravnix.claudeUpdate = {
            flake = "/nix/store/00000000000000000000000000000000-source";
            remote = "https://git.example.org/${user}/private.git";
          };
          ravnix.secrets.gitTokens = lib.mkForce [
            {
              url = "https://git.example.org/${user}/private.git";
              username = user;
              item = "Forge - API token (private)";
            }
          ];
        }
      ];
    };

  hmOf = h: h.config.home-manager.users.${user};
  failed = h: map (a: a.message) (lib.filter (a: !a.assertion) h.config.assertions);
  refused = h: infix: lib.any (lib.hasInfix infix) (failed h);
  service = h: name: (hmOf h).systemd.user.services.${name};
  one = v: if lib.isList v then lib.head v else v;
  exec = h: name: one (service h name).Service.ExecStart;
  # The Remote Control units, without the roll unit of claude-update.nix.
  rcUnits =
    h:
    lib.filter (u: lib.hasPrefix "claude-remote-control" u && u != "claude-remote-control-roll") (
      lib.attrNames (hmOf h).systemd.user.services
    );

  listed = host [
    { path = "${home}/src/first"; }
    {
      path = "${home}/src/second/";
      worktree = true;
    }
    {
      path = vault;
      worktree = false;
    }
  ];
  hostName = listed.config.networking.hostName;
  # unit -> folder as Claude Code keys it, the --name it must carry, worktree
  expected = {
    claude-remote-control = {
      dir = "${home}/src/first";
      name = hostName;
      worktree = true;
    };
    claude-remote-control-second = {
      dir = "${home}/src/second";
      name = "${hostName}-second";
      worktree = true;
    };
    claude-remote-control-notes = {
      dir = vault;
      name = "${hostName}-notes";
      worktree = false;
    };
  };

  vaultDefault = host [ { path = vault; } ];
  vaultSlash = host [
    {
      path = "${vault}/";
      worktree = true;
    }
  ];
  sameName = host [
    { path = "${home}/a/project"; }
    { path = "${home}/b/project"; }
  ];
  badName = host [
    { path = "${home}/src/first"; }
    { path = "${home}/my project"; }
  ];
  rollName = host [
    { path = "${home}/src/first"; }
    { path = "${home}/src/roll"; }
  ];
  none = host [ ];

  failures = lib.flatten [
    (lib.optional (failed listed != [ ]) "three folders are refused: ${toString (failed listed)}")
    # One unit per listed folder.
    (lib.optional (
      lib.sort lib.lessThan (rcUnits listed) != lib.sort lib.lessThan (lib.attrNames expected)
    ) "the units are ${toString (rcUnits listed)}, not one per listed folder")
    (lib.optional (rcUnits none != [ ]) "an empty list still has ${toString (rcUnits none)}")
    (lib.mapAttrsToList (
      unit: want:
      let
        s = service listed unit;
        argv = lib.splitString " " (exec listed unit);
        env = lib.toList (s.Service.Environment or [ ]);
        unset = lib.toList (s.Service.UnsetEnvironment or [ ]);
      in
      [
        (lib.optional (
          s.Service.WorkingDirectory != want.dir
        ) "${unit} starts in ${s.Service.WorkingDirectory}, not ${want.dir}")
        (lib.optional (
          !lib.elem "${want.dir}/.git" (lib.toList s.Unit.ConditionPathExists)
        ) "${unit} does not wait for the repository ${want.dir}")
        (lib.optional (
          !lib.hasInfix " --name ${want.name} " "${exec listed unit} "
        ) "${unit} is not named ${want.name}: ${exec listed unit}")
        (lib.optional (
          want.worktree != lib.hasInfix " --spawn worktree" (exec listed unit)
        ) "${unit} has --spawn worktree ${if want.worktree then "missing" else "although it is the vault"}")
        (lib.optional (
          !want.worktree && lib.elem "--spawn" argv
        ) "the vault's unit ${unit} spawns at all: ${exec listed unit}")
        (lib.optional (lib.any (lib.hasInfix "rbw") env) "${unit} sets an rbw variable: ${toString env}")
        (lib.optional (!lib.elem "ANTHROPIC_API_KEY" unset) "${unit} keeps ANTHROPIC_API_KEY")
      ]
    ) expected)
    (lib.optional (
      lib.length (lib.unique (map (u: exec listed u) (lib.attrNames expected))) != 3
    ) "two units start the same command")

    # The vault never works in a worktree, as the path is written; through
    # a symlink it is the start condition's to refuse (the VM below).
    (lib.optional (!refused vaultDefault "the vault") "the vault with worktree left on is accepted")
    (lib.optional (
      !refused vaultSlash "the vault"
    ) "the vault with a trailing slash and worktree on is accepted")
    (lib.optional (!refused sameName "same name") "two folders named project are accepted")
    (lib.optional (!refused badName "cannot name") "a folder named with a space is accepted")
    (lib.optional (!refused rollName "roll") "a folder named roll, the update's roll unit, is accepted")
  ];

  readyOf = unit: one (service listed unit).Service.ExecCondition;
  rollScript = one (service listed "claude-remote-control-roll").Service.ExecStart;

  # A claude that writes what a unit's process sees of rbw, once the test
  # says go, and stays up.
  fakeClaudePackage =
    pkgs.writeShellScriptBin "claude" ''
      log="$HOME/rc-$(${pkgs.coreutils}/bin/basename "$PWD").log"
      while [ ! -e "$HOME/go" ]; do ${pkgs.coreutils}/bin/sleep 0.2; done
      {
        echo "ssh:''${SSH_AUTH_SOCK-unset}"
        echo "agent:''${RBW_AGENT-unset}"
        if ${pkgs.coreutils}/bin/ls "$XDG_RUNTIME_DIR/rbw" >/dev/null 2>&1 || [ -e "$XDG_RUNTIME_DIR/rbw/socket" ]; then
          echo rbw:reached
        else
          echo rbw:hidden
        fi
      } >"$log"
      exec ${pkgs.coreutils}/bin/sleep infinity
    ''
    // {
      download = null;
    };

  vm = pkgs.testers.runNixOSTest {
    name = "workbench-remote-control-vm";
    node.pkgs = lib.mkForce (pkgs.extend self.overlays.default);
    nodes.machine =
      { pkgs, ... }:
      {
        imports = [
          self.nixosModules.server
          ../../templates/default/me.nix
        ];
        warnings = lib.mkForce [ ];
        users.users.root.hashedPasswordFile = lib.mkForce null;
        ravnix.editor.languages = lib.mkForce [ "nix" ];
        # The vault under ~/Nextcloud/Documents, and a folder that is the
        # vault through ~/Documents, a symlink, with worktree on.
        ravnix.link.vault = lib.mkForce "${home}/Nextcloud/Documents/notes";
        ravnix.server.remoteControlFolders = lib.mkForce [
          { path = "${home}/work"; }
          {
            path = "${home}/Documents/notes";
            worktree = true;
          }
        ];
        home-manager.users.${user} = {
          programs.claude-code.package = lib.mkForce fakeClaudePackage;
          systemd.user.timers = lib.genAttrs [ "nextcloud-sync" "vdirsyncer" ] (_: {
            Timer = {
              OnCalendar = lib.mkForce "2099-01-01 00:00:00";
              OnBootSec = lib.mkForce "1y";
            };
          });
        };
        environment.systemPackages = [
          pkgs.git
          pkgs.python3
        ];
        virtualisation = {
          cores = 2;
          memorySize = 2048;
          diskSize = 4096;
        };
        system.stateVersion = "26.05";
      };
    testScript = ''
      import json
      import shlex

      USER = "${user}"
      HOME = "${home}"


      def as_user(cmd, check=True):
          script = "su - " + USER + " -c " + shlex.quote("export XDG_RUNTIME_DIR=/run/user/$(id -u); " + cmd)
          return machine.succeed(script) if check else machine.execute(script)


      def probe(unit, name):
          as_user("rm -f ~/go ~/rc-" + name + ".log; systemctl --user restart " + unit)
          machine.wait_until_succeeds("su - " + USER + " -c 'XDG_RUNTIME_DIR=/run/user/$(id -u) systemctl --user is-active " + unit + "'", timeout=60)
          # The socket is there now, made after the unit started.
          as_user("mkdir -p -m 0700 $XDG_RUNTIME_DIR/rbw && rm -f $XDG_RUNTIME_DIR/rbw/socket && python3 -c " + shlex.quote("import os, socket; socket.socket(socket.AF_UNIX).bind(os.environ['XDG_RUNTIME_DIR'] + '/rbw/socket')"))
          as_user("touch ~/go")
          machine.wait_until_succeeds("su - " + USER + " -c 'test -s ~/rc-" + name + ".log'", timeout=30)
          return as_user("cat ~/rc-" + name + ".log").split()


      machine.wait_for_unit("multi-user.target")
      machine.wait_for_unit("user@" + machine.succeed("id -u " + USER).strip() + ".service")
      trusted = json.dumps({
          "hasCompletedOnboarding": True,
          "projects": {p: {"hasTrustDialogAccepted": True} for p in (HOME + "/work", HOME + "/Documents/notes", HOME + "/Nextcloud/Documents/notes")},
      })
      as_user(
          "mkdir -p ~/.claude ~/work ~/Nextcloud/Documents/notes && git init -q ~/work && git init -q ~/Nextcloud/Documents/notes"
          + " && ln -sfn Nextcloud/Documents ~/Documents && echo '{}' > ~/.claude/.credentials.json && echo "
          + shlex.quote(trusted) + " > ~/.claude.json"
      )
      # rbw's agent is stopped and its directory gone, so the first start
      # is one before the directory exists.
      as_user("systemctl --user stop rbw-agent.service || true; rm -rf $XDG_RUNTIME_DIR/rbw")

      with subtest("a unit's process reaches no rbw, whether its directory came before the start or after"):
          for case in ("made after the start", "there before the start"):
              seen = probe("claude-remote-control.service", "work")
              assert seen == ["ssh:unset", "agent:unset", "rbw:hidden"], (case, seen)
          # The user's own shell does reach it, so the probe can tell.
          assert as_user("ls $XDG_RUNTIME_DIR/rbw").split() == ["socket"]

      with subtest("a folder that is the vault through a symlink, with worktree on, is skipped and says why"):
          as_user("rm -f ~/go; systemctl --user start claude-remote-control-notes.service")
          assert as_user("systemctl --user is-active claude-remote-control-notes.service", False)[1].strip() == "inactive"
          machine.fail("test -e " + HOME + "/rc-notes.log")
          journal = as_user("journalctl --user -u claude-remote-control-notes.service --no-pager -o cat", False)[1]
          assert "is the vault" in journal, journal
    '';
  };
in
pkgs.runCommand "workbench-remote-control" { } ''
  status=0
  fail() { echo "$1" >&2; status=1; }
  # The VM's checks (above) passed.
  test -e ${vm}
  # The update's roll rolls every unit, the first one's included.
  ${lib.concatMapStrings (unit: ''
    grep -qF -- "${unit}.service" ${rollScript} || fail "the update's roll does not restart ${unit}"
  '') (lib.attrNames expected)}
  # Each unit's condition passes for a trusted login in its own folder and
  # skips (exit 1) when only another folder is trusted.
  home=$(mktemp -d)
  trust() {
    printf '{"hasCompletedOnboarding":true,"projects":{"%s":{"hasTrustDialogAccepted":true}}}' "$1" >"$home/.claude.json"
  }
  ${lib.concatStrings (
    lib.mapAttrsToList (unit: want: ''
      trust ${lib.escapeShellArg want.dir}
      HOME=$home ${readyOf unit} 2>/dev/null || fail "${unit} does not start in its trusted folder ${want.dir}"
      trust /home/else/other
      got=0
      HOME=$home ${readyOf unit} 2>/dev/null || got=$?
      [ "$got" = 1 ] || fail "${unit} gives $got, not 1, when only another folder is trusted"
    '') expected
  )}
  rm -rf "$home"
  ${lib.optionalString (failures != [ ]) ''
    printf '%s\n' ${lib.escapeShellArgs failures} >&2
    status=1
  ''}
  [ "$status" = 0 ]
  touch "$out"
''
