# ravnix's own skills as a home has them (claude/skills/README.md): rendered
# with the skill values by lib/claude-skills.nix, linked at
# ~/.claude/skills/NAME, a skill of the user's own beside them, one replaced
# and one left out. The skills from an earlier setup are galdr's now
# (tests/claude/leaf-config.nix checks their config files). The evaluated
# home is checked here, the rendered trees in the sandbox: no placeholder
# left with every value set, a stop line for each key that is not,
# frontmatter that still parses as YAML, and the laptop skill's guard.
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
  full = {
    user.name = "Alice";
    laptop = {
      model = "Example Book 14, one GPU";
      checkout = "/home/alice/Git/ravnix";
      privateFlake = "/home/alice/Git/private";
      # Two lines, and a placeholder that must stay as it is.
      note = "/home/alice/Notes/Laptop.md\n{{user.name}} literal";
      # Not huginn, so the guard is seen to compare with the value.
      hostName = "corvid";
    };
  };
  hm =
    modules:
    inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      modules = [
        self.homeModules.claude-skills
        user
      ]
      ++ modules;
    };
  withValues = values: (hm [ { ravnix.claude.skillValues = values; } ]).config;
  fullHome = withValues full;
  emptyHome = withValues { };
  custom =
    (hm [
      {
        ravnix.claude.skillValues = full;
        ravnix.claude.skills.own-skill = ./fixtures/own-skill;
      }
    ]).config;
  replaced = (hm [ { ravnix.claude.skills.laptop = ./fixtures/own-skill; } ]).config;
  leftOut = (hm [ { ravnix.claude.skills.laptop = null; } ]).config;
  # As the NixOS module forwards a definition of the private flake's
  # (modules/common/nixos.nix): at lib.mkDefault, the whole set at once.
  forwarded =
    (hm [
      {
        ravnix.claude.skillValues = full;
        ravnix.claude.skills = lib.mkDefault { own-skill = ./fixtures/own-skill; };
      }
    ]).config;
  overrides = {
    json-canvas = "off";
    tutor = "user-invocable-only";
    handoff = "name-only";
    prose = "on";
  };
  withOverrides = (hm [ { ravnix.claude.skillOverrides = overrides; } ]).config;
  # As NixOS forwards it, at lib.mkDefault.
  forwardedOverrides = (hm [ { ravnix.claude.skillOverrides = lib.mkDefault overrides; } ]).config;
  rejects =
    value:
    !(builtins.tryEval (
      builtins.deepSeq (hm [ { ravnix.claude.skillOverrides.x = value; } ])
        .config.programs.claude-code.settings.skillOverrides
        null
    )).success;
  skillLib = import ../../lib/claude-skills.nix { inherit lib; };
  names = skillLib.names ../../claude/skills;
  expected = [ "laptop" ];
  skillsAt = "/home/alice/.claude/skills";
  linked = config: lib.filter (p: lib.hasPrefix "${skillsAt}/" p) (lib.attrNames config.home.file);
  sourceOf = config: name: toString config.home.file."${skillsAt}/${name}".source;
  rendered = config: lib.head (lib.splitString "/" (lib.removePrefix "/nix/store/" (sourceOf config "laptop")));

  render =
    values:
    skillLib.render {
      inherit pkgs values;
      src = ../../claude/skills;
      skillsDir = skillsAt;
    };
  text =
    values: t:
    (skillLib.renderText {
      inherit values;
      internal = { };
    } t).text;
  missing =
    values: t:
    (skillLib.renderText {
      inherit values;
      internal = { };
    } t).missing;
  frontText =
    values: t:
    (skillLib.renderText {
      inherit values;
      internal = { };
      inFrontmatter = true;
    } t).text;

  checks = [
    {
      name = "claude/skills holds ravnix's own skill, laptop, and no other";
      ok = names == expected;
    }
    {
      name = "every skill is linked at ~/.claude/skills/NAME, from one rendered tree";
      ok =
        lib.sort lib.lessThan (linked fullHome) == map (n: "${skillsAt}/${n}") expected
        && lib.all (n: sourceOf fullHome n == "/nix/store/${rendered fullHome}/${n}") expected;
    }
    {
      name = "with every value set no skill misses one";
      ok = lib.all (m: m == [ ]) (lib.attrValues (render full).passthru.missing);
    }
    {
      name = "without values the laptop skill names the keys it misses";
      ok = (render { }).passthru.missing == {
        laptop = [
          "user.name"
          "laptop.model"
          "laptop.checkout"
          "laptop.privateFlake"
          "laptop.note"
          "laptop.hostName"
        ];
      };
    }
    {
      name = "a value goes in once: a placeholder inside it stays literal";
      ok = text { a = "{{b}}"; b = "no"; } "x {{a}} y" == "x {{b}} y";
    }
    {
      name = "a number is a value, a blank string, a list and a set are not";
      ok =
        text { n = 3; } "{{n}}" == "3"
        && missing { s = "  "; } "{{s}}" == [ "s" ]
        && missing { l = [ "x" ]; } "{{l}}" == [ "l" ]
        && missing { a.b = "c"; } "{{a}}" == [ "a" ]
        && text { } "{{a.b}}" == "`a.b`";
    }
    {
      name = "in the frontmatter a value's line breaks run together";
      ok = frontText { v = "one\n  two\n"; } "d: {{v}}" == "d: one   two";
    }
    {
      name = "text that only looks like a placeholder stays as it is";
      ok = text { } "{{ spaced }} {single} {{}} {{a b}}" == "{{ spaced }} {single} {{}} {{a b}}";
    }
    {
      name = "a ravnix.* name ravnix does not know fails the build";
      ok = !(builtins.tryEval (builtins.deepSeq (text { } "{{ravnix.nothing}}") true)).success;
    }
    {
      name = "without values the skill is still there (it says what to set)";
      ok = linked emptyHome == [ "${skillsAt}/laptop" ];
    }
    {
      name = "a skill of the user's own is linked as it is, beside ravnix's";
      ok =
        sourceOf custom "own-skill" == toString ./fixtures/own-skill
        && lib.hasPrefix "/nix/store/" (sourceOf custom "laptop");
    }
    {
      name = "a skill of the user's own replaces ravnix's of that name";
      ok = sourceOf replaced "laptop" == toString ./fixtures/own-skill;
    }
    {
      name = "a skill left out is not linked";
      ok = linked leftOut == [ ];
    }
    {
      name = "a definition at lib.mkDefault, as NixOS forwards it, adds to ravnix's skills";
      ok =
        sourceOf forwarded "own-skill" == toString ./fixtures/own-skill
        && lib.all (n: lib.elem "${skillsAt}/${n}" (linked forwarded)) expected;
    }
    {
      name = "skillOverrides go into the settings as Claude Code's skillOverrides, by name";
      ok =
        withOverrides.programs.claude-code.settings.skillOverrides == overrides
        && forwardedOverrides.programs.claude-code.settings.skillOverrides == overrides;
    }
    {
      name = "without skillOverrides the settings have no skillOverrides key";
      ok = !(fullHome.programs.claude-code.settings ? skillOverrides);
    }
    {
      name = "a skillOverrides value Claude Code does not know is refused";
      ok = rejects "disabled" && rejects "Off" && rejects true && rejects "";
    }
    {
      name = "with Claude Code off no skill is linked";
      ok = linked (hm [ { programs.claude-code.enable = false; } ]).config == [ ];
    }
  ];
  failed = lib.filter (c: !c.ok) checks;

  fullTree = render full;
  emptyTree = render { };
  yaml = pkgs.python3.withPackages (ps: [ ps.pyyaml ]);
in
if failed != [ ] then
  throw "claude-skills-render:\n${lib.concatMapStrings (c: "- ${c.name}\n") failed}"
else
  pkgs.runCommand "claude-skills-render"
    {
      nativeBuildInputs = [
        yaml
        pkgs.ripgrep
        pkgs.git
      ];
    }
    ''
      status=0
      check() { if [ "$2" = 0 ]; then echo "ok: $1"; else echo "FAIL: $1"; status=1; fi; }
      cd ${fullTree}

      ! rg -n --glob '*.md' '[{][{][A-Za-z0-9_.-]+[}][}]' . | rg -v 'laptop/SKILL.md:.*[{][{]user.name[}][}] literal'
      check "with every value set no placeholder is left, but the one inside a value" $?
      ! rg -l 'this skill is not set up' .
      check "and no skill tells to stop" $?
      rg -q 'Alice' laptop/SKILL.md
      check "the user's name is in the laptop skill" $?
      [ ! -e README.md ]
      check "the README of claude/skills is no skill and is not installed" $?

      python3 - <<'PY' || status=1
      import pathlib, sys, yaml
      bad = 0
      for tree in ("${fullTree}", "${emptyTree}"):
          for skill in sorted(pathlib.Path(tree).iterdir()):
              text = (skill / "SKILL.md").read_text(encoding="utf-8")
              front = text.split("\n---\n", 1)[0].removeprefix("---\n")
              meta = yaml.safe_load(front)
              desc = meta.get("description", "")
              ok = meta.get("name") == skill.name and isinstance(desc, str) and 0 < len(desc) <= 1024
              print(("ok" if ok else "FAIL") + f": {tree[-40:]} {skill.name}: the frontmatter parses, {len(desc)} characters of description")
              bad += not ok
      sys.exit(1 if bad else 0)
      PY

      rg -q 'set `user.name` in your ravnix skill values' ${emptyTree}/laptop/SKILL.md
      check "without values the laptop skill says to set user.name" $?
      # In awk alone: `| head | rg -q` ends the pipe early, and under
      # pipefail the writer's SIGPIPE (141) stops the whole check.
      awk '/^---$/ { n++; next } n == 2 && ++k <= 3 && /Stop: this skill is not set up/ { f = 1 } END { exit !f }' ${emptyTree}/laptop/SKILL.md
      check "the stop notice is right below the frontmatter" $?

      # The laptop skill's build-and-switch block, as an agent would run it,
      # with nix, sudo and hostname stubbed: on a host other than the
      # configured laptop.hostName (here corvid, even on one called huginn)
      # it stops before sudo, and on corvid it switches.
      work=$TMPDIR/laptop; mkdir -p "$work/stub" "$work/checkout"
      for c in nix sudo; do
        printf '#!/bin/sh\necho "%s $*" >> %s\n' "$c" "$work/calls" > "$work/stub/$c"
      done
      printf '#!/bin/sh\necho "$FAKE_HOST"\n' > "$work/stub/hostname"
      chmod +x "$work"/stub/*
      block=$(awk '/^[*][*]Changing the desktop[*][*]/ { f = 1 } f && /^```bash$/ { b = 1; next } b && /^```$/ { exit } b' ${fullTree}/laptop/SKILL.md)
      block=''${block//\/home\/alice\/Git\/ravnix/$work\/checkout}
      for other in muninn huginn; do
        rm -f "$work/calls"
        FAKE_HOST=$other PATH=$work/stub:$PATH ${pkgs.bash}/bin/bash -c "$block" >/dev/null 2>&1 && rc=0 || rc=$?
        [ "$rc" != 0 ] && ! grep -q '^sudo' "$work/calls" 2>/dev/null
        check "on $other, not the configured laptop, the switch step stops before sudo" $?
      done
      rm -f "$work/calls"
      FAKE_HOST=corvid PATH=$work/stub:$PATH ${pkgs.bash}/bin/bash -c "$block" >/dev/null 2>&1 && rc=0 || rc=$?
      [ "$rc" = 0 ] && grep -qx 'sudo nixos-rebuild switch --flake /home/alice/Git/private#huginn --override-input ravnix git+file:.' "$work/calls"
      check "on the configured laptop the switch step switches" $?
      awk '/^## Start here/,/^## Which/' ${fullTree}/laptop/SKILL.md | rg -q 'hostname' && rc=0 || rc=$?
      check "the laptop skill's first steps check the host" $rc

      [ "$status" = 0 ] || exit 1
      touch "$out"
    ''
