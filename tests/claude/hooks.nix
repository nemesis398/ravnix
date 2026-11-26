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
{
  self,
  inputs,
  pkgs,
  lib,
  ...
}:
let
  home = inputs.home-manager.lib.homeManagerConfiguration {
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
        # As both hosts have it: galdr's status line replaces the old one.
        ravnix.claude.galdr.enable = true;
      }
      self.homeModules.claude-skills
    ];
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
    # steps <name>...: the named steps of the activate script, as
    # tests/claude/home.nix takes them.
    steps() {
      local name
      echo 'errorEcho() { echo "$@" >&2; }'
      for name; do
        awk -v s="$name" '
          $0 == "_iNote \"Activating %s\" \"" s "\"" { on = 1; next }
          on && /^_iNote "Activating %s"/ { exit }
          on' ${home.activationPackage}/activate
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
    script=$(steps claudeCodeSettings ravnixClaudeHooks)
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

    [ "$status" = 0 ]
    touch "$out"
  ''
