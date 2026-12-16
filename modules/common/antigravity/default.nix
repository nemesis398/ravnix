# Google's Antigravity CLI (agy), as a home-manager module: the command on
# PATH, the auto-updater off, ~/.gemini private, and the CLI's settings file
# writable through cas.sh. The options are in modules/options/antigravity.nix;
# the flake's homeModules.antigravity is the way in. This file imports its
# siblings permissions.nix, mcp.nix and rules.nix, which own the permissions,
# the MCP servers and the rules and skills.
#
# Why the auto-updater is off: Nix installs agy, and a binary that replaced
# itself would be one ravnix's checks never saw. AGY_CLI_DISABLE_AUTO_UPDATE
# is set in the shell's session variables and the user manager's, as
# claude-code.nix sets Claude Code's switches, so an agy started from a pane
# or a unit gets it too.
#
# Why the settings are mutable and merged through cas.sh: Antigravity writes
# ~/.gemini/antigravity-cli/settings.json itself (settings, permissions,
# model), and a store link would make every such write fail. The activation
# step ravnixAntigravitySettings merges ravnix.antigravity.settings into the
# file: each declared key replaces the file's value, whole arrays included,
# and an undeclared key stays. The default colorScheme = "terminal" takes
# the terminal's Catppuccin colors (ghostty is themed from the roles by the
# theme module), and toolPermission = "always-proceed" matches the automatic
# permission mode Claude Code runs in. The merge uses claude/settings/cas.sh,
# the same lock and compare-and-swap Claude Code's settings steps use.
#
# Why ~/.gemini is 0700: Antigravity keeps its sign-in credentials under
# ~/.gemini (antigravity-cli/jetski_state.pbtxt, config/config.json), and
# the directory was 0755. The step ravnixAntigravityDir tightens it after the
# merge.
#
# Off by default: with ravnix.antigravity.enable = false nothing under
# ~/.gemini is written and no package or variable is added. The activation
# steps stay in place: the settings step then takes out only the defaults
# that still hold ravnix's values, keeping the user's own keys, and does
# nothing when there is no settings file (it does not even make the
# directory).
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.ravnix.antigravity;
  json = pkgs.formats.json { };
  ravnixPackages = import ../../../lib/ravnix-packages.nix { inherit lib; } {
    packagesDir = ../../../packages;
    toolsDir = ../../../tools;
  };
  ravnix = pkgs.ravnix or (pkgs.extend ravnixPackages.overlay).ravnix;
  cliPackage =
    if cfg.pins == null then
      ravnix.antigravity-cli
    else
      ravnix.antigravity-cli.override { pin = (lib.importJSON cfg.pins).cli; };

  geminiDir = "${config.home.homeDirectory}/.gemini";
  settingsFile = "${geminiDir}/antigravity-cli/settings.json";
  effectiveSettings = {
    colorScheme = "terminal";
    toolPermission = "always-proceed";
  } // cfg.settings;
  settingsJson = json.generate "ravnix-antigravity-settings.json" effectiveSettings;

  # The activation steps and cas.sh, which they source from beside them.
  steps = import ../../../claude/settings { inherit lib; };
  # sync SETTINGS STORE MODE DECLARED: MODE 1 merges DECLARED into SETTINGS
  # whole-key by whole-key; MODE 0 takes ravnix's defaults out again while
  # each still holds ravnix's value, and touches nothing when SETTINGS is
  # missing.
  sync = pkgs.writeShellScript "ravnix-antigravity-settings" ''
    set -u
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.diffutils
        pkgs.jq
      ]
    }''${PATH:+:$PATH}
    file=$1 store=$2 mode=$3 declared=$4
    fail() {
      printf 'ravnix: cannot merge the Antigravity settings into %s: %s\n' "$file" "$1" >&2
      exit 1
    }
    . ${steps}/cas.sh || fail "cannot load ${steps}/cas.sh"
    cas_resolve "$file" "$store" || exit 0
    if [[ ! -e $cas_target && $mode != 1 ]]; then
      exit 0
    fi
    if [[ $mode = 1 ]]; then
      cas_apply "$file" \
        'if ($ours[0] | type) != "object" then error("the declared settings are no JSON object") elif type != "object" then error("the settings are no JSON object") else . * $ours[0] end' \
        --slurpfile ours "$declared"
    else
      cas_apply "$file" \
        'if type != "object" then error("the settings are no JSON object") else
           (if .colorScheme? == "terminal" then del(.colorScheme) else . end)
           | (if .toolPermission? == "always-proceed" then del(.toolPermission) else . end)
         end'
    fi
  '';
in
{
  imports = [
    ../../options/antigravity.nix
    ./permissions.nix
    ./mcp.nix
    ./rules.nix
  ];

  options.ravnix.antigravity.package = lib.mkOption {
    type = lib.types.package;
    default = cliPackage;
    defaultText = lib.literalExpression ''
      pkgs.ravnix.antigravity-cli, or overridden with the cli pin of
      ravnix.antigravity.pins
    '';
    description = ''
      The Antigravity CLI package. Defaults to ravnix's packages/antigravity-cli,
      built with the cli pin of ravnix.antigravity.pins when that is set.
    '';
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      home.packages = [ cfg.package ];
      home.sessionVariables.AGY_CLI_DISABLE_AUTO_UPDATE = "true";
      systemd.user.sessionVariables.AGY_CLI_DISABLE_AUTO_UPDATE = "true";
    })

    {
      home.activation.ravnixAntigravitySettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        if [[ -v DRY_RUN ]]; then
          echo ${lib.escapeShellArg (
            if cfg.enable then
              "Would merge ravnix's Antigravity settings into ${settingsFile}"
            else
              "Would take ravnix's Antigravity defaults out of ${settingsFile}"
          )}
        else
          ${sync} ${lib.escapeShellArg settingsFile} ${builtins.storeDir} ${if cfg.enable then "1" else "0"} ${lib.escapeShellArg settingsJson}
        fi
      '';

      home.activation.ravnixAntigravityDir = lib.hm.dag.entryAfter [
        "writeBoundary"
        "ravnixAntigravitySettings"
      ] (
        lib.optionalString cfg.enable ''
          if [[ -v DRY_RUN ]]; then
            echo ${lib.escapeShellArg "Would tighten ${geminiDir} to 0700"}
          else
            if [[ -d ${lib.escapeShellArg geminiDir} ]]; then
              chmod 0700 ${lib.escapeShellArg geminiDir}
            fi
          fi
        ''
        + lib.optionalString (!cfg.enable) ''
          # Off: nothing under ~/.gemini is written. The step stays so the
          # activation keeps its steps across a switch from on to off.
          :
        ''
      );
    }
  ];
}
