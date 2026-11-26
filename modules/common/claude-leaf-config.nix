# The config files of galdr and its leaves, the status line galdr carries,
# and the user's CLAUDE.md, as a home-manager module (claude/README.md).
#
# galdr's plugins read their values from files of their own, not from
# ravnix's skill-values.json: each leaf from ~/.config/<leaf>/config.json
# (its scripts/skill_values.py; prose's checker, src/settings.odin), galdr's
# hooks and status line from ~/.config/galdr/config.json. So for each
# plugin of ravnix.claude.galdr.plugins that reads one, while galdr is on,
# this module renders that file from ravnix.claude.skillValues, the one
# place the private flake sets them. Each file holds the top-level sections
# of the values that its reader takes, whole, in the shape of the leaf's own
# config.example.json and README: a key a leaf learns later reaches it
# without a change here, and a key it does not know it ignores. prose's file
# is skillValues.prose itself, because prose reads its keys at the top
# (languageRule, ignoreWords, languagetool).
#
# A value set to null is written as null, which every reader counts as not
# set: the leaf turns that step off, as its README says, and nothing else.
#
# The status line is galdr's statusline.sh, run by bash through the fixed
# link ravnix.claude.galdr.marketplace, so it follows the checkout or the
# store copy that the activation picked. A statusLine of the user's own
# replaces it (lib.mkDefault).
#
# ravnix.claude.userInstructions, when set, is linked at
# <configDir>/CLAUDE.md. Null declares nothing there, so a file the user
# keeps by hand stays as it is.
#
# Without programs.claude-code enabled this module does nothing.
{
  config,
  lib,
  ...
}:
let
  cfg = config.programs.claude-code;
  galdr = config.ravnix.claude.galdr;
  values = config.ravnix.claude.skillValues;

  # The sections of the values each plugin's file holds.
  sections = {
    journal = [
      "user"
      "vault"
      "journal"
    ];
    ai-memory = [
      "user"
      "vault"
      "memory"
    ];
    handoff = [
      "user"
      "plane"
      "handoff"
    ];
    galdr = [
      "web"
      "nextcloud"
      "vault"
      "netbird"
      "statusline"
      "plans"
    ];
  };
  shape = plugin: if plugin == "prose" then values.prose or { } else lib.getAttrs (lib.filter (s: values ? ${s}) sections.${plugin}) values;
  readers = lib.filter (p: p == "prose" || sections ? ${p}) galdr.plugins;
  hasGaldr = galdr.enable && lib.elem "galdr" galdr.plugins;
in
{
  imports = [
    ../options/claude.nix
    ../options/claude-galdr.nix
  ];

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      (lib.mkIf galdr.enable {
        xdg.configFile = lib.listToAttrs (
          map (p: lib.nameValuePair "${p}/config.json" { text = builtins.toJSON (shape p) + "\n"; }) readers
        );
      })
      (lib.mkIf hasGaldr {
        programs.claude-code.settings.statusLine = lib.mkDefault {
          type = "command";
          command = "bash ${lib.escapeShellArg "${galdr.marketplace}/plugins/galdr/statusline/statusline.sh"}";
          padding = 0;
          refreshInterval = 60;
        };
      })
      (lib.mkIf (config.ravnix.claude.userInstructions != null) {
        home.file."${cfg.configDir}/CLAUDE.md".source = config.ravnix.claude.userInstructions;
      })
    ]
  );
}
