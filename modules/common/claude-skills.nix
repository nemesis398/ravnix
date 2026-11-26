# ravnix's own part of Claude Code, as a home-manager module: the skill
# values, ravnix's own hooks and skills (claude/README.md). The skills, hooks
# and status line that came over from an earlier setup live in galdr now
# (modules/common/claude-galdr.nix), and their config files are written by
# modules/common/claude-leaf-config.nix.
#
# The skill values are ravnix.claude.skillValues, rendered to
# ~/.config/ravnix/skill-values.json and named by RAVNIX_SKILL_VALUES, in
# the session variables and in Claude Code's settings env, so ravnix's own
# scripts (vault-commit, searx, vault-check and the rest) read the one file.
# They are personal values, never secrets: the file is in the world-readable
# store.
#
# ravnix's own hooks are two: busy-state, claude-roll's second signal, and
# claude-pane, the herdr pane's record. Each is a small wrapper linked at a
# fixed path, <configDir>/ravnix/hooks/<name>, which the settings name
# rather than the store: a session that outlives a switch or a garbage
# collection still finds every hook. sync-hooks.sh owns every hook whose
# command starts there, so the hooks ravnix handed to galdr are taken out of
# settings.json at the next switch.
#
# ravnix's own skills of claude/skills/ (laptop) are rendered with the skill
# values (lib/claude-skills.nix) into one tree and linked, a directory each,
# at <configDir>/skills/NAME, beside whatever ravnix.claude.skills adds.
#
# Without programs.claude-code enabled this module does nothing.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.claude-code;
  valuesFile = "${config.xdg.configHome}/ravnix/skill-values.json";
  dir = "${cfg.configDir}/ravnix";

  ravnixPackages = import ../../lib/ravnix-packages.nix { inherit lib; } {
    packagesDir = ../../packages;
    toolsDir = ../../tools;
  };
  # pkgs.ravnix comes from the overlay that nixosModules.common applies; a
  # home-manager configuration without it (the tests') gets the same tools
  # from the same overlay here, as modules/common/scripts.nix does.
  ravnix = pkgs.ravnix or (pkgs.extend ravnixPackages.overlay).ravnix;

  skillLib = import ../../lib/claude-skills.nix { inherit lib; };
  skillsDir = "${cfg.configDir}/skills";
  python = lib.getExe pkgs.python3;
  # ravnix's skills, rendered with the values, as one tree.
  rendered = skillLib.render {
    inherit pkgs python skillsDir;
    src = ../../claude/skills;
    values = config.ravnix.claude.skillValues;
  };
  # ravnix's own, and over them the user's: a name of the user's replaces
  # ravnix's skill, null leaves it out. Merged here rather than as defaults of
  # the option, so a definition of the user's at any priority, forwarded from
  # NixOS or plain in home-manager, adds to ravnix's skills instead of
  # replacing all of them.
  own = lib.genAttrs rendered.names (name: "${rendered}/${name}");
  installed = lib.filterAttrs (_: path: path != null) (own // config.ravnix.claude.skills);

  wrap =
    name: script: tools:
    pkgs.writeShellScript "ravnix-claude-${name}" ''
      export PATH=${lib.makeBinPath tools}''${PATH:+:$PATH}
      exec ${lib.getExe pkgs.bash} ${script} "$@"
    '';

  hooks = {
    # busy or idle per session, claude-roll's second signal beside herdr's
    # state (tools/claude-roll).
    busy-state = wrap "busy-state" ../../claude/hooks/busy-state.sh [
      pkgs.coreutils
      pkgs.jq
    ];
    # The session and launch flags of the herdr pane a session starts in,
    # which claude-roll passes again when it resumes the session.
    claude-pane = pkgs.writeShellScript "ravnix-claude-claude-pane" ''
      exec ${ravnix.claude-roll}/bin/claude-roll record
    '';
  };

  # One hook entry of the settings: a command and its timeout in seconds.
  run = name: timeout: {
    type = "command";
    command = lib.escapeShellArg "${dir}/hooks/${name}";
    inherit timeout;
  };
in
{
  # claude-code.nix declares ravnix.claude.hookEntries and puts them into the
  # settings file.
  imports = [
    ../options/claude.nix
    ./claude-code.nix
  ];

  config = lib.mkIf cfg.enable {
    xdg.configFile."ravnix/skill-values.json".source =
      (pkgs.formats.json { }).generate "skill-values.json"
        config.ravnix.claude.skillValues;

    home.sessionVariables.RAVNIX_SKILL_VALUES = valuesFile;

    home.file =
      lib.mapAttrs' (name: wrapper: lib.nameValuePair "${dir}/hooks/${name}" { source = wrapper; }) hooks
      // lib.mapAttrs' (name: path: lib.nameValuePair "${skillsDir}/${name}" { source = path; }) installed;

    ravnix.claude.hookEntries = {
      SessionStart = [
        {
          hooks = [
            (run "busy-state" 5)
            (run "claude-pane" 5)
          ];
        }
      ];
      UserPromptSubmit = [ { hooks = [ (run "busy-state" 5) ]; } ];
      Stop = [ { hooks = [ (run "busy-state" 5) ]; } ];
      StopFailure = [ { hooks = [ (run "busy-state" 5) ]; } ];
      SessionEnd = [ { hooks = [ (run "busy-state" 5) ]; } ];
    };

    programs.claude-code.settings = {
      env.RAVNIX_SKILL_VALUES = valuesFile;
      skillOverrides = lib.mkIf (config.ravnix.claude.skillOverrides != { }) config.ravnix.claude.skillOverrides;
      # Only for immutable settings, where the activation step does not run
      # (claude-code.nix).
      hooks = lib.mkIf (!cfg.mutableSettings) config.ravnix.claude.hookEntries;
    };
  };
}
