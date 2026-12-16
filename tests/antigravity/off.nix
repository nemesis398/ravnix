# The Antigravity module off: with ravnix.antigravity.enable false (its
# default, and what the template sets) nothing under ~/.gemini is declared
# in home.file, no package is installed and no variable is set, while the
# activation steps stay in place, so a switch from on to off still runs the
# cleanup of what ravnix wrote to settings.json and of any files of the
# other ravnix modules of Antigravity.
{
  self,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  user = {
    home = {
      username = "alice";
      homeDirectory = "/home/alice";
      stateVersion = "26.05";
    };
  };
  hmWith =
    base: modules:
    inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      modules = base ++ modules;
    };
  hm = hmWith [
    self.homeModules.options
    ../../templates/default/me.nix
    user
    { warnings = lib.mkForce [ ]; }
  ];
  evaluates = home: (builtins.tryEval (builtins.deepSeq home.config.home.username true)).success;

  off = hm [ self.homeModules.antigravity ];
  on = hm [
    self.homeModules.antigravity
    { ravnix.antigravity.enable = true; }
  ];
  config = off.config;
  # home-manager's `target` is home-relative (".gemini/GEMINI.md").
  isGemini = f: lib.hasPrefix ".gemini/" (f.target or "");
  anyGemini = home: lib.any isGemini (lib.attrValues home.config.home.file);
  noGemini = !(anyGemini off);

  checks = [
    {
      name = "the module is off by default and evaluates";
      ok = evaluates off && config.ravnix.antigravity.enable == false;
    }
    {
      name = "no file under ~/.gemini is in home.file";
      ok = noGemini;
    }
    {
      name = "the ~/.gemini predicate finds the files on an enabled home";
      ok =
        anyGemini on
        && lib.any (f: (f.target or "") == ".gemini/GEMINI.md") (lib.attrValues on.config.home.file);
    }
    {
      name = "the activation steps stay, so a switch from on to off cleans up";
      ok =
        config.home.activation ? ravnixAntigravitySettings
        && config.home.activation ? ravnixAntigravityDir;
    }
    {
      name = "no package is installed and the auto-updater variable is not set";
      ok =
        !(lib.any (p: (p.pname or "") == "antigravity-cli" || (p.name or "") == "antigravity-cli") config.home.packages)
        && !(config.home.sessionVariables ? AGY_CLI_DISABLE_AUTO_UPDATE)
        && !(config.systemd.user.sessionVariables ? AGY_CLI_DISABLE_AUTO_UPDATE);
    }
    {
      name = "the settings cleanup step runs when disabled";
      ok =
        lib.hasInfix "antigravity-cli/settings.json" (config.home.activation.ravnixAntigravitySettings.data or "")
        && lib.hasInfix "ravnix-antigravity-settings" (config.home.activation.ravnixAntigravitySettings.data or "");
    }
  ];
  failures = lib.filter (c: !c.ok) checks;
in
if failures != [ ] then
  throw "antigravity-off:\n${lib.concatMapStrings (c: "- ${c.name}\n") failures}"
else
  pkgs.runCommand "antigravity-off" { } ''
    printf '%s\n' ${lib.escapeShellArgs (map (c: "  ok   ${c.name}") checks)}
    touch "$out"
  ''
