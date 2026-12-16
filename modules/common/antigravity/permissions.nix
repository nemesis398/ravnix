# Antigravity's permission rules, as the default allow, ask and deny lists of
# modules/common/antigravity/permissions.json merged with the rules the user
# sets in ravnix.antigravity.permissions. The result is written into
# ~/.gemini/antigravity-cli/settings.json under `permissions` by the settings
# merge of default.nix. Paths in the default list use the ${HOME} placeholder
# and are expanded from config.home.homeDirectory here, so no user's home
# path sits in the repository.
#
# The rules are Antigravity's own syntax, not a matcher of our own: a rule is
# a prefix and sees through &&, ; and env, but not through bash -c or a full
# path. The deny list is therefore a first layer, and the hard rules it cannot
# express ride on the Phase 5 PreToolUse guard hook; README.md lists them. Off
# by default, this module sets no permissions on the settings.
{
  config,
  lib,
  ...
}:
let
  cfg = config.ravnix.antigravity;
  defaults = lib.importJSON ./permissions.json;
  home = config.home.homeDirectory;
  expand = lib.replaceStrings [ "\${HOME}" ] [ home ];
  withHome = rules: map expand rules;
in
{
  config = lib.mkIf cfg.enable {
    ravnix.antigravity.settings = {
      permissions = {
        allow = withHome defaults.allow ++ cfg.permissions.allow;
        ask = withHome defaults.ask ++ cfg.permissions.ask;
        deny = withHome defaults.deny ++ cfg.permissions.deny;
      };
    };
  };
}
