# Claude Code, as a home-manager module: the claude command on PATH, the
# auto-updater off, and the settings file writable.
#
# The package is ravnix's packages.claude-code: the claude-code input's
# build, with the download it was made from attached (lib/claude-code.nix).
# This file cannot name it, being a path; the flake's homeModules.claude-code
# imports it and sets the package. Import that one. An import of this file
# alone would install nixpkgs' claude-code, which carries no download to
# check, so an assertion refuses a package without one.
#
# What is verified, and where: the full gate of this repository runs
# claude-code-verify on the download of the version in ravnix's own
# flake.lock. A private flake that makes ravnix's claude-code input follow
# its own, as templates/default/flake.nix does, installs the version of its
# own lock, which that gate never sees; the private flake checks that one
# itself: the update timer (modules/workbench/claude-update.nix) runs
# claude-code-verify on the download of each version before it switches.
#
# Why the auto-updater is off: Nix installs Claude Code, and a binary that
# replaced itself would be one the gate never checked. The package's wrapper
# sets DISABLE_AUTOUPDATER=1 already. The settings' env and the session
# variables set it too, so a claude started some other way gets it as well.
#
# Why telemetry and error reports are off (the maintainer's choice,
# 2026-11-08, on both hosts): Claude Code would send usage events and crash
# reports of its own. DISABLE_TELEMETRY and DISABLE_ERROR_REPORTING turn them
# off. DISABLE_ERROR_REPORTING is set, like the auto-updater's switch,
# wherever Claude Code gets its environment: the settings' env, the shell's
# session variables, and the user manager's, which the herdr panes and the
# Remote Control units start from. ravnix's own claude-telemetry report reads
# Claude Code's local files and is not affected.
#
# The one exception: the Remote Control units run with telemetry on
# (modules/workbench/remote-control.nix; the maintainer's ruling of
# 2026-12-11). With DISABLE_TELEMETRY or DO_NOT_TRACK set, Claude Code
# evaluates no feature flags, and so never receives the minimum version a
# session started remotely requires; `claude remote-control` then declines
# every thread a claude.ai project starts on the host ("cannot take a session
# started remotely on it: the version such sessions require cannot be
# received while feature-flag evaluation is off"; 2.1.345). So
# DISABLE_TELEMETRY is a session variable alone, in the shell and the user
# manager, and each unit unsets it; a claude started with neither of their
# environments (cron, `env -i`) has telemetry on. It stays out of the
# settings' env because Claude Code applies that
# block to its own environment at the start, over what the process got: a
# claude started with DISABLE_TELEMETRY unset, or set to 0, still has it as
# the settings' 1 (seen in a hook's environment, 2.1.345), so a unit's
# UnsetEnvironment could not undo it. The key ravnix wrote there before stays
# in the mutable file through home-manager's merge (below), so the step
# ravnixClaudeTelemetry takes it out, when it is still ravnix's "1"; another
# value is the user's own and is kept. It runs before reloadSystemd, so the
# units restart onto the cleaned file, and not at all when the settings
# declare DISABLE_TELEMETRY themselves (a downstream flake's choice, which
# the step would otherwise take out after every merge wrote it back; the
# Remote Control units then refuse to start and say why). Error reports
# stay off in the units.
#
# Why the settings are mutable: Claude Code writes its own settings file,
# from /config, the model picker and the permission prompts, and a store
# link would make every such write fail. With mutableSettings,
# home-manager merges the declared settings into the file at activation:
# a declared key replaces the file's value, whole arrays included, and an
# undeclared one keeps it.
#
# The MCP servers (ravnix.claude.mcpServers) go into ~/.claude.json, Claude
# Code's own file, through another activation step: claude-mcp.nix says why
# and how, and claude/README.md what it keeps.
#
# Why ravnix's hooks do not go through that merge: declared there, a hook
# list would replace the file's whole list for its event at every switch,
# dropping the entries other tools write (herdr's SessionStart entry among
# them), and a hook ravnix stops declaring would stay behind. So
# ravnix.claude.hookEntries, which claude-skills.nix sets, goes in through an
# activation step of its own after that merge, claude/settings/sync-hooks.sh:
# it replaces only the hooks whose command starts with <configDir>/ravnix/,
# and keeps every other one. The step runs whenever the settings are
# mutable, with claude-skills or Claude Code turned off too, so that turning
# them off removes ravnix's entries at the next switch. With immutable
# settings the file is a store link that home-manager writes whole, and
# claude-skills.nix declares the hooks in it instead.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.programs.claude-code;
  json = pkgs.formats.json { };
  settingsFile = "${cfg.configDir}/settings.json";
  # The activation steps and cas.sh, which they source from beside them.
  steps = import ../../claude/settings { inherit lib; };
  sync = pkgs.writeShellScript "ravnix-claude-hooks-sync" ''
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.diffutils
        pkgs.jq
      ]
    }''${PATH:+:$PATH}
    exec ${lib.getExe pkgs.bash} ${steps}/sync-hooks.sh "$@"
  '';
  # Off on every host, wherever Claude Code gets its environment.
  switches = {
    DISABLE_AUTOUPDATER = "1";
    DISABLE_ERROR_REPORTING = "1";
  };
  # What the login shell and the user manager get: the switches, the
  # telemetry and the Artifact tool off, both of which stay out of the
  # settings' env (the header says why for the telemetry, the comment on
  # config.home.sessionVariables below for the Artifact tool).
  sessionEnv = switches // {
    DISABLE_TELEMETRY = "1";
    CLAUDE_CODE_DISABLE_ARTIFACT = "1";
  };
  # Takes ravnix's former DISABLE_TELEMETRY=1 out of the settings' env (the
  # header), as claude-leaf-config.nix takes out the old status line.
  dropTelemetry = pkgs.writeShellScript "ravnix-claude-drop-telemetry" ''
    set -u
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.diffutils
        pkgs.jq
      ]
    }''${PATH:+:$PATH}
    file=$1 store=$2
    fail() {
      printf 'ravnix: cannot take DISABLE_TELEMETRY out of %s: %s\n' "$file" "$1" >&2
      exit 1
    }
    . ${steps}/cas.sh || fail "cannot load ${steps}/cas.sh"
    cas_resolve "$file" "$store" || exit 0
    [[ -e $cas_target ]] || exit 0
    cas_apply "$file" \
      'if (.env? | type == "object") and .env.DISABLE_TELEMETRY == "1" then del(.env.DISABLE_TELEMETRY) else . end'
  '';
  entries = json.generate "ravnix-claude-hooks.json" config.ravnix.claude.hookEntries;

  # The step tells ravnix's hooks by this prefix, so it can only take out
  # again what starts with it: any other hook in hookEntries would be added
  # once more at every switch. The step refuses such entries too; this
  # names them at evaluation, before a switch.
  prefix = "${cfg.configDir}/ravnix/";
  ours =
    h:
    builtins.isAttrs h
    && (h.type or null) == "command"
    && builtins.isString (h.command or null)
    && lib.hasPrefix prefix (lib.removePrefix "'" h.command);
  # A group that is no object or holds no hook counts whole.
  foreign = lib.concatMap (
    g:
    if builtins.isAttrs g && builtins.isList (g.hooks or null) && g.hooks != [ ] then
      lib.filter (h: !ours h) g.hooks
    else
      [ g ]
  ) (lib.concatLists (lib.attrValues config.ravnix.claude.hookEntries));
in
{
  # The MCP servers go into ~/.claude.json, a file of Claude Code's own.
  imports = [ ./claude-mcp.nix ];

  options.ravnix.claude.hookEntries = lib.mkOption {
    type = lib.types.attrsOf (lib.types.listOf json.type);
    default = { };
    description = ''
      ravnix's own Claude Code hook entries, by event, which the activation
      step puts into the settings file. claude-skills.nix sets them; to drop
      one, set its event with lib.mkForce, as in
      `ravnix.claude.hookEntries.PreToolUse = lib.mkForce [ ];`.
    '';
  };

  config.home.activation.ravnixClaudeHooks = lib.mkIf cfg.mutableSettings (
    lib.hm.dag.entryAfter [ "linkGeneration" "claudeCodeSettings" ] ''
      if [[ -v DRY_RUN ]]; then
        echo ${lib.escapeShellArg "Would put ravnix's hook entries into ${settingsFile}"}
      else
        ${sync} ${lib.escapeShellArg settingsFile} ${lib.escapeShellArg prefix} ${entries} ${builtins.storeDir}
      fi
    ''
  );

  config.home.activation.ravnixClaudeTelemetry =
    lib.mkIf (cfg.mutableSettings && !(cfg.settings.env ? DISABLE_TELEMETRY))
      (
        # After the merge, and before the units restart (the header).
        lib.hm.dag.entryBetween [ "reloadSystemd" ] [ "claudeCodeSettings" ] ''
          if [[ -v DRY_RUN ]]; then
            echo ${lib.escapeShellArg "Would take ravnix's old DISABLE_TELEMETRY out of ${settingsFile}"}
          else
            ${dropTelemetry} ${lib.escapeShellArg settingsFile} ${builtins.storeDir}
          fi
        ''
      );

  config.programs.claude-code = {
    enable = lib.mkDefault true;
    mutableSettings = lib.mkDefault true;
    # Upstream's place, and home-manager's default before state version
    # 26.11; set here so the default does not move under a user.
    configDir = lib.mkDefault "${config.home.homeDirectory}/.claude";
    settings.env = switches;
  };

  # Why the Artifact tool is off: its definition is about 15k tokens, a quarter
  # of every session's fixed baseline, and it rides along into every subagent.
  # It was used once in 30 days, so Claude Code starts without it, and
  # claude-artifacts (packages/claude-artifacts) drops the variable for one
  # session. It is a session variable (the login shell) and an environment.d
  # variable (the user manager, and so what the graphical session starts), and
  # deliberately NOT in the settings' env above: Claude Code applies that block
  # to itself, and a launcher can undo neither a value it sets on itself from
  # user settings nor `enableArtifact: false`, which wins over every other
  # source. That is how the launcher was found out on Fedora, where this was
  # environment.d/80-claude-code.conf. The switches above (no autoupdater, no
  # error reporting) go to the same two places as well as to the settings' env;
  # the telemetry's goes to these two alone (the header).
  config.home.sessionVariables = sessionEnv;
  config.systemd.user.sessionVariables = sessionEnv;

  config.assertions = [
    {
      assertion = foreign == [ ];
      message = "ravnix.claude.hookEntries holds ${toString (lib.length foreign)} hook(s) that are not ravnix's own: ${builtins.toJSON foreign}. Every hook there must be a command hook whose command starts with ${prefix}, the only ones the activation step can take out again; declare any other in programs.claude-code.settings.hooks.";
    }
    {
      assertion = !cfg.enable || cfg.package == null || cfg.package ? download;
      message = "programs.claude-code.package is not ravnix's packages.claude-code, the build with its download attached, which claude-code-verify checks. Import homeModules.claude-code from the ravnix flake, which sets it, instead of modules/common/claude-code.nix alone.";
    }
  ];
}
