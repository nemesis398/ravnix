# The Antigravity MCP module (modules/common/antigravity/mcp.nix): the
# defaults translate ravnix.claude.mcpServers and
# ravnix.claude.projectMcpServers into Antigravity's mcp_config.json shape,
# replace the bridge's bare command with its store path, prefix the project
# servers' names so they differ from the global ones, and an activation step
# merges them into ~/.gemini/config/mcp_config.json (and each project's
# .agents/mcp_config.json) through claude/settings/sync-mcp.sh. The user's own
# servers and keys survive every switch; a server ravnix put in and no longer
# declares goes, and so does every one of them when ravnix.antigravity.enable
# is false. Project configs are excluded from git locally, once, in
# .git/info/exclude. A token never reaches the JSON: an HTTP server whose
# Authorization is "Bearer ${NAME}" becomes ravnix-mcp-bridge by store path.
#
# The servers are made up: mcp.example.test is reserved for documentation,
# and so are the variables.
{
  self,
  inputs,
  pkgs,
  lib,
  system,
  ...
}:
let
  # The values options/default.nix requires; the template's own antigravity
  # block is tried once on its own (templateHome).
  template = import ../../templates/default/me.nix;
  base = {
    home = {
      username = "alice";
      homeDirectory = "/home/alice";
      stateVersion = "26.05";
    };
    ravnix = {
      backup.retentionFile = ../../templates/default/backups.toml;
      laptop.diskModel = "Example SSD 1TB";
      laptop.diskSerial = "EXAMPLE0SERIAL";
      matrix.homeserver = "https://matrix.example.org";
      secrets.rbwBaseUrl = "https://vault.example.org";
      secrets.rbwEmail = "alice@example.org";
      server.netbirdAddress = "198.51.100.20";
      server.sshTarget = "alice@192.0.2.20";
      user = {
        email = "alice@example.org";
        githubUser = "alice-example";
        name = "Alice Example";
        signingKey = template.ravnix.user.signingKey;
        username = "alice";
      };
      vpn.netbird.managementUrl = "https://netbird.example.org";
    };
  };
  hmWith =
    modules:
    inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      modules = [
        self.homeModules.options
        base
        { warnings = lib.mkForce [ ]; }
      ]
      ++ modules;
    };
  evaluates = home: (builtins.tryEval (builtins.deepSeq home.config.home.username true)).success;

  bridge = lib.getExe self.packages.${system}.ravnix-mcp-bridge;

  servers = {
    scrapling = {
      type = "http";
      url = "https://mcp.example.test/mcp";
      headers.Authorization = "Bearer \${SCRAPLING_TOKEN}";
    };
    context7 = {
      type = "http";
      url = "https://mcp.example.test/context7";
    };
    deploy = {
      type = "stdio";
      command = "example-mcp";
      args = [
        "--flag"
        "x y"
      ];
    };
  };
  expectedGlobal = {
    scrapling = {
      command = bridge;
      args = [
        "--token-var"
        "SCRAPLING_TOKEN"
        "--url"
        "https://mcp.example.test/mcp"
      ];
      env = { };
    };
    context7 = {
      serverUrl = "https://mcp.example.test/context7";
      headers = { };
    };
    deploy = {
      command = "example-mcp";
      args = [
        "--flag"
        "x y"
      ];
      env = { };
    };
  };

  projectDir = "/home/alice/src/shop";
  projectServers.${projectDir} = {
    deploy = {
      type = "http";
      url = "https://deploy.example.test/mcp";
      headers.Authorization = "Bearer \${DEPLOY_TOKEN}";
    };
    local = {
      type = "stdio";
      command = "project-mcp";
    };
  };
  expectedProjects.${projectDir} = {
    project-deploy = {
      command = bridge;
      args = [
        "--token-var"
        "DEPLOY_TOKEN"
        "--url"
        "https://deploy.example.test/mcp"
      ];
      env = { };
    };
    project-local = {
      command = "project-mcp";
      args = [ ];
      env = { };
    };
  };

  home = hmWith [
    self.homeModules.antigravity
    {
      ravnix.antigravity.enable = true;
      ravnix.claude.mcpServers = servers;
    }
  ];
  # The template's own antigravity block, as a new user copies it, must not
  # shadow the translation default (a plain `mcpServers = { }` would).
  templateHome = hmWith [
    self.homeModules.antigravity
    { ravnix.antigravity = template.ravnix.antigravity; }
    {
      ravnix.antigravity.enable = true;
      ravnix.claude.mcpServers = servers;
    }
  ];
  projectsHome = hmWith [
    self.homeModules.antigravity
    {
      ravnix.antigravity.enable = true;
      ravnix.claude.mcpServers = servers;
      ravnix.claude.projectMcpServers = projectServers;
    }
  ];
  overrideHome = hmWith [
    self.homeModules.antigravity
    {
      ravnix.antigravity.enable = true;
      ravnix.claude.mcpServers = servers;
      ravnix.antigravity.mcpServers = {
        custom = {
          serverUrl = "https://custom.example.test/mcp";
          headers = { };
        };
      };
    }
  ];
  overrideProjects = hmWith [
    self.homeModules.antigravity
    {
      ravnix.antigravity.enable = true;
      ravnix.claude.projectMcpServers = projectServers;
      ravnix.antigravity.projectMcpServers.${projectDir}.own = {
        serverUrl = "https://own.example.test/mcp";
        headers = { };
      };
    }
  ];
  off = hmWith [
    self.homeModules.antigravity
    { ravnix.claude.mcpServers = servers; }
  ];
  # The agent's rbw: with programs.rbw on, the bridge runs that package's rbw,
  # because an rbw client of another version stops the agent it meets.
  rbwStandIn = pkgs.writeShellScriptBin "rbw" "exit 0";
  rbwHome = hmWith [
    self.homeModules.antigravity
    {
      ravnix.antigravity.enable = true;
      ravnix.claude.mcpServers = servers;
      programs.rbw.enable = true;
      programs.rbw.package = rbwStandIn;
    }
  ];
  rbwBridge = rbwHome.config.ravnix.antigravity.mcpServers.scrapling.command;
  # A server the user writes with the bare bridge command gets the store path
  # too, in the JSON the activation hands the sync.
  userBridgeHome = hmWith [
    self.homeModules.antigravity
    {
      ravnix.antigravity.enable = true;
      ravnix.antigravity.mcpServers = lib.mkDefault {
        mine = {
          command = "ravnix-mcp-bridge";
          args = [
            "--token-var"
            "MINE_TOKEN"
            "--url"
            "https://mine.example.test/mcp"
          ];
          env = { };
        };
      };
      ravnix.antigravity.projectMcpServers = lib.mkDefault {
        ${projectDir}.minep = {
          command = "ravnix-mcp-bridge";
          args = [ ];
          env = { };
        };
      };
    }
  ];
  userBridgeActivation = userBridgeHome.activationPackage;
  badServer = hmWith [
    self.homeModules.antigravity
    {
      ravnix.claude.mcpServers.leaky = {
        type = "http";
        url = "https://mcp.example.test/mcp";
        headers = {
          Authorization = "Bearer \${A}";
          x-other = "\${OTHER}";
        };
      };
    }
  ];
  badProjectDir = hmWith [
    self.homeModules.antigravity
    { ravnix.antigravity.projectMcpServers."relative/path".x = { type = "stdio"; command = "example-mcp"; }; }
  ];

  step = home.config.home.activation.ravnixAntigravityMcp or {
    after = [ ];
    data = "";
  };
  offStep = off.config.home.activation.ravnixAntigravityMcp or {
    after = [ ];
    data = "";
  };
  translated = home.config.ravnix.antigravity.mcpServers;
  translatedProjects = projectsHome.config.ravnix.antigravity.projectMcpServers;

  checks = [
    {
      name = "the template's antigravity block keeps the translation of Claude's servers";
      ok =
        evaluates templateHome
        && lib.attrNames templateHome.config.ravnix.antigravity.mcpServers == lib.attrNames expectedGlobal;
    }
    {
      name = "the module evaluates and translates Claude's global servers into Antigravity's shape";
      ok = evaluates home && translated == expectedGlobal;
    }
    {
      name = "with programs.rbw on, the bridge is built with programs.rbw.package, not its default rbw";
      ok = rbwBridge != bridge && lib.hasPrefix "${builtins.storeDir}/" rbwBridge;
    }
    {
      name = "a bridged global server runs the bridge by its store path, never the bare command";
      ok =
        translated.scrapling.command == bridge
        && translated.scrapling.command != "ravnix-mcp-bridge"
        && lib.hasPrefix "${builtins.storeDir}/" translated.scrapling.command
        && translated.scrapling.args == [
          "--token-var"
          "SCRAPLING_TOKEN"
          "--url"
          "https://mcp.example.test/mcp"
        ]
        && translated.scrapling.env == { };
    }
    {
      name = "no Bearer header reaches the JSON, and the bridged server has only the variable name";
      ok =
        !(lib.hasInfix "Bearer" (builtins.toJSON translated))
        && !(lib.hasInfix "Bearer" (builtins.toJSON translatedProjects));
    }
    {
      name = "the project servers are translated with the project- prefix, and differ from the global names";
      ok =
        evaluates projectsHome
        && translatedProjects == expectedProjects
        && translated ? deploy
        && translatedProjects.${projectDir} ? project-deploy
        && !(translatedProjects.${projectDir} ? deploy);
    }
    {
      name = "a project server with another reference is refused at evaluation";
      ok = !(builtins.tryEval (builtins.deepSeq badServer.config.ravnix.antigravity.mcpServers true)).success;
    }
    {
      name = "a project directory that is not absolute, or has a . or .. part, is refused";
      ok =
        lib.all (d: !(builtins.tryEval (builtins.deepSeq (hmWith [
          self.homeModules.antigravity
          { ravnix.antigravity.projectMcpServers.${d}.x = { type = "stdio"; command = "example-mcp"; }; }
        ]).config.ravnix.antigravity.projectMcpServers true)).success) [
          "relative/path"
          "/home/alice/./p"
          "/home/alice/../p"
          "/home/alice/p/"
        ]
        && !(builtins.tryEval (builtins.deepSeq badProjectDir.config.ravnix.antigravity.projectMcpServers true)).success;
    }
    {
      name = "a plain ravnix.antigravity.mcpServers replaces the translation whole";
      ok =
        overrideHome.config.ravnix.antigravity.mcpServers == {
          custom = {
            serverUrl = "https://custom.example.test/mcp";
            headers = { };
          };
        };
    }
    {
      name = "a plain ravnix.antigravity.projectMcpServers replaces the translation whole";
      ok =
        overrideProjects.config.ravnix.antigravity.projectMcpServers == {
          ${projectDir} = {
            own = {
              serverUrl = "https://own.example.test/mcp";
              headers = { };
            };
          };
        };
    }
    {
      name = "the activation step names ~/.gemini/config/mcp_config.json and its state file";
      ok =
        lib.elem "writeBoundary" step.after
        && lib.elem "ravnixAntigravityDir" step.after
        && lib.hasInfix "/home/alice/.gemini/config/mcp_config.json" step.data
        && lib.hasInfix "/home/alice/.local/state/ravnix/antigravity-mcp.json" step.data
        && lib.hasInfix "ravnix-antigravity-mcp-sync" step.data;
    }
    {
      name = "the activation step stays when the module is off, to remove what ravnix recorded";
      ok = lib.hasInfix "/home/alice/.gemini/config/mcp_config.json" offStep.data;
    }
  ];
  failures = lib.filter (c: !c.ok) checks;

  activation = home.activationPackage;
  offActivation = off.activationPackage;
  expectedServersJson = builtins.toJSON expectedGlobal;
  expectedProjectsJson = builtins.toJSON expectedProjects.${projectDir};
in
if failures != [ ] then
  throw "antigravity-mcp-module:\n${lib.concatMapStrings (c: "- ${c.name}\n") failures}"
else
  pkgs.runCommand "antigravity-mcp-module"
    {
      nativeBuildInputs = [
        pkgs.bash
        pkgs.coreutils
        pkgs.diffutils
        pkgs.gnugrep
        pkgs.jq
      ];
      rbwBridgeExe = rbwBridge;
      rbwStandInExe = "${rbwStandIn}/bin/rbw";
      inherit
        activation
        offActivation
        userBridgeActivation
        expectedServersJson
        expectedProjectsJson
        bridge
        projectDir
        ;
    }
    ''
      set +e
      fail=0
      check() {
        if [ "$2" = 0 ]; then echo "  ok   $1"; else echo "  FAIL $1"; fail=1; fi
      }

      # steps <activation> <name>: the named step of its activate script.
      steps() {
        local activate=$1/activate
        shift
        echo 'errorEcho() { echo "$@" >&2; }'
        for name; do
          awk -v s="$name" '
            $0 == "_iNote \"Activating %s\" \"" s "\"" { on = 1; next }
            on && /^_iNote "Activating %s"/ { exit }
            on' "$activate"
        done
      }

      # run_step <activation> <config> <state>: runs ravnixAntigravityMcp
      # with its two paths pointed at the test's files.
      run_step() {
        local script
        script=$(steps "$1" ravnixAntigravityMcp)
        [ -n "$script" ] || return 1
        script=''${script//\/home\/alice\/.gemini\/config\/mcp_config.json/$2}
        script=''${script//\/home\/alice\/.local\/state\/ravnix\/antigravity-mcp.json/$3}
        ${lib.getExe pkgs.bash} -eu -o pipefail -c "$script"
      }

      # The helper the activation runs, and the SERVERS JSON it hands it.
      step=$(steps ${activation} ravnixAntigravityMcp)
      helper=$(printf '%s\n' "$step" | grep -oE '[^[:space:]]*ravnix-antigravity-mcp-sync' | head -n1)
      [ -n "$helper" ] && [ -x "$helper" ]
      check "the activation step names an existing sync helper" $?
      sync_line=$(printf '%s\n' "$step" | grep -E 'ravnix-antigravity-mcp-sync[[:space:]]' | head -n1)
      read -r -a argv <<<"$sync_line"
      servers_file=''${argv[3]}
      [ -f "$servers_file" ] && jq -e --arg b "$bridge" '.scrapling.command == $b' "$servers_file" >/dev/null &&
        jq -e '.scrapling.args == ["--token-var","SCRAPLING_TOKEN","--url","https://mcp.example.test/mcp"]' "$servers_file" >/dev/null &&
        ! jq -r '.scrapling' "$servers_file" | grep -qF 'Bearer' &&
        ! grep -qF 'Bearer' "$servers_file"
      check "the activation's SERVERS JSON holds the bridge, and no Bearer header for scrapling" $?
      [ "$(jq -cS . "$servers_file")" = "$(printf '%s' "$expectedServersJson" | jq -cS .)" ]
      check "the activation's SERVERS JSON is the translated set" $?
      grep -qF "RAVNIX_RBW:=$rbwStandInExe" "$rbwBridgeExe"
      check "with programs.rbw on, the bridge runs programs.rbw.package's rbw" $?

      # A user's own server with the bare bridge command, global and per
      # project, reaches the sync with the bridge's store path.
      user_line=$(steps "$userBridgeActivation" ravnixAntigravityMcp | grep -E 'ravnix-antigravity-mcp-sync[[:space:]]' | head -n1)
      read -r -a user_argv <<<"$user_line"
      jq -e --arg b "$bridge" '.mine.command == $b' "''${user_argv[3]}" >/dev/null &&
        jq -e --arg b "$bridge" --arg d "$projectDir" '.[$d].minep.command == $b' "''${user_argv[5]}" >/dev/null
      check "a user's server with the bare ravnix-mcp-bridge command gets the bridge's store path, global and per project" $?

      export HOME=$PWD/home
      mkdir -p "$HOME/.gemini/config"
      cfg=$HOME/.gemini/config/mcp_config.json
      st=$HOME/.local/state/ravnix/antigravity-mcp.json
      cat >"$cfg" <<'EOF'
      {"model":"x","mcpServers":{"added":{"type":"http","url":"https://added.example.test/mcp"}}}
      EOF
      chmod 600 "$cfg"
      run_step ${activation} "$cfg" "$st"; rc=$?
      [ "$rc" = 0 ] && [ "$(jq -r '.mcpServers | keys | join(" ")' "$cfg")" = "added context7 deploy scrapling" ]
      check "the enabled step adds ravnix's servers beside the user's" $?
      [ "$(jq -c '.mcpServers.added' "$cfg")" = '{"type":"http","url":"https://added.example.test/mcp"}' ] &&
        [ "$(jq -r '.model' "$cfg")" = x ]
      check "the user's own server and the other keys stay as they were" $?
      [ "$(jq -r '.mcpServers.scrapling.command' "$cfg")" = "$bridge" ] &&
        [ "$(jq -c '.mcpServers.scrapling.args' "$cfg")" = '["--token-var","SCRAPLING_TOKEN","--url","https://mcp.example.test/mcp"]' ] &&
        [ "$(stat -c %a "$cfg")" = 600 ]
      check "the bridged server runs the bridge by its store path, and the file keeps its mode" $?
      [ "$(jq -c . "$st")" = '["context7","deploy","scrapling"]' ]
      check "the state file records the servers ravnix put in" $?
      cp "$cfg" first.json
      run_step ${activation} "$cfg" "$st"
      cmp -s "$cfg" first.json
      check "a second switch changes nothing, byte for byte" $?

      fresh=$PWD/fresh
      run_step ${activation} "$fresh/.gemini/config/mcp_config.json" "$fresh/state/ravnix/antigravity-mcp.json"; rc=$?
      [ "$rc" = 0 ] && [ "$(stat -c %a "$fresh/.gemini/config/mcp_config.json")" = 600 ] &&
        [ "$(jq -c 'keys' "$fresh/.gemini/config/mcp_config.json")" = '["mcpServers"]' ] &&
        [ "$(jq -r '.mcpServers | keys | join(" ")' "$fresh/.gemini/config/mcp_config.json")" = "context7 deploy scrapling" ]
      check "a missing config is made with only mcpServers and mode 600" $?

      jq '.mcpServers.mine = {"type":"http","url":"https://mine.example.test/mcp"}' "$cfg" >x.json && mv x.json "$cfg"
      run_step ${offActivation} "$cfg" "$st"; rc=$?
      [ "$rc" = 0 ] && [ "$(jq -r '.mcpServers | keys | join(" ")' "$cfg")" = "added mine" ] &&
        [ "$(jq -c . "$st")" = '[]' ] && [ "$(jq -r '.model' "$cfg")" = x ]
      check "with enable = false the recorded servers go, the user's stay, and the state empties" $?

      none=$PWD/none
      run_step ${offActivation} "$none/.gemini/config/mcp_config.json" "$none/state/ravnix/antigravity-mcp.json"; rc=$?
      [ "$rc" = 0 ] && [ ! -e "$none" ]
      check "disabled with no earlier state writes nothing" $?

      # A project: its config, the exclude line, and the manifest of its dirs.
      proj="$PWD/with space/shop"
      mkdir -p "$proj/.git/info" "$proj/.agents"
      printf '*.log' >"$proj/.git/info/exclude"
      cat >"$proj/.agents/mcp_config.json" <<'EOF'
      {"mcpServers":{"mine":{"serverUrl":"https://mine.example.test/mcp"}},"other":"keep"}
      EOF
      chmod 640 "$proj/.agents/mcp_config.json"
      jq -cn --arg p "$proj" --argjson s "$expectedProjectsJson" '{($p): $s}' >projservers.json
      printf '{}\n' >empty.json
      pst=$PWD/pstate/antigravity-mcp.json
      "$helper" "$PWD/none-global.json" "$pst" empty.json /nix/store projservers.json 2>err.txt; rc=$?
      [ "$rc" = 0 ] && [ "$(jq -r '.mcpServers | keys | join(" ")' "$proj/.agents/mcp_config.json")" = "mine project-deploy project-local" ] &&
        [ "$(jq -r .other "$proj/.agents/mcp_config.json")" = keep ] &&
        [ "$(stat -c %a "$proj/.agents/mcp_config.json")" = 640 ]
      check "a project's servers land in .agents/mcp_config.json with the project- prefix, keeping the user's" $?
      [ "$(jq -r '.mcpServers["project-deploy"].command' "$proj/.agents/mcp_config.json")" = "$bridge" ] &&
        [ "$(jq -c '.mcpServers["project-deploy"].args' "$proj/.agents/mcp_config.json")" = '["--token-var","DEPLOY_TOKEN","--url","https://deploy.example.test/mcp"]' ]
      check "a project's bridged server runs the bridge by its store path, with only the variable name" $?
      [ "$(grep -cxF -- '.agents/mcp_config.json' "$proj/.git/info/exclude")" = 1 ] &&
        [ "$(head -n1 "$proj/.git/info/exclude")" = '*.log' ] &&
        [ "$(wc -l <"$proj/.git/info/exclude")" = 2 ]
      check "the exclude line is added once, after a newline the file lacked" $?
      [ "$(jq -c . "''${pst%.json}-projects.json")" = "[\"$proj\"]" ]
      check "the manifest names the project directory" $?
      cp "$proj/.agents/mcp_config.json" proj-first.json
      cp "$proj/.git/info/exclude" exclude-first
      "$helper" "$PWD/none-global.json" "$pst" empty.json /nix/store projservers.json; rc=$?
      [ "$rc" = 0 ] && cmp -s "$proj/.agents/mcp_config.json" proj-first.json &&
        cmp -s "$proj/.git/info/exclude" exclude-first &&
        [ "$(grep -cxF -- '.agents/mcp_config.json' "$proj/.git/info/exclude")" = 1 ]
      check "a second switch leaves the project config and the exclude file as they were" $?

      jq '.mcpServers.late = {"serverUrl":"https://late.example.test/mcp"}' "$proj/.agents/mcp_config.json" >x && mv x "$proj/.agents/mcp_config.json"
      "$helper" "$PWD/none-global.json" "$pst" empty.json /nix/store empty.json; rc=$?
      [ "$rc" = 0 ] && [ "$(jq -r '.mcpServers | keys | join(" ")' "$proj/.agents/mcp_config.json")" = "late mine" ] &&
        [ "$(jq -r .other "$proj/.agents/mcp_config.json")" = keep ] &&
        [ ! -e "''${pst%.json}-projects.json" ] && [ ! -e "''${pst%.json}-projects" ] &&
        [ "$(grep -cxF -- '.agents/mcp_config.json' "$proj/.git/info/exclude")" = 1 ]
      check "a project no longer declared loses ravnix's servers, keeps the user's and its exclude line, and leaves no manifest" $?

      # With the module off, the activation step cleans the projects the
      # manifest knows even though it declares none.
      proj2=$PWD/proj2
      mkdir -p "$proj2/.git/info"
      jq -cn --arg p "$proj2" --argjson s "$expectedProjectsJson" '{($p): $s}' >proj2.json
      offst=$PWD/offproj/ravnix/antigravity-mcp.json
      "$helper" "$PWD/offproj/none.json" "$offst" empty.json /nix/store proj2.json
      jq '.mcpServers.mine = {"serverUrl":"https://mine.example.test/mcp"}' "$proj2/.agents/mcp_config.json" >x && mv x "$proj2/.agents/mcp_config.json"
      run_step ${offActivation} "$PWD/offproj/none.json" "$offst"; rc=$?
      [ "$rc" = 0 ] && [ "$(jq -r '.mcpServers | keys | join(" ")' "$proj2/.agents/mcp_config.json")" = mine ] &&
        [ ! -e "''${offst%.json}-projects.json" ]
      check "with enable = false the activation step removes ravnix's servers from the recorded projects too" $?

      # A declared project directory without .git is skipped: nothing is
      # written in it, it stays out of the manifest, and one stderr line says
      # so, while a real git checkout beside it is still written.
      good=$PWD/nogit-good
      mkdir -p "$good/.git/info"
      nogit=$PWD/nogit
      mkdir -p "$nogit"
      jq -cn --arg g "$good" --arg n "$nogit" --argjson s "$expectedProjectsJson" '{($g): $s, ($n): $s}' >nogit.json
      nogitst=$PWD/nogit-state/antigravity-mcp.json
      "$helper" "$PWD/none-global.json" "$nogitst" empty.json /nix/store nogit.json 2>nogit-err.txt; rc=$?
      [ "$rc" = 0 ] && [ ! -e "$nogit/.agents" ] && [ ! -e "$nogit/.git" ] &&
        [ -f "$good/.agents/mcp_config.json" ] &&
        [ "$(jq -c . "''${nogitst%.json}-projects.json")" = "[\"$good\"]" ] &&
        [ "$(wc -l <nogit-err.txt)" = 1 ] && grep -qF "$nogit" nogit-err.txt && grep -qF ".git" nogit-err.txt
      check "a project directory without .git is skipped with one line, unwritten and unrecorded, and does not hide a git one" $?

      # A declared project directory that does not exist is never created.
      missing=$PWD/no-such-parent/shop
      jq -cn --arg p "$missing" --argjson s "$expectedProjectsJson" '{($p): $s}' >missing.json
      mst=$PWD/missing-state/antigravity-mcp.json
      "$helper" "$PWD/none-global.json" "$mst" empty.json /nix/store missing.json 2>missing-err.txt; rc=$?
      [ "$rc" = 0 ] && [ ! -e "$PWD/no-such-parent" ] &&
        [ ! -e "''${mst%.json}-projects.json" ] &&
        [ "$(wc -l <missing-err.txt)" = 1 ] && grep -qF "$missing" missing-err.txt
      check "a project directory that does not exist is not created, is not recorded, and one line on stderr says so" $?

      # An exclude file that already names the line is left alone.
      withline=$PWD/withline
      mkdir -p "$withline/.git/info"
      printf 'foo\n.agents/mcp_config.json\n' >"$withline/.git/info/exclude"
      cp "$withline/.git/info/exclude" exclude-before
      jq -cn --arg p "$withline" --argjson s "$expectedProjectsJson" '{($p): $s}' >withline.json
      "$helper" "$PWD/none-global.json" "$PWD/withline-state/antigravity-mcp.json" empty.json /nix/store withline.json; rc=$?
      [ "$rc" = 0 ] && cmp -s "$withline/.git/info/exclude" exclude-before
      check "an exclude file that already names the line is left as it is" $?

      # A malformed manifest fails the step and names the file.
      badstate=$PWD/badstate/antigravity-mcp.json
      mkdir -p "$PWD/badstate"
      printf '{"x":1}\n' >"''${badstate%.json}-projects.json"
      "$helper" "$PWD/none-global.json" "$badstate" empty.json /nix/store empty.json 2>bad-err.txt; rc=$?
      [ "$rc" != 0 ] && grep -qF "''${badstate%.json}-projects.json" bad-err.txt
      check "a malformed project manifest fails the step and names the file" $?

      [ "$fail" = 0 ] || exit 1
      touch "$out"
    ''
