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
#   - no unit starts a session in advance (--no-create-session-in-dir);
#   - the update's roll restarts every unit, not the first alone;
#   - each unit's start condition checks the trust of its own folder;
#   - two folders with the same last name, or one whose name cannot name a
#     unit, are refused;
#   - in the VM, a process of a unit reaches no rbw: neither SSH_AUTH_SOCK
#     nor RBW_AGENT is in its environment, and $XDG_RUNTIME_DIR/rbw/, where
#     the rbw on the PATH finds its agent by itself, cannot be read, whether
#     it existed before the start or not, while a shell of the user reaches
#     it.
#   - a unit unsets DISABLE_TELEMETRY, DO_NOT_TRACK and
#     CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC, so Claude Code takes a
#     session a project starts, and keeps DISABLE_ERROR_REPORTING and
#     DISABLE_AUTOUPDATER; in the VM, its process has none of the three
#     while the user manager has them all, and a unit whose user or folder
#     settings set one in their env (which beats the unit's unset) is
#     skipped, and the journal names the file and the variable.
#   - every unit's git goes through its own ssh wrapper (GIT_SSH_COMMAND),
#     also a unit with no push remote; in the VM, against a fake forge (an
#     sshd with git-shell that takes both deploy keys for both of its
#     repositories, and refuses main by an update hook), a unit pushes a
#     branch to its own repository, Forgejo's ssh:// form and GitHub's
#     scp form, and through a url.insteadOf remote that expands to its
#     URL, and fails to push to the other repository, to main and to an
#     ssh-config alias of its own repository; a
#     unit without push refuses every ssh remote; a unit's commits are
#     unsigned by its environment, not by the test, its tags too; a unit
#     sees its own key directory alone, read-only, not another unit's key
#     nor one made after its start, and can plant nothing beside it, nor
#     move the key root away, nor see, write, replace or remove the key list
#     (.deploy-keys.pub in the key root), also once the keygen has written
#     the list anew while the unit runs;
#     another account cannot read any key, and the user's own git, outside
#     the units, is refused by the forge's authentication;
#   - the keygen stops at a key it cannot read, at a symlink (the key
#     root's too) and at a directory it does not own, and leaves
#     .deploy-keys.pub as it was; at a directory in the list's place
#     it stops too, and leaves that empty.
#   - in the VM, with galdr on, the galdr marketplace link
#     (ravnix.claude.galdr.marketplace) resolves and its marketplace.json is
#     readable from inside a unit, so the key seal hides no more than the
#     keys.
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
  # The galdr marketplace link: the same user and home as the VM's, both
  # from the template's me.nix.
  market = (hmOf listed).ravnix.claude.galdr.marketplace;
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
          !lib.elem "--no-create-session-in-dir" argv
        ) "${unit} starts a session before anyone asks for one: ${exec listed unit}")
        (lib.optional (
          !want.worktree && lib.elem "--spawn" argv
        ) "the vault's unit ${unit} spawns at all: ${exec listed unit}")
        (lib.optional (lib.any (lib.hasInfix "rbw") env) "${unit} sets an rbw variable: ${toString env}")
        (lib.optional (!lib.elem "ANTHROPIC_API_KEY" unset) "${unit} keeps ANTHROPIC_API_KEY")
        # Claude Code refuses a session a project starts while flag
        # evaluation is off (modules/common/claude-code.nix).
        (lib.optional (
          !lib.all (v: lib.elem v unset) [
            "DISABLE_TELEMETRY"
            "DO_NOT_TRACK"
            "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"
          ]
        ) "${unit} keeps a variable that turns feature flags off: ${toString unset}")
        (lib.optional (lib.any (v: lib.elem v unset) [
          "DISABLE_ERROR_REPORTING"
          "DISABLE_AUTOUPDATER"
        ]) "${unit} unsets the error reports' or the auto-updater's switch: ${toString unset}")
        (lib.optional (
          !lib.any (lib.hasPrefix "GIT_SSH_COMMAND=/nix/store/") env
        ) "${unit} has no ssh wrapper of its own, so its git would take the user's ssh: ${toString env}")
        (lib.optional
          (
            !lib.all (v: lib.elem v env) [
              "GIT_CONFIG_COUNT=2"
              "GIT_CONFIG_KEY_0=commit.gpgsign"
              "GIT_CONFIG_VALUE_0=false"
              "GIT_CONFIG_KEY_1=tag.gpgsign"
              "GIT_CONFIG_VALUE_1=false"
            ]
          )
          "${unit} does not turn off commit and tag signing, and it has no agent to sign with: ${toString env}"
        )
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
        echo "telemetry:''${DISABLE_TELEMETRY-unset}"
        echo "dnt:''${DO_NOT_TRACK-unset}"
        echo "nonessential:''${CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC-unset}"
        echo "errors:''${DISABLE_ERROR_REPORTING-unset}"
        if ${pkgs.coreutils}/bin/ls "$XDG_RUNTIME_DIR/rbw" >/dev/null 2>&1 || [ -e "$XDG_RUNTIME_DIR/rbw/socket" ]; then
          echo rbw:reached
        else
          echo rbw:hidden
        fi
      } >"$log"
      # Then it runs, inside the unit, each job the test hands it.
      name=$(${pkgs.coreutils}/bin/basename "$PWD")
      while :; do
        if [ -e "$HOME/job-$name" ]; then
          status=0
          ${pkgs.bash}/bin/bash "$HOME/job-$name" >"$HOME/job-$name.log" 2>&1 || status=$?
          echo "exit:$status" >>"$HOME/job-$name.log"
          ${pkgs.coreutils}/bin/rm -f "$HOME/job-$name"
          ${pkgs.coreutils}/bin/touch "$HOME/job-$name.done"
        fi
        ${pkgs.coreutils}/bin/sleep 0.2
      done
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
        # galdr on, so its marketplace link is there for a unit to reach.
        ravnix.claude.galdr.enable = true;
        # The vault under ~/Nextcloud/Documents, and a folder that is the
        # vault through ~/Documents, a symlink, with worktree on.
        ravnix.link.vault = lib.mkForce "${home}/Nextcloud/Documents/notes";
        ravnix.server.remoteControlFolders = lib.mkForce [
          # Forgejo's form: ssh://git@forge:2222/team/work.git
          {
            path = "${home}/work";
            push = {
              host = "forge";
              port = 2222;
              repo = "team/work";
            };
          }
          {
            path = "${home}/Documents/notes";
            worktree = true;
          }
          # GitHub's form: git@forge:team/other.git
          {
            path = "${home}/other";
            push = {
              host = "forge";
              repo = "team/other";
            };
          }
          # A folder that is not the vault and has no push remote.
          { path = "${home}/plain"; }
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
    # The fake forge: git-shell behind sshd on 22 and 2222, two bare
    # repositories, either key may write either one (so only the unit's
    # wrapper keeps a unit to its own), and main is refused by a hook.
    nodes.forge =
      { pkgs, ... }:
      {
        services.openssh = {
          enable = true;
          ports = [
            22
            2222
          ];
          settings = {
            PasswordAuthentication = false;
            KbdInteractiveAuthentication = false;
          };
        };
        users.groups.git = { };
        users.users.git = {
          isSystemUser = true;
          group = "git";
          home = "/srv/git";
          createHome = true;
          shell = "${pkgs.git}/bin/git-shell";
        };
        environment.systemPackages = [ pkgs.git ];
        system.stateVersion = "26.05";
      };
    testScript = ''
      import json
      import shlex

      USER = "${user}"
      HOME = "${home}"
      MARKET = "${market}"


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


      # Failures of the push and key checks, gathered so that one run names
      # them all; asserted at the end.
      problems = []


      def expect(ok, what):
          if not ok:
              print("FAILED: " + what)
              problems.append(what)


      def job(name, script):
          # Runs the script inside the unit claude-remote-control[-name],
          # through its fake claude, and returns its output.
          as_user("rm -f ~/job-" + name + ".done ~/job-" + name + ".log && printf '%s\\n' " + shlex.quote(script) + " > ~/job-" + name + ".tmp && mv ~/job-" + name + ".tmp ~/job-" + name)
          machine.wait_until_succeeds("test -e " + HOME + "/job-" + name + ".done", timeout=60)
          return as_user("cat ~/job-" + name + ".log")


      start_all()
      forge.wait_for_unit("sshd.service")
      forge.succeed(
          "mkdir -p /srv/git/team /srv/git/.ssh && ln -sfn /srv/git/team /team"
          + " && for r in work other; do git init -q --bare -b main /srv/git/team/$r.git"
          + " && printf '#!/bin/sh\\n[ \"$1\" = refs/heads/main ] && { echo main is protected >&2; exit 1; }\\nexit 0\\n' > /srv/git/team/$r.git/hooks/update"
          + " && chmod +x /srv/git/team/$r.git/hooks/update; done && chown -R git:git /srv/git && chmod 0700 /srv/git"
      )
      machine.wait_for_unit("multi-user.target")
      machine.wait_for_unit("user@" + machine.succeed("id -u " + USER).strip() + ".service")
      trusted = json.dumps({
          "hasCompletedOnboarding": True,
          "projects": {p: {"hasTrustDialogAccepted": True} for p in (HOME + "/work", HOME + "/other", HOME + "/plain", HOME + "/Documents/notes", HOME + "/Nextcloud/Documents/notes")},
      })
      as_user(
          "mkdir -p ~/.claude ~/work ~/other ~/plain ~/Nextcloud/Documents/notes && git init -q ~/work && git init -q ~/other && git init -q ~/plain && git init -q ~/Nextcloud/Documents/notes"
          + " && ln -sfn Nextcloud/Documents ~/Documents && echo '{}' > ~/.claude/.credentials.json && echo "
          + shlex.quote(trusted) + " > ~/.claude.json"
      )
      # rbw's agent is stopped and its directory gone, so the first start
      # is one before the directory exists.
      as_user("systemctl --user stop rbw-agent.service || true; rm -rf $XDG_RUNTIME_DIR/rbw")

      with subtest("a unit's process reaches no rbw, whether its directory came before the start or after"):
          # The user manager gets the other two flag switches too, so the
          # unit's unset of them is what the probe sees.
          as_user("systemctl --user set-environment DO_NOT_TRACK=1 CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1")
          for case in ("made after the start", "there before the start"):
              seen = probe("claude-remote-control.service", "work")
              assert seen == ["ssh:unset", "agent:unset", "telemetry:unset", "dnt:unset", "nonessential:unset", "errors:1", "rbw:hidden"], (case, seen)
          as_user("systemctl --user unset-environment DO_NOT_TRACK CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC")
          # The user's own shell does reach it, so the probe can tell.
          assert as_user("ls $XDG_RUNTIME_DIR/rbw").split() == ["socket"]
          # And the user manager has the telemetry off, which the unit unsets.
          assert "DISABLE_TELEMETRY=1" in as_user("systemctl --user show-environment").splitlines()

      with subtest("a folder that is the vault through a symlink, with worktree on, is skipped and says why"):
          as_user("rm -f ~/go; systemctl --user start claude-remote-control-notes.service")
          assert as_user("systemctl --user is-active claude-remote-control-notes.service", False)[1].strip() == "inactive"
          machine.fail("test -e " + HOME + "/rc-notes.log")
          journal = as_user("journalctl --user -u claude-remote-control-notes.service --no-pager -o cat", False)[1]
          assert "is the vault" in journal, journal

      with subtest("a flag switch in the user's or the folder's settings, which beats the unit's unset, skips the unit and says why"):
          # home-manager's merge has written the user's settings by now.
          machine.wait_for_unit("home-manager-" + USER + ".service")
          unit = "claude-remote-control-plain.service"
          as_user("cp ~/.claude/settings.json ~/settings.bak && mkdir -p ~/plain/.claude")
          for var, path in (("DO_NOT_TRACK", HOME + "/.claude/settings.json"),
                            ("DISABLE_TELEMETRY", HOME + "/plain/.claude/settings.json"),
                            ("CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC", HOME + "/plain/.claude/settings.local.json")):
              as_user("python3 -c " + shlex.quote(
                  "import json, os, sys\n"
                  "p, v = sys.argv[1], sys.argv[2]\n"
                  "d = json.load(open(p)) if os.path.exists(p) else {}\n"
                  "d.setdefault('env', {})[v] = '1'\n"
                  "json.dump(d, open(p, 'w'))") + " " + path + " " + var)
              as_user("rm -f ~/go ~/rc-plain.log; systemctl --user restart " + unit)
              assert as_user("systemctl --user is-active " + unit, False)[1].strip() == "inactive", (var, path)
              machine.fail("test -e " + HOME + "/rc-plain.log")
              journal = as_user("journalctl --user -u " + unit + " --no-pager -o cat", False)[1]
              assert path + " sets " + var + " in its env" in journal, (var, path, journal)
              as_user("cp ~/settings.bak ~/.claude/settings.json && rm -rf ~/plain/.claude && mkdir -p ~/plain/.claude")
          as_user("mv ~/settings.bak ~/.claude/settings.json && rm -rf ~/plain/.claude")

      KEYS = HOME + "/.local/state/ravnix-deploy-keys"
      PUB = KEYS + "/.deploy-keys.pub"
      with subtest("the deploy keys are made on the host, one per folder with a push remote, readable by the user alone"):
          machine.wait_until_succeeds("su - " + USER + " -c 'XDG_RUNTIME_DIR=/run/user/$(id -u) systemctl --user is-active ravnix-deploy-keys.service'", timeout=60)
          assert machine.succeed("stat -c %a " + KEYS + " " + KEYS + "/work " + KEYS + "/other").split() == ["700", "700", "700"]
          assert machine.succeed("stat -c %a " + KEYS + "/work/id_ed25519 " + KEYS + "/other/id_ed25519").split() == ["600", "600"]
          machine.fail("test -e " + KEYS + "/notes")
          # Another account reads none of them.
          machine.fail("su -s /bin/sh nobody -c 'cat " + KEYS + "/work/id_ed25519'")
          listing = [l.split() for l in as_user("cat " + PUB).splitlines() if l and not l.startswith("#")]
          assert sorted(l[0] for l in listing) == ["ssh://git@forge/team/other", "ssh://git@forge:2222/team/work"], listing
          # Both keys may write both repositories on the fake forge.
          forge.succeed("printf '%s\\n' " + " ".join(shlex.quote("restrict " + l[1] + " " + l[2]) for l in listing) + " > /srv/git/.ssh/authorized_keys && chown -R git:git /srv/git/.ssh && chmod 0700 /srv/git/.ssh && chmod 0600 /srv/git/.ssh/authorized_keys")
          as_user("mkdir -p ~/.ssh && ssh-keyscan -p 2222 forge >> ~/.ssh/known_hosts 2>/dev/null && ssh-keyscan forge >> ~/.ssh/known_hosts 2>/dev/null")

      with subtest("the galdr marketplace link resolves and is readable from inside a unit"):
          machine.wait_for_unit("home-manager-" + USER + ".service")
          # Outside the units it is there, so a miss inside is the unit's.
          target = as_user("readlink -e " + MARKET).strip()
          as_user("test -r " + MARKET + "/.claude-plugin/marketplace.json")
          out = job("work", "echo target:$(readlink -e " + MARKET + ")\n"
              + "test -r " + MARKET + "/.claude-plugin/marketplace.json && echo market:read || echo market:hidden")
          for want in ("target:" + target, "market:read"):
              expect(want in out.split(), want + " in the work unit: " + out)

      # No -c commit.gpgsign=false: the user's git signs by default, and the
      # unit's environment turns that off.
      commit = "git -c user.name=t -c user.email=t@example.org commit -q --allow-empty -m one"
      with subtest("a unit pushes a branch to its own repository, and not to another one nor to main"):
          probe("claude-remote-control-other.service", "other")
          # A key made after the unit started, outside it.
          as_user("mkdir -p -m 0700 " + KEYS + "/later && echo later > " + KEYS + "/later/id_ed25519")
          out = job("work", "cd ~/work && echo sign:$(git config --get commit.gpgsign) && " + commit + "\n"
              + "git push ssh://git@forge:2222/team/work.git HEAD:refs/heads/feature-a && echo own:pushed || echo own:refused\n"
              + "git push ssh://git@forge/team/other.git HEAD:refs/heads/feature-a && echo other:pushed || echo other:refused\n"
              + "git push git@forge:team/other.git HEAD:refs/heads/feature-a && echo otherscp:pushed || echo otherscp:refused\n"
              + "git push ssh://git@forge:2222/team/work.git HEAD:refs/heads/main && echo main:pushed || echo main:refused\n"
              + "cat " + KEYS + "/other/id_ed25519 >/dev/null 2>&1 && echo otherkey:read || echo otherkey:hidden\n"
              + "cat " + KEYS + "/work/id_ed25519 >/dev/null 2>&1 && echo ownkey:read || echo ownkey:hidden\n"
              + "test -e " + KEYS + "/later/id_ed25519 && echo laterkey:seen || echo laterkey:hidden\n"
              + "echo keys:$(ls -A " + KEYS + " | tr '\\n' ,)\n"
              + "test -e " + PUB + " && echo pub:seen || echo pub:hidden\n"
              + "mkdir " + KEYS + "/planted 2>/dev/null && echo plantdir:made || echo plantdir:refused\n"
              + "ln -s /tmp " + KEYS + "/plantlink 2>/dev/null && echo plantlink:made || echo plantlink:refused\n"
              + "mv " + KEYS + " " + KEYS + ".moved 2>/dev/null && echo rootmv:moved || echo rootmv:refused\n"
              + "( : >> " + PUB + " ) 2>/dev/null && echo pub:writable || echo pub:refused\n"
              + "echo planted > ~/.local/state/pub.plant && mv -f ~/.local/state/pub.plant " + PUB + " 2>/dev/null && echo pubmv:replaced || echo pubmv:refused\n"
              + "rm -f ~/.local/state/pub.plant\n"
              + "rm " + PUB + " 2>/dev/null && echo pubrm:removed || echo pubrm:refused\n"
              + "( : >> " + KEYS + "/work/id_ed25519 ) 2>/dev/null && echo ownkey:writable || echo ownkey:readonly")
          as_user("rm -rf " + KEYS + "/later")
          for want in ("sign:false", "own:pushed", "other:refused", "otherscp:refused", "main:refused", "otherkey:hidden", "ownkey:read",
                       "laterkey:hidden", "keys:work,", "plantdir:refused", "plantlink:refused", "rootmv:refused",
                       "pub:hidden", "pub:refused", "pubmv:refused", "pubrm:refused", "ownkey:readonly"):
              expect(want in out.split(), want + " in the work unit: " + out)
          expect("main is protected" in out, "main refused by the forge's hook: " + out)
          expect(forge.execute("git -c safe.directory=* -C /srv/git/team/work.git rev-parse -q --verify refs/heads/feature-a")[0] == 0, "feature-a reached work")
          expect(forge.execute("git -c safe.directory=* -C /srv/git/team/other.git rev-parse -q --verify refs/heads/feature-a")[0] != 0, "feature-a stayed out of other")
          expect(forge.execute("git -c safe.directory=* -C /srv/git/team/work.git rev-parse -q --verify refs/heads/main")[0] != 0, "main stayed out of work")
          out = job("other", "cd ~/other && " + commit + "\n"
              + "git push git@forge:team/other.git HEAD:refs/heads/feature-b && echo own:pushed || echo own:refused")
          expect("own:pushed" in out.split(), "own:pushed in the other unit: " + out)
          expect(forge.execute("git -c safe.directory=* -C /srv/git/team/other.git rev-parse -q --verify refs/heads/feature-b")[0] == 0, "feature-b reached other")

      with subtest("a url.insteadOf remote that expands to the folder's URL pushes, an ssh-config alias is refused"):
          # The alias is real for the user's ssh; the wrapper reads no
          # ~/.ssh/config and takes the folder's user, host and port alone.
          # home-manager's ~/.ssh/config is set aside meanwhile.
          as_user("mv ~/.ssh/config ~/.ssh/config.hm && printf 'Host forgealias\\n  HostName forge\\n  Port 2222\\n  User git\\n' > ~/.ssh/config")
          out = job("work", "cd ~/work && git config url.ssh://git@forge:2222/.insteadOf fw:\n"
              + "git push fw:team/work.git HEAD:refs/heads/feature-i && echo insteadof:pushed || echo insteadof:refused\n"
              + "git config --unset url.ssh://git@forge:2222/.insteadOf\n"
              + "git push forgealias:team/work.git HEAD:refs/heads/feature-j && echo alias:pushed || echo alias:refused")
          as_user("mv -f ~/.ssh/config.hm ~/.ssh/config")
          for want in ("insteadof:pushed", "alias:refused"):
              expect(want in out.split(), want + " in the work unit: " + out)
          expect("not forgealias:22/team/work; no key is offered" in out, "the wrapper refuses the alias itself: " + out)
          expect(forge.execute("git -c safe.directory=* -C /srv/git/team/work.git rev-parse -q --verify refs/heads/feature-i")[0] == 0, "feature-i reached work")
          expect(forge.execute("git -c safe.directory=* -C /srv/git/team/work.git rev-parse -q --verify refs/heads/feature-j")[0] != 0, "feature-j stayed out of work")

      with subtest("a unit without a push remote, not the vault, refuses every ssh remote and sees no key"):
          probe("claude-remote-control-plain.service", "plain")
          out = job("plain", "cd ~/plain && " + commit + "\n"
              + "git push ssh://git@forge:2222/team/work.git HEAD:refs/heads/feature-p && echo work:pushed || echo work:refused\n"
              + "git push git@forge:team/other.git HEAD:refs/heads/feature-p && echo other:pushed || echo other:refused\n"
              + "echo keys:$(ls -A " + KEYS + " | tr '\\n' ,)")
          for want in ("work:refused", "other:refused", "keys:"):
              expect(want in out.split(), want + " in the plain unit: " + out)
          expect("has no push remote" in out, "the plain unit's wrapper says why it refuses: " + out)
          for r in ("work", "other"):
              expect(forge.execute("git -c safe.directory=* -C /srv/git/team/" + r + ".git rev-parse -q --verify refs/heads/feature-p")[0] != 0, "feature-p stayed out of " + r)

      with subtest("the user's own git, outside the units, is refused by the forge's authentication"):
          code, out = as_user("cd ~/work && git push ssh://git@forge:2222/team/work.git HEAD:refs/heads/feature-c 2>&1", False)
          expect(code != 0, "the user's own push failed: " + out)
          expect("Permission denied (publickey" in out, "the user's own push was refused as an authentication: " + out)
          expect(forge.execute("git -c safe.directory=* -C /srv/git/team/work.git rev-parse -q --verify refs/heads/feature-c")[0] != 0, "feature-c stayed out of work")

      # Each restart of the keygen first resets its start limit, which this
      # many starts in a second would hit.
      RESTART_KEYGEN = "systemctl --user reset-failed ravnix-deploy-keys.service; systemctl --user restart ravnix-deploy-keys.service"


      def keygen(case):
          # Runs the keygen; it must fail, and the list stays as it was.
          code, out = as_user(RESTART_KEYGEN + " 2>&1", False)
          expect(code != 0, "the keygen stops at " + case)
          expect(as_user("cat " + PUB) == pub_before, ".deploy-keys.pub is as it was after " + case)

      with subtest("the keygen stops at a key it cannot read, a symlink and a directory it does not own"):
          pub_before = as_user("cat " + PUB)
          as_user("cp " + KEYS + "/other/id_ed25519 ~/key.bak && echo garbage > " + KEYS + "/other/id_ed25519")
          keygen("a key it cannot read")
          as_user("cp ~/key.bak " + KEYS + "/other/id_ed25519 && rm ~/key.bak")
          as_user("mv " + KEYS + "/other ~/other-keys && ln -s ~/other-keys " + KEYS + "/other")
          keygen("a symlink")
          as_user("rm " + KEYS + "/other && mv ~/other-keys " + KEYS + "/other")
          machine.succeed("mv " + KEYS + "/other /root/other-keys && mkdir -m 0755 " + KEYS + "/other")
          keygen("a directory it does not own")
          machine.succeed("rmdir " + KEYS + "/other && mv /root/other-keys " + KEYS + "/other")
          as_user("mv " + KEYS + " ~/keys-root && ln -s ~/keys-root " + KEYS)
          keygen("a symlink for the key root")
          as_user("rm " + KEYS + " && mv ~/keys-root " + KEYS)
          # A directory in the list's place: the keygen stops, and moves no
          # list into it.
          as_user("mv " + PUB + " ~/pub.bak && mkdir " + PUB)
          code, out = as_user(RESTART_KEYGEN + " 2>&1", False)
          expect(code != 0, "the keygen stops at a directory in the list's place")
          expect(as_user("ls -A " + PUB) == "", "the keygen moved a list into the directory in the list's place")
          as_user("rmdir " + PUB + " && mv ~/pub.bak " + PUB)
          as_user(RESTART_KEYGEN)
          expect(as_user("cat " + PUB) == pub_before, ".deploy-keys.pub is as it was once all is back")

      with subtest("after the keygen writes the list anew, a running unit can neither see nor write it"):
          as_user(RESTART_KEYGEN)
          # The user's own shell sees the new list, so the probe can tell.
          as_user("test -s " + PUB)
          out = job("work", "test -e " + PUB + " && echo after:seen || echo after:hidden\n"
              + "( : >> " + PUB + " ) 2>/dev/null && echo after:writable || echo after:refused")
          for want in ("after:hidden", "after:refused"):
              expect(want in out.split(), want + " in the work unit: " + out)
          expect(as_user("cat " + PUB) == pub_before, "the list is as the keygen wrote it")

      assert not problems, problems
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
