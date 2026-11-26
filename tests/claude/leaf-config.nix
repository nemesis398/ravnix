# The leaves' config files (modules/common/claude-leaf-config.nix): with
# galdr on, each enabled leaf gets ~/.config/<leaf>/config.json, and galdr
# ~/.config/galdr/config.json, from ravnix.claude.skillValues in the leaf's
# own shape. The evaluated home is checked here, the built files in the
# sandbox:
#   - journal, ai-memory and handoff read their file through their own
#     loader, skills/<leaf>/scripts/skill_values.py from the pinned input,
#     run with python3 -I: with every value set no Values line stops or
#     turns a step off, and each key the values hold has its line;
#   - a value set to null turns off only the step that key belongs to, in
#     the leaves that read it (the leaves' documented behavior), and the
#     home still builds;
#   - prose and galdr have no Python loader (prose is Odin, galdr's readers
#     are Bash and jq), so their files are checked with jq against the keys
#     and types their READMEs and src/settings.odin name;
#   - vault.commit is vault-commit on the laptop and the server shape;
#   - the status line is galdr's, through the marketplace link, and the
#     store marketplace holds the script it names;
#   - ravnix.claude.userInstructions links <configDir>/CLAUDE.md; null
#     declares no file there, so an existing one is left alone.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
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
  values = {
    user.name = "Alice";
    vault = {
      root = "/home/alice/Nextcloud/Notes";
      area = "AI";
      commit = "vault-commit";
      rule = "Delete a note only with the vault's own tool, never with rm.";
    };
    journal = {
      dailyNote = true;
      protectedSection = "## Logbook";
      languageRule = "English for everything.";
      proseCheck = "prose-check";
      check = "vault-check";
    };
    memory.domains.homelab = [
      "docker"
      "caddy"
    ];
    plane.mcpUrl = "https://plane.example.org/mcp";
    handoff = {
      assignee = "00000000-0000-0000-0000-000000000000";
      workspaces.home = {
        default = true;
        projects.NOTES = {
          id = "00000000-0000-0000-0000-000000000000";
          name = "Notes";
          dirs = [ "/home/alice/Notes" ];
        };
      };
    };
    prose = {
      languageRule = "English for everything.";
      ignoreWords = [ "Zettelkasten" ];
      languagetool = {
        backend = "premium";
        username = "alice@example.org";
        keyItem = "LanguageTool";
      };
    };
    web.searxngUrl = "https://search.example.org";
    nextcloud.root = "/home/alice/Nextcloud";
    netbird = {
      managementUrl = "https://netbird.example.org:443";
      whenDown = "While the mesh is down, the deploy server refuses every request.";
    };
    statusline = {
      quietHosts = [ "huginn" ];
      sshHosts.lab = "lab.example.org";
    };
    plans.dir = "/home/alice/Notes/plans";
  };
  # Two steps off: handoff's assignee, and the commit, which journal and
  # ai-memory both read. And two of prose's keys, which prose reads strictly
  # (src/settings.odin): its file leaves them out instead.
  nulled = lib.recursiveUpdate values {
    handoff.assignee = null;
    vault.commit = null;
    prose.languageRule = null;
    prose.languagetool.username = null;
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
        self.homeModules.claude-skills
      ]
      ++ modules;
    };
  galdrOn = extra: hm ([ { ravnix.claude.galdr.enable = true; } ] ++ extra);
  full = galdrOn [ { ravnix.claude.skillValues = values; } ];
  withNull = galdrOn [ { ravnix.claude.skillValues = nulled; } ];
  some = galdrOn [
    {
      ravnix.claude.skillValues = values;
      ravnix.claude.galdr.plugins = [
        "lead"
        "journal"
      ];
    }
  ];
  off = hm [ { ravnix.claude.skillValues = values; } ];
  # journal.proseCheck unset: with prose among the plugins the journal's
  # file names the marketplace's prose-check, without it the key stays out.
  noCheck = values // {
    journal = removeAttrs values.journal [ "proseCheck" ];
  };
  proseDefault = galdrOn [ { ravnix.claude.skillValues = noCheck; } ];
  noProse = galdrOn [
    {
      ravnix.claude.skillValues = noCheck;
      ravnix.claude.galdr.plugins = [ "journal" ];
    }
  ];
  instructions = pkgs.writeText "CLAUDE.md" "# Instructions\n";
  withInstructions = hm [ { ravnix.claude.userInstructions = instructions; } ];

  leaves = [
    "journal"
    "ai-memory"
    "handoff"
    "prose"
    "galdr"
  ];
  files = c: lib.filter (l: c.config.xdg.configFile ? "${l}/config.json") leaves;
  read = c: l: builtins.fromJSON c.config.xdg.configFile."${l}/config.json".text;
  claudeMd = c: c.config.home.file ? "/home/alice/.claude/CLAUDE.md";

  # The two shapes, as a private flake builds them, with galdr on.
  me = ../../templates/default/me.nix;
  username = (import me).ravnix.user.username;
  build =
    modules:
    (inputs.nixpkgs.lib.nixosSystem {
      modules = [
        me
        {
          nixpkgs.hostPlatform = system;
          system.stateVersion = "26.05";
          ravnix.claude.galdr.enable = true;
        }
      ]
      ++ modules;
    }).config.home-manager.users.${username};
  server = build [ self.nixosModules.server ];
  laptop = build [
    self.nixosModules.laptop
    self.nixosModules.hardware-ideapad-pro-5-16ahp9
  ];
  commitOf = home: leaf: (builtins.fromJSON home.xdg.configFile."${leaf}/config.json".text).vault.commit or null;
  hasPython = home: lib.any (p: lib.getName p == "python3") home.home.packages;
  hasHunspell = home: lib.any (p: lib.getName p == "hunspell-with-dicts") home.home.packages;

  checks = [
    {
      name = "with galdr on and every plugin, each leaf with values and galdr have a config file";
      ok = files full == leaves;
    }
    {
      name = "a leaf left out of ravnix.claude.galdr.plugins gets none";
      ok = files some == [ "journal" ];
    }
    {
      name = "with galdr off there is no leaf config and no status line";
      ok = files off == [ ] && !(off.config.programs.claude-code.settings ? statusLine);
    }
    {
      name = "journal's file is its own shape: user, vault and journal";
      ok = read full "journal" == { inherit (values) user vault journal; };
    }
    {
      name = "ai-memory's: user, vault and memory";
      ok = read full "ai-memory" == { inherit (values) user vault memory; };
    }
    {
      name = "handoff's: user, plane and handoff";
      ok = read full "handoff" == { inherit (values) user plane handoff; };
    }
    {
      name = "prose's is skillValues.prose, at the top";
      ok = read full "prose" == values.prose;
    }
    {
      name = "galdr's: web, nextcloud, vault, netbird, statusline and plans";
      ok =
        read full "galdr" == {
          inherit (values)
            web
            nextcloud
            vault
            netbird
            statusline
            plans
            ;
        };
    }
    {
      name = "a null value is written as null";
      ok = (read withNull "handoff").handoff.assignee == null;
    }
    {
      name = "prose's file leaves a null key out, at the top and further down";
      ok =
        read withNull "prose" == {
          inherit (values.prose) ignoreWords;
          languagetool = removeAttrs values.prose.languagetool [ "username" ];
        };
    }
    {
      name = "journal.proseCheck unset names the marketplace's prose-check while prose is on";
      ok =
        (read proseDefault "journal").journal.proseCheck or null
        == "/home/alice/.local/state/ravnix/galdr-marketplace/plugins/prose/skills/prose/bin/prose-check";
    }
    {
      name = "journal.proseCheck set is kept as it is";
      ok = (read full "journal").journal.proseCheck == "prose-check";
    }
    {
      name = "without prose among the plugins journal.proseCheck stays unset";
      ok = !((read noProse "journal").journal ? proseCheck);
    }
    {
      name = "with galdr on, Claude Code finds python3 on the laptop and the server shape";
      ok = hasPython full.config && hasPython laptop && hasPython server;
    }
    {
      name = "with galdr off no python3 is added for it";
      ok = !(hasPython off.config);
    }
    {
      # prose-check's spelling pass, when LanguageTool is off, runs
      # `hunspell -d en_US -a` from the PATH and skips without a word when
      # there is none.
      name = "with prose among the plugins, hunspell with en_US is on the PATH; without prose it is not";
      ok = hasHunspell full.config && hasHunspell laptop && hasHunspell server && !(hasHunspell noProse.config) && !(hasHunspell off.config);
    }
    {
      name = "vault.commit is vault-commit for the laptop and the server shape";
      ok = lib.all (f: commitOf f "journal" == "vault-commit" && commitOf f "ai-memory" == "vault-commit") [
        laptop
        server
      ];
    }
    {
      name = "the status line is galdr's statusline.sh, through the marketplace link";
      ok =
        full.config.programs.claude-code.settings.statusLine == {
          type = "command";
          command = "bash /home/alice/.local/state/ravnix/galdr-marketplace/plugins/galdr/statusline/statusline.sh";
          padding = 0;
          refreshInterval = 60;
        };
    }
    {
      name = "userInstructions links CLAUDE.md into the config directory";
      ok =
        claudeMd withInstructions
        && toString withInstructions.config.home.file."/home/alice/.claude/CLAUDE.md".source
          == toString instructions;
    }
    {
      name = "null declares no CLAUDE.md, so an existing one stays as it is";
      ok = !(claudeMd full) && full.config.ravnix.claude.userInstructions == null;
    }
  ];
  failed = lib.filter (c: !c.ok) checks;

  marketplace = self.packages.${system}.galdr-marketplace;
  fullFiles = full.config.home-files;
  nullFiles = withNull.config.home-files;
in
if failed != [ ] then
  throw "claude-leaf-config:\n${lib.concatMapStrings (c: "- ${c.name}\n") failed}"
else
  pkgs.runCommand "claude-leaf-config"
    {
      nativeBuildInputs = [
        pkgs.python3
        pkgs.jq
        pkgs.gnugrep
      ];
      journal = "${inputs.galdr-journal}/skills/journal/scripts";
      aiMemory = "${inputs.galdr-ai-memory}/skills/ai-memory/scripts";
      handoff = "${inputs.galdr-handoff}/skills/handoff/scripts";
    }
    ''
      set +e
      status=0
      check() { if [ "$2" = 0 ]; then echo "ok: $1"; else echo "FAIL: $1"; status=1; fi; }
      # journal looks prose's checker up on the PATH.
      mkdir -p stub && printf '#!/bin/sh\n' > stub/prose-check && chmod +x stub/prose-check
      export PATH=$PWD/stub:$PATH HOME=$TMPDIR/home

      # values <files> <leaf> <variable> <scripts>: the leaf's Values block,
      # rendered by its own loader from the file the home installs.
      values() {
        env "$3=$1/.config/$2/config.json" python3 -I -B -c '
      import sys
      sys.path.insert(0, sys.argv[1])
      import skill_values
      sys.stdout.write(skill_values.render())
      ' "$4"
      }
      for files in ${fullFiles} ${nullFiles}; do
        values "$files" journal JOURNAL_CONFIG "$journal" > "$(basename "$files")-journal"
        values "$files" ai-memory AI_MEMORY_CONFIG "$aiMemory" > "$(basename "$files")-ai-memory"
        values "$files" handoff HANDOFF_CONFIG "$handoff" > "$(basename "$files")-handoff"
      done
      f=$(basename ${fullFiles}) n=$(basename ${nullFiles})

      # has <block> <key>...: a Values line for each key.
      has() { local b=$1 k; shift; for k; do grep -q "^- \`$k\`: " "$b" || { echo "  no line for $k in $b"; return 1; }; done; }
      for leaf in journal ai-memory handoff; do
        ! grep -q 'Stop\|is off' "$f-$leaf"
        check "$leaf: with every value set nothing stops and no step is off" $?
      done
      has "$f-journal" user.name vault.root vault.area journal.protectedSection journal.languageRule journal.proseCheck vault.commit journal.check
      check "journal: a line for each key the values hold" $?
      has "$f-ai-memory" user.name vault.root vault.commit vault.area
      check "ai-memory: a line for each key the values hold" $?
      has "$f-handoff" user.name handoff.workspaces handoff.assignee
      check "handoff: a line for each key the values hold" $?

      [ "$(grep -c 'is off' "$n-handoff")" = 1 ] && grep -q '^\*\*Step assign is off\*\* until `handoff.assignee`' "$n-handoff" && ! grep -q Stop "$n-handoff"
      check "handoff.assignee null turns off handoff's assign step, and only that" $?
      [ "$(grep -c 'is off' "$n-journal")" = 1 ] && grep -q '^\*\*Step commit is off\*\* until `vault.commit`' "$n-journal" && ! grep -q Stop "$n-journal"
      check "vault.commit null turns off journal's commit step, and only that" $?
      [ "$(grep -c 'is off' "$n-ai-memory")" = 1 ] && grep -q '^\*\*Step Commit is off\*\* until `vault.commit`' "$n-ai-memory" && ! grep -q Stop "$n-ai-memory"
      check "and ai-memory's, and only that" $?

      # prose: the keys src/settings.odin reads, each of its type.
      jq -e '
        (keys - ["languageRule", "ignoreWords", "languagetool"] == [])
        and (.languageRule | type == "string")
        and (.ignoreWords | type == "array" and all(type == "string"))
        and (.languagetool | keys - ["backend", "server", "username", "keyItem"] == [])
        and (.languagetool.backend | IN("none", "public", "premium", "server"))
      ' ${fullFiles}/.config/prose/config.json >/dev/null
      check "prose: only the keys prose knows, each of its type" $?

      # galdr: the keys of its README's table, each of its type.
      jq -e '
        (keys - ["web", "nextcloud", "vault", "netbird", "statusline", "plans"] == [])
        and (.web.searxngUrl | type == "string")
        and (.nextcloud.root | type == "string")
        and (.vault.root | startswith($root)) and (.vault.rule | type == "string")
        and (.netbird.managementUrl | type == "string") and (.netbird.whenDown | type == "string")
        and (.statusline.quietHosts | type == "array" and all(type == "string"))
        and (.statusline.sshHosts | type == "object")
        and (.plans.dir | startswith("/"))
      ' --arg root /home/alice/Nextcloud/ ${fullFiles}/.config/galdr/config.json >/dev/null
      check "galdr: the keys its hooks and status line read, each of its type" $?

      [ -f ${marketplace}/plugins/galdr/statusline/statusline.sh ]
      check "the store marketplace holds the status line the settings name" $?

      [ "$status" = 0 ] && touch "$out"
    ''
