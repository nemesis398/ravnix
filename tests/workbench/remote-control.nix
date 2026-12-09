# Remote Control with several folders (ravnix.server.remoteControlFolders),
# evaluated and never built: the server shape with the template's me.nix and
# a list of three folders, the vault among them.
#
#   - one user unit per listed folder, and none besides: the first folder
#     keeps the unit and the name it had as the one folder of
#     remoteControlDir (claude-remote-control, the host's name on claude.ai),
#     and every other one is claude-remote-control-<folder name>, named
#     <host>-<folder name>, so claude.ai tells them apart;
#   - the vault's folder never gets `--spawn worktree`, and the module refuses
#     a vault entry with worktree on, with a trailing slash too;
#   - a unit's environment carries no rbw: neither SSH_AUTH_SOCK, which the
#     user manager points at rbw's SSH agent, nor RBW_AGENT;
#   - each unit's start condition checks the trust of its own folder;
#   - two folders with the same last name, or one whose name cannot name a
#     unit, are refused.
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

  rbwVars = [
    "SSH_AUTH_SOCK"
    "RBW_AGENT"
  ];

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
        (map (v: lib.optional (!lib.elem v unset) "${unit} keeps ${v} of the user manager, rbw's") rbwVars)
        (lib.optional (lib.any (
          e: lib.hasInfix "rbw" e || lib.any (v: lib.hasPrefix "${v}=" e) rbwVars
        ) env) "${unit} sets an rbw variable: ${toString env}")
        (lib.optional (!lib.elem "ANTHROPIC_API_KEY" unset) "${unit} keeps ANTHROPIC_API_KEY")
      ]
    ) expected)
    (lib.optional (
      lib.length (lib.unique (map (u: exec listed u) (lib.attrNames expected))) != 3
    ) "two units start the same command")

    # The vault never works in a worktree, however it is written.
    (lib.optional (!refused vaultDefault "the vault") "the vault with worktree left on is accepted")
    (lib.optional (
      !refused vaultSlash "the vault"
    ) "the vault with a trailing slash and worktree on is accepted")
    (lib.optional (!refused sameName "same name") "two folders named project are accepted")
    (lib.optional (!refused badName "cannot name") "a folder named with a space is accepted")
    (lib.optional (!refused rollName "roll") "a folder named roll, the update's roll unit, is accepted")
  ];

  readyOf = unit: one (service listed unit).Service.ExecCondition;
in
pkgs.runCommand "workbench-remote-control" { } ''
  status=0
  fail() { echo "$1" >&2; status=1; }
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
