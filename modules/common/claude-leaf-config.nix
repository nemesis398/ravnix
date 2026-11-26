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
# A value set to null is written as null, which the Python loaders count
# as not set: the leaf turns that step off, as its README says, and nothing
# else. prose reads its file strictly (src/settings.odin): a null
# languageRule, languagetool or languagetool.username stops the checker. So
# prose's file leaves every null key out, at any depth, and a key left out
# is one prose counts as not set.
#
# journal checks a note's prose with journal.proseCheck. Where the values
# leave it unset (absent; null is kept, and turns the check off) and prose is
# among the plugins, the journal's file names the prose-check the
# marketplace carries, <marketplace>/plugins/prose/skills/prose/bin/prose-check
# (lib/galdr-marketplace.nix builds it there), so the check runs on every
# host without a download.
#
# The status line is galdr's statusline.sh, run by bash through the fixed
# link ravnix.claude.galdr.marketplace, so it follows the checkout or the
# store copy that the activation picked. A statusLine of the user's own
# replaces it (lib.mkDefault).
#
# home-manager's merge of settings.json keeps a key no longer declared, so a
# host without galdr's status line (galdr off, or galdr left out of its
# plugins) would keep the statusLine of ravnix's old wrapper,
# <configDir>/ravnix/statusline, a dead link. The step ravnixClaudeStatusLine
# takes out, after the merge, a statusLine whose command starts with
# <configDir>/ravnix/, and leaves any other. Claude Code writes the file at
# any time, so the step changes it through claude/settings/cas.sh, as
# sync-hooks.sh does.
#
# ravnix.claude.userInstructions, when set, is linked at
# <configDir>/CLAUDE.md. Null declares nothing there, so a file the user
# keeps by hand stays as it is.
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
  galdr = config.ravnix.claude.galdr;
  # Drops every attribute whose value is null, at any depth.
  dropNulls =
    v:
    if builtins.isAttrs v then
      lib.mapAttrs (_: dropNulls) (lib.filterAttrs (_: x: x != null) v)
    else if builtins.isList v then
      map dropNulls v
    else
      v;
  proseCheck = "${galdr.marketplace}/plugins/prose/skills/prose/bin/prose-check";
  given = config.ravnix.claude.skillValues;
  values =
    if lib.elem "prose" galdr.plugins && !lib.hasAttrByPath [ "journal" "proseCheck" ] given then
      lib.recursiveUpdate given { journal.proseCheck = proseCheck; }
    else
      given;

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
  shape = plugin: if plugin == "prose" then dropNulls (values.prose or { }) else lib.getAttrs (lib.filter (s: values ? ${s}) sections.${plugin}) values;
  readers = lib.filter (p: p == "prose" || sections ? ${p}) galdr.plugins;
  hasGaldr = galdr.enable && lib.elem "galdr" galdr.plugins;
  settingsFile = "${cfg.configDir}/settings.json";
  steps = import ../../claude/settings { inherit lib; };
  # drop-status-line SETTINGS PREFIX STORE: takes out a statusLine whose
  # command starts with PREFIX.
  dropStatusLine = pkgs.writeShellScript "ravnix-claude-drop-status-line" ''
    set -u
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.diffutils
        pkgs.jq
      ]
    }''${PATH:+:$PATH}
    file=$1 prefix=$2 store=$3
    fail() {
      printf 'ravnix: cannot take the old status line out of %s: %s\n' "$file" "$1" >&2
      exit 1
    }
    . ${steps}/cas.sh || fail "cannot load ${steps}/cas.sh"
    cas_resolve "$file" "$store" || exit 0
    [[ -e $cas_target ]] || exit 0
    cas_apply "$file" \
      'if (.statusLine.command? | type == "string" and startswith($prefix)) then del(.statusLine) else . end' \
      --arg prefix "$prefix"
  '';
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
      (lib.mkIf cfg.mutableSettings {
        home.activation.ravnixClaudeStatusLine = lib.hm.dag.entryAfter [ "claudeCodeSettings" ] ''
          if [[ -v DRY_RUN ]]; then
            echo ${lib.escapeShellArg "Would take ravnix's old status line out of ${settingsFile}"}
          else
            ${dropStatusLine} ${lib.escapeShellArg settingsFile} ${lib.escapeShellArg "${cfg.configDir}/ravnix/"} ${builtins.storeDir}
          fi
        '';
      })
      (lib.mkIf (config.ravnix.claude.userInstructions != null) {
        home.file."${cfg.configDir}/CLAUDE.md".source = config.ravnix.claude.userInstructions;
      })
    ]
  );
}
