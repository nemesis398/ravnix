# Antigravity's rules and skills: ~/.gemini/GEMINI.md and
# ~/.gemini/config/skills/NAME. The file is ravnix's preamble, which maps
# Claude Code's tool names onto Antigravity's, followed by the user's Claude
# instructions verbatim (ravnix.claude.userInstructions, as text); an
# explicit ravnix.antigravity.userInstructions replaces that default whole.
# A Nix path is linked as it is, a string is written as text, and null
# declares no GEMINI.md. ravnix's own rendered skills (claude-skills.nix, the
# laptop skill) are linked under Antigravity's global skills directory, each
# with the skill values rendered in. The private flake's own Claude skills
# stay Claude-only. Off: nothing under ~/.gemini is declared.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.ravnix.antigravity;
  geminiDir = "${config.home.homeDirectory}/.gemini";
  geminiMdPath = "${geminiDir}/GEMINI.md";
  skillsAt = "${geminiDir}/config/skills";

  preamble = builtins.readFile ./preamble.md;
  claudeInstructions = config.ravnix.claude.userInstructions;
  defaultInstructions =
    if claudeInstructions == null then
      preamble
    else
      lib.removeSuffix "\n" preamble + "\n\n" + builtins.readFile (toString claudeInstructions);

  skillLib = import ../../../lib/claude-skills.nix { inherit lib; };
  rendered = skillLib.render {
    inherit pkgs;
    src = ../../../claude/skills;
    values = config.ravnix.claude.skillValues;
    skillsDir = skillsAt;
  };
in
{
  imports = [ ../../options/claude.nix ];

  config = lib.mkMerge [
    {
      # Priority 900: me.nix sets this option to mkDefault null (priority
      # 1000), which must fall through to this default; a plain value of the
      # user's (priority 100) still replaces it.
      ravnix.antigravity.userInstructions = lib.mkOverride 900 defaultInstructions;
    }

    (lib.mkIf cfg.enable {
      home.file =
        lib.optionalAttrs (cfg.userInstructions != null) {
          ${geminiMdPath} =
            if builtins.isString cfg.userInstructions then
              { text = cfg.userInstructions; }
            else
              { source = cfg.userInstructions; };
        }
        // lib.listToAttrs (
          map (name: lib.nameValuePair "${skillsAt}/${name}" { source = "${rendered}/${name}"; }) rendered.names
        );
    })
  ];
}
