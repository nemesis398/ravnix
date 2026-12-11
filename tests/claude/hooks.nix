# The tests of ravnix's own Claude Code hooks and settings steps (claude/),
# which are carried-over Bash and stay Bash behind these tests until their
# port (AGENTS.md, rule 4). Each claude/*/tests/*.test.sh runs with bash in
# the build sandbox, with the tools the hooks and the tests use and nothing
# else; a test that needs a tool missing here fails, and says which.
#
# Besides the suites, a switch from a settings file that still holds the
# hooks ravnix handed to galdr (web-route, prune-claude-tmp,
# session-preflight, the three worktree hooks, the skill adapters, the old
# status line wrapper), with galdr on as on both hosts: afterwards no command under
# <configDir>/ravnix/hooks/ is left but busy-state and claude-pane, so no
# hook runs twice beside galdr's plugin (Review Focus 2), and the foreign
# hooks are kept.
#
# And a switch from a settings file that still holds DISABLE_TELEMETRY=1,
# which ravnix wrote into the settings' env before it left that to the
# environment (modules/common/claude-code.nix): the step
# ravnixClaudeTelemetry takes it out, and keeps a value of the user's own;
# it runs before reloadSystemd, so the units restart onto the cleaned file,
# and a home that declares DISABLE_TELEMETRY in the settings' env itself
# keeps it, instead of having it written and taken out at every switch.
#
# And a switch without galdr's status line (galdr off, or galdr left out of
# its plugins) from a settings file that names ravnix's old status line
# wrapper: home-manager's merge keeps an undeclared key, so the step
# ravnixClaudeStatusLine takes that statusLine out, and keeps one of the
# user's own.
{
  self,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  mkHome = galdr: mkHomeWith galdr { };
  mkHomeWith =
    galdr: extra:
    inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      modules = [
        self.homeModules.options
        ../../templates/default/me.nix
        {
          home = {
            username = "alice";
            homeDirectory = "/home/alice";
            stateVersion = "26.05";
          };
          warnings = lib.mkForce [ ];
          ravnix.claude.galdr = galdr;
        }
        self.homeModules.claude-skills
        extra
      ];
    };
  # As both hosts have it: galdr's status line replaces the old one.
  home = mkHome { enable = true; };
  galdrOff = mkHome { enable = false; };
  noGaldrPlugin = mkHome {
    enable = true;
    plugins = [ "journal" ];
  };
  # A downstream flake that declares the telemetry switch in the settings.
  ownTelemetry = mkHomeWith { enable = true; } {
    programs.claude-code.settings.env.DISABLE_TELEMETRY = "1";
  };
  retired = [
    "prune-claude-tmp"
    "session-preflight"
    "web-route"
    "worktree-create"
    "worktree-remove"
    "worktree-subagent-stop"
    "handoff-sessionstart"
    "handoff-stop"
    "handoff-precompact"
    "journal-stop"
    "ai-memory-sessionstart"
    "ai-memory-userpromptsubmit"
    "ai-memory-posttoolfailure"
  ];
in
pkgs.runCommand "claude-hooks"
  {
    src = lib.fileset.toSource {
      root = ../../claude;
      fileset = lib.fileset.unions [
        ../../claude/hooks
        ../../claude/settings
      ];
    };
    nativeBuildInputs = [
      pkgs.bash
      pkgs.coreutils
      pkgs.curl
      pkgs.diffutils
      pkgs.findutils
      pkgs.git
      pkgs.gnugrep
      pkgs.gnused
      pkgs.jq
      pkgs.procps
      pkgs.python3
      pkgs.util-linux
    ];
    retired = lib.concatStringsSep " " retired;
  }
  ''
    cp -r "$src" claude
    chmod -R u+w claude
    export HOME="$TMPDIR/home"
    mkdir -p "$HOME"
    status=0
    for test in claude/*/tests/*.test.sh; do
      echo "==> $test"
      bash "$test" || status=1
    done

    echo "==> a switch from the hooks ravnix handed to galdr"
    # steps <activate> <name>...: the named steps of the activate script, as
    # tests/claude/home.nix takes them.
    steps() {
      local name activate=$1
      shift
      echo 'errorEcho() { echo "$@" >&2; }'
      for name; do
        awk -v s="$name" '
          $0 == "_iNote \"Activating %s\" \"" s "\"" { on = 1; next }
          on && /^_iNote "Activating %s"/ { exit }
          on' "$activate"
      done
    }
    at=/home/alice/.claude/ravnix/hooks
    herdr="bash '/home/alice/.config/herdr/integrations/claude/herdr-agent-state.sh' session"
    # Every retired hook under each event it had, and two foreign ones.
    jq -n --arg at "$at" --arg herdr "$herdr" --arg retired "$retired" '
      def h(n): {type: "command", command: "\($at)/\(n)", timeout: 5};
      ($retired | split(" ")) as $r | {
        statusLine: {type: "command", command: "/home/alice/.claude/ravnix/statusline"},
        hooks: {
          SessionStart: [{matcher: "startup", hooks: [{type: "command", command: $herdr}]},
                         {hooks: [h("prune-claude-tmp"), h("session-preflight"), h("busy-state")]},
                         {hooks: [h("handoff-sessionstart")]}, {hooks: [h("ai-memory-sessionstart")]}],
          PreToolUse: [{matcher: "Bash", hooks: [{type: "command", command: "my-check"}]},
                       {matcher: "WebSearch", hooks: [h("web-route")]}],
          Stop: [{hooks: [h("busy-state"), h("handoff-stop"), h("journal-stop")]}],
          PreCompact: [{hooks: [h("handoff-precompact")]}],
          UserPromptSubmit: [{hooks: [h("ai-memory-userpromptsubmit")]}],
          PostToolUseFailure: [{hooks: [h("ai-memory-posttoolfailure")]}],
          WorktreeCreate: [{hooks: [h("worktree-create")]}],
          WorktreeRemove: [{hooks: [h("worktree-remove")]}],
          SubagentStop: [{hooks: [h("worktree-subagent-stop")]}]
        }
      }' > settings.json
    script=$(steps ${home.activationPackage}/activate claudeCodeSettings ravnixClaudeHooks ravnixClaudeStatusLine)
    ${lib.getExe pkgs.bash} -eu -o pipefail -c "''${script//\/home\/alice\/.claude\/settings.json/$PWD/settings.json}"
    rc=$?
    ours=$(jq -c --arg at "$at/" '[.hooks[][].hooks[].command | select(startswith($at)) | ltrimstr($at)] | unique' settings.json)
    if [ "$rc" = 0 ] && [ "$ours" = '["busy-state","claude-pane"]' ]; then
      echo "ok: only busy-state and claude-pane are left of ravnix's hooks"
    else
      echo "FAIL: after the switch ravnix's hooks are $ours (rc $rc)"; status=1
    fi
    foreign=$(jq -c '[.hooks[][].hooks[].command | select(startswith("/home/alice/.claude/ravnix/") | not)]' settings.json)
    if [ "$foreign" = "$(jq -cn --arg h "$herdr" '[$h, "my-check"]')" ]; then
      echo "ok: herdr's and a hand-wired hook are kept"
    else
      echo "FAIL: the foreign hooks are $foreign"; status=1
    fi
    if [ "$(jq -r '.statusLine.command // ""' settings.json)" != /home/alice/.claude/ravnix/statusline ]; then
      echo "ok: the old status line wrapper is no longer named"
    else
      echo "FAIL: the settings still name ravnix's status line wrapper"; status=1
    fi
    for name in $retired statusline; do
      if [ -e ${home.config.home-files}/.claude/ravnix/hooks/$name ] || [ -e ${home.config.home-files}/.claude/ravnix/$name ]; then
        echo "FAIL: $name is still linked under ~/.claude/ravnix"; status=1
      fi
    done

    echo "==> a switch without galdr's status line"
    # switch <activate> <statusLine JSON>: the status line after a switch
    # from a settings file that holds it.
    switch() {
      jq -n --argjson s "$2" '{statusLine: $s, model: "x"}' > settings.json
      script=$(steps "$1" claudeCodeSettings ravnixClaudeHooks ravnixClaudeStatusLine)
      ${lib.getExe pkgs.bash} -eu -o pipefail -c "''${script//\/home\/alice\/.claude\/settings.json/$PWD/settings.json}" || return 1
      jq -e '.model == "x"' settings.json >/dev/null || return 1
      jq -c '.statusLine // null' settings.json
    }
    old='{"type":"command","command":"/home/alice/.claude/ravnix/statusline"}'
    own='{"type":"command","command":"my-status"}'
    for case in "galdr off=${galdrOff.activationPackage}/activate" "galdr not among the plugins=${noGaldrPlugin.activationPackage}/activate"; do
      activate=''${case#*=} case=''${case%%=*}
      if [ "$(switch "$activate" "$old")" = null ]; then
        echo "ok: $case: the old status line wrapper is taken out"
      else
        echo "FAIL: $case: the settings still name ravnix's status line wrapper"; status=1
      fi
      if [ "$(switch "$activate" "$own")" = "$own" ]; then
        echo "ok: $case: a status line of the user's own is kept"
      else
        echo "FAIL: $case: the user's status line is not kept"; status=1
      fi
    done

    echo "==> a switch from settings that still hold the telemetry switch"
    # home-manager's merge keeps an undeclared key, so ravnixClaudeTelemetry
    # takes out the DISABLE_TELEMETRY=1 that ravnix wrote into the settings'
    # env before, and keeps every other key, a value of the user's own too.
    # envAfter <settings JSON> [activation package]: the env after a switch
    # from it.
    envAfter() {
      printf '%s' "$1" > settings.json
      script=$(steps "''${2:-${home.activationPackage}}/activate" claudeCodeSettings ravnixClaudeTelemetry)
      ${lib.getExe pkgs.bash} -eu -o pipefail -c "''${script//\/home\/alice\/.claude\/settings.json/$PWD/settings.json}" || return 1
      jq -e '.model == "x"' settings.json >/dev/null || return 1
      jq -cS '.env' settings.json
    }
    got=$(envAfter '{"model":"x","env":{"DISABLE_TELEMETRY":"1","MINE":"y"}}')
    if [ "$got" = '{"DISABLE_AUTOUPDATER":"1","DISABLE_ERROR_REPORTING":"1","MINE":"y","RAVNIX_SKILL_VALUES":"/home/alice/.config/ravnix/skill-values.json"}' ]; then
      echo "ok: ravnix's old telemetry switch is taken out of the settings' env, the rest kept"
    else
      echo "FAIL: after the switch the settings' env is $got"; status=1
    fi
    if [ "$(envAfter '{"model":"x","env":{"DISABLE_TELEMETRY":"true"}}' | jq -r '.DISABLE_TELEMETRY')" = true ]; then
      echo "ok: a telemetry switch of the user's own value is kept"
    else
      echo "FAIL: the user's own DISABLE_TELEMETRY is not kept"; status=1
    fi
    if [ "$(envAfter '{"model":"x"}' | jq 'has("DISABLE_TELEMETRY")')" = false ]; then
      echo "ok: settings without the switch stay without it"
    else
      echo "FAIL: the switch is put into settings that lacked it"; status=1
    fi
    # The Remote Control units restart at reloadSystemd; they must find the
    # file cleaned by then, not by the luck of the steps' names.
    order=$(grep -o '^_iNote "Activating %s" "\(ravnixClaudeTelemetry\|reloadSystemd\)"$' ${home.activationPackage}/activate | cut -d'"' -f4 | tr '\n' ' ')
    if [ "$order" = "ravnixClaudeTelemetry reloadSystemd " ]; then
      echo "ok: the telemetry step runs before reloadSystemd"
    else
      echo "FAIL: the steps run in the order $order, not ravnixClaudeTelemetry reloadSystemd"; status=1
    fi
    if [ "$(envAfter '{"model":"x"}' ${ownTelemetry.activationPackage} | jq -r '.DISABLE_TELEMETRY')" = 1 ]; then
      echo "ok: a DISABLE_TELEMETRY the settings declare is kept"
    else
      echo "FAIL: the step takes out a DISABLE_TELEMETRY the settings declare"; status=1
    fi

    [ "$status" = 0 ]
    touch "$out"
  ''
