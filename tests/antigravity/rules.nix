# The Antigravity rules and skills (modules/common/antigravity/rules.nix):
# ~/.gemini/GEMINI.md is ravnix's preamble followed by Claude's user
# instructions, and ravnix's rendered skills (claude-skills.nix, the laptop
# skill) are linked under ~/.gemini/config/skills/NAME. An explicit
# ravnix.antigravity.userInstructions replaces the default; a string is
# written as it is, a path is linked; null declares no GEMINI.md. With the
# module off neither GEMINI.md nor a skill is declared under ~/.gemini. The
# preamble names the Claude Code tools and the Antigravity names they map to,
# and has no em dash.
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
  hm =
    modules:
    inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      modules = [
        self.homeModules.options
        ../../templates/default/me.nix
        user
        { warnings = lib.mkForce [ ]; }
      ]
      ++ modules;
    };

  gemini = "/home/alice/.gemini";
  geminiMdPath = "${gemini}/GEMINI.md";
  skillsAt = "${gemini}/config/skills";
  instructions = pkgs.writeText "claude-instructions.md" "X";
  preambleText = builtins.readFile ../../modules/common/antigravity/preamble.md;
  preambleFirstLine = builtins.head (lib.splitString "\n" preambleText);

  enabled = extra: hm [
    self.homeModules.antigravity
    { ravnix.antigravity.enable = true; }
    extra
  ];
  fileAt = config: path: if lib.hasAttr path config.home.file then config.home.file.${path} else null;

  withClaude = enabled { ravnix.claude.userInstructions = instructions; };
  withClaudeConfig = withClaude.config;
  withClaudeMd = fileAt withClaudeConfig geminiMdPath;

  plain = enabled { };
  plainMd = fileAt plain.config geminiMdPath;

  overriddenString = enabled { ravnix.antigravity.userInstructions = "X"; };
  overriddenStringMd = fileAt overriddenString.config geminiMdPath;

  overriddenPath = enabled { ravnix.antigravity.userInstructions = instructions; };
  overriddenPathMd = fileAt overriddenPath.config geminiMdPath;

  off = hm [ self.homeModules.antigravity ];

  # home-manager's `target` is home-relative (".gemini/GEMINI.md").
  isGeminiTarget = f: lib.hasPrefix ".gemini/" (f.target or "");
  anyGemini = config: lib.any isGeminiTarget (lib.attrValues config.home.file);

  skillLib = import ../../lib/claude-skills.nix { inherit lib; };
  skillNames = skillLib.names ../../claude/skills;
  linkedSkills =
    config: lib.filter (p: lib.hasPrefix "${skillsAt}/" p) (lib.attrNames config.home.file);

  checks = [
    {
      name = "the default GEMINI.md starts with the preamble's first line and ends with the Claude instructions";
      ok =
        withClaudeMd != null
        && lib.hasPrefix preambleFirstLine withClaudeMd.text
        && lib.hasSuffix "X" withClaudeMd.text;
    }
    {
      name = "the default GEMINI.md is the preamble, a blank line, and the Claude instructions as text";
      ok =
        withClaudeMd != null
        && withClaudeMd.text == lib.removeSuffix "\n" preambleText + "\n\n" + "X";
    }
    {
      name = "without Claude user instructions, GEMINI.md is the preamble alone";
      ok = plainMd != null && plainMd.text == preambleText;
    }
    {
      name = "a string userInstructions is written as it is, without the preamble";
      ok =
        overriddenStringMd != null
        && overriddenStringMd.text == "X"
        && !(lib.hasPrefix preambleFirstLine overriddenStringMd.text);
    }
    {
      name = "a path userInstructions is linked, not copied";
      ok =
        overriddenPathMd != null
        && toString overriddenPathMd.source == toString instructions;
    }
    {
      name = "ravnix's rendered skills are linked under ~/.gemini/config/skills/NAME";
      ok =
        linkedSkills withClaudeConfig == map (n: "${skillsAt}/${n}") skillNames
        && lib.elem "${skillsAt}/laptop" (linkedSkills withClaudeConfig)
        && lib.all (
          n:
          lib.hasPrefix "/nix/store/"
            (toString withClaudeConfig.home.file."${skillsAt}/${n}".source)
        ) skillNames;
    }
    {
      name = "disabled, neither GEMINI.md nor a skill is declared under ~/.gemini";
      ok =
        !(lib.hasAttr geminiMdPath off.config.home.file)
        && linkedSkills off.config == [ ]
        && !(anyGemini off.config);
    }
    {
      name = "the ~/.gemini predicate finds GEMINI.md and a skill on an enabled home";
      ok =
        anyGemini withClaudeConfig
        && lib.any (f: (f.target or "") == ".gemini/GEMINI.md") (lib.attrValues withClaudeConfig.home.file)
        && lib.any (f: lib.hasPrefix ".gemini/config/skills/" (f.target or "")) (
          lib.attrValues withClaudeConfig.home.file
        );
    }
    {
      name = "the preamble names the tool mappings and the Antigravity replacements";
      ok = lib.all (text: lib.hasInfix text preambleText) [
        "run_command"
        "read_file"
        "edit_file"
        "write_file"
        "search_web"
        "call_mcp_tool"
        "ask_question"
        "invoke_subagent"
        "flash_lite"
        "flash"
        "pro"
        "CLAUDE.md"
        "AGENTS.md"
      ];
    }
    {
      name = "the preamble has no em dash";
      ok = !(lib.hasInfix "—" preambleText);
    }
  ];
  failures = lib.filter (c: !c.ok) checks;
in
if failures != [ ] then
  throw "antigravity-rules:\n${lib.concatMapStrings (c: "- ${c.name}\n") failures}"
else
  pkgs.runCommand "antigravity-rules" { } ''
    printf '%s\n' ${lib.escapeShellArgs (map (c: "  ok   ${c.name}") checks)}
    touch "$out"
  ''
